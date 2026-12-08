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
    /// saves, BIOS and the like: Documents/Game Data/<console>/
    static func dataDir(_ systemId: String) -> URL { documents.appendingPathComponent("Game Data/\(systemId)", isDirectory: true) }

    /// Every game file under Documents (not inside Game Data). A file type several consoles use (.iso) goes by the folder it's in.
    static func scan() -> [Game] {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: documents, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [Game] = []
        let base = documents.path
        for case let url as URL in en {
            let rel = url.path.hasPrefix(base) ? String(url.path.dropFirst(base.count + 1)) : url.lastPathComponent
            if rel.hasPrefix("Game Data") { en.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let ext = url.pathExtension.lowercased()
            let cands = Systems.all.filter { $0.extensions.contains(ext) }
            if cands.isEmpty { continue }
            let low = rel.lowercased()
            let sys = cands.first(where: { low.contains($0.title.lowercased()) || low.contains($0.id) }) ?? cands[0]
            out.append(Game(id: rel, title: url.deletingPathExtension().lastPathComponent, systemId: sys.id, url: url))
        }
        return out.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}
