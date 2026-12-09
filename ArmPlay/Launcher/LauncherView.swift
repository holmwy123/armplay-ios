import UIKit

/// The whole ArmPlay screen, like ArmPlay on Android (same sizes, colours and layout). Everything is measured in u: 1u = 1/360 of the short side.
/// Moving things (the game cards, the Library, the Settings page) are layers the phone's graphics chip moves, so they glide at the screen's full speed;
/// the words, buttons and top bar are drawn by hand on a see-through layer on top, and only when they change.
final class LauncherView: UIView {
    // ---- what the controller (the view controller) hears from us
    var onPlay: ((Game) -> Void)?
    var onOptions: ((Game) -> Void)?
    var onPickList: ((String, [String], @escaping (Int) -> Void) -> Void)?
    var onOpenLog: (() -> Void)?
    var onOpenFiles: (() -> Void)?
    var onImport: (() -> Void)?
    var onImportFolder: (() -> Void)?
    var onWifi: (() -> Void)?
    var onHostParty: (() -> Void)?
    var onJoinParty: (() -> Void)?

    /// the see-through layer with the words, buttons and top bar
    final class HUD: UIView {
        unowned let o: LauncherView
        init(_ o: LauncherView) { self.o = o; super.init(frame: .zero); backgroundColor = .clear; isOpaque = false; isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ rect: CGRect) { o.drawHUD() }
    }
    /// one card (or heading) on the move: its picture, and the highlight ring that goes round the selected one
    final class Tile: CALayer {
        var img: UIImage?
        var ring: CALayer?
        override init() { super.init() }
        override init(layer: Any) { super.init(layer: layer) }
        required init?(coder: NSCoder) { fatalError() }
    }

    // ---- state
    private(set) var games: [Game] = []
    private var home: [Game] = []
    private var lib: [Game] = []
    private var tab = 0                    // 0 Home, 1 Library
    private var settingsOpen = false
    private var filter: String? = nil      // console id, or nil for everything
    /// consoles from newest to oldest, the same order as Android's (anything unknown at the end)
    static let sysOrder = ["pc", "steam", "android", "switch2", "switch", "ps5", "xsx", "ps4", "xone", "wiiu", "vita", "3ds", "ps3", "x360",
        "wii", "psp", "ds", "xbox", "ps2", "gc", "gba", "dc", "gbc", "n64", "psx", "saturn", "32x", "segacd", "gg", "snes", "gb", "genesis", "md",
        "pce", "sms", "nes", "ngp", "wswan", "lynx", "atari7800", "atari2600", "arcade"]
    private var sortMode = 1               // 0 A–Z, 1 console, 2 recent
    private var homeSel = 0
    private var libSel = 0
    private var scroll: CGFloat = 0        // Home row position, in cards
    private var homeVel: CGFloat = 0       // cards per second
    private var homeGoal: Int? = nil
    // a flick glides to the game it will land on: an ease-out that starts at the finger's speed and settles on it (the same as Android's)
    private var gliding = false
    private var glideFrom: CGFloat = 0, glideDist: CGFloat = 0, glideT: CGFloat = 0, glideDur: CGFloat = 0, glideTarget = 0, dragFrom = 0
    private var homeDrag = false
    private var tabX: CGFloat = 0
    private var tabXTarget: CGFloat = 0
    private var libY: CGFloat = 0
    private var libVel: CGFloat = 0
    private var libDrag = false
    private var bgCur: Game? = nil
    private var setCat = 0
    private var setY: CGFloat = 0
    private var setVel: CGFloat = 0
    private var setDrag = false
    private var toast: String? = nil
    private var toastUntil: CFTimeInterval = 0
    private var needsHud = true

    // ---- layers
    private let ground = UIView()
    private let colPrev = CALayer(), colCur = CALayer(), overlayL = CALayer()
    private let cardsHost = UIView()
    private let homeRoot = CALayer(), libRoot = CALayer()
    private var hud: HUD!
    private let setClip = CALayer(), setPageL = CALayer()
    private var homeTiles: [Int: Tile] = [:]
    private var libTiles: [Int: Tile] = [:]
    private var libHeads: [Int: Tile] = [:]
    private let nativeScale = UIScreen.main.scale

    // ---- layout numbers
    private var u: CGFloat = 3
    private var W: CGFloat = 0
    private var H: CGFloat = 0
    private var topH: CGFloat { 50 * u }
    private var barH: CGFloat { 44 * u }
    private var barLift: CGFloat { 5 * u }
    private var edge: CGFloat { max(18 * u, 22) }          // close to the screen's edges, like Android

    // ---- hit boxes (set while laying out and drawing)
    private var tabRects = [CGRect](repeating: .zero, count: 3)
    private var homeBtn = [CGRect](repeating: .zero, count: 2)
    private var homeCardRects: [Int: CGRect] = [:]
    private var libCardRects: [Int: CGRect] = [:]
    private var sortRect = CGRect.zero, filterRect = CGRect.zero
    private var settingsBack = CGRect.zero
    private var catRects: [CGRect] = []

    private struct LRow { var y: CGFloat; var header: String?; var start: Int; var count: Int }
    private var lrows: [LRow] = []
    private var libTotalH: CGFloat = 0

    private var link: CADisplayLink?
    private var cardCache: [String: UIImage] = [:]
    private var panStartScroll: CGFloat = 0
    private let tick = UIImpactFeedbackGenerator(style: .light)
    private let cs = CGColorSpaceCreateDeviceRGB()
    private let ACC1: UInt32 = 0xFF7C5CFF
    private let ACC2: UInt32 = 0xFF3AB7FF

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = argb(0xFF0B0D12)
        isMultipleTouchEnabled = false
        UIDevice.current.isBatteryMonitoringEnabled = true
        ground.backgroundColor = argb(0xFF0B0D12)
        addSubview(ground)
        colPrev.opacity = 0; colCur.opacity = 0
        ground.layer.addSublayer(colPrev); ground.layer.addSublayer(colCur); ground.layer.addSublayer(overlayL)
        addSubview(cardsHost)
        cardsHost.layer.addSublayer(homeRoot)
        libRoot.masksToBounds = true
        cardsHost.layer.addSublayer(libRoot)
        hud = HUD(self)
        hud.contentScaleFactor = nativeScale
        addSubview(hud)
        setClip.masksToBounds = true; setClip.isHidden = true
        setPageL.anchorPoint = .zero
        setClip.addSublayer(setPageL)
        hud.layer.addSublayer(setClip)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        lp.minimumPressDuration = 0.45
        addGestureRecognizer(lp)
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.needsHud = true; self?.hud.setNeedsDisplay() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { kick() }
    }

    // MARK: data
    func setGames(_ g: [Game]) {
        Art.shared.onNew = { [weak self] in self?.cardCache.removeAll(); self?.homeTiles.values.forEach { $0.img = nil }; self?.libTiles.values.forEach { $0.img = nil }; self?.kick() }
        Art.shared.fetchMissing(g)
        games = g
        rebuild()
        kick()
    }

    private func name(_ g: Game) -> String { g.title }
    private func sysName(_ g: Game) -> String { Systems.byId(g.systemId)?.title ?? g.systemId }

    private func rebuild() {
        let st = GameStats.shared
        let recent = games.filter { st.lastPlayed($0.id) > 0 }.sorted { st.lastPlayed($0.id) > st.lastPlayed($1.id) }
        let favs = games.filter { st.isFavorite($0.id) && st.lastPlayed($0.id) == 0 }
        let rest = games.filter { st.lastPlayed($0.id) == 0 && !st.isFavorite($0.id) }
        home = recent + favs + rest
        var l = games.filter { filter == nil || $0.systemId == filter }
        switch sortMode {
        case 0: l.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case 2: l.sort { st.lastPlayed($0.id) > st.lastPlayed($1.id) }
        default:
            let order = LauncherView.sysOrder
            l.sort {
                let a = order.firstIndex(of: $0.systemId) ?? 99, b = order.firstIndex(of: $1.systemId) ?? 99
                return a != b ? a < b : $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
        lib = l
        homeSel = min(homeSel, max(0, home.count))      // (the "All games" tile is one more than the games)
        libSel = min(libSel, max(0, lib.count - 1))
        scroll = CGFloat(homeSel); homeVel = 0; homeGoal = nil
        bgCur = home.indices.contains(homeSel) ? home[homeSel] : nil
        cardCache.removeAll(); setPageImg = nil
        homeTiles.values.forEach { $0.removeFromSuperlayer() }; homeTiles.removeAll()
        libTiles.values.forEach { $0.removeFromSuperlayer() }; libTiles.removeAll()
        libHeads.values.forEach { $0.removeFromSuperlayer() }; libHeads.removeAll()
        layoutLib()
        setGround(animated: false)
        needsHud = true
    }

    // MARK: sizes
    override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); setNeedsLayout() }
    override func layoutSubviews() {
        super.layoutSubviews()
        W = bounds.width; H = bounds.height
        u = min(H / 360, W / 640)
        ground.frame = bounds; cardsHost.frame = bounds; hud.frame = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true)
        colPrev.frame = bounds; colCur.frame = bounds; overlayL.frame = bounds
        overlayL.contents = overlayImage().cgImage; overlayL.contentsScale = nativeScale
        homeRoot.frame = bounds
        let gy = topH + libHeaderGap
        libRoot.frame = CGRect(x: 0, y: gy, width: W, height: max(0, H - gy))
        CATransaction.commit()
        cardCache.removeAll(); setPageImg = nil; overlayImg = nil
        homeTiles.values.forEach { $0.removeFromSuperlayer() }; homeTiles.removeAll()
        libTiles.values.forEach { $0.removeFromSuperlayer() }; libTiles.removeAll()
        libHeads.values.forEach { $0.removeFromSuperlayer() }; libHeads.removeAll()
        layoutLib()
        needsHud = true
        kick()
    }
    private var cardH: CGFloat { min(215 * u, min((H - barH - topH) * 0.64, H - barH - 8 * u - topH - 84 * u)) * 0.84 }          // square cards, like Android's default (a bit smaller)
    private var cardW: CGFloat { cardH }
    private let libCols = 5
    private var libGap: CGFloat { 22 * u }
    private var libSide: CGFloat { max(edge, 26 * u, safeAreaInsets.left + 12 * u) }
    private var libCardW: CGFloat { (W - 2 * libSide - CGFloat(libCols - 1) * libGap) / CGFloat(libCols) }
    private var libCardH: CGFloat { libCardW }
    private var libX0: CGFloat { (W - (CGFloat(libCols) * libCardW + CGFloat(libCols - 1) * libGap)) / 2 }
    private var libRowH: CGFloat { libCardH + libGap + 24 * u }
    private var libHdrH: CGFloat { 38 * u }
    private var libHeaderGap: CGFloat { 4 * u }

    private func layoutLib() {
        guard W > 0 else { return }
        var rows: [LRow] = []; var y: CGFloat = 0; var i = 0
        let sections = sortMode == 1 && filter == nil
        while i < lib.count {
            var end = lib.count
            if sections {
                let s = lib[i].systemId; end = i
                while end < lib.count && lib[end].systemId == s { end += 1 }
                rows.append(LRow(y: y, header: "\(Systems.byId(s)?.title ?? s)\u{0}\(end - i)", start: -1, count: 0)); y += libHdrH
            }
            var k = i
            while k < end { let c = min(libCols, end - k); rows.append(LRow(y: y, header: nil, start: k, count: c)); y += libRowH; k += c }
            i = end
        }
        lrows = rows; libTotalH = y
        libY = max(0, min(libY, maxLibY))
    }
    private var maxLibY: CGFloat { max(0, libTotalH - (H - topH - libHeaderGap) + 60 * u) }

    // MARK: the loop (only while something moves)
    private func kick() {
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(step(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
        }
        layoutAll()
        if needsHud { needsHud = false; hud.setNeedsDisplay() }
    }

    /// a flick: it glides and slows; past an end it stretches and springs back (like Android). pos and vel are in points and points per second.
    private func phys(_ pos: inout CGFloat, _ vel: inout CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ f: CGFloat) -> Bool {
        let dt = f / 60
        if pos < lo || pos > hi {
            let b = pos < lo ? lo : hi
            vel *= pow(0.5, f); pos += vel * dt; pos += (b - pos) * min(1, 0.16 * f)
            if abs(pos - b) < 0.3 && abs(vel) < 8 { pos = b; vel = 0; return false }
            return true
        }
        if abs(vel) > 14 { pos += vel * dt; vel *= pow(0.95, f); return true }
        vel = 0; return false
    }

    @objc private func step(_ l: CADisplayLink) {
        let dtRaw = CGFloat(l.targetTimestamp - l.timestamp)
        let dt = dtRaw > 0 ? min(dtRaw, 0.05) : 1 / 60
        let f = dt * 60
        var moving = false
        let n = homeCount
        if tab == 0 && !homeDrag && !settingsOpen {
            if gliding {
                glideT += dt
                let k = min(1, glideT / glideDur), inv = 1 - k
                scroll = glideFrom + glideDist * (1 - inv * inv * inv)
                if k >= 1 { scroll = CGFloat(glideTarget); gliding = false }
                moving = true
            } else if let g = homeGoal {
                let diff = CGFloat(g) - scroll
                if abs(diff) > 0.0008 { scroll += diff * (1 - pow(0.8, f)); moving = true } else { scroll = CGFloat(g); homeGoal = nil }
            } else if abs(homeVel) > 1.0 {
                scroll += homeVel * dt; homeVel *= exp(-3.0 * dt)
                if scroll < 0 || scroll > CGFloat(n - 1) { scroll = max(0, min(CGFloat(n - 1), scroll)); homeVel = 0 }
                moving = true
            } else {
                homeVel = 0
                let t = scroll.rounded(), diff = t - scroll
                if abs(diff) > 0.0008 { scroll += diff * (1 - pow(0.8, f)); moving = true } else { scroll = t }
            }
            syncSel()
        }
        let dtab = tabXTarget - tabX
        if abs(dtab) > 0.002 { tabX += dtab * (1 - pow(0.75, f)); moving = true; needsHud = true } else if tabX != tabXTarget { tabX = tabXTarget; needsHud = true }
        if settingsOpen && !setDrag { if phys(&setY, &setVel, 0, spMax, f) { moving = true } }
        if tab == 1 && !libDrag && !settingsOpen { if phys(&libY, &libVel, 0, maxLibY, f) { moving = true } }
        if bootAt > 0 { moving = true; needsHud = true }
        if toast != nil { if CACurrentMediaTime() > toastUntil { toast = nil }; moving = true; needsHud = true }
        layoutAll()
        if needsHud { needsHud = false; hud.setNeedsDisplay() }
        if !moving { link?.invalidate(); link = nil }
    }

    /// the selected game follows the row's position
    private func syncSel() {
        let near = max(0, min(homeCount - 1, Int(scroll.rounded())))
        if near != homeSel {
            homeSel = near
            bgCur = home.indices.contains(near) ? home[near] : nil
            setGround(animated: true); tick.impactOccurred(intensity: 0.5); needsHud = true
        }
    }

    private func layoutAll() {
        guard W > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let ho = Float(max(0, min(1, 1 - tabX * 2))), lo = Float(max(0, min(1, tabX * 2 - 1)))
        homeRoot.opacity = ho; homeRoot.isHidden = settingsOpen || ho < 0.01
        libRoot.opacity = lo; libRoot.isHidden = settingsOpen || lo < 0.01
        if !homeRoot.isHidden { layoutHome() }
        if !libRoot.isHidden { layoutLibTiles() }
        layoutSettingsLayers()
        CATransaction.commit()
    }

    // MARK: the ground (the game's colour, and the dark fades over it)
    private var overlayImg: UIImage?
    private func overlayImage() -> UIImage {
        if let i = overlayImg { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = nativeScale
        let size = bounds.size
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            let all = CGRect(origin: .zero, size: size)
            argb(0xE0000000).setFill(); UIRectFill(all)
            vGradient(all, [argb(0x00000000), argb(0x1A000000), argb(0x73000000), argb(0xE6000000)], [0, 0.3, 0.65, 1])
            hGradient(CGRect(x: 0, y: 0, width: size.width * 0.70, height: size.height), [argb(0x40000000), argb(0x1A000000), argb(0x00000000)], [0, 0.4, 1])
        }
        overlayImg = img
        return img
    }
    /// the colour behind everything follows the selected game, fading from the last one
    private func setGround(animated: Bool) {
        let new = bgCur.map { argb(systemColor($0.systemId)).withAlphaComponent(150.0 / 255).cgColor }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        colPrev.backgroundColor = colCur.backgroundColor; colPrev.opacity = colCur.opacity > 0 ? 1 : 0
        colCur.backgroundColor = new
        colCur.removeAllAnimations()
        colCur.opacity = new == nil ? 0 : 1
        CATransaction.commit()
        if animated && new != nil {
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.25
            colCur.add(a, forKey: "fade")
            let b = CABasicAnimation(keyPath: "opacity"); b.fromValue = 1; b.toValue = 0; b.duration = 0.25
            CATransaction.begin(); CATransaction.setDisableActions(true); colPrev.opacity = 0; CATransaction.commit()
            colPrev.add(b, forKey: "fade")
        } else { CATransaction.begin(); CATransaction.setDisableActions(true); colPrev.opacity = 0; CATransaction.commit() }
    }

    // MARK: drawing helpers
    private var ctx: CGContext { UIGraphicsGetCurrentContext()! }
    private func rrect(_ r: CGRect, _ rad: CGFloat, _ c: UIColor) {
        c.setFill(); UIBezierPath(roundedRect: r, cornerRadius: min(rad, min(r.width, r.height) / 2)).fill()
    }
    private func rect(_ r: CGRect, _ c: UIColor) { c.setFill(); UIBezierPath(rect: r).fill() }
    private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: UIColor) {
        c.setFill(); UIBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }
    private func font(_ size: CGFloat, _ w: UIFont.Weight) -> UIFont { UIFont.systemFont(ofSize: size, weight: w) }
    private func measure(_ s: String, _ f: UIFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
    /// text with its baseline at y; align 0 left, 1 centre, 2 right
    private func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ f: UIFont, _ c: UIColor, align: Int = 0, shadow: Bool = false) {
        var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: c]
        if shadow {
            let sh = NSShadow(); sh.shadowColor = UIColor(white: 0, alpha: 0.55); sh.shadowBlurRadius = 6 * u; sh.shadowOffset = CGSize(width: 0, height: 1.5 * u)
            attrs[.shadow] = sh
        }
        let w = (s as NSString).size(withAttributes: [.font: f]).width
        let left = align == 0 ? x : (align == 1 ? x - w / 2 : x - w)
        (s as NSString).draw(at: CGPoint(x: left, y: y - f.ascender), withAttributes: attrs)
    }
    private var ellipCache: [String: String] = [:]
    private func ellipsize(_ s: String, _ f: UIFont, _ w: CGFloat) -> String {
        let key = "\(s)|\(Int(w))|\(Int(f.pointSize * 10))"
        if let c = ellipCache[key] { return c }
        var out = s
        if measure(s, f) > w {
            var t = s
            while t.count > 1 && measure(t + "…", f) > w { t.removeLast() }
            out = t + "…"
        }
        if ellipCache.count > 3000 { ellipCache.removeAll() }
        ellipCache[key] = out
        return out
    }
    private func wrap(_ s: String, _ w: CGFloat, _ f: UIFont, _ maxLines: Int) -> [String] {
        var lines: [String] = []; var line = ""
        for wd in s.split(separator: " ") {
            let t = line.isEmpty ? String(wd) : line + " " + wd
            if measure(t, f) > w && !line.isEmpty { lines.append(line); line = String(wd) } else { line = t }
        }
        if !line.isEmpty { lines.append(line) }
        var out = Array(lines.prefix(maxLines))
        if lines.count > maxLines { out[maxLines - 1] = lines.suffix(from: maxLines - 1).joined(separator: " ") }
        return out.map { ellipsize($0, f, w) }
    }
    private func vGradient(_ r: CGRect, _ colors: [UIColor], _ locs: [CGFloat]) {
        guard let g = CGGradient(colorsSpace: cs, colors: colors.map { $0.cgColor } as CFArray, locations: locs) else { return }
        let c = ctx; c.saveGState(); c.clip(to: r)
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    private func hGradient(_ r: CGRect, _ colors: [UIColor], _ locs: [CGFloat]) {
        guard let g = CGGradient(colorsSpace: cs, colors: colors.map { $0.cgColor } as CFArray, locations: locs) else { return }
        let c = ctx; c.saveGState(); c.clip(to: r)
        c.drawLinearGradient(g, start: CGPoint(x: r.minX, y: 0), end: CGPoint(x: r.maxX, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    /// the highlight: purple at the top fading to blue at the bottom
    private func accentRing(_ r: CGRect, _ rad: CGFloat, _ width: CGFloat) {
        guard let g = CGGradient(colorsSpace: cs, colors: [argb(ACC1).cgColor, argb(ACC2).cgColor] as CFArray, locations: [0, 1]) else { return }
        let c = ctx; c.saveGState()
        c.addPath(UIBezierPath(roundedRect: r, cornerRadius: rad).cgPath)
        c.setLineWidth(width); c.replacePathWithStrokedPath(); c.clip()
        // (extended past both ends: the stroke runs half its width above and below the path's own top and bottom, and without these it was never painted there,
        // which is what cut the highlight's top and bottom lines off)
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    private func outline(_ r: CGRect, _ rad: CGFloat) {
        accentRing(r.insetBy(dx: -2.5 * u, dy: -2.5 * u), rad + 2.5 * u, 2.5 * u)
    }
    private func pill(_ r: CGRect, _ label: String, primary: Bool) {
        rrect(r, r.height / 2, primary ? .white : argb(0x38FFFFFF))
        let f = font(r.height < 30 * u ? 13 * u : 15 * u, .medium)
        text(label, r.midX, r.midY + f.pointSize * 0.35, f, primary ? argb(0xFF101218) : .white, align: 1)
    }
    private func floatPill(_ r: CGRect, _ label: String) {
        rrect(r, r.height / 2, argb(0xF01C1F27))
        argb(0x24FFFFFF).setStroke()
        let p = UIBezierPath(roundedRect: r, cornerRadius: r.height / 2); p.lineWidth = 1 * u; p.stroke()
        text(label, r.left + 15 * u, r.midY + 4.6 * u, font(13 * u, .medium), .white)
    }

    // MARK: top bar
    private let logoDpad: UIBezierPath = {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: -17.2, y: -9.5)); p.addQuadCurve(to: CGPoint(x: -15.9, y: -10.8), controlPoint: CGPoint(x: -17.2, y: -10.8))
        p.addLine(to: CGPoint(x: -11.3, y: -10.8)); p.addQuadCurve(to: CGPoint(x: -10, y: -9.5), controlPoint: CGPoint(x: -10, y: -10.8))
        p.addLine(to: CGPoint(x: -10, y: -3.6)); p.addLine(to: CGPoint(x: -4.9, y: -3.6))
        p.addQuadCurve(to: CGPoint(x: -3.6, y: -2.3), controlPoint: CGPoint(x: -3.6, y: -3.6))
        p.addLine(to: CGPoint(x: -3.6, y: 2.3)); p.addQuadCurve(to: CGPoint(x: -4.9, y: 3.6), controlPoint: CGPoint(x: -3.6, y: 3.6))
        p.addLine(to: CGPoint(x: -10, y: 3.6)); p.addLine(to: CGPoint(x: -10, y: 9.5))
        p.addQuadCurve(to: CGPoint(x: -11.3, y: 10.8), controlPoint: CGPoint(x: -10, y: 10.8))
        p.addLine(to: CGPoint(x: -15.9, y: 10.8)); p.addQuadCurve(to: CGPoint(x: -17.2, y: 9.5), controlPoint: CGPoint(x: -17.2, y: 10.8))
        p.addLine(to: CGPoint(x: -17.2, y: 3.6)); p.addLine(to: CGPoint(x: -22.3, y: 3.6))
        p.addQuadCurve(to: CGPoint(x: -23.6, y: 2.3), controlPoint: CGPoint(x: -23.6, y: 3.6))
        p.addLine(to: CGPoint(x: -23.6, y: -2.3)); p.addQuadCurve(to: CGPoint(x: -22.3, y: -3.6), controlPoint: CGPoint(x: -23.6, y: -3.6))
        p.addLine(to: CGPoint(x: -17.2, y: -3.6)); p.close()
        return p
    }()
    private func drawLogo(_ cx: CGFloat, _ cy: CGFloat, _ s: CGFloat) {
        rrect(CGRect(x: cx - s, y: cy - s * 0.58, width: 2 * s, height: 1.16 * s), s * 0.3, .white)
        let k = s / 30
        let c = ctx; c.saveGState(); c.translateBy(x: cx, y: cy); c.scaleBy(x: k, y: k)
        argb(0xFF0B0D12).setFill(); logoDpad.fill(); c.restoreGState()
        circle(cx + 10.11 * k, cy + 1.82 * k, 3.9 * k, argb(0xFF0B0D12))
        circle(cx + 20.49 * k, cy - 3.02 * k, 3.9 * k, argb(0xFF0B0D12))
    }
    private func drawGear(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
        let p = UIBezierPath(); let n = 240
        for k in 0...n {
            let a = Double(k) * 2 * Double.pi / Double(n)
            let t = cos(8 * a)
            let rr = Double(r) * (t > 0.30 ? 1.0 : (t > 0 ? 0.81 + 0.19 * (t / 0.30) : 0.81))
            let pt = CGPoint(x: rr * cos(a), y: rr * sin(a))
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.close()
        p.append(UIBezierPath(ovalIn: CGRect(x: -r * 0.35, y: -r * 0.35, width: r * 0.7, height: r * 0.7)))
        let c = ctx; c.saveGState(); c.translateBy(x: cx, y: cy)
        let k = 1 - 0.85 * u / r; c.scaleBy(x: k, y: k)
        UIColor.white.setStroke(); p.lineWidth = 1.7 * u; p.lineJoinStyle = .round; p.stroke()
        c.restoreGState()
    }
    private func drawBatteryPill(_ x: CGFloat, _ cy: CGFloat, _ pct: Int, _ chg: Bool) {
        let w = 25 * u, h = 12.5 * u, r = 4 * u
        let body = CGRect(x: x, y: cy - h / 2, width: w, height: h)
        rrect(body, r, argb(0x59FFFFFF))
        rrect(CGRect(x: x + w + 0.9 * u, y: cy - h * 0.2, width: 1.5 * u, height: h * 0.4), 0.8 * u, argb(0x59FFFFFF))
        let col: UIColor = (pct <= 20 && !chg) ? argb(0xFFFF453A) : (chg ? argb(0xFF34C759) : .white)
        let fw = w * CGFloat(max(0, min(100, pct))) / 100
        let c = ctx; c.saveGState(); c.clip(to: CGRect(x: x, y: cy - h / 2, width: fw, height: h))
        rrect(body, r, col); c.restoreGState()
        let f = font(9.5 * u, .bold); let s = "\(pct)"; let ty = cy + 3.4 * u
        if col == .white {
            c.saveGState(); c.clip(to: CGRect(x: x, y: cy - h / 2, width: fw, height: h)); text(s, x + w / 2, ty, f, argb(0xFF101218), align: 1); c.restoreGState()
            c.saveGState(); c.clip(to: CGRect(x: x + fw, y: cy - h / 2, width: w - fw, height: h)); text(s, x + w / 2, ty, f, .white, align: 1); c.restoreGState()
        } else { text(s, x + w / 2, ty, f, .white, align: 1) }
    }

    private static let clockFmt: DateFormatter = { let d = DateFormatter(); d.dateFormat = "h:mm"; return d }()
    private func drawTopBar() {
        let cy = topH / 2 + 2 * u
        let lx = max(16 * u, edge)
        drawLogo(lx + 13 * u, cy, 13 * u)
        let nf = font(21 * u, .bold)
        text("ArmPlay", lx + 31 * u, cy + 7.5 * u, nf, .white)
        let nameEnd = lx + 31 * u + measure("ArmPlay", nf)
        let gx = W - max(16 * u, edge) - 13 * u
        tabRects[2] = CGRect(x: gx - 18 * u, y: cy - 18 * u, width: 36 * u, height: 36 * u)
        drawGear(gx, cy, 11 * u)
        var rx = gx - 26 * u
        let lvl = UIDevice.current.batteryLevel
        if lvl >= 0 {
            let chg = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
            drawBatteryPill(rx - 25 * u, cy, Int((lvl * 100).rounded()), chg)
            rx -= 25 * u + 2.4 * u + 8 * u
        }
        let clock = LauncherView.clockFmt.string(from: Date())
        let cf = font(14.5 * u, .semibold)
        text(clock, rx, cy + 5 * u, cf, .white, align: 2)
        rx -= measure(clock, cf)
        let labels = ["Home", "Library"]
        let tf = font(16 * u, .medium)
        let tw0 = measure(labels[0], tf) + 32 * u, tw1 = measure(labels[1], tf) + 32 * u
        let tabsW = tw0 + tw1 + 8 * u
        var x = W / 2 - tabsW / 2
        x = min(x, rx - 18 * u - tabsW); x = max(x, nameEnd + 18 * u)
        tabRects[0] = CGRect(x: x, y: cy - 17 * u, width: tw0, height: 34 * u)
        tabRects[1] = CGRect(x: x + tw0 + 8 * u, y: cy - 17 * u, width: tw1, height: 34 * u)
        let bg = CGRect(x: tabRects[0].minX - 5 * u, y: tabRects[0].minY - 5 * u, width: tabsW + 10 * u, height: 44 * u)
        rrect(bg, bg.height / 2, argb(0x47000000))
        let a = tabRects[0], b = tabRects[1]
        let slide = CGRect(x: a.minX + (b.minX - a.minX) * tabX, y: a.minY, width: a.width + (b.width - a.width) * tabX, height: a.height)
        rrect(slide, 17 * u, argb(0x29FFFFFF))
        let active = tab
        for i in 0..<2 {
            text(labels[i], tabRects[i].midX, cy + 5.5 * u, tf, (active == i && !settingsOpen) ? .white : argb(0xB3FFFFFF), align: 1)
        }
    }

    // MARK: cards (drawn once into a picture, then placed)
    private func cardImage(_ g: Game, _ w: CGFloat, _ h: CGFloat) -> UIImage {
        let key = "\(g.id)|\(Int(w))|\(Int(h))|\(Art.shared.image(g) == nil ? 0 : 1)"
        if let i = cardCache[key] { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = nativeScale
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { _ in
            let rad = 8 * u
            if let art = Art.shared.image(g) {          // box art: filled in, cropped to the card
                let c0 = ctx; c0.saveGState()
                c0.addPath(UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerRadius: rad).cgPath); c0.clip()
                let k0 = max(w / art.size.width, h / art.size.height)
                let dw = art.size.width * k0, dh = art.size.height * k0
                art.draw(in: CGRect(x: (w - dw) / 2, y: (h - dh) / 2, width: dw, height: dh))
                c0.restoreGState()
                if GameStats.shared.isFavorite(g.id) { let c1 = ctx; c1.saveGState(); c1.scaleBy(x: w / (100 * u), y: w / (100 * u)); drawStar(100 * u - 18 * u, 18 * u, 10 * u); c1.restoreGState() }
                return
            }
            rrect(CGRect(x: 0, y: 0, width: w, height: h), rad, darken(systemColor(g.systemId), 0.55))
            let bw = 100 * u, k = w / bw, bh = h / k
            let c = ctx; c.saveGState(); c.scaleBy(x: k, y: k)
            rect(CGRect(x: 0, y: bh * 0.84, width: bw, height: 1.5 * u), argb(0x22FFFFFF))
            let f = font(11.5 * u, .bold)
            let lines = wrap(name(g), bw * 0.84, f, 3)
            for (i, l) in lines.enumerated() { text(l, bw / 2, bh * 0.42 + CGFloat(i) * f.pointSize * 1.2, f, .white, align: 1) }
            let sf = font(7.5 * u, .medium)
            text(ellipsize(sysName(g).uppercased(), sf, bw * 0.9), bw / 2, bh * 0.93, sf, argb(0xB3FFFFFF), align: 1)
            if GameStats.shared.isFavorite(g.id) { drawStar(bw - 18 * u, 18 * u, 10 * u) }
            c.restoreGState()
        }
        cardCache[key] = img
        return img
    }
    private func allTileImage(_ w: CGFloat, _ h: CGFloat) -> UIImage {
        let key = "all|\(Int(w))|\(Int(h))"
        if let i = cardCache[key] { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = nativeScale
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { _ in
            rrect(CGRect(x: 0, y: 0, width: w, height: h), 8 * u, argb(0x40FFFFFF))
            let labelH = w * 0.15
            let box = min(w * 0.66, h - labelH - w * 0.20)
            let s = box * 0.44, g = box - 2 * s
            let x0 = (w - box) / 2, y0 = (h - labelH - box) / 2 + w * 0.02
            for i in 0..<2 { for j in 0..<2 {
                rrect(CGRect(x: x0 + CGFloat(i) * (s + g), y: y0 + CGFloat(j) * (s + g), width: s, height: s), s * 0.24, .white)
            } }
            text("All Games", w / 2, h - w * 0.085, font(min(w / 10.5, 20 * u), .bold), .white, align: 1)
        }
        cardCache[key] = img
        return img
    }
    private func drawStar(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
        let p = UIBezierPath()
        for i in 0..<10 {
            let rr = i % 2 == 0 ? r : r * 0.45
            let a = -Double.pi / 2 + Double(i) * Double.pi / 5
            let pt = CGPoint(x: cx + rr * CGFloat(cos(a)), y: cy + rr * CGFloat(sin(a)))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.close(); argb(0xFFFFC93C).setFill(); p.fill()
    }

    // MARK: tiles (cards and headings on the move)
    private func makeTile(_ parent: CALayer, ring: Bool) -> Tile {
        let t = Tile(); t.contentsScale = nativeScale
        if ring { let r = CALayer(); r.contentsScale = nativeScale; r.isHidden = true; t.addSublayer(r); t.ring = r }
        parent.addSublayer(t)
        return t
    }
    private func setImg(_ t: Tile, _ img: UIImage) {
        if t.img !== img { t.img = img; t.contents = img.cgImage; t.contentsScale = img.scale }
    }
    private func ringImage(_ w: CGFloat, _ h: CGFloat) -> UIImage {
        let key = "ring|\(Int(w))|\(Int(h))"
        if let i = cardCache[key] { return i }
        let m = 10 * u
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = nativeScale
        let img = UIGraphicsImageRenderer(size: CGSize(width: w + 2 * m, height: h + 2 * m), format: fmt).image { _ in
            accentRing(CGRect(x: m - 2.6 * u, y: m - 2.6 * u, width: w + 5.2 * u, height: h + 5.2 * u), 10.6 * u, 3.2 * u)
        }
        cardCache[key] = img
        return img
    }
    private func setRing(_ t: Tile, show: Bool, _ w: CGFloat, _ h: CGFloat) {
        guard let r = t.ring else { return }
        r.isHidden = !show
        if show { let m = 10 * u; r.frame = CGRect(x: -m, y: -m, width: w + 2 * m, height: h + 2 * m); r.contents = ringImage(w, h).cgImage }
    }

    // MARK: Home (the row: the selected game at the left, the rest following)
    private var homeCount: Int { home.count + 1 }            // the games + "All Games"
    private func rowLeft(_ base: CGFloat) -> CGFloat { max(edge + base * 0.16, max(safeAreaInsets.left, safeAreaInsets.top) + 14 * u) }          // only a sliver of the game before shows; never under the camera
    private func detail(_ g: Game) -> String {
        var parts = [sysName(g)]
        let m = GameStats.shared.minutes(g.id)
        if m > 0 { parts.append(playTimeText(m)) }
        let lp = GameStats.shared.lastPlayed(g.id)
        if lp > 0 { parts.append(agoText(lp)) }
        return parts.joined(separator: " \u{2022} ")
    }

    private func layoutHome() {
        homeCardRects.removeAll()
        if games.isEmpty { homeTiles.values.forEach { $0.removeFromSuperlayer() }; homeTiles.removeAll(); return }
        let cw = cardW, ch = cardH, n = homeCount
        let cy = (H - barH - 14 * u) - ch / 2
        let sp = cw * 0.92, left = rowLeft(cw)
        var seen = Set<Int>()
        for i in 0..<n {
            let d = CGFloat(i) - scroll
            if abs(d) > 9 { continue }
            let e = max(0, 1 - abs(d)), k = 0.86 + 0.14 * e
            let sgn: CGFloat = d < 0 ? -1 : (d > 0 ? 1 : 0)
            let cx = left + cw / 2 + d * sp + sgn * min(abs(d), 1) * cw * 0.1
            let cyk = cy + ch * (1 - k) / 2
            if cx + cw * k / 2 < -20 || cx - cw * k / 2 > W + 20 { continue }
            seen.insert(i)
            let t = homeTiles[i] ?? { let nt = makeTile(homeRoot, ring: true); homeTiles[i] = nt; return nt }()
            setImg(t, i < home.count ? cardImage(home[i], cw, ch) : allTileImage(cw, ch))
            t.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
            t.position = CGPoint(x: cx, y: cyk)
            t.transform = CATransform3DMakeScale(k, k, 1)
            t.zPosition = -abs(d)
            setRing(t, show: i == homeSel, cw, ch)
            homeCardRects[i] = CGRect(x: cx - cw * k / 2, y: cyk - ch * k / 2, width: cw * k, height: ch * k)
        }
        for (i, t) in homeTiles where !seen.contains(i) { t.removeFromSuperlayer(); homeTiles[i] = nil }
    }

    private func drawHomeHUD(_ alpha: CGFloat) {
        guard alpha > 0.01 else { return }
        let c = ctx
        c.saveGState(); c.setAlpha(alpha)
        if games.isEmpty { drawEmpty(); c.restoreGState(); return }
        let cw = cardW, ch = cardH, top = topH
        let cy = (H - barH - 14 * u) - ch / 2
        let g = home.indices.contains(homeSel) ? home[homeSel] : nil
        let nm = g.map { name($0) } ?? "All Games"
        let sub = g.map { detail($0) } ?? "\(lib.count) games in your library"
        let tx = rowLeft(cw)
        let subY = cy - ch / 2 - 20 * u
        let titleY = max(top + 28 * u, subY - 24 * u)
        let subY2 = max(subY, titleY + 21 * u)
        let hf = font(31 * u, .heavy)
        text(ellipsize(nm, hf, W - tx - 30 * u), tx, titleY, hf, .white, shadow: true)
        let sf = font(14 * u, .semibold)
        text(ellipsize(sub, sf, W - tx - 30 * u), tx, subY2, sf, argb(0xE6FFFFFF))
        // Play / Options in the bottom strip
        let bh = 26 * u
        let by = H - barH / 2 - bh / 2 - barLift
        let l0 = g == nil ? "Open Library" : "Play", l1 = "Options"
        let pf = font(13 * u, .medium)
        let w0 = measure(l0, pf) + 44 * u, w1 = measure(l1, pf) + 44 * u
        let bx = tx
        homeBtn[0] = CGRect(x: bx, y: by, width: w0, height: bh)
        pill(homeBtn[0], l0, primary: true)
        if g != nil { homeBtn[1] = CGRect(x: bx + w0 + 8 * u, y: by, width: w1, height: bh); pill(homeBtn[1], l1, primary: false) } else { homeBtn[1] = .zero }
        c.restoreGState()
    }

    private func drawEmpty() {
        let cy = H / 2
        text("No games found yet", W / 2, cy - 30 * u, font(26 * u, .bold), .white, align: 1)
        text("Add game files in the Files app, in the ArmPlay folder", W / 2, cy - 2 * u, font(14 * u, .medium), argb(0xCCFFFFFF), align: 1)
        let f = font(16 * u, .medium)
        let w = measure("Open the Files app", f) + 50 * u
        homeBtn[0] = CGRect(x: W / 2 - w / 2, y: cy + 22 * u, width: w, height: 40 * u)
        pill(homeBtn[0], "Open the Files app", primary: true)
        homeBtn[1] = .zero
    }


    // MARK: Library
    private func libCardImage(_ g: Game, _ w: CGFloat, _ h: CGFloat) -> UIImage {
        let key = "L|\(g.id)|\(Int(w))|\(Int(h))|\(Art.shared.image(g) == nil ? 0 : 1)"
        if let i = cardCache[key] { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = nativeScale
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h + 24 * u), format: fmt).image { _ in
            cardImage(g, w, h).draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            let sf = font(13.5 * u, .semibold)
            text(ellipsize(name(g), sf, w), 0, h + 17 * u, sf, argb(0xE0FFFFFF))
        }
        cardCache[key] = img
        return img
    }
    private func headImage(_ header: String) -> UIImage {
        let key = "H|\(header)|\(Int(W))"
        if let i = cardCache[key] { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = nativeScale
        let x0 = libX0
        let img = UIGraphicsImageRenderer(size: CGSize(width: W, height: libHdrH), format: fmt).image { _ in
            let parts = header.components(separatedBy: "\u{0}")
            let bf = font(17 * u, .bold)
            text(parts[0], x0, 24 * u, bf, .white)
            text(parts.count > 1 ? parts[1] : "", x0 + measure(parts[0], bf) + 9 * u, 24 * u, font(13 * u, .medium), argb(0x99FFFFFF))
            rect(CGRect(x: x0, y: 31 * u, width: W - 2 * x0, height: 1.2 * u), argb(0x26FFFFFF))
        }
        cardCache[key] = img
        return img
    }

    private func layoutLibTiles() {
        libCardRects.removeAll()
        let gy = topH + libHeaderGap
        let cw = libCardW, ch = libCardH, x0 = libX0
        var seenC = Set<Int>(), seenH = Set<Int>()
        for (ri, row) in lrows.enumerated() {
            let ry = 6 * u + row.y - libY
            let rh = row.header != nil ? libHdrH : libRowH
            if ry > H - gy || ry + rh < 0 { continue }
            if let h = row.header {
                seenH.insert(ri)
                let t = libHeads[ri] ?? { let nt = makeTile(libRoot, ring: false); libHeads[ri] = nt; return nt }()
                setImg(t, headImage(h))
                t.bounds = CGRect(x: 0, y: 0, width: W, height: libHdrH)
                t.position = CGPoint(x: W / 2, y: ry + libHdrH / 2)
                continue
            }
            for k in 0..<row.count {
                let i = row.start + k
                let x = x0 + CGFloat(k) * (cw + libGap)
                seenC.insert(i)
                let t = libTiles[i] ?? { let nt = makeTile(libRoot, ring: true); libTiles[i] = nt; return nt }()
                setImg(t, libCardImage(lib[i], cw, ch))
                t.bounds = CGRect(x: 0, y: 0, width: cw, height: ch + 24 * u)
                t.position = CGPoint(x: x + cw / 2, y: ry + (ch + 24 * u) / 2)
                setRing(t, show: i == libSel, cw, ch)
                libCardRects[i] = CGRect(x: x, y: gy + ry, width: cw, height: ch)
            }
        }
        for (i, t) in libTiles where !seenC.contains(i) { t.removeFromSuperlayer(); libTiles[i] = nil }
        for (i, t) in libHeads where !seenH.contains(i) { t.removeFromSuperlayer(); libHeads[i] = nil }
    }

    private func drawLibraryHUD(_ alpha: CGFloat) {
        guard alpha > 0.01 else { return }
        let c = ctx
        c.saveGState(); c.setAlpha(alpha)
        let gy = topH + libHeaderGap
        if lib.isEmpty { text("No games here", W / 2, gy + 80 * u, font(16 * u, .medium), .white, align: 1) }
        // floating buttons, bottom right
        let title = filter == nil ? "All Games" : (Systems.byId(filter!)?.title ?? "Games")
        let fl = "\(title) \u{2022} \(lib.count)"
        let sl = "Sort: " + ["A\u{2013}Z", "Newest system", "Recent"][sortMode]
        let bh = 32 * u, right = W - libSide, bot = H - 12 * u
        let ff = font(13 * u, .medium)
        let fw = measure(fl, ff) + 30 * u, sw = measure(sl, ff) + 30 * u
        filterRect = CGRect(x: right - fw, y: bot - bh, width: fw, height: bh)
        sortRect = CGRect(x: filterRect.minX - 8 * u - sw, y: bot - bh, width: sw, height: bh)
        floatPill(sortRect, sl); floatPill(filterRect, fl)
        c.restoreGState()
    }

    // MARK: Settings (same pages as Android: six sections on the left, headings and tiles on the right)
    private struct SetItem { var label: String; var value: String? = nil; var sub: String? = nil; var head = false; var action: (() -> Void)? = nil }
    private func hd(_ t: String) -> SetItem { SetItem(label: t, head: true) }
    private func soon(_ names: [String]) -> [SetItem] { names.map { SetItem(label: $0, sub: "Not on iPhone yet") } }
    /// a setting that flips On / Off when tapped (kept in UserDefaults)
    private func toggle(_ label: String, _ key: String, _ def: Bool = true, sub: String? = nil, then: (() -> Void)? = nil) -> SetItem {
        let on = UserDefaults.standard.object(forKey: key) as? Bool ?? def
        return SetItem(label: label, value: on ? "On" : "Off", sub: sub, action: { [weak self] in
            UserDefaults.standard.set(!on, forKey: key); then?()
            self?.setPageImg = nil; self?.needsHud = true; self?.kick()
        })
    }
    private func ver() -> String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "" }
    private var setCats: [(String, [SetItem])] {
        let sortNames: [String] = ["A\u{2013}Z", "Newest system", "Recent"]
        let built = Systems.all.filter { $0.core != nil }.count
        let files: () -> Void = { [weak self] in self?.onOpenFiles?() }
        let log: () -> Void = { [weak self] in self?.onOpenLog?() }

        var appearance: [SetItem] = [hd("Home")]
        appearance += soon(["Home layout", "Card shape"])
        appearance.append(hd("Library"))
        appearance.append(SetItem(label: "Library sort", value: sortNames[min(sortMode, 2)], action: { [weak self] in self?.pickSort() }))
        appearance += soon(["Library style", "Shelf look"])
        appearance.append(hd("Box art"))
        appearance += soon(["Cover style", "Get all box art again", "Retry missing box art"])

        var gamesPage: [SetItem] = [hd("Folders")]
        gamesPage.append(SetItem(label: "Games folder", value: "Files \u{203A} ArmPlay \u{203A} ROMs", action: files))
        gamesPage.append(SetItem(label: "Game data folder", value: "Files \u{203A} ArmPlay \u{203A} Game Data", action: files))
        let scan: () -> Void = { [weak self] in guard let s = self else { return }; s.setGames(Library.scan()); s.setPageImg = nil; s.say("\(s.games.count) games found") }
        gamesPage.append(SetItem(label: "Scan for games", value: "\(games.count) games, tidied into ROMs", action: scan))
        gamesPage.append(hd("Add games"))
        gamesPage.append(SetItem(label: "Import from a folder", value: "USB drive, Files or iCloud", action: { [weak self] in self?.settingsOpen = false; self?.onImportFolder?() }))
        gamesPage.append(SetItem(label: "Import games", value: "Pick individual files", action: { [weak self] in self?.settingsOpen = false; self?.onImport?() }))
        gamesPage.append(SetItem(label: "Send from a computer", value: "Over Wi-Fi", action: { [weak self] in self?.settingsOpen = false; self?.onWifi?() }))
        gamesPage.append(hd("What shows"))
        gamesPage += soon(["Show hidden games", "Removed games"])
        gamesPage.append(hd("Emulators"))
        let emuList: () -> Void = { [weak self] in
            let names: [String] = Systems.all.map { s in "\(s.title): \(s.core ?? "not built in yet")" }
            self?.onPickList?("Emulators", names) { _ in }
        }
        gamesPage.append(SetItem(label: "Emulators", value: "\(built) of \(Systems.all.count) built in", action: emuList))
        gamesPage += soon(["Open games without asking", "Run & jump buttons"])
        gamesPage.append(hd("Game records"))
        gamesPage += soon(["Save game records", "Clear game records"])

        var play: [SetItem] = [hd("Controller")]
        play.append(toggle("Rumble", "rumble", true, sub: "Buzz the controller (or the phone) when a game rumbles", then: { Rumble.shared.stop() }))
        play.append(SetItem(label: "Rumble strength", value: Rumble.levels[Rumble.level], sub: "How hard the controller or phone buzzes when a game rumbles", action: { [weak self] in
            Rumble.level = (Rumble.level + 1) % 4; Rumble.test(); self?.setPageImg = nil; self?.needsHud = true; self?.kick() }))
        play.append(toggle("Use controller rumble", "rumbleController", true, sub: "On: a connected controller buzzes if it can. Off: always the phone", then: { Rumble.shared.stop() }))
        play += soon(["Controller shortcuts", "Screenshot"])
        play.append(hd("Over your games"))
        play += soon(["Quick menu", "Performance display", "Volume"])

        var multi: [SetItem] = [hd("Party")]
        multi.append(SetItem(label: "Host a party", value: "Friends nearby join as players 2\u{2013}4", action: { [weak self] in self?.settingsOpen = false; self?.onHostParty?() }))
        multi.append(SetItem(label: "Join a party", value: "Use this phone as a controller", action: { [weak self] in self?.settingsOpen = false; self?.onJoinParty?() }))
        multi.append(hd("PalPass"))
        multi += soon(["PalPass", "PalPass friends", "Challenges"])
        multi.append(hd("Discord"))
        multi += soon(["Discord", "Share ArmPlay"])
        multi.append(hd("If something\u{2019}s wrong"))
        multi.append(SetItem(label: "Party log", value: "Show the log", action: log))

        var devices: [SetItem] = [hd("My PC")]
        devices += soon(["My PC (Moonlight)", "My PC picture"])
        devices.append(hd("Remote"))
        devices += soon(["Phone as remote"])

        var profile: [SetItem] = [hd("RetroAchievements")]
        profile += soon(["RetroAchievements username", "RetroAchievements key"])
        profile.append(hd("Backup"))
        profile += soon(["Back up settings and art", "Restore from backup"])
        profile.append(hd("Fix a problem"))
        profile.append(SetItem(label: "Your phone", value: Device.summary))
        profile.append(SetItem(label: "Log", value: "Show the log", action: log))
        profile.append(hd("About"))
        profile.append(SetItem(label: "ArmPlay " + ver(), sub: "\(games.count) games \u{2022} Files \u{203A} ArmPlay"))
        profile.append(SetItem(label: "Play the start-up logo", action: { [weak self] in self?.settingsOpen = false; self?.playBoot() }))

        return [("Appearance", appearance), ("Games", gamesPage), ("Play", play), ("Multiplayer", multi), ("Devices", devices), ("Profile", profile)]
    }
    /// Settings keeps clear of the camera and the rounded corners (the screen's own safe area), like Android
    private var setL: CGFloat { max(edge, safeAreaInsets.left + 6 * u) }
    private var setR: CGFloat { max(edge, safeAreaInsets.right + 6 * u) }
    private func say(_ s: String) { toast = s; toastUntil = CACurrentMediaTime() + 2.2; kick() }

    // layout like Android's spLayout
    private var spTop: CGFloat { 66 * u }
    private var spSideW: CGFloat { 150 * u }
    private var spX0: CGFloat { setL + spSideW + 18 * u }
    private var spCols: Int { max(1, Int((W - setR - spX0 + 10 * u) / (185 * u + 10 * u))) }
    private var spTileW: CGFloat { (W - setR - spX0 - CGFloat(spCols - 1) * 10 * u) / CGFloat(spCols) }
    private var spTileH: CGFloat { 54 * u }
    private func spLayout(_ items: [SetItem]) -> ([CGPoint], CGFloat) {
        let cols = spCols, tw = spTileW, th = spTileH, gap = 10 * u, hh = 30 * u
        var out: [CGPoint] = []; var y: CGFloat = 0; var col = 0
        for (i, it) in items.enumerated() {
            if it.head { if col > 0 { y += th + gap; col = 0 }; if i > 0 { y += 8 * u }; out.append(CGPoint(x: spX0, y: y)); y += hh; continue }
            out.append(CGPoint(x: spX0 + CGFloat(col) * (tw + gap), y: y)); col += 1
            if col == cols { col = 0; y += th + gap }
        }
        if col > 0 { y += th + gap }
        return (out, y)
    }
    private var spMax: CGFloat { max(0, setTotalH - (H - spTop - 14 * u)) }
    private var setTotalH: CGFloat = 0
    private var setItemsCur: [SetItem] = []
    private var setLay: [CGPoint] = []
    private var setPageImg: UIImage?
    private var setPageKey = -1

    /// what was behind Settings when it opened, small and blurred (made once, so the page stays quick)
    private func snapBehind() {
        guard W > 0 else { return }
        let sw = max(1, W / 8), sh = max(1, H / 8)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let small = UIGraphicsImageRenderer(size: CGSize(width: sw, height: sh), format: fmt).image { r in
            r.cgContext.scaleBy(x: sw / W, y: sh / H)
            layer.render(in: r.cgContext)
        }
        if let ci = CIImage(image: small), let f = CIFilter(name: "CIGaussianBlur") {
            f.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey); f.setValue(3, forKey: kCIInputRadiusKey)
            if let out = f.outputImage, let cg = LauncherView.ciCtx.createCGImage(out, from: ci.extent) { setBg = UIImage(cgImage: cg); return }
        }
        setBg = small
    }
    private static let ciCtx = CIContext()
    private var setBg: UIImage?

    /// a glide still going when something opens over the row stops on the game it is passing at that moment (not the one it was heading for), as on Android
    private func finishGlide() { gliding = false; homeVel = 0; homeGoal = nil; scroll = max(0, min(CGFloat(homeCount - 1), scroll.rounded())); syncSel() }
    private func openSettings() { finishGlide(); snapBehind(); setPageImg = nil; settingsOpen = true; setY = 0; setVel = 0; needsHud = true; kick() }
    private func closeSettings() { settingsOpen = false; needsHud = true; kick() }

    /// the page's tiles, drawn once into a tall picture; scrolling only slides the picture
    private func layoutSettingsLayers() {
        setClip.isHidden = !settingsOpen
        guard settingsOpen else { return }
        let cats = setCats
        let items = cats[min(setCat, cats.count - 1)].1
        if setPageImg == nil || setPageKey != setCat {
            let (lay, total) = spLayout(items)
            setItemsCur = items; setLay = lay; setTotalH = total
            let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = min(nativeScale, 2)
            let size = CGSize(width: W - spX0 + 6 * u, height: max(total, 1))
            setPageImg = UIGraphicsImageRenderer(size: size, format: fmt).image { r in
                r.cgContext.translateBy(x: -spX0, y: 0)
                drawSetItems(items, lay, spTileW, spTileH)
            }
            setPageKey = setCat
            setPageL.contents = setPageImg?.cgImage
            setPageL.contentsScale = setPageImg?.scale ?? 2
            setPageL.bounds = CGRect(origin: .zero, size: size)
        }
        setClip.frame = CGRect(x: spX0 - 6 * u, y: spTop - 6 * u, width: W - (spX0 - 6 * u), height: H - (spTop - 6 * u))
        setPageL.position = CGPoint(x: 6 * u, y: 6 * u - setY)
    }

    /// a person, solid: a round head over rounded shoulders (r = its half-height); the same shapes as on Android
    private func person(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: cx - r * 0.4, y: cy - r * 0.42 - r * 0.4, width: r * 0.8, height: r * 0.8)).fill()
        let rf = CGRect(x: cx - r * 0.78, y: cy + r * 0.08, width: r * 1.56, height: r * 1.42)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: cx - r * 0.78, y: cy + r * 0.95))
        let t = CGAffineTransform(translationX: rf.midX, y: rf.midY).scaledBy(x: rf.width / 2, y: rf.height / 2)
        p.addArc(center: .zero, radius: 1, startAngle: .pi, endAngle: 2 * .pi, clockwise: false, transform: t)          // (the arc joins the start point by itself)
        p.addLine(to: CGPoint(x: cx + r * 0.78, y: cy + r * 0.95)); p.closeSubpath()
        UIBezierPath(cgPath: p).fill()
    }
    private func evenOdd(_ build: (UIBezierPath) -> Void) { let p = UIBezierPath(); p.usesEvenOddFillRule = true; build(p); UIColor.white.setFill(); p.fill() }
    private func rr(_ r: CGRect, _ rad: CGFloat) -> UIBezierPath { UIBezierPath(roundedRect: r, cornerRadius: rad) }
    private func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> UIBezierPath { UIBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

    /// the Settings sections' icons: solid white shapes, drawn exactly as Android does (palette, cartridge, controller, two people, screen and phone, person)
    private func drawSetIcon(_ name: String, _ cx: CGFloat, _ cy: CGFloat, _ s: CGFloat, sel: Bool) {
        let h = s / 2
        switch name {
        case "Appearance":
            evenOdd { p in
                p.append(dot(cx, cy, h * 0.95))
                p.append(dot(cx - h * 0.4, cy - h * 0.28, h * 0.17)); p.append(dot(cx + h * 0.08, cy - h * 0.5, h * 0.17))
                p.append(dot(cx + h * 0.5, cy - h * 0.08, h * 0.17)); p.append(dot(cx + h * 0.1, cy + h * 0.45, h * 0.22))
            }
        case "Games":
            evenOdd { p in
                p.append(rr(CGRect(x: cx - h * 0.75, y: cy - h * 0.95, width: h * 1.5, height: h * 1.9), h * 0.16))
                p.append(rr(CGRect(x: cx - h * 0.48, y: cy - h * 0.62, width: h * 0.96, height: h * 0.82), h * 0.06))
                for k in -2...2 { p.append(UIBezierPath(rect: CGRect(x: cx + CGFloat(k) * h * 0.24 - h * 0.06, y: cy + h * 0.5, width: h * 0.12, height: h * 0.3))) }
            }
        case "Play":
            evenOdd { p in
                p.append(rr(CGRect(x: cx - h, y: cy - h * 0.55, width: 2 * h, height: h * 1.15), h * 0.55))
                p.append(UIBezierPath(rect: CGRect(x: cx - h * 0.66, y: cy - h * 0.07, width: h * 0.44, height: h * 0.14)))
                p.append(UIBezierPath(rect: CGRect(x: cx - h * 0.51, y: cy - h * 0.22, width: h * 0.14, height: h * 0.15)))
                p.append(UIBezierPath(rect: CGRect(x: cx - h * 0.51, y: cy + h * 0.07, width: h * 0.14, height: h * 0.15)))
                p.append(dot(cx + h * 0.36, cy - h * 0.12, h * 0.11)); p.append(dot(cx + h * 0.6, cy + h * 0.12, h * 0.11))
            }
        case "Multiplayer":
            person(cx + h * 0.38, cy - h * 0.12, h * 0.68)
            person(cx - h * 0.3, cy + h * 0.02, h * 0.82)
        case "Devices":
            evenOdd { p in
                p.append(rr(CGRect(x: cx - h, y: cy - h * 0.75, width: h * 1.45, height: h * 1.05), h * 0.1))
                p.append(UIBezierPath(rect: CGRect(x: cx - h * 0.84, y: cy - h * 0.6, width: h * 1.13, height: h * 0.75)))
            }
            UIColor.white.setFill()
            UIBezierPath(rect: CGRect(x: cx - h * 0.45, y: cy + h * 0.3, width: h * 0.35, height: h * 0.3)).fill()
            rr(CGRect(x: cx - h * 0.7, y: cy + h * 0.6, width: h * 0.85, height: h * 0.15), h * 0.07).fill()
            let ph = CGRect(x: cx + h * 0.42, y: cy - h * 0.38, width: h * 0.6, height: h * 1.26)
            argb(sel ? 0xFF3C3D41 : 0xFF1E2025).setFill(); rr(ph.insetBy(dx: -h * 0.1, dy: -h * 0.1), h * 0.2).fill()
            UIColor.white.setFill(); rr(ph, h * 0.14).fill()
        default: person(cx, cy + h * 0.02, h)
        }
    }

    private func drawSettingsHUD() {
        if let b = setBg { b.draw(in: bounds); argb(0xEB0B0D12).setFill() } else { argb(0xF70B0D12).setFill() }
        UIRectFill(bounds)
        text("Settings", setL, 42 * u + 8 * u, font(22 * u, .bold), .white)
        // close (X) at the top right, where Android has it
        let xx = W - setR - 14 * u, xy = 34 * u
        argb(0xCCFFFFFF).setStroke()
        let xp = UIBezierPath(); xp.lineWidth = 2.4 * u; xp.lineCapStyle = .round
        xp.move(to: CGPoint(x: xx - 8 * u, y: xy - 8 * u)); xp.addLine(to: CGPoint(x: xx + 8 * u, y: xy + 8 * u))
        xp.move(to: CGPoint(x: xx + 8 * u, y: xy - 8 * u)); xp.addLine(to: CGPoint(x: xx - 8 * u, y: xy + 8 * u)); xp.stroke()
        settingsBack = CGRect(x: xx - 24 * u, y: xy - 24 * u, width: 48 * u, height: 48 * u)
        let cats = setCats
        catRects = []
        let pitch = min(54 * u, (H - spTop - 10 * u) / CGFloat(cats.count))
        for (i, cat) in cats.enumerated() {
            let y = spTop + CGFloat(i) * pitch, rh = pitch - 4 * u
            let r = CGRect(x: setL - 8 * u, y: y, width: spSideW + 8 * u, height: rh)
            catRects.append(r)
            rrect(r, 14 * u, i == setCat ? argb(0x33FFFFFF) : argb(0x14FFFFFF))
            let isz = min(22 * u, rh * 0.5)
            drawSetIcon(cat.0, setL + 6 * u + isz / 2, y + rh / 2, isz, sel: i == setCat)
            let f = font((rh < 40 * u ? 14 : 15.5) * u, .medium)
            text(ellipsize(cat.0, f, spSideW - (14 * u + isz) - 4 * u), setL + 14 * u + isz, y + rh / 2 + f.pointSize * 0.35, f, .white)
        }
    }

    // MARK: draw (only the words, buttons and top bar: the cards and the Settings tiles are layers)
    private func drawHUD() {
        guard W > 0 else { return }
        if settingsOpen { drawSettingsHUD(); drawToast(); drawBoot(); return }
        if tabX < 0.5 { drawHomeHUD(1 - tabX * 2) } else { drawLibraryHUD(tabX * 2 - 1) }
        drawTopBar()
        drawToast()
        drawBoot()
    }

    private func drawSetItems(_ items: [SetItem], _ lay: [CGPoint], _ tw: CGFloat, _ th: CGFloat) {
        for (i, it) in items.enumerated() {
            let x = lay[i].x, y = lay[i].y
            if it.head {
                let hf = font(12 * u, .semibold); let t = it.label.uppercased()
                let ts = NSAttributedString(string: t, attributes: [.font: hf, .foregroundColor: argb(0x99FFFFFF), .kern: 1.0 * u])
                ts.draw(at: CGPoint(x: x + 4 * u, y: y + 20 * u - hf.ascender))
                let w = ts.size().width
                argb(0x1FFFFFFF).setFill(); UIRectFill(CGRect(x: x + 4 * u + w + 12 * u, y: y + 16 * u, width: max(0, W - setR - (x + 4 * u + w + 12 * u)), height: max(1, u)))
                continue
            }
            let r = CGRect(x: x, y: y, width: tw, height: th)
            rrect(r, 14 * u, argb(0x17FFFFFF))
            let active = it.action != nil
            let lf = font(14 * u, .medium)
            text(ellipsize(it.label, lf, tw - 26 * u), x + 13 * u, y + 23 * u, lf, active ? .white : argb(0xB3FFFFFF))
            if let l2 = it.value ?? it.sub {
                let vf = font(12.5 * u, .regular)
                text(ellipsize(l2, vf, tw - 26 * u), x + 13 * u, y + 41 * u, vf, it.value != nil ? argb(0xFFC9BEFF) : argb(0x8CFFFFFF))
            }
        }
    }

    // MARK: start-up logo (the same one the icon has), played when the app opens and from Settings > Profile
    private var bootAt: CFTimeInterval = 0
    func playBoot() { bootAt = CACurrentMediaTime(); kick() }
    /// Android's start-up animation: the controller body grows from a thin line (across, then up), then the D-pad and the two buttons
    /// punch out of it one after the other, and the name fades in under it, exactly as wide as the controller
    private func bootEase(_ x: CGFloat) -> CGFloat {          // fast out, slow in (Android's cubic-bezier 0.4, 0, 0.2, 1)
        let x = max(0, min(1, x)); var lo: CGFloat = 0, hi: CGFloat = 1, t = x
        func bx(_ t: CGFloat) -> CGFloat { let m = 1 - t; return 3 * m * m * t * 0.4 + 3 * m * t * t * 0.2 + t * t * t }
        for _ in 0..<20 { t = (lo + hi) / 2; if bx(t) < x { lo = t } else { hi = t } }
        let m = 1 - t; return 3 * m * t * t * 1 + t * t * t           // y(t): control points (0.4,0) (0.2,1)
    }
    private func bootOvershoot(_ x: CGFloat) -> CGFloat {      // Android's overshoot interpolator (tension 2)
        let x = max(0, min(1, x)); let a = x - 1
        return a * a * (3 * a + 2) + 1
    }
    private func drawBoot() {
        let t = CGFloat(CACurrentMediaTime() - bootAt)
        guard bootAt > 0 else { return }
        if t > 2.1 { bootAt = 0; return }
        let fade = t < 1.6 ? 1.0 : max(0, 1 - (t - 1.6) / 0.5)
        argb(0xFF0B0D12).withAlphaComponent(CGFloat(fade)).setFill(); UIRectFill(bounds)
        let c = ctx; c.saveGState(); c.setAlpha(CGFloat(fade))
        let v = min(310, min(W, H) * 0.85)          // the picture's square (310 dp on a big screen, else 85% of the short side)
        let k = v / 108 * 0.92
        let logoW = v * 0.92 * 60 / 108, logoH = logoW * 34.8 / 60
        // pieces: (pivot, scaleX, scaleY, colour, path)
        func piece(_ px: CGFloat, _ py: CGFloat, _ sx: CGFloat, _ sy: CGFloat, _ colour: UIColor, _ path: UIBezierPath) {
            guard sx > 0.0001, sy > 0.0001 else { return }
            c.saveGState()
            c.translateBy(x: W / 2, y: H / 2); c.scaleBy(x: k, y: k); c.translateBy(x: -54, y: -54)
            c.translateBy(x: px, y: py); c.scaleBy(x: sx, y: sy); c.translateBy(x: -px, y: -py)
            colour.setFill(); path.fill()
            c.restoreGState()
        }
        let body = UIBezierPath(roundedRect: CGRect(x: 24, y: 36.6, width: 60, height: 34.8), cornerRadius: 9)
        piece(54, 54, bootEase(t / 0.252), 0.05 + 0.95 * bootEase((t - 0.252) / 0.308), .white, body)
        let d = UIBezierPath()
        d.move(to: CGPoint(x: 36.8, y: 44.5)); d.addQuadCurve(to: CGPoint(x: 38.1, y: 43.2), controlPoint: CGPoint(x: 36.8, y: 43.2))
        d.addLine(to: CGPoint(x: 42.7, y: 43.2)); d.addQuadCurve(to: CGPoint(x: 44, y: 44.5), controlPoint: CGPoint(x: 44, y: 43.2))
        d.addLine(to: CGPoint(x: 44, y: 50.4)); d.addLine(to: CGPoint(x: 49.1, y: 50.4))
        d.addQuadCurve(to: CGPoint(x: 50.4, y: 51.7), controlPoint: CGPoint(x: 50.4, y: 50.4))
        d.addLine(to: CGPoint(x: 50.4, y: 56.3)); d.addQuadCurve(to: CGPoint(x: 49.1, y: 57.6), controlPoint: CGPoint(x: 50.4, y: 57.6))
        d.addLine(to: CGPoint(x: 44, y: 57.6)); d.addLine(to: CGPoint(x: 44, y: 63.5))
        d.addQuadCurve(to: CGPoint(x: 42.7, y: 64.8), controlPoint: CGPoint(x: 44, y: 64.8))
        d.addLine(to: CGPoint(x: 38.1, y: 64.8)); d.addQuadCurve(to: CGPoint(x: 36.8, y: 63.5), controlPoint: CGPoint(x: 36.8, y: 64.8))
        d.addLine(to: CGPoint(x: 36.8, y: 57.6)); d.addLine(to: CGPoint(x: 31.7, y: 57.6))
        d.addQuadCurve(to: CGPoint(x: 30.4, y: 56.3), controlPoint: CGPoint(x: 30.4, y: 57.6))
        d.addLine(to: CGPoint(x: 30.4, y: 51.7)); d.addQuadCurve(to: CGPoint(x: 31.7, y: 50.4), controlPoint: CGPoint(x: 30.4, y: 50.4))
        d.addLine(to: CGPoint(x: 36.8, y: 50.4)); d.close()
        let sDpad = bootOvershoot((t - 0.475) / 0.275)
        piece(40.4, 54, sDpad, sDpad, argb(0xFF0B0D12), d)
        let sB1 = bootOvershoot((t - 0.6) / 0.275)
        piece(64.11, 55.82, sB1, sB1, argb(0xFF0B0D12), UIBezierPath(ovalIn: CGRect(x: 60.21, y: 51.92, width: 7.8, height: 7.8)))
        let sB2 = bootOvershoot((t - 0.7) / 0.275)
        piece(74.49, 50.98, sB2, sB2, argb(0xFF0B0D12), UIBezierPath(ovalIn: CGRect(x: 70.59, y: 47.08, width: 7.8, height: 7.8)))
        // the name, under the controller, as wide as it
        let probe = font(100, .bold)
        let size = logoW * 100 / measure("ArmPlay", probe)
        let f = font(size, .bold)
        let gap = logoW * 0.115 - size * 0.21
        let a = bootEase(max(0, min(1, (t - 0.375) / 0.375)))
        let baseline = H / 2 + logoH / 2 + gap + f.capHeight + logoW * 0.05 * (1 - a)
        c.setAlpha(CGFloat(fade) * a)
        text("ArmPlay", W / 2, baseline, f, .white, align: 1)
        c.restoreGState()
    }

    private func drawToast() {
        guard let t = toast else { return }
        let f = font(14 * u, .medium)
        let w = measure(t, f) + 36 * u
        let r = CGRect(x: W / 2 - w / 2, y: H - 80 * u, width: w, height: 34 * u)
        rrect(r, r.height / 2, argb(0xF01C1F27))
        text(t, r.midX, r.midY + 5 * u, f, .white, align: 1)
    }

    // MARK: touch
    private func flushHud() { if needsHud { needsHud = false; hud.setNeedsDisplay() } }
    private func select(home i: Int) {
        let j = max(0, min(homeCount - 1, i))
        homeGoal = j; homeVel = 0; kick()
    }
    private func openTab(_ t: Int) {
        settingsOpen = false
        tab = t; tabXTarget = CGFloat(t); needsHud = true; kick()
    }
    private func play(_ g: Game) { onPlay?(g) }

    /// glide to card `target`, starting at speed v (cards/s) if it's heading that way, else a gentle ease
    private func glideTo(_ target: Int, _ v: CGFloat) {
        glideTarget = target; glideFrom = scroll; glideDist = CGFloat(target) - scroll; glideT = 0
        let d = abs(glideDist)
        // how long: matched to the finger's speed (an ease-out starts at 3 x distance / time), never rushed or dragged out
        glideDur = d < 0.002 ? 0 : ((v * glideDist > 0 && abs(v) > 0.1) ? max(0.4, min(2.8, 3 * d / abs(v))) : 0.45)
        gliding = glideDur > 0
        if !gliding { scroll = CGFloat(target) }
        kick()
    }

    @objc private func pan(_ gr: UIPanGestureRecognizer) {
        let t = gr.translation(in: self), v = gr.velocity(in: self)
        if settingsOpen {
            switch gr.state {
            case .began: setVel = 0; setDrag = true
            case .changed:
                let over = setY < 0 || setY > spMax
                setY -= t.y * (over ? 0.35 : 1); setY = max(-70 * u, min(spMax + 70 * u, setY))
                gr.setTranslation(.zero, in: self); layoutAll()
            case .ended, .cancelled: setDrag = false; setVel = -v.y; kick()
            default: break
            }
            return
        }
        if tab == 0 && tabX < 0.5 {
            let spx = cardW * 0.92
            switch gr.state {
            case .began: homeDrag = true; homeVel = 0; homeGoal = nil; gliding = false; panStartScroll = scroll; dragFrom = Int(scroll.rounded())
            case .changed:
                scroll = max(0, min(CGFloat(homeCount - 1), panStartScroll - t.x / spx))
                syncSel(); layoutAll(); flushHud()
            case .ended, .cancelled:
                homeDrag = false; homeVel = 0
                let vc = -v.x / spx                                   // cards per second
                var target = Int((scroll + vc / 1.5).rounded())         // a hard flick carries a long way, a soft one a little
                if target == dragFrom && abs(scroll - CGFloat(dragFrom)) > 0.12 { target = dragFrom + (scroll > CGFloat(dragFrom) ? 1 : -1) }
                target = max(0, min(homeCount - 1, target))
                glideTo(target, vc)
            default: break
            }
        } else if tab == 1 {
            switch gr.state {
            case .began: libDrag = true; libVel = 0
            case .changed:
                let over = libY < 0 || libY > maxLibY
                libY -= t.y * (over ? 0.35 : 1); libY = max(-70 * u, min(maxLibY + 70 * u, libY))
                gr.setTranslation(.zero, in: self); layoutAll()
            case .ended, .cancelled: libDrag = false; libVel = -v.y; kick()
            default: break
            }
        }
    }

    @objc private func tap(_ gr: UITapGestureRecognizer) {
        let p = gr.location(in: self)
        if bootAt > 0 { bootAt = 0; needsHud = true; kick(); return }
        if settingsOpen {
            if settingsBack.contains(p) { closeSettings(); return }
            for (i, r) in catRects.enumerated() where r.contains(p) { setCat = i; setY = 0; setVel = 0; needsHud = true; kick(); return }
            let tw = spTileW, th = spTileH
            for (i, it) in setItemsCur.enumerated() where !it.head && i < setLay.count {
                let r = CGRect(x: setLay[i].x, y: spTop + setLay[i].y - setY, width: tw, height: th)
                if r.contains(p) && p.y > spTop - 6 * u { it.action?(); return }
            }
            return
        }
        if tabRects[2].insetBy(dx: -6 * u, dy: -6 * u).contains(p) { openSettings(); return }
        for i in 0..<2 where tabRects[i].insetBy(dx: -4 * u, dy: -4 * u).contains(p) { openTab(i); return }
        if tab == 0 {
            if games.isEmpty { if homeBtn[0].contains(p) { onOpenFiles?() }; return }
            if homeBtn[0].contains(p) { if let g = home.indices.contains(homeSel) ? home[homeSel] : nil { play(g) } else { openTab(1) }; return }
            if homeBtn[1] != .zero && homeBtn[1].contains(p) { if home.indices.contains(homeSel) { onOptions?(home[homeSel]) }; return }
            for (i, r) in homeCardRects where r.contains(p) {
                if i == homeSel { if home.indices.contains(i) { play(home[i]) } else { openTab(1) } } else { select(home: i) }
                return
            }
        } else {
            if sortRect.contains(p) { pickSort(); return }
            if filterRect.contains(p) { pickFilter(); return }
            for (i, r) in libCardRects where r.contains(p) {
                if i == libSel { play(lib[i]) } else { libSel = i; tick.impactOccurred(intensity: 0.6); kick() }
                return
            }
        }
    }

    @objc private func longPress(_ gr: UILongPressGestureRecognizer) {
        guard gr.state == .began, !settingsOpen else { return }
        let p = gr.location(in: self)
        if tab == 0 {
            for (i, r) in homeCardRects where r.contains(p) && home.indices.contains(i) { onOptions?(home[i]); return }
        } else {
            for (i, r) in libCardRects where r.contains(p) { libSel = i; onOptions?(lib[i]); kick(); return }
        }
    }

    private func pickSort() {
        onPickList?("Sort", ["A\u{2013}Z", "Newest system", "Recent"]) { [weak self] i in self?.sortMode = i; self?.setPageImg = nil; self?.rebuild(); self?.libY = 0; self?.kick() }
    }
    private func pickFilter() {
        let sys = Systems.all.filter { s in games.contains { $0.systemId == s.id } }
        onPickList?("Show", ["All Games"] + sys.map { $0.title }) { [weak self] i in
            self?.filter = i == 0 ? nil : sys[i - 1].id; self?.rebuild(); self?.libY = 0; self?.kick()
        }
    }

    /// something changed about a game (favourite, last played): rebuild the lists
    func refresh() { rebuild(); setPageImg = nil; kick() }
}

private extension CGRect { var left: CGFloat { minX } }
