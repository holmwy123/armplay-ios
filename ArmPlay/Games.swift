import Foundation

/// One game file found in ArmPlay's folder (the Files app shows it under ArmPlay).
struct Game: Identifiable, Hashable {
    let id: String                 // the path, relative to Documents
    let title: String
    let systemId: String
    let url: URL
}

enum Library {
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    /// games: ROMs/<console>/ (the Files app shows it under ArmPlay, and so does Finder or iTunes on a computer)
    static var romsDir: URL { documents.appendingPathComponent("ROMs", isDirectory: true) }
    /// saves, BIOS and the like: Game Data/<console>/ (named like the console's ROMs folder, as on Android)
    static func dataDir(_ systemId: String) -> URL { documents.appendingPathComponent("Game Data/\(Systems.byId(systemId)?.title ?? systemId)", isDirectory: true) }

    /// makes ROMs/<console> and Game Data/<console> for every console, so they're there to drop files into
    static func prepareFolders() {
        let fm = FileManager.default
        for s in Systems.all {
            try? fm.createDirectory(at: romsDir.appendingPathComponent(s.title, isDirectory: true), withIntermediateDirectories: true)
            try? fm.createDirectory(at: dataDir(s.id), withIntermediateDirectories: true)
        }
    }

    /// which console a file is for: its type, or for a type several consoles use (.iso) the folder it's in
    /// is a file with this name and exactly this size already in ArmPlay's folder? (then it isn't copied again)
    static func hasCopy(_ name: String, _ size: Int64) -> Bool {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return false }
        let base = documents.path
        for case let url as URL in en {
            let rel = url.path.hasPrefix(base) ? String(url.path.dropFirst(base.count + 1)) : url.lastPathComponent
            if rel == "Game Data" || rel.hasPrefix("Game Data/") { en.skipDescendants(); continue }
            if url.lastPathComponent != name { continue }
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if v?.isDirectory == true { continue }
            if Int64(v?.fileSize ?? -1) == size { return true }
        }
        return false
    }

    private static let generic: Set<String> = ["zip", "7z", "bin", "gz", "img", "m3u", "ecm"]          // (file types too common to guess: only a console's folder name decides)
    private static func systemFor(_ rel: String, _ ext: String) -> SystemInfo? {
        let cands = Systems.all.filter { $0.extensions.contains(ext) }
        if cands.isEmpty { return nil }
        let folders = rel.lowercased().split(separator: "/").dropLast().map { String($0) }
        let byFolder = cands.first(where: { c in (c.folders + [c.title.lowercased()]).contains(where: { folders.contains($0) }) })
        if let f = byFolder { return f }
        return generic.contains(ext) ? nil : cands[0]
    }

    /// Games found outside ROMs/<console> are moved there (only moved: nothing is deleted or overwritten), and the folders they leave empty are removed.
    @discardableResult
    static func tidy() -> Int {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return 0 }
        let base = documents.path
        var moves: [(URL, URL)] = []
        var dupes: [URL] = []
        for case let url as URL in en {
            let rel = url.path.hasPrefix(base) ? String(url.path.dropFirst(base.count + 1)) : url.lastPathComponent
            if rel == "Game Data" || rel.hasPrefix("Game Data/") { en.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let ext = url.pathExtension.lowercased()
            if ext == "rpx" { continue }          // (a Wii U game is a whole folder: left as it is)
            guard let sys = systemFor(rel, ext) else { continue }
            let destDir = romsDir.appendingPathComponent(sys.title, isDirectory: true)
            if rel.hasPrefix("ROMs/\(sys.title)/") { continue }
            let dest = destDir.appendingPathComponent(url.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                // the same game is already there: if it is exactly the same size, this extra copy is removed (a different size is kept, it may be another version)
                let a = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? -1, b = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? -2
                if a == b && a >= 0 { dupes.append(url) }
                continue
            }
            moves.append((url, dest))
        }
        var done = 0
        for (from, to) in moves {
            try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try fm.moveItem(at: from, to: to); done += 1 } catch { continue }
            if from.pathExtension.lowercased() == "cue" {          // a disc's data files travel with its .cue
                let dir = from.deletingLastPathComponent()
                for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where ["bin", "img", "sub", "ccd", "mdf", "mds"].contains((f as NSString).pathExtension.lowercased()) {
                    let t = to.deletingLastPathComponent().appendingPathComponent(f)
                    if !fm.fileExists(atPath: t.path) { try? fm.moveItem(at: dir.appendingPathComponent(f), to: t) }
                }
            }
        }
        for d in dupes { try? fm.removeItem(at: d) }
        // the same game twice inside ROMs (same name, same size, same console): one is kept, the one straight in its console's folder
        if let e3 = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles]) {
            var seen: [String: URL] = [:]
            var extra: [URL] = []
            for case let u as URL in e3 {
                let rel = u.path.hasPrefix(base) ? String(u.path.dropFirst(base.count + 1)) : u.lastPathComponent
                if rel == "Game Data" || rel.hasPrefix("Game Data/") { e3.skipDescendants(); continue }
                let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if v?.isDirectory == true { continue }
                let ext = u.pathExtension.lowercased()
                guard ext != "rpx", let sys = systemFor(rel, ext) else { continue }
                let key = "\(sys.id)|\(u.lastPathComponent)|\(v?.fileSize ?? -1)"
                if let first = seen[key] {
                    let direct = romsDir.appendingPathComponent(sys.title).appendingPathComponent(u.lastPathComponent).path
                    if u.path == direct { extra.append(first); seen[key] = u } else { extra.append(u) }
                } else { seen[key] = u }
            }
            for d in extra { try? fm.removeItem(at: d) }
        }
        // folders the games left empty (never ROMs or Game Data)
        var dirs: [URL] = []
        if let e2 = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in e2 {
                let rel = u.path.hasPrefix(base) ? String(u.path.dropFirst(base.count + 1)) : u.lastPathComponent
                if rel == "ROMs" || rel == "Game Data" { e2.skipDescendants(); continue }
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { dirs.append(u) }
            }
        }
        for d in dirs.sorted(by: { $0.path.count > $1.path.count }) {
            let left = ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).filter { $0 != ".DS_Store" }
            if left.isEmpty { try? fm.removeItem(at: d) }
        }
        return done
    }

    /// Every game file under Documents (not inside Game Data). A file type several consoles use (.iso) goes by the folder it's in.
    static func scan() -> [Game] {
        tidy()
        let fm = FileManager.default
        // only the ROMs folder is read: a game left outside it is moved in (or removed if it's already there) by tidy() just above
        guard let en = fm.enumerator(at: romsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [Game] = []
        let base = documents.path
        for case let url as URL in en {
            let rel = url.path.hasPrefix(base) ? String(url.path.dropFirst(base.count + 1)) : url.lastPathComponent
            if rel.hasPrefix("Game Data") { en.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let ext = url.pathExtension.lowercased()
            guard let sys = systemFor(rel, ext) else { continue }
            out.append(Game(id: rel, title: url.deletingPathExtension().lastPathComponent, systemId: sys.id, url: url))
        }
        return out.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}
