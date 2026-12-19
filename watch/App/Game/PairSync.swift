import Foundation
import WatchConnectivity

/// One game on two devices: the iPhone app and the watch app hand each other the
/// whole game (every pet's saved state, the engine's `nvs.*` keys, plus the app's
/// own: catches waiting for the PC, outfits) over WatchConnectivity.
///
/// The side you played on last wins: every action stamps the game with the time
/// and sends it (as the session's application context, which waits for the other
/// app to run, and as a message when it's open right now). A device takes a game
/// only if its stamp is newer than its own. Time passing needs no syncing: the
/// engine works out what happened while away from the saved clock, the same on
/// both. Before a game is replaced, the old one is kept as a backup.
///
/// The watch holds the original game. The iPhone app starts empty and waits for
/// it (`seeded`), so a fresh phone can never overwrite your pets.
@MainActor
final class PairSync: NSObject, ObservableObject {
    static let shared = PairSync()

    /// Has a game: always on the watch; on the iPhone once one came from the
    /// watch, or after choosing to play without it.
    @Published private(set) var seeded: Bool
    /// The other app is installed (and, for the iPhone, a watch is paired).
    @Published private(set) var counterpartInstalled = false
    /// The other app is open right now: changes arrive at once.
    @Published private(set) var reachable = false
    @Published private(set) var lastReceived: Date?
    @Published private(set) var lastSent: Date?

    /// Called after a game from the other device has been written (reload it).
    var onApply: (() -> Void)?
    /// Called before the game is read for sending (bring the saves up to date).
    var beforeSnapshot: (() -> Void)?

    /// The app's own keys that are part of the game (besides the engine's nvs.*).
    static let appKeys: Set<String> = ["caught.pending", GameStore.farewellsKey, "link.received", Wardrobe.storageKey]

    private static let stampKey = "pair.stamp"
    private static let seededKey = "pair.seeded"
    private static let backupKey = "pair.backup"

    private var stamp: Double {
        get { UserDefaults.standard.double(forKey: Self.stampKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.stampKey) }
    }

    private var started = false
    private var pendingSend: Task<Void, Never>?

    override init() {
        #if os(watchOS)
        seeded = true
        #else
        seeded = UserDefaults.standard.bool(forKey: Self.seededKey)
        #endif
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        #if os(watchOS)
        // the original game: older than anything a new phone could make, newer than nothing
        if UserDefaults.standard.object(forKey: Self.stampKey) == nil { stamp = 1 }
        #endif
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    #if os(iOS)
    /// Play on the iPhone without a watch game (a new game here).
    func startWithoutWatch() {
        seeded = true
        UserDefaults.standard.set(true, forKey: Self.seededKey)
    }

    /// Ask the watch app for its game, when it's open.
    func requestGame() {
        let s = WCSession.default
        guard s.activationState == .activated, s.isReachable else { return }
        s.sendMessage(["want": true], replyHandler: { reply in
            guard let snap = reply["snapshot"] as? [String: Any] else { return }
            Task { @MainActor in PairSync.shared.receive(snap) }
        }, errorHandler: nil)
    }
    #endif

    // MARK: sending

    /// The player did something: the other device should have it.
    func localChange() {
        stamp = Date().timeIntervalSince1970
        pendingSend?.cancel()
        pendingSend = Task {
            try? await Task.sleep(for: .seconds(1))   // a burst of taps goes as one
            guard !Task.isCancelled else { return }
            send()
        }
    }

    /// Hand the game over now (also when the app goes to the background).
    func send() {
        let s = WCSession.default
        guard seeded, WCSession.isSupported(), s.activationState == .activated, counterpartInstalled else {
            #if DEBUG
            print("PAIRSYNC not sending: seeded \(seeded) active \(s.activationState == .activated) other app \(counterpartInstalled)")
            #endif
            return
        }
        let snap = snapshot()
        try? s.updateApplicationContext(snap)
        if s.isReachable { s.sendMessage(["snapshot": snap], replyHandler: nil, errorHandler: nil) }
        lastSent = Date()
        #if DEBUG
        print("PAIRSYNC sent stamp \(stamp), reachable \(s.isReachable)")
        #endif
    }

    func snapshot() -> [String: Any] {
        beforeSnapshot?()
        return ["v": 1, "stamp": stamp, "keys": Self.gameKeys()]
    }

    private static func isGameKey(_ k: String) -> Bool { k.hasPrefix("nvs.") || appKeys.contains(k) }

    private static func gameKeys() -> [String: Any] {
        UserDefaults.standard.dictionaryRepresentation().filter { isGameKey($0.key) }
    }

    // MARK: receiving

    func receive(_ snap: [String: Any]) {
        guard snap["v"] as? Int == 1, let s = snap["stamp"] as? Double, let keys = snap["keys"] as? [String: Any],
              !keys.isEmpty else { return }
        // newer than ours; a phone without a game takes the watch's whatever its stamp
        guard s > stamp || !seeded else { return }
        let d = UserDefaults.standard
        d.set(Self.gameKeys(), forKey: Self.backupKey)   // the game this replaces, just in case
        for k in d.dictionaryRepresentation().keys where Self.isGameKey(k) { d.removeObject(forKey: k) }
        for (k, v) in keys where Self.isGameKey(k) { d.set(v, forKey: k) }
        stamp = s
        if !seeded {
            seeded = true
            d.set(true, forKey: Self.seededKey)
        }
        lastReceived = Date()
        #if DEBUG
        print("PAIRSYNC took a game, stamp \(s), \(keys.count) keys")
        #endif
        onApply?()
    }

    fileprivate func update(from session: WCSession) {
        #if os(iOS)
        counterpartInstalled = session.isPaired && session.isWatchAppInstalled
        #else
        counterpartInstalled = session.isCompanionAppInstalled
        #endif
        reachable = session.isReachable
    }
}

extension PairSync: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        Task { @MainActor in
            let me = PairSync.shared
            me.update(from: session)
            if !context.isEmpty { me.receive(context) }   // what arrived while we were closed
            #if os(iOS)
            if !me.seeded { me.requestGame() }
            #endif
            // what changed here while the other couldn't hear (it keeps only a newer game);
            // the watch's also gives a phone that's waiting its game
            me.send()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            let me = PairSync.shared
            me.update(from: session)
            guard session.isReachable else { return }
            #if os(iOS)
            if !me.seeded { me.requestGame() }
            #endif
            me.send()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        Task { @MainActor in PairSync.shared.receive(context) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let snap = message["snapshot"] as? [String: Any] else { return }
        Task { @MainActor in PairSync.shared.receive(snap) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            let me = PairSync.shared
            if message["want"] != nil, me.seeded {
                replyHandler(["snapshot": me.snapshot()])
            } else {
                if let snap = message["snapshot"] as? [String: Any] { me.receive(snap) }
                replyHandler([:])
            }
        }
    }

    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            let me = PairSync.shared
            let had = me.counterpartInstalled
            me.update(from: session)
            if !had && me.counterpartInstalled { me.send() }   // the watch app just got installed
        }
    }
    #else
    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        Task { @MainActor in
            let me = PairSync.shared
            me.update(from: session)
            if me.counterpartInstalled { me.send() }
        }
    }
    #endif
}
