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
        close.setTitle("Menu", for: .normal)
        close.setTitleColor(.white, for: .normal)
        close.backgroundColor = UIColor(white: 1, alpha: 0.14)
        close.layer.cornerRadius = 16
        close.contentEdgeInsets = UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        close.addTarget(self, action: #selector(openMenu), for: .touchUpInside)
        view.addSubview(close)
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
                if pressed { DispatchQueue.main.async { if self?.presentedViewController == nil { self?.openMenu() } } }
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
        if !h.start() { Log.note("play: couldn't start \(game.title)"); host = nil }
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

    /// the in-game menu: the game waits while it's open
    @objc private func openMenu() {
        guard let h = host else { leave(); return }
        h.setPaused(true)
        let a = UIAlertController(title: game.title, message: nil, preferredStyle: .alert)
        func resume() { h.setPaused(false); h.setMuted(!self.soundOn || self.fast) }
        a.addAction(UIAlertAction(title: "Resume", style: .default) { _ in resume() })
        a.addAction(UIAlertAction(title: "Save state\u{2026}", style: .default) { _ in self.pickSlot(save: true) })
        a.addAction(UIAlertAction(title: "Load state\u{2026}", style: .default) { _ in self.pickSlot(save: false) })
        a.addAction(UIAlertAction(title: "Reset game", style: .default) { _ in h.reset(); resume(); self.say("Game reset") })
        a.addAction(UIAlertAction(title: "Screenshot", style: .default) { _ in self.screenshot(); resume() })
        a.addAction(UIAlertAction(title: fast ? "Fast forward: On" : "Fast forward: Off", style: .default) { _ in self.fast.toggle(); h.speed = self.fast ? 3 : 1; resume(); self.say(self.fast ? "Fast forward" : "Normal speed") })
        a.addAction(UIAlertAction(title: soundOn ? "Sound: On" : "Sound: Off", style: .default) { _ in self.soundOn.toggle(); resume() })
        a.addAction(UIAlertAction(title: Rumble.enabled ? "Rumble: On" : "Rumble: Off", style: .default) { _ in Rumble.enabled.toggle(); resume() })
        a.addAction(UIAlertAction(title: "Leave game", style: .destructive) { _ in self.leave() })
        present(a, animated: true)
    }
    private func pickSlot(save: Bool) {
        guard let h = host else { return }
        let a = UIAlertController(title: save ? "Save state" : "Load state", message: nil, preferredStyle: .alert)
        for slot in 1...3 {
            let u = stateURL(slot)
            let when = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).flatMap { $0 }
            let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short
            let label = "Slot \(slot)" + (when.map { " \u{2013} " + f.string(from: $0) } ?? " \u{2013} empty")
            if !save && when == nil { continue }
            a.addAction(UIAlertAction(title: label, style: .default) { _ in
                if save {
                    try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                    self.say(h.saveState(to: u) ? "Saved to slot \(slot)" : "This game can\u{2019}t save states")
                } else { self.say(h.loadState(from: u) ? "Loaded slot \(slot)" : "Couldn\u{2019}t load that state") }
                h.setPaused(false); h.setMuted(!self.soundOn || self.fast)
            })
        }
        a.addAction(UIAlertAction(title: "Back", style: .cancel) { _ in self.openMenu() })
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
        close.sizeToFit()
        close.frame.origin = CGPoint(x: b.width - close.frame.width - max(12, sa.right), y: max(8, sa.top))
        view.bringSubviewToFront(close)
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
