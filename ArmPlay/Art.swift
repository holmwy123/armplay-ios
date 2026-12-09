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
    private let missKey = "artMiss2"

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
        var bySystem: [String: [Game]] = [:]
        for g in games {
            if image(g) != nil || busy.contains(g.id) { continue }
            if let t = misses[g.id], now - t < 6 * 3600 { continue }
            guard let lr = Systems.byId(g.systemId)?.libretro else { continue }
            busy.insert(g.id)
            bySystem[lr, default: []].append(g)
        }
        for (lr, list) in bySystem {
            q.async { [weak self] in
                guard let self = self else { return }
                let idx = self.index(lr)
                var found = 0, lost: [String] = []
                for g in list {
                    self.gate.wait()
                    let ok = idx.isEmpty ? false : self.grab(g, lr, idx)
                    self.gate.signal()
                    if ok { found += 1 } else if lost.count < 6 { lost.append(g.title) }
                    DispatchQueue.main.async {
                        self.busy.remove(g.id)
                        if ok { self.mem[g.id] = nil; self.none.remove(g.id); self.onNew?() }
                        else { var m = UserDefaults.standard.dictionary(forKey: self.missKey) as? [String: Double] ?? [:]; m[g.id] = Date().timeIntervalSince1970; UserDefaults.standard.set(m, forKey: self.missKey) }
                    }
                }
                Log.note("Art: \(lr): \(idx.count) covers listed, \(found) of \(list.count) games matched" + (lost.isEmpty ? "" : "; no match for: " + lost.joined(separator: ", ")))
            }
        }
    }

    // MARK: matching by title
    /// a name reduced to what identifies the game: no (region) or [id] tags, no punctuation, "The" ignored, a leading "0479 - " number ignored
    static func key(_ name: String) -> String {
        var s = name
        for (o, c) in [("(", ")"), ("[", "]")] as [(Character, Character)] {
            while let a = s.firstIndex(of: o), let b = s[a...].firstIndex(of: c) { s.removeSubrange(a...b) }
        }
        s = s.lowercased().replacingOccurrences(of: "&", with: "and")
        if let r = s.range(of: #"^\d{1,5}\s*-\s*(?=[a-z])"#, options: .regularExpression) { s.removeSubrange(r) }
        s = s.replacingOccurrences(of: ", the", with: "")
        if s.hasPrefix("the ") { s.removeFirst(4) }
        return String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// every picture the libretro set has for this console: [key: [file names]], kept for a week (the page is a few hundred KB)
    private func index(_ lr: String) -> [String: [String]] {
        let f = Art.dir.appendingPathComponent("index-" + lr.replacingOccurrences(of: " ", with: "_") + ".json")
        if let at = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, Date().timeIntervalSince(at) < 7 * 86400,
           let d = try? Data(contentsOf: f), let m = try? JSONDecoder().decode([String: [String]].self, from: d), !m.isEmpty { return m }
        var enc = CharacterSet.urlPathAllowed; enc.remove(charactersIn: "&+?#")
        guard let l = lr.addingPercentEncoding(withAllowedCharacters: enc), let url = URL(string: "https://thumbnails.libretro.com/\(l)/Named_Boxarts/") else { return [:] }
        var req = URLRequest(url: url); req.timeoutInterval = 40
        let sem = DispatchSemaphore(value: 0); var html: String?
        URLSession.shared.dataTask(with: req) { d, r, e in
            if let h = r as? HTTPURLResponse, h.statusCode == 200, let d = d { html = String(decoding: d, as: UTF8.self) }
            else { Log.note("Art: \(lr): the cover list didn't load (\((r as? HTTPURLResponse)?.statusCode ?? 0) \(e?.localizedDescription ?? ""))") }
            sem.signal()
        }.resume(); sem.wait()
        guard let page = html else { return [:] }
        var out: [String: [String]] = [:]
        var rest = Substring(page)
        while let a = rest.range(of: "href=\"") {
            rest = rest[a.upperBound...]
            guard let e = rest.firstIndex(of: "\"") else { break }
            let raw = String(rest[..<e]); rest = rest[e...]
            guard raw.lowercased().hasSuffix(".png"), let dec = raw.removingPercentEncoding else { continue }
            let name = String(dec.dropLast(4)).replacingOccurrences(of: "&amp;", with: "&")
            out[Art.key(name), default: []].append(name)
        }
        if !out.isEmpty, let d = try? JSONEncoder().encode(out) { try? d.write(to: f) }
        return out
    }

    private func titleOf(_ g: Game) -> String { g.url.deletingPathExtension().lastPathComponent }

    /// the file name to fetch for a game: the same title, preferring the USA / World release
    private func pick(_ g: Game, _ idx: [String: [String]]) -> String? {
        let k = Art.key(titleOf(g))
        if k.isEmpty { return nil }
        var names = idx[k] ?? []
        if names.isEmpty && k.count >= 8 {          // "Game: Subtitle" against "Game", or the other way round
            let near = idx.keys.filter { $0.hasPrefix(k) || (k.hasPrefix($0) && $0.count >= 8) }.sorted { $0.count < $1.count }
            if let first = near.first { names = idx[first] ?? [] }
        }
        if names.isEmpty { return nil }
        let own = titleOf(g)
        if names.contains(own) { return own }
        for tag in ["(USA)", "(World)", "(USA, Europe)", "(Europe)", "(Japan, USA)", "(Japan)"] { if let n = names.first(where: { $0.contains(tag) }) { return n } }
        return names.sorted().first
    }

    private func clean(_ s: String) -> String {
        var out = ""
        for ch in s { out.append("&*/:`<>?\\|\"".contains(ch) ? "_" : ch) }
        return out
    }

    private func grab(_ g: Game, _ lr: String, _ idx: [String: [String]]) -> Bool {
        guard let name = pick(g, idx) else { return false }
        var enc = CharacterSet.urlPathAllowed; enc.remove(charactersIn: "&+?#")
        guard let n = name.addingPercentEncoding(withAllowedCharacters: enc), let l = lr.addingPercentEncoding(withAllowedCharacters: enc),
              let url = URL(string: "https://thumbnails.libretro.com/\(l)/Named_Boxarts/\(n).png") else { return false }
        _ = clean
        var req = URLRequest(url: url); req.timeoutInterval = 20
        let sem = DispatchSemaphore(value: 0)
        var got: Data?
        URLSession.shared.dataTask(with: req) { d, r, _ in
            if let h = r as? HTTPURLResponse, h.statusCode == 200, let d = d, d.count > 500, UIImage(data: d) != nil { got = d }
            sem.signal()
        }.resume()
        sem.wait()
        if let d = got { try? d.write(to: file(g)); return true }
        return false
    }
}
