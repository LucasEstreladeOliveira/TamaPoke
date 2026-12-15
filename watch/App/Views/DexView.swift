import SwiftUI

/// The bred-Pokedex: every species with a sprite, by generation. Raising a
/// species registers it (and its shiny, separately).
struct DexView: View {
    @EnvironmentObject var game: GameStore
    @State private var onlyRegistered = false

    #if os(iOS)
    private static let columns = 5
    #else
    private static let columns = 3
    #endif

    var body: some View {
        let s = game.state
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(s.registered) / \(Dex.obtainable)")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                Toggle("Raised only", isOn: $onlyRegistered).font(.footnote)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: Self.columns), spacing: 4,
                          pinnedViews: [.sectionHeaders]) {
                    ForEach(Dex.byGeneration, id: \.gen) { group in
                        let list = onlyRegistered ? group.dex.filter(Dex.registered) : group.dex
                        if !list.isEmpty {
                            Section {
                                ForEach(list, id: \.self) { d in DexCell(dex: d) }
                            } header: {
                                Text("Gen \(Dex.romanGen[group.gen])")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.8))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Pokédex")
        .onAppear { GameDex.shared.ensure() }
    }
}

private struct DexCell: View {
    let dex: Int
    @EnvironmentObject var sprites: SpriteLibrary

    var body: some View {
        let known = Dex.registered(dex)
        let cell = VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(known ? 0.12 : 0.05))
                if known {
                    if let t = sprites.thumbnail(dex) {
                        Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit().padding(3)
                    } else {
                        ProgressView().scaleEffect(0.6)
                    }
                    if Dex.shinyRegistered(dex) {
                        Image(systemName: "sparkles").font(.system(size: 8)).foregroundStyle(.yellow)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(3)
                    }
                } else {
                    Text("?").font(.title3).foregroundStyle(.secondary)
                }
            }
            .frame(height: 44)
            Text(String(dex)).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        NavigationLink { DexDetail(dex: dex) } label: { cell }.buttonStyle(.plain)
    }
}

/// One entry: the creature (a silhouette until you've raised it), its stats, and
/// from the game's Pokédex (GameDex) its evolution line and where to find it in
/// Pokémon Boundless Black 2.
struct DexDetail: View {
    let dex: Int
    @EnvironmentObject var sprites: SpriteLibrary
    @ObservedObject private var book = GameDex.shared
    @State private var shiny = false
    @State private var allPlaces = false

    private var known: Bool { Dex.registered(dex) }

    var body: some View {
        let stats = Dex.baseStats(dex)
        ScrollView {
            VStack(spacing: 6) {
                TimelineView(.animation(minimumInterval: 1.0 / 12)) { tl in
                    if let set = sprites.sprite(dex, shiny: shiny), let a = set.animation(.idle) {
                        let k = PetStage.scale(for: a, stageHeight: 170)
                        Image(decorative: a.frame(at: tl.date.timeIntervalSinceReferenceDate), scale: 1)
                            .resizable().interpolation(.none)
                            .frame(width: a.size.width * k, height: a.size.height * k)
                            .colorMultiply(known ? .white : .black)
                    } else {
                        ProgressView()
                    }
                }
                .frame(height: 90)
                Text(Dex.name(dex)).font(.headline)
                Text("\(Dex.number(dex)) · Gen \(Dex.romanGen[Dex.gen(dex)])")
                    .font(.caption2).foregroundStyle(Dex.accent(dex))
                if !myTypes.isEmpty {
                    HStack(spacing: 3) { ForEach(myTypes, id: \.self) { TypePill(type: $0) } }
                }
                if !known {
                    Text("Not raised yet").font(.caption2).foregroundStyle(.secondary)
                }
                if Dex.shinyRegistered(dex) {
                    Toggle("Shiny", isOn: $shiny).font(.footnote)
                }
                VStack(spacing: 3) {
                    stat("HP", stats.hp)
                    stat("ATK", stats.atk)
                    stat("DEF", stats.def)
                    stat("SPD", stats.spe)
                }
                matchups
                evolutions
                places
            }
        }
        .navigationTitle(Dex.number(dex))
        .onAppear { GameDex.shared.ensure() }
    }

    private func stat(_ name: String, _ v: Int) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.system(size: 10)).frame(width: 26, alignment: .leading)
            ProgressView(value: Double(min(v, 180)), total: 180).tint(Dex.accent(dex))
            Text("\(v)").font(.system(size: 10)).frame(width: 24, alignment: .trailing)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }

    // MARK: weaknesses and resistances

    /// Its types by name, from the game's Pokédex.
    private var myTypes: [String] {
        guard let b = book.book, let m = b.mons[GameDex.key(dex)] else { return [] }
        return m.types.compactMap { b.types.indices.contains($0) ? b.types[$0] : nil }
    }

    @ViewBuilder
    private var matchups: some View {
        let types = myTypes
        if !types.isEmpty {
            let m = TypeChart.matchups(types)
            matchupRow("Weak to", m.weak.map { ($0.0, Optional($0.1)) })
            matchupRow("Resists", m.resists.map { ($0.0, Optional($0.1)) })
            matchupRow("Immune to", m.immune.map { ($0, nil) })
        }
    }

    @ViewBuilder
    private func matchupRow(_ title: String, _ list: [(String, Double?)]) -> some View {
        if !list.isEmpty {
            header(title)
            Flow {
                ForEach(list, id: \.0) { TypePill(type: $0.0, times: $0.1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: evolution line

    @ViewBuilder
    private var evolutions: some View {
        let line = book.family(GameDex.key(dex))
        if !line.isEmpty {
            header("Evolution")
            ForEach(line, id: \.self) { e in
                VStack(spacing: 1) {
                    HStack(spacing: 2) {
                        mini(e.from)
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        mini(e.to)
                    }
                    if !e.how.isEmpty {
                        Text(e.how).font(.system(size: 10)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).lineLimit(3)
                    }
                }
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
        } else if book.book == nil {
            // no game Pokédex yet: what TamaPoke itself knows
            let evos = Dex.evolutions(dex)
            if !evos.isEmpty {
                header("Evolves into")
                ForEach(evos, id: \.self) { e in
                    Text(Dex.registered(e) ? Dex.name(e) : "???").font(.footnote)
                }
            }
        }
    }

    /// A Pokémon in the line: its picture and name; tap to open it.
    @ViewBuilder
    private func mini(_ k: String) -> some View {
        let m = book.book?.mons[k]
        let d = m?.dex ?? 0
        let here = k == GameDex.key(dex)
        let label = VStack(spacing: 0) {
            Group {
                if d > 0, Dex.hasSprite(d), let t = sprites.thumbnail(d) {
                    Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit()
                        .colorMultiply(Dex.registered(d) ? .white : .black)
                } else {
                    Image(systemName: "questionmark").foregroundStyle(.secondary)
                }
            }
            .frame(width: 28, height: 28)
            Text(m?.name ?? k).font(.system(size: 9, weight: here ? .bold : .regular))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 66)
        .padding(.vertical, 2)
        .background(here ? Dex.accent(dex).opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 6))
        if !here && d > 0 && d != dex && d <= Dex.count {
            NavigationLink { DexDetail(dex: d) } label: { label }.buttonStyle(.plain)
        } else {
            label
        }
    }

    // MARK: where to find it

    @ViewBuilder
    private var places: some View {
        header("In Boundless Black 2")
        if let b = book.book {
            let all = b.places[GameDex.key(dex)] ?? []
            if all.isEmpty {
                Text(b.mons[GameDex.key(dex)] == nil ? "Not in the game's Pokédex." :
                        "Not listed in the wild in the game's docs: evolve it, or look for a gift or trade.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let shown = allPlaces ? all : Array(all.prefix(8))
                ForEach(groups(shown), id: \.0) { group in
                    Text(group.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(Dex.accent(dex))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(group.1, id: \.self) { p in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.place).font(.system(size: 12, weight: .semibold))
                            if !p.detail.isEmpty { Text(p.detail).font(.system(size: 10)).foregroundStyle(.secondary) }
                            if !p.note.isEmpty { Text(p.note).font(.system(size: 10)).foregroundStyle(.secondary).italic() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if all.count > shown.count {
                    Button("All \(all.count) places") { allPlaces = true }.font(.footnote)
                }
            }
        } else {
            switch book.status {
            case .loading:
                HStack { ProgressView().frame(width: 20); Text("Loading from your Mac…").font(.footnote) }
            case .failed(let why):
                Text(why).font(.footnote).foregroundStyle(.secondary)
                Button("Try again") { book.retry() }.font(.footnote)
            case .idle:
                Text(LinkConfig.isConfigured ? "Open the Pokédex with TamaPoke Link running on your Mac to load it."
                                             : "Needs TamaPoke Link on your Mac.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// Places by story phase, in order: story, post-game, Johto, then specials.
    private func groups(_ list: [GameDex.Place]) -> [(String, [GameDex.Place])] {
        let order = ["Story", "Post-game", "Johto"]
        var out: [(String, [GameDex.Place])] = []
        for p in list {
            let name = p.phase.isEmpty ? (p.kind == "warp" ? "Warp Ride" : "Special") : p.phase
            if let i = out.firstIndex(where: { $0.0 == name }) { out[i].1.append(p) } else { out.append((name, [p])) }
        }
        return out.sorted { (order.firstIndex(of: $0.0) ?? 9) < (order.firstIndex(of: $1.0) ?? 9) }
    }
}
