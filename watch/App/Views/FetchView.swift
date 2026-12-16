import SwiftUI

/// Play as a game of fetch: aim with the target on the field (drag to move it,
/// like a trackpad; on the watch the Digital Crown sets the distance), let go
/// (or tap) to throw, and your Pokémon runs after the ball. If
/// it gets there before the ball lands it jumps and catches it, worth more the
/// farther the throw; if not, it fetches it after the bounce for 1 point. Fast
/// Pokémon (SPEED) can catch the long ones. Five throws; the score trains SPEED
/// through the board's minigame reward (Pet::playResult).
struct FetchView: View {
    @EnvironmentObject var game: GameStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var fetch = Fetch()
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var crown = Fetch.startAim.z

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: fetch.phase == .done || dimmed)) { tl in
                let now = tl.date
                let field = Field(size: size)
                ZStack {
                    SceneBackground(biome: fetch.biome, date: now, lightsOff: false, groundLine: Fetch.horizon)
                    if fetch.poses != nil { scene(field, now: now) }
                    overlay(size: size, now: now)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in fetch.aim(by: v.translation, in: size) }
                    .onEnded { _ in fetch.throwBall(now: .now) })
            }
        }
        .ignoresSafeArea()
        #if os(watchOS)
        // the crown: how far
        .focusable()
        .focusEffectDisabled()
        .digitalCrownRotation($crown, from: Fetch.nearest, through: Fetch.farthest, by: 0.01,
                              sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: false)
        .onChange(of: crown) { _, z in fetch.setAim(z: z) }
        .onChange(of: fetch.aimZ) { _, z in if abs(crown - z) > 0.001 { crown = z } }
        #endif
        .task { await fetch.start(game: game) }
        .task {
            #if DEBUG
            let autoplay = ProcessInfo.processInfo.arguments.contains("-autoplay")  // screenshots
            #endif
            var last = Date()
            while !Task.isCancelled {
                let now = Date()
                fetch.tick(now: now, dt: now.timeIntervalSince(last))
                last = now
                #if DEBUG
                if autoplay { fetch.autoplay(now: now) }
                #endif
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// The field in perspective: depth z runs from 0 (near, low on the screen)
    /// to 1 (far, near the horizon); x from -1 (left) to 1 (right).
    struct Field {
        let size: CGSize
        func scale(_ z: Double) -> CGFloat { 1 / (1 + 2.4 * CGFloat(z)) }
        func ground(z: Double, x: Double) -> CGPoint {
            let s = scale(z)
            let horizon = size.height * Fetch.horizon, near = size.height * 0.88
            return CGPoint(x: size.width / 2 + CGFloat(x) * size.width * 0.42 * s, y: horizon + (near - horizon) * s)
        }
    }

    // MARK: drawing

    private func scene(_ f: Field, now: Date) -> some View {
        let ball = fetch.ball(now: now)
        return ZStack {
            if fetch.phase == .ready { aimGuide(f, now: now) }
            if let ball, ball.z > fetch.petZ { ballView(ball, f) }
            pet(f, now: now)
            if let ball, ball.z <= fetch.petZ { ballView(ball, f) }
            ForEach(fetch.popups) { p in
                let age = now.timeIntervalSince(p.at)
                let at = f.ground(z: p.z, x: p.x)
                Text(p.text)
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(p.color)
                    .shadow(color: .black, radius: 0, x: 1, y: 1)
                    .position(x: at.x, y: at.y - 44 * f.scale(p.z) - 14 - CGFloat(age) * 22)
                    .opacity(1 - max(0, age - 0.7) / 0.4)
            }
        }
    }

    /// Where the ball will land: lines across the field where a catch is worth a
    /// point more, the throw's arc in dots, and the target with its points.
    private func aimGuide(_ f: Field, now: Date) -> some View {
        let z = fetch.aimZ, x = fetch.aimX
        let s = f.scale(z)
        let at = f.ground(z: z, x: x)
        let pulse = 1 + 0.08 * CGFloat(sin(now.timeIntervalSinceReferenceDate * 6))
        let pts = Fetch.points(z)
        return ZStack {
            ForEach(Fetch.zoneLines, id: \.self) { lz in
                let a = f.ground(z: lz, x: -1.05), b = f.ground(z: lz, x: 1.05)
                Path { p in p.move(to: a); p.addLine(to: b) }
                    .stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 1.5 * f.scale(lz) + 0.5, dash: [4, 4]))
            }
            ForEach(Array(fetch.arc().enumerated()), id: \.offset) { i, b in
                let g = f.ground(z: b.z, x: b.x)
                Circle().fill(.white.opacity(0.85))
                    .overlay(Circle().stroke(BW.rim.opacity(0.5), lineWidth: 0.5))
                    .frame(width: 4 * f.scale(b.z) + 1.5, height: 4 * f.scale(b.z) + 1.5)
                    .position(x: g.x, y: g.y - CGFloat(b.height) * f.scale(b.z))
            }
            Ellipse().stroke(BW.rim, lineWidth: 4)
                .overlay(Ellipse().stroke(BW.cursor, lineWidth: 2))
                .overlay(Ellipse().fill(BW.cursor.opacity(0.25)))
                .frame(width: 72 * s * pulse, height: 24 * s * pulse)
                .position(at)
            Text("+\(pts)")
                .font(.bw(BW.compact ? 11 : 14, .heavy))
                .foregroundStyle(pts >= 4 ? BW.gold : .white)
                .shadow(color: BW.rim, radius: 0, x: 1, y: 1)
                .position(x: at.x, y: at.y - 12 * s - 10)
        }
        .allowsHitTesting(false)
    }

    private func ballView(_ b: Fetch.BallSpot, _ f: Field) -> some View {
        let s = f.scale(b.z)
        let at = f.ground(z: b.z, x: b.x)
        let d = 20 * s
        return ZStack {
            Ellipse().fill(.black.opacity(0.25))
                .frame(width: d * 0.9, height: d * 0.3)
                .position(x: at.x, y: at.y)
            Ball()
                .frame(width: d, height: d)
                .position(x: at.x, y: at.y - d / 2 - CGFloat(b.height) * s)
        }
    }

    private func pet(_ f: Field, now: Date) -> some View {
        let (anim, t) = fetch.petAnimation(now: now)
        let idle = fetch.poses![.idle]![0]
        let s = f.scale(fetch.petZ)
        // smoothly with distance: rounding to half steps made it jump as it ran
        let k = max(0.5, PetStage.scale(for: idle, stageHeight: f.size.height) * s)
        let feet = f.ground(z: fetch.petZ, x: fetch.petX)
        let centreY = feet.y - (CGFloat(idle.footRow) - idle.size.height / 2) * k
        return ZStack {
            Ellipse().fill(.black.opacity(0.2))
                .frame(width: 26 * s * 1.6, height: 7 * s * 1.6)
                .position(x: feet.x, y: feet.y)
            Image(decorative: anim.frame(at: t), scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: anim.size.width * k, height: anim.size.height * k)
                .position(x: feet.x, y: centreY)
        }
    }

    @ViewBuilder
    private func overlay(size: CGSize, now: Date) -> some View {
        switch fetch.phase {
        case .loading:
            ProgressView()
        case .done:
            if let r = fetch.result { resultCard(r) }
        default:
            VStack {
                HStack {
                    Text("\(fetch.score)").font(.bw(BW.compact ? 18 : 24).monospacedDigit())
                        .bwText(.dark)
                        .padding(.horizontal, 8).padding(.vertical, 1)
                        .bwPanel(.dark, radius: 8)
                    Spacer()
                    Text("Throw \(min(fetch.round + 1, Fetch.rounds))/\(Fetch.rounds)")
                        .font(.bw(BW.compact ? 12 : 15))
                        .bwText(.dark)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .bwPanel(.dark, radius: 8)
                }
                .padding(.horizontal, 10)
                .padding(.top, size.height * 0.12)
                Spacer()
                if fetch.phase == .ready {
                    let bob = CGFloat(sin(now.timeIntervalSinceReferenceDate * 5)) * 3
                    VStack(spacing: 2) {
                        if fetch.round == 0 && !fetch.aiming {
                            Text(BW.compact ? "Drag to aim, let go to throw" : "Drag to aim, let go to throw!")
                                .font(.bw(BW.compact ? 12 : 15))
                                .bwText()
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .bwPanel(radius: 9)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        Ball().frame(width: 30, height: 30).offset(y: fetch.aiming ? -4 : bob * 0.5)
                    }
                    .padding(.bottom, size.height * 0.03)
                }
            }
        }
    }

    /// Another round takes energy.
    private var canGoAgain: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-again") { return true }   // screenshots
        #endif
        return game.canCare && game.state.energy >= 10
    }

    private func resultCard(_ r: Fetch.Result) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 3) {
                Text("Score \(r.score)").font(.bw(BW.compact ? 18 : 24))
                Text("\(r.catches)/\(Fetch.rounds) caught · SPEED trained\nbest \(r.best)")
                    .font(.bw(BW.compact ? 12 : 14, .medium)).multilineTextAlignment(.center)
            }
            .bwText()
            .padding(10)
            .frame(maxWidth: .infinity)
            .bwPanel()
            HStack(spacing: BW.compact ? 4 : 6) {
                Button { dismiss() } label: { MiniCommand(title: "Done", tint: BW.blue) }
                    .buttonStyle(BWButtonStyle())
                if canGoAgain {
                    Button { Task { await fetch.start(game: game) } } label: { MiniCommand(title: "Again", tint: BW.green) }
                        .buttonStyle(BWButtonStyle())
                }
            }
        }
        .padding(.horizontal, BW.compact ? 5 : 8)
    }
}

// MARK: - the game's rules and clock

@MainActor
final class Fetch: ObservableObject {
    enum Phase { case loading, ready, flying, returning, done }

    struct Throw {
        let at: Date
        let power: Double          // 0...1, from the flick
        let landZ: Double, landX: Double
        let flight: Double         // seconds in the air
        var restZ: Double { landZ + 0.08 * power }   // where it stops after bouncing
    }

    struct BallSpot { let z: Double; let x: Double; let height: Double }

    struct Popup: Identifiable {
        let id = UUID()
        let text: String
        let at: Date
        let z: Double, x: Double
        let color: Color
    }

    struct Result { let score: Int; let catches: Int; let best: Int }

    static let horizon: CGFloat = 0.5
    /// How near and far a throw can land.
    static let nearest = 0.25, farthest = 0.98
    static let startAim = (z: 0.55, x: 0.15)
    /// A catch is worth more the farther the throw: 1 to 5 points.
    static func points(_ z: Double) -> Int { max(1, min(5, Int(((z - 0.2) / 0.8 * 5).rounded(.up)))) }
    /// Where the points step up.
    static let zoneLines: [Double] = [0.36, 0.52, 0.68, 0.84]
    static let rounds = 5
    static let home = (z: 0.16, x: -0.34)
    static let hand = (z: -0.16, x: 0.0)
    static let bounceLength = 0.6

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var score = 0
    @Published private(set) var round = 0
    @Published private(set) var popups: [Popup] = []
    @Published private(set) var result: Result?
    @Published private(set) var biome = 0
    @Published private(set) var petZ = Fetch.home.z
    @Published private(set) var petX = Fetch.home.x
    @Published private(set) var aimZ = Fetch.startAim.z
    @Published private(set) var aimX = Fetch.startAim.x
    @Published private(set) var aiming = false
    private var aimFrom = Fetch.startAim
    private(set) var poses: [PetAction: [SpriteAnimation]]?

    private weak var game: GameStore?
    private var poseKey = ""
    private var speed = 0.8            // field units a second
    private var catches = 0
    private var current: Throw?
    private var landHandled = false
    private var carrying = false
    private var returnAt = Date.distantFuture
    private var hopAt = Date.distantPast
    private var readySince = Date()
    private var row = 4                // facing: up, away from you
    private var moving = false

    // MARK: setting up

    func start(game: GameStore) async {
        self.game = game
        let s = game.state
        let dex = Int(s.species)
        biome = Dex.biome(dex)
        // SPEED decides how far it can run before a long throw lands
        speed = min(1.4, max(0.5, 0.4 + Double(s.spe) / 220))
        score = 0; catches = 0; round = 0
        result = nil; popups = []
        petZ = Self.home.z; petX = Self.home.x
        row = 4; moving = false; carrying = false; current = nil
        let key = "\(dex)-\(s.shiny)"
        if poses == nil || poseKey != key {
            phase = .loading
            poses = try? await SpriteStore.shared.allDirections(dex: dex, shiny: s.shiny,
                                                                actions: [.idle, .walkRight, .hop])
            poseKey = key
        }
        guard poses != nil else { return }
        readySince = Date()
        phase = .ready
    }

    // MARK: playing

    private var power: Double { max(0, min(1, (aimZ - Self.nearest) / (Self.farthest - Self.nearest))) }

    /// Dragging moves the target by how far the finger has gone (up: farther),
    /// from where it was when the finger went down.
    func aim(by t: CGSize, in size: CGSize) {
        guard phase == .ready, size.height > 0 else { return }
        if !aiming { aiming = true; aimFrom = (aimZ, aimX) }
        let before = Self.points(aimZ)
        aimZ = max(Self.nearest, min(Self.farthest, aimFrom.z - Double(t.height / (size.height * 0.45)) * 0.75))
        aimX = max(-0.95, min(0.95, aimFrom.x + Double(t.width / (size.width * 0.5))))
        if Self.points(aimZ) != before { Haptics.play(1) }
    }

    /// The crown: just the distance.
    func setAim(z: Double) {
        guard phase == .ready else { return }
        let before = Self.points(aimZ)
        aimZ = max(Self.nearest, min(Self.farthest, z))
        if Self.points(aimZ) != before { Haptics.play(1) }
    }

    /// Off it goes, to the target.
    func throwBall(now: Date) {
        let was = aiming
        aiming = false
        guard phase == .ready, was || now.timeIntervalSince(readySince) > 0.3 else { return }
        current = Throw(at: now, power: power, landZ: aimZ, landX: aimX, flight: 0.55 + 0.6 * power)
        landHandled = false
        phase = .flying
        Haptics.play(9)
    }

    /// The throw's path to the target, for the dotted arc.
    func arc() -> [BallSpot] {
        let peak = 40 + 90 * power
        return stride(from: 0.1, through: 0.9, by: 0.1).map { u in
            BallSpot(z: Self.hand.z + (aimZ - Self.hand.z) * u, x: Self.hand.x + (aimX - Self.hand.x) * u,
                     height: 4 * peak * u * (1 - u))
        }
    }

    func ball(now: Date) -> BallSpot? {
        if carrying {
            return BallSpot(z: petZ - 0.02, x: petX, height: 8)
        }
        guard let th = current, phase == .flying else { return nil }
        let t = now.timeIntervalSince(th.at)
        if t < th.flight {
            let u = t / th.flight
            let peak = 40 + 90 * th.power
            return BallSpot(z: Self.hand.z + (th.landZ - Self.hand.z) * u,
                            x: Self.hand.x + (th.landX - Self.hand.x) * u,
                            height: 4 * peak * u * (1 - u))
        }
        // two small bounces, rolling on a little
        let b = min(1, (t - th.flight) / Self.bounceLength)
        let peak = 10 + 14 * th.power
        let h = b < 0.6 ? peak * sin(b / 0.6 * .pi) : peak * 0.3 * sin((b - 0.6) / 0.4 * .pi)
        let roll = 1 - (1 - b) * (1 - b)
        return BallSpot(z: th.landZ + (th.restZ - th.landZ) * roll, x: th.landX, height: max(0, h))
    }

    private func distance(toZ z: Double, x: Double) -> Double {
        hypot(z - petZ, (x - petX) * 0.6)
    }

    /// One step of running toward a spot; turns to face where it's going.
    private func run(toZ z: Double, x: Double, dt: Double) {
        let d = distance(toZ: z, x: x)
        guard d > 0.004 else { moving = false; return }
        let step = min(d, speed * dt)
        let dz = z - petZ, dx = x - petX
        petZ += dz * step / d
        petX += dx * step / d
        moving = true
        // screen direction -> sheet row (0 down, 2 right, 4 up, 6 left...)
        let angle = atan2(dz, dx * 0.6) * 180 / .pi           // 0 right, 90 away (up)
        let sector = Int(((angle + 360).truncatingRemainder(dividingBy: 360) / 45).rounded()) % 8
        row = [2, 3, 4, 5, 6, 7, 0, 1][sector]
    }

    func tick(now: Date, dt rawDT: Double) {
        let dt = min(rawDT, 0.1)
        popups.removeAll { now.timeIntervalSince($0.at) > 1.2 }
        switch phase {
        case .flying:
            guard let th = current else { return }
            let t = now.timeIntervalSince(th.at)
            if carrying {
                moving = false
                if now >= returnAt { phase = .returning }
                return
            }
            if t >= th.flight && !landHandled {
                landHandled = true
                if distance(toZ: th.landZ, x: th.landX) < 0.1 {
                    let points = Self.points(th.landZ)
                    catch_(points: points, text: "Catch! +\(points)", now: now, wait: 0.6)
                    catches += 1
                    Haptics.play(4)
                    return
                }
                Haptics.play(0)   // it bounces
            }
            guard t > 0.3 else { return }   // reaction time
            if t < th.flight {
                run(toZ: th.landZ, x: th.landX, dt: dt)
            } else if let b = ball(now: now) {
                run(toZ: b.z, x: b.x, dt: dt)
                if distance(toZ: b.z, x: b.x) < 0.06 {
                    catch_(points: 1, text: "Got it +1", now: now, wait: 0.3)
                    Haptics.play(2)
                }
            }
        case .returning:
            run(toZ: Self.home.z, x: Self.home.x, dt: dt)
            if !moving || distance(toZ: Self.home.z, x: Self.home.x) < 0.01 {
                carrying = false
                moving = false
                row = 4
                round += 1
                current = nil
                if round >= Self.rounds { finish() } else { phase = .ready; readySince = now }
            }
        default:
            break
        }
    }

    private func catch_(points: Int, text: String, now: Date, wait: Double) {
        score += points
        carrying = true
        moving = false
        hopAt = now
        returnAt = now.addingTimeInterval(wait)
        popups.append(Popup(text: text, at: now, z: petZ, x: petX,
                            color: points > 1 ? Color(hex: 0xF7D84A) : .white))
    }

    private func finish() {
        guard let game else { return }
        let best = max(Int(game.state.gameHi), score)
        game.playResult(score)
        result = Result(score: score, catches: catches, best: best)
        phase = .done
        Haptics.play(6)
    }

    #if DEBUG
    func autoplay(now: Date) {
        if phase == .ready, now.timeIntervalSince(readySince) > 0.8 {
            aimZ = .random(in: Self.nearest...Self.farthest)
            aimX = .random(in: -0.8...0.8)
            throwBall(now: now)
        }
    }
    #endif

    // MARK: what the view draws

    func petAnimation(now: Date) -> (SpriteAnimation, Double) {
        guard let poses else { fatalError("no sprites") }
        let hop = now.timeIntervalSince(hopAt)
        if hop >= 0 && hop < 0.6, let h = poses[.hop] { return (h[row], hop) }
        let t = now.timeIntervalSinceReferenceDate
        if moving, let w = poses[.walkRight] { return (w[row], t) }
        return (poses[.idle]![row], t)
    }
}
