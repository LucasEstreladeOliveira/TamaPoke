import Foundation
import Combine

// Face-to-face trades between two iPhones (TradeLink carries the messages over
// MultipeerConnectivity). This file is only the rules, so they can be tested
// without phones (tools/test_trade.sh).
//
// How a trade can't lose a Pokémon or copy one when the connection drops:
// 1. Both send an offer with the whole Pokémon in it (nothing has moved yet).
// 2. Both confirm the pair of offers. Changing an offer clears both confirmations.
// 3. The leader (the phone whose device id sorts first) writes the trade to its
//    journal, then sends `commit`.
// 4. The follower swaps its Pokémon for the leader's, notes the trade as settled,
//    and answers `applied`.
// 5. The leader swaps too, and the trade is done on both.
// A drop before 3 or after 4's answer arrived: either nothing moved or both did.
// A drop between 3 and 5: the leader doesn't know whether the follower swapped,
// so it keeps its Pokémon and the journal entry. The next time the two phones
// connect, the follower's hello lists the trades it settled: the leader then
// swaps (it did) or forgets the trade (it didn't).

/// What the other player sees of a Pokémon on offer.
struct TradePet: Codable, Equatable {
    var species: Int
    var level: Int
    var shiny: Bool
    var name: String
}

struct TradeOffer: Codable, Equatable {
    var id: String        // new for every offer
    var uid: String       // the pet's id on the phone offering it
    var pet: TradePet
    var payload: Data     // the whole Pokémon (TradeTeam makes and reads it)
}

enum TradeMessage: Codable, Equatable {
    case hello(device: String, trainer: String, settled: [String])
    case offer(TradeOffer?)                 // nil: took it back
    case confirm(mine: String, theirs: String)
    case unconfirm
    case commit(trade: String)              // leader → follower
    case applied(trade: String)             // follower → leader: swapped
    case refused(trade: String)             // follower → leader: couldn't swap, nothing moved
}

/// A trade the leader committed and hasn't heard back about.
struct TradeRecord: Codable, Equatable {
    var id: String
    var peer: String           // the other phone's device id
    var peerName: String
    var give: String           // our pet's uid
    var receive: Data          // their Pokémon
    var pet: TradePet          // what it is, for the message
}

/// The team, as the trade sees it.
@MainActor
protocol TradeTeam: AnyObject {
    /// An offer for this pet, or nil if it can't be traded now (an egg, from the game save…).
    func makeOffer(uid: String) -> TradeOffer?
    func has(uid: String) -> Bool
    /// The Pokémon in a payload can join this team.
    func canReceive(_ payload: Data) -> Bool
    /// Gives `give` away (if it's still here) and takes in `receive`, in one go.
    func swap(give: String, receive: Data) -> Bool
}

/// What the trade keeps between launches.
@MainActor
protocol TradeStorage: AnyObject {
    var device: String { get }
    var journal: [TradeRecord] { get set }
    var settled: [String] { get set }      // trades this phone swapped (newest last)
}

@MainActor
final class TradeSession: ObservableObject {
    enum Phase: Equatable {
        case waiting                        // for the other phone's hello
        case picking
        case trading
        case done(got: TradePet, gave: TradePet)
        case failed(String)
        case unresolved(String)             // the leader lost the line mid-trade
    }

    @Published private(set) var phase: Phase = .waiting
    @Published private(set) var mine: TradeOffer?
    @Published private(set) var theirs: TradeOffer?
    @Published private(set) var iConfirmed = false
    @Published private(set) var theyConfirmed = false
    @Published private(set) var peerName = ""
    /// What happened to an earlier trade with this phone (finished on hello).
    @Published private(set) var note: String?

    let team: TradeTeam
    let storage: TradeStorage
    var send: (TradeMessage) -> Void = { _ in }

    private var peer: String?
    private var theirConfirm: (mine: String, theirs: String)?
    static let settledCap = 100

    init(team: TradeTeam, storage: TradeStorage) {
        self.team = team
        self.storage = storage
    }

    var isLeader: Bool { peer.map { storage.device < $0 } ?? false }
    /// Pets waiting on an unfinished trade: not offered again until it's settled.
    var locked: Set<String> { Set(storage.journal.map(\.give)) }

    // MARK: what the player does

    func start(trainer: String) {
        send(.hello(device: storage.device, trainer: trainer, settled: storage.settled))
    }

    func pick(uid: String?) {
        guard phase == .picking else { return }
        if let uid {
            guard !locked.contains(uid), let o = team.makeOffer(uid: uid) else { return }
            mine = o
        } else {
            mine = nil
        }
        clearConfirms()
        send(.offer(mine))
    }

    var canConfirm: Bool {
        guard phase == .picking, let m = mine, let t = theirs else { return false }
        return team.has(uid: m.uid) && team.canReceive(t.payload)
    }

    func confirm() {
        guard canConfirm, let m = mine, let t = theirs else { return }
        iConfirmed = true
        send(.confirm(mine: m.id, theirs: t.id))
        commitIfReady()
    }

    func unconfirm() {
        guard phase == .picking, iConfirmed else { return }
        iConfirmed = false
        send(.unconfirm)
    }

    // MARK: what the other phone says

    func receive(_ m: TradeMessage) {
        switch m {
        case let .hello(device, trainer, settled):
            guard phase == .waiting else { return }
            peer = device
            peerName = trainer
            finishEarlier(with: device, theySettled: Set(settled))
            phase = .picking

        case let .offer(o):
            guard phase == .picking else { return }
            theirs = o
            clearConfirms()

        case let .confirm(a, b):
            guard phase == .picking else { return }
            theirConfirm = (a, b)
            theyConfirmed = matches(theirConfirm)
            commitIfReady()

        case .unconfirm:
            guard phase == .picking else { return }
            theirConfirm = nil
            theyConfirmed = false

        case let .commit(id):
            // the follower swaps here, once
            guard !isLeader, phase == .picking, ready, let m = mine, let t = theirs,
                  id == Self.tradeID(leader: t.id, follower: m.id) else {
                send(.refused(trade: id))
                return
            }
            guard team.has(uid: m.uid), team.swap(give: m.uid, receive: t.payload) else {
                clearConfirms()
                send(.refused(trade: id))
                return
            }
            settle(id)
            phase = .done(got: t.pet, gave: m.pet)
            send(.applied(trade: id))

        case let .applied(id):
            guard isLeader, let r = storage.journal.first(where: { $0.id == id }) else { return }
            _ = team.swap(give: r.give, receive: r.receive)
            settle(id)
            storage.journal.removeAll { $0.id == id }
            phase = .done(got: r.pet, gave: mine?.pet ?? r.pet)

        case let .refused(id):
            guard isLeader else { return }
            storage.journal.removeAll { $0.id == id }
            clearConfirms()
            if phase == .trading { phase = .picking }
        }
    }

    /// The line dropped.
    func disconnected() {
        switch phase {
        case .done, .failed, .unresolved: return
        case .trading where isLeader && storage.journal.contains(where: { $0.peer == peer }):
            phase = .unresolved("The connection dropped as the trade went through. Open Trade near \(peerName) again to finish it: nobody loses a Pokémon.")
        default:
            phase = .failed("The connection dropped. Nobody's Pokémon moved.")
        }
    }

    // MARK: rules

    static func tradeID(leader: String, follower: String) -> String { leader + ":" + follower }

    private var ready: Bool { iConfirmed && theyConfirmed && mine != nil && theirs != nil }

    private func matches(_ c: (mine: String, theirs: String)?) -> Bool {
        guard let c, let m = mine, let t = theirs else { return false }
        return c.mine == t.id && c.theirs == m.id
    }

    private func clearConfirms() {
        iConfirmed = false
        theyConfirmed = false
        theirConfirm = nil
    }

    private func commitIfReady() {
        guard isLeader, phase == .picking, ready, let m = mine, let t = theirs, let peer else { return }
        let id = Self.tradeID(leader: m.id, follower: t.id)
        // the journal first: from here on, a drop is settled at the next meeting
        storage.journal.append(TradeRecord(id: id, peer: peer, peerName: peerName, give: m.uid,
                                           receive: t.payload, pet: t.pet))
        phase = .trading
        send(.commit(trade: id))
    }

    private func settle(_ id: String) {
        var s = storage.settled.filter { $0 != id }
        s.append(id)
        storage.settled = Array(s.suffix(Self.settledCap))
    }

    /// Unfinished trades with this phone: did it swap?
    private func finishEarlier(with device: String, theySettled: Set<String>) {
        for r in storage.journal where r.peer == device {
            if theySettled.contains(r.id) {
                _ = team.swap(give: r.give, receive: r.receive)
                settle(r.id)
                note = "Your last trade with \(r.peerName) is finished: \(r.pet.name) is on your team."
            } else {
                note = "Your last trade with \(r.peerName) didn't go through: you kept your Pokémon."
            }
        }
        storage.journal.removeAll { $0.peer == device }
    }
}
