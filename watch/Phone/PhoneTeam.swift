import SwiftUI

/// The team as a party screen: a card per Pokémon (tap to look after it), a new
/// egg, TamaPoke Link and the link with the watch.
struct PhoneTeam: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @EnvironmentObject var pair: PairSync
    @ObservedObject private var live = PetActivityController.shared
    #if DEBUG
    @State private var openTrade = ProcessInfo.processInfo.arguments.contains("-autotrade")  // simulator test
    #else
    @State private var openTrade = false
    #endif

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 8) {
                    BWBand(title: "Team \(game.team.count)/\(GameStore.maxTeam)", icon: "person.3.fill")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(Array(game.team.enumerated()), id: \.offset) { i, s0 in
                            let s = i == game.activeSlot ? game.state : s0
                            Button { game.select(slot: i) } label: { card(s, slot: i) }
                                .buttonStyle(.plain)
                        }
                        if game.team.count < GameStore.maxTeam {
                            Button {
                                game.addToTeam()
                            } label: {
                                VStack(spacing: 6) {
                                    BWIcon(systemName: "plus", tint: BW.green, size: 30)
                                    Text("New egg").font(.bw(14))
                                }
                                .frame(maxWidth: .infinity, minHeight: 96)
                            }
                            .buttonStyle(BWButtonStyle(tone: .dark))
                            .disabled(!game.canAddToTeam)
                        }
                    }
                    BWMessage(text: game.team.count < GameStore.maxTeam && !game.canAddToTeam
                              ? "Hatch your first partner before adding eggs."
                              : "The one you pick is the one you look after, here and on the watch.")
                }

                VStack(spacing: 8) {
                    BWBand(title: game.displayName, icon: "chart.bar.fill", tint: BW.blue)
                    NavigationLink { StatusView() } label: {
                        menuRow("Stats, medals and name", icon: "list.bullet.rectangle.fill", tint: BW.blue)
                    }
                    .buttonStyle(BWButtonStyle())
                }

                VStack(spacing: 8) {
                    BWBand(title: "Lock Screen", icon: "lock.fill", tint: BW.blue)
                    Button { live.setEnabled(!live.enabled) } label: {
                        HStack(spacing: 10) {
                            BWIcon(systemName: "iphone.gen3", tint: BW.blue, size: 30)
                            Text("Show \(game.displayName) on the Lock Screen").font(.bw(16)).lineLimit(1).minimumScaleFactor(0.7)
                            Spacer()
                            Image(systemName: live.enabled ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(live.enabled ? BW.green : BW.faint)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 50)
                    }
                    .buttonStyle(BWButtonStyle())
                    BWMessage(text: lockText)
                }

                VStack(spacing: 8) {
                    BWBand(title: "Trade", icon: "arrow.left.arrow.right", tint: BW.green)
                    NavigationLink { TradeView() } label: {
                        menuRow("Trade with a friend nearby", icon: "arrow.left.arrow.right", tint: BW.green)
                    }
                    .buttonStyle(BWButtonStyle())
                    BWMessage(text: "Swap Pokémon face to face with another iPhone: no Mac needed.")
                }

                VStack(spacing: 8) {
                    BWBand(title: "TamaPoke Link", icon: "desktopcomputer", tint: Color(hex: 0x7A7F90))
                    Button {
                        Task { await game.syncWithPC() }
                    } label: {
                        menuRow("Sync with PC", icon: "arrow.triangle.2.circlepath", tint: BW.green, busy: game.link.syncing)
                    }
                    .buttonStyle(BWButtonStyle())
                    .disabled(!game.linkConfigured || game.link.syncing)
                    BWMessage(text: linkText)
                }

                VStack(spacing: 8) {
                    BWBand(title: "Apple Watch", icon: "applewatch", tint: Color(hex: 0x7A7F90))
                    HStack(spacing: 10) {
                        BWIcon(systemName: pair.counterpartInstalled ? "applewatch" : "applewatch.slash",
                               tint: pair.counterpartInstalled ? BW.green : Color(hex: 0x7A7F90), size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pair.counterpartInstalled ? "Linked with your watch" : "No watch app").font(.bw(16))
                            Text(watchDetail).font(.bw(12, .medium)).foregroundStyle(BW.faint).shadow(radius: 0)
                        }
                        Spacer()
                    }
                    .bwText()
                    .padding(12)
                    .bwPanel()
                    Text("Whatever you do on either one shows up on the other: the last one you played on is kept.")
                        .font(.bw(12, .medium)).foregroundStyle(BW.faint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(BWBackground())
        .bwTitle("Team")
        .navigationDestination(isPresented: $openTrade) { TradeView() }
    }

    private var linkText: String {
        if let m = game.link.message { return m }
        if !game.linkConfigured { return "Run TamaPoke Link on your Mac to trade with your game save." }
        var t = "Trade with your game save through TamaPoke Link on your Mac."
        if !game.caught.isEmpty { t += " \(game.caught.count) caught Pokémon waiting to go to the PC." }
        return t
    }

    private var lockText: String {
        if live.enabled && !live.allowed {
            return "Live Activities are off for TamaPoke: turn them on in Settings → TamaPoke."
        }
        if live.enabled {
            return "Its needs and what it will need next, on the Lock Screen, the Dynamic Island and your watch's Smart Stack. iOS ends it after 8 hours: open TamaPoke to bring it back."
        }
        return "See its needs without opening the app: on the Lock Screen, the Dynamic Island and your watch's Smart Stack."
    }

    private var watchDetail: String {
        if !pair.counterpartInstalled { return "Install TamaPoke on your watch to play on both." }
        let last = [pair.lastReceived, pair.lastSent].compactMap { $0 }.max()
        let when = last.map { "Last update \($0.formatted(.relative(presentation: .named)))." } ?? "Up to date."
        return pair.reachable ? "Open on the watch now. " + when : when
    }

    private func menuRow(_ title: String, icon: String, tint: Color, busy: Bool = false) -> some View {
        HStack(spacing: 10) {
            BWIcon(systemName: icon, tint: tint, size: 30)
            Text(title).font(.bw(16))
            Spacer()
            if busy { ProgressView().tint(BW.ink) } else {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .heavy)).foregroundStyle(BW.faint)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 50)
    }

    /// A party card: the Pokémon, its name and level, and the need it's lowest on.
    private func card(_ s: PetState, slot: Int) -> some View {
        let on = slot == game.activeSlot
        let needs: [(String, UInt8)] = [("FOOD", s.fullness), ("JOY", s.joy), ("ENRG", s.energy), ("CLEAN", s.hygiene)]
        let low = needs.min { $0.1 < $1.1 } ?? ("FOOD", 100)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(.white.opacity(on ? 0.16 : 0.08))
                    if s.isEgg {
                        EggShape(cracks: Int(s.eggCracks), rarity: Int(s.eggRarity), t: 0).padding(8)
                    } else if let t = sprites.thumbnail(Int(s.species), shiny: s.shiny) {
                        Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit().padding(3)
                    }
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text(game.name(of: s)).font(.bw(15)).lineLimit(1).minimumScaleFactor(0.7)
                        if s.shiny && !s.isEgg { Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(.yellow) }
                    }
                    if s.isEgg {
                        Text("Egg").font(.bw(12, .semibold))
                    } else {
                        BWTag(text: "Lv\(s.level)")
                    }
                }
                .bwText(.dark)
                Spacer(minLength: 0)
            }
            if !s.isEgg {
                BWBar(label: low.0, value: Double(low.1) / 100)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .bwPanel(.dark, selected: on, tint: on ? BW.cursor : nil)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
