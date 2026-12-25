import SwiftUI

/// The creature's card: needs, battle stats, bond, streak, medals, name.
struct StatusView: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @ObservedObject private var walk = Walk.shared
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
        ScrollView {
            VStack(spacing: BW.compact ? 8 : 14) {
                if s.isEgg {
                    BWMessage(text: "An egg. Tap it on the home screen to help it hatch.")
                } else {
                    header(s)
                    card("Needs", icon: "heart.text.square.fill") {
                        bar("FOOD", s.fullness)
                        bar("JOY", s.joy)
                        bar("ENRG", s.energy)
                        bar("CLEAN", s.hygiene)
                        row("Weight", "\(s.weight)")
                        if s.careMistakes > 0 { row("Care slip-ups", "\(s.careMistakes)") }
                    }
                    if let v = game.visitor(at: game.activeSlot) {
                        gameSections(v, s)
                    } else {
                        card("Battle stats", icon: "bolt.fill", tint: BW.red) {
                            row("ATK", "\(s.atk)", extra: s.trAtk > 0 ? "+\(s.trAtk) trained" : nil)
                            row("DEF", "\(s.def)", extra: s.trDef > 0 ? "+\(s.trDef) trained" : nil)
                            row("SPD", "\(s.spe)", extra: s.trSpe > 0 ? "+\(s.trSpe) trained" : nil)
                        }
                    }
                    card("Bond", icon: "heart.fill", tint: BW.pink) {
                        BWBar(label: "BOND", value: Double(s.bond) / 100, color: BW.pink)
                        if s.berryKnown {
                            HStack {
                                Text("Loves")
                                Spacer()
                                let fav = Food.berry(min(Int(s.favoriteBerry), Berry.all.count - 1))
                                ItemImage(food: fav).frame(width: BW.compact ? 20 : 28, height: BW.compact ? 20 : 28)
                                Text(fav.name)
                            }
                            .font(.bw(BW.compact ? 12 : 15, .semibold))
                        }
                    }
                }
                walkCard(s)
                card("Trainer", icon: "person.fill", tint: BW.blue) {
                    row("Streak", "\(s.streak) days", extra: "best \(s.bestStreak)")
                    row("Medals earned", "\(s.totalMedals)")
                    row("Ball game record", "\(s.gameHi)")
                    row("Bag record", "\(s.strHi) hits")
                }
                if !s.isEgg {
                    card("Medals", icon: "medal.fill", tint: BW.gold) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: BW.compact ? 4 : 8), spacing: 6) {
                            ForEach(0..<8, id: \.self) { i in
                                let got = s.medals & (1 << i) != 0
                                Image(systemName: Self.medals[i].0)
                                    .font(.system(size: BW.compact ? 20 : 28))
                                    .foregroundStyle(got ? BW.gold : BW.faint.opacity(0.4))
                                    .shadow(color: got ? BW.rim.opacity(0.5) : .clear, radius: 0, x: 1, y: 1)
                                    .accessibilityLabel(Self.medals[i].1 + (got ? "" : ", not yet"))
                            }
                        }
                    }
                    VStack(spacing: BW.compact ? 6 : 8) {
                        action("Rename", icon: "pencil") {
                            newName = game.nick
                            renaming = true
                        }
                        if game.linkConfigured {
                            action("Send to PC", icon: "arrow.up.forward.app") { confirmSend = true }
                                .disabled(s.ceremony != 0 || game.link.syncing)
                        }
                        if !s.visitor {
                            action("Release…", icon: "leaf.fill", tint: BW.red) { confirmRelease = true }
                                .disabled(!game.canCare)
                        }
                        if let m = game.link.message, game.link.failed {
                            Text(m).font(.bw(11, .medium)).foregroundStyle(Color(hex: 0xF08070))
                        }
                    }
                }
                card("Sprites", icon: "photo.fill", tint: Color(hex: 0x7A7F90)) {
                    row("Downloaded", ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))
                    Button("Clear downloads") {
                        Task {
                            await sprites.clearDownloads()
                            cacheBytes = SpriteStore.cacheSize()
                        }
                    }
                    .font(.bw(BW.compact ? 12 : 15))
                    .foregroundStyle(BW.blue)
                    .buttonStyle(.plain)
                    Text("Sprites: PMD SpriteCollab contributors (CC BY-NC 4.0). Pokémon © Nintendo / Game Freak. TamaPoke by socquique (CC BY-NC-SA 4.0). Non-commercial fan project.")
                        .font(.system(size: 10))
                        .foregroundStyle(BW.faint)
                }
            }
            .padding(.horizontal, BW.compact ? 2 : 16)
            .padding(.vertical, BW.compact ? 2 : 12)
        }
        .background(BWBackground())
        .bwTitle("Status")
        .onAppear { cacheBytes = SpriteStore.cacheSize() }
        .sheet(isPresented: $renaming) {
            VStack(spacing: 10) {
                BWBand(title: "Nickname", icon: "pencil")
                TextField("Nickname", text: $newName)
                Text("Empty = species name").font(.caption2).foregroundStyle(.secondary)
                Button("Save") {
                    game.rename(newName)
                    renaming = false
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)   // the scanlines cover the whole sheet
            .crtScreen()
        }
        .sheet(isPresented: $confirmRelease) { DecisionSheet(kind: .release).crtScreen() }
        .sheet(isPresented: $confirmSend) { SendToPCSheet(slot: game.activeSlot).crtScreen() }
    }

    /// The day's steps (Walk): what they gave, the next reward, the week.
    private func walkCard(_ s: PetState) -> some View {
        card("Walk", icon: "figure.walk", tint: Color(hex: 0x58B848)) {
            switch walk.access {
            case .unavailable:
                Text("Step counting isn't available on this device.")
                    .font(.bw(BW.compact ? 11 : 14, .medium))
            case .notAsked:
                Text("Your steps can raise your Pokémon: every 1,000 gives XP, joy and bond.")
                    .font(.bw(BW.compact ? 11 : 14, .medium))
                Button("Count my steps") { Task { await walk.ask() } }
                    .font(.bw(BW.compact ? 12 : 15))
                    .foregroundStyle(BW.blue)
                    .buttonStyle(.plain)
            case .allowed:
                row("Today", walk.today.formatted() + " steps")
                BWBar(label: "NEXT", value: walk.toNext == 0 ? 1 : 1 - Double(walk.toNext) / Double(Walk.stepsPerReward),
                      color: Color(hex: 0x58B848))
                Text(walk.toNext == 0 ? "Today's walk is complete!" : "\(walk.toNext.formatted()) steps to the next reward")
                    .font(.bw(BW.compact ? 10 : 13, .medium)).foregroundStyle(BW.faint)
                let g = walk.gaveToday
                if !g.isEmpty {
                    row("Gave today", "+\(g.xp) XP", extra: "+\(g.bond) bond" + (g.berries > 0 ? " · \(g.berries) berries found" : ""))
                } else if s.isEgg && walk.today >= Walk.stepsPerReward {
                    Text("Your steps wait until it hatches.").font(.bw(BW.compact ? 10 : 13, .medium))
                }
                row("This week", walk.week.formatted() + " steps")
                if walk.week == 0 {
                    Text("No steps? Allow TamaPoke in Settings → Privacy & Security → Health.")
                        .font(.system(size: 10)).foregroundStyle(BW.faint)
                }
            }
        }
        .task { await walk.update() }
    }

    /// A section: its band, then a light window with the rows.
    private func card<C: View>(_ title: String, icon: String, tint: Color = BW.cursor,
                               @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: BW.compact ? 4 : 6) {
            BWBand(title: title, icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: BW.compact ? 5 : 8) { content() }
                .bwText()
                .padding(.horizontal, BW.compact ? 8 : 14)
                .padding(.vertical, BW.compact ? 7 : 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .bwPanel()
        }
    }

    private func action(_ title: String, icon: String, tint: Color = BW.blue, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 8) {
                BWIcon(systemName: icon, tint: tint, size: BW.compact ? 22 : 28)
                Text(title).font(.bw(BW.compact ? 14 : 16))
                Spacer()
            }
            .padding(.horizontal, BW.compact ? 7 : 12)
            .frame(minHeight: BW.compact ? 36 : 46)
        }
        .buttonStyle(BWButtonStyle())
    }

    /// A Pokémon from the game save: its real summary, at its level here.
    @ViewBuilder
    private func gameSections(_ v: Visitor, _ s: PetState) -> some View {
        let stats = v.stats(species: Int(s.species), level: Int(s.level))
        card("Stats", icon: "bolt.fill", tint: BW.red) {
            ForEach(0..<6, id: \.self) { i in
                HStack {
                    Text(Visitor.statNames[i])
                        .foregroundStyle(i == v.natureUp ? Color(hex: 0xE0483A) : i == v.natureDown ? BW.blue : BW.ink)
                    Spacer()
                    Text("\(stats[i])").monospacedDigit()
                    Text("IV \(v.ivs[i])").font(.bw(BW.compact ? 9 : 11, .medium)).foregroundStyle(BW.faint)
                        .frame(width: BW.compact ? 34 : 44, alignment: .trailing)
                }
                .font(.bw(BW.compact ? 12 : 15, .semibold))
            }
        }
        card("From your game", icon: "gamecontroller.fill", tint: BW.blue) {
            row("Trainer", v.ot)
            row("Nature", v.nature)
            row("Ability", v.ability)
            if !v.item.isEmpty { row("Item", v.item) }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(v.moves, id: \.self) { m in
                    Text(m).font(.bw(BW.compact ? 12 : 14, .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .bwText(.dark)
                        .bwPanel(.dark, radius: 6)
                }
            }
            Text("Levels and evolutions here go back with it. Moves stay as they are.")
                .font(.system(size: 10)).foregroundStyle(BW.faint)
        }
    }

    private func header(_ s: PetState) -> some View {
        HStack(spacing: BW.compact ? 8 : 14) {
            if let t = sprites.thumbnail(Int(s.species), shiny: s.shiny) {
                Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit()
                    .frame(width: BW.compact ? 40 : 64, height: BW.compact ? 40 : 64)
                    .padding(4)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(game.displayName).font(.bw(BW.compact ? 15 : 22)).lineLimit(1).minimumScaleFactor(0.7)
                    if s.shiny { Image(systemName: "sparkles").foregroundStyle(.yellow) }
                }
                HStack(spacing: 5) {
                    BWTag(text: "Lv\(s.level)", color: BW.gold)
                    Text(Dex.number(Int(s.species))).font(.bw(BW.compact ? 11 : 14, .semibold))
                }
                if let v = game.visitor(at: game.activeSlot) {
                    Text("\(v.ot) · \(v.nature)").font(.bw(BW.compact ? 10 : 13, .medium)).lineLimit(1)
                } else {
                    Text(age(s.ageMinutes)).font(.bw(BW.compact ? 10 : 13, .medium))
                }
            }
            .bwText(.dark)
            Spacer(minLength: 0)
        }
        .padding(BW.compact ? 7 : 12)
        .bwPanel(.dark)
    }

    private func age(_ m: UInt32) -> String {
        let d = m / 1440, h = (m % 1440) / 60
        return d > 0 ? "\(d) d \(h) h old" : "\(h) h \(m % 60) min old"
    }

    private func bar(_ label: String, _ v: UInt8) -> some View {
        HStack(spacing: 6) {
            BWBar(label: label, value: Double(v) / 100)
            Text("\(v)").font(.bw(BW.compact ? 11 : 14).monospacedDigit()).frame(width: BW.compact ? 24 : 32, alignment: .trailing)
        }
    }

    private func row(_ label: String, _ value: String, extra: String? = nil) -> some View {
        HStack {
            Text(label)
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(value)
                if let extra { Text(extra).font(.bw(BW.compact ? 9 : 11, .medium)).foregroundStyle(BW.faint) }
            }
        }
        .font(.bw(BW.compact ? 12 : 15, .semibold))
    }
}
