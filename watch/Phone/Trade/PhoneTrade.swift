import Foundation

/// The real team behind a trade (TradeProtocol.swift has the rules). A Pokémon
/// travels as its engine save (the keys of its slot), without what belongs to
/// the player (Pokédex, streak, records) or to this phone (its id), plus its
/// outfit. What arrives is checked key by key before it's written.
@MainActor
final class PhoneTradeTeam: TradeTeam {
    static let shared = PhoneTradeTeam()

    /// The keys a Pokémon's save may hold, and their highest value.
    private static let numbers: [String: Int] = [
        "init": 1, "bk": 1, "shy": 1, "eshy": 1, "sleep": 1,
        "full": 100, "joy": 100, "ene": 100, "hyg": 100, "wgt": 100, "bond": 100,
        "tatk": 100, "tdef": 100, "tspe": 100, "gatk": 110, "gdef": 110, "gspe": 110,
        "poop": 3, "crack": 3, "mist": 255, "lend": 3,
        "dexn": Int(Int16.max), "eggT2": Int(Int16.max), "medal": Int(UInt16.max),
        "age": 999 * 60, "seen": Int(UInt32.max),
    ]
    private static let version = 1

    private var game: GameStore { GameStore.shared }

    private func slot(of uid: String) -> Int? {
        (0..<Int(tp_slot_count())).first { PetIdentity.uid(slot: $0) == uid }
    }

    private static func prefix(_ slot: Int) -> String { "nvs.\(PetIdentity.namespace(slot))." }

    // MARK: TradeTeam

    func makeOffer(uid: String) -> TradeOffer? {
        guard let i = slot(of: uid), game.team.indices.contains(i) else { return nil }
        let s = i == game.activeSlot ? game.state : game.team[i]
        guard !s.isEgg, !s.visitor, s.ceremony == 0, !s.evolving else { return nil }
        tp_flush_save()
        let p = Self.prefix(i)
        var keys: [String: Any] = [:]
        for (k, v) in UserDefaults.standard.dictionaryRepresentation() where k.hasPrefix(p) {
            let short = String(k.dropFirst(p.count))
            if Self.numbers[short] != nil || short == "nick" { keys[short] = v }
        }
        keys["stpk"] = false
        var body: [String: Any] = ["v": Self.version, "keys": keys]
        let outfit = Wardrobe.shared.outfit(for: s, visitorID: nil)
        if !outfit.isEmpty, let d = try? JSONEncoder().encode(outfit) { body["outfit"] = d }
        guard let payload = try? PropertyListSerialization.data(fromPropertyList: body, format: .binary, options: 0) else {
            return nil
        }
        let pet = TradePet(species: Int(s.species), level: Int(s.level), shiny: s.shiny, name: game.name(of: s))
        return TradeOffer(id: UUID().uuidString, uid: uid, pet: pet, payload: payload)
    }

    func has(uid: String) -> Bool { slot(of: uid) != nil }

    func canReceive(_ payload: Data) -> Bool { Self.read(payload) != nil }

    func swap(give: String, receive: Data) -> Bool {
        guard let (keys, outfit) = Self.read(receive) else { return false }
        let now = UInt32(Date().timeIntervalSince1970)
        let giveSlot = slot(of: give)
        func add() -> Bool {
            let n = Int(tp_slot_count())
            let d = UserDefaults.standard
            let p = Self.prefix(n)
            for k in d.dictionaryRepresentation().keys where k.hasPrefix(p) { d.removeObject(forKey: k) }
            for (k, v) in keys { d.set(v, forKey: p + k) }
            return tp_add_traded(now) >= 0
        }
        func remove(_ i: Int) {
            PetIdentity.departed(give)       // the watch drops it too, and it never comes back by a merge
            tp_remove_slot(Int32(i), now)
        }
        if let g = giveSlot {
            if Int(tp_slot_count()) < GameStore.maxTeam {
                guard add() else { return false }   // the new one goes last: `g` is still the one leaving
                remove(g)
            } else {
                remove(g)
                guard add() else { return false }   // can't fail: the payload was read above
            }
        } else {
            // it already left (an unfinished trade settled later): only take theirs in
            guard Int(tp_slot_count()) < GameStore.maxTeam, add() else { return false }
        }
        tp_set_active_slot(tp_slot_count() - 1)   // the one that arrived
        if !outfit.isEmpty, let k = Self.outfitKey(keys) { Wardrobe.shared.set(outfit, forKey: k) }
        game.traded()
        return true
    }

    // MARK: reading what arrives

    /// The save keys and outfit in a payload, or nil if anything in it is off.
    private static func read(_ payload: Data) -> ([String: Any], [PlacedAccessory])? {
        guard payload.count < 64 * 1024,
              let body = try? PropertyListSerialization.propertyList(from: payload, format: nil) as? [String: Any],
              (body["v"] as? Int) == version,
              let raw = body["keys"] as? [String: Any] else { return nil }
        var keys: [String: Any] = [:]
        for (k, v) in raw {
            if k == "nick" {
                guard let s = v as? String, s.utf8.count <= 11 else { return nil }
                keys[k] = s
            } else if k == "stpk" {
                guard (v as? NSNumber)?.boolValue == false else { return nil }
                keys[k] = false
            } else if let top = numbers[k] {
                guard let n = (v as? NSNumber)?.intValue, n >= (k == "dexn" ? 1 : 0), n <= top else { return nil }
                keys[k] = v
            }   // anything else is left out
        }
        guard let dex = (keys["dexn"] as? NSNumber)?.intValue, dex <= Int(tp_dex_count()),
              tp_dex_sprite_flags(Int16(dex)) & 1 != 0,
              (keys["init"] as? NSNumber)?.boolValue == true else { return nil }
        if let vis = keys["vis"] as? NSNumber, vis.boolValue { return nil }   // from a game save: not tradeable
        var outfit: [PlacedAccessory] = []
        if let d = body["outfit"] as? Data {
            outfit = ((try? JSONDecoder().decode([PlacedAccessory].self, from: d)) ?? [])
                .filter { Accessory.byID[$0.item] != nil }
            if outfit.count > 24 { outfit = Array(outfit.prefix(24)) }
        }
        return (keys, outfit)
    }

    /// The outfit's key (Wardrobe.key): a raised Pokémon is known by its genes and shininess.
    private static func outfitKey(_ keys: [String: Any]) -> String? {
        let g = ["gatk", "gdef", "gspe"].compactMap { (keys[$0] as? NSNumber)?.intValue }
        guard g.count == 3 else { return nil }
        let shiny = (keys["shy"] as? NSNumber)?.boolValue == true
        return "g-\(g.map(String.init).joined(separator: "-"))-\(shiny ? 1 : 0)"
    }
}

/// The trade's own records on this iPhone (not synced: trades happen here).
@MainActor
final class PhoneTradeStorage: TradeStorage {
    static let shared = PhoneTradeStorage()
    private let d = UserDefaults.standard

    let device: String = {
        let k = "trade.device"
        if let s = UserDefaults.standard.string(forKey: k) { return s }
        let s = UUID().uuidString
        UserDefaults.standard.set(s, forKey: k)
        return s
    }()

    var journal: [TradeRecord] {
        get { d.data(forKey: "trade.journal").flatMap { try? JSONDecoder().decode([TradeRecord].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "trade.journal") }
    }

    var settled: [String] {
        get { d.stringArray(forKey: "trade.settled") ?? [] }
        set { d.set(newValue, forKey: "trade.settled") }
    }

    var trainer: String {
        get { d.string(forKey: "trade.trainer") ?? "" }
        set { d.set(String(newValue.prefix(20)), forKey: "trade.trainer") }
    }
}
