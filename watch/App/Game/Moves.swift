import SwiftUI

/// A damaging move (Resources/Moves/moves.json, from ../tools/gen_moves.py).
struct Move: Hashable {
    let name: String
    let type: String
    let power: Int
    let special: Bool   // a projectile (special) or a hit (physical)

    static let tackle = Move(name: "Tackle", type: "Normal", power: 40, special: false)
}

/// Every species' types and the moves it learns by level, for the wild battles:
/// a Pokémon knows the last four damaging moves it learned (as in the games).
enum MoveBook {
    private struct Species { let types: [Int]; let learn: [(level: Int, move: Int)] }
    private struct Book { let types: [String]; let moves: [Move]; let species: [Int: Species] }

    private static let book: Book? = {
        guard let url = Bundle.main.url(forResource: "moves", withExtension: "json", subdirectory: "Moves"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let types = root["types"] as? [String],
              let rawMoves = root["moves"] as? [[Any]],
              let rawSpecies = root["species"] as? [String: [String: Any]] else { return nil }
        let moves = rawMoves.compactMap { m -> Move? in
            guard m.count == 4, let name = m[0] as? String, let t = m[1] as? Int, let p = m[2] as? Int,
                  let sp = m[3] as? Int, types.indices.contains(t) else { return nil }
            return Move(name: name, type: types[t], power: p, special: sp == 1)
        }
        var species: [Int: Species] = [:]
        for (k, v) in rawSpecies {
            guard let dex = Int(k) else { continue }
            let t = v["t"] as? [Int] ?? []
            let l = (v["l"] as? [[Int]] ?? []).compactMap { e -> (Int, Int)? in
                e.count == 2 && moves.indices.contains(e[1]) ? (e[0], e[1]) : nil
            }
            species[dex] = Species(types: t, learn: l)
        }
        return Book(types: types, moves: moves, species: species)
    }()

    #if DEBUG
    /// A move by its name (screenshots: -strongmove Flamethrower).
    static func named(_ name: String) -> Move? { book?.moves.first { $0.name == name } }
    #endif

    /// Its types by name ("Fire"), as in the type chart.
    static func types(_ dex: Int) -> [String] {
        guard let b = book, let s = b.species[dex] else { return [] }
        return s.types.compactMap { b.types.indices.contains($0) ? b.types[$0] : nil }
    }

    /// The damaging moves it knows at `level`: the last four learned.
    static func moveset(_ dex: Int, level: Int) -> [Move] {
        guard let b = book, let s = b.species[dex] else { return [.tackle] }
        if s.learn.isEmpty {
            // no damaging move of its own to learn (Abra, Ditto…): one of its type
            let t = types(dex).first ?? "Normal"
            return [.tackle, fallback[t] ?? .tackle].reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
        var known: [Move] = []
        for e in s.learn where e.level <= level {
            let m = b.moves[e.move]
            known.removeAll { $0 == m }
            known.append(m)
        }
        if known.isEmpty { return [.tackle] }
        return Array(known.suffix(4))
    }

    /// Its strong move (the charged attack): the hardest-hitting, counting the
    /// bonus for its own type; and the one it attacks with when you tap.
    static func picks(_ dex: Int, level: Int) -> (quick: Move, strong: Move, all: [Move]) {
        let all = moveset(dex, level: level)
        let own = Set(types(dex))
        func score(_ m: Move) -> Double { Double(m.power) * (own.contains(m.type) ? 1.5 : 1) }
        var strong = all[0]
        for m in all where score(m) > score(strong) || (score(m) == score(strong) && own.contains(m.type)) {
            strong = m
        }
        let rest = all.filter { $0 != strong }
        let light = rest.filter { $0.power <= 75 }
        let quick = (light.isEmpty ? rest : light).max { score($0) < score($1) } ?? strong
        return (quick, strong, all)
    }

    /// A move of each type for the few species with none to learn.
    private static let fallback: [String: Move] = [
        "Normal": Move(name: "Headbutt", type: "Normal", power: 70, special: false),
        "Fire": Move(name: "Flame Wheel", type: "Fire", power: 60, special: false),
        "Water": Move(name: "Water Pulse", type: "Water", power: 60, special: true),
        "Grass": Move(name: "Magical Leaf", type: "Grass", power: 60, special: true),
        "Electric": Move(name: "Spark", type: "Electric", power: 65, special: false),
        "Ice": Move(name: "Aurora Beam", type: "Ice", power: 65, special: true),
        "Fighting": Move(name: "Brick Break", type: "Fighting", power: 75, special: false),
        "Poison": Move(name: "Sludge", type: "Poison", power: 65, special: true),
        "Ground": Move(name: "Bulldoze", type: "Ground", power: 60, special: false),
        "Flying": Move(name: "Wing Attack", type: "Flying", power: 60, special: false),
        "Psychic": Move(name: "Psybeam", type: "Psychic", power: 65, special: true),
        "Bug": Move(name: "Bug Bite", type: "Bug", power: 60, special: false),
        "Rock": Move(name: "Rock Tomb", type: "Rock", power: 60, special: false),
        "Ghost": Move(name: "Ominous Wind", type: "Ghost", power: 60, special: true),
        "Dragon": Move(name: "Dragon Breath", type: "Dragon", power: 60, special: true),
        "Dark": Move(name: "Bite", type: "Dark", power: 60, special: false),
        "Steel": Move(name: "Metal Claw", type: "Steel", power: 50, special: false),
        "Fairy": Move(name: "Draining Kiss", type: "Fairy", power: 50, special: true),
    ]

    /// How hard a move hits here, tamed for a friendly spar: no move does
    /// nothing at all (×¼ instead of no effect), and ×4 is ×2.
    static func effect(_ move: Move, on defence: [String]) -> (multiplier: Double, raw: Double) {
        let raw = TypeChart.multiplier(move.type, against: defence)
        let m: Double
        switch raw {
        case 0: m = 0.25
        case ..<0.3: m = 0.5
        case ..<0.9: m = 0.7
        case ..<1.1: m = 1
        case ..<3: m = 1.5
        default: m = 2
        }
        return (m, raw)
    }
}

/// Each type's symbol (the charged attack's button, the wild one's warning).
enum TypeIcon {
    static func symbol(_ type: String) -> String {
        switch type {
        case "Fire": "flame.fill"
        case "Water": "drop.fill"
        case "Grass": "leaf.fill"
        case "Electric": "bolt.fill"
        case "Ice": "snowflake"
        case "Fighting": "figure.boxing"
        case "Poison": "allergens"
        case "Ground": "mountain.2.fill"
        case "Flying": "wind"
        case "Psychic": "eye.fill"
        case "Bug": "ladybug.fill"
        case "Rock": "hexagon.fill"
        case "Ghost": "theatermasks.fill"
        case "Dragon": "lizard.fill"
        case "Dark": "moon.fill"
        case "Steel": "gearshape.fill"
        case "Fairy": "sparkles"
        default: "star.fill"
        }
    }
}
