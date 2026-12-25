import SwiftUI
import UserNotifications
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// Owns the game loop around the C++ engine: ticks it while the app is on
/// screen, applies the time spent away when it comes back (Pet::syncClock, the
/// same path the board uses after being switched off) and saves when it leaves.
@MainActor
final class GameStore: ObservableObject {
    static let shared = GameStore()

    @Published private(set) var state = PetState()      // the pet on screen
    @Published private(set) var team: [PetState] = []   // every slot, in order
    @Published private(set) var activeSlot = 0
    @Published private(set) var visitors: [Visitor?] = []   // per slot: from the game save
    @Published private(set) var link = LinkStatus()

    struct LinkStatus: Equatable {
        var syncing = false
        var lastSync: Date?
        var message: String?     // what happened, or what went wrong
        var failed = false
        var waiting = 0          // sent from the PC but the team is full
    }
    private var lastAutoSync = Date.distantPast

    static let maxTeam = Int(TP_MAX_SLOTS)

    private var timer: Timer?
    private var started = false
    private var lastClockSync = Date.distantPast
    private var prefetched: Set<String> = []

    // MARK: lifecycle

    func start() {
        guard !started else { return }
        started = true
        tp_set_sfx_handler { id in Haptics.play(id) }
        tp_set_active(true)
        tp_begin()
        #if DEBUG
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-slot"),
           i + 1 < ProcessInfo.processInfo.arguments.count, let n = Int32(ProcessInfo.processInfo.arguments[i + 1]) {
            tp_set_active_slot(n)  // screenshots: -slot 2
        }
        if ProcessInfo.processInfo.arguments.contains("-sleep") {  // screenshots: put the pet to bed
            var c = TPState()
            tp_get_state(&c)
            if !c.sleeping && !c.isEgg { tp_toggle_sleep() }
        }
        #endif
        syncClock()
        refresh()
        startTimer()
        // one game with the other device (PairSync)
        let pair = PairSync.shared
        pair.beforeSnapshot = { [weak self] in
            self?.syncClock()
            tp_flush_save()
        }
        pair.onApply = { [weak self] in self?.reloadFromStorage() }
        pair.start()
        Task { await Walk.shared.update() }
    }

    /// A face-to-face trade swapped a pet (iPhone, Phone/Trade): show the team as
    /// it is now, and tell the watch (the new pet is the one on screen).
    func traded() {
        refresh()
        loadVisitors(count: team.count)
        changed()
    }

    /// The day's steps raised the pet on screen (Walk): show it, and tell the other device.
    func walked() {
        refresh()
        changed()
    }

    /// A game came from the other device and is in storage now: run it.
    func reloadFromStorage() {
        guard started else { return }
        tp_begin()
        caught = Self.loadCaught()
        farewells = Self.loadFarewells()
        Wardrobe.shared.reload()
        syncClock()
        team = []   // so the visitors are read again too
        refresh()
    }

    /// Something the player did: the other device gets the game. `pets` are the
    /// slots it touched (the pet on screen unless said), so a merge keeps them
    /// as they are here; a change to the team alone touches none.
    private func changed(_ pets: [Int]? = nil) {
        let n = Int(tp_slot_count())
        PetIdentity.touched((pets ?? [Int(tp_active_slot())]).filter { $0 >= 0 && $0 < n })
        PairSync.shared.localChange()
    }

    func setActive(_ active: Bool) {
        guard started else { return }
        if active {
            tp_set_active(true)
            syncClock()
            refresh()
            startTimer()
            Reminders.cancel()
            Task { await Walk.shared.update() }
        } else {
            syncClock()  // persists the clock: the next launch counts only the real gap
            tp_flush_save()
            PairSync.shared.send()
            tp_set_active(false)
            timer?.invalidate()
            timer = nil
            #if os(watchOS)
            Reminders.schedule(team: team.map { ($0, name(of: $0)) })
            #endif
            ComplicationBridge.shared.appWillRest()
        }
    }

    /// The engine's own animations (evolving, a farewell, eating, the heart) follow
    /// its clock and need 4 updates a second; otherwise once a second is plenty,
    /// and every wake-up costs battery.
    private var fast: Bool {
        team.contains { $0.evolving || $0.ceremony != 0 || $0.eating || $0.heart }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let fast = fast
        let t = Timer(timeInterval: fast ? 0.25 : 1, repeats: true) { _ in
            MainActor.assumeIsolated { GameStore.shared.step() }
        }
        t.tolerance = fast ? 0.05 : 0.3  // lets watchOS group wake-ups
        RunLoop.main.add(t, forMode: .common)
        timer = t
        timerFast = fast
    }

    private var timerFast = false

    private func step() {
        tp_update()
        if Date().timeIntervalSince(lastClockSync) > 60 { syncClock() }
        refresh()
        if fast != timerFast {  // change pace
            timer?.invalidate()
            timer = nil
            startTimer()
        }
    }

    private func syncClock() {
        tp_sync_clock(UInt32(Date().timeIntervalSince1970))
        lastClockSync = Date()
    }

    func refresh() {
        let n = Int(tp_slot_count())
        var all: [PetState] = []
        for i in 0..<n {
            var c = TPState()
            tp_get_slot_state(Int32(i), &c)
            all.append(PetState(c))
        }
        let active = Int(tp_active_slot())
        PetIdentity.update(all)
        if all.count != team.count || zip(all, team).contains(where: { $0.visitor != $1.visitor || $0.species != $1.species }) {
            loadVisitors(count: all.count)
        }
        if all != team { team = all }
        if active != activeSlot { activeSlot = active }
        if all[active] != state { state = all[active] }
        ComplicationBridge.shared.update(state, name: name(of: state))
        #if os(iOS)
        PetActivityController.shared.update(state, name: name(of: state))   // the Lock Screen (Phone/LiveActivity)
        #endif
        prefetchUpcoming()
        syncIfTeamChanged()
    }

    /// Download ahead what is about to be needed: the egg's species and the
    /// current one's evolutions, so hatching and evolving work offline.
    private func prefetchUpcoming() {
        let lib = SpriteLibrary.shared
        for s in team {
            let key = "\(s.species)/\(s.eggSpecies)/\(s.shiny)/\(s.eggShiny)"
            guard prefetched.insert(key).inserted else { continue }
            if s.isEgg {
                lib.prefetch(Int(s.eggSpecies), shiny: s.eggShiny)
            } else {
                lib.prefetch(Int(s.species), shiny: s.shiny)
                for e in Dex.evolutions(Int(s.species)) { lib.prefetch(e, shiny: s.shiny) }
            }
        }
    }

    // MARK: derived

    var nick: String { state.nick }

    var speciesName: String { state.isEgg ? "Egg" : Dex.name(Int(state.species)) }
    var displayName: String { name(of: state) }
    func name(of s: PetState) -> String {
        if !s.nick.isEmpty { return s.nick }
        return s.isEgg ? "Egg" : Dex.name(Int(s.species))
    }

    // MARK: team

    /// A new egg can join once the first partner has hatched, up to six.
    var canAddToTeam: Bool { team.count < Self.maxTeam && state.registered > 0 }

    // MARK: TamaPoke Link (the game save on the Mac)

    private func loadVisitors(count: Int) {
        var out: [Visitor?] = []
        var buf = [CChar](repeating: 0, count: 16 * 1024)
        for i in 0..<count {
            let n = tp_slot_extra(Int32(i), &buf, buf.count)
            var v: Visitor?
            if n > 0, n < buf.count {
                let data = Data(bytes: buf, count: Int(n))
                v = try? JSONDecoder().decode(Visitor.self, from: data)
            }
            out.append(v)
        }
        if out != visitors { visitors = out }
    }

    /// The save record of the pet in a slot, if it came from the game.
    func visitor(at slot: Int) -> Visitor? {
        guard slot < visitors.count, slot < team.count, team[slot].visitor else { return nil }
        return visitors[slot]
    }

    var linkConfigured: Bool { LinkConfig.isConfigured }

    private var receivedIds: [String] {
        get { UserDefaults.standard.stringArray(forKey: "link.received") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(100)), forKey: "link.received") }
    }

    // MARK: when to sync (event-driven, no polling)
    //
    // The watch's Wi-Fi is expensive and the Mac can't reach the watch, so the
    // watch syncs only when there's a reason: its team changed (a Pokémon joined,
    // left, hatched, evolved or was renamed; a level alone waits for the next
    // sync), the app started, the team card came on screen (where PC transfers
    // are), or "Sync with PC". One sync goes both ways. A change the Mac didn't
    // answer for is retried after an hour, or with the next change.

    /// The team as the Mac should see it, levels aside.
    private var teamKey: String {
        team.map { "\($0.isEgg ? 0 : $0.species)/\($0.shiny)/\(name(of: $0))/\($0.visitor)" }.joined(separator: ",")
            + "|" + caught.map(\.id).joined(separator: ",")   // a catch to send is a change too
            + "|" + farewells.map(\.id).joined(separator: ",")   // and so is a goodbye
    }

    // MARK: Pokémon caught in wild battles, waiting to go to the PC

    /// A wild Pokémon caught in an Ultra Ball (BattleView). It's kept here until
    /// the Mac has it; then it goes into a PC box of the game save, as a new
    /// Pokémon with you as its trainer.
    struct Catch: Codable, Identifiable {
        let id: String
        let species: Int
        let level: Int
        let shiny: Bool
        let at: Date
    }

    @Published private(set) var caught: [Catch] = GameStore.loadCaught()
    private static let caughtKey = "caught.pending"
    /// The same bytes for the same list on both devices (PairSync compares them).
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }()

    private static func loadCaught() -> [Catch] {
        guard let d = UserDefaults.standard.data(forKey: caughtKey) else { return [] }
        return (try? JSONDecoder().decode([Catch].self, from: d)) ?? []
    }

    private func saveCaught() {
        UserDefaults.standard.set(try? Self.encoder.encode(caught), forKey: Self.caughtKey)
    }

    func recordCatch(species: Int, level: Int, shiny: Bool) {
        caught.append(Catch(id: "catch-" + UUID().uuidString, species: species, level: level, shiny: shiny, at: Date()))
        saveCaught()
        changed([])
        syncIfTeamChanged()   // send it on its way (the team key includes catches)
    }

    // MARK: Pokémon that said farewell, waiting to go to the PC

    /// A pet that lived its full life here and said goodbye: instead of leaving
    /// for good, it goes into a PC box of the game save (as "Send to PC" does).
    /// It's kept here until the Mac has it, so a goodbye with the Mac off isn't lost.
    struct Farewell: Codable, Identifiable {
        let id: String
        let species: Int
        let level: Int
        let shiny: Bool
        let nick: String
        let genes: [Int]
        let bond: Int
        let at: Date
        var uid: String?   // the pet's id (PetIdentity): one goodbye per pet, whichever device says it
    }

    @Published private(set) var farewells: [Farewell] = GameStore.loadFarewells()
    nonisolated static let farewellsKey = "farewell.pending"

    private static func loadFarewells() -> [Farewell] {
        guard let d = UserDefaults.standard.data(forKey: farewellsKey) else { return [] }
        return (try? JSONDecoder().decode([Farewell].self, from: d)) ?? []
    }

    private func saveFarewells() {
        UserDefaults.standard.set(try? Self.encoder.encode(farewells), forKey: Self.farewellsKey)
    }

    /// Hand the goodbyes to the Mac; each leaves the list once the Mac has it.
    private func sendFarewells() async -> [String] {
        var sent: [String] = []
        for f in farewells {
            // one without an id is from before pet ids, when the same goodbye could
            // be said on both devices: dropped. So is one the Mac already has.
            guard let uid = f.uid, !PetIdentity.wasSent(uid), !PetIdentity.wasSent(f.id) else {
                farewells.removeAll { $0.id == f.id }
                saveFarewells()
                continue
            }
            let body = LinkClient.Deposit(id: f.id, slot: -1, species: f.species, level: f.level, shiny: f.shiny,
                                          nick: f.nick, genes: f.genes, bond: f.bond, raw: nil, uid: uid)
            guard (try? await LinkClient.post("/api/watch/deposit", body, as: LinkClient.OK.self)) != nil else { break }
            farewells.removeAll { $0.id == f.id }
            PetIdentity.sent(f.id)
            PetIdentity.sent(uid)
            saveFarewells()
            sent.append(f.nick.isEmpty ? Dex.name(f.species) : f.nick)
        }
        return sent
    }

    /// Hand the catches to the Mac; each leaves the list once the Mac has it.
    private func sendCatches() async -> [String] {
        var sent: [String] = []
        for c in caught {
            let body = LinkClient.CaughtDeposit(id: c.id, slot: -1, species: c.species, level: c.level, shiny: c.shiny,
                                                caught: true, ball: 2)
            guard (try? await LinkClient.post("/api/watch/deposit", body, as: LinkClient.OK.self)) != nil else { break }
            caught.removeAll { $0.id == c.id }
            PetIdentity.sent(c.id)
            saveCaught()
            sent.append(Dex.name(c.species))
        }
        return sent
    }
    private var syncedKey: String?
    private var failedKey: String?
    private var failedAt = Date.distantPast
    private var pendingSync: Task<Void, Never>?

    private func syncIfTeamChanged() {
        #if os(iOS)
        return   // the watch syncs with the PC by itself; the iPhone when asked (two at once could fetch twice)
        #endif
        guard LinkConfig.isConfigured, !link.syncing, pendingSync == nil, !team.isEmpty || !caught.isEmpty || !farewells.isEmpty else { return }
        let key = teamKey
        guard key != syncedKey else { return }
        if key == failedKey, Date().timeIntervalSince(failedAt) < 3600 { return }
        pendingSync = Task {
            try? await Task.sleep(for: .seconds(2))  // let a burst of changes settle
            await syncWithPC(quiet: true)
            pendingSync = nil
        }
    }

    /// The team card came on screen: check for Pokémon from the PC, at most
    /// every 2 minutes.
    func teamCardShown() {
        guard LinkConfig.isConfigured, !link.syncing, pendingSync == nil,
              Date().timeIntervalSince(lastAutoSync) > 120 else { return }
        Task { await syncWithPC(quiet: true) }
    }

    /// Tell the Mac what's on the watch, take in Pokémon it sent (while there's
    /// room) and send the ones it asked for.
    func syncWithPC(quiet: Bool = false) async {
        guard !link.syncing else { return }
        link.syncing = true
        lastAutoSync = Date()
        defer { link.syncing = false }
        let entries = teamEntries()
        let have = Array(Set(visitors.compactMap { $0?.id } + receivedIds))
        do {
            let reply = try await LinkClient.post("/api/watch/sync", LinkClient.SyncBody(team: entries, have: have),
                                                  as: LinkClient.SyncReply.self)
            var arrived: [String] = []
            var names: [String] = []
            let keep = activeSlot
            for v in reply.outbox where !have.contains(v.id) {
                guard team.count < Self.maxTeam else { break }
                let nick = v.nicknamed ? Self.clip(v.nickname) : ""
                let slot = Int(tp_add_visitor(Int16(v.species), UInt16(clamping: v.level), v.shiny, nick,
                                              UInt32(Date().timeIntervalSince1970)))
                guard slot >= 0 else { break }
                if let json = try? JSONEncoder().encode(v), let s = String(data: json, encoding: .utf8) {
                    tp_slot_set_extra(Int32(slot), s)
                }
                receivedIds = receivedIds + [v.id]
                arrived.append(v.id)
                names.append(v.nicknamed ? v.nickname : v.speciesName)
                refresh()
            }
            if !arrived.isEmpty {
                tp_set_active_slot(Int32(keep))  // the home screen pages to arrivals itself
                refresh()
                Haptics.play(4)
                _ = try? await LinkClient.post("/api/watch/ack", LinkClient.Ack(ids: arrived, team: teamEntries()),
                                               as: LinkClient.OK.self)
            }
            var sent: [String] = []
            // slots shift as pets leave: highest first
            for r in reply.recalls.sorted(by: { $0.slot > $1.slot }) where r.slot < team.count {
                let s = team[r.slot]
                guard !s.isEgg, Int(s.species) == r.species else { continue }
                let n = name(of: s)
                if (try? await deposit(slot: r.slot)) == true { sent.append(n) }
            }
            if !sent.isEmpty {
                _ = try? await LinkClient.post("/api/watch/ack", LinkClient.Ack(ids: [], team: teamEntries()),
                                               as: LinkClient.OK.self)
            }
            sent += await sendCatches()
            sent += await sendFarewells()
            link.waiting = reply.outbox.filter { !have.contains($0.id) && !arrived.contains($0.id) }.count
            link.lastSync = Date()
            link.failed = false
            var parts: [String] = []
            if !names.isEmpty { parts.append(names.joined(separator: ", ") + " arrived!") }
            if !sent.isEmpty { parts.append(sent.joined(separator: ", ") + " went to the PC.") }
            if link.waiting > 0 { parts.append("\(link.waiting) waiting: make room in the team.") }
            link.message = parts.isEmpty ? (quiet ? link.message : "All synced.") : parts.joined(separator: " ")
            syncedKey = teamKey
            failedKey = nil
            if !arrived.isEmpty || !sent.isEmpty { changed([]) }   // the team changed: the other device should know
        } catch {
            failedKey = teamKey
            failedAt = Date()
            if !quiet || link.lastSync == nil {
                link.failed = true
                link.message = error.localizedDescription
            }
        }
    }

    private func teamEntries() -> [LinkClient.TeamEntry] {
        team.enumerated().map { i, s in
            LinkClient.TeamEntry(slot: i, species: s.isEgg ? 0 : Int(s.species), name: name(of: s),
                                 level: Int(s.level), shiny: s.shiny, isEgg: s.isEgg, fromSave: s.visitor)
        }
    }

    /// Send a pet to the PC; it leaves the team once the Mac has it.
    func sendToPC(slot: Int) async -> Bool {
        guard !link.syncing else { return false }
        link.syncing = true
        defer { link.syncing = false }
        do {
            let n = team.indices.contains(slot) ? name(of: team[slot]) : ""
            guard try await deposit(slot: slot) else { return false }
            link.failed = false
            link.message = "\(n) went to the PC."
            changed([])
            link.lastSync = Date()
            Haptics.play(4)
            return true
        } catch {
            link.failed = true
            link.message = error.localizedDescription
            return false
        }
    }

    private func deposit(slot: Int) async throws -> Bool {
        guard team.indices.contains(slot), !team[slot].isEgg else { return false }
        let s = team[slot]
        let v = visitor(at: slot)
        // a stable id, so a retry after a lost answer doesn't make a copy
        var id = v?.id
        if id == nil {
            var buf = [CChar](repeating: 0, count: 256)
            let n = tp_slot_extra(Int32(slot), &buf, buf.count)
            let stored = n > 0 ? String(cString: buf) : ""
            if stored.hasPrefix("pending:") {
                id = String(stored.dropFirst(8))
            } else {
                id = "watch-" + UUID().uuidString
                tp_slot_set_extra(Int32(slot), "pending:" + id!)
            }
        }
        let uid = PetIdentity.uid(slot: slot)
        let body = LinkClient.Deposit(id: id!, slot: slot, species: Int(s.species), level: Int(s.level), shiny: s.shiny,
                                      nick: s.nick, genes: s.genes, bond: Int(s.bond), raw: v?.raw, uid: uid)
        _ = try await LinkClient.post("/api/watch/deposit", body, as: LinkClient.OK.self)
        // it left: the other device drops it too, and it can't be sent again
        if let uid {
            PetIdentity.departed(uid)
            PetIdentity.sent(uid)
        }
        // still the same pet in that slot? (the team can't change while we wait, but be sure)
        guard team.indices.contains(slot), team[slot].species == s.species else { return true }
        tp_remove_slot(Int32(slot), UInt32(Date().timeIntervalSince1970))
        refresh()
        loadVisitors(count: team.count)
        return true
    }

    private static func clip(_ name: String) -> String {
        var out = ""
        for ch in name {
            if (out + String(ch)).utf8.count > 11 { break }
            out.append(ch)
        }
        return out
    }

    func select(slot: Int) {
        tp_set_active_slot(Int32(slot))
        refresh()
        changed([])
    }

    @discardableResult
    func addToTeam() -> Bool {
        let i = tp_add_slot(UInt32(Date().timeIntervalSince1970))
        refresh()
        changed([])
        if i >= 0 { Haptics.play(4) }
        return i >= 0
    }
    var canCare: Bool { !state.isEgg && !state.sleeping && state.ceremony == 0 }

    // MARK: actions

    private func act(_ f: () -> Void) {
        f()
        refresh()
        changed()
    }

    func feedBerry(_ color: Int) { act { tp_feed_berry(UInt8(color)) }; Haptics.play(1) }
    func feedCandy() { act { tp_feed_candy() }; Haptics.play(1) }
    func playResult(_ score: Int) { act { tp_play_result(UInt16(clamping: score)) } }
    func trainStrength(_ hits: Int) -> Int {
        let g = tp_train_strength(UInt16(clamping: hits))
        refresh()
        changed()
        return Int(g)
    }
    func toggleSleep() { act { tp_toggle_sleep() } }
    func clean() { act { tp_clean() }; Haptics.play(0) }
    /// A teammate in the park won the berry or toy you tossed.
    func parkTreat(slot: Int, berry: Int?) {
        guard team.indices.contains(slot) else { return }
        tp_park_treat(Int32(slot), Int8(berry ?? -1))
        refresh()
        changed([slot])
    }
    func caress() {
        guard canCare else { return }
        act { tp_caress() }
        Haptics.play(3)
    }
    func eggTap() { act { tp_egg_tap() }; Haptics.play(0) }
    func chooseStarter(_ dex: Int) {
        act { tp_choose_starter(Int16(dex)) }
        Reminders.requestPermission()
    }
    func evolve() { act { tp_evolve() } }
    func declineEvolve() { act { tp_decline_evolve() } }
    /// Say goodbye: the pet's farewell plays, a blessed egg takes its place, and
    /// the pet itself goes to a PC box of the game save (through TamaPoke Link).
    func farewell() {
        let s = state
        let uid = PetIdentity.uid(slot: Int(tp_active_slot()))
        act { tp_farewell() }
        guard state.ceremony == UInt8(TP_CER_FAREWELL), !s.isEgg, !s.visitor else { return }
        farewells.append(Farewell(id: "farewell-" + UUID().uuidString, species: Int(s.species), level: Int(s.level),
                                  shiny: s.shiny, nick: s.nick, genes: s.genes, bond: Int(s.bond), at: Date(), uid: uid))
        saveFarewells()
        changed([])   // the other device keeps the goodbye too, until the Mac has it
        sendFarewellsSoon()
    }

    /// Send the goodbyes now if the Mac can be reached (on the iPhone too,
    /// which otherwise syncs only when asked); if not, the next sync takes them.
    private func sendFarewellsSoon() {
        guard LinkConfig.isConfigured else { return }
        #if os(iOS)
        Task {
            guard !link.syncing else { return }
            link.syncing = true
            let sent = await sendFarewells()
            link.syncing = false
            if !sent.isEmpty {
                link.message = sent.joined(separator: ", ") + " went to the PC."
                link.lastSync = Date()
                changed([])
            }
        }
        #else
        syncIfTeamChanged()
        #endif
    }
    func declineFarewell() { act { tp_decline_farewell() } }
    func runaway() { act { tp_runaway() } }
    func release() { act { tp_release() } }

    /// The board keeps 11 bytes of UTF-8 for the nickname: cut on a character boundary.
    func rename(_ name: String) {
        var out = ""
        for ch in name.trimmingCharacters(in: .whitespacesAndNewlines) {
            if (out + String(ch)).utf8.count > 11 { break }
            out.append(ch)
        }
        act { tp_rename(out) }
    }
}

/// The board's sound effects (audio.h) as wrist taps.
enum Haptics {
    #if os(iOS)
    /// The same sounds as taps on the iPhone.
    nonisolated static func play(_ sfx: UInt8) {
        DispatchQueue.main.async {
            switch sfx {
            case 0, 1, 2, 3, 8, 9: UIImpactFeedbackGenerator(style: sfx == 2 ? .medium : .light).impactOccurred()
            case 4, 6: UINotificationFeedbackGenerator().notificationOccurred(.success)
            case 5: UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case 7: UINotificationFeedbackGenerator().notificationOccurred(.error)
            default: break
            }
        }
    }
    #else
    nonisolated static func play(_ sfx: UInt8) {
        let type: WKHapticType
        switch sfx {
        case 0, 1, 2, 3: type = .click
        case 4, 6: type = .success
        case 5: type = .notification
        case 7: type = .failure
        case 8: type = .directionDown
        case 9: type = .directionUp
        default: return
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated { WKInterfaceDevice.current().play(type) }
        } else {
            DispatchQueue.main.async { WKInterfaceDevice.current().play(type) }
        }
    }
    #endif
}

/// Local notifications while the app is closed: the board beeps on screen; a
/// watch app is suspended most of the time, so it taps your wrist instead.
enum Reminders {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }

    static func schedule(team: [(PetState, String)]) {
        cancel()
        for (i, (s, name)) in team.enumerated() { schedule(for: s, name: name, slot: i) }
    }

    private static func schedule(for s: PetState, name: String, slot: Int) {
        guard s.ceremony == 0, !s.awaitingStarter else { return }
        if s.isEgg {
            // an egg hatches on its own after 3 minutes
            let left = max(1, 3 - Int(s.ageMinutes))
            add(id: "hatch-\(slot)", title: "An egg is hatching!", body: "Come and meet who's inside.", minutes: left)
            return
        }
        guard !s.sleeping else { return }
        // awake: food drops 2 per minute
        if s.fullness > 30 {
            add(id: "hungry-\(slot)", title: "\(name) is hungry", body: "Time for a berry.",
                minutes: (Int(s.fullness) - 30) / 2)
        }
        if s.poops < 3 {
            add(id: "clean-\(slot)", title: "\(name) needs a bath", body: "It's getting messy in there.", minutes: 4 * 60)
        }
    }

    private static func add(id: String, title: String, body: String, minutes: Int) {
        guard minutes > 0 else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(minutes * 60), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }
}
