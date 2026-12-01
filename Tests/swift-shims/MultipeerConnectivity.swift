// Minimal stand-in for MultipeerConnectivity (Linux type-check only).
import Foundation

open class MCPeerID: NSObject {
    public let displayName: String
    public init(displayName myDisplayName: String) { displayName = myDisplayName }
}

public enum MCSessionState: Int { case notConnected = 0, connecting = 1, connected = 2 }
public enum MCEncryptionPreference: Int { case optional = 0, required = 1, none = 2 }
public enum MCSessionSendDataMode: Int { case reliable = 0, unreliable = 1 }

public protocol MCSessionDelegate: AnyObject {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState)
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID)
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID)
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress)
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?)
}

open class MCSession: NSObject {
    public weak var delegate: MCSessionDelegate?
    public init(peer myPeerID: MCPeerID, securityIdentity identity: [Any]?, encryptionPreference: MCEncryptionPreference) {}
    public func disconnect() {}
    public func send(_ data: Data, toPeers peerIDs: [MCPeerID], with mode: MCSessionSendDataMode) throws {}
}

public protocol MCNearbyServiceAdvertiserDelegate: AnyObject {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void)
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error)
}
extension MCNearbyServiceAdvertiserDelegate {
    // optional in the real SDK
    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {}
}

open class MCNearbyServiceAdvertiser: NSObject {
    public weak var delegate: MCNearbyServiceAdvertiserDelegate?
    public init(peer myPeerID: MCPeerID, discoveryInfo info: [String: String]?, serviceType: String) {}
    public func startAdvertisingPeer() {}
    public func stopAdvertisingPeer() {}
}

public protocol MCNearbyServiceBrowserDelegate: AnyObject {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?)
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID)
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error)
}
extension MCNearbyServiceBrowserDelegate {
    // optional in the real SDK
    public func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {}
}

open class MCNearbyServiceBrowser: NSObject {
    public weak var delegate: MCNearbyServiceBrowserDelegate?
    public init(peer myPeerID: MCPeerID, serviceType: String) {}
    public func startBrowsingForPeers() {}
    public func stopBrowsingForPeers() {}
    public func invitePeer(_ peerID: MCPeerID, to session: MCSession, withContext context: Data?, timeout: TimeInterval) {}
}
