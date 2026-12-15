import SwiftUI

/// The creature's card: needs, battle stats, bond, streak, medals, name.
struct StatusView: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmRelease = false
    @State private var confirmSend = false
    @State private var cacheBytes = 0

    private static let medals: [(String, String)] = [
        ("10.circle.fill", "Level 10"), ("25.circle.fill", "Level 25"), ("50.circle.fill", "Level 50"),
        ("heart.circle.fill", "Favourite berry"), ("flame.circle.fill", "7-day streak"),
        ("hands.and.sparkles.fill", "Max bond"), ("star.circle.fill", "Final form"), ("figure.run.circle.fill", "Fit"),
    ]

    var body: some View {
        let s = game.state
        List {
            if s.isEgg {
                Section { Text("An egg. Tap it on the home screen to help it hatch.").font(.footnote) }
            } else {
                Section {
                    header(s)
                    bar("Food", s.fullness)
                    bar("Joy", s.joy)
                    bar("Energy", s.energy)
                    bar("Hygiene", s.hygiene)
                    row("Weight", "\(s.weight)")
                    if s.careMistakes > 0 { row("Care slip-ups", "\(s.careMistakes)") }
                }
                if let v = game.visitor(at: game.activeSlot) {
                    gameSections(v, s)
                } else {
                    Section("Battle stats") {
                        row("ATK", "\(s.atk)", extra: s.trAtk > 0 ? "+\(s.trAtk) trained" : nil)
                        row("DEF", "\(s.def)", extra: s.trDef > 0 ? "+\(s.trDef) trained" : nil)
                        row("SPD", "\(s.spe)", extra: s.trSpe > 0 ? "+\(s.trSpe) trained" : nil)
                    }
                }
                Section("Bond") {
                    row("Bond", "\(s.bond)/100")
                    if s.berryKnown {
                        HStack {
                            Text("Loves")
                            Spacer()
                            Circle().fill(Palette.berries[Int(s.favoriteBerry)]).frame(width: 12, height: 12)
                            Text(Palette.berryNames[Int(s.favoriteBerry)]).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("You") {
                row("Streak", "\(s.streak) days", extra: "best \(s.bestStreak)")
                row("Medals earned", "\(s.totalMedals)")
                row("Ball game record", "\(s.gameHi)")
                row("Bag record", "\(s.strHi) hits")
            }
            if !s.isEgg {
                Section("Medals") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 6) {
                        ForEach(0..<8, id: \.self) { i in
                            let got = s.medals & (1 << i) != 0
                            Image(systemName: Self.medals[i].0)
                                .font(.system(size: 20))
                                .foregroundStyle(got ? Color(hex: 0xE2B33C) : Color.gray.opacity(0.35))
                                .accessibilityLabel(Self.medals[i].1 + (got ? "" : ", not yet"))
                        }
                    }
                }
                Section {
                    Button("Rename") {
                        newName = game.nick
                        renaming = true
                    }
                    if game.linkConfigured {
                        Button {
                            confirmSend = true
                        } label: {
                            Label("Send to PC", systemImage: "arrow.up.forward.app")
                        }
                        .disabled(s.ceremony != 0 || game.link.syncing)
                    }
                    if !s.visitor {
                        Button("Release…", role: .destructive) { confirmRelease = true }
                            .disabled(!game.canCare)
                    }
                } footer: {
                    if let m = game.link.message, game.link.failed { Text(m) }
                }
            }
            Section("Sprites") {
                row("Downloaded", ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))
                Button("Clear downloads") {
                    Task {
                        await sprites.clearDownloads()
                        cacheBytes = SpriteStore.cacheSize()
                    }
                }
                Text("Sprites: PMD SpriteCollab contributors (CC BY-NC 4.0). Pokémon © Nintendo / Game Freak. TamaPoke by socquique (CC BY-NC-SA 4.0). Non-commercial fan project.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Status")
        .onAppear { cacheBytes = SpriteStore.cacheSize() }
        .sheet(isPresented: $renaming) {
            VStack {
                TextField("Nickname", text: $newName)
                Text("Empty = species name").font(.caption2).foregroundStyle(.secondary)
                Button("Save") {
                    game.rename(newName)
                    renaming = false
                }
            }
        }
        .sheet(isPresented: $confirmRelease) { DecisionSheet(kind: .release) }
        .sheet(isPresented: $confirmSend) { SendToPCSheet(slot: game.activeSlot) }
    }

    /// A Pokémon from the game save: its real summary, at its level here.
    @ViewBuilder
    private func gameSections(_ v: Visitor, _ s: PetState) -> some View {
        let stats = v.stats(species: Int(s.species), level: Int(s.level))
        Section("Stats") {
            ForEach(0..<6, id: \.self) { i in
                HStack {
                    Text(Visitor.statNames[i])
                        .foregroundStyle(i == v.natureUp ? Color(hex: 0xF0705F) : i == v.natureDown ? Color(hex: 0x6F9BF0) : .primary)
                    Spacer()
                    Text("\(stats[i])").monospacedDigit()
                    Text("IV \(v.ivs[i])").font(.caption2).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                }
            }
        }
        Section("From your game") {
            row("Trainer", v.ot)
            row("Nature", v.nature)
            row("Ability", v.ability)
            if !v.item.isEmpty { row("Item", v.item) }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(v.moves, id: \.self) { Text($0).font(.footnote) }
            }
            Text("Levels and evolutions here go back with it. Moves stay as they are.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func header(_ s: PetState) -> some View {
        HStack(spacing: 8) {
            if let t = sprites.thumbnail(Int(s.species), shiny: s.shiny) {
                Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit().frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text(game.displayName).font(.headline).lineLimit(1)
                    if s.shiny { Image(systemName: "sparkles").foregroundStyle(.yellow) }
                }
                Text("\(Dex.number(Int(s.species))) · Lv \(s.level)")
                    .font(.caption2).foregroundStyle(Dex.accent(Int(s.species)))
                if let v = game.visitor(at: game.activeSlot) {
                    Text("\(v.ot) · \(v.nature)")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(age(s.ageMinutes)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func age(_ m: UInt32) -> String {
        let d = m / 1440, h = (m % 1440) / 60
        return d > 0 ? "\(d) d \(h) h old" : "\(h) h \(m % 60) min old"
    }

    private func bar(_ label: String, _ v: UInt8) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.footnote)
                Spacer()
                Text("\(v)").font(.footnote).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(v), total: 100).tint(Palette.bar(Int(v)))
        }
    }

    private func row(_ label: String, _ value: String, extra: String? = nil) -> some View {
        HStack {
            Text(label).font(.footnote)
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(value).font(.footnote)
                if let extra { Text(extra).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
        }
    }
}
