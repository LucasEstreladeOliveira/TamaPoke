import SwiftUI

/// Swift view of the Pokedex table in the engine (dex_national.h).
enum Dex {
    static var count: Int { Int(tp_dex_count()) }
    static var obtainable: Int { Int(tp_dex_obtainable()) }

    static func name(_ d: Int) -> String { String(cString: tp_dex_name(Int16(d))) }
    static func hasSprite(_ d: Int) -> Bool { tp_dex_sprite_flags(Int16(d)) & 1 != 0 }
    static func hasShiny(_ d: Int) -> Bool { tp_dex_sprite_flags(Int16(d)) & 2 != 0 }
    static func registered(_ d: Int) -> Bool { tp_dex_registered(Int16(d)) }
    static func shinyRegistered(_ d: Int) -> Bool { tp_dex_shiny_registered(Int16(d)) }
    static func accent(_ d: Int) -> Color { Color(rgb565: tp_dex_accent(Int16(d))) }
    static func biome(_ d: Int) -> Int { Int(tp_dex_biome(Int16(d))) }
    static func gen(_ d: Int) -> Int { Int(tp_dex_gen(Int16(d))) }
    static func rarity(_ d: Int) -> Int { Int(tp_dex_rarity(Int16(d))) }

    static func baseStats(_ d: Int) -> (hp: Int, atk: Int, def: Int, spe: Int) {
        var h: UInt8 = 0, a: UInt8 = 0, df: UInt8 = 0, s: UInt8 = 0
        tp_dex_base_stats(Int16(d), &h, &a, &df, &s)
        return (Int(h), Int(a), Int(df), Int(s))
    }

    static func evolutions(_ d: Int) -> [Int] {
        var buf = [Int16](repeating: 0, count: 12)
        let n = tp_dex_evolutions(Int16(d), &buf, Int32(buf.count))
        return buf.prefix(Int(n)).map(Int.init)
    }

    /// Every species with a sprite, by generation (the Pokedex goal).
    static let byGeneration: [(gen: Int, dex: [Int])] = {
        var groups: [Int: [Int]] = [:]
        for d in 1...Int(tp_dex_count()) where hasSprite(d) { groups[gen(d), default: []].append(d) }
        return groups.keys.sorted().map { ($0, groups[$0]!) }
    }()

    static func number(_ d: Int) -> String { String(format: "#%04d", d) }

    static let romanGen = ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX"]

    /// Starters of every generation for the "more partners" list.
    static let starters = [1, 4, 7, 152, 155, 158, 252, 255, 258, 387, 390, 393, 495, 498, 501,
                           650, 653, 656, 722, 725, 728, 810, 813, 816, 906, 909, 912]
}

extension Color {
    init(rgb565 v: UInt16) {
        self.init(red: Double((v >> 11) & 0x1F) / 31,
                  green: Double((v >> 5) & 0x3F) / 63,
                  blue: Double(v & 0x1F) / 31)
    }

    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// The board's UI colours (species.h).
enum Palette {
    static let ok = Color(hex: 0x58B868)
    static let warn = Color(hex: 0xE8A23C)
    static let bad = Color(hex: 0xE8503A)
    static let track = Color(hex: 0xD8D2BD).opacity(0.35)
    static let paper = Color(hex: 0xF2EFE1)
    static let berries: [Color] = [Color(hex: 0xE8503A), Color(hex: 0x4F93C4), Color(hex: 0x58B868)]
    static let berryNames = ["Red berry", "Blue berry", "Green berry"]

    static func bar(_ v: Int) -> Color { v >= 50 ? ok : (v >= 25 ? warn : bad) }
}
