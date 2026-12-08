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
    /// games taken out as duplicates wait here a week before they're really removed
    static var removedDir: URL { documents.appendingPathComponent("Removed duplicates", isDirectory: true) }

    /// makes just the two main folders. A console's folder is only made when a game for it arrives (nothing empty is left lying about).
    static func prepareFolders() {
        let fm = FileManager.default
        try? fm.createDirectory(at: romsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: documents.appendingPathComponent("Game Data", isDirectory: true), withIntermediateDirectories: true)
    }

    /// a path relative to Documents, whatever way the system spells the folder (/var or /private/var)
    private static func rel(_ url: URL) -> String {
        let base = documents.resolvingSymlinksInPath().path
        let p = url.resolvingSymlinksInPath().path
        return p.hasPrefix(base + "/") ? String(p.dropFirst(base.count + 1)) : p
    }
    private static func isSkipped(_ rel: String) -> Bool {
        rel == "Game Data" || rel.hasPrefix("Game Data/") || rel == "Removed duplicates" || rel.hasPrefix("Removed duplicates/")
    }
    /// the very same file on disk (not just the same name)?
    private static func sameFile(_ a: URL, _ b: URL) -> Bool {
        if a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path { return true }
        let ia = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject
        let ib = try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject
        if let x = ia, let y = ib, x.isEqual(y) { return true }
        return false
    }
    private static func size(_ u: URL) -> Int64 { Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1) }

    /// is a file with this name and exactly this size already in ArmPlay's folder? (then it isn't copied again)
    static func hasCopy(_ name: String, _ size: Int64) -> Bool {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return false }
        for case let url as URL in en {
            if isSkipped(rel(url)) { en.skipDescendants(); continue }
            if url.lastPathComponent != name { continue }
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if v?.isDirectory == true { continue }
            if Int64(v?.fileSize ?? -1) == size { return true }
        }
        return false
    }

    private static let generic: Set<String> = ["zip", "7z", "bin", "gz", "img", "m3u", "ecm"]          // (file types too common to guess: only a console's folder name decides)
    /// which console a file is for: its type, or for a type several consoles use (.iso) the folder it's in
    private static func systemFor(_ rel: String, _ ext: String) -> SystemInfo? {
        let cands = Systems.all.filter { $0.extensions.contains(ext) }
        if cands.isEmpty { return nil }
        let folders = rel.lowercased().split(separator: "/").dropLast().map { String($0) }
        let byFolder = cands.first(where: { c in (c.folders + [c.title.lowercased()]).contains(where: { folders.contains($0) }) })
        if let f = byFolder { return f }
        return generic.contains(ext) ? nil : cands[0]
    }

    /// Games found outside ROMs/<console> are MOVED there. A game is only ever taken out if the very same game (same name, same size) is already
    /// in ROMs as a different file; it then waits a week in "Removed duplicates" before it's really deleted. A game in its console's ROMs folder is never touched.
    @discardableResult
    static func tidy() -> Int {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
        var moves: [(URL, URL)] = []
        var dupes: [URL] = []
        for case let url as URL in en {
            let r = rel(url)
            if isSkipped(r) { en.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let ext = url.pathExtension.lowercased()
            if ext == "rpx" { continue }          // (a Wii U game is a whole folder: left as it is)
            guard let sys = systemFor(r, ext) else { continue }
            if r.hasPrefix("ROMs/\(sys.title)/") { continue }          // (already in its console's folder: left exactly as it is)
            let dest = romsDir.appendingPathComponent(sys.title, isDirectory: true).appendingPathComponent(url.lastPathComponent)
            if sameFile(url, dest) { continue }
            if fm.fileExists(atPath: dest.path) {
                let a = size(url), b = size(dest)
                if a >= 0 && a == b { dupes.append(url) }          // exactly the same size and name: this is an extra copy of what's in ROMs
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
        removeCopies(dupes)
        purgeRemoved()
        removeEmptyFolders()
        return done
    }

    /// extra copies wait in Removed duplicates/<day> for a week, then they're deleted
    private static func removeCopies(_ list: [URL]) {
        guard !list.isEmpty else { return }
        let fm = FileManager.default
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let day = removedDir.appendingPathComponent(f.string(from: Date()), isDirectory: true)
        try? fm.createDirectory(at: day, withIntermediateDirectories: true)
        for u in list {
            var t = day.appendingPathComponent(u.lastPathComponent); var n = 2
            while fm.fileExists(atPath: t.path) { t = day.appendingPathComponent("\(n) " + u.lastPathComponent); n += 1 }
            try? fm.moveItem(at: u, to: t)
        }
    }
    private static func purgeRemoved() {
        let fm = FileManager.default
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        for name in (try? fm.contentsOfDirectory(atPath: removedDir.path)) ?? [] {
            if let d = f.date(from: name), Date().timeIntervalSince(d) > 7 * 86400 { try? fm.removeItem(at: removedDir.appendingPathComponent(name)) }
        }
        if ((try? fm.contentsOfDirectory(atPath: removedDir.path)) ?? ["x"]).isEmpty { try? fm.removeItem(at: removedDir) }
    }
    /// folders with nothing in them (a console's folder before any game arrived, or after its games were moved): removed. Never ROMs or Game Data themselves.
    private static func removeEmptyFolders() {
        let fm = FileManager.default
        var dirs: [URL] = []
        if let e = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                let r = rel(u)
                if r == "ROMs" || r == "Game Data" || r == "Removed duplicates" || r.hasPrefix("Removed duplicates/") { continue }
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { dirs.append(u) }
            }
        }
        for d in dirs.sorted(by: { $0.path.count > $1.path.count }) {
            let left = ((try? fm.contentsOfDirectory(atPath: d.path)) ?? ["x"]).filter { $0 != ".DS_Store" }
            if left.isEmpty { try? fm.removeItem(at: d) }          // (only ever an empty folder)
        }
    }

    /// Every game file under ROMs.
    static func scan() -> [Game] {
        tidy()
        let fm = FileManager.default
        // only the ROMs folder is read: a game left outside it is moved in by tidy() just above
        guard let en = fm.enumerator(at: romsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [Game] = []
        for case let url as URL in en {
            let r = rel(url)
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let ext = url.pathExtension.lowercased()
            guard let sys = systemFor(r, ext) else { continue }
            out.append(Game(id: r, title: url.deletingPathExtension().lastPathComponent, systemId: sys.id, url: url))
        }
        return out.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}
