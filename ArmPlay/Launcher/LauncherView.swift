import UIKit

/// The whole ArmPlay screen, drawn by hand on one view, like ArmPlay on Android (same sizes, colours and layout).
/// Everything is measured in u: 1u = 1/360 of the short side (never fewer than 640u across).
final class LauncherView: UIView {
    // ---- what the controller (the view controller) hears from us
    var onPlay: ((Game) -> Void)?
    var onOptions: ((Game) -> Void)?
    var onPickList: ((String, [String], @escaping (Int) -> Void) -> Void)?
    var onOpenLog: (() -> Void)?
    var onOpenFiles: (() -> Void)?

    // ---- state
    private(set) var games: [Game] = []
    private var home: [Game] = []
    private var lib: [Game] = []
    private var tab = 0                    // 0 Home, 1 Library
    private var settingsOpen = false
    private var filter: String? = nil      // console id, or nil for everything
    private var sortMode = 1               // 0 A–Z, 1 console, 2 recent
    private var homeSel = 0
    private var libSel = 0
    private var scroll: CGFloat = 0        // Home carousel position, in cards
    private var scrollTarget: CGFloat = 0
    private var tabX: CGFloat = 0
    private var tabXTarget: CGFloat = 0
    private var libY: CGFloat = 0
    private var libYVel: CGFloat = 0
    private var bgFade: CGFloat = 1
    private var bgPrev: Game? = nil
    private var bgCur: Game? = nil
    private var setCat = 0
    private var setY: CGFloat = 0
    private var toast: String? = nil
    private var toastUntil: CFTimeInterval = 0

    // ---- layout numbers
    private var u: CGFloat = 3
    private var W: CGFloat = 0
    private var H: CGFloat = 0
    private var topH: CGFloat { 50 * u }
    private var barH: CGFloat { 44 * u }
    private var barLift: CGFloat { 5 * u }
    private var edge: CGFloat { max(18 * u, max(safeAreaInsets.left, safeAreaInsets.right) + 6 * u) }

    // ---- hit boxes (set while drawing)
    private var tabRects = [CGRect](repeating: .zero, count: 3)
    private var homeBtn = [CGRect](repeating: .zero, count: 2)
    private var homeCardRects: [Int: CGRect] = [:]
    private var libCardRects: [Int: CGRect] = [:]
    private var sortRect = CGRect.zero, filterRect = CGRect.zero
    private var settingsBack = CGRect.zero
    private var catRects: [CGRect] = []
    private var tileRects: [(CGRect, Int)] = []

    private struct LRow { var y: CGFloat; var header: String?; var start: Int; var count: Int }
    private var lrows: [LRow] = []
    private var libTotalH: CGFloat = 0

    private var link: CADisplayLink?
    private var cardCache: [String: UIImage] = [:]
    private var panStartScroll: CGFloat = 0
    private var panStartLibY: CGFloat = 0
    private let tick = UIImpactFeedbackGenerator(style: .light)
    private let cs = CGColorSpaceCreateDeviceRGB()
    private let ACC1: UInt32 = 0xFF7C5CFF
    private let ACC2: UInt32 = 0xFF3AB7FF

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = argb(0xFF0B0D12)
        isMultipleTouchEnabled = false
        contentMode = .redraw
        UIDevice.current.isBatteryMonitoringEnabled = true
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        lp.minimumPressDuration = 0.45
        addGestureRecognizer(lp)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { kick() }
    }

    // MARK: data
    func setGames(_ g: [Game]) {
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
            let order = Systems.all.map { $0.id }
            l.sort {
                let a = order.firstIndex(of: $0.systemId) ?? 99, b = order.firstIndex(of: $1.systemId) ?? 99
                return a != b ? a < b : $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
        lib = l
        homeSel = min(homeSel, max(0, home.count))      // (the "All games" tile is one more than the games)
        libSel = min(libSel, max(0, lib.count - 1))
        scroll = CGFloat(homeSel); scrollTarget = scroll
        bgCur = home.indices.contains(homeSel) ? home[homeSel] : nil
        cardCache.removeAll()
        layoutLib()
    }

    // MARK: sizes
    override func layoutSubviews() {
        super.layoutSubviews()
        W = bounds.width; H = bounds.height
        u = min(H / 360, W / 640)
        cardCache.removeAll()
        layoutLib()
    }
    private var cardH: CGFloat { min(215 * u, min((H - barH - topH) * 0.64, H - barH - 8 * u - topH - 84 * u)) }
    private var cardW: CGFloat { cardH * 2 / 3 }
    private let libCols = 5
    private var libGap: CGFloat { 22 * u }
    private var libSide: CGFloat { max(edge, 26 * u) }
    private var libCardW: CGFloat { (W - 2 * libSide - CGFloat(libCols - 1) * libGap) / CGFloat(libCols) }
    private var libCardH: CGFloat { libCardW * 1.5 }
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
        clampLibY()
    }
    private func clampLibY() { libY = max(0, min(libY, maxLibY)) }
    private var maxLibY: CGFloat { max(0, libTotalH - (H - topH - libHeaderGap) + 60 * u) }

    // MARK: the loop (only while something moves)
    private func kick() {
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        }
        setNeedsDisplay()
    }
    @objc private func step() {
        var moving = false
        let ds = scrollTarget - scroll
        if abs(ds) > 0.001 { scroll += ds * 0.22; moving = true } else { scroll = scrollTarget }
        let dt = tabXTarget - tabX
        if abs(dt) > 0.002 { tabX += dt * 0.25; moving = true } else { tabX = tabXTarget }
        if bgFade < 1 { bgFade = min(1, bgFade + 0.1); moving = true }
        if abs(libYVel) > 0.3 { libY += libYVel; libYVel *= 0.94; clampLibY(); moving = true } else { libYVel = 0 }
        if toast != nil { if CACurrentMediaTime() > toastUntil { toast = nil }; moving = true }
        if moving { setNeedsDisplay() } else { link?.invalidate(); link = nil; setNeedsDisplay() }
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
    private func ellipsize(_ s: String, _ f: UIFont, _ w: CGFloat) -> String {
        if measure(s, f) <= w { return s }
        var t = s
        while t.count > 1 && measure(t + "…", f) > w { t.removeLast() }
        return t + "…"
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
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [])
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
        let df = DateFormatter(); df.dateFormat = "h:mm"
        let clock = df.string(from: Date())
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

    // MARK: background
    private func drawBackground(k: CGFloat, homeFade: Bool) {
        argb(0xFF0B0D12).setFill(); UIRectFill(bounds)
        for (g, a) in [(bgPrev, 1 - bgFade), (bgCur, bgFade)] {
            guard let g = g, a > 0.01 else { continue }
            let c = argb(systemColor(g.systemId))
            c.withAlphaComponent(a * 150 / 255).setFill(); UIRectFill(bounds)
        }
        argb(0xE0000000).setFill(); UIRectFill(bounds)
        if homeFade {
            vGradient(CGRect(x: 0, y: 0, width: W, height: H), [argb(0x00000000), argb(0x1A000000), argb(0x73000000), argb(0xE6000000)], [0, 0.3, 0.65, 1].map { CGFloat($0) })
        }
        _ = k
        vGradient(bounds, [argb(0x55000000), argb(0x22000000), argb(0xEE000000)], [0, 0.35, 1])
    }

    // MARK: cards (drawn once into a picture, then placed)
    private func cardImage(_ g: Game, _ w: CGFloat, _ h: CGFloat) -> UIImage {
        let key = "\(g.id)|\(Int(w))|\(Int(h))"
        if let i = cardCache[key] { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = UIScreen.main.scale
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { _ in
            let rad = 8 * u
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
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = UIScreen.main.scale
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

    // MARK: Home
    private var homeCount: Int { home.count + 1 }            // the games + "All Games"
    private func detail(_ g: Game) -> String {
        var parts = [sysName(g)]
        let m = GameStats.shared.minutes(g.id)
        if m > 0 { parts.append(playTimeText(m)) }
        let lp = GameStats.shared.lastPlayed(g.id)
        if lp > 0 { parts.append(agoText(lp)) }
        return parts.joined(separator: " • ")
    }

    private func drawHome(_ alpha: CGFloat) {
        guard alpha > 0.01 else { return }
        homeCardRects.removeAll()
        let c = ctx
        c.saveGState(); c.setAlpha(alpha)
        let cw = cardW, ch = cardH
        let top = topH
        let cardBot = H - barH - 8 * u
        let cy = cardBot - ch / 2
        let n = homeCount
        if games.isEmpty { drawEmpty(); c.restoreGState(); return }
        let order = (0..<n).filter { abs(CGFloat($0) - scroll) < 7 }.sorted { abs(CGFloat($0) - scroll) > abs(CGFloat($1) - scroll) }
        for i in order {
            let d = CGFloat(i) - scroll
            let e = max(0, 1 - abs(d))
            let k = 0.86 + 0.14 * e
            let img = i < home.count ? cardImage(home[i], cw, ch) : allTileImage(cw, ch)
            let box = placeDrum(img, d, cw * k, ch * k, W / 2, cy, cw)
            homeCardRects[i] = box
            if i == homeSel && e > 0.5 {
                accentRing(CGRect(x: W / 2 - cw * k / 2 - 2.6 * u, y: cy - ch * k / 2 - 2.6 * u, width: cw * k + 5.2 * u, height: ch * k + 5.2 * u), 10.6 * u, 3.2 * u)
            }
        }
        // name + details above the selected card
        let g = home.indices.contains(homeSel) ? home[homeSel] : nil
        let nm = g.map { name($0) } ?? "All Games"
        let sub = g.map { detail($0) } ?? "\(lib.count) games in your library"
        let subY = cy - ch / 2 - 20 * u
        let titleY = max(top + 28 * u, subY - 24 * u)
        let subY2 = max(subY, titleY + 21 * u)
        let hf = font(31 * u, .heavy)
        text(ellipsize(nm, hf, W - 60 * u), W / 2, titleY, hf, .white, align: 1, shadow: true)
        let sf = font(14 * u, .semibold)
        text(ellipsize(sub, sf, W - 60 * u), W / 2, subY2, sf, argb(0xE6FFFFFF), align: 1)
        // Play / Options in the bottom strip
        let bh = 26 * u
        let by = H - barH / 2 - bh / 2 - barLift
        let l0 = g == nil ? "Open Library" : "Play", l1 = "Options"
        let pf = font(13 * u, .medium)
        let w0 = measure(l0, pf) + 44 * u, w1 = measure(l1, pf) + 44 * u
        let bx = edge
        homeBtn[0] = CGRect(x: bx, y: by, width: w0, height: bh)
        pill(homeBtn[0], l0, primary: true)
        if g != nil { homeBtn[1] = CGRect(x: bx + w0 + 8 * u, y: by, width: w1, height: bh); pill(homeBtn[1], l1, primary: false) } else { homeBtn[1] = .zero }
        c.restoreGState()
    }

    /// One card on the drum: a big, gently curved cylinder. Each card is cut into thin strips, each with its own height, so it turns away from the middle.
    private func placeDrum(_ img: UIImage, _ d: CGFloat, _ w: CGFloat, _ h: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ base: CGFloat) -> CGRect {
        let R = base * 7, f = base * 3.2, stepA = base * 1.06 / R
        let a = d * stepA, half = (w / 2) / R
        func z(_ t: CGFloat) -> CGFloat { R * (1 - cos(t)) }
        func px(_ t: CGFloat) -> CGFloat { cx + R * sin(t) * f / (f + z(t)) }
        func sc(_ t: CGFloat) -> CGFloat { f / (f + z(t)) }
        let strips = 14
        let c = ctx
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        for j in 0..<strips {
            let t0 = (a - half) + 2 * half * CGFloat(j) / CGFloat(strips)
            let t1 = (a - half) + 2 * half * CGFloat(j + 1) / CGFloat(strips)
            let x0 = px(t0), x1 = px(t1)
            let s = (sc(t0) + sc(t1)) / 2
            let sw = x1 - x0
            if sw <= 0 { continue }
            let hh = h * s
            minX = min(minX, x0); maxX = max(maxX, x1)
            c.saveGState()
            c.clip(to: CGRect(x: x0 - 0.3, y: cy - hh / 2 - 1, width: sw + 0.6, height: hh + 2))
            // the whole picture, sized so this strip's part of it lands exactly in the strip
            let full = CGRect(x: x0 - CGFloat(j) * sw, y: cy - hh / 2, width: sw * CGFloat(strips), height: hh)
            img.draw(in: full)
            c.restoreGState()
        }
        return CGRect(x: minX, y: cy - h / 2, width: max(0, maxX - minX), height: h)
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
    private func drawLibrary(_ alpha: CGFloat) {
        guard alpha > 0.01 else { return }
        libCardRects.removeAll()
        let c = ctx
        c.saveGState(); c.setAlpha(alpha)
        let gy = topH + libHeaderGap
        c.saveGState(); c.clip(to: CGRect(x: 0, y: gy, width: W, height: H - gy))
        let cw = libCardW, ch = libCardH, x0 = libX0
        for row in lrows {
            let ry = gy + 6 * u + row.y - libY
            if ry > H || ry + (row.header != nil ? libHdrH : libRowH) < gy { continue }
            if let h = row.header {
                let parts = h.components(separatedBy: "\u{0}")
                let bf = font(17 * u, .bold)
                text(parts[0], x0, ry + 24 * u, bf, .white)
                text(parts.count > 1 ? parts[1] : "", x0 + measure(parts[0], bf) + 9 * u, ry + 24 * u, font(13 * u, .medium), argb(0x99FFFFFF))
                rect(CGRect(x: x0, y: ry + 31 * u, width: W - 2 * x0, height: 1.2 * u), argb(0x26FFFFFF))
                continue
            }
            for k in 0..<row.count {
                let i = row.start + k
                let x = x0 + CGFloat(k) * (cw + libGap)
                let r = CGRect(x: x, y: ry, width: cw, height: ch)
                libCardRects[i] = r
                cardImage(lib[i], cw, ch).draw(in: r)
                if i == libSel { accentRing(r.insetBy(dx: -2.6 * u, dy: -2.6 * u), 10.6 * u, 3.2 * u) }
                let sf = font(13.5 * u, .semibold)
                text(ellipsize(name(lib[i]), sf, cw), x, ry + ch + 17 * u, sf, i == libSel ? .white : argb(0xE0FFFFFF))
            }
        }
        c.restoreGState()
        if lib.isEmpty { text("No games here", W / 2, gy + 80 * u, font(16 * u, .medium), .white, align: 1) }
        // floating buttons, bottom right
        let title = filter == nil ? "All Games" : (Systems.byId(filter!)?.title ?? "Games")
        let fl = "\(title) • \(lib.count)"
        let sl = "Sort: " + ["A–Z", "Newest system", "Recent"][sortMode]
        let bh = 32 * u, right = W - libSide, bot = H - 12 * u
        let ff = font(13 * u, .medium)
        let fw = measure(fl, ff) + 30 * u, sw = measure(sl, ff) + 30 * u
        filterRect = CGRect(x: right - fw, y: bot - bh, width: fw, height: bh)
        sortRect = CGRect(x: filterRect.minX - 8 * u - sw, y: bot - bh, width: sw, height: bh)
        floatPill(sortRect, sl); floatPill(filterRect, fl)
        c.restoreGState()
    }

    // MARK: Settings (categories on the left, settings as tiles on the right)
    private struct SetItem { let label: String; let value: String?; let action: () -> Void }
    private var setCats: [(String, [SetItem])] {
        let emu = Systems.all.map { s in SetItem(label: s.title, value: s.core ?? "coming", action: { [weak self] in self?.say(s.core != nil ? "\(s.title) plays with \(s.core!)" : "\(s.title) isn't built in yet") }) }
        return [
            ("Emulators", emu),
            ("Game Data", [
                SetItem(label: "Open the Files app", value: "Games, saves", action: { [weak self] in self?.onOpenFiles?() }),
                SetItem(label: "Rescan games", value: nil, action: { [weak self] in guard let s = self else { return }; s.setGames(Library.scan()); s.say("\(s.games.count) games found") }),
            ]),
            ("Log", [ SetItem(label: "Show the log", value: "For troubleshooting", action: { [weak self] in self?.onOpenLog?() }) ]),
            ("About", [ SetItem(label: "ArmPlay for iPhone", value: "0.1", action: {}), SetItem(label: "This iPhone", value: Device.summary, action: {}) ]),
        ]
    }
    private func say(_ s: String) { toast = s; toastUntil = CACurrentMediaTime() + 2.2; kick() }

    private func drawSettings() {
        let c = ctx
        argb(0xFF0B0D12).setFill(); UIRectFill(bounds)
        argb(0xF2000000).setFill(); UIRectFill(bounds)
        drawTopBarOnSettings()
        let cats = setCats
        catRects = []; tileRects = []
        let left = max(edge, 26 * u)
        let top = topH + 30 * u
        text("Settings", left, top + 6 * u, font(26 * u, .bold), .white)
        let colW = 170 * u
        var y = top + 28 * u
        for (i, cat) in cats.enumerated() {
            let r = CGRect(x: left, y: y, width: colW, height: 36 * u)
            catRects.append(r)
            if i == setCat { rrect(r, 10 * u, argb(0x29FFFFFF)) }
            text(cat.0, r.minX + 14 * u, r.midY + 5.5 * u, font(16 * u, .medium), i == setCat ? .white : argb(0xB3FFFFFF))
            y += 42 * u
        }
        // tiles
        let tx0 = left + colW + 26 * u
        let tileW = (W - tx0 - max(edge, 26 * u) - 14 * u) / 2
        let tileH = 58 * u
        c.saveGState(); c.clip(to: CGRect(x: tx0 - 4 * u, y: top, width: W, height: H - top))
        let items = cats[min(setCat, cats.count - 1)].1
        for (i, it) in items.enumerated() {
            let col = i % 2, row = i / 2
            let r = CGRect(x: tx0 + CGFloat(col) * (tileW + 14 * u), y: top + 4 * u + CGFloat(row) * (tileH + 12 * u) - setY, width: tileW, height: tileH)
            tileRects.append((r, i))
            rrect(r, 12 * u, argb(0x24FFFFFF))
            text(ellipsize(it.label, font(15 * u, .semibold), tileW - 28 * u), r.minX + 14 * u, r.minY + (it.value == nil ? 35 * u : 26 * u), font(15 * u, .semibold), .white)
            if let v = it.value { text(ellipsize(v, font(12.5 * u, .medium), tileW - 28 * u), r.minX + 14 * u, r.minY + 46 * u, font(12.5 * u, .medium), argb(0xB3FFFFFF)) }
        }
        c.restoreGState()
    }
    private func drawTopBarOnSettings() {
        drawTopBar()
        // "Back" where the tabs are lit: the gear is the way out
        let r = tabRects[2]
        accentRing(r.insetBy(dx: -2 * u, dy: -2 * u), 20 * u, 2.2 * u)
        settingsBack = r
    }

    // MARK: draw
    override func draw(_ rect: CGRect) {
        guard W > 0 else { return }
        drawBackground(k: tab == 0 ? 1 : 0.8, homeFade: true)
        if settingsOpen { drawSettings(); drawToast(); return }
        if tabX > 0.001 && tabX < 0.999 || true {
            if tabX < 0.5 { drawHome(1 - tabX * 2) } else { drawLibrary(tabX * 2 - 1) }
        }
        drawTopBar()
        drawToast()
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
    private func select(home i: Int) {
        let n = homeCount
        let j = max(0, min(n - 1, i))
        if j != homeSel { bgPrev = bgCur; bgCur = home.indices.contains(j) ? home[j] : nil; bgFade = 0; tick.impactOccurred(intensity: 0.6) }
        homeSel = j; scrollTarget = CGFloat(j); kick()
    }
    private func openTab(_ t: Int) {
        settingsOpen = false
        tab = t; tabXTarget = CGFloat(t); kick()
    }
    private func play(_ g: Game) { onPlay?(g) }

    @objc private func pan(_ gr: UIPanGestureRecognizer) {
        let t = gr.translation(in: self), v = gr.velocity(in: self)
        if settingsOpen {
            if gr.state == .changed { setY = max(0, setY - (t.y - 0)); gr.setTranslation(.zero, in: self); setNeedsDisplay() }
            return
        }
        if tab == 0 && tabX < 0.5 {
            switch gr.state {
            case .began: panStartScroll = scroll; scrollTarget = scroll
            case .changed:
                scroll = max(0, min(CGFloat(homeCount - 1), panStartScroll - t.x / (cardW * 0.85)))
                scrollTarget = scroll
                let near = Int(scroll.rounded())
                if near != homeSel && home.indices.contains(near) || near == home.count && near != homeSel { bgPrev = bgCur; bgCur = home.indices.contains(near) ? home[near] : nil; bgFade = 0; homeSel = near; tick.impactOccurred(intensity: 0.5) }
                setNeedsDisplay(); kick()
            case .ended, .cancelled:
                let target = (scroll - v.x / (cardW * 0.85) * 0.18).rounded()
                select(home: Int(target))
            default: break
            }
        } else if tab == 1 {
            switch gr.state {
            case .began: libYVel = 0
            case .changed: libY = max(0, min(maxLibY, libY - t.y)); gr.setTranslation(.zero, in: self); setNeedsDisplay()
            case .ended, .cancelled: libYVel = -v.y / 60; kick()
            default: break
            }
        }
    }

    @objc private func tap(_ gr: UITapGestureRecognizer) {
        let p = gr.location(in: self)
        if tabRects[2].insetBy(dx: -6 * u, dy: -6 * u).contains(p) { settingsOpen.toggle(); setY = 0; kick(); return }
        for i in 0..<2 where tabRects[i].insetBy(dx: -4 * u, dy: -4 * u).contains(p) { openTab(i); return }
        if settingsOpen {
            for (i, r) in catRects.enumerated() where r.contains(p) { setCat = i; setY = 0; kick(); return }
            for (r, i) in tileRects where r.contains(p) {
                let items = setCats[min(setCat, setCats.count - 1)].1
                if items.indices.contains(i) { items[i].action() }
                return
            }
            return
        }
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
                if i == libSel { play(lib[i]) } else { libSel = i; tick.impactOccurred(intensity: 0.6); setNeedsDisplay() }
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
            for (i, r) in libCardRects where r.contains(p) { libSel = i; onOptions?(lib[i]); return }
        }
    }

    private func pickSort() {
        onPickList?("Sort", ["A–Z", "Newest system", "Recent"]) { [weak self] i in self?.sortMode = i; self?.rebuild(); self?.libY = 0; self?.kick() }
    }
    private func pickFilter() {
        let sys = Systems.all.filter { s in games.contains { $0.systemId == s.id } }
        onPickList?("Show", ["All Games"] + sys.map { $0.title }) { [weak self] i in
            self?.filter = i == 0 ? nil : sys[i - 1].id; self?.rebuild(); self?.libY = 0; self?.kick()
        }
    }

    /// something changed about a game (favourite, last played): rebuild the lists
    func refresh() { rebuild(); kick() }
}

private extension CGRect { var left: CGFloat { minX } }
