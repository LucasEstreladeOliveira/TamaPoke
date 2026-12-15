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
                .environmentObject(game)
                .environmentObject(sprites)
                .environmentObject(pair)
                .preferredColorScheme(.dark)
                .onAppear {
                    #if DEBUG
                    // screenshots in the simulator, which has no watch
                    if ProcessInfo.processInfo.arguments.contains("-standalone") { pair.startWithoutWatch() }
                    #endif
                    pair.start()
                    if pair.seeded { game.start() }
                }
                .onChange(of: pair.seeded) { _, seeded in if seeded { game.start() } }
        }
        .onChange(of: phase) { _, p in game.setActive(p == .active) }
    }
}

enum PhoneTab: String, Hashable { case home, park, dress, dex, team }

struct PhoneRoot: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var pair: PairSync
    @State private var tab: PhoneTab = PhoneRoot.initialTab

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
            TabView(selection: $tab) {
                PhoneHome()
                    .tabItem { Label("Home", systemImage: "house.fill") }
                    .tag(PhoneTab.home)
                ParkView()
                    .tabItem { Label("Park", systemImage: "tree.fill") }
                    .tag(PhoneTab.park)
                DressUpView()
                    .tabItem { Label("Dress Up", systemImage: "tshirt.fill") }
                    .tag(PhoneTab.dress)
                NavigationStack { DexView() }
                    .tabItem { Label("Pokédex", systemImage: "book.closed.fill") }
                    .tag(PhoneTab.dex)
                NavigationStack { PhoneTeam() }
                    .tabItem { Label("Team", systemImage: "person.3.fill") }
                    .tag(PhoneTab.team)
            }
            .tint(Color(hex: 0xF0507A))
            .fullScreenCover(isPresented: .constant(game.state.awaitingStarter)) {
                StarterView()
            }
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
            Image(systemName: "applewatch.radiowaves.left.and.right")
                .font(.system(size: 64))
                .foregroundStyle(Color(hex: 0xF0507A))
                .symbolEffect(.pulse)
            Text("Bring your team over")
                .font(.title2.bold())
            Text(pair.counterpartInstalled
                 ? "Open TamaPoke on your Apple Watch. Your Pokémon come over to the iPhone, and from then on both play the same game."
                 : "Install TamaPoke on your Apple Watch (from the Watch app on this iPhone), then open it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            ProgressView()
            Spacer()
            Button("Start a new game on this iPhone") { confirmNew = true }
                .font(.footnote)
                .padding(.bottom, 24)
        }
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
            VStack(spacing: 12) {
                HomeView()
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(.white.opacity(0.1)))
                    .padding(.horizontal, 12)
                CareView(tab: .constant(.home))
                    .frame(height: 176)
                    .padding(.horizontal, 12)
            }
            .padding(.top, 4)
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}
