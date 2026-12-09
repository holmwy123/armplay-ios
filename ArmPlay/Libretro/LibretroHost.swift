import Foundation
import UIKit
import GameController
import QuartzCore

/// Runs one libretro core (a framework inside the app) on one game. The core's callbacks are plain C functions, so they reach
/// this object through `LibretroHost.current`.
final class LibretroHost {
    static var current: LibretroHost?

    let frameworkName: String
    let game: URL
    let saveDir: URL
    let systemDir: URL
    private var handle: UnsafeMutableRawPointer?
    private var sysDirC: UnsafeMutablePointer<CChar>?
    private var saveDirC: UnsafeMutablePointer<CChar>?

    private var fnRun: retro_void_fn?
    private var fnUnload: retro_void_fn?
    private var fnDeinit: retro_void_fn?
    private var fnMemData: retro_get_memory_data_fn?
    private var fnMemSize: retro_get_memory_size_fn?
    private var fnSerSize: retro_serialize_size_fn?
    private var fnSer: retro_serialize_fn?
    private var fnUnser: retro_unserialize_fn?
    private var fnReset: retro_void_fn?
    private let coreLock = NSLock()          // (one thing at a time touches the core: a frame, a state, a reset)
    /// 1 = normal; more = fast forward
    var speed: Double = 1
    /// the newest picture (for screenshots)
    private(set) var lastFrame: CGImage?

    private(set) var pixelFormat: Int32 = 0
    private var fps = 60.0
    private var sampleRate = 44100.0
    private(set) var aspect: Float = 4.0 / 3.0
    private var audio: AudioOut?
    private var thread: Thread?
    private var running = false
    var paused = false
    private var started = false

    /// where each finished frame goes (called on the emulator thread)
    var onFrame: ((CGImage) -> Void)?
    var onAspect: ((CGFloat) -> Void)?
    /// buttons held by the on-screen pad (libretro ids, one bit each)
    var touchMask: UInt32 = 0
    /// the touch pad's analog stick: left x, left y, right x, right y (-32767 ... 32767)
    var touchAnalog: [Int16] = [0, 0, 0, 0]
    private var padMask: UInt32 = 0
    private var lastSave = Data()
    private var frameCount = 0
    private var dgRuns = 0, dgVideo = 0, dgPic = 0, dgNonBlack = 0, dgRunTime = 0.0, dgLogs = 0, dgSince = CACurrentMediaTime()   // (diagnostics: is the core drawing, and how fast does it run)

    init(frameworkName: String, game: URL, saveDir: URL, systemDir: URL) {
        self.frameworkName = frameworkName; self.game = game; self.saveDir = saveDir; self.systemDir = systemDir
    }

    // MARK: start / stop
    func start() -> Bool {
        guard let fw = Bundle.main.privateFrameworksPath else { Log.note("core: no Frameworks folder in the app"); return false }
        let path = "\(fw)/\(frameworkName).framework/\(frameworkName)"
        guard FileManager.default.fileExists(atPath: path) else { Log.note("core: \(path) is not in the app"); return false }
        guard let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            Log.note("core: dlopen failed: \(String(cString: dlerror()))"); return false
        }
        handle = h
        func sym<T>(_ name: String, _ t: T.Type) -> T? {
            guard let p = dlsym(h, name) else { return nil }
            return unsafeBitCast(p, to: t)
        }
        guard let setEnv = sym("retro_set_environment", retro_set_environment_fn.self),
              let setVideo = sym("retro_set_video_refresh", retro_set_video_refresh_fn.self),
              let setAudio = sym("retro_set_audio_sample", retro_set_audio_sample_fn.self),
              let setBatch = sym("retro_set_audio_sample_batch", retro_set_audio_sample_batch_fn.self),
              let setPoll = sym("retro_set_input_poll", retro_set_input_poll_fn.self),
              let setState = sym("retro_set_input_state", retro_set_input_state_fn.self),
              let initFn = sym("retro_init", retro_void_fn.self),
              let getSys = sym("retro_get_system_info", retro_get_system_info_fn.self),
              let getAV = sym("retro_get_system_av_info", retro_get_system_av_info_fn.self),
              let loadGame = sym("retro_load_game", retro_load_game_fn.self),
              let run = sym("retro_run", retro_void_fn.self),
              let unload = sym("retro_unload_game", retro_void_fn.self),
              let deinitFn = sym("retro_deinit", retro_void_fn.self) else {
            Log.note("core: \(frameworkName) is missing some libretro functions"); return false
        }
        fnRun = run; fnUnload = unload; fnDeinit = deinitFn
        fnMemData = sym("retro_get_memory_data", retro_get_memory_data_fn.self)
        fnMemSize = sym("retro_get_memory_size", retro_get_memory_size_fn.self)
        fnSerSize = sym("retro_serialize_size", retro_serialize_size_fn.self)
        fnSer = sym("retro_serialize", retro_serialize_fn.self)
        fnUnser = sym("retro_unserialize", retro_unserialize_fn.self)
        fnReset = sym("retro_reset", retro_void_fn.self)

        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: systemDir, withIntermediateDirectories: true)
        sysDirC = strdup(systemDir.path); saveDirC = strdup(saveDir.path)
        LibretroHost.current = self

        setEnv(LibretroHost.envCb)
        setVideo(LibretroHost.videoCb)
        setAudio(LibretroHost.audioCb)
        setBatch(LibretroHost.batchCb)
        setPoll(LibretroHost.pollCb)
        setState(LibretroHost.stateCb)
        initFn()

        var info = retro_system_info()
        getSys(&info)
        let name = info.library_name.map { String(cString: $0) } ?? "?"
        let ver = info.library_version.map { String(cString: $0) } ?? "?"
        Log.note("core: \(name) \(ver), needs a full path: \(info.need_fullpath)")

        var gi = retro_game_info()
        var data: Data? = nil
        let pathC = strdup(game.path)
        defer { free(pathC) }
        gi.path = UnsafePointer(pathC)
        if !info.need_fullpath {
            guard let d = try? Data(contentsOf: game) else { Log.note("core: couldn't read \(game.lastPathComponent)"); return false }
            data = d
        }
        Log.note("core: loading \(game.lastPathComponent)"); Log.flush()
        var ok = false
        if let d = data {
            d.withUnsafeBytes { raw in
                gi.data = raw.baseAddress; gi.size = d.count
                ok = loadGame(&gi)
            }
        } else {
            ok = loadGame(&gi)
        }
        guard ok else { Log.note("core: \(name) refused \(game.lastPathComponent)"); return false }

        var av = retro_system_av_info()
        getAV(&av)
        fps = av.timing.fps > 1 ? av.timing.fps : 60
        sampleRate = av.timing.sample_rate > 1000 ? av.timing.sample_rate : 44100
        aspect = av.geometry.aspect_ratio > 0.1 ? av.geometry.aspect_ratio : Float(av.geometry.base_width) / Float(max(1, av.geometry.base_height))
        Log.note("core: \(av.geometry.base_width)x\(av.geometry.base_height), aspect \(aspect), \(fps) fps, \(sampleRate) Hz")
        onAspect?(CGFloat(aspect))
        audio = AudioOut(sampleRate: sampleRate)
        loadSaveRam()
        Rumble.shared.prepare()
        started = true
        running = true
        let t = Thread { [weak self] in self?.loop() }
        t.name = "armplay.emulator"; t.qualityOfService = .userInteractive; t.stackSize = 4 << 20
        thread = t; t.start()
        return true
    }

    func stop() {
        guard started else { return }
        running = false
        while thread?.isExecuting == true { Thread.sleep(forTimeInterval: 0.005) }
        writeSaveRam(force: true)
        fnUnload?(); fnDeinit?()
        audio?.stop(); audio = nil
        Rumble.shared.stop()
        if LibretroHost.current === self { LibretroHost.current = nil }
        if let h = handle { dlclose(h) }
        handle = nil; started = false
        free(sysDirC); free(saveDirC)
        Log.note("core: \(frameworkName) stopped")
    }

    func setMuted(_ m: Bool) { audio?.setMuted(m) }
    func setPaused(_ p: Bool) { paused = p; audio?.setMuted(p) }

    // MARK: the frame loop
    private func loop() {
        var next = CACurrentMediaTime()
        while running {
            if paused { Thread.sleep(forTimeInterval: 0.02); next = CACurrentMediaTime(); continue }
            let t0 = CACurrentMediaTime()
            coreLock.lock(); fnRun?(); coreLock.unlock()
            dgRuns += 1; dgRunTime += CACurrentMediaTime() - t0
            if dgLogs < 12, CACurrentMediaTime() - dgSince >= 5 {
                Log.note("core frames in 5 s: \(dgRuns) runs, avg \(Int(dgRunTime / Double(max(1, dgRuns)) * 1000)) ms each; video calls \(dgVideo), with a picture \(dgPic), not all black \(dgNonBlack)")
                Log.flush(); dgLogs += 1; dgRuns = 0; dgVideo = 0; dgPic = 0; dgNonBlack = 0; dgRunTime = 0; dgSince = CACurrentMediaTime()
            }
            frameCount += 1
            if frameCount % 600 == 0 { writeSaveRam(force: false) }
            next += 1.0 / (fps * max(1, speed))
            let now = CACurrentMediaTime()
            if next > now { Thread.sleep(forTimeInterval: next - now) }
            else if now - next > 0.25 { next = now }
        }
    }

    // MARK: save RAM (the game's own save file, next to the game in Game Data)
    private var srmURL: URL { saveDir.appendingPathComponent(game.deletingPathExtension().lastPathComponent + ".srm") }
    private func loadSaveRam() {
        guard let md = fnMemData, let ms = fnMemSize else { return }
        let size = ms(0)
        guard size > 0, let p = md(0), let d = try? Data(contentsOf: srmURL) else { return }
        d.withUnsafeBytes { raw in memcpy(p, raw.baseAddress!, min(size, d.count)) }
        lastSave = d
        Log.note("saves: loaded \(srmURL.lastPathComponent) (\(d.count) bytes)")
    }
    private func writeSaveRam(force: Bool) {
        guard let md = fnMemData, let ms = fnMemSize else { return }
        let size = ms(0)
        guard size > 0, let p = md(0) else { return }
        let d = Data(bytes: p, count: size)
        if d == lastSave && !force { return }
        if d == lastSave { return }
        do { try d.write(to: srmURL, options: .atomic); lastSave = d } catch { Log.note("saves: \(error)") }
    }

    // MARK: states
    func reset() { coreLock.lock(); fnReset?(); coreLock.unlock() }
    func saveState(to url: URL) -> Bool {
        coreLock.lock(); defer { coreLock.unlock() }
        guard let sz = fnSerSize, let ser = fnSer else { return false }
        let n = sz(); guard n > 0 else { return false }
        var d = Data(count: n)
        let ok = d.withUnsafeMutableBytes { ser($0.baseAddress, n) }
        if ok { try? d.write(to: url, options: .atomic) }
        return ok
    }
    func loadState(from url: URL) -> Bool {
        coreLock.lock(); defer { coreLock.unlock() }
        guard let un = fnUnser, let d = try? Data(contentsOf: url) else { return false }
        return d.withUnsafeBytes { un($0.baseAddress, d.count) }
    }

    // MARK: callbacks (C function pointers: no captures)
    static let envCb: retro_environment_t = { cmd, data in LibretroHost.current?.environment(cmd, data) ?? false }
    static let videoCb: retro_video_refresh_t = { data, w, h, pitch in LibretroHost.current?.video(data, Int(w), Int(h), pitch) }
    static let audioCb: retro_audio_sample_t = { l, r in
        var s: [Int16] = [l, r]
        s.withUnsafeBufferPointer { LibretroHost.current?.audio?.push($0.baseAddress!, frames: 1) }
    }
    static let batchCb: retro_audio_sample_batch_t = { data, frames in
        if let d = data { LibretroHost.current?.audio?.push(d, frames: frames) }
        return frames
    }
    static let pollCb: retro_input_poll_t = { LibretroHost.current?.pollInput() }
    static let stateCb: retro_input_state_t = { port, device, index, id in
        guard let h = LibretroHost.current else { return 0 }
        if device == 5 {          // analog: index 0 the left stick, 1 the right; id 0 across, 1 up and down
            if port >= 1 || index > 1 || id > 1 { return 0 }
            return h.touchAnalog[Int(index) * 2 + Int(id)]
        }
        guard device == 1 else { return 0 }
        if id > 15 { return 0 }
        if port >= 1 { return (Party.shared.mask(port: Int(port)) >> id) & 1 == 1 ? 1 : 0 }          // a friend who joined the party
        return ((h.padMask | h.touchMask) >> id) & 1 == 1 ? 1 : 0
    }

    /// core options ArmPlay sets (everything else stays at the core's own defaults)
    static func options(for core: String) -> [String: String] {
        switch core {
        case "Mupen64Plus":          // no OpenGL here: the software renderer (Angrylion), and no JIT: the cached interpreter
            return ["mupen64plus-rdp-plugin": "angrylion", "mupen64plus-rsp-plugin": "hle", "mupen64plus-cpucore": "cached_interpreter"]
        case "Dolphin":              // no GPU path in the app yet and no JIT: Dolphin's software renderer, the cached interpreter, no DSP JIT, no fastmem
            return ["dolphin_renderer": "Software", "dolphin_cpu_core": "5", "dolphin_dsp_jit": "disabled", "dolphin_fastmem": "disabled", "dolphin_main_cpu_thread": "disabled", "dolphin_log_level": "4", "dolphin_log_memmap_enabled": "enabled", "dolphin_log_core_enabled": "enabled", "dolphin_log_video_enabled": "enabled", "dolphin_log_common_enabled": "enabled", "dolphin_log_boot_enabled": "enabled"]
        default: return [:]
        }
    }
    private static var seenCmds = Set<UInt32>()
    private static var cStrings: [String: UnsafePointer<CChar>] = [:]
    static func cString(_ s: String) -> UnsafePointer<CChar> {
        if let c = cStrings[s] { return c }
        let c = UnsafePointer(strdup(s)!); cStrings[s] = c; return c
    }
    private func environment(_ raw: UInt32, _ data: UnsafeMutableRawPointer?) -> Bool {
        let cmd = raw & 0xFFFF
        switch cmd {
        case 3:                                         // can dupe frames
            data?.assumingMemoryBound(to: Bool.self).pointee = true; return true
        case 6, 8, 11, 16, 18, 22, 35, 36, 42, 44, 53, 54, 55:   // messages, levels, descriptors, variables, ... (accepted, nothing to do)
            return true
        case 15:                                        // a core option: only the ones ArmPlay sets for this core; the rest stay at the core's defaults
            guard let d = data else { return false }
            let v = d.assumingMemoryBound(to: UnsafePointer<CChar>?.self)          // retro_variable { key, value }
            guard let kp = v.pointee, let val = LibretroHost.options(for: frameworkName)[String(cString: kp)] else { return false }
            (v + 1).pointee = LibretroHost.cString(val); return true
        case 27:                                        // log interface: a core's own messages go to ArmPlay's log
            guard let d = data else { return false }
            d.assumingMemoryBound(to: UnsafeMutableRawPointer?.self).pointee = armplay_log_fn(); return true
        case 9:                                         // system directory
            data?.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee = UnsafePointer(sysDirC); return true
        case 23:                                        // rumble interface: one function the core calls to buzz
            guard let d = data else { return false }
            let cb: @convention(c) (UInt32, UInt32, UInt16) -> Bool = { _, effect, strength in Rumble.shared.set(effect: effect, strength: strength); return true }
            d.assumingMemoryBound(to: UnsafeRawPointer?.self).pointee = unsafeBitCast(cb, to: UnsafeRawPointer.self)
            return true
        case 31:                                        // save directory
            data?.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee = UnsafePointer(saveDirC); return true
        case 10:                                        // pixel format
            guard let d = data else { return false }
            let f = d.assumingMemoryBound(to: Int32.self).pointee
            if f == 0 || f == 1 || f == 2 { pixelFormat = f; return true }
            return false
        case 17:                                        // core options changed? no
            data?.assumingMemoryBound(to: Bool.self).pointee = false; return true
        case 37:                                        // geometry changed
            if let d = data {
                let g = d.assumingMemoryBound(to: retro_game_geometry.self).pointee
                let a = g.aspect_ratio > 0.1 ? g.aspect_ratio : Float(g.base_width) / Float(max(1, g.base_height))
                aspect = a; onAspect?(CGFloat(a))
            }
            return true
        default:
            if !LibretroHost.seenCmds.contains(cmd) { LibretroHost.seenCmds.insert(cmd); Log.note("core \(frameworkName) asked for environment \(cmd): not offered") }
            return false                                // (variables, log interface, rumble, ... not offered: cores use their defaults)
        }
    }

    private func video(_ data: UnsafeRawPointer?, _ w: Int, _ h: Int, _ pitch: Int) {
        dgVideo += 1
        guard let src = data, w > 0, h > 0 else { return }          // a duplicated frame (nil): the picture stays
        dgPic += 1
        if pixelFormat == 1 {                                       // (a few sample pixels: is anything drawn at all?)
            var any = false
            for k in 0..<64 { let y = (h * k) / 64, x = (w * ((k * 7) % 64)) / 64; if (src + y * pitch).assumingMemoryBound(to: UInt32.self)[x] & 0xFFFFFF != 0 { any = true; break } }
            if any { dgNonBlack += 1 }
        }
        var out = Data(count: w * h * 4)
        out.withUnsafeMutableBytes { raw in
            let dst = raw.bindMemory(to: UInt32.self).baseAddress!
            switch pixelFormat {
            case 1:
                for y in 0..<h {
                    memcpy(dst + y * w, src + y * pitch, w * 4)
                }
            case 2:                                     // RGB565
                for y in 0..<h {
                    let row = (src + y * pitch).assumingMemoryBound(to: UInt16.self)
                    let o = dst + y * w
                    for x in 0..<w {
                        let p = UInt32(row[x])
                        let r = (p >> 11) & 0x1F, g = (p >> 5) & 0x3F, b = p & 0x1F
                        o[x] = 0xFF000000 | ((r << 3 | r >> 2) << 16) | ((g << 2 | g >> 4) << 8) | (b << 3 | b >> 2)
                    }
                }
            default:                                    // 0RGB1555
                for y in 0..<h {
                    let row = (src + y * pitch).assumingMemoryBound(to: UInt16.self)
                    let o = dst + y * w
                    for x in 0..<w {
                        let p = UInt32(row[x])
                        let r = (p >> 10) & 0x1F, g = (p >> 5) & 0x1F, b = p & 0x1F
                        o[x] = 0xFF000000 | ((r << 3 | r >> 2) << 16) | ((g << 3 | g >> 2) << 8) | (b << 3 | b >> 2)
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: out as CFData) else { return }
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
        if let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider, decode: nil,
                             shouldInterpolate: false, intent: .defaultIntent) {
            lastFrame = img
            onFrame?(img)
        }
    }

    /// controllers: the first connected game controller, read once per frame
    private func pollInput() {
        var m: UInt32 = 0
        if let pad = GCController.controllers().first?.extendedGamepad {
            if pad.dpad.up.isPressed || pad.leftThumbstick.up.value > 0.5 { m |= 1 << 4 }
            if pad.dpad.down.isPressed || pad.leftThumbstick.down.value > 0.5 { m |= 1 << 5 }
            if pad.dpad.left.isPressed || pad.leftThumbstick.left.value > 0.5 { m |= 1 << 6 }
            if pad.dpad.right.isPressed || pad.leftThumbstick.right.value > 0.5 { m |= 1 << 7 }
            if pad.buttonA.isPressed { m |= 1 << 0 }        // south = libretro B
            if pad.buttonB.isPressed { m |= 1 << 8 }        // east = libretro A
            if pad.buttonX.isPressed { m |= 1 << 1 }        // west = libretro Y
            if pad.buttonY.isPressed { m |= 1 << 9 }        // north = libretro X
            if pad.leftShoulder.isPressed { m |= 1 << 10 }
            if pad.rightShoulder.isPressed { m |= 1 << 11 }
            if pad.buttonMenu.isPressed { m |= 1 << 3 }
            if pad.buttonOptions?.isPressed == true { m |= 1 << 2 }
        }
        padMask = m
    }
}
