import Foundation
import WatchConnectivity

/// One game on two devices: the iPhone app and the watch app hand each other the
/// whole game (every pet's saved state, the engine's `nvs.*` keys, plus the app's
/// own: catches waiting for the PC, outfits) over WatchConnectivity.
///
/// Every action stamps the game with the time and sends it (as the session's
/// application context, which waits for the other app to run, and as a message
/// when it's open right now). The two games are merged one Pokémon at a time
/// (`merge`): each pet has an id that follows it through the team and the time
/// it was last cared for, and the copy cared for last wins, so playing on both
/// while they can't reach each other loses nothing. A pet that left (a farewell,
/// Send to PC, a release) is remembered on both and never comes back, so it
/// can't go to the PC twice. Time passing needs no syncing: the engine works
/// out what happened while away from the saved clock, the same on both. Before
/// a game is changed, the old one is kept as a backup.
///
/// The watch holds the original game. The iPhone app starts empty and waits for
/// it (`seeded`), so a fresh phone can never overwrite your pets. Games from
/// before the per-pet merge (`migrated`) had no ids: the iPhone's game was kept
/// then, and the watch takes it whole once before merging.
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
    static let appKeys: Set<String> = ["caught.pending", GameStore.farewellsKey, "link.received", Wardrobe.storageKey,
                                       PetIdentity.departedKey, PetIdentity.sentKey,
                                       Walk.creditedKey, Walk.gaveKey, Walk.latestKey]

    private static let stampKey = "pair.stamp"
    private static let seededKey = "pair.seeded"
    private static let backupKey = "pair.backup"
    private static let migratedKey = "pair.v2"

    /// Has a game with pet ids, merged per pet (see the type's notes).
    private var migrated: Bool {
        get { UserDefaults.standard.bool(forKey: Self.migratedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.migratedKey) }
    }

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
        #else
        // the switch to the per-pet merge: the iPhone's game is the one kept
        // (the watch takes it whole the first time), so it goes out as the newest
        if seeded && !migrated {
            migrated = true
            stamp = Date().timeIntervalSince1970
        }
        #endif
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    #if os(iOS)
    /// Play on the iPhone without a watch game (a new game here).
    func startWithoutWatch() {
        seeded = true
        migrated = true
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
        let snap = snapshot()   // (a phone with pet ids leaves a game without them alone)
        try? s.updateApplicationContext(snap)
        if s.isReachable { s.sendMessage(["snapshot": snap], replyHandler: nil, errorHandler: nil) }
        lastSent = Date()
        #if DEBUG
        print("PAIRSYNC sent stamp \(stamp), reachable \(s.isReachable)")
        #endif
    }

    func snapshot() -> [String: Any] {
        beforeSnapshot?()
        return ["v": 2, "stamp": stamp, "migrated": migrated, "keys": Self.gameKeys()]
    }

    private static func isGameKey(_ k: String) -> Bool { k.hasPrefix("nvs.") || appKeys.contains(k) }

    private static func gameKeys() -> [String: Any] {
        UserDefaults.standard.dictionaryRepresentation().filter { isGameKey($0.key) }
    }

    // MARK: receiving

    func receive(_ snap: [String: Any]) {
        guard let v = snap["v"] as? Int, let s = snap["stamp"] as? Double, let keys = snap["keys"] as? [String: Any],
              !keys.isEmpty else { return }
        let theirsMigrated = v >= 2 && (snap["migrated"] as? Bool ?? false)
        if !seeded {
            replace(with: keys, stamp: s)   // a phone without a game takes the watch's, whatever its stamp
        } else if !migrated {
            // a game from before pet ids: the older app's rule (newer wins whole),
            // until a game with ids comes (from the iPhone, the first time)
            if theirsMigrated || (v == 1 && s > stamp) { replace(with: keys, stamp: s) }
        } else if theirsMigrated {
            mergeIn(keys, stamp: s)
        }
        // a game without ids, once we have them: the other app is out of date and
        // takes ours when it's updated
    }

    /// Take the other device's game as it is.
    private func replace(with keys: [String: Any], stamp s: Double) {
        write(keys)
        stamp = s
        if !seeded {
            seeded = true
            UserDefaults.standard.set(true, forKey: Self.seededKey)
        }
        if !migrated && keys.keys.contains(where: { $0.hasSuffix(".\(PetIdentity.uidKey)") }) { migrated = true }
        lastReceived = Date()
        #if DEBUG
        print("PAIRSYNC took a game, stamp \(s), \(keys.count) keys")
        #endif
        onApply?()
    }

    /// Merge the other device's game into ours, pet by pet.
    private func mergeIn(_ theirs: [String: Any], stamp s: Double) {
        beforeSnapshot?()   // our latest, saved
        let ours = Self.gameKeys()
        #if os(watchOS)
        let watchIsOurs = true
        #else
        let watchIsOurs = false
        #endif
        let merged = Self.merge(ours: ours, theirs: theirs, ourStamp: stamp, theirStamp: s, oursOnTie: watchIsOurs)
        stamp = max(stamp, s)
        lastReceived = Date()
        if !Self.same(merged, ours) {
            write(merged)
            #if DEBUG
            print("PAIRSYNC merged a game, stamp \(s)")
            #endif
            onApply?()
        }
        if !Self.same(merged, theirs) {
            // they lack something of ours: send the merged game back
            pendingSend?.cancel()
            pendingSend = Task {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                send()
            }
        }
    }

    private func write(_ keys: [String: Any]) {
        let d = UserDefaults.standard
        d.set(Self.gameKeys(), forKey: Self.backupKey)   // the game this replaces, just in case
        for k in d.dictionaryRepresentation().keys where Self.isGameKey(k) { d.removeObject(forKey: k) }
        for (k, v) in keys where Self.isGameKey(k) { d.set(v, forKey: k) }
    }

    private static func same(_ a: [String: Any], _ b: [String: Any]) -> Bool {
        NSDictionary(dictionary: a).isEqual(to: b)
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

// MARK: - one Pokémon at a time

/// Each pet's id, kept in its own save namespace (`nvs.tamapoke…`) so it moves
/// with it when the team shifts and goes when a new pet takes the slot. A pet
/// whose life ends in place (a farewell, a release, running away: an egg takes
/// its slot) gets a new id there, and the old one is remembered as gone.
@MainActor
enum PetIdentity {
    nonisolated static let uidKey = "puid"        // the pet's id
    nonisolated static let eggKey = "pegg"        // it was an egg when last seen
    nonisolated static let fromKey = "pfrom"      // the pet this egg came after
    nonisolated static let stampKey = "pstamp"    // when it was last cared for
    nonisolated static let departedKey = "team.departed"   // pets that left: never back
    nonisolated static let sentKey = "team.sent"           // pets and catches the Mac has

    nonisolated static func namespace(_ slot: Int) -> String { slot == 0 ? "tamapoke" : "tamapoke\(slot)" }
    private static func key(_ slot: Int, _ k: String) -> String { "nvs.\(namespace(slot)).\(k)" }

    /// Give new pets an id and notice pets that ended in place.
    static func update(_ team: [PetState]) {
        let d = UserDefaults.standard
        for (i, s) in team.enumerated() {
            let wasEgg = d.object(forKey: key(i, eggKey)) as? Bool
            if let uid = d.string(forKey: key(i, uidKey)) {
                if wasEgg == false && s.isEgg {
                    // its life ended here: a new egg in its place
                    departed(uid)
                    d.set(UUID().uuidString, forKey: key(i, uidKey))
                    d.set(uid, forKey: key(i, fromKey))
                    d.removeObject(forKey: key(i, stampKey))
                }
            } else {
                d.set(UUID().uuidString, forKey: key(i, uidKey))
            }
            if wasEgg != s.isEgg { d.set(s.isEgg, forKey: key(i, eggKey)) }
        }
    }

    static func uid(slot: Int) -> String? { UserDefaults.standard.string(forKey: key(slot, uidKey)) }

    /// The player looked after these pets just now.
    static func touched(_ slots: [Int]) {
        let now = Date().timeIntervalSince1970
        for i in slots { UserDefaults.standard.set(now, forKey: key(i, stampKey)) }
    }

    static func departed(_ uid: String) { add(uid, to: departedKey) }
    static func sent(_ id: String) { add(id, to: sentKey) }
    static func wasSent(_ id: String) -> Bool { (UserDefaults.standard.stringArray(forKey: sentKey) ?? []).contains(id) }

    private static func add(_ id: String, to listKey: String) {
        var l = UserDefaults.standard.stringArray(forKey: listKey) ?? []
        guard !l.contains(id) else { return }
        l.append(id)
        UserDefaults.standard.set(Array(l.suffix(PairSync.listCap)), forKey: listKey)
    }
}

extension PairSync {
    nonisolated static let listCap = 1000

    private struct Pet {
        var uid: String?
        var from: String?
        var stamp: Double
        var keys: [String: Any]   // its namespace's keys, without the prefix
    }

    private nonisolated static func pets(_ g: [String: Any]) -> [Pet] {
        let n = max(1, min(Int(TP_MAX_SLOTS), (g["nvs.tamapoke_team.slots"] as? NSNumber)?.intValue ?? 1))
        return (0..<n).map { i in
            let prefix = "nvs.\(PetIdentity.namespace(i))."
            var k: [String: Any] = [:]
            for (key, v) in g where key.hasPrefix(prefix) { k[String(key.dropFirst(prefix.count))] = v }
            return Pet(uid: k[PetIdentity.uidKey] as? String, from: k[PetIdentity.fromKey] as? String,
                       stamp: (k[PetIdentity.stampKey] as? NSNumber)?.doubleValue ?? 0, keys: k)
        }
    }

    /// The two games as one: the team in the order of the game played last (on
    /// a tie, the watch's), each pet as it was cared for last, without the pets
    /// that left on either side, plus the pets only the other has. What belongs
    /// to the player (Pokédex, streak, records) is the best of both. Lists
    /// waiting for the Mac are joined, without what it already has.
    nonisolated static func merge(ours: [String: Any], theirs: [String: Any], ourStamp: Double, theirStamp: Double,
                                  oursOnTie: Bool) -> [String: Any] {
        let mine = pets(ours), other = pets(theirs)
        let oursFirst = ourStamp != theirStamp ? ourStamp > theirStamp : oursOnTie
        let (base, rest) = oursFirst ? (mine, other) : (other, mine)
        let baseGame = oursFirst ? ours : theirs
        let departed = Set(strings(ours[PetIdentity.departedKey]) + strings(theirs[PetIdentity.departedKey]))
        let sent = Set(strings(ours[PetIdentity.sentKey]) + strings(theirs[PetIdentity.sentKey]))

        var team: [Pet] = []
        var seen = Set<String>(), after = Set<String>()
        func add(_ p: Pet) {
            if let u = p.uid { guard !departed.contains(u), seen.insert(u).inserted else { return } }
            if let f = p.from { guard after.insert(f).inserted else { return } }   // one egg after a pet that left on both
            team.append(p)
        }
        for p in base {
            if let u = p.uid, let o = rest.first(where: { $0.uid == u }), o.stamp > p.stamp { add(o) } else { add(p) }
        }
        for p in rest where p.uid != nil { add(p) }   // a pet without an id can't be matched: the base's only
        if team.isEmpty { team = base }               // never an empty team
        team = Array(team.prefix(Int(TP_MAX_SLOTS)))

        // the player's things, from every pet's copy on both sides
        var reg: [UInt8]?, shinyReg: [UInt8]?
        var best: [String: Int] = [:]
        var day = -1, streak: Any?, milestone: Any?
        for p in mine + other {
            reg = or(reg, p.keys["dexreg"] as? Data)
            shinyReg = or(shinyReg, p.keys["dexsh"] as? Data)
            for k in ["bstrk", "tmedal", "ghi", "shi"] {
                if let n = (p.keys[k] as? NSNumber)?.intValue { best[k] = max(best[k] ?? 0, n) }
            }
            if let c = (p.keys["cday"] as? NSNumber)?.intValue, c > day {
                day = c
                streak = p.keys["strk"]
                milestone = p.keys["mstone"]
            }
        }
        for i in team.indices {
            if let r = reg { team[i].keys["dexreg"] = Data(r) }
            if let r = shinyReg { team[i].keys["dexsh"] = Data(r) }
            for (k, n) in best { team[i].keys[k] = NSNumber(value: n) }
            if day >= 0 {
                team[i].keys["cday"] = NSNumber(value: day)
                if let v = streak { team[i].keys["strk"] = v }
                if let v = milestone { team[i].keys["mstone"] = v }
            }
        }

        var g = baseGame.filter { key, _ in
            !(0..<Int(TP_MAX_SLOTS)).contains { key.hasPrefix("nvs.\(PetIdentity.namespace($0)).") }
        }
        for (i, p) in team.enumerated() {
            for (k, v) in p.keys { g["nvs.\(PetIdentity.namespace(i)).\(k)"] = v }
        }
        g["nvs.tamapoke_team.slots"] = NSNumber(value: team.count)
        let active = (baseGame["nvs.tamapoke_team.active"] as? NSNumber)?.intValue ?? 0
        let activeUid = base.indices.contains(active) ? base[active].uid : nil
        g["nvs.tamapoke_team.active"] = NSNumber(value: team.firstIndex { $0.uid != nil && $0.uid == activeUid } ?? 0)

        g[PetIdentity.departedKey] = Array(departed.sorted().suffix(listCap))
        g[PetIdentity.sentKey] = Array(sent.sorted().suffix(listCap))
        g["link.received"] = Array(Set(strings(ours["link.received"]) + strings(theirs["link.received"])).sorted().suffix(100))
        for k in ["caught.pending", GameStore.farewellsKey] {
            if let joined = joinPending(ours[k], theirs[k], without: sent) { g[k] = joined } else { g[k] = nil }
        }
        Walk.merge(into: &g, ours: ours, theirs: theirs)   // the steps either side has given count on both
        return g
    }

    private nonisolated static func strings(_ v: Any?) -> [String] { v as? [String] ?? [] }

    private nonisolated static func or(_ a: [UInt8]?, _ b: Data?) -> [UInt8]? {
        guard let b else { return a }
        guard var out = a else { return [UInt8](b) }
        for (i, x) in b.enumerated() {
            if i < out.count { out[i] |= x } else { out.append(x) }
        }
        return out
    }

    /// Two JSON lists of things waiting for the Mac, by id, without what it has
    /// (by id, or by the pet's uid).
    private nonisolated static func joinPending(_ a: Any?, _ b: Any?, without sent: Set<String>) -> Data? {
        func items(_ v: Any?) -> [[String: Any]] {
            guard let d = v as? Data, let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
            return l
        }
        var seen = Set<String>(), out: [[String: Any]] = []
        // by id, so both devices keep the same one of two goodbyes to one pet
        let all = (items(a) + items(b)).sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
        for item in all {
            guard let id = item["id"] as? String, !sent.contains(id), seen.insert(id).inserted else { continue }
            if let u = item["uid"] as? String { guard !sent.contains(u), seen.insert("uid:" + u).inserted else { continue } }
            out.append(item)
        }
        if out.isEmpty && a == nil && b == nil { return nil }
        return try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
    }
}
