import SwiftUI

/// TamaPoke on the iPhone: the same game as the watch (one game between them,
/// PairSync), with room for it, and the dressing room.
@main
struct TamaPokePhoneApp: App {
    @StateObject private var game = GameStore.shared
    @StateObject private var sprites = SpriteLibrary.shared
    @StateObject private var pair = PairSync.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            PhoneRoot()
                .crtScreen()
                .environmentObject(game)
                .environmentObject(sprites)
                .environmentObject(pair)
                .preferredColorScheme(.dark)
                .onAppear {
                    #if DEBUG
                    // screenshots in the simulator, which has no watch
                    if ProcessInfo.processInfo.arguments.contains("-standalone") { pair.startWithoutWatch() }
                    if ProcessInfo.processInfo.arguments.contains("-live") {   // the Lock Screen activity, in the simulator
                        Task { try? await Task.sleep(for: .seconds(3)); PetActivityController.shared.setEnabled(true) }
                    }
                    #endif
                    pair.start()
                    if pair.seeded { game.start() }
                }
                .onChange(of: pair.seeded) { _, seeded in if seeded { game.start() } }
        }
        .onChange(of: phase) { _, p in game.setActive(p == .active) }
    }
}

enum PhoneTab: String, Hashable, CaseIterable {
    case home, park, dress, dex, team

    var title: String {
        switch self {
        case .home: "Home"
        case .park: "Park"
        case .dress: "Dress Up"
        case .dex: "Pokédex"
        case .team: "Team"
        }
    }
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .park: "tree.fill"
        case .dress: "tshirt.fill"
        case .dex: "book.closed.fill"
        case .team: "person.3.fill"
        }
    }
}

struct PhoneRoot: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var pair: PairSync
    @State private var tab: PhoneTab = PhoneRoot.initialTab
    #if DEBUG
    @State private var debugFeed = ProcessInfo.processInfo.arguments.contains("-feed")
    #endif

    /// Debug builds accept `-tab park|dress|dex|team` (screenshots).
    private static var initialTab: PhoneTab {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-tab"), i + 1 < args.count, let t = PhoneTab(rawValue: args[i + 1]) { return t }
        #endif
        return .home
    }

    var body: some View {
        if !pair.seeded {
            WaitingForWatch()
        } else {
            // one page at a time over the games' menu bar (a page you leave stops,
            // so the Park and the home scene don't run unseen)
            VStack(spacing: 0) {
                Group {
                    switch tab {
                    case .home: PhoneHome()
                    case .park: ParkView()
                    case .dress: DressUpView()
                    case .dex: NavigationStack { DexView() }
                    case .team: NavigationStack { PhoneTeam() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if DEBUG
                .fullScreenCover(isPresented: $debugFeed) { FeedView().closeButton().crtScreen() }  // -feed: screenshots
                #endif
                MenuBar(tab: $tab)
            }
            .ignoresSafeArea(.keyboard)
            .tint(BW.cursor)
            .fullScreenCover(isPresented: .constant(game.state.awaitingStarter)) {
                StarterView().crtScreen()  // a cover shows above the root's own overlay
            }
        }
    }
}

/// The menu along the bottom: a dark band of buttons, the page you're on in a
/// light window with the orange-red frame.
struct MenuBar: View {
    @Binding var tab: PhoneTab

    var body: some View {
        HStack(spacing: 6) {
            ForEach(PhoneTab.allCases, id: \.self) { t in
                let on = t == tab
                Button {
                    if !on { Haptics.play(1) }
                    tab = t
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: t.icon).font(.system(size: 18, weight: .bold))
                        Text(t.title).font(.bw(10, .heavy)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .bwText(on ? .light : .dark)
                    .background {
                        if on { Color.clear.bwPanel(.light, selected: true, radius: 10) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background {
            LinearGradient(colors: [BW.slate, BW.night], startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .top) { Rectangle().fill(BW.rim).frame(height: 2) }
                .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1).offset(y: 2) }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// Until the watch's game arrives: a new phone must not start a game of its own
/// (it would replace the one on the watch).
struct WaitingForWatch: View {
    @EnvironmentObject var pair: PairSync
    @State private var confirmNew = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            BWIcon(systemName: "applewatch.radiowaves.left.and.right", tint: BW.blue, size: 96)
                .symbolEffect(.pulse)
            BWBand(title: "Bring your team over", icon: "arrow.left.arrow.right")
                .padding(.horizontal, 24)
            BWMessage(text: pair.counterpartInstalled
                      ? "Open TamaPoke on your Apple Watch. Your Pokémon come over to the iPhone, and from then on both play the same game."
                      : "Install TamaPoke on your Apple Watch (from the Watch app on this iPhone), then open it.",
                      more: true)
                .padding(.horizontal, 24)
            ProgressView().tint(.white)
            Spacer()
            Button("Start a new game on this iPhone") { confirmNew = true }
                .font(.bw(14, .semibold))
                .foregroundStyle(BW.faint)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity)
        .background(BWBackground())
        .confirmationDialog("Start a new game here?", isPresented: $confirmNew, titleVisibility: .visible) {
            Button("Start a new game", role: .destructive) { pair.startWithoutWatch() }
        } message: {
            Text("Only if you don't play TamaPoke on a watch: when a watch's game arrives later, the newer of the two is kept.")
        }
        .onAppear { pair.requestGame() }
    }
}

/// Home: the team's scene (swipe between pets, as on the watch) and the care
/// buttons under it.
struct PhoneHome: View {
    @EnvironmentObject var game: GameStore

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                // the scene in a dark frame, like a screen
                HomeView()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(5)
                    .bwPanel(.dark, radius: 22)
                    .padding(.horizontal, 12)
                CareView(tab: .constant(.home))
                    .scrollDisabled(true)
                    .frame(height: 228)
                    .padding(.horizontal, 12)
            }
            .padding(.top, 4)
            .background(BWBackground())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}
