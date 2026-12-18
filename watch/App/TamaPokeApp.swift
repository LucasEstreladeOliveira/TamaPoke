import SwiftUI

/// The watch's vertical pages (the iPhone has its own tabs, Phone/PhoneApp.swift).
enum AppTab: String, Hashable { case home, care, status, dex }

#if os(watchOS)

@main
struct TamaPokeApp: App {
    @StateObject private var game = GameStore.shared
    @StateObject private var sprites = SpriteLibrary.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .crtScreen()
                .environmentObject(game)
                .environmentObject(sprites)
                .onAppear { game.start() }
        }
        .onChange(of: phase) { _, p in game.setActive(p == .active) }
    }
}

/// Vertical pages, swiped with the Digital Crown: home (swipe sideways for the
/// rest of the team), care, status, Pokedex.
struct RootView: View {
    @EnvironmentObject var game: GameStore
    @State private var tab: Tab = RootView.initialTab

    typealias Tab = AppTab

    /// Debug builds accept `-tab care|status|dex` (screenshots from the simulator).
    private static var initialTab: Tab {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-tab"), i + 1 < args.count, let t = Tab(rawValue: args[i + 1]) { return t }
        #endif
        return .home
    }

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-widgets") {
            ComplicationGallery()  // screenshots of the complication
        } else if ProcessInfo.processInfo.arguments.contains("-battle") {
            BattleView()  // screenshots of the battle
        } else if ProcessInfo.processInfo.arguments.contains("-fetch") {
            FetchView()  // screenshots of the fetch game
        } else if ProcessInfo.processInfo.arguments.contains("-petting") {
            PettingView()  // screenshots and UI tests of petting
        } else if ProcessInfo.processInfo.arguments.contains("-park") {
            ParkView()  // screenshots of the park
        } else if ProcessInfo.processInfo.arguments.contains("-feed") {
            FeedView()  // screenshots of feeding
        } else if ProcessInfo.processInfo.arguments.contains("-bath") {
            BathView()  // screenshots and UI tests of the bath
        } else if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-dexdetail"),
                  i + 1 < ProcessInfo.processInfo.arguments.count, let d = Int(ProcessInfo.processInfo.arguments[i + 1]) {
            NavigationStack { DexDetail(dex: d) }  // screenshots of a Pokédex entry
        } else {
            pages
        }
        #else
        pages
        #endif
    }

    private var pages: some View {
        NavigationStack {
            TabView(selection: $tab) {
                HomeView().tag(Tab.home)
                CareView(tab: $tab).tag(Tab.care)
                StatusView().tag(Tab.status)
                DexView().tag(Tab.dex)
            }
            .tabViewStyle(.verticalPage)
        }
        .fullScreenCover(isPresented: .constant(game.state.awaitingStarter)) {
            StarterView().crtScreen()  // a cover shows above the root's own overlay
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            // UI tests read which pet is selected from here
            Text("slot \(game.activeSlot) tab \(tab.rawValue)")
                .font(.system(size: 1)).opacity(0.01)
                .accessibilityIdentifier("debugState")
        }
        #endif
    }
}

#if DEBUG
import WidgetKit

/// Debug only (`-widgets`): the complication in every face slot, from the
/// same files the widget extension reads.
struct ComplicationGallery: View {
    @EnvironmentObject var game: GameStore

    var body: some View {
        let d = ComplicationStore.load()
        let img = d.flatMap { ComplicationStore.image(asleep: $0.sleeping && !$0.isEgg) }
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ComplicationView(family: .accessoryCircular, data: d, image: img)
                        .frame(width: 50, height: 50).background(Circle().fill(.white.opacity(0.12)))
                    ComplicationView(family: .accessoryCorner, data: d, image: img)
                        .frame(width: 32, height: 32)
                }
                ComplicationView(family: .accessoryRectangular, data: d, image: img)
                    .frame(width: 180, height: 56)
                    .padding(6).background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.12)))
                ComplicationView(family: .accessoryInline, data: d, image: img).font(.footnote)
                Text(ComplicationStore.folder == nil ? "No App Group" : "images: \(d?.images ?? "-")")
                    .font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .onAppear { game.start() }
    }
}
#endif

#endif
