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
            VStack(alignment: .leading, spacing: BW.compact ? 6 : 10) {
                HStack(spacing: 8) {
                    Image(systemName: "book.closed.fill").font(.system(size: BW.compact ? 16 : 24, weight: .bold))
                        .foregroundStyle(BW.red)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("RAISED").font(.bw(BW.compact ? 9 : 11, .heavy)).foregroundStyle(BW.faint)
                        Text("\(s.registered) / \(Dex.obtainable)").font(.bw(BW.compact ? 18 : 26).monospacedDigit())
                    }
                    .bwText(.dark)
                    Spacer()
                }
                .padding(BW.compact ? 7 : 12)
                .bwPanel(.dark)
                Toggle(isOn: $onlyRegistered) {
                    Text("Raised only").font(.bw(BW.compact ? 13 : 15)).bwText(.dark)
                }
                .tint(BW.cursor)
                .padding(.horizontal, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: BW.compact ? 4 : 8), count: Self.columns),
                          spacing: BW.compact ? 4 : 8, pinnedViews: [.sectionHeaders]) {
                    ForEach(Dex.byGeneration, id: \.gen) { group in
                        let list = onlyRegistered ? group.dex.filter(Dex.registered) : group.dex
                        if !list.isEmpty {
                            Section {
                                ForEach(list, id: \.self) { d in DexCell(dex: d) }
                            } header: {
                                BWBand(title: "Gen \(Dex.romanGen[group.gen])", tint: BW.red)
                                    .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, BW.compact ? 2 : 14)
        }
        .background(BWBackground())
        .bwTitle("Pokédex")
        .onAppear { GameDex.shared.ensure() }
    }
}

private struct DexCell: View {
    let dex: Int
    @EnvironmentObject var sprites: SpriteLibrary

    var body: some View {
        let known = Dex.registered(dex)
        let cell = ZStack {
            if known {
                if let t = sprites.thumbnail(dex) {
                    Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit()
                        .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, BW.compact ? 11 : 14)
                } else {
                    ProgressView().scaleEffect(0.6).tint(BW.ink)
                }
                if Dex.shinyRegistered(dex) {
                    Image(systemName: "sparkles").font(.system(size: BW.compact ? 8 : 10)).foregroundStyle(BW.gold)
                        .shadow(color: BW.rim, radius: 0, x: 0.5, y: 0.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(4)
                }
            } else {
                Text("?").font(.bw(BW.compact ? 17 : 22, .heavy)).foregroundStyle(.white.opacity(0.35))
                    .padding(.bottom, 8)
            }
            Text(String(format: "%03d", dex))
                .font(.bw(BW.compact ? 8 : 10, .heavy).monospacedDigit())
                .foregroundStyle(known ? BW.faint : .white.opacity(0.4))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 3)
        }
        .frame(height: BW.compact ? 50 : 66)
        .frame(maxWidth: .infinity)
        .bwPanel(known ? .light : .dark, radius: BW.compact ? 7 : 9)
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
            VStack(spacing: BW.compact ? 6 : 10) {
                // the Pokémon on a lit stage
                TimelineView(.animation(minimumInterval: 1.0 / 12)) { tl in
                    if let set = sprites.sprite(dex, shiny: shiny), let a = set.animation(.idle) {
                        let k = PetStage.scale(for: a, stageHeight: BW.compact ? 170 : 260)
                        Image(decorative: a.frame(at: tl.date.timeIntervalSinceReferenceDate), scale: 1)
                            .resizable().interpolation(.none)
                            .frame(width: a.size.width * k, height: a.size.height * k)
                            .colorMultiply(known ? .white : .black)
                    } else {
                        ProgressView().tint(BW.ink)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: BW.compact ? 96 : 150)
                .background {
                    Ellipse().fill(Dex.accent(dex).opacity(0.25))
                        .frame(width: BW.compact ? 90 : 160, height: BW.compact ? 18 : 28)
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 8)
                }
                .bwPanel(.light)
                // name plate
                HStack(spacing: 6) {
                    BWTag(text: Dex.number(dex), color: Dex.accent(dex))
                    Text(known ? Dex.name(dex) : "\(Dex.name(dex))").font(.bw(BW.compact ? 15 : 22)).lineLimit(1)
                    Spacer(minLength: 2)
                    Text("Gen \(Dex.romanGen[Dex.gen(dex)])").font(.bw(BW.compact ? 11 : 14, .semibold))
                }
                .bwText(.dark)
                .padding(.horizontal, BW.compact ? 8 : 12)
                .padding(.vertical, BW.compact ? 5 : 8)
                .bwPanel(.dark)
                if !myTypes.isEmpty {
                    HStack(spacing: 4) { ForEach(myTypes, id: \.self) { TypePill(type: $0) } }
                }
                if !known {
                    BWMessage(text: "Not raised yet.")
                }
                if Dex.shinyRegistered(dex) {
                    Toggle(isOn: $shiny) { Text("Shiny").font(.bw(BW.compact ? 13 : 15)).bwText(.dark) }
                        .tint(BW.gold)
                        .padding(.horizontal, 4)
                }
                VStack(spacing: BW.compact ? 4 : 7) {
                    stat("HP", stats.hp)
                    stat("ATK", stats.atk)
                    stat("DEF", stats.def)
                    stat("SPD", stats.spe)
                }
                .padding(BW.compact ? 7 : 12)
                .bwPanel()
                matchups
                evolutions
                places
            }
            .padding(.horizontal, BW.compact ? 2 : 16)
            .padding(.vertical, BW.compact ? 2 : 10)
        }
        .background(BWBackground())
        .bwTitle(Dex.number(dex))
        .onAppear { GameDex.shared.ensure() }
    }

    private func stat(_ name: String, _ v: Int) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.bw(BW.compact ? 10 : 13, .heavy)).frame(width: BW.compact ? 28 : 38, alignment: .leading)
            BWBar(value: Double(min(v, 180)) / 180, color: Dex.accent(dex))
            Text("\(v)").font(.bw(BW.compact ? 11 : 14).monospacedDigit()).frame(width: BW.compact ? 26 : 34, alignment: .trailing)
        }
        .bwText()
    }

    private func header(_ title: String) -> some View {
        BWBand(title: title, tint: Dex.accent(dex))
            .padding(.top, BW.compact ? 4 : 8)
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
                        Image(systemName: "arrowtriangle.right.fill").font(.system(size: BW.compact ? 9 : 12)).foregroundStyle(BW.cursor)
                        mini(e.to)
                    }
                    if !e.how.isEmpty {
                        Text(e.how).font(.bw(BW.compact ? 10 : 13, .medium)).foregroundStyle(BW.faint).shadow(radius: 0)
                            .multilineTextAlignment(.center).lineLimit(3)
                    }
                }
                .padding(.vertical, BW.compact ? 4 : 8)
                .frame(maxWidth: .infinity)
                .bwText()
                .bwPanel()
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
            .frame(width: BW.compact ? 28 : 44, height: BW.compact ? 28 : 44)
            Text(m?.name ?? k).font(.bw(BW.compact ? 9 : 12, here ? .heavy : .semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: BW.compact ? 66 : 96)
        .padding(.vertical, 2)
        .overlay {
            if here { RoundedRectangle(cornerRadius: 7).strokeBorder(BW.cursor, lineWidth: 2.5) }
        }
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
                BWMessage(text: b.mons[GameDex.key(dex)] == nil ? "Not in the game's Pokédex." :
                        "Not listed in the wild in the game's docs: evolve it, or look for a gift or trade.")
            } else {
                let shown = allPlaces ? all : Array(all.prefix(8))
                ForEach(groups(shown), id: \.0) { group in
                    VStack(alignment: .leading, spacing: BW.compact ? 4 : 6) {
                        BWTag(text: group.0.uppercased(), color: Dex.accent(dex))
                        ForEach(group.1, id: \.self) { p in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.place).font(.bw(BW.compact ? 12 : 15))
                                if !p.detail.isEmpty {
                                    Text(p.detail).font(.bw(BW.compact ? 10 : 12, .medium)).foregroundStyle(BW.faint).shadow(radius: 0)
                                }
                                if !p.note.isEmpty {
                                    Text(p.note).font(.bw(BW.compact ? 10 : 12, .medium)).italic().foregroundStyle(BW.faint).shadow(radius: 0)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .bwText()
                    .padding(BW.compact ? 7 : 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .bwPanel()
                }
                if all.count > shown.count {
                    Button("All \(all.count) places") { allPlaces = true }
                        .font(.bw(BW.compact ? 13 : 15)).foregroundStyle(BW.cursor).buttonStyle(.plain)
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
