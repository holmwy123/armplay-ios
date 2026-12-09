import UIKit

/// One tappable line of the in-game menu: a small icon, then the words. (Also used, centred, for the Save / Load buttons.)
final class MenuRow: UIControl {
    private let icon = UIImageView()
    private let label = UILabel()
    private let centered: Bool

    init(symbol: String, title: String, red: Bool = false, centered: Bool = false) {
        self.centered = centered
        super.init(frame: .zero)
        let tint = red ? UIColor(red: 1, green: 0.54, blue: 0.54, alpha: 1) : UIColor.white
        icon.image = UIImage(systemName: symbol)
        icon.tintColor = tint
        icon.contentMode = .scaleAspectFit
        label.text = title
        label.textColor = tint
        label.font = .systemFont(ofSize: centered ? 15 : 16, weight: centered ? .bold : .regular)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        if centered { backgroundColor = UIColor(white: 1, alpha: 0.16) }
        addSubview(icon)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setTitle(_ t: String) { label.text = t; setNeedsLayout() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        if centered {
            label.sizeToFit()
            let tw = min(label.bounds.width, max(0, bounds.width - 44))
            let x0 = (bounds.width - (28 + tw)) / 2
            icon.frame = CGRect(x: x0, y: (h - 20) / 2, width: 20, height: 20)
            label.frame = CGRect(x: x0 + 28, y: 0, width: tw, height: h)
            layer.cornerRadius = h / 2
        } else {
            icon.frame = CGRect(x: 12, y: (h - 20) / 2, width: 20, height: 20)
            label.frame = CGRect(x: 44, y: 0, width: max(0, bounds.width - 52), height: h)
        }
    }
    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.55 : 1 } }
}

/// One save-state slot: its picture, its name and how long ago it was saved. Tap to pick it; hold to clear it.
final class SlotTile: UIControl {
    let pic = UIImageView()
    let name = UILabel()
    let time = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pic.contentMode = .scaleAspectFill
        pic.clipsToBounds = true
        pic.layer.cornerRadius = 10
        pic.backgroundColor = UIColor(white: 1, alpha: 0.12)
        name.textColor = .white
        name.font = .systemFont(ofSize: 15, weight: .bold)
        name.textAlignment = .center
        time.textColor = UIColor(white: 1, alpha: 0.55)
        time.font = .systemFont(ofSize: 11)
        time.textAlignment = .center
        layer.cornerRadius = 12
        addSubview(pic); addSubview(name); addSubview(time)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let ph = w * 0.62
        pic.frame = CGRect(x: 5, y: 5, width: w - 10, height: ph)
        name.frame = CGRect(x: 0, y: 5 + ph + 5, width: w, height: 20)
        time.frame = CGRect(x: 0, y: 5 + ph + 25, width: w, height: 15)
    }
    static func height(forWidth w: CGFloat) -> CGFloat { w * 0.62 + 5 + 5 + 20 + 15 + 6 }

    var picked: Bool = false {
        didSet { layer.borderWidth = picked ? 2 : 0; layer.borderColor = UIColor.white.cgColor }
    }
}

/// The in-game menu, made to look like the Android one: a dark rounded panel over the dimmed game, the options on the left
/// (Resume first, Quit in soft red at the bottom) and the SAVE STATES card on the right (a portrait phone stacks them).
final class PlayMenuView: UIView {
    struct Item {
        let symbol: String
        let title: () -> String
        var red = false
        let action: () -> Void
    }
    struct Slot { var name: String; var time: String; var image: UIImage? }

    var onClose: (() -> Void)?
    var onSave: ((Int) -> Void)?
    var onLoad: ((Int) -> Void)?
    var onClear: ((Int) -> Void)?
    var slots: [Slot] = [] { didSet { reloadSlots() } }
    var selected = 1 { didSet { reloadSlots() } }

    private let dim = UIView()
    private let panel = UIScrollView()
    private let holder = UIView()
    private let header = UILabel()
    private let card = UIView()
    private let cardTitle = UILabel()
    private var rows: [(MenuRow, Item)] = []
    private var tiles: [SlotTile] = []
    private let saveButton = MenuRow(symbol: "square.and.arrow.down", title: "Save", centered: true)
    private let loadButton = MenuRow(symbol: "square.and.arrow.up", title: "Load", centered: true)

    init(gameName: String, items: [Item]) {
        super.init(frame: .zero)
        dim.backgroundColor = UIColor(white: 0, alpha: 0.65)
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapDim)))
        addSubview(dim)

        panel.backgroundColor = UIColor(red: 0x1C / 255, green: 0x1F / 255, blue: 0x27 / 255, alpha: 0.94)
        panel.layer.cornerRadius = 22
        panel.clipsToBounds = true
        panel.showsVerticalScrollIndicator = false
        addSubview(panel)
        panel.addSubview(holder)

        header.text = gameName
        header.textColor = UIColor(white: 1, alpha: 0.65)
        header.font = .systemFont(ofSize: 13)
        holder.addSubview(header)
        for it in items {
            let r = MenuRow(symbol: it.symbol, title: it.title(), red: it.red)
            r.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            holder.addSubview(r)
            rows.append((r, it))
        }

        card.backgroundColor = UIColor(white: 1, alpha: 0.07)
        card.layer.cornerRadius = 18
        cardTitle.text = "SAVE STATES"
        cardTitle.textColor = UIColor(white: 1, alpha: 0.55)
        cardTitle.font = .systemFont(ofSize: 11, weight: .semibold)
        card.addSubview(cardTitle)
        for n in 1...3 {
            let t = SlotTile()
            t.tag = n
            t.addTarget(self, action: #selector(tileTapped(_:)), for: .touchUpInside)
            t.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(tileHeld(_:))))
            card.addSubview(t)
            tiles.append(t)
        }
        saveButton.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
        loadButton.addTarget(self, action: #selector(loadTapped), for: .touchUpInside)
        card.addSubview(saveButton)
        card.addSubview(loadButton)
        holder.addSubview(card)

        panel.alpha = 0; dim.alpha = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    func show() {
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            self.dim.alpha = 1; self.panel.alpha = 1
        }
    }
    func hide(_ done: @escaping () -> Void) {
        UIView.animate(withDuration: 0.14, animations: { self.alpha = 0 }, completion: { _ in done() })
    }
    func refreshTitles() { for (r, it) in rows { r.setTitle(it.title()) } }

    private func reloadSlots() {
        for (i, t) in tiles.enumerated() {
            let n = i + 1
            if i < slots.count {
                t.name.text = slots[i].name
                t.time.text = slots[i].time
                t.pic.image = slots[i].image
            }
            t.picked = (n == selected)
        }
    }

    @objc private func tapDim() { onClose?() }
    @objc private func rowTapped(_ s: MenuRow) {
        for (r, it) in rows where r === s { it.action(); refreshTitles(); return }
    }
    @objc private func tileTapped(_ s: SlotTile) { selected = s.tag }
    @objc private func tileHeld(_ g: UILongPressGestureRecognizer) {
        if g.state == .began, let t = g.view as? SlotTile { selected = t.tag; onClear?(t.tag) }
    }
    @objc private func saveTapped() { onSave?(selected) }
    @objc private func loadTapped() { onLoad?(selected) }

    override func layoutSubviews() {
        super.layoutSubviews()
        dim.frame = bounds
        let landscape = bounds.width > bounds.height
        let w = landscape ? min(780, bounds.width * 0.78) : bounds.width - 24
        let inner = w - 36
        let leftW = landscape ? inner * 0.32 : inner
        // the options
        var ly: CGFloat = 0
        header.frame = CGRect(x: 8, y: 0, width: leftW - 16, height: 24); ly += 28
        for (r, _) in rows { r.frame = CGRect(x: 0, y: ly, width: leftW, height: 44); ly += 44 }
        // the save-state card
        let cardW = landscape ? inner - leftW - 8 : inner
        let tileW = (cardW - 28 - 16) / 3
        let tileH = SlotTile.height(forWidth: tileW)
        cardTitle.frame = CGRect(x: 18, y: 12, width: cardW - 36, height: 16)
        for (i, t) in tiles.enumerated() { t.frame = CGRect(x: 14 + CGFloat(i) * (tileW + 8), y: 36, width: tileW, height: tileH) }
        let barY = 36 + tileH + 10
        let bw = (cardW - 28 - 10) / 2
        saveButton.frame = CGRect(x: 14, y: barY, width: bw, height: 44)
        loadButton.frame = CGRect(x: 14 + bw + 10, y: barY, width: bw, height: 44)
        let cardH = barY + 44 + 14
        card.frame = CGRect(x: landscape ? leftW + 8 : 0, y: landscape ? 0 : ly + 12, width: cardW, height: cardH)
        let contentH = landscape ? max(ly, cardH) : ly + 12 + cardH
        let maxH = bounds.height - 36
        let ph = min(contentH + 32, maxH)
        panel.frame = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - ph) / 2, width: w, height: ph)
        holder.frame = CGRect(x: 18, y: 16, width: inner, height: contentH)
        panel.contentSize = CGSize(width: w, height: contentH + 32)
    }
}

/// The quick menu (hold Home): a small panel at the right edge over the game, like Android's. iPhone apps can't change the phone's
/// settings, so it has what an app can do: screen brightness, and the sound / speed / rumble switches.
final class QuickPanel: UIView {
    var onClose: (() -> Void)?
    private let dim = UIView()
    private let panel = UIView()
    private let title = UILabel()
    private let info = UILabel()
    private let sun = UIImageView(image: UIImage(systemName: "sun.max"))
    private let slider = UISlider()
    private var rows: [(MenuRow, PlayMenuView.Item)] = []

    init(items: [PlayMenuView.Item]) {
        super.init(frame: .zero)
        dim.backgroundColor = UIColor(white: 0, alpha: 0.35)
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapDim)))
        addSubview(dim)
        panel.backgroundColor = UIColor(red: 0x1C / 255, green: 0x1F / 255, blue: 0x27 / 255, alpha: 0.95)
        panel.layer.cornerRadius = 22
        addSubview(panel)
        title.text = "Quick menu"
        title.textColor = UIColor(white: 1, alpha: 0.65)
        title.font = .systemFont(ofSize: 13)
        panel.addSubview(title)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
        let lvl = UIDevice.current.batteryLevel
        info.text = f.string(from: Date()) + (lvl >= 0 ? "  \u{00B7}  Battery \(Int(lvl * 100))%" : "")
        info.textColor = .white
        info.font = .systemFont(ofSize: 15, weight: .semibold)
        panel.addSubview(info)
        sun.tintColor = .white
        sun.contentMode = .scaleAspectFit
        panel.addSubview(sun)
        slider.minimumValue = 0.05; slider.maximumValue = 1
        slider.value = Float(UIScreen.main.brightness)
        slider.addTarget(self, action: #selector(brightnessChanged), for: .valueChanged)
        panel.addSubview(slider)
        for it in items {
            let r = MenuRow(symbol: it.symbol, title: it.title(), red: it.red)
            r.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            panel.addSubview(r)
            rows.append((r, it))
        }
        panel.alpha = 0; dim.alpha = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    func show() { UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) { self.dim.alpha = 1; self.panel.alpha = 1 } }
    func hide(_ done: @escaping () -> Void) { UIView.animate(withDuration: 0.14, animations: { self.alpha = 0 }, completion: { _ in done() }) }

    @objc private func tapDim() { onClose?() }
    @objc private func brightnessChanged() { UIScreen.main.brightness = CGFloat(slider.value) }
    @objc private func rowTapped(_ s: MenuRow) {
        for (r, it) in rows where r === s {
            it.action()
            for (r2, it2) in rows { r2.setTitle(it2.title()) }
            return
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dim.frame = bounds
        let w: CGFloat = min(290, bounds.width * 0.6)
        var y: CGFloat = 14
        title.frame = CGRect(x: 18, y: y, width: w - 36, height: 20); y += 24
        info.frame = CGRect(x: 18, y: y, width: w - 36, height: 22); y += 30
        sun.frame = CGRect(x: 14, y: y + 6, width: 22, height: 22)
        slider.frame = CGRect(x: 44, y: y, width: w - 44 - 16, height: 34); y += 42
        for (r, _) in rows { r.frame = CGRect(x: 4, y: y, width: w - 8, height: 44); y += 44 }
        y += 10
        let h = min(y, bounds.height - 24)
        let right = max(12, safeAreaInsets.right + 8)
        panel.frame = CGRect(x: bounds.width - w - right, y: (bounds.height - h) / 2, width: w, height: h)
    }
}
