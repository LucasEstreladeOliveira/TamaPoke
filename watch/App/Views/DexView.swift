import SwiftUI

/// The bred-Pokedex: every species with a sprite, by generation. Raising a
/// species registers it (and its shiny, separately).
struct DexView: View {
    @EnvironmentObject var game: GameStore
    @State private var onlyRegistered = false

    var body: some View {
        let s = game.state
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(s.registered) / \(Dex.obtainable)")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                Toggle("Raised only", isOn: $onlyRegistered).font(.footnote)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4,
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
        if known {
            NavigationLink { DexDetail(dex: dex) } label: { cell }.buttonStyle(.plain)
        } else {
            cell
        }
    }
}

struct DexDetail: View {
    let dex: Int
    @EnvironmentObject var sprites: SpriteLibrary
    @State private var shiny = false

    var body: some View {
        let stats = Dex.baseStats(dex)
        ScrollView {
            VStack(spacing: 6) {
                TimelineView(.animation(minimumInterval: 1.0 / 12)) { tl in
                    if let set = sprites.sprite(dex, shiny: shiny), let a = set.animation(.idle) {
                        let k = min(3, PetStage.scale(for: a, stageHeight: 200))
                        Image(decorative: a.frame(at: tl.date.timeIntervalSinceReferenceDate), scale: 1)
                            .resizable().interpolation(.none)
                            .frame(width: a.size.width * k, height: a.size.height * k)
                    } else {
                        ProgressView()
                    }
                }
                .frame(height: 90)
                Text(Dex.name(dex)).font(.headline)
                Text("\(Dex.number(dex)) · Gen \(Dex.romanGen[Dex.gen(dex)])")
                    .font(.caption2).foregroundStyle(Dex.accent(dex))
                if Dex.shinyRegistered(dex) {
                    Toggle("Shiny", isOn: $shiny).font(.footnote)
                }
                VStack(spacing: 3) {
                    stat("HP", stats.hp)
                    stat("ATK", stats.atk)
                    stat("DEF", stats.def)
                    stat("SPD", stats.spe)
                }
                let evos = Dex.evolutions(dex)
                if !evos.isEmpty {
                    Text("Evolves into").font(.caption2).foregroundStyle(.secondary).padding(.top, 4)
                    ForEach(evos, id: \.self) { e in
                        Text(Dex.registered(e) ? Dex.name(e) : "???").font(.footnote)
                    }
                }
            }
        }
        .navigationTitle(Dex.number(dex))
    }

    private func stat(_ name: String, _ v: Int) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.system(size: 10)).frame(width: 26, alignment: .leading)
            ProgressView(value: Double(min(v, 180)), total: 180).tint(Dex.accent(dex))
            Text("\(v)").font(.system(size: 10)).frame(width: 24, alignment: .trailing)
        }
    }
}
