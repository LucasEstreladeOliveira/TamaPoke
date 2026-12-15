import SwiftUI

/// The type chart (generation 6 on, with Fairy: the one Boundless Black 2 uses),
/// for the Pokédex page's weaknesses and resistances. Types are by name, as the
/// game's Pokédex lists them (GameDex.Book.types).
enum TypeChart {
    /// attacker -> (super effective, not very effective, no effect)
    private static let chart: [String: (strong: [String], weak: [String], none: [String])] = [
        "Normal": ([], ["Rock", "Steel"], ["Ghost"]),
        "Fighting": (["Normal", "Rock", "Steel", "Ice", "Dark"], ["Flying", "Poison", "Bug", "Psychic", "Fairy"], ["Ghost"]),
        "Flying": (["Fighting", "Bug", "Grass"], ["Rock", "Steel", "Electric"], []),
        "Poison": (["Grass", "Fairy"], ["Poison", "Ground", "Rock", "Ghost"], ["Steel"]),
        "Ground": (["Poison", "Rock", "Steel", "Fire", "Electric"], ["Bug", "Grass"], ["Flying"]),
        "Rock": (["Flying", "Bug", "Fire", "Ice"], ["Fighting", "Ground", "Steel"], []),
        "Bug": (["Grass", "Psychic", "Dark"], ["Fighting", "Flying", "Poison", "Ghost", "Steel", "Fire", "Fairy"], []),
        "Ghost": (["Ghost", "Psychic"], ["Dark"], ["Normal"]),
        "Steel": (["Rock", "Ice", "Fairy"], ["Steel", "Fire", "Water", "Electric"], []),
        "Fire": (["Bug", "Steel", "Grass", "Ice"], ["Rock", "Fire", "Water", "Dragon"], []),
        "Water": (["Ground", "Rock", "Fire"], ["Water", "Grass", "Dragon"], []),
        "Grass": (["Ground", "Rock", "Water"], ["Flying", "Poison", "Bug", "Steel", "Fire", "Grass", "Dragon"], []),
        "Electric": (["Flying", "Water"], ["Grass", "Electric", "Dragon"], ["Ground"]),
        "Psychic": (["Fighting", "Poison"], ["Steel", "Psychic"], ["Dark"]),
        "Ice": (["Flying", "Ground", "Grass", "Dragon"], ["Steel", "Fire", "Water", "Ice"], []),
        "Dragon": (["Dragon"], ["Steel"], ["Fairy"]),
        "Dark": (["Ghost", "Psychic"], ["Fighting", "Dark", "Fairy"], []),
        "Fairy": (["Fighting", "Dragon", "Dark"], ["Poison", "Steel", "Fire"], []),
    ]

    /// The chart's order, for listing.
    static let order = ["Normal", "Fire", "Water", "Electric", "Grass", "Ice", "Fighting", "Poison", "Ground",
                        "Flying", "Psychic", "Bug", "Rock", "Ghost", "Dragon", "Dark", "Steel", "Fairy"]

    /// How much a move of `attack` hurts a Pokémon of `defence` (one or two types).
    static func multiplier(_ attack: String, against defence: [String]) -> Double {
        guard let row = chart[attack] else { return 1 }
        return defence.reduce(1.0) { m, t in
            if row.none.contains(t) { return 0 }
            if row.strong.contains(t) { return m * 2 }
            if row.weak.contains(t) { return m * 0.5 }
            return m
        }
    }

    struct Matchups {
        var weak: [(String, Double)] = []     // ×2, ×4
        var resists: [(String, Double)] = []  // ×½, ×¼
        var immune: [String] = []
    }

    static func matchups(_ defence: [String]) -> Matchups {
        var m = Matchups()
        for a in order {
            let x = multiplier(a, against: defence)
            if x == 0 { m.immune.append(a) } else if x > 1 { m.weak.append((a, x)) } else if x < 1 { m.resists.append((a, x)) }
        }
        m.weak.sort { $0.1 > $1.1 }
        m.resists.sort { $0.1 < $1.1 }
        return m
    }

    static func colour(_ t: String) -> Color {
        let hex: [String: UInt32] = [
            "Normal": 0xA8A77A, "Fighting": 0xC22E28, "Flying": 0xA98FF3, "Poison": 0xA33EA1, "Ground": 0xE2BF65,
            "Rock": 0xB6A136, "Bug": 0xA6B91A, "Ghost": 0x735797, "Steel": 0xB7B7CE, "Fire": 0xEE8130,
            "Water": 0x6390F0, "Grass": 0x7AC74C, "Electric": 0xF7D02C, "Psychic": 0xF95587, "Ice": 0x96D9D6,
            "Dragon": 0x6F35FC, "Dark": 0x705746, "Fairy": 0xD685AD,
        ]
        let v = hex[t] ?? 0x888888
        return Color(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    static func label(_ x: Double) -> String {
        switch x {
        case 4: "×4"
        case 2: "×2"
        case 0.5: "×½"
        case 0.25: "×¼"
        default: "×\(x)"
        }
    }
}

/// A type as a coloured pill, with an optional multiplier.
struct TypePill: View {
    let type: String
    var times: Double? = nil

    var body: some View {
        HStack(spacing: 2) {
            Text(type)
            if let times { Text(TypeChart.label(times)).fontWeight(.heavy) }
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 0, x: 0.5, y: 0.5)
        .padding(.horizontal, 5).padding(.vertical, 2)
        .background(TypeChart.colour(type), in: Capsule())
        .overlay(Capsule().stroke(times == 4 || times == 0.25 ? Color.white : .clear, lineWidth: 1))
    }
}

/// Lays its children out in rows, wrapping when a row is full.
struct Flow: Layout {
    var spacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + s.width > width {
                rows.append(Row())
            }
            var r = rows[rows.count - 1]
            r.width += (r.items.isEmpty ? 0 : spacing) + s.width
            r.height = max(r.height, s.height)
            r.items.append(i)
            rows[rows.count - 1] = r
        }
        return rows
    }
}
