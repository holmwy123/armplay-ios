import SwiftUI
import UIKit
import MultipeerConnectivity

final class LauncherViewController: UIViewController {
    let launcher = LauncherView()
    private let folderPicker = FolderPicker()
    private var playStart: Date?

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { UIDevice.current.userInterfaceIdiom == .pad ? .all : .landscape }

    override func loadView() { view = launcher }

    override func viewDidLoad() {
        super.viewDidLoad()
        launcher.onPlay = { [weak self] g in self?.play(g) }
        launcher.onOptions = { [weak self] g in self?.options(g) }
        launcher.onPickList = { [weak self] title, items, done in self?.pick(title, items, done) }
        launcher.onOpenLog = { [weak self] in
            let vc = UIHostingController(rootView: LogView())
            self?.present(vc, animated: true)
        }
        launcher.onOpenFiles = {
            let path = Library.documents.path
            if let url = URL(string: "shareddocuments://" + path) { UIApplication.shared.open(url) }
        }
        launcher.onImport = { [weak self] in self?.importGames() }
        launcher.onHostParty = { [weak self] in self?.hostParty() }
        launcher.onJoinParty = { [weak self] in self?.joinParty() }
        launcher.onWifi = { [weak self] in self?.wifiUpload() }
        folderPicker.vc = self
        launcher.onImportFolder = { [weak self] in self?.importFolder() }
        Library.prepareFolders()
        launcher.playBoot()
        launcher.setGames(Library.scan())
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        launcher.setGames(Library.scan())
    }

    private func play(_ g: Game) {
        guard let sys = Systems.byId(g.systemId), sys.core != nil else {
            let a = UIAlertController(title: "Can't play this yet", message: "\(Systems.byId(g.systemId)?.title ?? g.systemId) isn't built into ArmPlay yet.", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default)); present(a, animated: true); return
        }
        GameStats.shared.started(g.id)
        playStart = Date()
        let vc = PlayViewController(game: g, system: sys)
        vc.onClose = { [weak self] in
            if let s = self?.playStart { GameStats.shared.addPlay(g.id, seconds: Date().timeIntervalSince(s)) }
            self?.playStart = nil
            self?.dismiss(animated: true) { self?.launcher.refresh() }
        }
        present(vc, animated: true)
    }

    private func options(_ g: Game) {
        let a = UIAlertController(title: g.title, message: Systems.byId(g.systemId)?.title, preferredStyle: .actionSheet)
        a.addAction(UIAlertAction(title: "Play", style: .default) { [weak self] _ in self?.play(g) })
        let fav = GameStats.shared.isFavorite(g.id)
        a.addAction(UIAlertAction(title: fav ? "Remove from favourites" : "Add to favourites", style: .default) { [weak self] _ in
            GameStats.shared.toggleFavorite(g.id); self?.launcher.refresh()
        })
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(a, animated: true)
    }

    private func pick(_ title: String, _ items: [String], _ done: @escaping (Int) -> Void) {
        let a = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for (i, s) in items.enumerated() { a.addAction(UIAlertAction(title: s, style: .default) { _ in done(i) }) }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(a, animated: true)
    }

    // MARK: adding games
    private var wifi: WifiUpload?
    private func wifiUpload() {
        guard let ip = WifiUpload.address() else {
            let a = UIAlertController(title: "Not on Wi-Fi", message: "Connect the iPhone to the same Wi-Fi as your computer first.", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default)); present(a, animated: true); return
        }
        let w = WifiUpload()
        do { try w.start() } catch {
            let a = UIAlertController(title: "Couldn't start", message: "\(error.localizedDescription)", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default)); present(a, animated: true); return
        }
        wifi = w
        let address = "http://\(ip):\(WifiUpload.port)"
        let a = UIAlertController(title: "Send games from a computer", message: "On a computer on the same Wi-Fi, open\n\(address)\nin a web browser, then pick your games. Keep this screen open until they finish.\n\n0 received", preferredStyle: .alert)
        w.onChange = { [weak a] in a?.message = "On a computer on the same Wi-Fi, open\n\(address)\nin a web browser, then pick your games. Keep this screen open until they finish.\n\n\(w.received) received, \(w.skipped) already here (not copied)" }
        UIApplication.shared.isIdleTimerDisabled = true          // (the screen stays awake while games arrive)
        a.addAction(UIAlertAction(title: "Done", style: .default) { [weak self] _ in
            UIApplication.shared.isIdleTimerDisabled = false
            w.stop(); self?.wifi = nil; self?.launcher.setGames(Library.scan()); self?.launcher.refresh()
        })
        present(a, animated: true)
    }

    /// pick one folder (a USB drive's ROMs folder, say): every game in it is copied into ROMs/<console>/, with a progress count
    private func importFolder() {
        let pick = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        pick.allowsMultipleSelection = false
        pick.delegate = folderPicker
        present(pick, animated: true)
    }

    // MARK: parties (friends nearby join over Bluetooth / Wi-Fi and play as players 2 to 4)
    private func hostParty() {
        let a = UIAlertController(title: "Your party is open", message: "", preferredStyle: .alert)
        func refresh() {
            let p = Party.shared.players
            a.message = "Friends nearby: open ArmPlay, then Settings \u{203A} Multiplayer \u{203A} Join a party.\n\n" + (p.isEmpty ? "Nobody has joined yet." : "Playing: " + p.joined(separator: ", ") + "\n(player 2 is the first, then 3 and 4)")
        }
        refresh()
        Party.shared.host()
        Party.shared.onChange = { refresh() }
        a.addAction(UIAlertAction(title: "Close party", style: .destructive) { _ in Party.shared.onChange = nil; Party.shared.stop() })
        a.addAction(UIAlertAction(title: "Keep it open", style: .default) { _ in Party.shared.onChange = nil })
        present(a, animated: true)
    }
    private func joinParty() {
        Party.shared.stop()
        let b = MCBrowserViewController(serviceType: Party.service, session: Party.shared.session)
        b.minimumNumberOfPeers = 2; b.maximumNumberOfPeers = 2
        b.delegate = self
        present(b, animated: true)
    }

    private func importGames() {
        let pick = UIDocumentPickerViewController(forOpeningContentTypes: [.item, .folder])
        pick.allowsMultipleSelection = true
        pick.delegate = self
        present(pick, animated: true)
    }
}

struct LauncherRepresentable: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> LauncherViewController { LauncherViewController() }
    func updateUIViewController(_ vc: LauncherViewController, context: Context) {}
}


extension LauncherViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let a = UIAlertController(title: "Adding games", message: "Copying\u{2026}", preferredStyle: .alert)
        present(a, animated: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var copied = 0, skipped = 0
            /// copies a file or a whole folder; a file already here (same name, same size) is left out
            func copyIn(_ src: URL, to dir: URL) {
                let isDir = (try? src.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir {
                    let sub = dir.appendingPathComponent(src.lastPathComponent, isDirectory: true)
                    for item in (try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [] { copyIn(item, to: sub) }
                    return
                }
                let size = Int64((try? src.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
                if Library.hasCopy(src.lastPathComponent, size) { skipped += 1; return }
                let dest = dir.appendingPathComponent(src.lastPathComponent)
                if fm.fileExists(atPath: dest.path) { skipped += 1; return }
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                if (try? fm.copyItem(at: src, to: dest)) != nil { copied += 1 }
            }
            for u in urls {
                let ok = u.startAccessingSecurityScopedResource()
                copyIn(u, to: Library.documents)
                if ok { u.stopAccessingSecurityScopedResource() }
            }
            DispatchQueue.main.async { [weak self] in
                self?.launcher.setGames(Library.scan())
                self?.launcher.refresh()
                a.dismiss(animated: true) {
                    let done = UIAlertController(title: "Games added", message: "\(copied) copied" + (skipped > 0 ? ", \(skipped) already on the phone (not copied)" : ""), preferredStyle: .alert)
                    done.addAction(UIAlertAction(title: "OK", style: .default))
                    self?.present(done, animated: true)
                }
            }
        }
    }
}


/// Handles "Import from a folder": copies every game under the chosen folder into ROMs/<console>/. Nothing on the source is changed.
final class FolderPicker: NSObject, UIDocumentPickerDelegate {
    weak var vc: LauncherViewController?
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let root = urls.first, let vc = vc else { return }
        let a = UIAlertController(title: "Adding games", message: "Looking through the folder\u{2026}", preferredStyle: .alert)
        vc.present(a, animated: true)
        UIApplication.shared.isIdleTimerDisabled = true
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let ok = root.startAccessingSecurityScopedResource()
            defer { if ok { root.stopAccessingSecurityScopedResource() } }
            var items: [(URL, SystemInfo)] = []
            let base = root.resolvingSymlinksInPath().path
            if let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for case let u as URL in en {
                    if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                    let p = u.resolvingSymlinksInPath().path
                    let rel = root.lastPathComponent + (p.hasPrefix(base) ? String(p.dropFirst(base.count)) : "/" + u.lastPathComponent)
                    if let sys = Library.systemFor(rel, u.pathExtension.lowercased()) { items.append((u, sys)) }
                }
            }
            var copied = 0, skipped = 0, failed = 0
            for (i, it) in items.enumerated() {
                let (src, sys) = it
                DispatchQueue.main.async { a.message = "\(i + 1) of \(items.count)\n\(src.lastPathComponent)" }
                let size = Library.size(src)
                if Library.hasCopy(src.lastPathComponent, size) { skipped += 1; continue }
                let dir = Library.romsDir.appendingPathComponent(sys.title, isDirectory: true)
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = dir.appendingPathComponent(src.lastPathComponent)
                if fm.fileExists(atPath: dest.path) { skipped += 1; continue }
                if (try? fm.copyItem(at: src, to: dest)) != nil { copied += 1 } else { try? fm.removeItem(at: dest); failed += 1 }
            }
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = false
                vc.launcher.setGames(Library.scan()); vc.launcher.refresh()
                a.dismiss(animated: true) {
                    var msg = "\(copied) copied"
                    if skipped > 0 { msg += ", \(skipped) already on the phone (not copied)" }
                    if failed > 0 { msg += ", \(failed) couldn't be copied" }
                    if items.isEmpty { msg = "No games were found in that folder." }
                    let done = UIAlertController(title: "Games added", message: msg, preferredStyle: .alert)
                    done.addAction(UIAlertAction(title: "OK", style: .default))
                    vc.present(done, animated: true)
                }
            }
        }
    }
}


extension LauncherViewController: MCBrowserViewControllerDelegate {
    func browserViewControllerDidFinish(_ browserViewController: MCBrowserViewController) {
        browserViewController.dismiss(animated: true) { [weak self] in
            guard let self = self, Party.shared.connectedToHost else { return }
            self.present(GuestPadViewController(), animated: true)
        }
    }
    func browserViewControllerWasCancelled(_ browserViewController: MCBrowserViewController) {
        Party.shared.stop()
        browserViewController.dismiss(animated: true)
    }
}
