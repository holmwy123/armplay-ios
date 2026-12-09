import Foundation
import UIKit
import MultipeerConnectivity

/// A party: one phone (the host) runs the game; nearby phones join over Bluetooth / Wi-Fi and become players 2, 3 and 4,
/// using their screen as a controller. The host's own pad (or controller) stays player 1.
final class Party: NSObject {
    static let shared = Party()
    static let service = "armplay-party"
    let me = MCPeerID(displayName: UIDevice.current.name)
    lazy var session: MCSession = { let s = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required); s.delegate = self; return s }()
    private var advertiser: MCNearbyServiceAdvertiser?
    private let lock = NSLock()
    private var order: [MCPeerID] = []                    // joined players, in the order they came: player 2, 3, 4...
    private var masks: [MCPeerID: UInt32] = [:]
    private(set) var hosting = false
    /// the host's list of players changed
    var onChange: (() -> Void)?

    var players: [String] { lock.lock(); defer { lock.unlock() }; return order.map { $0.displayName } }

    func host() {
        stop()
        hosting = true
        let a = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: nil, serviceType: Party.service)
        a.delegate = self; a.startAdvertisingPeer(); advertiser = a
    }
    func stop() {
        advertiser?.stopAdvertisingPeer(); advertiser = nil
        session.disconnect()
        lock.lock(); order = []; masks = [:]; lock.unlock()
        hosting = false
        DispatchQueue.main.async { self.onChange?() }
    }
    /// what a joined player is holding down (libretro port 1 = first guest...)
    func mask(port: Int) -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        guard port >= 1, port - 1 < order.count else { return 0 }
        return masks[order[port - 1]] ?? 0
    }
    /// a guest sends its buttons to the host
    func send(_ mask: UInt32) {
        guard !session.connectedPeers.isEmpty else { return }
        var m = mask.littleEndian
        try? session.send(Data(bytes: &m, count: 4), toPeers: session.connectedPeers, with: .unreliable)
    }
    var connectedToHost: Bool { !hosting && !session.connectedPeers.isEmpty }
}

extension Party: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        lock.lock(); let full = order.count >= 3; lock.unlock()
        invitationHandler(!full, full ? nil : session)          // (a party is the host and up to three friends)
    }
}

extension Party: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        lock.lock()
        if state == .connected { if !order.contains(peerID) { order.append(peerID) } }
        else if state == .notConnected { order.removeAll { $0 == peerID }; masks[peerID] = nil }
        lock.unlock()
        DispatchQueue.main.async { self.onChange?() }
    }
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard data.count == 4 else { return }
        let m = data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
        lock.lock(); masks[peerID] = m & 0xFFFF; lock.unlock()
    }
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

/// a joined phone: its whole screen is a controller for the host's game
final class GuestPadViewController: UIViewController {
    private let pad = TouchPadView()
    private let leave = UIButton(type: .system)
    private let status = UILabel()
    var onLeave: (() -> Void)?
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override func viewDidLoad() {
        super.viewDidLoad()
        modalPresentationStyle = .fullScreen
        view.backgroundColor = UIColor(red: 0x0B / 255, green: 0x0D / 255, blue: 0x12 / 255, alpha: 1)
        status.textColor = UIColor(white: 1, alpha: 0.8); status.font = .systemFont(ofSize: 15, weight: .semibold); status.textAlignment = .center
        status.text = "Connected \u{2013} you\u{2019}re playing on the host\u{2019}s phone"
        view.addSubview(status); view.addSubview(pad)
        leave.setTitle("Leave party", for: .normal); leave.setTitleColor(.white, for: .normal)
        leave.backgroundColor = UIColor(white: 1, alpha: 0.14); leave.layer.cornerRadius = 16
        leave.contentEdgeInsets = UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        leave.addTarget(self, action: #selector(leaveTapped), for: .touchUpInside)
        view.addSubview(leave)
        pad.onChange = { held in Party.shared.send(held) }
    }
    @objc private func leaveTapped() { Party.shared.stop(); dismiss(animated: true) { self.onLeave?() } }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds, sa = view.safeAreaInsets
        pad.frame = b; pad.safe = sa; pad.setNeedsLayout()
        status.frame = CGRect(x: 0, y: max(sa.top, 10) + 4, width: b.width, height: 24)
        leave.sizeToFit()
        leave.frame.origin = CGPoint(x: b.width - leave.frame.width - max(12, sa.right), y: max(8, sa.top))
        view.bringSubviewToFront(leave)
    }
}
