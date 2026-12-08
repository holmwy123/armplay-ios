import UIKit
import ImageIO

/// Box art: the free libretro thumbnail sets, matched by the game's file name (the same source Android uses first). Pictures are kept on the phone,
/// so each is fetched once; a game with no match is tried again only after a few hours. (SteamGridDB comes later, with its key.)
final class Art {
    static let shared = Art()
    var onNew: (() -> Void)?

    private var mem: [String: UIImage] = [:]
    private var busy = Set<String>()
    private var none = Set<String>()          // games known to have no picture yet (so drawing doesn't look at the disk every frame)
    private let q = DispatchQueue(label: "armplay.art", qos: .utility, attributes: .concurrent)
    private let gate = DispatchSemaphore(value: 3)
    private let missKey = "artMiss"

    private static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("art", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func file(_ g: Game) -> URL {
        let safe = g.id.replacingOccurrences(of: "/", with: "_")
        return Art.dir.appendingPathComponent(safe + ".png")
    }

    /// the picture, if it's here already (nothing is fetched by this)
    func image(_ g: Game) -> UIImage? {
        if let i = mem[g.id] { return i }
        if none.contains(g.id) { return nil }
        let f = file(g)
        guard FileManager.default.fileExists(atPath: f.path), let src = CGImageSourceCreateWithURL(f as CFURL, nil) else { none.insert(g.id); return nil }
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 600, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) else { return nil }
        let i = UIImage(cgImage: cg); mem[g.id] = i; return i
    }

    /// looks for the pictures of games that have none yet
    func fetchMissing(_ games: [Game]) {
        let misses = UserDefaults.standard.dictionary(forKey: missKey) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        for g in games {
            if image(g) != nil || busy.contains(g.id) { continue }
            if let t = misses[g.id], now - t < 6 * 3600 { continue }
            guard let lr = Systems.byId(g.systemId)?.libretro else { continue }
            busy.insert(g.id)
            q.async { [weak self] in
                guard let self = self else { return }
                self.gate.wait(); defer { self.gate.signal() }
                let ok = self.grab(g, lr)
                DispatchQueue.main.async {
                    self.busy.remove(g.id)
                    if ok { self.mem[g.id] = nil; self.none.remove(g.id); self.onNew?() }
                    else { var m = UserDefaults.standard.dictionary(forKey: self.missKey) as? [String: Double] ?? [:]; m[g.id] = Date().timeIntervalSince1970; UserDefaults.standard.set(m, forKey: self.missKey) }
                }
            }
        }
    }

    private func clean(_ s: String) -> String {
        var out = ""
        for ch in s { out.append("&*/:`<>?\\|\"".contains(ch) ? "_" : ch) }
        return out
    }
    /// the names to try: the file's own name, then its title with the common region tags added
    private func candidates(_ g: Game) -> [String] {
        let base = g.url.deletingPathExtension().lastPathComponent
        var title = base
        if let r = title.range(of: " (") ?? title.range(of: " [") { title = String(title[..<r.lowerBound]) }
        title = title.trimmingCharacters(in: .whitespaces)
        var out = [base]
        for region in ["(USA)", "(USA, Europe)", "(World)", "(Europe)", "(Japan)", "(Japan, USA)", "(USA, Australia)", "(Europe, Australia)"] { out.append("\(title) \(region)") }
        out.append(title)
        var seen = Set<String>(); return out.filter { seen.insert($0).inserted }
    }

    private func grab(_ g: Game, _ lr: String) -> Bool {
        var enc = CharacterSet.urlPathAllowed; enc.remove(charactersIn: "&+?#")
        for name in candidates(g) {
            guard let n = clean(name).addingPercentEncoding(withAllowedCharacters: enc), let l = lr.addingPercentEncoding(withAllowedCharacters: enc),
                  let url = URL(string: "https://thumbnails.libretro.com/\(l)/Named_Boxarts/\(n).png") else { continue }
            var req = URLRequest(url: url); req.timeoutInterval = 12
            let sem = DispatchSemaphore(value: 0)
            var got: Data?
            URLSession.shared.dataTask(with: req) { d, r, _ in
                if let h = r as? HTTPURLResponse, h.statusCode == 200, let d = d, d.count > 500, UIImage(data: d) != nil { got = d }
                sem.signal()
            }.resume()
            sem.wait()
            if let d = got { try? d.write(to: file(g)); return true }
        }
        return false
    }
}
