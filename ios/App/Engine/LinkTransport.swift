import Foundation
import MultipeerConnectivity
import Combine
import UIKit

/// Carries the link-cable messages between two devices over Bluetooth / Wi-Fi
/// (MultipeerConnectivity picks the best radio by itself).
///
/// The core hands us tiny 8-byte messages that must arrive reliably and in order;
/// MCSession's reliable mode does exactly that. `send` never blocks the emulator thread:
/// messages go through a serial queue.
///
/// Threading: control methods and every callback except `onData` run on the main thread.
/// `send` may be called from any thread; `onData` is called from a MultipeerConnectivity thread.
final class LinkTransport: NSObject, ObservableObject {
    enum Role {
        case host   // advertises, becomes player 1 (master)
        case guest  // browses and joins, becomes player 2 (slave)
    }

    enum State: Equatable {
        case idle
        case waiting            // host: advertising / guest: searching
        case connecting(String)
        case connected(String)
        case failed(String)
    }

    struct FoundHost: Identifiable, Equatable {
        let id: String
        let peer: MCPeerID
        static func == (lhs: FoundHost, rhs: FoundHost) -> Bool { return lhs.id == rhs.id }
    }

    static let serviceType = "gbaemu-link"   // 1-15 chars: lowercase letters, digits and hyphens
    private static let protocolVersion = "1"

    @Published private(set) var state: State = .idle
    @Published private(set) var foundHosts: [FoundHost] = []

    var onConnected: (() -> Void)?
    var onDisconnected: (() -> Void)?

    private let lock = NSLock()
    private var _session: MCSession?
    private var _remotePeer: MCPeerID?
    private var _connected = false
    private var _onData: ((Data) -> Void)?

    /// Called with every message received from the other device.
    var onData: ((Data) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onData
        }
        set {
            lock.lock()
            _onData = newValue
            lock.unlock()
        }
    }

    private let peerID: MCPeerID
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var role: Role = .host
    private let sendQueue = DispatchQueue(label: "gbaemu.link.send", qos: .userInteractive)

    override init() {
        var name = UIDevice.current.name
        if name.isEmpty { name = "iPhone" }
        // MCPeerID crashes with display names over 63 bytes.
        while name.utf8.count > 40 {
            name.removeLast()
        }
        peerID = MCPeerID(displayName: name)
        super.init()
    }

    deinit {
        teardown()
    }

    // MARK: - Shared state (lock)

    private var session: MCSession? {
        lock.lock()
        defer { lock.unlock() }
        return _session
    }

    private var remotePeer: MCPeerID? {
        lock.lock()
        defer { lock.unlock() }
        return _remotePeer
    }

    private var isConnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _connected
    }

    private func setShared(session: MCSession?, remotePeer: MCPeerID?, connected: Bool) {
        lock.lock()
        _session = session
        _remotePeer = remotePeer
        _connected = connected
        lock.unlock()
    }

    private func setRemotePeer(_ peer: MCPeerID?) {
        lock.lock()
        _remotePeer = peer
        lock.unlock()
    }

    private func setConnected(_ value: Bool) {
        lock.lock()
        _connected = value
        lock.unlock()
    }

    private func sendTarget() -> (MCSession, MCPeerID)? {
        lock.lock()
        defer { lock.unlock() }
        guard _connected, let session = _session, let peer = _remotePeer else { return nil }
        return (session, peer)
    }

    // MARK: - Control (main thread)

    func start(as role: Role) {
        stop()
        self.role = role
        let newSession = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .none)
        newSession.delegate = self
        setShared(session: newSession, remotePeer: nil, connected: false)

        switch role {
        case .host:
            let adv = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: ["v": LinkTransport.protocolVersion],
                                                serviceType: LinkTransport.serviceType)
            adv.delegate = self
            advertiser = adv
            adv.startAdvertisingPeer()
        case .guest:
            let br = MCNearbyServiceBrowser(peer: peerID, serviceType: LinkTransport.serviceType)
            br.delegate = self
            browser = br
            br.startBrowsingForPeers()
        }
        state = .waiting
    }

    func invite(_ host: FoundHost) {
        guard role == .guest, let session = session, let browser = browser else { return }
        state = .connecting(host.peer.displayName)
        browser.invitePeer(host.peer, to: session, withContext: nil, timeout: 20)
    }

    /// Stops advertising / browsing and drops the connection. Safe to call at any time.
    func stop() {
        let wasConnected = isConnected
        teardown()
        state = .idle
        foundHosts = []
        if wasConnected {
            onDisconnected?()
        }
    }

    private func teardown() {
        advertiser?.stopAdvertisingPeer()
        advertiser?.delegate = nil
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser?.delegate = nil
        browser = nil
        let old = session
        setShared(session: nil, remotePeer: nil, connected: false)
        old?.delegate = nil
        old?.disconnect()
    }

    /// Never blocks: the data is queued and sent in order.
    func send(_ data: Data) {
        sendQueue.async { [weak self] in
            guard let self = self, let target = self.sendTarget() else { return }
            try? target.0.send(data, toPeers: [target.1], with: .reliable)
        }
    }

    // MARK: - Events (main thread)

    private func handleSessionState(peer: MCPeerID, newState: MCSessionState) {
        switch newState {
        case .connected:
            handleConnected(to: peer)
        case .connecting:
            if !isConnected {
                state = .connecting(peer.displayName)
            }
        case .notConnected:
            handleNotConnected(peer: peer)
        @unknown default:
            break
        }
    }

    private func handleConnected(to peer: MCPeerID) {
        guard !isConnected else { return }
        setRemotePeer(peer)
        setConnected(true)
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        foundHosts = []
        state = .connected(peer.displayName)
        onConnected?()
    }

    private func handleNotConnected(peer: MCPeerID) {
        if isConnected {
            guard peer == remotePeer else { return }
            setConnected(false)
            setRemotePeer(nil)
            state = .failed("A conexão com \(peer.displayName) foi perdida.")
            onDisconnected?()
        } else if peer == remotePeer || role == .guest {
            // Invitation refused, timed out or interrupted: go back to waiting / searching.
            setRemotePeer(nil)
            state = .waiting
        }
    }
}

// MARK: - MCSessionDelegate

extension LinkTransport: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            // Ignore events of a session that has been replaced or stopped.
            guard self.session === session else { return }
            self.handleSessionState(peer: peerID, newState: state)
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        onData?(data)
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}

    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

// MARK: - Host: accept the first guest

extension LinkTransport: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async {
            guard let current = self.session, self.advertiser === advertiser,
                  !self.isConnected, self.remotePeer == nil else {
                invitationHandler(false, nil)
                return
            }
            self.setRemotePeer(peerID)
            self.state = .connecting(peerID.displayName)
            invitationHandler(true, current)
        }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async {
            self.state = .failed("Não foi possível anunciar este aparelho: \(error.localizedDescription)")
        }
    }
}

// MARK: - Guest: list the hosts around

extension LinkTransport: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        guard info?["v"] == LinkTransport.protocolVersion else { return }
        DispatchQueue.main.async {
            guard self.browser === browser else { return }
            let id = "\(peerID.displayName)#\(peerID.hash)"
            if !self.foundHosts.contains(where: { $0.id == id }) {
                self.foundHosts.append(FoundHost(id: id, peer: peerID))
            }
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            guard self.browser === browser else { return }
            self.foundHosts.removeAll { $0.peer == peerID }
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async {
            self.state = .failed("Não foi possível procurar aparelhos: \(error.localizedDescription)")
        }
    }
}
