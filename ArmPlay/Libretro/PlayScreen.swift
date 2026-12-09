import SwiftUI
import UIKit
import GameController

/// A game, full screen: the picture, the touch pad, and a Close button. Controllers work too.
final class PlayViewController: UIViewController {
    private let game: Game
    private let sys: SystemInfo
    private var host: LibretroHost?
    private let screen = UIView()
    private let pad = TouchPadView()
    private var aspect: CGFloat = 4.0 / 3.0
    var onClose: (() -> Void)?

    init(game: Game, system: SystemInfo) { self.game = game; self.sys = system; super.init(nibName: nil, bundle: nil); modalPresentationStyle = .fullScreen }
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0x0B / 255, green: 0x0D / 255, blue: 0x12 / 255, alpha: 1)
        screen.layer.magnificationFilter = .nearest
        screen.layer.contentsGravity = .resizeAspect
        screen.backgroundColor = .black
        view.addSubview(screen)
        view.addSubview(pad)
        pad.configure(for: sys.id)
        pad.onChange = { [weak self] held in self?.host?.touchMask = held }
        pad.onAnalog = { [weak self] a in self?.host?.touchAnalog = a }
        pad.onMenu = { [weak self] in self?.openMenu() }
        pad.onHome = { [weak self] in self?.goHome() }
        pad.onHomeHold = { [weak self] in self?.showQuick() }
        startGame()
        // a controller's Home / Guide button opens the same menu
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in self?.hookController() }
        hookController()
    }
    private func hookController() {
        for c in GCController.controllers() {
            c.extendedGamepad?.buttonHome?.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed { DispatchQueue.main.async { guard let me = self, me.presentedViewController == nil else { return }; if me.menu == nil { me.openMenu() } else { me.closeMenu() } } }
            }
        }
        Rumble.shared.prepare()
    }

    private func startGame() {
        guard let fw = sys.core else { Log.note("play: no core for \(sys.title) yet"); return }
        let data = Library.dataDir(sys.id)
        let h = LibretroHost(frameworkName: fw, game: game.url, saveDir: data.appendingPathComponent("saves"), systemDir: data.appendingPathComponent("system"))
        h.onFrame = { [weak self] img in DispatchQueue.main.async { self?.screen.layer.contents = img } }
        h.onAspect = { [weak self] a in DispatchQueue.main.async { self?.aspect = a; self?.view.setNeedsLayout() } }
        host = h
        Log.note("play: \(game.title) on \(fw)")
        if !h.start() { Log.note("play: couldn't start \(game.title)"); host = nil; return }
        // where you left off (you went Home): the state saved then comes back
        if resumeOK, FileManager.default.fileExists(atPath: resumeURL.path) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self = self, let h = self.host else { return }
                if !h.loadState(from: self.resumeURL) { Log.note("play: couldn\u{2019}t go back to where you left off") }
            }
        }
    }
    /// the cores whose whole state is small enough to keep when you go Home (the Wii / GameCube's isn't)
    private var resumeOK: Bool { !["wii", "gc"].contains(sys.id) }
    private var resumeURL: URL { Library.dataDir(sys.id).appendingPathComponent("States/\(gameName).resume") }
    /// Home: ArmPlay's home screen; the game is saved where it is and comes back as it was
    @objc private func goHome() {
        if let h = host, resumeOK {
            try? FileManager.default.createDirectory(at: resumeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !h.saveState(to: resumeURL) { try? FileManager.default.removeItem(at: resumeURL) }
        }
        leave()
    }
    private var quick: QuickPanel?
    private func showQuick() {
        guard quick == nil, menu == nil, let h = host else { return }
        let items: [PlayMenuView.Item] = [
            PlayMenuView.Item(symbol: "speaker.wave.2.fill", title: { [weak self] in (self?.soundOn ?? true) ? "Sound: On" : "Sound: Off" }, action: { [weak self] in
                guard let s = self else { return }; s.soundOn.toggle(); h.setMuted(!s.soundOn || s.fast) }),
            PlayMenuView.Item(symbol: "forward.fill", title: { [weak self] in (self?.fast ?? false) ? "Fast forward: On" : "Fast forward: Off" }, action: { [weak self] in
                guard let s = self else { return }; s.fast.toggle(); h.speed = s.fast ? 3 : 1; h.setMuted(!s.soundOn || s.fast) }),
            PlayMenuView.Item(symbol: "iphone.radiowaves.left.and.right", title: { Rumble.enabled ? "Rumble: On" : "Rumble: Off" }, action: { Rumble.enabled.toggle() }),
            PlayMenuView.Item(symbol: "camera", title: { "Screenshot" }, action: { [weak self] in self?.screenshot() }),
        ]
        let q = QuickPanel(items: items)
        q.frame = view.bounds
        q.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        q.onClose = { [weak self] in self?.closeQuick() }
        view.addSubview(q)
        quick = q
        q.show()
    }
    private func closeQuick() {
        guard let q = quick else { return }
        quick = nil
        q.hide { q.removeFromSuperview() }
    }

    private var fast = false, soundOn = true
    private let note = UILabel()
    private func say(_ t: String) {
        note.text = "  " + t + "  "; note.font = .systemFont(ofSize: 14, weight: .semibold); note.textColor = .white
        note.backgroundColor = UIColor(white: 0, alpha: 0.65); note.layer.cornerRadius = 12; note.clipsToBounds = true
        note.sizeToFit(); note.frame.size.height = 26
        note.center = CGPoint(x: view.bounds.midX, y: max(view.safeAreaInsets.top, 8) + 24)
        view.addSubview(note); note.alpha = 1
        UIView.animate(withDuration: 0.4, delay: 1.6, options: []) { self.note.alpha = 0 }
    }
    private var gameName: String { game.url.deletingPathExtension().lastPathComponent }
    private func stateURL(_ slot: Int) -> URL { Library.dataDir(sys.id).appendingPathComponent("States/\(gameName).state\(slot)") }

    private var menu: PlayMenuView?

    /// the in-game menu (looks like Android's): the game waits while it's open
    @objc private func openMenu() {
        guard let h = host else { leave(); return }
        if menu != nil { return }
        h.setPaused(true)
        let items: [PlayMenuView.Item] = [
            PlayMenuView.Item(symbol: "play.fill", title: { "Resume" }, action: { [weak self] in self?.closeMenu() }),
            PlayMenuView.Item(symbol: "arrow.counterclockwise", title: { "Start over" }, action: { [weak self] in
                if let s = self { try? FileManager.default.removeItem(at: s.resumeURL) }
                h.reset(); self?.closeMenu(); self?.say("Back to the start (your in-game saves are kept)") }),
            PlayMenuView.Item(symbol: "camera", title: { "Screenshot" }, action: { [weak self] in self?.screenshot() }),
            PlayMenuView.Item(symbol: "forward.fill", title: { [weak self] in (self?.fast ?? false) ? "Fast forward: On" : "Fast forward: Off" }, action: { [weak self] in
                guard let s = self else { return }; s.fast.toggle(); h.speed = s.fast ? 3 : 1 }),
            PlayMenuView.Item(symbol: "speaker.wave.2.fill", title: { [weak self] in (self?.soundOn ?? true) ? "Sound: On" : "Sound: Off" }, action: { [weak self] in
                self?.soundOn.toggle() }),
            PlayMenuView.Item(symbol: "iphone.radiowaves.left.and.right", title: { Rumble.enabled ? "Rumble: On" : "Rumble: Off" }, action: { Rumble.enabled.toggle() }),
            PlayMenuView.Item(symbol: "rectangle.portrait.and.arrow.right", title: { "Quit" }, red: true, action: { [weak self] in
                if let s = self { try? FileManager.default.removeItem(at: s.resumeURL) }
                self?.leave() }),
        ]
        let m = PlayMenuView(gameName: game.title, items: items)
        m.frame = view.bounds
        m.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        m.slots = slotInfo()
        m.selected = 1
        m.onClose = { [weak self] in self?.closeMenu() }
        m.onSave = { [weak self] n in self?.saveSlot(n) }
        m.onLoad = { [weak self] n in self?.loadSlot(n) }
        m.onClear = { [weak self] n in self?.clearSlot(n) }
        view.addSubview(m)
        menu = m
        m.show()
    }
    private func closeMenu() {
        guard let m = menu, let h = host else { menu?.removeFromSuperview(); menu = nil; return }
        menu = nil
        m.hide { m.removeFromSuperview() }
        h.setPaused(false); h.setMuted(!soundOn || fast)
    }
    private func slotInfo() -> [PlayMenuView.Slot] {
        var out: [PlayMenuView.Slot] = []
        for n in 1...3 {
            let u = stateURL(n)
            let when = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            var t = "Empty"
            if let w = when { let f = RelativeDateTimeFormatter(); f.unitsStyle = .short; t = f.localizedString(for: w, relativeTo: Date()) }
            out.append(PlayMenuView.Slot(name: "Slot \(n)", time: t, image: when == nil ? nil : UIImage(contentsOfFile: u.path + ".png")))
        }
        return out
    }
    private func saveSlot(_ n: Int) {
        guard let h = host else { return }
        let u = stateURL(n)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if h.saveState(to: u) {
            if let cg = h.lastFrame {          // the slot's picture: the game as it was
                let img = UIImage(cgImage: cg)
                let size = CGSize(width: 360, height: max(1, 360 * img.size.height / max(1, img.size.width)))
                let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
                try? small.pngData()?.write(to: URL(fileURLWithPath: u.path + ".png"))
            }
            say("Saved to slot \(n)")
        } else { say("This game can\u{2019}t save states") }
        menu?.slots = slotInfo()
    }
    private func loadSlot(_ n: Int) {
        guard let h = host else { return }
        let u = stateURL(n)
        guard FileManager.default.fileExists(atPath: u.path) else { say("Slot \(n) is empty"); return }
        if h.loadState(from: u) { closeMenu(); say("Loaded slot \(n)") } else { say("Couldn\u{2019}t load that state") }
    }
    private func clearSlot(_ n: Int) {
        let u = stateURL(n)
        guard FileManager.default.fileExists(atPath: u.path) else { return }
        let a = UIAlertController(title: "Clear slot \(n)?", message: "The saved state in this slot will be deleted.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Clear", style: .destructive) { [weak self] _ in
            try? FileManager.default.removeItem(at: u); try? FileManager.default.removeItem(atPath: u.path + ".png")
            self?.menu?.slots = self?.slotInfo() ?? []; self?.say("Slot \(n) cleared") })
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(a, animated: true)
    }
    /// the picture as a PNG in Game Data > <console> > Screenshots (shows in the Files app)
    private func screenshot() {
        guard let cg = host?.lastFrame, let png = UIImage(cgImage: cg).pngData() else { say("Nothing to capture yet"); return }
        let dir = Library.dataDir(sys.id).appendingPathComponent("Screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = dir.appendingPathComponent("\(gameName) \(f.string(from: Date())).png")
        do { try png.write(to: url); say("Screenshot saved") } catch { say("Couldn\u{2019}t save the screenshot") }
    }

    @objc private func leave() {
        host?.stop(); host = nil
        onClose?()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds, sa = view.safeAreaInsets
        let landscape = b.width > b.height
        var area = b
        if !landscape { area = CGRect(x: 0, y: sa.top + 8, width: b.width, height: b.height * 0.5) }
        var w = area.width, h = w / aspect
        if h > area.height { h = area.height; w = h * aspect }
        screen.frame = CGRect(x: area.midX - w / 2, y: landscape ? area.midY - h / 2 : area.minY, width: w, height: h)
        pad.frame = b
        pad.safe = sa
        pad.setNeedsLayout()
        if let m = menu { view.bringSubviewToFront(m) }
        if let q = quick { view.bringSubviewToFront(q) }
    }
}

/// The on-screen controller, laid out as Android's: each console's own buttons (only the ones it really had), a D-pad or an analog stick
/// on the left, the face buttons on the right as on the real pad, Select / Start above them, the shoulders in the corners, Home at the
/// bottom left and the menu button at the bottom right. Everything is sized from one unit, so the buttons are true circles and the four
/// face buttons make a true diamond.
final class TouchPadView: UIView {
    var onChange: ((UInt32) -> Void)?
    var onAnalog: (([Int16]) -> Void)?
    var onMenu: (() -> Void)?
    var onHome: (() -> Void)?
    var onHomeHold: (() -> Void)?
    var safe: UIEdgeInsets = .zero

    // RetroPad button numbers
    private let bB = 0, bY = 1, bSel = 2, bSt = 3, bA = 8, bX = 9, bL = 10, bR = 11, bL2 = 12, bR2 = 13
    private struct Btn { var label: String; var key: Int; var x: CGFloat = 0, y: CGFloat = 0, r: CGFloat = 0 }   // key: RetroPad id; -1 menu; -2...-5 N64 C up, down, left, right; -6 home
    private var sys = ""
    private var stick = false
    private var face: [Btn] = [], shoulders: [Btn] = [], middle: [Btn] = [], cPad: [Btn] = []
    private var menuBtn = Btn(label: "\u{2261}", key: -1), homeBtn = Btn(label: "", key: -6)
    private var btns: [Btn] { face + shoulders + middle + cPad + [homeBtn, menuBtn] }
    private var dx: CGFloat = 0, dy: CGFloat = 0, dr: CGFloat = 0
    private var dirTouch: ObjectIdentifier?
    private var dirX: CGFloat = 0, dirY: CGFloat = 0
    private var owner: [ObjectIdentifier: Int] = [:]          // finger -> the button's key
    private var homeTimer: Timer?, homeHeld = false, bothTimer: Timer?
    private var homeScale: CGFloat = 1

    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = .clear }
    required init?(coder: NSCoder) { fatalError() }

    func configure(for id: String) {
        sys = id
        stick = ["n64", "psp", "3ds"].contains(id)
        switch id {
        case "nes", "gb", "gbc", "gba", "lynx", "ngp", "wswan", "atari7800": face = [Btn(label: "A", key: bA), Btn(label: "B", key: bB)]
        case "pce": face = [Btn(label: "I", key: bA), Btn(label: "II", key: bB)]
        case "sms", "gg": face = [Btn(label: "2", key: bA), Btn(label: "1", key: bB)]
        case "atari2600": face = [Btn(label: "FIRE", key: bB)]
        case "genesis", "md", "segacd": face = [Btn(label: "C", key: bA), Btn(label: "B", key: bB), Btn(label: "A", key: bY)]
        case "n64": face = [Btn(label: "A", key: bB), Btn(label: "B", key: bY)]
        case "psx", "psp": face = [Btn(label: "\u{25CB}", key: bA), Btn(label: "\u{2715}", key: bB), Btn(label: "\u{25B3}", key: bX), Btn(label: "\u{25A1}", key: bY)]
        case "arcade": face = [Btn(label: "1", key: bB), Btn(label: "2", key: bA), Btn(label: "3", key: bY), Btn(label: "4", key: bX)]
        default: face = [Btn(label: "A", key: bA), Btn(label: "B", key: bB), Btn(label: "X", key: bX), Btn(label: "Y", key: bY)]
        }
        switch id {
        case "snes", "gba", "ds": shoulders = [Btn(label: "L", key: bL), Btn(label: "R", key: bR)]
        case "n64": shoulders = [Btn(label: "L", key: bL), Btn(label: "R", key: bR), Btn(label: "Z", key: bL2)]
        case "psx": shoulders = [Btn(label: "L1", key: bL), Btn(label: "R1", key: bR), Btn(label: "L2", key: bL2), Btn(label: "R2", key: bR2)]
        case "psp": shoulders = [Btn(label: "L", key: bL), Btn(label: "R", key: bR)]
        case "3ds": shoulders = [Btn(label: "L", key: bL), Btn(label: "R", key: bR), Btn(label: "ZL", key: bL2), Btn(label: "ZR", key: bR2)]
        default: shoulders = []
        }
        switch id {
        case "atari2600": middle = [Btn(label: "SELECT", key: bSel), Btn(label: "RESET", key: bSt)]
        case "sms": middle = [Btn(label: "PAUSE", key: bSt)]
        case "gg", "ngp", "wswan", "n64", "genesis", "md", "segacd": middle = [Btn(label: "START", key: bSt)]
        case "pce": middle = [Btn(label: "SELECT", key: bSel), Btn(label: "RUN", key: bSt)]
        case "lynx": middle = [Btn(label: "OPT", key: bSel), Btn(label: "PAUSE", key: bSt)]
        case "arcade": middle = [Btn(label: "COIN", key: bSel), Btn(label: "START", key: bSt)]
        default: middle = [Btn(label: "SELECT", key: bSel), Btn(label: "START", key: bSt)]
        }
        cPad = id == "n64" ? [Btn(label: "C\u{25B2}", key: -2), Btn(label: "C\u{25BC}", key: -3), Btn(label: "C\u{25C0}", key: -4), Btn(label: "C\u{25B6}", key: -5)] : []
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // (the sides keep clear of the camera cut-out and the rounded corners)
        let ox = max(safe.left, 0), w = bounds.width - ox - max(safe.right, 0), h = bounds.height
        guard w > 0, h > 0 else { return }
        let u = min(w / 190, h / 100)
        dr = 17 * u; dx = ox + 24 * u + dr * 0.4; dy = h - 26 * u - dr * 0.3
        let fx = ox + w - 30 * u, fy = h - 30 * u, d = 13 * u, fr = 8.5 * u
        switch true {
        case face.count == 1: face[0].x = fx; face[0].y = fy; face[0].r = fr * 1.25
        case sys == "n64":
            face[0].x = fx - d * 0.2; face[0].y = fy + d * 0.55; face[0].r = fr * 1.1          // big A, B up and to its left
            face[1].x = fx - d * 1.6; face[1].y = fy - d * 0.25; face[1].r = fr
        case face.count == 2 && ["nes", "sms", "pce", "atari7800", "wswan"].contains(sys):          // side by side, level
            face[0].x = fx + d * 0.75; face[0].y = fy; face[0].r = fr
            face[1].x = fx - d * 1.15; face[1].y = fy; face[1].r = fr
        case face.count == 2:          // on a slant: B low-left, A high-right
            face[0].x = fx + d * 0.6; face[0].y = fy - d * 0.5; face[0].r = fr
            face[1].x = fx - d * 1.0; face[1].y = fy + d * 0.4; face[1].r = fr
        case face.count == 3:          // Genesis: A B C in a row, rising a little to C
            for i in 0..<3 { face[i].x = fx + d * 0.9 - CGFloat(i) * d * 1.45; face[i].y = fy - d * 0.3 + CGFloat(i) * d * 0.3; face[i].r = fr * 0.92 }
        default:          // the diamond: right, bottom, top, left, all the same distance from the middle
            face[0].x = fx + d; face[0].y = fy; face[0].r = fr
            face[1].x = fx; face[1].y = fy + d; face[1].r = fr
            face[2].x = fx; face[2].y = fy - d; face[2].r = fr
            face[3].x = fx - d; face[3].y = fy; face[3].r = fr
        }
        for i in shoulders.indices {
            let k = shoulders[i].key
            if k == bL { shoulders[i].x = ox + 16 * u; shoulders[i].y = 26 * u; shoulders[i].r = 8 * u }
            if k == bR { shoulders[i].x = ox + w - 16 * u; shoulders[i].y = 26 * u; shoulders[i].r = 8 * u }
            if k == bL2 { shoulders[i].x = ox + 16 * u; shoulders[i].y = 44 * u; shoulders[i].r = 7 * u }
            if k == bR2 { shoulders[i].x = ox + w - 16 * u; shoulders[i].y = 44 * u; shoulders[i].r = 7 * u }
        }
        let sy = dy - dr - 11 * u          // Select above the D-pad, Start above the face buttons
        if sys == "n64" { for i in middle.indices { middle[i].x = ox + w / 2 - 9 * u; middle[i].y = h - 8 * u; middle[i].r = 6 * u } }
        else if middle.count == 1 { middle[0].x = fx - d * 0.2; middle[0].y = sy; middle[0].r = 6 * u }
        else if middle.count == 2 { middle[0].x = dx; middle[0].y = sy; middle[0].r = 6 * u; middle[1].x = fx - d * 0.2; middle[1].y = sy; middle[1].r = 6 * u }
        if cPad.count == 4 {
            let cx = fx - d * 0.9, cy = fy - d * 2.6, cd = 7.5 * u, cr = 4.6 * u
            cPad[0].x = cx; cPad[0].y = cy - cd; cPad[0].r = cr
            cPad[1].x = cx; cPad[1].y = cy + cd; cPad[1].r = cr
            cPad[2].x = cx - cd; cPad[2].y = cy; cPad[2].r = cr
            cPad[3].x = cx + cd; cPad[3].y = cy; cPad[3].r = cr
        }
        // Home bottom left, the menu bottom right (the same distance from their corners)
        let s0 = h / 352; let ps = (w / s0 < 440) ? w / 440 : s0
        homeScale = ps
        homeBtn.x = ox + 34 * ps; homeBtn.y = h - 30 * ps; homeBtn.r = 17 * ps
        menuBtn.x = ox + w - 34 * ps; menuBtn.y = h - 30 * ps; menuBtn.r = 17 * ps
        setNeedsDisplay()
    }

    private let up = UIColor(white: 70 / 255, alpha: 0.55), down = UIColor(white: 150 / 255, alpha: 0.70)
    private let ink = UIColor(white: 1, alpha: 0.95)

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let heldKeys = Set(owner.values)
        if stick {
            UIColor(white: 70 / 255, alpha: 0.45).setFill(); UIBezierPath(ovalIn: CGRect(x: dx - dr, y: dy - dr, width: 2 * dr, height: 2 * dr)).fill()
            let kr = dr * 0.42, kx = dx + dirX * dr, ky = dy + dirY * dr
            UIColor(white: 150 / 255, alpha: 0.65).setFill(); UIBezierPath(ovalIn: CGRect(x: kx - kr, y: ky - kr, width: 2 * kr, height: 2 * kr)).fill()
        } else { drawDpad(c) }
        for b in btns {
            (heldKeys.contains(b.key) ? down : up).setFill()
            UIBezierPath(ovalIn: CGRect(x: b.x - b.r, y: b.y - b.r, width: 2 * b.r, height: 2 * b.r)).fill()
            if b.key == -6 { drawHome(c, b); continue }
            let size = b.r * (b.label.count > 2 ? 0.5 : 0.85)
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: ink]
            let sz = (b.label as NSString).size(withAttributes: a)
            (b.label as NSString).draw(at: CGPoint(x: b.x - sz.width / 2, y: b.y - sz.height / 2), withAttributes: a)
        }
    }
    /// a plus-shaped D-pad (arms a third as wide as long); a pressed arm lights up
    private func drawDpad(_ c: CGContext) {
        let r = dr * 0.9, t = r * 0.32, rr = r * 0.12
        let cross = UIBezierPath(roundedRect: CGRect(x: dx - t, y: dy - r, width: 2 * t, height: 2 * r), cornerRadius: rr)
        cross.append(UIBezierPath(roundedRect: CGRect(x: dx - r, y: dy - t, width: 2 * r, height: 2 * t), cornerRadius: rr))
        up.setFill(); cross.fill()
        c.saveGState(); cross.addClip()
        down.setFill()
        if dirY < -0.4 { UIRectFill(CGRect(x: dx - t, y: dy - r - rr, width: 2 * t, height: r + rr)) }
        if dirY > 0.4 { UIRectFill(CGRect(x: dx - t, y: dy, width: 2 * t, height: r + rr)) }
        if dirX < -0.4 { UIRectFill(CGRect(x: dx - r - rr, y: dy - t, width: r + rr, height: 2 * t)) }
        if dirX > 0.4 { UIRectFill(CGRect(x: dx, y: dy - t, width: r + rr, height: 2 * t)) }
        c.restoreGState()
    }
    /// Home: a hollow house
    private func drawHome(_ c: CGContext, _ b: Btn) {
        let s = homeScale, x = b.x, y = b.y
        let p = UIBezierPath()
        p.move(to: CGPoint(x: x, y: y - 6.75 * s)); p.addLine(to: CGPoint(x: x + 7.5 * s, y: y - 0.75 * s)); p.addLine(to: CGPoint(x: x + 6 * s, y: y - 0.75 * s))
        p.addLine(to: CGPoint(x: x + 6 * s, y: y + 6.75 * s)); p.addLine(to: CGPoint(x: x - 6 * s, y: y + 6.75 * s)); p.addLine(to: CGPoint(x: x - 6 * s, y: y - 0.75 * s))
        p.addLine(to: CGPoint(x: x - 7.5 * s, y: y - 0.75 * s)); p.close()
        p.lineWidth = 1.7 * s; p.lineJoinStyle = .round
        ink.setStroke(); p.stroke()
    }

    // MARK: touch
    private func button(at p: CGPoint) -> Btn? { btns.first { hypot(p.x - $0.x, p.y - $0.y) < $0.r * 1.35 } }

    private func output() {
        var m: UInt32 = 0
        for k in owner.values where k >= 0 { m |= 1 << UInt32(k) }
        var a: [Int16] = [0, 0, 0, 0]
        if stick { a[0] = Int16(max(-1, min(1, dirX)) * 32767); a[1] = Int16(max(-1, min(1, dirY)) * 32767) }
        else {
            if dirY < -0.4 { m |= 1 << 4 }; if dirY > 0.4 { m |= 1 << 5 }          // up, down
            if dirX < -0.4 { m |= 1 << 6 }; if dirX > 0.4 { m |= 1 << 7 }          // left, right
        }
        for k in owner.values {          // the N64's C buttons: the right stick pushed that way
            if k == -2 { a[3] = -32767 }; if k == -3 { a[3] = 32767 }; if k == -4 { a[2] = -32767 }; if k == -5 { a[2] = 32767 }
        }
        onChange?(m); onAnalog?(a)
        setNeedsDisplay()
    }
    private func setDir(_ p: CGPoint) {
        var nx = (p.x - dx) / dr, ny = (p.y - dy) / dr
        let m = hypot(nx, ny); if m > 1 { nx /= m; ny /= m }
        dirX = nx; dirY = ny
    }
    private func checkBoth() {
        bothTimer?.invalidate(); bothTimer = nil
        let v = Set(owner.values)
        guard v.contains(bSel), v.contains(bSt) else { return }
        bothTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            guard let s = self else { return }
            let v = Set(s.owner.values)
            if v.contains(s.bSel) && v.contains(s.bSt) { s.owner.removeAll(); s.output(); s.onMenu?() }          // Start and Select together: the menu
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let id = ObjectIdentifier(t), p = t.location(in: self)
            if dirTouch == nil, hypot(p.x - dx, p.y - dy) < dr * 1.5 { dirTouch = id; setDir(p) }
            else if let b = button(at: p) {
                if b.key == -1 { onMenu?() }
                else if b.key == -6 {
                    owner[id] = b.key; homeHeld = false
                    homeTimer?.invalidate()
                    homeTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
                        guard let s = self else { return }
                        s.homeHeld = true; s.owner = s.owner.filter { $0.value != -6 }; s.output(); s.onHomeHold?()
                    }
                } else { owner[id] = b.key }
            }
        }
        checkBoth(); output()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches where ObjectIdentifier(t) == dirTouch { setDir(t.location(in: self)) }
        output()
    }
    private func end(_ touches: Set<UITouch>) {
        for t in touches {
            let id = ObjectIdentifier(t)
            if id == dirTouch { dirTouch = nil; dirX = 0; dirY = 0 }
            if let k = owner.removeValue(forKey: id), k == -6 {
                homeTimer?.invalidate(); homeTimer = nil
                if !homeHeld { onHome?() }
                homeHeld = false
            }
        }
        checkBoth(); output()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches) }
}

struct PlayRepresentable: UIViewControllerRepresentable {
    let game: Game
    let system: SystemInfo
    let onClose: () -> Void
    func makeUIViewController(context: Context) -> PlayViewController {
        let vc = PlayViewController(game: game, system: system); vc.onClose = onClose; return vc
    }
    func updateUIViewController(_ vc: PlayViewController, context: Context) {}
}
