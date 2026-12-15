import SwiftUI

/// The board's care buttons: berries, candy, play (fetch, FetchView), training (a wild
/// battle, BattleView), the bath (scrubbing, BathView), the light and petting (PettingView).
struct CareView: View {
    @EnvironmentObject var game: GameStore
    @Binding var tab: AppTab
    @State private var showFood = false
    @State private var game_: MiniGame?

    enum MiniGame: Identifiable { case ball, bag, pet, bath; var id: Self { self } }

    #if os(iOS)
    private static let columns = 3
    #else
    private static let columns = 2
    #endif

    var body: some View {
        let s = game.state
        let awake = game.canCare
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: Self.columns), spacing: 8) {
                CareButton(title: "Food", icon: "fork.knife", tint: Palette.bad, enabled: awake) { showFood = true }
                CareButton(title: "Play", icon: "circle.circle.fill", tint: Color(hex: 0x4F93C4),
                           enabled: awake && s.energy >= 10) { game_ = .ball }
                CareButton(title: "Train", icon: "figure.boxing", tint: Color(hex: 0xA5552D),
                           enabled: awake && s.energy >= 10) { game_ = .bag }
                CareButton(title: "Bath", icon: "shower.fill", tint: Color(hex: 0x4FB4C4),
                           enabled: s.ceremony == 0 && !s.isEgg) {
                    game_ = .bath
                }
                CareButton(title: s.sleeping ? "Wake up" : "Sleep", icon: s.sleeping ? "sun.max.fill" : "moon.zzz.fill",
                           tint: Color(hex: 0x6A5A9E), enabled: s.ceremony == 0 && !s.isEgg) {
                    game.toggleSleep()
                    tab = .home
                }
                CareButton(title: "Pet", icon: "hand.wave.fill", tint: Color(hex: 0xF0507A), enabled: awake) {
                    game_ = .pet
                }
            }
            if s.isEgg {
                Text("Hatch the egg first.").font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            } else if s.sleeping {
                Text("\(game.displayName) is asleep.").font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            }
        }
        .navigationTitle("Care")
        .sheet(isPresented: $showFood) { FoodPicker { tab = .home } }
        .fullScreenCover(item: $game_) { g in
            Group {
                switch g {
                case .ball: FetchView()
                case .bag: BattleView()
                case .pet: PettingView()
                case .bath: BathView()
                }
            }
            .closeButton()
        }
    }
}

private struct CareButton: View {
    let title: String
    let icon: String
    let tint: Color
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button {
            if enabled { action() } else { Haptics.play(7) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 58)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .opacity(enabled ? 1 : 0.4)
    }
}

/// Three berries (each species secretly loves one) and candy (fattening).
struct FoodPicker: View {
    @EnvironmentObject var game: GameStore
    @Environment(\.dismiss) private var dismiss
    let done: () -> Void

    var body: some View {
        let s = game.state
        ScrollView {
            VStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    Button {
                        game.feedBerry(i)
                        dismiss()
                        done()
                    } label: {
                        HStack {
                            Circle().fill(Palette.berries[i]).frame(width: 16, height: 16)
                            Text(Palette.berryNames[i])
                            Spacer()
                            if s.berryKnown && Int(s.favoriteBerry) == i {
                                Image(systemName: "heart.fill").foregroundStyle(Color(hex: 0xF0507A))
                            }
                        }
                    }
                }
                Button {
                    game.feedCandy()
                    dismiss()
                    done()
                } label: {
                    HStack {
                        Text("🍬")
                        Text("Candy")
                        Spacer()
                        Text("+joy +weight").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Food")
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
