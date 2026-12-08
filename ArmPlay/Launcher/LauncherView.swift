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
    var onImport: (() -> Void)?
    var onWifi: (() -> Void)?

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
    private var setVel: CGFloat = 0
    private var setDrag = false
    private var toast: String? = nil
    private var toastUntil: CFTimeInterval = 0

    // ---- layout numbers
    private var u: CGFloat = 3
    private var W: CGFloat = 0
    private var H: CGFloat = 0
    private var topH: CGFloat { 50 * u }
    private var barH: CGFloat { 44 * u }
    private var barLift: CGFloat { 5 * u }
    private var edge: CGFloat { max(18 * u, 22) }          // close to the screen\u{2019}s edges, like Android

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
        isOpaque = true
        contentScaleFactor = min(UIScreen.main.scale, 2)          // (drawn by the CPU: two pixels per point is plenty and a lot faster than three)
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
        if window != nil { contentScaleFactor = min(UIScreen.main.scale, 2); kick() }
    }

    // MARK: data
    func setGames(_ g: [Game]) {
        Art.shared.onNew = { [weak self] in self?.cardCache.removeAll(); self?.kick() }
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
        cardCache.removeAll(); setPageImg = nil; overlayImg = nil
        layoutLib()
    }

    // MARK: sizes
    override func layoutSubviews() {
        super.layoutSubviews()
        W = bounds.width; H = bounds.height
        u = min(H / 360, W / 640)
        cardCache.removeAll(); setPageImg = nil; overlayImg = nil
        layoutLib()
    }
    private var cardH: CGFloat { min(215 * u, min((H - barH - topH) * 0.64, H - barH - 8 * u - topH - 84 * u)) * 0.84 }          // square cards, like Android's default (a bit smaller)
    private var cardW: CGFloat { cardH }
    private let libCols = 5
    private var libGap: CGFloat { 22 * u }
    private var libSide: CGFloat { max(edge, 26 * u) }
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
        if settingsOpen && !setDrag {
            let f = CGFloat(max(0.5, min(3, (link?.targetTimestamp ?? 0) - (link?.timestamp ?? 0)) * 60))
            let mx = spMax
            if setY < 0 || setY > mx {          // past an end: it stretches, then springs back (like Android)
                let bound = setY < 0 ? 0 : mx
                setVel *= pow(0.5, f)
                setY += setVel * f; setY += (bound - setY) * min(1, 0.16 * f)
                if abs(setY - bound) < 0.3 { setY = bound; setVel = 0 } else { moving = true }
            } else if abs(setVel) > 0.25 {
                setY += setVel * f; setVel *= pow(0.95, f); moving = true
            } else { setVel = 0 }
        }
        if bootAt > 0 { moving = true }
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

    // MARK: background
    private var overlayImg: UIImage?
    private var overlaySize = CGSize.zero
    /// everything dark that lies over the game\u{2019}s colours (the dark layer and the two fades): made once per screen size, then just placed
    private func overlayImage() -> UIImage {
        if let i = overlayImg, overlaySize == bounds.size { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = contentScaleFactor
        let size = bounds.size
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            let all = CGRect(origin: .zero, size: size)
            argb(0xE0000000).setFill(); UIRectFill(all)
            vGradient(all, [argb(0x00000000), argb(0x1A000000), argb(0x73000000), argb(0xE6000000)], [0, 0.3, 0.65, 1])
            vGradient(all, [argb(0x55000000), argb(0x22000000), argb(0xEE000000)], [0, 0.35, 1])
        }
        overlayImg = img; overlaySize = size
        return img
    }
    private func drawBackground(k: CGFloat, homeFade: Bool) {
        argb(0xFF0B0D12).setFill(); UIRectFill(bounds)
        for (g, a) in [(bgPrev, 1 - bgFade), (bgCur, bgFade)] {
            guard let g = g, a > 0.01 else { continue }
            argb(systemColor(g.systemId)).withAlphaComponent(a * 150 / 255).setFill(); UIRectFill(bounds)
        }
        overlayImage().draw(in: bounds)
    }

    // MARK: cards (drawn once into a picture, then placed)
    private func cardImage(_ g: Game, _ w: CGFloat, _ h: CGFloat) -> UIImage {
        let key = "\(g.id)|\(Int(w))|\(Int(h))|\(Art.shared.image(g) == nil ? 0 : 1)"
        if let i = cardCache[key] { return i }
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = contentScaleFactor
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
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = contentScaleFactor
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
                accentRing(CGRect(x: box.minX - 2.6 * u, y: cy - ch * k / 2 - 2.6 * u, width: box.width + 5.2 * u, height: ch * k + 5.2 * u), 10.6 * u, 3.2 * u)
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
        let lo = px(a - half), hi = px(a + half)
        if hi < -4 * u || lo > W + 4 * u { return CGRect(x: lo, y: cy - h / 2, width: max(0, hi - lo), height: h) }          // (off the screen: nothing to draw)
        let strips = 10
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        let cg = img.cgImage
        let pw = CGFloat(cg?.width ?? 1), ph = CGFloat(cg?.height ?? 1)
        for j in 0..<strips {
            let t0 = (a - half) + 2 * half * CGFloat(j) / CGFloat(strips)
            let t1 = (a - half) + 2 * half * CGFloat(j + 1) / CGFloat(strips)
            let x0 = px(t0), x1 = px(t1)
            let s = (sc(t0) + sc(t1)) / 2
            let sw = x1 - x0
            if sw <= 0 { continue }
            minX = min(minX, x0); maxX = max(maxX, x1)
            if x1 < 0 || x0 > W { continue }
            let hh = h * s
            let dest = CGRect(x: x0 - 0.3, y: cy - hh / 2, width: sw + 0.6, height: hh)
            // this strip\u{2019}s part of the picture, cut out and placed (no clipping, no drawing the whole picture again for every strip)
            let src = CGRect(x: floor(pw * CGFloat(j) / CGFloat(strips)), y: 0, width: ceil(pw / CGFloat(strips)) + 1, height: ph)
            if let cg = cg, let part = cg.cropping(to: src) { UIImage(cgImage: part, scale: img.scale, orientation: .up).draw(in: dest) }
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

    // MARK: Settings (same pages as Android: six sections on the left, headings and tiles on the right)
    private struct SetItem { var label: String; var value: String? = nil; var sub: String? = nil; var head = false; var action: (() -> Void)? = nil }
    private func hd(_ t: String) -> SetItem { SetItem(label: t, head: true) }
    private func soon(_ names: [String]) -> [SetItem] { names.map { SetItem(label: $0, sub: "Not on iPhone yet") } }
    private func ver() -> String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "" }
    private var setCats: [(String, [SetItem])] {
        let sortNames: [String] = ["A\u{2013}Z", "Console", "Recent"]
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
        gamesPage.append(SetItem(label: "Import games", value: "From Files or iCloud", action: { [weak self] in self?.settingsOpen = false; self?.onImport?() }))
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
        play += soon(["Rumble", "Controller shortcuts", "Screenshot"])
        play.append(hd("Over your games"))
        play += soon(["Quick menu", "Performance display", "Volume"])

        var multi: [SetItem] = [hd("Party")]
        multi += soon(["Party", "Join a party"])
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
    private var spMax: CGFloat { max(0, spLayout(setCats[min(setCat, 5)].1).1 - (H - spTop - 14 * u)) }

    /// what was behind Settings when it opened, small and blurred (made once, so the page stays quick)
    private func snapBehind() {
        guard W > 0 else { return }
        let sw = max(1, W / 8), sh = max(1, H / 8)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let small = UIGraphicsImageRenderer(size: CGSize(width: sw, height: sh), format: fmt).image { r in
            r.cgContext.scaleBy(x: sw / W, y: sh / H)
            drawBackground(k: tab == 0 ? 1 : 0.8, homeFade: true)
            if tabX < 0.5 { drawHome(1 - tabX * 2) } else { drawLibrary(tabX * 2 - 1) }
        }
        if let ci = CIImage(image: small), let f = CIFilter(name: "CIGaussianBlur") {
            f.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey); f.setValue(3, forKey: kCIInputRadiusKey)
            if let out = f.outputImage, let cg = LauncherView.ciCtx.createCGImage(out, from: ci.extent) { setBg = UIImage(cgImage: cg); return }
        }
        setBg = small
    }
    private static let ciCtx = CIContext()
    private var setBg: UIImage?

    private func openSettings() { snapBehind(); setPageImg = nil; settingsOpen = true; setY = 0; setVel = 0; kick() }
    private func closeSettings() { settingsOpen = false; kick() }

    /// a person, solid: a round head over rounded shoulders (r = its half-height); the same shapes as on Android
    private func person(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: cx - r * 0.4, y: cy - r * 0.42 - r * 0.4, width: r * 0.8, height: r * 0.8)).fill()
        let rf = CGRect(x: cx - r * 0.78, y: cy + r * 0.08, width: r * 1.56, height: r * 1.42)
        let p = UIBezierPath()
        p.move(to: CGPoint(x: cx - r * 0.78, y: cy + r * 0.95))
        p.addLine(to: CGPoint(x: rf.minX, y: rf.midY))
        let t = CGAffineTransform(translationX: rf.midX, y: rf.midY).scaledBy(x: rf.width / 2, y: rf.height / 2)
        let arc = UIBezierPath(); arc.addArc(withCenter: .zero, radius: 1, startAngle: .pi, endAngle: 2 * .pi, clockwise: true); arc.apply(t)
        p.append(arc)
        p.addLine(to: CGPoint(x: cx + r * 0.78, y: cy + r * 0.95)); p.close()
        p.fill()
    }
    private func evenOdd(_ build: (UIBezierPath) -> Void) { let p = UIBezierPath(); p.usesEvenOddFillRule = true; build(p); UIColor.white.setFill(); p.fill() }
    private func rr(_ r: CGRect, _ rad: CGFloat) -> UIBezierPath { UIBezierPath(roundedRect: r, cornerRadius: rad) }
    private func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> UIBezierPath { UIBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

    /// the Settings sections' icons: solid white shapes, drawn exactly as Android does (palette, cartridge, controller, two people, screen and phone, person)
    private func drawSetIcon(_ name: String, _ cx: CGFloat, _ cy: CGFloat, _ s: CGFloat) {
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
            argb(0xFF16181F).setFill(); rr(ph.insetBy(dx: -h * 0.1, dy: -h * 0.1), h * 0.2).fill()
            UIColor.white.setFill(); rr(ph, h * 0.14).fill()
        default: person(cx, cy + h * 0.02, h)
        }
    }

    private func drawSettings() {
        let c = ctx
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
        catRects = []; tileRects = []
        let pitch = min(54 * u, (H - spTop - 10 * u) / CGFloat(cats.count))
        for (i, cat) in cats.enumerated() {
            let y = spTop + CGFloat(i) * pitch, rh = pitch - 4 * u
            let r = CGRect(x: setL - 8 * u, y: y, width: spSideW + 8 * u, height: rh)
            catRects.append(r)
            rrect(r, 14 * u, i == setCat ? argb(0x33FFFFFF) : argb(0x14FFFFFF))
            let isz = min(22 * u, rh * 0.5)
            drawSetIcon(cat.0, setL + 6 * u + isz / 2, y + rh / 2, isz)
            let f = font((rh < 40 * u ? 14 : 15.5) * u, .medium)
            text(ellipsize(cat.0, f, spSideW - (14 * u + isz) - 4 * u), setL + 14 * u + isz, y + rh / 2 + f.pointSize * 0.35, f, .white)
        }
        let items = cats[min(setCat, cats.count - 1)].1
        let (lay, total) = spLayout(items)
        let tw = spTileW, th = spTileH
        for (i, it) in items.enumerated() where !it.head {
            tileRects.append((CGRect(x: lay[i].x, y: spTop + lay[i].y - setY, width: tw, height: th), i))
        }
        // the page is drawn once into a tall picture; scrolling only slides the picture (that is what keeps it smooth)
        if setPageImg == nil || setPageKey != setCat || setPageW != W {
            let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false; fmt.scale = contentScaleFactor
            let size = CGSize(width: W - spX0 + 6 * u, height: max(total, 1))
            setPageImg = UIGraphicsImageRenderer(size: size, format: fmt).image { r in
                r.cgContext.translateBy(x: -spX0, y: 0)
                drawSetItems(items, lay, tw, th)
            }
            setPageKey = setCat; setPageW = W
        }
        c.saveGState(); c.clip(to: CGRect(x: spX0 - 6 * u, y: spTop - 6 * u, width: W, height: H))
        setPageImg?.draw(at: CGPoint(x: spX0, y: spTop - setY))
        c.restoreGState()
    }
    private var setPageImg: UIImage?
    private var setPageKey = -1
    private var setPageW: CGFloat = 0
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
    private func drawBoot() {
        let t = CACurrentMediaTime() - bootAt
        guard bootAt > 0 else { return }
        if t > 2.1 { bootAt = 0; return }
        let fade = t < 1.6 ? 1.0 : max(0, 1 - (t - 1.6) / 0.5)
        argb(0xFF0B0D12).withAlphaComponent(CGFloat(fade)).setFill(); UIRectFill(bounds)
        let k = CGFloat(min(1, t / 0.6)); let ease = 1 - pow(1 - k, 3)
        let s = 44 * u * (0.8 + 0.2 * ease)
        let c = ctx; c.saveGState(); c.setAlpha(CGFloat(fade) * ease)
        drawLogo(W / 2, H / 2 - 12 * u, s)
        text("ArmPlay", W / 2, H / 2 + 52 * u, font(26 * u, .bold), .white, align: 1)
        c.restoreGState()
    }

    // MARK: draw
    override func draw(_ rect: CGRect) {
        guard W > 0 else { return }
        drawBackground(k: tab == 0 ? 1 : 0.8, homeFade: true)
        if settingsOpen { drawSettings(); drawToast(); drawBoot(); return }
        if tabX > 0.001 && tabX < 0.999 || true {
            if tabX < 0.5 { drawHome(1 - tabX * 2) } else { drawLibrary(tabX * 2 - 1) }
        }
        drawTopBar()
        drawToast()
        drawBoot()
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
            switch gr.state {
            case .began: setVel = 0; setDrag = true
            case .changed:
                let over = setY < 0 || setY > spMax
                setY -= t.y * (over ? 0.35 : 1); setY = max(-70 * u, min(spMax + 70 * u, setY))
                gr.setTranslation(.zero, in: self); setNeedsDisplay()
            case .ended, .cancelled: setDrag = false; setVel = -v.y / 60; kick()
            default: break
            }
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
        if bootAt > 0 { bootAt = 0; kick(); return }
        if settingsOpen {
            if settingsBack.contains(p) { closeSettings(); return }
            for (i, r) in catRects.enumerated() where r.contains(p) { setCat = i; setY = 0; setVel = 0; kick(); return }
            for (r, i) in tileRects where r.contains(p) {
                let items = setCats[min(setCat, setCats.count - 1)].1
                if items.indices.contains(i) { items[i].action?() }
                return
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
        onPickList?("Sort", ["A–Z", "Newest system", "Recent"]) { [weak self] i in self?.sortMode = i; self?.setPageImg = nil; self?.rebuild(); self?.libY = 0; self?.kick() }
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
