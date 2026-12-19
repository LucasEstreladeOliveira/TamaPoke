import SwiftUI

/// The board's care buttons: food (berries and candy, FeedView), play (fetch, FetchView), training (a wild
/// battle, BattleView), the bath (scrubbing, BathView), the light and petting (PettingView).
struct CareView: View {
    @EnvironmentObject var game: GameStore
    @Binding var tab: AppTab
    @State private var game_: MiniGame?

    enum MiniGame: Identifiable { case food, ball, bag, pet, bath; var id: Self { self } }

    #if os(iOS)
    private static let columns = 3
    #else
    private static let columns = 2
    #endif

    var body: some View {
        let s = game.state
        let awake = game.canCare
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: BW.compact ? 6 : 10), count: Self.columns),
                      spacing: BW.compact ? 6 : 10) {
                CareButton(title: "Food", note: "Berries, candy", icon: "fork.knife", tint: Palette.bad, enabled: awake) {
                    game_ = .food
                }
                CareButton(title: "Play", note: "Fetch", icon: "circle.circle.fill", tint: BW.blue,
                           enabled: awake && s.energy >= 10) { game_ = .ball }
                CareButton(title: "Train", note: "Wild battle", icon: "figure.boxing", tint: Color(hex: 0xB0602D),
                           enabled: awake && s.energy >= 10) { game_ = .bag }
                CareButton(title: "Bath", note: "Scrub it clean", icon: "shower.fill", tint: Color(hex: 0x3FAFC0),
                           enabled: s.ceremony == 0 && !s.isEgg) {
                    game_ = .bath
                }
                CareButton(title: s.sleeping ? "Wake up" : "Sleep", note: s.sleeping ? "Lights on" : "Lights off",
                           icon: s.sleeping ? "sun.max.fill" : "moon.zzz.fill",
                           tint: Color(hex: 0x6A5AAE), enabled: s.ceremony == 0 && !s.isEgg) {
                    game.toggleSleep()
                    tab = .home
                }
                CareButton(title: "Pet", note: "Show it love", icon: "hand.wave.fill", tint: BW.pink, enabled: awake) {
                    game_ = .pet
                }
            }
            .padding(.horizontal, BW.compact ? 2 : 0)
            .padding(.vertical, 4)
            if s.isEgg {
                BWMessage(text: "Hatch the egg first.").padding(.top, 6)
            } else if s.sleeping {
                BWMessage(text: "\(game.displayName) is asleep.").padding(.top, 6)
            }
        }
        #if os(watchOS)
        .background(BWBackground())
        #endif
        .bwTitle("Care")
        .fullScreenCover(item: $game_) { g in
            Group {
                switch g {
                case .food: FeedView()
                case .ball: FetchView()
                case .bag: BattleView()
                case .pet: PettingView()
                case .bath: BathView()
                }
            }
            .closeButton()
            .crtScreen()   // a cover shows above the root's own scanlines
        }
    }
}

/// A menu button: its icon in a coloured disc, the name, and (on the iPhone)
/// what it does.
private struct CareButton: View {
    let title: String
    var note: String? = nil
    let icon: String
    let tint: Color
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button {
            if enabled { action() } else { Haptics.play(7) }
        } label: {
            VStack(spacing: BW.compact ? 3 : 5) {
                BWIcon(systemName: icon, tint: tint)
                Text(title).font(.bw(BW.compact ? 13 : 16)).lineLimit(1).minimumScaleFactor(0.7)
                if !BW.compact, let note {
                    Text(note).font(.bw(11, .medium)).foregroundStyle(BW.faint).shadow(radius: 0).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: BW.compact ? 62 : 104)
        }
        .buttonStyle(BWButtonStyle())
        .opacity(enabled ? 1 : 0.5)
        .accessibilityHint(enabled ? "" : "Not now")
    }
}

// MARK: - minigames

/// A Poké Ball, drawn (the fetch game's ball).
struct Ball: View {
    var body: some View {
        ZStack {
            Circle().fill(.white)
            Circle().trim(from: 0, to: 0.5).fill(Color(hex: 0xE8503A)).rotationEffect(.degrees(180))
            Rectangle().fill(Color(hex: 0x2A2A36)).frame(height: 3)
            Circle().fill(.white).frame(width: 11, height: 11).overlay(Circle().stroke(Color(hex: 0x2A2A36), lineWidth: 2))
            Circle().stroke(Color(hex: 0x2A2A36), lineWidth: 2)
        }
    }
}
