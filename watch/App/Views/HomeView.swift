import SwiftUI

/// The main screen: your team side by side. Swipe left and right to move between
/// pets (the one you stop on is the one you look after); past the last one is
/// the team card (new egg, sync with PC). Each page shows the habitat, the
/// creature, its needs and the decisions the game asks you to make. Tap the pet
/// to pet it (or to crack the egg); hold it to release it.
struct HomeView: View {
    @EnvironmentObject var game: GameStore
    @ObservedObject private var wardrobe = Wardrobe.shared
    @ObservedObject private var walk = Walk.shared
    @State private var dialog: Dialog?
    @State private var page: Int?

    enum Dialog: Identifiable {
        case evolve, farewell, runaway, release
        var id: Self { self }
    }

    var body: some View {
        GeometryReader { geo in
            let inset = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + inset.leading + inset.trailing,
                              height: geo.size.height + inset.top + inset.bottom)
            // a paged TabView, not a ScrollView: a horizontal ScrollView takes the
            // Digital Crown (which should page down to Care) and restarts at its
            // first page whenever Home comes back on screen
            TabView(selection: Binding(get: { page ?? game.activeSlot }, set: { page = $0 })) {
                ForEach(0...game.team.count, id: \.self) { i in
                    Group {
                        if i < game.team.count {
                            petPage(i, inset: inset)
                        } else {
                            TeamCard(inset: inset)
                        }
                    }
                    .frame(width: full.width, height: full.height)
                    .clipped()
                    .ignoresSafeArea()
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                PageDots(count: game.team.count, current: page ?? game.activeSlot)
                    .offset(y: inset.bottom > 4 ? inset.bottom / 2 : 0)
            }
            #if DEBUG
            .overlay(alignment: .topTrailing) {
                Text("page \(page.map(String.init) ?? "nil")")  // UI tests
                    .font(.system(size: 1)).opacity(0.01)
                    .accessibilityIdentifier("debugPage")
            }
            #endif
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $dialog) { d in DecisionSheet(kind: d).crtScreen() }
        .onAppear {
            page = game.activeSlot
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-teamcard") { page = game.team.count }  // screenshots
            #endif
        }
        .onChange(of: page) { _, p in
            // the page you stop on becomes the pet you look after
            if let p, p < game.team.count, p != game.activeSlot { game.select(slot: p) }
            if p == game.team.count { game.teamCardShown() }  // where PC transfers show up
        }
        .onChange(of: game.activeSlot) { _, a in
            if page != a { withAnimation { page = a } }  // a new egg, an arrival, a pet sent away
        }
        .onChange(of: game.team.count) { old, new in
            // first load: the pet you had; a new egg or an arrival from the PC: show it;
            // a pet sent away: the one you're on now
            if old == 0 { page = game.activeSlot; return }
            withAnimation { page = new > old ? new - 1 : game.activeSlot }
        }
    }

    private func petPage(_ i: Int, inset: EdgeInsets) -> some View {
        let active = i == game.activeSlot
        let s = active || !game.team.indices.contains(i) ? game.state : game.team[i]
        return TimelineView(.periodic(from: .now, by: 60)) { tl in
            ZStack {
                SceneBackground(biome: s.isEgg ? 0 : Dex.biome(Int(s.species)), date: tl.date, lightsOff: s.sleeping)
                PetStage(state: s, outfit: game.outfit(slot: i))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard active else { return }
                        s.isEgg ? game.eggTap() : game.caress()
                    }
                    .onLongPressGesture(minimumDuration: 1.2) {
                        if active && game.canCare && !s.visitor { dialog = .release }
                    }
                VStack(spacing: 4) {
                    if !s.isEgg { NeedsStrip(state: s) }
                    if active { banner(s) }
                    Spacer()
                    if active && (s.wantEvolve || s.wantFarewell || s.canRunaway) {
                        prompts(s)  // in place of the nameplate: both would cover the pet
                    } else {
                        nameplate(s)
                    }
                }
                .padding(.top, inset.top)
                .padding(.bottom, inset.bottom + 9)  // room for the page dots
                .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private func banner(_ s: PetState) -> some View {
        let name = game.displayName
        if s.evolving {
            let done = s.evolveT > 0.88
            Caption(done ? "\(name) became \(Dex.name(Int(s.species)))!" : "What? \(Dex.name(Int(s.prevSpecies))) is evolving!")
        } else if s.ceremony == UInt8(TP_CER_FAREWELL) {
            Caption("Goodbye, \(name)! See you in the PC ♥")
        } else if s.ceremony == UInt8(TP_CER_RUNAWAY) {
            Caption("\(name) ran away…")
        } else if s.ceremony == UInt8(TP_CER_RELEASE) {
            Caption("\(name) went back to the wild")
        } else if s.showMilestone {
            Caption("🔥 \(s.milestone)-day streak!")
        } else if s.showMedal {
            Caption("🏅 New medal!")
        } else if let g = walk.lastGift {
            Caption("👟 Your steps: +\(g.xp) XP" + (g.berries > 0 ? ", found \(g.berries) 🫐" : ""))
                .task(id: g) {
                    try? await Task.sleep(for: .seconds(5))
                    walk.dismissGift()
                }
        } else if s.isEgg {
            Caption(s.eggCracks == 0 ? "Tap the egg" : "It's moving!")
        }
    }

    /// Its name and level, like a battle's name box.
    private func nameplate(_ s: PetState) -> some View {
        HStack(spacing: 4) {
            if s.shiny && !s.isEgg { Image(systemName: "sparkles").foregroundStyle(.yellow) }
            if s.sleeping && !s.isEgg { Image(systemName: "moon.zzz.fill").foregroundStyle(Color(hex: 0xA9B8FF)) }
            Text(game.name(of: s)).font(.bw(BW.compact ? 13 : 16)).bwText(.dark)
            if !s.isEgg { BWTag(text: "Lv\(s.level)") }
        }
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, BW.compact ? 3 : 5)
        .bwPanel(.dark, radius: BW.compact ? 8 : 10)
    }

    @ViewBuilder
    private func prompts(_ s: PetState) -> some View {
        if s.wantEvolve {
            PromptButton(title: "Evolve?", systemImage: "sparkles", tint: Color(hex: 0xE2B33C)) { dialog = .evolve }
        } else if s.wantFarewell {
            PromptButton(title: "Farewell…", systemImage: "heart.fill", tint: Color(hex: 0xF0507A)) { dialog = .farewell }
        } else if s.canRunaway {
            PromptButton(title: "It wants to leave", systemImage: "cloud.rain.fill", tint: .gray) { dialog = .runaway }
        }
    }
}

/// What's happening, in the games' white text box.
private struct Caption: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text)
            .font(.bw(BW.compact ? 13 : 16, .semibold))
            .multilineTextAlignment(.center)
            .bwText()
            .padding(.horizontal, 10)
            .padding(.vertical, BW.compact ? 4 : 7)
            .bwPanel(.light, radius: BW.compact ? 9 : 12)
    }
}

private struct PromptButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                BWIcon(systemName: systemImage, tint: tint, size: BW.compact ? 20 : 26)
                Text(title).font(.bw(BW.compact ? 13 : 16))
            }
            .padding(.leading, 4).padding(.trailing, 10)
            .padding(.vertical, 3)
        }
        .buttonStyle(BWButtonStyle(radius: BW.compact ? 14 : 18))
    }
}

/// The four needs as small HP-style bars under the clock.
struct NeedsStrip: View {
    let state: PetState
    var body: some View {
        HStack(spacing: BW.compact ? 5 : 10) {
            need("fork.knife", state.fullness)
            need("face.smiling", state.joy)
            need("bolt.fill", state.energy)
            need("bubbles.and.sparkles", state.hygiene)
        }
        .padding(.horizontal, BW.compact ? 7 : 10)
        .padding(.vertical, BW.compact ? 3 : 5)
        .bwPanel(.dark, radius: BW.compact ? 8 : 10)
    }

    private func need(_ icon: String, _ v: UInt8) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: BW.compact ? 8 : 10, weight: .bold)).bwText(.dark)
            BWBar(value: Double(v) / 100, height: BW.compact ? 3 : 5).frame(width: BW.compact ? 19 : 34)
        }
    }
}

/// The board's decision dialogs: nothing life-changing happens on its own.
struct DecisionSheet: View {
    let kind: HomeView.Dialog
    @EnvironmentObject var game: GameStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: BW.compact ? 8 : 12) {
                BWMessage(text: title + "\n" + message, more: false)
                Button {
                    switch kind {
                    case .evolve: game.evolve()
                    case .farewell: game.farewell()
                    case .runaway: game.runaway()
                    case .release: game.release()
                    }
                    dismiss()
                } label: {
                    choice(yes, icon: kind == .evolve ? "sparkles" : kind == .release ? "leaf.fill" : "checkmark",
                           tint: kind == .evolve ? BW.gold : kind == .release ? BW.red : BW.blue)
                }
                .buttonStyle(BWButtonStyle())
                Button {
                    switch kind {
                    case .evolve: game.declineEvolve()
                    case .farewell: game.declineFarewell()
                    default: break
                    }
                    dismiss()
                } label: {
                    choice(no, icon: "xmark", tint: Color(hex: 0x7A7F90))
                }
                .buttonStyle(BWButtonStyle())
            }
            .padding(BW.compact ? 2 : 18)
        }
        .background(BWBackground())
    }

    private func choice(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            BWIcon(systemName: icon, tint: tint, size: BW.compact ? 22 : 28)
            Text(title).font(.bw(BW.compact ? 14 : 17))
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: BW.compact ? 38 : 48)
    }

    private var name: String { game.displayName }
    private var title: String {
        switch kind {
        case .evolve: "\(name) is ready to evolve!"
        case .farewell: "Time to say goodbye?"
        case .runaway: "\(name) wants to leave…"
        case .release: "Release \(name)?"
        }
    }
    private var message: String {
        switch kind {
        case .evolve: "Watch it transform, or keep its form for now (it asks again next level)."
        case .farewell: "\(name) has lived a full life with you. It goes to a PC box in your game, and your next egg is blessed."
        case .runaway: "You left it without care for an hour. Letting it go makes your next egg a common one. Any care makes it stay."
        case .release: "It goes back to the wild and a new egg appears."
        }
    }
    private var yes: String {
        switch kind {
        case .evolve: "Evolve!"
        case .farewell: "Say goodbye"
        case .runaway: "Let it go"
        case .release: "Release"
        }
    }
    private var no: String {
        switch kind {
        case .evolve: "Keep form"
        case .farewell: "Stay together"
        case .runaway, .release: "Not now"
        }
    }
}

/// Where you are in the team: a dot per pet, then a plus for the team card.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(i == current ? BW.cursor : .white.opacity(0.55))
                    .overlay(Circle().strokeBorder(BW.rim, lineWidth: 1))
                    .frame(width: 6, height: 6)
            }
            Image(systemName: "plus")
                .font(.system(size: 6, weight: .heavy))
                .foregroundStyle(current == count ? BW.cursor : .white.opacity(0.55))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(BW.slate2.opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(BW.rim, lineWidth: 1))
        .allowsHitTesting(false)
    }
}
