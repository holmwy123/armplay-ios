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

    /// folder names that mean a console (lower case), for a file type several consoles use (.iso)
    private static let aliases: [String: [String]] = [
        "nes": ["nes", "famicom", "nintendo entertainment system"], "snes": ["snes", "super nintendo", "super nes", "sfc"],
        "gba": ["game boy advance", "gba"], "n64": ["n64", "nintendo 64"], "ds": ["ds", "nds", "nintendo ds"],
        "psx": ["ps1", "psx", "playstation", "playstation 1"], "psp": ["psp", "playstation portable"],
        "gc": ["gamecube", "gc", "ngc", "nintendo gamecube"], "wii": ["wii", "nintendo wii"],
        "3ds": ["3ds", "n3ds", "nintendo 3ds"], "wiiu": ["wii u", "wiiu"],
    ]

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
            let folders = rel.lowercased().split(separator: "/").dropLast().map { String($0) }
            let sys = cands.first(where: { c in (aliases[c.id] ?? [c.id]).contains(where: { folders.contains($0) }) }) ?? cands[0]
            out.append(Game(id: rel, title: url.deletingPathExtension().lastPathComponent, systemId: sys.id, url: url))
        }
        return out.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}
