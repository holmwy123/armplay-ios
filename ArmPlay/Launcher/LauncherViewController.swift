import SwiftUI
import UIKit

final class LauncherViewController: UIViewController {
    private let launcher = LauncherView()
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
}

struct LauncherRepresentable: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> LauncherViewController { LauncherViewController() }
    func updateUIViewController(_ vc: LauncherViewController, context: Context) {}
}
