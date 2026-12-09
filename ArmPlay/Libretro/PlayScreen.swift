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
    private let close = UIButton(type: .system)
    private let home = UIButton(type: .system)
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
        // as on Android: a round menu button (top right) opens the menu with the save states; the round Home button (bottom left)
        // goes back to ArmPlay's home when tapped (the game is kept where it is) and opens the quick menu when held
        for (b, glyph, size) in [(close, "\u{2261}", CGFloat(26)), (home, "\u{2302}", CGFloat(26))] {
            b.setTitle(glyph, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: size, weight: .bold)
            b.setTitleColor(.white, for: .normal)
            b.backgroundColor = UIColor(white: 0.55, alpha: 0.6)
            b.layer.cornerRadius = 22
            view.addSubview(b)
        }
        close.addTarget(self, action: #selector(openMenu), for: .touchUpInside)
        home.addTarget(self, action: #selector(goHome), for: .touchUpInside)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(showQuick))
        hold.minimumPressDuration = 0.55
        home.addGestureRecognizer(hold)
        pad.layout = TouchPadView.layout(for: sys.id)
        pad.onChange = { [weak self] held in self?.host?.touchMask = held }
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
    @objc private func showQuick(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, quick == nil, menu == nil, let h = host else { return }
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
        home.frame = CGRect(x: max(12, sa.left + 8), y: b.height - max(8, sa.bottom) - 52, width: 44, height: 44)
        close.frame = CGRect(x: b.width - 44 - max(12, sa.right + 8), y: max(8, sa.top), width: 44, height: 44)
        view.bringSubviewToFront(home)
        view.bringSubviewToFront(close)
        if let m = menu { view.bringSubviewToFront(m) }
        if let q = quick { view.bringSubviewToFront(q) }
    }
}

/// the on-screen buttons: D-pad on the left, A/B/X/Y on the right, Select/Start in the middle, L/R above
final class TouchPadView: UIView {
    var onChange: ((UInt32) -> Void)?
    var safe: UIEdgeInsets = .zero
    /// which buttons this console has
    enum Layout { case two, twoShoulder, full }
    var layout: Layout = .full { didSet { setNeedsLayout() } }
    static func layout(for id: String) -> Layout {
        switch id {
        case "nes", "gb", "gbc", "atari2600", "atari7800", "lynx", "ngp", "wswan", "pce", "sms", "gg": return .two
        case "gba": return .twoShoulder
        default: return .full
        }
    }
    private struct Key { let id: UInt32; let label: String; var rect: CGRect }
    private var keys: [Key] = []
    private var down: [ObjectIdentifier: UInt32] = [:]
    private var held: UInt32 = 0

    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = .clear }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        let land = w > h
        let s: CGFloat = (layout == .full ? 1 : 1.25) * (land ? min(h * 0.17, 64) : min(w * 0.17, 64))           // a button's size
        let cx: CGFloat = land ? max(safe.left, 16) + s * 2.2 : w * 0.24
        let cy: CGFloat = land ? h * 0.66 : h * 0.78
        let ax: CGFloat = land ? w - max(safe.right, 16) - s * 2.2 : w * 0.76
        let ay: CGFloat = cy
        func r(_ x: CGFloat, _ y: CGFloat, _ k: CGFloat = 1) -> CGRect { CGRect(x: x - s * k / 2, y: y - s * k / 2, width: s * k, height: s * k) }
        keys = [
            Key(id: 4, label: "▲", rect: r(cx, cy - s * 1.05)), Key(id: 5, label: "▼", rect: r(cx, cy + s * 1.05)),
            Key(id: 6, label: "◀", rect: r(cx - s * 1.05, cy)), Key(id: 7, label: "▶", rect: r(cx + s * 1.05, cy)),
            Key(id: 8, label: "A", rect: r(ax + s * 0.7, ay - s * 0.35)), Key(id: 0, label: "B", rect: r(ax - s * 0.7, ay + s * 0.35)),
            Key(id: 9, label: "X", rect: r(ax - s * 0.2, ay - s * 1.25)), Key(id: 1, label: "Y", rect: r(ax - s * 1.5, ay - s * 0.7)),
            Key(id: 2, label: "Select", rect: CGRect(x: w / 2 - s * 1.5, y: h - max(safe.bottom, 12) - s * 0.9, width: s * 1.3, height: s * 0.6)),
            Key(id: 3, label: "Start", rect: CGRect(x: w / 2 + s * 0.2, y: h - max(safe.bottom, 12) - s * 0.9, width: s * 1.3, height: s * 0.6)),
            Key(id: 10, label: "L", rect: CGRect(x: max(safe.left, 16), y: land ? max(safe.top, 12) + 40 : h * 0.58, width: s * 1.5, height: s * 0.6)),
            Key(id: 11, label: "R", rect: CGRect(x: w - max(safe.right, 16) - s * 1.5, y: land ? max(safe.top, 12) + 40 : h * 0.58, width: s * 1.5, height: s * 0.6)),
        ]
        if layout != .full {          // two buttons: B on the left, A on the right and a little higher, as on the real pads
            keys = keys.filter { [4, 5, 6, 7, 8, 0, 2, 3].contains($0.id) || (layout == .twoShoulder && [10, 11].contains($0.id)) }
            for i in keys.indices {
                if keys[i].id == 8 { keys[i].rect = r(ax + s * 0.75, ay - s * 0.25, 1.15) }
                if keys[i].id == 0 { keys[i].rect = r(ax - s * 0.45, ay + s * 0.35, 1.15) }
            }
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        for k in keys {
            let on = held & (1 << k.id) != 0
            c.setFillColor(UIColor(white: 1, alpha: on ? 0.38 : 0.16).cgColor)
            let path = UIBezierPath(roundedRect: k.rect, cornerRadius: min(k.rect.width, k.rect.height) / 2)
            c.addPath(path.cgPath); c.fillPath()
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: UIColor(white: 1, alpha: 0.85)]
            let sz = (k.label as NSString).size(withAttributes: a)
            (k.label as NSString).draw(at: CGPoint(x: k.rect.midX - sz.width / 2, y: k.rect.midY - sz.height / 2), withAttributes: a)
        }
    }

    private func key(at p: CGPoint) -> UInt32? {
        var best: (UInt32, CGFloat)? = nil
        for k in keys {
            let big = k.rect.insetBy(dx: -10, dy: -10)
            if big.contains(p) {
                let d = hypot(p.x - k.rect.midX, p.y - k.rect.midY)
                if best == nil || d < best!.1 { best = (k.id, d) }
            }
        }
        return best?.0
    }

    private func refresh(_ touches: Set<UITouch>, ended: Bool) {
        for t in touches {
            let id = ObjectIdentifier(t)
            if ended || t.phase == .ended || t.phase == .cancelled { down[id] = nil }
            else if let k = key(at: t.location(in: self)) { down[id] = k } else { down[id] = nil }
        }
        var m: UInt32 = 0
        for v in down.values { m |= 1 << v }
        if m != held { held = m; onChange?(m); setNeedsDisplay() }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { refresh(touches, ended: false) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { refresh(touches, ended: false) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { refresh(touches, ended: true) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { refresh(touches, ended: true) }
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
