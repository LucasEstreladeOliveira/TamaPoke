import SwiftUI

/// The board's care buttons: berries, candy, the ball game, training (a wild
/// battle, BattleView), the bath and the light.
struct CareView: View {
    @EnvironmentObject var game: GameStore
    @Binding var tab: RootView.Tab
    @State private var showFood = false
    @State private var game_: MiniGame?

    enum MiniGame: Identifiable { case ball, bag; var id: Self { self } }

    var body: some View {
        let s = game.state
        let awake = game.canCare
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                CareButton(title: "Food", icon: "fork.knife", tint: Palette.bad, enabled: awake) { showFood = true }
                CareButton(title: "Play", icon: "circle.circle.fill", tint: Color(hex: 0x4F93C4),
                           enabled: awake && s.energy >= 10) { game_ = .ball }
                CareButton(title: "Train", icon: "figure.boxing", tint: Color(hex: 0xA5552D),
                           enabled: awake && s.energy >= 10) { game_ = .bag }
                CareButton(title: "Bath", icon: "shower.fill", tint: Color(hex: 0x4FB4C4),
                           enabled: s.ceremony == 0 && !s.isEgg) {
                    game.clean()
                    tab = .home
                }
                CareButton(title: s.sleeping ? "Wake up" : "Sleep", icon: s.sleeping ? "sun.max.fill" : "moon.zzz.fill",
                           tint: Color(hex: 0x6A5A9E), enabled: s.ceremony == 0 && !s.isEgg) {
                    game.toggleSleep()
                    tab = .home
                }
                CareButton(title: "Pet", icon: "hand.wave.fill", tint: Color(hex: 0xF0507A), enabled: awake) {
                    game.caress()
                    tab = .home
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
            switch g {
            case .ball: BallGame()
            case .bag: BattleView()
            }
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

/// Ball game: tap the ball before it vanishes; it gets quicker. Trains SPEED
/// (Pet::playResult, the board's minigame reward).
struct BallGame: View {
    @EnvironmentObject var game: GameStore
    @Environment(\.dismiss) private var dismiss
    @State private var score = 0
    @State private var start = Date()
    @State private var ballAt = CGPoint(x: 0.5, y: 0.5)
    @State private var ballSince = Date()
    @State private var finished = false

    private let length = 20.0
    private var life: Double { max(0.55, 1.4 - Double(score) * 0.05) }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: finished)) { tl in
                let now = tl.date
                let left = length - now.timeIntervalSince(start)
                let age = now.timeIntervalSince(ballSince)
                ZStack {
                    Color(rgb565: 0x10C5).opacity(0.6).ignoresSafeArea()
                    if finished {
                        ResultCard(title: "Score \(score)", detail: "SPEED trained · best \(max(Int(game.state.gameHi), score))") { dismiss() }
                    } else {
                        VStack {
                            HStack {
                                Text("\(score)").font(.title3.bold())
                                Spacer()
                                Text("\(max(0, Int(left.rounded(.up))))s").foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        Ball()
                            .frame(width: 38, height: 38)
                            .scaleEffect(max(0.35, 1 - age / life * 0.65))
                            .position(x: ballAt.x * geo.size.width, y: ballAt.y * geo.size.height)
                            .onTapGesture {
                                score += 1
                                Haptics.play(2)
                                respawn()
                            }
                    }
                }
                .onChange(of: left <= 0) { _, over in if over { finish() } }
                .onChange(of: age > life) { _, missed in if missed && !finished { respawn() } }
            }
        }
        .onAppear { start = Date(); respawn() }
    }

    private func respawn() {
        ballAt = CGPoint(x: .random(in: 0.18...0.82), y: .random(in: 0.3...0.82))
        ballSince = Date()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        game.playResult(score)
    }
}

private struct Ball: View {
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

private struct ResultCard: View {
    let title: String
    let detail: String
    let done: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.title2.bold())
            Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Done", action: done)
        }
        .padding()
    }
}
