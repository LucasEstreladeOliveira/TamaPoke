import SwiftUI

/// Pet: stroke your Pokémon with your finger. It wiggles under your hand and the
/// watch purrs (a soft tap every so often); each full stroke is one caress in
/// the game (Pet::caress: joy +5, bond +1) with a burst of hearts and a hop.
/// Five fill the hearts at the top, and it's overjoyed: the session ends there.
struct PettingView: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isLuminanceReduced) private var dimmed

    static let goal = 5
    static let strokeLength: CGFloat = 150   // points of stroking for one caress
    static let purrEvery: CGFloat = 45

    @State private var caresses = 0
    @State private var stroked: CGFloat = 0     // toward the next caress
    @State private var sincePurr: CGFloat = 0
    @State private var last: CGPoint?
    @State private var touchAt: CGPoint?
    @State private var touchedAt = Date.distantPast
    @State private var leanX: CGFloat = 0       // which way the hand is moving
    @State private var hopAt = Date.distantPast
    @State private var hearts: [Heart] = []
    @State private var doneAt: Date?

    struct Heart: Identifiable {
        let id = UUID()
        let at: Date
        let from: CGPoint
        let drift: CGFloat
        let size: CGFloat
        let rise: CGFloat
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: dimmed)) { tl in
                let now = tl.date
                let s = game.state
                ZStack {
                    SceneBackground(biome: Dex.biome(Int(s.species)), date: now, lightsOff: false, groundLine: 0.8)
                    if let set = sprites.sprite(Int(s.species), shiny: s.shiny), let idle = set.animation(.idle) {
                        creature(set, idle: idle, size: size, now: now)
                    } else {
                        ProgressView()
                    }
                    ForEach(hearts) { h in heart(h, now: now) }
                    hud(size: size, now: now)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in stroke(to: v.location, size: size) }
                    .onEnded { _ in last = nil })
            }
        }
        .ignoresSafeArea()
    }

    // MARK: the Pokémon

    /// Where it stands and how big: large, centred, feet on the ground line.
    private func layout(_ idle: SpriteAnimation, size: CGSize) -> (feet: CGPoint, k: CGFloat, body: CGRect) {
        let k = max(1, (PetStage.scale(for: idle, stageHeight: size.height) * 1.6 * 2).rounded() / 2)
        let feet = CGPoint(x: size.width / 2, y: size.height * 0.8)
        let h = CGFloat(max(8, idle.footRow - idle.topRow)) * k
        let w = max(h * 0.9, 50)
        // the area that counts as touching it, a little generous
        let body = CGRect(x: feet.x - w / 2 - 14, y: feet.y - h - 14, width: w + 28, height: h + 24)
        return (feet, k, body)
    }

    private func creature(_ set: SpriteSet, idle: SpriteAnimation, size: CGSize, now: Date) -> some View {
        let (feet, k, _) = layout(idle, size: size)
        let hop = now.timeIntervalSince(hopAt)
        let hopping = hop >= 0 && hop < 0.7
        let anim = hopping ? (set.animation(.hop) ?? idle) : idle
        let t = hopping ? hop : now.timeIntervalSinceReferenceDate
        // being stroked: a happy squish, leaning with the hand
        let touching = now.timeIntervalSince(touchedAt) < 0.15
        let wiggle = touching ? CGFloat(abs(sin(now.timeIntervalSinceReferenceDate * 14))) : 0
        let jump = hopping && set.animation(.hop) == nil ? CGFloat(sin(hop / 0.7 * .pi)) * 14 : 0
        let centreY = feet.y - (CGFloat(idle.footRow) - idle.size.height / 2) * k
        return ZStack {
            Ellipse().fill(.black.opacity(0.2))
                .frame(width: 60, height: 12)
                .position(feet)
            Image(decorative: anim.frame(at: t), scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: anim.size.width * k, height: anim.size.height * k)
                .dirt(game.state.dirt, frame: anim.frame(at: t), idle: idle, seed: Int(game.state.species))
                .scaleEffect(x: 1 + wiggle * 0.03, y: 1 - wiggle * 0.05, anchor: .bottom)
                .rotationEffect(.degrees(touching ? Double(leanX) * 5 : 0),
                                anchor: UnitPoint(x: 0.5, y: CGFloat(idle.footRow) / idle.size.height))
                .animation(.easeOut(duration: 0.15), value: touching)
                .position(x: feet.x, y: centreY - jump)
        }
    }

    // MARK: stroking

    private func stroke(to p: CGPoint, size: CGSize) {
        guard doneAt == nil else { return }
        let s = game.state
        guard let idle = sprites.sprite(Int(s.species), shiny: s.shiny)?.animation(.idle) else { return }
        let body = layout(idle, size: size).body
        defer { last = p }
        guard body.contains(p) else { return }
        touchAt = p
        guard let last else { return }
        let dx = p.x - last.x, dy = p.y - last.y
        let d = hypot(dx, dy)
        guard d > 0.5 else { return }
        touchedAt = Date()
        if abs(dx) > 1 { leanX = dx > 0 ? 1 : -1 }
        stroked += d
        sincePurr += d
        if sincePurr >= Self.purrEvery {
            sincePurr = 0
            Haptics.play(3)
            if Int.random(in: 0..<2) == 0 { addHearts(at: p, count: 1, big: false) }
        }
        if stroked >= Self.strokeLength {
            stroked = 0
            caress(at: p, body: body)
        }
    }

    private func caress(at p: CGPoint, body: CGRect) {
        game.caress()
        caresses += 1
        hopAt = Date()
        addHearts(at: CGPoint(x: body.midX, y: body.minY + 10), count: 4, big: true)
        if caresses >= Self.goal {
            doneAt = Date()
            Haptics.play(4)
        }
    }

    private func addHearts(at p: CGPoint, count: Int, big: Bool) {
        let now = Date()
        hearts.removeAll { now.timeIntervalSince($0.at) > 1.4 }
        for i in 0..<count {
            hearts.append(Heart(at: now.addingTimeInterval(Double(i) * 0.06), from: p,
                                drift: .random(in: -26...26), size: big ? .random(in: 13...18) : .random(in: 8...11),
                                rise: big ? .random(in: 50...75) : .random(in: 28...40)))
        }
    }

    private func heart(_ h: Heart, now: Date) -> some View {
        let age = now.timeIntervalSince(h.at)
        let u = CGFloat(max(0, min(1, age / 1.1)))
        return Image(systemName: "heart.fill")
            .font(.system(size: h.size))
            .foregroundStyle(Color(hex: 0xF0507A))
            .shadow(color: .black.opacity(0.4), radius: 0, x: 1, y: 1)
            .position(x: h.from.x + h.drift * u + CGFloat(sin(Double(u) * 7)) * 4, y: h.from.y - h.rise * u)
            .opacity(age < 0 ? 0 : Double(1 - max(0, u - 0.6) / 0.4))
            .scaleEffect(age < 0 ? 0.1 : min(1, 0.4 + Double(age) * 5))
    }

    // MARK: hearts meter, hints, done

    @ViewBuilder
    private func hud(size: CGSize, now: Date) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(0..<Self.goal, id: \.self) { i in
                    let full = i < caresses
                    let partial = i == caresses && doneAt == nil
                    ZStack {
                        Image(systemName: "heart.fill").foregroundStyle(.black.opacity(0.35))
                        Image(systemName: "heart.fill").foregroundStyle(Color(hex: 0xF0507A))
                            .mask(alignment: .bottom) {
                                Rectangle().frame(height: 14 * (full ? 1 : partial ? stroked / Self.strokeLength : 0))
                            }
                    }
                    .font(.system(size: 14))
                    .scaleEffect(full && i == caresses - 1 && now.timeIntervalSince(hopAt) < 0.25 ? 1.3 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: caresses)
                }
            }
            .padding(.top, size.height * 0.13)
            #if DEBUG
            .accessibilityElement()
            .accessibilityIdentifier("hearts")
            .accessibilityLabel("hearts \(caresses) joy \(game.state.joy)")
            #endif
            if let doneAt, now.timeIntervalSince(doneAt) > 0.6 {
                Text("\(game.displayName) loves you! ♥")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
            } else if caresses == 0 && stroked == 0 {
                Text("Stroke \(game.displayName)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.5), in: Capsule())
            }
            Spacer()
            Button(doneAt == nil ? "Done" : "Done ♥") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(doneAt == nil ? .gray.opacity(0.7) : Color(hex: 0xF0507A))
                .controlSize(.mini)
                .frame(width: 90)
                .padding(.bottom, size.height * 0.02)
        }
        .foregroundStyle(.white)
    }
}
