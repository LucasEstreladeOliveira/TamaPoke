import SwiftUI

/// The team at a glance: pick who you look after, a new egg, TamaPoke Link and
/// the link with the watch.
struct PhoneTeam: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @EnvironmentObject var pair: PairSync

    var body: some View {
        List {
            Section {
                ForEach(Array(game.team.enumerated()), id: \.offset) { i, s0 in
                    let s = i == game.activeSlot ? game.state : s0
                    Button { game.select(slot: i) } label: { row(s, slot: i) }
                        .buttonStyle(.plain)
                }
                if game.team.count < GameStore.maxTeam {
                    Button {
                        game.addToTeam()
                    } label: {
                        Label("New egg", systemImage: "plus.circle.fill")
                    }
                    .disabled(!game.canAddToTeam)
                }
            } header: {
                Text("Team \(game.team.count)/\(GameStore.maxTeam)")
            } footer: {
                Text("The one you pick is the one you look after, here and on the watch.")
            }

            Section("This Pokémon") {
                NavigationLink { StatusView() } label: { Label("Stats, medals and name", systemImage: "chart.bar.fill") }
            }

            Section {
                Button {
                    Task { await game.syncWithPC() }
                } label: {
                    HStack {
                        Label("Sync with PC", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if game.link.syncing { ProgressView() }
                    }
                }
                .disabled(!game.linkConfigured || game.link.syncing)
                if let m = game.link.message {
                    Text(m).font(.footnote).foregroundStyle(game.link.failed ? Color(hex: 0xF0705F) : .secondary)
                }
                if !game.caught.isEmpty {
                    Text("\(game.caught.count) caught Pokémon waiting to go to the PC.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("TamaPoke Link")
            } footer: {
                Text(game.linkConfigured ? "Trade with your game save through TamaPoke Link on your Mac."
                                         : "Run TamaPoke Link on your Mac to trade with your game save.")
            }

            Section {
                HStack {
                    Image(systemName: pair.counterpartInstalled ? "applewatch" : "applewatch.slash")
                        .foregroundStyle(pair.counterpartInstalled ? Color(hex: 0x58C858) : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pair.counterpartInstalled ? "Linked with your watch" : "No watch app")
                        Text(watchDetail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Apple Watch")
            } footer: {
                Text("Whatever you do on either one shows up on the other: the last one you played on is kept.")
            }
        }
        .navigationTitle("Team")
    }

    private var watchDetail: String {
        if !pair.counterpartInstalled { return "Install TamaPoke on your watch to play on both." }
        let last = [pair.lastReceived, pair.lastSent].compactMap { $0 }.max()
        let when = last.map { "Last update \($0.formatted(.relative(presentation: .named)))." } ?? "Up to date."
        return pair.reachable ? "Open on the watch now. " + when : when
    }

    private func row(_ s: PetState, slot: Int) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08))
                if s.isEgg {
                    EggShape(cracks: Int(s.eggCracks), rarity: Int(s.eggRarity), t: 0).padding(8)
                } else if let t = sprites.thumbnail(Int(s.species), shiny: s.shiny) {
                    Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit().padding(4)
                }
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(game.name(of: s)).font(.headline)
                    if s.shiny && !s.isEgg { Image(systemName: "sparkles").foregroundStyle(.yellow).font(.caption) }
                }
                Text(s.isEgg ? "Egg" : "\(Dex.name(Int(s.species))) · Lv \(s.level)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if slot == game.activeSlot {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: 0xF0507A)).font(.title3)
            }
        }
        .contentShape(Rectangle())
    }
}
