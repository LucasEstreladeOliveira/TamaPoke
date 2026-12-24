import Foundation
import MultipeerConnectivity

/// Finds other TamaPoke iPhones nearby and carries a trade's messages
/// (MultipeerConnectivity: Wi-Fi or Bluetooth, no internet or Mac needed).
/// Each phone looks and shows itself at once; one invites, the other accepts.
@MainActor
final class TradeLink: NSObject, ObservableObject {
    static let service = "tamapoke-trade"   // Info.plist NSBonjourServices: _tamapoke-trade._tcp/_udp

    @Published private(set) var nearby: [MCPeerID] = []
    @Published private(set) var invitedBy: MCPeerID?
    @Published private(set) var connecting: MCPeerID?
    @Published private(set) var connected: MCPeerID?

    var onMessage: ((TradeMessage) -> Void)?
    var onConnected: (() -> Void)?
    var onDisconnected: (() -> Void)?

    private var me: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var pendingInvite: ((Bool, MCSession?) -> Void)?

    func start(name: String) {
        stop()
        let me = MCPeerID(displayName: String(name.prefix(30)))
        self.me = me
        let s = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        session = s
        let a = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: nil, serviceType: Self.service)
        a.delegate = self
        a.startAdvertisingPeer()
        advertiser = a
        let b = MCNearbyServiceBrowser(peer: me, serviceType: Self.service)
        b.delegate = self
        b.startBrowsingForPeers()
        browser = b
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        pendingInvite?(false, nil)
        pendingInvite = nil
        session?.disconnect()
        session?.delegate = nil
        advertiser = nil
        browser = nil
        session = nil
        nearby = []
        invitedBy = nil
        connecting = nil
        connected = nil
    }

    func invite(_ peer: MCPeerID) {
        guard let session, connected == nil else { return }
        connecting = peer
        browser?.invitePeer(peer, to: session, withContext: nil, timeout: 30)
    }

    func answer(_ yes: Bool) {
        if yes { connecting = invitedBy }
        pendingInvite?(yes, yes ? session : nil)
        pendingInvite = nil
        invitedBy = nil
    }

    func send(_ m: TradeMessage) {
        guard let session, let c = connected, let d = try? JSONEncoder().encode(m) else { return }
        try? session.send(d, toPeers: [c], with: .reliable)
    }

    // the delegates run on MultipeerConnectivity's queues: on to the main one, in order
    nonisolated private func onMain(_ f: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { f() } }
    }
}

extension TradeLink: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        onMain { [weak self] in
            guard let self, session === self.session else { return }
            switch state {
            case .connected:
                guard self.connected == nil else { return }
                self.connected = peerID
                self.connecting = nil
                self.onConnected?()
            case .notConnected:
                if self.connected == peerID {
                    self.connected = nil
                    self.onDisconnected?()
                } else if self.connecting == peerID {
                    self.connecting = nil
                }
            default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard data.count < 256 * 1024, let m = try? JSONDecoder().decode(TradeMessage.self, from: data) else { return }
        onMain { [weak self] in
            guard let self, session === self.session, peerID == self.connected else { return }
            self.onMessage?(m)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String,
                             fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension TradeLink: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        onMain { [weak self] in
            guard let self, self.connected == nil, self.connecting == nil, self.pendingInvite == nil else {
                invitationHandler(false, nil)
                return
            }
            self.invitedBy = peerID
            self.pendingInvite = invitationHandler
        }
    }
}

extension TradeLink: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        onMain { [weak self] in
            guard let self, peerID != self.me, !self.nearby.contains(peerID) else { return }
            self.nearby.append(peerID)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        onMain { [weak self] in self?.nearby.removeAll { $0 == peerID } }
    }
}
