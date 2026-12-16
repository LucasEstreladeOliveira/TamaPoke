import SwiftUI

/// Training as a wild battle: a random Pokémon appears, you tap to attack it
/// with one of your Pokémon's moves, fill a charge meter for its strongest move,
/// and swipe to dodge its attacks (it warns first, showing its move's type).
/// Moves are each species' own (MoveBook: the last four damaging moves learned
/// by its level), with their types: effects drawn in type (StrikeFX), the type
/// chart, the bonus for a Pokémon's own type, and the odd critical hit. You can also try to catch it with one of three
/// Ultra Balls: the less HP it has left the likelier (the games' formula), the
/// ball wobbles up to three times, and after the third miss it flees. A catch
/// goes to a PC box of the game save on the next sync (GameStore.recordCatch). Trains STRENGTH through the engine's training
/// bag call (Pet::trainStrength, ~4 hits = 1 point, at most +18 a session), so
/// the reward is the board's; winning counts as extra hits.
struct BattleView: View {
    @EnvironmentObject var game: GameStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var battle = Battle()
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: battle.paused || dimmed)) { tl in
                let now = tl.date
                ZStack {
                    SceneBackground(biome: battle.biome, date: now, lightsOff: false, groundLine: 0.5)
                    if let me = battle.me, let foe = battle.foe {
                        arena(me: me, foe: foe, size: size, now: now)
                    }
                    overlay(size: size, now: now)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .onTapGesture { battle.tackle(now: .now) }
                .gesture(DragGesture(minimumDistance: 14).onEnded { v in
                    battle.dodge(now: .now, toward: v.translation.width)
                })
            }
        }
        .ignoresSafeArea()
        .task { await battle.start(game: game) }
        .task {
            #if DEBUG
            let autoplay = ProcessInfo.processInfo.arguments.contains("-autoplay")  // screenshots
            #endif
            while !Task.isCancelled {
                battle.tick(now: .now)
                #if DEBUG
                if autoplay { battle.autoplay(now: .now) }
                #endif
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    // MARK: the two Pokémon

    /// Where each one stands (feet), as a fraction of the screen.
    private static let foeSpot = CGPoint(x: 0.70, y: 0.53)
    private static let meSpot = CGPoint(x: 0.29, y: 0.93)

    private func arena(me: Battle.Fighter, foe: Battle.Fighter, size: CGSize, now: Date) -> some View {
        let foeAt = CGPoint(x: Self.foeSpot.x * size.width, y: Self.foeSpot.y * size.height)
        let meAt = CGPoint(x: Self.meSpot.x * size.width, y: Self.meSpot.y * size.height)
        let base = PetStage.scale(for: me.idle, stageHeight: size.height)
        return ZStack {
            platform(at: foeAt, width: size.width * 0.42)
            platform(at: meAt, width: size.width * 0.5)
            sprite(foe, pose: battle.foePose(now: now, from: foeAt, toward: meAt), at: foeAt,
                   k: min(base, PetStage.scale(for: foe.idle, stageHeight: size.height)) * 0.85, now: now)
            if battle.isWarning(now: now), let m = battle.foeNext {
                // what's coming: its move's type
                ZStack {
                    Circle().fill(TypeChart.colour(m.type)).overlay(Circle().strokeBorder(BW.rim, lineWidth: 2))
                    Image(systemName: TypeIcon.symbol(m.type))
                        .font(.system(size: BW.compact ? 11 : 15, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: BW.rim, radius: 0, x: 1, y: 1)
                    Text("!").font(.system(size: BW.compact ? 12 : 15, weight: .black, design: .rounded))
                        .foregroundStyle(Color(hex: 0xF7D84A))
                        .shadow(color: .black, radius: 0, x: 1, y: 1)
                        .offset(x: BW.compact ? 11 : 15, y: BW.compact ? -9 : -12)
                }
                .frame(width: BW.compact ? 24 : 32, height: BW.compact ? 24 : 32)
                .position(x: foeAt.x + 24, y: foeAt.y - (BW.compact ? 50 : 80))
            }
            sprite(me, pose: battle.mePose(now: now, from: meAt, toward: foeAt), at: meAt, k: base, now: now)
            let foeK = min(base, PetStage.scale(for: foe.idle, stageHeight: size.height)) * 0.85
            let foeH = CGFloat(max(8, foe.idle.footRow - foe.idle.topRow)) * foeK
            let meH = CGFloat(max(8, me.idle.footRow - me.idle.topRow)) * base
            let foeC = CGPoint(x: foeAt.x, y: foeAt.y - foeH * 0.5)
            let meC = CGPoint(x: meAt.x + 8, y: meAt.y - meH * 0.55)
            ForEach(battle.strikes) { s in
                StrikeFX(strike: s, from: s.byMe ? meC : foeC, to: s.byMe ? foeC : meC,
                         unit: max(BW.compact ? 1.05 : 1.4, min(2.8, (s.byMe ? foeH : meH) / 36)), now: now)
            }
            if let toss = battle.toss { ball(toss, foeAt: foeAt, meAt: meAt, now: now) }
            ForEach(battle.popups) { p in
                let age = now.timeIntervalSince(p.at)
                if age >= 0 && age < 0.8 {
                    let at = p.onFoe ? foeAt : meAt
                    Text(p.text)
                        .font(.system(size: p.big ? 15 : 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(p.color)
                        .shadow(color: .black, radius: 0, x: 1, y: 1)
                        .position(x: at.x + p.dx, y: at.y - 40 - CGFloat(age) * 28)
                        .opacity(1 - max(0, age - 0.5) / 0.3)
                }
            }
        }
    }

    // MARK: the Ultra Ball

    private static let ballSize: CGFloat = 18

    /// The ball through a throw: its arc, the flash as the Pokémon goes in, the
    /// drop and bounce, the wobbles, then the stars or the burst.
    @ViewBuilder
    private func ball(_ toss: Battle.Toss, foeAt: CGPoint, meAt: CGPoint, now: Date) -> some View {
        let t = now.timeIntervalSince(toss.at)
        let d = Self.ballSize
        let start = CGPoint(x: meAt.x + 16, y: meAt.y - 50)
        let hover = CGPoint(x: foeAt.x, y: foeAt.y - 34)
        let ground = foeAt.y - d / 2
        let decide = toss.decideAfter
        if t < Battle.Toss.flight {
            let u = t / Battle.Toss.flight
            UltraBall()
                .frame(width: d, height: d)
                .rotationEffect(.degrees(u * 720))
                .position(x: start.x + (hover.x - start.x) * u,
                          y: start.y + (hover.y - start.y) * u - CGFloat(sin(u * .pi)) * 55)
        } else if toss.caught || t < decide {
            let (y, tilt) = Self.ballRest(t, hover: hover.y, ground: ground, toss: toss)
            ZStack {
                if t < Battle.Toss.absorbEnd {   // the Pokémon goes in as red light
                    let a = (t - Battle.Toss.flight) / (Battle.Toss.absorbEnd - Battle.Toss.flight)
                    Circle().fill(Color(hex: 0xFF6A5A).opacity(0.55 * (1 - a)))
                        .frame(width: 60 * (1 - a) + d, height: 60 * (1 - a) + d)
                        .position(x: hover.x, y: hover.y)
                }
                UltraBall(lightOff: toss.caught && t >= decide)
                    .frame(width: d, height: d)
                    .rotationEffect(.degrees(tilt), anchor: .bottom)
                    .position(x: hover.x, y: y)
                if toss.caught && t >= decide { stars(t - decide, above: CGPoint(x: hover.x, y: ground - d / 2)) }
            }
        } else if t < decide + 0.3 {   // it bursts out
            let a = (t - decide) / 0.3
            Circle().fill(Color.white.opacity(0.8 * (1 - a)))
                .frame(width: d + 40 * a, height: d + 40 * a)
                .position(x: hover.x, y: ground)
        }
    }

    /// Where the ball is between being hit and the end: hovering while the
    /// Pokémon goes in, dropping with a bounce, wobbling on the ground.
    private static func ballRest(_ t: Double, hover: CGFloat, ground: CGFloat, toss: Battle.Toss) -> (CGFloat, Double) {
        if t < Battle.Toss.absorbEnd { return (hover, 0) }
        if t < Battle.Toss.landed {
            let u = (t - Battle.Toss.absorbEnd) / (Battle.Toss.landed - Battle.Toss.absorbEnd)
            if u < 0.65 {
                let f = u / 0.65
                return (hover + (ground - hover) * CGFloat(f * f), 0)
            }
            let b = (u - 0.65) / 0.35   // one small bounce
            return (ground - CGFloat(sin(b * .pi)) * 7, 0)
        }
        // wobble i sways for 0.55 s from wobbleStart + i * wobbleGap
        let w = t - Battle.Toss.wobbleStart
        if w >= 0 {
            let i = Int(w / Battle.Toss.wobbleGap)
            let into = w - Double(i) * Battle.Toss.wobbleGap
            if i < toss.wobbles && into < 0.55 {
                return (ground, sin(into / 0.55 * 2 * .pi) * 24)
            }
        }
        return (ground, 0)
    }

    /// Three stars rising from the ball when it's caught.
    private func stars(_ t: Double, above p: CGPoint) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let angle = Double(i - 1) * 0.75          // left, up, right
                let start = Double(i) * 0.12
                let u = min(1, max(0, (t - start) / 0.7))
                let fade = max(0, 1 - max(0, t - start - 0.9) / 0.5)
                Image(systemName: "star.fill")
                    .font(.system(size: 9 + 3 * CGFloat(u), weight: .bold))
                    .foregroundStyle(Color(hex: 0xF7D84A))
                    .shadow(color: .black.opacity(0.6), radius: 0, x: 1, y: 1)
                    .rotationEffect(.degrees(u * 180))
                    .position(x: p.x + CGFloat(sin(angle) * 22 * u),
                              y: p.y - 4 - CGFloat(cos(angle) * 22 * u))
                    .opacity(u > 0 ? fade : 0)
            }
        }
    }

    private func platform(at p: CGPoint, width: CGFloat) -> some View {
        Ellipse()
            .fill(Color.black.opacity(0.18))
            .frame(width: width, height: width * 0.22)
            .position(x: p.x, y: p.y)
    }

    private func sprite(_ f: Battle.Fighter, pose: Battle.Pose, at feet: CGPoint, k: CGFloat, now: Date) -> some View {
        let anim = f.sprites.animation(pose.action) ?? f.idle
        let t = now.timeIntervalSince(pose.since)
        // every PMD animation shares the frame's centre: place it from idle's feet
        let centreY = feet.y - (CGFloat(f.idle.footRow) - f.idle.size.height / 2) * k
        return Image(decorative: anim.frame(at: max(0, t)), scale: 1)
            .resizable()
            .interpolation(.none)
            .frame(width: anim.size.width * k, height: anim.size.height * k)
            .opacity(pose.opacity)
            .colorMultiply(pose.tint)
            .scaleEffect(pose.scale)
            .position(x: feet.x + pose.offset.width, y: centreY + pose.offset.height)
    }

    // MARK: text, bars, buttons

    @ViewBuilder
    private func overlay(size: CGSize, now: Date) -> some View {
        switch battle.phase {
        case .searching:
            HStack(spacing: 8) {
                ProgressView().tint(BW.ink)
                Text("Looking for wild Pokémon…").font(.bw(BW.compact ? 13 : 16, .semibold))
            }
            .bwText()
            .padding(10)
            .bwPanel()
        case .intro:
            if let foe = battle.foe {
                VStack(spacing: 6) {
                    BWMessage(text: "A wild \(foe.shiny ? "shiny " : "")\(foe.name) appeared!", more: true)
                    HStack(spacing: 6) {
                        Button { battle.fight(now: .now) } label: { command("Fight", tint: BW.red) }
                            .buttonStyle(BWButtonStyle())
                        Button { dismiss() } label: { command("Run", tint: BW.blue) }
                            .buttonStyle(BWButtonStyle())
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        case .fight, .catching, .won, .lost, .caught, .fled:
            hud(size: size, now: now)
            if let b = battle.banner(now: now) {
                Text(b)
                    .font(.bw(BW.compact ? 11 : 15))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .bwText()
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .bwPanel(radius: 9)
                    .padding(.horizontal, 8)
                    .position(x: size.width / 2, y: size.height * 0.61)
                    .allowsHitTesting(false)
            }
            if let m = battle.catchMessage(now: now) {
                Text(m)
                    .font(.bw(BW.compact ? 13 : 16))
                    .multilineTextAlignment(.center)
                    .bwText()
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .bwPanel(radius: 10)
                    .fixedSize()
                    .position(x: size.width / 2, y: size.height * 0.66)   // below the ball, clear of its stars
            }
            if let r = battle.result, now.timeIntervalSince(r.at) > 1.1 {
                resultCard(r)
            }
        }
    }

    private func hud(size: CGSize, now: Date) -> some View {
        ZStack {
            if let foe = battle.foe {
                statBox(name: foe.name, level: foe.level, hp: battle.foeHP, maxHP: foe.maxHP, showNumbers: false, types: foe.types)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, size.height * 0.13)
                    .padding(.leading, 8)
            }
            if let me = battle.me {
                statBox(name: me.name, level: me.level, hp: battle.myHP, maxHP: me.maxHP, showNumbers: true, types: me.types)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.bottom, size.height * 0.07)
                    .padding(.trailing, 8)
            }
            chargeButton(now: now)
                .position(x: size.width * 0.15, y: size.height * 0.5)
            if battle.phase == .fight {   // out of the way while a throw plays out
                ballButton(now: now)
                    .position(x: size.width * 0.86, y: size.height * 0.66)
            }
            if battle.phase == .fight, let since = battle.fightSince, now.timeIntervalSince(since) < 3,
               battle.banner(now: now) == nil, let me = battle.me {
                Text("Tap: \(me.quick.name) · Swipe: dodge")
                    .font(.bw(BW.compact ? 11 : 14, .semibold))
                    .bwText(.dark)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .bwPanel(.dark, radius: 8)
                    .fixedSize()
                    .position(x: size.width / 2, y: size.height * 0.64)
            }
            Color.red.opacity(battle.hurtFlash(now: now) * 0.35).allowsHitTesting(false)
            battle.flashColour.opacity(battle.specialFlash(now: now) * 0.55).allowsHitTesting(false)
        }
    }

    private func statBox(name: String, level: Int, hp: Double, maxHP: Double, showNumbers: Bool, types: [String]) -> some View {
        let f = max(0, min(1, hp / maxHP))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(name).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                BWTag(text: "Lv\(level)")
            }
            .font(.bw(BW.compact ? 11 : 14))
            .bwText(.dark)
            if !BW.compact && !types.isEmpty {
                HStack(spacing: 3) { ForEach(types, id: \.self) { TypePill(type: $0) } }
            }
            BWBar(label: "HP", value: f)
            if showNumbers {
                Text("\(Int(max(0, hp).rounded(.up)))/\(Int(maxHP))")
                    .font(.bw(BW.compact ? 9 : 12, .heavy).monospacedDigit())
                    .bwText(.dark)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(width: BW.compact ? 100 : 160)
        .padding(.horizontal, 7).padding(.vertical, 5)
        .bwPanel(.dark, radius: 8)
    }

    /// The strong attack: its move's type on the gauge, which fills with every
    /// hit; tap it when full.
    private func chargeButton(now: Date) -> some View {
        let full = battle.charge >= 1
        let move = battle.me?.strong ?? .tackle
        let colour = TypeChart.colour(move.type)
        let pulse = full ? 1 + 0.08 * sin(now.timeIntervalSinceReferenceDate * 8) : 1
        let d: CGFloat = BW.compact ? 36 : 54
        return Button {
            battle.special(now: .now)
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    Circle().fill(full ? colour : BW.slate2.opacity(0.85))
                    Circle().strokeBorder(BW.rim, lineWidth: 2)
                    Circle().inset(by: 3.5).trim(from: 0, to: min(1, battle.charge))
                        .stroke(colour, style: StrokeStyle(lineWidth: BW.compact ? 3.5 : 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if full {   // glints round the full gauge
                        Circle().inset(by: 3.5).trim(from: 0, to: 0.12)
                            .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: BW.compact ? 3.5 : 5, lineCap: .round))
                            .rotationEffect(.degrees(now.timeIntervalSinceReferenceDate * 360))
                    }
                    Image(systemName: TypeIcon.symbol(move.type))
                        .font(.system(size: BW.compact ? 15 : 22, weight: .bold))
                        .foregroundStyle(full ? .white : colour.opacity(0.75))
                        .shadow(color: BW.rim.opacity(full ? 1 : 0), radius: 0, x: 1, y: 1)
                }
                .frame(width: d, height: d)
                .scaleEffect(pulse)
                if !BW.compact {
                    Text(move.name)
                        .font(.bw(12, .heavy)).lineLimit(1).fixedSize()
                        .bwText(.dark)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .bwPanel(.dark, radius: 6)
                        .opacity(full ? 1 : 0.7)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!full || battle.phase != .fight)
        .accessibilityLabel("\(move.name), \(move.type)")
    }

    /// Throw an Ultra Ball: three per battle. It pulses once the wild one is weak.
    private func ballButton(now: Date) -> some View {
        let left = battle.ballsLeft
        let weak = battle.foe.map { battle.foeHP / $0.maxHP < 0.5 } ?? false
        let ready = battle.phase == .fight && left > 0 && battle.foeHP > 0
        let pulse = ready && weak ? 1 + 0.08 * sin(now.timeIntervalSinceReferenceDate * 6) : 1
        return Button {
            battle.throwBall(now: .now)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Circle().fill(.black.opacity(0.5)).frame(width: 34, height: 34)
                    .overlay(UltraBall().frame(width: 22, height: 22))
                Text("×\(left)")
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 3)
                    .background(Color(hex: 0xF7D84A), in: Capsule())
                    .foregroundStyle(.black)
                    .offset(x: 4, y: 2)
            }
            .scaleEffect(pulse)
            .opacity(left > 0 ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!ready)
    }

    private func resultCard(_ r: Battle.Result) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 4) {
                Text(r.title)
                    .font(.bw(BW.compact ? 15 : 19))
                    .multilineTextAlignment(.center)
                if let note = r.note {
                    Text(note).font(.bw(BW.compact ? 12 : 14, .medium)).multilineTextAlignment(.center)
                }
                Text(r.gain > 0 ? "STRENGTH +\(r.gain)" : r.maxed ? "STRENGTH is maxed out" : "Not enough hits to train")
                    .font(.bw(BW.compact ? 11 : 13, .heavy)).foregroundStyle(r.gain > 0 ? BW.red : BW.faint)
            }
            .bwText()
            .padding(10)
            .frame(maxWidth: .infinity)
            .bwPanel()
            HStack(spacing: 6) {
                Button { dismiss() } label: { command("Done", tint: BW.blue) }
                    .buttonStyle(BWButtonStyle())
                if game.canCare && game.state.energy >= 10 {
                    Button { Task { await battle.start(game: game) } } label: { command("Again", tint: BW.red) }
                        .buttonStyle(BWButtonStyle())
                }
            }
        }
        .padding(.horizontal, 8)
    }

    /// A battle command button: a coloured stripe on the left, its name.
    private func command(_ title: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 5, height: BW.compact ? 18 : 24)
            Text(title).font(.bw(BW.compact ? 14 : 17))
            Spacer(minLength: 0)
        }
        .padding(.vertical, BW.compact ? 6 : 10)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - the battle's rules and clock

@MainActor
final class Battle: ObservableObject {
    enum Phase { case searching, intro, fight, catching, won, lost, caught, fled }

    struct Fighter {
        let dex: Int
        let name: String
        let level: Int
        let shiny: Bool
        let maxHP: Double
        let atk: Double, def: Double, spe: Double
        let sprites: SpriteSet
        var types: [String] = []
        var moves: [Move] = [.tackle]
        var quick: Move = .tackle     // when you tap
        var strong: Move = .tackle    // the charged attack
        var idle: SpriteAnimation { sprites.animation(.idle)! }

        func with(moves dex: Int, level: Int) -> Fighter {
            var f = self
            let p = MoveBook.picks(dex, level: level)
            f.types = MoveBook.types(dex)
            f.moves = p.all; f.quick = p.quick; f.strong = p.strong
            return f
        }
    }

    struct Popup: Identifiable {
        let id = UUID()
        let text: String
        let at: Date
        let onFoe: Bool
        let color: Color
        var big = false
        let dx = CGFloat.random(in: -10...10)
    }

    struct Pose {
        var action: PetAction = .idle
        var since: Date = .distantPast
        var offset: CGSize = .zero
        var opacity: Double = 1
        var tint: Color = .white
        var scale: CGFloat = 1
    }

    struct Result { let title: String; var note: String? = nil; let gain: Int; let maxed: Bool; let at: Date }

    /// One Ultra Ball thrown. Times are seconds after the throw.
    struct Toss {
        static let flight = 0.55        // through the air
        static let absorbEnd = 0.95     // the Pokémon goes in
        static let landed = 1.3         // dropped and bounced
        static let wobbleStart = 1.6
        static let wobbleGap = 1.0
        let at: Date
        let wobbles: Int                // 0…3
        let caught: Bool
        var decideAfter: Double { Self.wobbleStart + Double(wobbles) * Self.wobbleGap }
        var told = false                // its outcome has been played (haptics, record)
    }

    static let balls = 3

    @Published private(set) var phase: Phase = .searching
    @Published private(set) var me: Fighter?
    @Published private(set) var foe: Fighter?
    @Published private(set) var myHP = 0.0
    @Published private(set) var foeHP = 0.0
    @Published private(set) var charge = 0.0
    @Published private(set) var popups: [Popup] = []
    @Published private(set) var result: Result?
    @Published private(set) var biome = 0
    @Published private(set) var ballsLeft = Battle.balls
    @Published private(set) var toss: Toss?
    @Published private(set) var strikes: [Strike] = []
    @Published private(set) var foeNext: Move?       // what it's winding up
    @Published private(set) var flashColour: Color = .white
    private var message: (String, Date)?
    private var pending: [(at: Date, onFoe: Bool, dmg: Double)] = []
    private var lastEffectNote = Date.distantPast
    private var fleeAt: Date?
    private var wobbleBuzzed = 0
    private(set) var fightSince: Date?

    private weak var game: GameStore?
    private var introAt = Date.distantPast
    private var tackles = 0, specials = 0
    private var lastTackle = Date.distantPast
    private var lastSpecial = Date.distantPast
    private var foeHurtAt = Date.distantPast
    private var myHurtAt = Date.distantPast
    private var foeStrikeAt = Date.distantPast   // its lunge, after the warning
    private var warnAt: Date?                    // "!" shown; the hit lands warnLength later
    private var nextFoeAttack = Date.distantFuture
    private var dodgeAt = Date.distantPast
    private var dodgeDir: CGFloat = -1

    static let warnLength = 0.75
    static let tackleCooldown = 0.28
    static let lungeLength = 0.24
    static let chargePerTackle = 1.0 / 9

    var paused: Bool { result.map { Date().timeIntervalSince($0.at) > 2 } ?? false }

    // MARK: setting up

    func start(game: GameStore) async {
        self.game = game
        phase = .searching
        result = nil
        foe = nil
        popups = []
        charge = 0
        tackles = 0; specials = 0
        ballsLeft = Self.balls
        toss = nil
        fleeAt = nil
        warnAt = nil
        nextFoeAttack = .distantFuture
        strikes = []; pending = []; message = nil; foeNext = nil
        let s = game.state
        let myDex = Int(s.species)
        biome = Dex.biome(myDex)
        let level = Int(s.level)

        if me == nil || me?.dex != myDex || me?.shiny != s.shiny,
           let set = try? await SpriteStore.shared.facing(dex: myDex, shiny: s.shiny, row: 3) {
            let hp = Double(Dex.baseStats(myDex).hp)
            me = Fighter(dex: myDex, name: game.displayName, level: level, shiny: s.shiny,
                         maxHP: hp + Double(level) * 2 + 20,
                         atk: Double(s.atk), def: Double(s.def), spe: Double(s.spe), sprites: set)
        }
        guard var mine = me else { return }
        mine = mine.with(moves: myDex, level: level)   // it may have grown since
        #if DEBUG
        let dbg = ProcessInfo.processInfo.arguments
        if let i = dbg.firstIndex(of: "-strongmove"), i + 1 < dbg.count, let m = MoveBook.named(dbg[i + 1]) { mine.strong = m }
        #endif
        me = mine
        myHP = mine.maxHP

        // a random wild Pokémon; if its sprite can't be fetched in time, one of the bundled ones
        var pick = Self.pickFoe(near: biome, avoiding: myDex)
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments   // screenshots: -foe <dex>
        if let i = args.firstIndex(of: "-foe"), i + 1 < args.count, let d = Int(args[i + 1]) { pick = (d, false) }
        #endif
        var set = await Self.withTimeout(6) { try await SpriteStore.shared.facing(dex: pick.dex, shiny: pick.shiny, row: 7) }
        var chosen = pick
        if set == nil {
            for dex in Self.bundled.shuffled() where dex != myDex {
                if let s = try? await SpriteStore.shared.facing(dex: dex, shiny: false, row: 7) {
                    set = s
                    chosen = (dex, false)
                    break
                }
            }
        }
        guard let set else { return }
        let foeLevel = max(1, level + Int.random(in: -2...3))
        let b = Dex.baseStats(chosen.dex)
        let stat = { (base: Int) in Double(base + foeLevel) }   // calcStat with a plain gene, untrained
        foe = Fighter(dex: chosen.dex, name: Dex.name(chosen.dex), level: foeLevel, shiny: chosen.shiny,
                      maxHP: Double(b.hp + foeLevel * 2 + 20),
                      atk: stat(b.atk), def: stat(b.def), spe: stat(b.spe), sprites: set)
            .with(moves: chosen.dex, level: foeLevel)
        foeHP = foe!.maxHP
        introAt = Date()
        phase = .intro
        Haptics.play(5)
    }

    static let bundled = [1, 4, 7, 25, 133, 172]

    /// Mostly Pokémon of your habitat; legendaries are rare, shinies rarer.
    static func pickFoe(near biome: Int, avoiding mine: Int) -> (dex: Int, shiny: Bool) {
        let all = (1...Int(tp_dex_count())).filter { Dex.hasSprite($0) && $0 != mine }
        let legendary = all.filter { Dex.rarity($0) == Int(TP_RARITY_LEGENDARY) }
        let others = all.filter { Dex.rarity($0) != Int(TP_RARITY_LEGENDARY) }
        let local = others.filter { Dex.biome($0) == biome }
        let dex: Int
        let roll = Double.random(in: 0..<1)
        if roll < 0.03, let d = legendary.randomElement() {
            dex = d
        } else if roll < 0.65, let d = local.randomElement() {
            dex = d
        } else {
            dex = others.randomElement() ?? 25
        }
        return (dex, Dex.hasShiny(dex) && Int.random(in: 0..<64) == 0)
    }

    static func withTimeout<T: Sendable>(_ seconds: Double, _ op: @escaping @Sendable () async throws -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { try? await op() }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: playing

    func fight(now: Date) {
        guard phase == .intro else { return }
        phase = .fight
        fightSince = now
        nextFoeAttack = now.addingTimeInterval(1.6)
    }

    private func roll() -> Double { Double.random(in: 0.85...1.15) }

    /// Its own type's moves hit harder (the games' STAB, tamed).
    private static func stab(_ m: Move, _ f: Fighter) -> Double { f.types.contains(m.type) ? 1.25 : 1 }

    func tackle(now: Date) {
        guard phase == .fight, let me, let foe,
              now.timeIntervalSince(lastTackle) >= Self.tackleCooldown,
              now.timeIntervalSince(dodgeAt) > 0.3 else { return }
        lastTackle = now
        tackles += 1
        let m = me.quick
        let (eff, raw) = MoveBook.effect(m, on: foe.types)
        let crit = Int.random(in: 0..<16) == 0
        let dmg = max(1, foe.maxHP / 26 * pow(me.atk / max(1, foe.def), 0.6) * pow(Double(m.power) / 45, 0.5)
                      * eff * Self.stab(m, me) * (crit ? 1.5 : 1) * roll())
        // say how well it works now and then, not on every tap
        let note = crit || (raw != 1 && now.timeIntervalSince(lastEffectNote) > 3)
        hit(foe: true, move: m, dmg: dmg, raw: raw, crit: crit, strong: false, note: note, now: now)
        charge = min(1, charge + Self.chargePerTackle)
        Haptics.play(2)
    }

    func special(now: Date) {
        guard phase == .fight, charge >= 1, let me, let foe else { return }
        charge = 0
        specials += 1
        lastSpecial = now
        lastTackle = now
        let m = me.strong
        let (eff, raw) = MoveBook.effect(m, on: foe.types)
        let crit = Int.random(in: 0..<16) == 0
        let dmg = max(3, foe.maxHP / 26 * 3 * pow(Double(m.power) / 70, 0.5) * pow(me.atk / max(1, foe.def), 0.6)
                      * eff * Self.stab(m, me) * (crit ? 1.5 : 1) * roll())
        flashColour = TypeChart.colour(m.type)
        message = ("\(me.name) used \(m.name)!", now)
        hit(foe: true, move: m, dmg: dmg, raw: raw, crit: crit, strong: true, note: true, now: now)
        Haptics.play(4)
    }

    /// A move used: its effect starts now; the damage lands when it reaches.
    private func hit(foe onFoe: Bool, move m: Move, dmg: Double, raw: Double, crit: Bool, strong: Bool, note: Bool, now: Date) {
        let s = Strike(move: m, byMe: onFoe, at: now, strong: strong)
        strikes.removeAll { now.timeIntervalSince($0.at) > $0.length }
        strikes.append(s)
        let impact = now.addingTimeInterval(s.impact)
        if onFoe { foeHurtAt = impact } else { myHurtAt = impact }
        pending.append((impact, onFoe, dmg))
        popups.append(Popup(text: "-\(Int(dmg.rounded()))", at: impact, onFoe: onFoe,
                            color: onFoe ? (strong ? Color(hex: 0xF7D84A) : .white) : Color(hex: 0xFF8A80), big: strong))
        if note {
            lastEffectNote = now
            let later = impact.addingTimeInterval(0.25)
            if crit {
                popups.append(Popup(text: "Critical hit!", at: later, onFoe: onFoe, color: Color(hex: 0xFFB060)))
            } else if raw > 1 {
                popups.append(Popup(text: "Super effective!", at: later, onFoe: onFoe, color: Color(hex: 0xF7D84A)))
            } else if raw < 1 {
                popups.append(Popup(text: raw == 0 ? "Barely any effect…" : "Not very effective…", at: later,
                                    onFoe: onFoe, color: Color(hex: 0xC8CCD8)))
            }
        }
    }

    /// Damage reaching its target.
    private func land(now: Date) {
        let due = pending.filter { $0.at <= now }
        guard !due.isEmpty else { return }
        pending.removeAll { $0.at <= now }
        for d in due {
            guard phase == .fight else { return }
            if d.onFoe {
                foeHP = max(0, foeHP - d.dmg)
                if foeHP <= 0 { finish(.won, now: d.at) }
            } else {
                myHP = max(0, myHP - d.dmg)
                Haptics.play(7)
                if myHP <= 0 { finish(.lost, now: d.at) }
            }
        }
    }

    /// The wild one's next move: mostly its lighter ones, now and then its best.
    private func chooseFoeMove(_ foe: Fighter) -> Move {
        if Double.random(in: 0..<1) < 0.3 || foe.moves.count == 1 { return foe.strong }
        return foe.moves.filter { $0 != foe.strong }.randomElement() ?? foe.quick
    }

    func banner(now: Date) -> String? {
        guard let (m, at) = message, now.timeIntervalSince(at) < 1.6 else { return nil }
        return m
    }

    // MARK: catching

    /// The chance an Ultra Ball catches it now: the games' formula, a =
    /// (3·maxHP − 2·HP) · rate · ball / (3·maxHP), out of 255. The species' catch
    /// rate goes by how rare it is; an Ultra Ball counts double.
    func catchChance() -> Double {
        guard let foe else { return 0 }
        let rate: Double
        switch Dex.rarity(foe.dex) {
        case Int(TP_RARITY_LEGENDARY): rate = 6
        case Int(TP_RARITY_RARE): rate = 45
        case Int(TP_RARITY_EVO): rate = 90
        default: rate = 190
        }
        let m = foe.maxHP, h = max(1, foeHP)
        let a = (3 * m - 2 * h) * rate * 2 / (3 * m)
        return min(1, a / 255)
    }

    func throwBall(now: Date) {
        guard phase == .fight, ballsLeft > 0, foeHP > 0 else { return }
        ballsLeft -= 1
        warnAt = nil   // it can't attack from inside the ball
        // as in the games: four checks, each passing with chance^(1/4); the
        // ball wobbles once per check passed (at most three), all four catch it
        let q = pow(catchChance(), 0.25)
        var passed = 0
        while passed < 4 && Double.random(in: 0..<1) < q { passed += 1 }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments   // screenshots: -passes 0…4
        if let i = args.firstIndex(of: "-passes"), i + 1 < args.count, let n = Int(args[i + 1]) { passed = n }
        #endif
        toss = Toss(at: now, wobbles: min(3, passed), caught: passed == 4)
        wobbleBuzzed = 0
        phase = .catching
        Haptics.play(9)
    }

    private func tickCatch(now: Date) {
        guard var toss, let foe else { return }
        let t = now.timeIntervalSince(toss.at)
        // a tap on the wrist with each wobble
        let w = Int(max(0, t - Toss.wobbleStart) / Toss.wobbleGap) + (t >= Toss.wobbleStart ? 1 : 0)
        if w > wobbleBuzzed && w <= toss.wobbles { wobbleBuzzed = w; Haptics.play(1) }
        let decide = toss.decideAfter
        if t >= decide && !toss.told {
            toss.told = true
            self.toss = toss
            if toss.caught {
                game?.recordCatch(species: foe.dex, level: foe.level, shiny: foe.shiny)
                Haptics.play(4)
            } else {
                Haptics.play(7)
            }
        }
        if toss.caught {
            if t >= decide + 0.8 && phase == .catching { finish(.caught, now: now) }
        } else if t >= decide + 1.2 {
            if ballsLeft > 0 {
                self.toss = nil
                phase = .fight
                nextFoeAttack = now.addingTimeInterval(1.8)
            } else {
                self.toss = nil
                fleeAt = now
                finish(.fled, now: now)
            }
        }
    }

    /// The game's line for how the throw went.
    func catchMessage(now: Date) -> String? {
        guard let toss, let foe, result == nil else { return nil }
        let t = now.timeIntervalSince(toss.at)
        guard t >= toss.decideAfter else { return nil }
        if toss.caught { return "Gotcha! \(foe.name) was caught!" }
        return ["Oh no! The Pokémon broke free!", "Aww! It appeared to be caught!",
                "Aargh! Almost had it!", "Gah! It was so close, too!"][toss.wobbles]
    }

    func dodge(now: Date, toward dx: CGFloat) {
        guard phase == .fight, now.timeIntervalSince(dodgeAt) > 0.5 else { return }
        dodgeAt = now
        dodgeDir = dx >= 0 ? 1 : -1
        Haptics.play(9)
    }

    func tick(now: Date) {
        popups.removeAll { now.timeIntervalSince($0.at) > 1.1 }
        strikes.removeAll { now.timeIntervalSince($0.at) > $0.length }
        if phase == .catching { tickCatch(now: now); return }
        land(now: now)
        guard phase == .fight, let me, let foe else { return }
        if warnAt == nil, now >= nextFoeAttack {
            warnAt = now
            foeNext = chooseFoeMove(foe)
            Haptics.play(8)
        }
        if let w = warnAt, now.timeIntervalSince(w) >= Self.warnLength {
            warnAt = nil
            foeStrikeAt = now
            let m = foeNext ?? foe.quick
            message = ("The wild \(foe.name) used \(m.name)!", now)
            // a dodge from just before the warning up to the hit avoids it
            if dodgeAt.timeIntervalSince(w) > -0.15 {
                let s = Strike(move: m, byMe: false, at: now, strong: false)
                strikes.append(s)
                popups.append(Popup(text: "Dodged!", at: now.addingTimeInterval(s.impact), onFoe: false, color: Color(hex: 0x9FE0FF)))
            } else {
                let (eff, raw) = MoveBook.effect(m, on: me.types)
                let strong = m == foe.strong && foe.moves.count > 1
                let dmg = max(1, me.maxHP / 5.5 * pow(foe.atk / max(1, me.def), 0.6) * pow(Double(m.power) / 55, 0.5)
                              * eff * Self.stab(m, foe) * roll())
                hit(foe: false, move: m, dmg: dmg, raw: raw, crit: false, strong: strong, note: raw != 1, now: now)
            }
            let pace = pow(me.spe / max(1, foe.spe), 0.4)
            nextFoeAttack = now.addingTimeInterval(min(3.5, max(1.3, 2.3 * pace * Double.random(in: 0.8...1.2))))
        }
    }

    private func finish(_ end: Phase, now: Date) {
        guard phase == .fight || phase == .catching, let game, let me, let foe else { return }
        phase = end
        warnAt = nil
        let good = end == .won || end == .caught
        let gain = game.trainStrength(tackles + specials * 4 + (good ? 16 : 0))
        let maxed = game.state.trAtk >= 100
        switch end {
        case .won:
            result = Result(title: "The wild \(foe.name) fainted!", gain: gain, maxed: maxed, at: now)
        case .caught:
            result = Result(title: "Gotcha! \(foe.name) was caught!",
                            note: LinkConfig.isConfigured ? "It goes to a PC box in your game on the next sync."
                                                          : "It goes to a PC box in your game once TamaPoke Link is set up.",
                            gain: gain, maxed: maxed, at: now.addingTimeInterval(-0.3))   // after the stars
        case .fled:
            result = Result(title: "The wild \(foe.name) fled!", gain: gain, maxed: maxed, at: now.addingTimeInterval(-0.3))
        default:
            result = Result(title: "\(me.name) fainted…", gain: gain, maxed: maxed, at: now)
        }
        if end == .won || end == .lost {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Haptics.play(end == .won ? 6 : 7) }
        }
    }

    #if DEBUG
    func autoplay(now: Date) {
        if phase == .intro, now.timeIntervalSince(introAt) > 2 { fight(now: now) }
        if phase == .fight {
            if let foe, foeHP / foe.maxHP < 0.45, ProcessInfo.processInfo.arguments.contains("-passes") {
                throwBall(now: now)
            } else if charge >= 1 { special(now: now) } else if Int.random(in: 0..<4) == 0 { tackle(now: now) }
        }
    }
    #endif

    // MARK: what the view draws

    func isWarning(now: Date) -> Bool {
        guard let w = warnAt else { return false }
        return Int(now.timeIntervalSince(w) * 8) % 2 == 0
    }

    func hurtFlash(now: Date) -> Double { max(0, 1 - now.timeIntervalSince(myHurtAt) / 0.35) * (now >= myHurtAt ? 1 : 0) }
    func specialFlash(now: Date) -> Double {
        let t = now.timeIntervalSince(lastSpecial) - Self.lungeLength / 2
        return t >= 0 ? max(0, 1 - t / 0.2) : 0
    }

    /// Slide in at the intro; a sine bump toward `to` while lunging.
    private static func lunge(_ t: Double, from: CGPoint, to: CGPoint, reach: CGFloat) -> CGSize {
        guard t >= 0, t < lungeLength else { return .zero }
        let k = sin(t / lungeLength * .pi) * reach
        return CGSize(width: (to.x - from.x) * k, height: (to.y - from.y) * k)
    }

    private func introSlide(now: Date, from side: CGFloat) -> CGSize {
        let t = min(1, now.timeIntervalSince(introAt) / 0.6)
        return CGSize(width: side * (1 - t) * (1 - t) * 160, height: 0)
    }

    private func faint(_ p: inout Pose, now: Date) {
        guard let r = result else { return }
        let t = now.timeIntervalSince(r.at)
        guard t >= 0 else { return }
        p.action = .hurt
        p.since = r.at
        p.offset.height += CGFloat(min(1, t / 0.7)) * 24
        p.opacity = max(0, 1 - t / 0.7)
    }

    func foePose(now: Date, from: CGPoint, toward: CGPoint) -> Pose {
        var p = Pose()
        p.offset = introSlide(now: now, from: 1)
        if let w = warnAt {   // winds up: leans back, tinted
            p.offset.width += 4 * CGFloat(min(1, now.timeIntervalSince(w) / 0.3))
            p.tint = Color(red: 1, green: 0.8, blue: 0.8)
        }
        let strike = now.timeIntervalSince(foeStrikeAt)
        if strike >= 0 && strike < 0.5 {
            p.action = .attack
            p.since = foeStrikeAt
            let l = Self.lunge(strike, from: from, to: toward, reach: 0.3)
            p.offset.width += l.width; p.offset.height += l.height
        }
        let hurt = now.timeIntervalSince(foeHurtAt)
        if hurt >= 0 && hurt < 0.3 {
            p.action = .hurt
            p.since = foeHurtAt
            p.offset.width += (Int(hurt * 30) % 2 == 0 ? 2 : -2)
            p.opacity = Int(hurt * 20) % 2 == 0 ? 1 : 0.5
        }
        if phase == .won { faint(&p, now: now) }
        if let toss {   // into the ball as red light, and out again if it breaks free
            let t = now.timeIntervalSince(toss.at)
            if t >= Toss.flight {
                let decide = toss.decideAfter
                if toss.caught || t < decide {
                    let a = min(1, (t - Toss.flight) / (Toss.absorbEnd - Toss.flight))
                    p.scale = CGFloat(1 - a)
                    p.tint = Color(red: 1, green: 0.45, blue: 0.4)
                    p.opacity = 1 - a * 0.5
                    if a >= 1 { p.opacity = 0 }
                } else {
                    let a = min(1, (t - decide) / 0.3)
                    p.scale = CGFloat(a)
                    p.action = .hurt
                    p.since = toss.at.addingTimeInterval(decide)
                }
            }
        }
        if phase == .caught { p.opacity = 0 }
        if let f = fleeAt {   // runs off
            let t = now.timeIntervalSince(f)
            p.offset.width += CGFloat(t * t) * 260
            p.opacity = max(0, 1 - t / 0.8)
        }
        return p
    }

    func mePose(now: Date, from: CGPoint, toward: CGPoint) -> Pose {
        var p = Pose()
        p.offset = introSlide(now: now, from: -1)
        let t = now.timeIntervalSince(lastTackle)
        if t >= 0 && t < 0.45 {
            p.action = .attack
            p.since = lastTackle
            let l = Self.lunge(t, from: from, to: toward, reach: now.timeIntervalSince(lastSpecial) < 0.45 ? 0.55 : 0.35)
            p.offset = CGSize(width: p.offset.width + l.width, height: p.offset.height + l.height)
        }
        let d = now.timeIntervalSince(dodgeAt)
        if d >= 0 && d < 0.45 {
            p.offset.width += dodgeDir * CGFloat(sin(d / 0.45 * .pi)) * 30
        }
        let hurt = now.timeIntervalSince(myHurtAt)
        if hurt >= 0 && hurt < 0.35 {
            p.action = .hurt
            p.since = myHurtAt
            p.offset.width += (Int(hurt * 30) % 2 == 0 ? 2 : -2)
        }
        if phase == .lost { faint(&p, now: now) }
        return p
    }
}

/// An Ultra Ball: black top with the yellow H, white bottom, the band and button.
struct UltraBall: View {
    var lightOff = false

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let ink = Color(hex: 0x24242C)
            let ball = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(ball, with: .color(.white))
            var top = ctx
            top.clip(to: ball)
            top.fill(Path(CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: r)), with: .color(Color(hex: 0x33333D)))
            let bar = r * 0.34
            for side in [-1.0, 1.0] {
                top.fill(Path(CGRect(x: c.x + CGFloat(side) * r * 0.58 - bar / 2, y: c.y - r, width: bar, height: r)),
                         with: .color(Color(hex: 0xF2C230)))
            }
            top.fill(Path(CGRect(x: c.x - r, y: c.y - r * 0.11, width: 2 * r, height: r * 0.22)), with: .color(ink))
            let b = r * 0.34
            let button = Path(ellipseIn: CGRect(x: c.x - b, y: c.y - b, width: 2 * b, height: 2 * b))
            ctx.fill(button, with: .color(lightOff ? Color(hex: 0xBDBDC6) : .white))
            ctx.stroke(button, with: .color(ink), lineWidth: max(1, r * 0.14))
            ctx.stroke(ball, with: .color(ink), lineWidth: max(1, r * 0.12))
        }
    }
}
