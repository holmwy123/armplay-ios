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
    private let missKey = "artMiss4"          // (4: the marks from build 34 also covered pictures that failed to download; 3: earlier builds also marked games as "no picture" when the cover list itself hadn't loaded)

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
        var have = 0, working = 0, waiting = 0, noSet = 0
        for g in games {
            if image(g) != nil { have += 1; continue }
            if busy.contains(g.id) { working += 1; continue }
            if let t = misses[g.id], now - t < 6 * 3600 { waiting += 1; continue }
            guard let lr = Systems.byId(g.systemId)?.libretro else { noSet += 1; continue }
            busy.insert(g.id)
            bySystem[lr, default: []].append(g)
        }
        let need = bySystem.values.reduce(0) { $0 + $1.count }
        Log.note("Art: \(games.count) games: \(have) have a cover, \(working) being looked up, \(waiting) tried lately without a match, \(noSet) on consoles with no cover set, \(need) to look up now" + (bySystem.isEmpty ? "" : " (" + bySystem.keys.sorted().joined(separator: ", ") + ")"))
        for (lr, list) in bySystem {
            q.async { [weak self] in
                guard let self = self else { return }
                let idx = self.index(lr)
                var found = 0, lost: [String] = []
                for g in list {
                    self.gate.wait()
                    let ok = idx.isEmpty ? false : self.grab(g, lr, idx)
                    self.gate.signal()
                    if ok { found += 1 } else if lost.count < 6 { lost.append(g.title + ": " + (self.why[g.id] ?? "?")) }
                    DispatchQueue.main.async {
                        self.busy.remove(g.id)
                        if ok { self.mem[g.id] = nil; self.none.remove(g.id); self.onNew?() }
                        else if !idx.isEmpty, (self.why[g.id] ?? "").hasPrefix("no title match") { var m = UserDefaults.standard.dictionary(forKey: self.missKey) as? [String: Double] ?? [:]; m[g.id] = Date().timeIntervalSince1970; UserDefaults.standard.set(m, forKey: self.missKey) }
                    }
                }
                Log.note("Art: \(lr): \(idx.count) covers listed, \(found) of \(list.count) games matched" + (lost.isEmpty ? "" : "; not found: " + lost.joined(separator: " | ")))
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
        // the list of the set's files comes from GitHub's file tree (the libretro-thumbnails repository for this console), as on Android: the
        // thumbnails server itself doesn't offer a folder listing
        var out: [String: [String]] = [:]
        let repo = lr.replacingOccurrences(of: " ", with: "_")
        for branch in ["master", "main"] {
            guard let url = URL(string: "https://api.github.com/repos/libretro-thumbnails/\(repo)/git/trees/\(branch)?recursive=1") else { continue }
            var req = URLRequest(url: url); req.timeoutInterval = 60; req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let sem = DispatchSemaphore(value: 0); var body: Data?; var code = 0
            URLSession.shared.dataTask(with: req) { d, r, _ in code = (r as? HTTPURLResponse)?.statusCode ?? 0; if code == 200 { body = d }; sem.signal() }.resume(); sem.wait()
            guard let data = body, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tree = json["tree"] as? [[String: Any]] else {
                Log.note("Art: \(lr): the cover list from GitHub (\(branch)) didn't load (status \(code))"); continue
            }
            for e in tree {
                guard let path = e["path"] as? String, path.hasPrefix("Named_Boxarts/"), path.hasSuffix(".png") else { continue }
                let name = String(path.dropFirst("Named_Boxarts/".count).dropLast(4))
                out[Art.key(name), default: []].append(name)
            }
            if !out.isEmpty { break }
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

    private var why: [String: String] = [:]          // a game id -> why it wasn't found (for the log)
    private let whyLock = NSLock()
    private func grab(_ g: Game, _ lr: String, _ idx: [String: [String]]) -> Bool {
        func fail(_ r: String) -> Bool { whyLock.lock(); why[g.id] = r; whyLock.unlock(); return false }
        guard let name = pick(g, idx) else { return fail("no title match for \"\(titleOf(g))\" (key \(Art.key(titleOf(g))))") }
        var enc = CharacterSet.urlPathAllowed; enc.remove(charactersIn: "&+?#")
        guard let n = name.addingPercentEncoding(withAllowedCharacters: enc), let l = lr.addingPercentEncoding(withAllowedCharacters: enc) else { return fail("bad address for \(name)") }
        _ = clean
        // the set's own files on GitHub first (that is where the list came from: every name in it is there), then the thumbnails server
        let repo = lr.replacingOccurrences(of: " ", with: "_")
        var urls: [String] = ["master", "main"].map { "https://raw.githubusercontent.com/libretro-thumbnails/\(repo)/\($0)/Named_Boxarts/\(n).png" }
        urls.append("https://thumbnails.libretro.com/\(l)/Named_Boxarts/\(n).png")
        var got: Data?; var status = 0; var err = ""
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url); req.timeoutInterval = 20
            let sem = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: req) { d, r, e in
                status = (r as? HTTPURLResponse)?.statusCode ?? 0; err = e?.localizedDescription ?? ""
                if status == 200, let d = d, d.count > 500, UIImage(data: d) != nil { got = d }
                sem.signal()
            }.resume()
            sem.wait()
            if got != nil { break }
        }
        if let d = got { try? d.write(to: file(g)); return true }
        return fail("download of \(name) failed (status \(status)\(err.isEmpty ? "" : ", " + err))")
    }
}
