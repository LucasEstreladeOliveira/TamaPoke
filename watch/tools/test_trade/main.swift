import Foundation

// Tests for Phone/Trade/TradeProtocol.swift: two phones in memory, a line that
// can be cut after any message, and a check that no Pokémon is lost or copied.
// Run: watch/tools/test_trade.sh

@MainActor final class FakeTeam: TradeTeam {
    var pets: [String: String] = [:]          // uid → which Pokémon (the name)
    var swaps = 0
    init(_ names: [String]) { for n in names { pets[UUID().uuidString] = n } }
    func uid(of name: String) -> String { pets.first { $0.value == name }!.key }
    func makeOffer(uid: String) -> TradeOffer? {
        guard let n = pets[uid] else { return nil }
        return TradeOffer(id: UUID().uuidString, uid: uid, pet: TradePet(species: 1, level: 5, shiny: false, name: n),
                          payload: Data(n.utf8))
    }
    func has(uid: String) -> Bool { pets[uid] != nil }
    func canReceive(_ payload: Data) -> Bool { !payload.isEmpty }
    func swap(give: String, receive: Data) -> Bool {
        pets[give] = nil
        pets[UUID().uuidString] = String(decoding: receive, as: UTF8.self)
        swaps += 1
        return true
    }
    var names: [String] { pets.values.sorted() }
}

@MainActor final class FakeStorage: TradeStorage {
    let device: String
    var journal: [TradeRecord] = []
    var settled: [String] = []
    init(_ d: String) { device = d }
}

/// Two sessions joined by a line that carries `budget` messages, then drops.
@MainActor final class Line {
    var queue: [(to: TradeSession, msg: TradeMessage)] = []
    var budget: Int
    var delivered = 0
    var cut = false
    let a: TradeSession, b: TradeSession
    init(_ ta: FakeTeam, _ sa: FakeStorage, _ tb: FakeTeam, _ sb: FakeStorage, budget: Int = .max) {
        a = TradeSession(team: ta, storage: sa)
        b = TradeSession(team: tb, storage: sb)
        self.budget = budget
        a.send = { [unowned self] m in self.queue.append((self.b, m)) }
        b.send = { [unowned self] m in self.queue.append((self.a, m)) }
    }
    func pump() {
        while !queue.isEmpty && !cut {
            if delivered >= budget {
                cut = true
                queue.removeAll()
                a.disconnected()
                b.disconnected()
                return
            }
            let (to, m) = queue.removeFirst()
            delivered += 1
            to.receive(m)
        }
    }
}

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}

/// Both pick and confirm; the line carries `budget` messages.
@MainActor func trade(_ l: Line, _ ta: FakeTeam, _ give: String, _ tb: FakeTeam, _ want: String) {
    l.a.start(trainer: "A"); l.b.start(trainer: "B"); l.pump()
    l.a.pick(uid: ta.uid(of: give)); l.pump()
    l.b.pick(uid: tb.uid(of: want)); l.pump()
    l.a.confirm(); l.pump()
    l.b.confirm(); l.pump()
}

@MainActor func run() {
    // a whole trade
    do {
        let ta = FakeTeam(["Pikachu", "Eevee"]), tb = FakeTeam(["Mew"])
        let sa = FakeStorage("aaa"), sb = FakeStorage("bbb")
        let l = Line(ta, sa, tb, sb)
        trade(l, ta, "Pikachu", tb, "Mew")
        check(ta.names == ["Eevee", "Mew"], "A has Eevee and Mew: \(ta.names)")
        check(tb.names == ["Pikachu"], "B has Pikachu: \(tb.names)")
        check(sa.journal.isEmpty, "A's journal is empty")
        if case .done = l.a.phase {} else { check(false, "A done: \(l.a.phase)") }
        if case .done = l.b.phase {} else { check(false, "B done: \(l.b.phase)") }
        check(ta.swaps == 1 && tb.swaps == 1, "one swap each")
    }

    // changing an offer after confirming clears both confirmations: no trade
    do {
        let ta = FakeTeam(["Pikachu", "Eevee"]), tb = FakeTeam(["Mew"])
        let l = Line(ta, FakeStorage("aaa"), tb, FakeStorage("bbb"))
        l.a.start(trainer: "A"); l.b.start(trainer: "B"); l.pump()
        l.a.pick(uid: ta.uid(of: "Pikachu")); l.b.pick(uid: tb.uid(of: "Mew")); l.pump()
        l.b.confirm(); l.pump()
        l.a.pick(uid: ta.uid(of: "Eevee")); l.pump()   // A changes its mind
        check(!l.b.iConfirmed && !l.b.theyConfirmed, "B's confirmation cleared")
        l.a.confirm(); l.pump()
        check(ta.names == ["Eevee", "Pikachu"] && tb.names == ["Mew"], "nothing moved without both confirming")
        l.b.confirm(); l.pump()
        check(ta.names == ["Mew", "Pikachu"] && tb.names == ["Eevee"], "then the new pair trades")
    }

    // the follower side leading too (device ids the other way round)
    do {
        let ta = FakeTeam(["Pikachu"]), tb = FakeTeam(["Mew"])
        let l = Line(ta, FakeStorage("zzz"), tb, FakeStorage("bbb"))
        trade(l, ta, "Pikachu", tb, "Mew")
        check(ta.names == ["Mew"] && tb.names == ["Pikachu"], "trade with B leading")
    }

    // cut the line after every message, both ways round, then meet again
    var total = 0
    for leaderFirst in [true, false] {
        // count the messages of a whole trade
        let n: Int = {
            let ta = FakeTeam(["Pikachu"]), tb = FakeTeam(["Mew"])
            let l = Line(ta, FakeStorage(leaderFirst ? "aaa" : "zzz"), tb, FakeStorage("mmm"))
            trade(l, ta, "Pikachu", tb, "Mew")
            return l.delivered
        }()
        for budget in 0...n {
            total += 1
            let ta = FakeTeam(["Pikachu", "Eevee"]), tb = FakeTeam(["Mew"])
            let sa = FakeStorage(leaderFirst ? "aaa" : "zzz"), sb = FakeStorage("mmm")
            let l = Line(ta, sa, tb, sb, budget: budget)
            trade(l, ta, "Pikachu", tb, "Mew")
            let all = (ta.names + tb.names).sorted()
            let traded = ta.names.contains("Mew")
            // right after the cut: never a loss; a copy only while a trade waits in a journal
            if sa.journal.isEmpty && sb.journal.isEmpty {
                check(all == ["Eevee", "Mew", "Pikachu"], "cut after \(budget): no loss or copy \(all)")
            } else {
                // the leader waits: what it gets is held in its journal, what it gives is locked
                let held = sa.journal.map(\.pet.name) + sb.journal.map(\.pet.name)
                check(Set(all + held) == ["Eevee", "Mew", "Pikachu"], "cut after \(budget): nothing lost \(all) + \(held)")
                let lockedA = l.a.locked, lockedB = l.b.locked
                check(lockedA.union(lockedB).count == 1, "cut after \(budget): the leader's Pokémon is locked")
            }
            // they meet again
            let again = Line(ta, sa, tb, sb)
            again.a.start(trainer: "A"); again.b.start(trainer: "B"); again.pump()
            let after = (ta.names + tb.names).sorted()
            check(after == ["Eevee", "Mew", "Pikachu"], "cut after \(budget), met again: one of each \(after)")
            check(sa.journal.isEmpty && sb.journal.isEmpty, "cut after \(budget): journals settled")
            check(ta.names.contains("Mew") == tb.names.contains("Pikachu"), "cut after \(budget): both or neither moved")
            _ = traded
            // and can trade again from there
            let give = ta.names.contains("Mew") ? "Mew" : "Pikachu"
            let want = tb.names.contains("Pikachu") ? "Pikachu" : "Mew"
            trade(again, ta, give, tb, want)
            check((ta.names + tb.names).sorted() == ["Eevee", "Mew", "Pikachu"], "cut after \(budget): next trade clean")
        }
    }

    // a pet waiting on an unfinished trade can't be offered meanwhile
    do {
        let ta = FakeTeam(["Pikachu"]), tb = FakeTeam(["Mew"])
        let sa = FakeStorage("aaa"), sb = FakeStorage("bbb")
        let l = Line(ta, sa, tb, sb)
        l.a.start(trainer: "A"); l.b.start(trainer: "B"); l.pump()
        l.a.pick(uid: ta.uid(of: "Pikachu")); l.b.pick(uid: tb.uid(of: "Mew")); l.pump()
        l.b.confirm(); l.pump()
        l.budget = l.delivered     // the commit never arrives
        l.a.confirm(); l.pump()
        check(sa.journal.count == 1, "A waits on the trade")
        if case .unresolved = l.a.phase {} else { check(false, "A told it's unresolved: \(l.a.phase)") }
        let c = FakeTeam(["Ditto"])
        let other = Line(ta, sa, c, FakeStorage("ccc"))
        other.a.start(trainer: "A"); other.b.start(trainer: "C"); other.pump()
        other.a.pick(uid: ta.uid(of: "Pikachu")); other.pump()
        check(other.a.mine == nil, "Pikachu can't be offered to someone else meanwhile")
    }

    print("\(total) cut points, \(checks) checks, \(failures) failed")
    if failures == 0 { print("OK") }
}

MainActor.assumeIsolated { run() }
exit(failures == 0 ? 0 : 1)
