import SwiftUI

/// Training as a wild battle: a random Pokémon appears, you tap to tackle it,
/// fill a charge meter for a special attack, and swipe to dodge its attacks
/// (it warns with a "!" first). Trains STRENGTH through the engine's training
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
            if battle.isWarning(now: now) {
                Text("!")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: 0xF7D84A))
                    .shadow(color: .black, radius: 0, x: 1, y: 1)
                    .position(x: foeAt.x + 22, y: foeAt.y - 46)
            }
            sprite(me, pose: battle.mePose(now: now, from: meAt, toward: foeAt), at: meAt, k: base, now: now)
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
            .position(x: feet.x + pose.offset.width, y: centreY + pose.offset.height)
    }

    // MARK: text, bars, buttons

    @ViewBuilder
    private func overlay(size: CGSize, now: Date) -> some View {
        switch battle.phase {
        case .searching:
            VStack(spacing: 6) {
                ProgressView()
                Text("Looking for wild Pokémon…").font(.footnote)
            }
            .padding(10)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
        case .intro:
            if let foe = battle.foe {
                VStack(spacing: 6) {
                    Text("A wild \(foe.shiny ? "shiny " : "")\(foe.name) appeared!")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                    HStack(spacing: 6) {
                        Button("Run") { dismiss() }.tint(.gray)
                        Button("Fight") { battle.fight(now: .now) }.tint(Color(hex: 0xE8503A))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(8)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        case .fight, .won, .lost:
            hud(size: size, now: now)
            if let r = battle.result, now.timeIntervalSince(r.at) > 1.1 {
                resultCard(r)
            }
        }
    }

    private func hud(size: CGSize, now: Date) -> some View {
        ZStack {
            if let foe = battle.foe {
                statBox(name: foe.name, level: foe.level, hp: battle.foeHP, maxHP: foe.maxHP, showNumbers: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, size.height * 0.13)
                    .padding(.leading, 8)
            }
            if let me = battle.me {
                statBox(name: me.name, level: me.level, hp: battle.myHP, maxHP: me.maxHP, showNumbers: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.bottom, size.height * 0.07)
                    .padding(.trailing, 8)
            }
            chargeButton(now: now)
                .position(x: size.width * 0.15, y: size.height * 0.5)
            if battle.phase == .fight, let since = battle.fightSince, now.timeIntervalSince(since) < 2.5 {
                Text("Tap: tackle · Swipe: dodge")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule())
                    .position(x: size.width / 2, y: size.height * 0.64)
            }
            Color.red.opacity(battle.hurtFlash(now: now) * 0.35).allowsHitTesting(false)
            Color.white.opacity(battle.specialFlash(now: now) * 0.7).allowsHitTesting(false)
        }
    }

    private func statBox(name: String, level: Int, hp: Double, maxHP: Double, showNumbers: Bool) -> some View {
        let f = max(0, min(1, hp / maxHP))
        let color = f > 0.5 ? Color(hex: 0x58C858) : f > 0.2 ? Color(hex: 0xF0C030) : Color(hex: 0xE8503A)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(name).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Text("Lv\(level)").foregroundStyle(.secondary)
            }
            .font(.system(size: 11, weight: .bold, design: .rounded))
            Capsule().fill(.black.opacity(0.5))
                .overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(color).frame(width: g.size.width * f) }
                }
                .frame(height: 5)
                .animation(.easeOut(duration: 0.3), value: f)
            if showNumbers {
                Text("\(Int(max(0, hp).rounded(.up)))/\(Int(maxHP))")
                    .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(width: 96)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }

    /// The special attack: fills with every tackle; tap it when full.
    private func chargeButton(now: Date) -> some View {
        let full = battle.charge >= 1
        let pulse = full ? 1 + 0.08 * sin(now.timeIntervalSinceReferenceDate * 8) : 1
        return Button {
            battle.special(now: .now)
        } label: {
            ZStack {
                Circle().fill(full ? Color(hex: 0xF0A030) : .black.opacity(0.5))
                Circle().trim(from: 0, to: min(1, battle.charge))
                    .stroke(Color(hex: 0xF7D84A), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "bolt.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(full ? .white : .white.opacity(0.4))
            }
            .frame(width: 34, height: 34)
            .scaleEffect(pulse)
        }
        .buttonStyle(.plain)
        .disabled(!full || battle.phase != .fight)
    }

    private func resultCard(_ r: Battle.Result) -> some View {
        VStack(spacing: 6) {
            Text(r.title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
            Text(r.gain > 0 ? "STRENGTH +\(r.gain)" : r.maxed ? "STRENGTH is maxed out" : "Not enough hits to train")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button("Done") { dismiss() }
                if game.canCare && game.state.energy >= 10 {
                    Button("Again") { Task { await battle.start(game: game) } }
                        .tint(Color(hex: 0xE8503A))
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 8)
    }
}

// MARK: - the battle's rules and clock

@MainActor
final class Battle: ObservableObject {
    enum Phase { case searching, intro, fight, won, lost }

    struct Fighter {
        let dex: Int
        let name: String
        let level: Int
        let shiny: Bool
        let maxHP: Double
        let atk: Double, def: Double, spe: Double
        let sprites: SpriteSet
        var idle: SpriteAnimation { sprites.animation(.idle)! }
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
    }

    struct Result { let title: String; let gain: Int; let maxed: Bool; let at: Date }

    @Published private(set) var phase: Phase = .searching
    @Published private(set) var me: Fighter?
    @Published private(set) var foe: Fighter?
    @Published private(set) var myHP = 0.0
    @Published private(set) var foeHP = 0.0
    @Published private(set) var charge = 0.0
    @Published private(set) var popups: [Popup] = []
    @Published private(set) var result: Result?
    @Published private(set) var biome = 0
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
        warnAt = nil
        nextFoeAttack = .distantFuture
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
        guard let mine = me else { return }
        myHP = mine.maxHP

        // a random wild Pokémon; if its sprite can't be fetched in time, one of the bundled ones
        let pick = Self.pickFoe(near: biome, avoiding: myDex)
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

    func tackle(now: Date) {
        guard phase == .fight, let me, let foe,
              now.timeIntervalSince(lastTackle) >= Self.tackleCooldown,
              now.timeIntervalSince(dodgeAt) > 0.3 else { return }
        lastTackle = now
        tackles += 1
        let dmg = max(1, foe.maxHP / 26 * pow(me.atk / max(1, foe.def), 0.6) * roll())
        hitFoe(dmg, now: now, big: false)
        charge = min(1, charge + Self.chargePerTackle)
        Haptics.play(2)
    }

    func special(now: Date) {
        guard phase == .fight, charge >= 1, let me, let foe else { return }
        charge = 0
        specials += 1
        lastSpecial = now
        lastTackle = now
        let dmg = max(3, foe.maxHP / 26 * 3.5 * pow(me.atk / max(1, foe.def), 0.6) * roll())
        hitFoe(dmg, now: now, big: true)
        Haptics.play(4)
    }

    private func hitFoe(_ dmg: Double, now: Date, big: Bool) {
        let impact = now.addingTimeInterval(Self.lungeLength / 2)
        foeHurtAt = impact
        foeHP = max(0, foeHP - dmg)
        popups.append(Popup(text: "-\(Int(dmg.rounded()))", at: impact, onFoe: true,
                            color: big ? Color(hex: 0xF7D84A) : .white, big: big))
        if foeHP <= 0 { end(won: true, now: impact) }
    }

    func dodge(now: Date, toward dx: CGFloat) {
        guard phase == .fight, now.timeIntervalSince(dodgeAt) > 0.5 else { return }
        dodgeAt = now
        dodgeDir = dx >= 0 ? 1 : -1
        Haptics.play(9)
    }

    func tick(now: Date) {
        popups.removeAll { now.timeIntervalSince($0.at) > 1 }
        guard phase == .fight, let me, let foe else { return }
        if warnAt == nil, now >= nextFoeAttack {
            warnAt = now
            Haptics.play(8)
        }
        if let w = warnAt, now.timeIntervalSince(w) >= Self.warnLength {
            warnAt = nil
            foeStrikeAt = now
            // a dodge from just before the warning up to the hit avoids it
            if dodgeAt.timeIntervalSince(w) > -0.15 {
                popups.append(Popup(text: "Dodged!", at: now, onFoe: false, color: Color(hex: 0x9FE0FF)))
            } else {
                let dmg = max(1, me.maxHP / 5.5 * pow(foe.atk / max(1, me.def), 0.6) * roll())
                myHP = max(0, myHP - dmg)
                myHurtAt = now.addingTimeInterval(Self.lungeLength / 2)
                popups.append(Popup(text: "-\(Int(dmg.rounded()))", at: myHurtAt, onFoe: false, color: Color(hex: 0xFF8A80)))
                Haptics.play(7)
                if myHP <= 0 { end(won: false, now: myHurtAt); return }
            }
            let pace = pow(me.spe / max(1, foe.spe), 0.4)
            nextFoeAttack = now.addingTimeInterval(min(3.5, max(1.3, 2.3 * pace * Double.random(in: 0.8...1.2))))
        }
    }

    private func end(won: Bool, now: Date) {
        guard phase == .fight, let game, let me, let foe else { return }
        phase = won ? .won : .lost
        warnAt = nil
        let gain = game.trainStrength(tackles + specials * 4 + (won ? 16 : 0))
        result = Result(title: won ? "The wild \(foe.name) fainted!" : "\(me.name) fainted…", gain: gain, maxed: game.state.trAtk >= 100, at: now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Haptics.play(won ? 6 : 7) }
    }

    #if DEBUG
    func autoplay(now: Date) {
        if phase == .intro, now.timeIntervalSince(introAt) > 2 { fight(now: now) }
        if phase == .fight {
            if charge >= 1 { special(now: now) } else if Int.random(in: 0..<4) == 0 { tackle(now: now) }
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
