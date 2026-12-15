import SwiftUI

/// The board's care buttons: berries, candy, the ball game, the training bag,
/// the bath and the light.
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
            case .bag: BagGame()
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

/// Training bag: hit it as many times as you can in 10 s. Trains STRENGTH
/// (Pet::trainStrength: ~4 hits = 1 point, at most +18 a session).
struct BagGame: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var hits = 0
    @State private var start: Date?
    @State private var swing = 0.0
    @State private var gain: Int?

    private let length = 10.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: gain != nil)) { tl in
            let left = start.map { length - tl.date.timeIntervalSince($0) } ?? length
            ZStack {
                if let gain {
                    ResultCard(title: "\(hits) hits", detail: gain > 0 ? "STRENGTH +\(gain)" : "STRENGTH is maxed out") { dismiss() }
                } else {
                    VStack(spacing: 4) {
                        HStack {
                            Text("\(hits)").font(.title3.bold())
                            Spacer()
                            Text(start == nil ? "Tap to start" : "\(max(0, Int(left.rounded(.up))))s")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        HStack(alignment: .bottom) {
                            attacker(t: tl.date.timeIntervalSinceReferenceDate)
                            Spacer()
                            bag
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                    .onTapGesture { hit() }
                }
            }
            .onChange(of: left <= 0) { _, over in if over { finish() } }
        }
    }

    private var bag: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.gray).frame(width: 2, height: 16)
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(hex: 0xA5552D))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: 0x5A2E18), lineWidth: 2))
                .frame(width: 40, height: 78)
        }
        .rotationEffect(.degrees(swing), anchor: .top)
        .animation(.spring(response: 0.25, dampingFraction: 0.35), value: swing)
        .padding(.trailing, 14)
    }

    @ViewBuilder
    private func attacker(t: Double) -> some View {
        let s = game.state
        if let set = sprites.sprite(Int(s.species), shiny: s.shiny), let idle = set.animation(.idle) {
            let anim = set.animation(swing != 0 ? .attack : .idle) ?? idle
            let k = min(2.5, PetStage.scale(for: idle, stageHeight: 150))
            Image(decorative: anim.frame(at: t), scale: 1)
                .resizable().interpolation(.none)
                .frame(width: anim.size.width * k, height: anim.size.height * k)
                .scaleEffect(x: -1)  // the sheet's down-facing row, turned toward the bag
                .frame(width: 70, height: 90, alignment: .bottom)
        }
    }

    private func hit() {
        if start == nil { start = Date() }
        hits += 1
        swing = swing > 0 ? -14 : 14
        Haptics.play(2)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { swing = 0 }
    }

    private func finish() {
        guard gain == nil, start != nil else { return }
        gain = game.trainStrength(hits)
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
