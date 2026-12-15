import SwiftUI

/// The main screen: your team side by side. Swipe left and right to move between
/// pets (the one you stop on is the one you look after); past the last one is
/// the team card (new egg, sync with PC). Each page shows the habitat, the
/// creature, its needs and the decisions the game asks you to make. Tap the pet
/// to pet it (or to crack the egg); hold it to release it.
struct HomeView: View {
    @EnvironmentObject var game: GameStore
    @ObservedObject private var wardrobe = Wardrobe.shared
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
        .sheet(item: $dialog) { d in DecisionSheet(kind: d) }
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
            Caption("Goodbye, \(name)! Thank you ♥")
        } else if s.ceremony == UInt8(TP_CER_RUNAWAY) {
            Caption("\(name) ran away…")
        } else if s.ceremony == UInt8(TP_CER_RELEASE) {
            Caption("\(name) went back to the wild")
        } else if s.showMilestone {
            Caption("🔥 \(s.milestone)-day streak!")
        } else if s.showMedal {
            Caption("🏅 New medal!")
        } else if s.isEgg {
            Caption(s.eggCracks == 0 ? "Tap the egg" : "It's moving!")
        }
    }

    private func nameplate(_ s: PetState) -> some View {
        HStack(spacing: 4) {
            if s.shiny && !s.isEgg { Image(systemName: "sparkles").foregroundStyle(.yellow) }
            if s.sleeping && !s.isEgg { Image(systemName: "moon.zzz.fill").foregroundStyle(Color(hex: 0xA9B8FF)) }
            Text(game.name(of: s)).fontWeight(.semibold)
            if !s.isEgg { Text("Lv \(s.level)").foregroundStyle(.secondary) }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(.black.opacity(0.35), in: Capsule())
        .foregroundStyle(.white)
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

private struct Caption: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct PromptButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage).font(.system(size: 13, weight: .semibold))
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
        .controlSize(.mini)
    }
}

/// The four needs as small bars under the clock.
struct NeedsStrip: View {
    let state: PetState
    var body: some View {
        HStack(spacing: 5) {
            need("fork.knife", state.fullness)
            need("face.smiling", state.joy)
            need("bolt.fill", state.energy)
            need("bubbles.and.sparkles", state.hygiene)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.3), in: Capsule())
    }

    private func need(_ icon: String, _ v: UInt8) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 8)).foregroundStyle(.white)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track).frame(width: 18, height: 4)
                Capsule().fill(Palette.bar(Int(v))).frame(width: max(2, 18 * CGFloat(v) / 100), height: 4)
            }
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
            VStack(spacing: 8) {
                Text(title).font(.headline).multilineTextAlignment(.center)
                Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(yes, role: kind == .release ? .destructive : nil) {
                    switch kind {
                    case .evolve: game.evolve()
                    case .farewell: game.farewell()
                    case .runaway: game.runaway()
                    case .release: game.release()
                    }
                    dismiss()
                }
                .tint(kind == .evolve ? Color(hex: 0xE2B33C) : nil)
                Button(no) {
                    switch kind {
                    case .evolve: game.declineEvolve()
                    case .farewell: game.declineFarewell()
                    default: break
                    }
                    dismiss()
                }
            }
        }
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
        case .farewell: "\(name) has lived a full life with you. Saying goodbye blesses your next egg."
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
                    .fill(.white.opacity(i == current ? 1 : 0.4))
                    .frame(width: 5, height: 5)
            }
            Image(systemName: "plus")
                .font(.system(size: 6, weight: .heavy))
                .foregroundStyle(.white.opacity(current == count ? 1 : 0.4))
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(.black.opacity(0.3), in: Capsule())
        .allowsHitTesting(false)
    }
}
