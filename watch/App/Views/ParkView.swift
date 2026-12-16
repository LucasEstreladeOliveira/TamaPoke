import SwiftUI

/// The park: the whole team out together on a meadow. Each Pokémon wanders
/// about, stops to look around, walks over to a teammate to say hello, and naps
/// if it's asleep; eggs sit in the grass. You can join in:
/// - tap one and it turns to you, hops and shows its name;
/// - hold one (or drag it) to pick it up, carry it anywhere and set it down;
/// - tap the grass to whistle the nearest one over; tap twice to call everyone;
/// - toss a Poké Ball or a berry from the tray (drag it to aim, or tap to throw):
///   everyone awake races for it, and the winner plays with the ball (joy, bond)
///   or eats the berry (GameStore.parkTreat).
struct ParkView: View {
    @EnvironmentObject var game: GameStore
    @Environment(\.isLuminanceReduced) private var dimmed
    @StateObject private var park = Park()
    @ObservedObject private var wardrobe = Wardrobe.shared

    @State private var press: Press?
    @State private var lastGrassTap: (at: Date, p: CGPoint)?
    @State private var aiming: (item: Park.Toy, at: CGPoint)?
    @State private var openedAt = Date()

    /// A finger on the field: on a Pokémon it becomes a pick-up (held still, or
    /// dragged); on the grass, a whistle.
    struct Press {
        let start: CGPoint
        let at: Date
        let id: Int?
        var moved = false
        var lifting = false
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation(minimumInterval: 1.0 / 15, paused: dimmed)) { tl in
                let now = tl.date
                let field = ParkField(size: size)
                let snaps = park.snapshots(now: now)
                let item = park.item(now: now)
                ZStack {
                    SceneBackground(biome: 0, date: now, lightsOff: false, groundLine: Fetch.horizon)
                    ForEach(park.whistles(now: now)) { w in whistle(w.spot, since: now.timeIntervalSince(w.at), field) }
                    ForEach(snaps.filter { item == nil || $0.z > item!.z }) { s in walker(s, field, now: now) }
                    if let item { toyView(item, field) }
                    ForEach(snaps.filter { item != nil && $0.z <= item!.z }) { s in walker(s, field, now: now) }
                    if let aiming { aimView(aiming.item, at: aiming.at, field, now: now) }
                    if park.loading && snaps.isEmpty {
                        ProgressView()
                    } else if !park.loading && snaps.isEmpty {
                        BWMessage(text: "Your team's sprites aren't downloaded yet.").padding()
                    }
                    hud(size: size, now: now)
                    if !snaps.isEmpty { tray(field) }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .coordinateSpace(name: "park")
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in touch(v, field) }
                    .onEnded { v in release(v, field) })
            }
        }
        .ignoresSafeArea()
        .task {
            park.onTreat = { [weak game] slot, toy in game?.parkTreat(slot: slot, berry: toy.berry) }
            park.nameOf = { [weak game] s in game?.name(of: s) ?? Dex.name(Int(s.species)) }
            await park.start(team: team)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-parkdemo") { await park.demo() }
            #endif
        }
        .task(id: dimmed) {
            guard !dimmed else { return }
            while !Task.isCancelled {
                park.think(now: .now)
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    /// Every slot, with the active pet's live state (the team copy can lag it).
    private var team: [PetState] {
        game.team.indices.map { $0 == game.activeSlot ? game.state : game.team[$0] }
    }

    // MARK: touching the field

    /// Lifted Pokémon hang a little below the finger.
    private static let carryDrop: CGFloat = 30

    private func touch(_ v: DragGesture.Value, _ f: ParkField) {
        if press == nil {
            let id = hit(v.startLocation, park.snapshots(now: .now), f)
            let p = Press(start: v.startLocation, at: Date(), id: id)
            press = p
            if let id {
                // held still: pick it up
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(0.3))
                    guard let cur = press, cur.at == p.at, !cur.lifting else { return }
                    lift(id, at: v.startLocation, f)
                }
            }
        }
        guard var p = press else { return }
        if !p.moved, hypot(v.translation.width, v.translation.height) > 10 {
            p.moved = true
            press = p
            // dragged: pick it up straight away
            if let id = p.id, !p.lifting { lift(id, at: v.location, f) }
        }
        if let id = press?.id, press?.lifting == true {
            park.carry(id, to: f.spot(at: CGPoint(x: v.location.x, y: v.location.y + Self.carryDrop)),
                       lift: Self.carryDrop * 0.8)
        }
    }

    private func lift(_ id: Int, at p: CGPoint, _ f: ParkField) {
        guard var cur = press, cur.id == id else { return }
        cur.lifting = true
        press = cur
        park.pickUp(id, now: .now)
        park.carry(id, to: f.spot(at: CGPoint(x: p.x, y: p.y + Self.carryDrop)), lift: Self.carryDrop * 0.8)
        Haptics.play(9)
    }

    private func release(_ v: DragGesture.Value, _ f: ParkField) {
        defer { press = nil }
        guard let p = press else { return }
        if p.lifting, let id = p.id {
            park.drop(id, now: .now)
            Haptics.play(8)
            return
        }
        guard !p.moved else { return }
        if let id = p.id {
            park.tapped(id, now: .now)
            return
        }
        // the grass: whistle; a second tap close by calls everyone
        guard v.location.y > f.size.height * Fetch.horizon else { return }
        let spot = f.spot(at: v.location)
        let now = Date()
        if let last = lastGrassTap, now.timeIntervalSince(last.at) < 0.45,
           hypot(last.p.x - v.location.x, last.p.y - v.location.y) < 60 {
            park.call(to: spot, everyone: true, now: now)
            lastGrassTap = nil
        } else {
            park.call(to: spot, everyone: false, now: now)
            lastGrassTap = (now, v.location)
        }
        Haptics.play(1)
    }

    // MARK: the tray

    private var itemSize: CGFloat { BW.compact ? 26 : 40 }

    private func tray(_ f: ParkField) -> some View {
        HStack(spacing: BW.compact ? 4 : 8) {
            ForEach(Park.Toy.allCases, id: \.self) { t in
                toyIcon(t)
                    .frame(width: itemSize, height: itemSize)
                    .padding(BW.compact ? 3 : 5)
                    .opacity(aiming?.item == t || park.busy(t) ? 0.3 : 1)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("park"))
                        .onChanged { v in
                            guard !park.busy(t) else { return }
                            if aiming == nil { Haptics.play(1) }
                            aiming = (t, v.location)
                        }
                        .onEnded { v in
                            aiming = nil
                            guard !park.busy(t) else { return }
                            let moved = hypot(v.translation.width, v.translation.height)
                            let from = f.spot(at: CGPoint(x: v.startLocation.x, y: f.size.height))
                            if moved < 10 {
                                // a tap: somewhere out in the middle of the park
                                park.toss(t, from: from, to: Park.Spot(x: .random(in: -0.5...0.5), z: .random(in: 0.3...0.65)), now: .now)
                            } else if v.location.y > f.size.height * Fetch.horizon {
                                park.toss(t, from: from, to: f.spot(at: v.location), now: .now)
                            } else {
                                return   // let go up in the sky: put back
                            }
                            Haptics.play(9)
                        })
                    .accessibilityElement()
                    .accessibilityLabel("Toss the \(t.name)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        park.toss(t, from: Park.Spot(x: 0, z: -0.1), to: Park.Spot(x: 0, z: 0.45), now: .now)
                    }
            }
        }
        .padding(.horizontal, BW.compact ? 5 : 8)
        .padding(.vertical, BW.compact ? 1 : 3)
        .bwPanel(.dark, radius: BW.compact ? 12 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: BW.compact ? .bottom : .bottomTrailing)
        .padding(.bottom, BW.compact ? 6 : 14)
        .padding(.trailing, BW.compact ? 0 : 14)
    }

    @ViewBuilder
    private func toyIcon(_ t: Park.Toy) -> some View {
        switch t {
        case .ball: Ball().padding(2)
        case .berry: ItemImage(food: .berry(Park.Toy.treatBerry))
        }
    }

    /// The toy at the finger and the ring where it will land.
    private func aimView(_ t: Park.Toy, at p: CGPoint, _ f: ParkField, now: Date) -> some View {
        let onGrass = p.y > f.size.height * Fetch.horizon
        let spot = f.spot(at: p)
        let g = f.ground(z: spot.z, x: spot.x)
        let s = f.scale(spot.z)
        let pulse = 1 + 0.08 * CGFloat(sin(now.timeIntervalSinceReferenceDate * 6))
        return ZStack {
            if onGrass {
                Ellipse().stroke(BW.rim, lineWidth: 4)
                    .overlay(Ellipse().stroke(BW.cursor, lineWidth: 2))
                    .overlay(Ellipse().fill(BW.cursor.opacity(0.25)))
                    .frame(width: 56 * s * pulse, height: 18 * s * pulse)
                    .position(g)
            }
            toyIcon(t)
                .frame(width: itemSize * 1.2, height: itemSize * 1.2)
                .shadow(color: .black.opacity(0.35), radius: 0, x: 2, y: 3)
                .position(x: p.x, y: p.y - itemSize)
        }
        .allowsHitTesting(false)
    }

    // MARK: drawing

    private func hud(size: CGSize, now: Date) -> some View {
        VStack {
            if let b = park.banner(now: now) {
                label(b)
            } else if now.timeIntervalSince(openedAt) < 5, !park.loading {
                label(BW.compact ? "Tap the grass to call" : "Tap the grass to call · hold one to pick it up", small: true)
            }
            Spacer()
        }
        .padding(.top, size.height * (BW.compact ? 0.13 : 0.1))
        .allowsHitTesting(false)
    }

    private func label(_ text: String, small: Bool = false) -> some View {
        Text(text)
            .font(.bw(BW.compact ? 12 : (small ? 14 : 16), small ? .semibold : .bold))
            .lineLimit(1).minimumScaleFactor(0.7)
            .bwText()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .bwPanel(radius: 9)
            .padding(.horizontal, 10)
    }

    /// Where you whistled: a ring spreading on the grass and a note.
    private func whistle(_ spot: Park.Spot, since t: Double, _ f: ParkField) -> some View {
        let g = f.ground(z: spot.z, x: spot.x)
        let s = f.scale(spot.z)
        let u = CGFloat(min(1, t / 0.8))
        return ZStack {
            Ellipse().stroke(.white.opacity(Double(0.8 * (1 - u))), lineWidth: 2)
                .frame(width: (20 + 50 * u) * s, height: (7 + 16 * u) * s)
                .position(g)
            Text("♪").font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: BW.rim, radius: 0, x: 1, y: 1)
                .position(x: g.x + 6, y: g.y - 12 - 22 * u)
                .opacity(Double(1 - u))
        }
        .allowsHitTesting(false)
    }

    private func toyView(_ it: Park.ItemSpot, _ f: ParkField) -> some View {
        let s = f.scale(it.z)
        let g = f.ground(z: it.z, x: it.x)
        let d = (BW.compact ? 18 : 26) * s
        return ZStack {
            Ellipse().fill(.black.opacity(0.25))
                .frame(width: d * 0.9, height: d * 0.3)
                .position(g)
            toyIcon(it.toy)
                .frame(width: d, height: d)
                .position(x: g.x, y: g.y - d / 2 - CGFloat(it.height) * s)
        }
        .allowsHitTesting(false)
    }

    /// How big a Pokémon is drawn at depth z: every one the same height, as on
    /// the home screen (a bit smaller, so six fit), shrinking smoothly with distance.
    private func zoom(_ idle: SpriteAnimation, _ f: ParkField, z: Double) -> CGFloat {
        PetStage.scale(for: idle, stageHeight: f.size.height) * 0.66 * f.scale(z)
    }

    private func walker(_ s: Park.Snapshot, _ f: ParkField, now: Date) -> some View {
        let feet = f.ground(z: s.z, x: s.x)
        let sc = f.scale(s.z)
        let up = s.lift
        // carried: it dangles and swings a little
        let swing = s.held ? sin(now.timeIntervalSinceReferenceDate * 5 + Double(s.id)) * 7 : 0
        var bodyTop = feet.y - 30 * sc
        let figure: AnyView
        if let anim = s.anim, let idle = s.idle {
            let k = zoom(idle, f, z: s.z)
            let centreY = feet.y - (CGFloat(idle.footRow) - idle.size.height / 2) * k
            // every frame shares the centre: the top of what's drawn now (lying down is lower)
            bodyTop = centreY + (CGFloat(anim.topRow) - anim.size.height / 2) * k
            // dressed as in the dressing room (not while lying asleep)
            let outfit = s.sleeping ? [] : game.outfit(slot: s.id)
            let centre = CGPoint(x: feet.x, y: centreY)
            let motion = outfit.isEmpty ? nil : OutfitMotion(idle: idle, anim: anim, t: s.t)
            figure = AnyView(ZStack {
                OutfitLayer(items: outfit.filter(\.behind), k: k, centre: centre, motion: motion)
                Image(decorative: anim.frame(at: s.t), scale: 1)
                    .resizable().interpolation(.none)
                    .frame(width: anim.size.width * k, height: anim.size.height * k)
                    .position(centre)
                OutfitLayer(items: outfit.filter { !$0.behind }, k: k, centre: centre, motion: motion)
            }
            .rotationEffect(.degrees(swing), anchor: UnitPoint(x: feet.x / max(1, f.size.width), y: bodyTop / max(1, f.size.height)))
            .offset(y: -up))
        } else {
            let w = 30 * sc * 1.6, h = 36 * sc * 1.6
            let wobble = sin(now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 600) * 2 + Double(s.id)) * 4
            bodyTop = feet.y - h
            figure = AnyView(
                EggShape(cracks: Int(s.state.eggCracks), rarity: Int(s.state.eggRarity), t: 0)
                    .frame(width: w, height: h)
                    .rotationEffect(.degrees(wobble + swing), anchor: .bottom)
                    .position(x: feet.x, y: feet.y - h / 2)
                    .offset(y: -up))
        }
        bodyTop -= up
        let shadow = 1 / (1 + up / 60)
        return ZStack {
            Ellipse().fill(.black.opacity(0.2 * Double(shadow)))
                .frame(width: 40 * sc * shadow, height: 11 * sc * shadow)
                .position(x: feet.x, y: feet.y)
            figure
            if s.sleeping {
                let p = (now.timeIntervalSinceReferenceDate + Double(s.id) * 0.7).truncatingRemainder(dividingBy: 2) / 2
                Text("z")
                    .font(.system(size: 9 + 5 * p, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(hex: 0xA9B8FF))
                    .shadow(color: .black, radius: 0, x: 1, y: 1)
                    .opacity(1 - p * 0.8)
                    .position(x: feet.x + 8 + 6 * p, y: bodyTop - 4 - 14 * p)
            }
            if let e = s.emote {
                Text(e)
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(e == "♥" ? Color(hex: 0xF0507A) : .black)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(.white, in: Circle())
                    .position(x: feet.x + 8 * sc, y: bodyTop - 9)
            }
            if s.showName {
                HStack(spacing: 3) {
                    if s.state.shiny && !s.state.isEgg { Image(systemName: "sparkles").foregroundStyle(.yellow) }
                    Text(game.name(of: s.state)).font(.bw(BW.compact ? 11 : 14)).bwText(.dark)
                    if !s.state.isEgg { BWTag(text: "Lv\(s.state.level)") }
                }
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 7).padding(.vertical, 2)
                .bwPanel(.dark, radius: 7)
                .position(x: min(max(feet.x, 50), f.size.width - 50), y: feet.y + 10)
            }
        }
    }

    /// The Pokémon under a touch: the nearest one (lowest on screen) whose body is there.
    private func hit(_ p: CGPoint, _ snaps: [Park.Snapshot], _ f: ParkField) -> Int? {
        var best: (Int, Double)?
        for s in snaps {
            let feet = f.ground(z: s.z, x: s.x)
            let sc = f.scale(s.z)
            let height: CGFloat = s.idle.map { CGFloat($0.footRow - $0.topRow) * zoom($0, f, z: s.z) } ?? 58 * sc
            let half = max(18, height * 0.55)
            let box = CGRect(x: feet.x - half, y: feet.y - height - 8 - s.lift, width: half * 2, height: height + 16)
            if box.contains(p), best == nil || s.z < best!.1 { best = (s.id, s.z) }
        }
        return best?.0
    }
}

/// The park's ground in perspective: depth z from 0 (near, low on the screen)
/// to 1 (far, at the horizon); x from -1 (left) to 1 (right). Wider and flatter
/// than the fetch field, so six Pokémon have room.
struct ParkField {
    let size: CGSize
    func scale(_ z: Double) -> CGFloat { 1 / (1 + 1.3 * CGFloat(z)) }
    /// The front of the park, clear of the toy tray.
    var near: CGFloat { size.height * (BW.compact ? 0.76 : 0.84) }
    func ground(z: Double, x: Double) -> CGPoint {
        let s = scale(z)
        let horizon = size.height * Fetch.horizon
        let far = scale(1)
        let depth = (s - far) / (1 - far)   // 1 near … 0 at the horizon
        return CGPoint(x: size.width / 2 + CGFloat(x) * size.width * 0.43 * (0.6 + 0.4 * s),
                       y: horizon + (near - horizon) * depth)
    }
    /// The spot in the park at a point on the screen (the inverse of `ground`),
    /// kept inside the park.
    func spot(at p: CGPoint) -> Park.Spot {
        let horizon = size.height * Fetch.horizon
        let far = scale(1)
        let depth = max(0, min(1, (p.y - horizon) / max(1, near - horizon)))
        let s = far + depth * (1 - far)
        let z = Double((1 / s - 1) / 1.3)
        let x = Double((p.x - size.width / 2) / max(1, size.width * 0.43 * (0.6 + 0.4 * s)))
        return Park.Spot(x: min(Park.xs.upperBound, max(Park.xs.lowerBound, x)),
                         z: min(Park.zs.upperBound, max(Park.zs.lowerBound, z)))
    }
}

/// What the park's Pokémon are up to.
@MainActor
final class Park: ObservableObject {
    struct Spot { var x: Double; var z: Double }

    /// What you can toss.
    enum Toy: CaseIterable {
        case ball, berry
        static let treatBerry = 1   // an Oran Berry
        var name: String { self == .ball ? "Poké Ball" : Berry.all[Self.treatBerry].name }
        var berry: Int? { self == .berry ? Self.treatBerry : nil }
    }

    /// Why it's walking somewhere: what to do on arriving.
    enum Errand: Equatable {
        case greet(Int)      // say hello to this one
        case called          // you whistled
        case chase(win: Bool) // the toss: to pick it up, or just to look
    }

    struct Walker {
        let id: Int
        var state: PetState
        var poses: [PetAction: [SpriteAnimation]]?
        var from: Spot
        var to: Spot
        var t0 = Date.distantPast
        var dur = 0.0
        var row = 0
        var speed = 0.3
        var hopAt: Date?
        var emote: (String, Date)?
        var nameUntil = Date.distantPast
        var nextThink = Date()
        var errand: Errand?
        var held = false
        var lift: CGFloat = 0          // how high it's held up (points)
        var dropAt: Date?              // let go: falling back down
        var dropFrom: CGFloat = 0

        func at(_ now: Date) -> Spot {
            guard dur > 0 else { return to }
            let u = min(1, max(0, now.timeIntervalSince(t0) / dur))
            return Spot(x: from.x + (to.x - from.x) * u, z: from.z + (to.z - from.z) * u)
        }
        func walking(_ now: Date) -> Bool { dur > 0 && now.timeIntervalSince(t0) < dur }
        var canMove: Bool { !state.isEgg && !state.sleeping && poses != nil && !held }
        func height(_ now: Date) -> CGFloat {
            if held { return lift }
            guard let d = dropAt else { return 0 }
            let t = now.timeIntervalSince(d)
            if t < Park.fall { let u = CGFloat(t / Park.fall); return dropFrom * (1 - u * u) }
            let b = (t - Park.fall) / 0.25   // a little bounce
            return b < 1 ? CGFloat(sin(b * .pi)) * 6 : 0
        }
    }

    struct Snapshot: Identifiable {
        let id: Int
        let state: PetState
        let x: Double, z: Double
        let anim: SpriteAnimation?, idle: SpriteAnimation?
        let t: Double
        let sleeping: Bool
        let emote: String?
        let showName: Bool
        let held: Bool
        let lift: CGFloat
    }

    /// The tossed toy: in the air, then on the grass until someone gets it.
    struct Toss {
        let toy: Toy
        let from: Spot, to: Spot
        let at: Date
        let flight: Double
        var landAt: Date { at.addingTimeInterval(flight) }
        var claimed: Date?
    }
    struct ItemSpot { let toy: Toy; let x: Double; let z: Double; let height: Double }

    static let fall = 0.28

    @Published private(set) var loading = true
    var onTreat: ((Int, Toy) -> Void)?
    var nameOf: ((PetState) -> String)?
    private var walkers: [Walker] = []
    private var started = false
    private var toss: Toss?
    struct Call: Identifiable { let id = UUID(); let spot: Spot; let at: Date }
    private var calls: [Call] = []
    private var message: (String, Date)?

    /// The park's bounds in the field (x: -1 left … 1 right, z: 0 near … 1 far).
    static let xs = -0.85...0.85, zs = 0.0...0.85

    func start(team: [PetState]) async {
        guard !started else { return }
        started = true
        let now = Date()
        // spread out to start with, on a loose grid so nobody stands on anyone
        let starts = [Spot(x: -0.5, z: 0.1), Spot(x: 0.5, z: 0.15), Spot(x: 0, z: 0.4),
                      Spot(x: -0.6, z: 0.7), Spot(x: 0.6, z: 0.75), Spot(x: 0.05, z: 0.0)]
        for (i, s) in team.enumerated() {
            var spot = starts[i % starts.count]
            spot.x += Double.random(in: -0.1...0.1)
            spot.z += Double.random(in: -0.04...0.04)
            var w = Walker(id: i, state: s, from: spot, to: spot)
            w.row = [0, 1, 7][i % 3]
            // SPEED makes a quicker walker
            w.speed = min(0.5, 0.2 + Double(s.spe) / 900)
            w.nextThink = now.addingTimeInterval(Double.random(in: 0.5...2.5))
            walkers.append(w)
        }
        objectWillChange.send()
        for i in walkers.indices where !walkers[i].state.isEgg {
            let s = walkers[i].state
            let poses = try? await SpriteStore.shared.allDirections(dex: Int(s.species), shiny: s.shiny,
                                                                   actions: [.idle, .walkRight, .hop, .sleep])
            walkers[i].poses = poses
            objectWillChange.send()
        }
        // a Pokémon whose sprites can't be had (never downloaded, offline) stays home
        walkers.removeAll { !$0.state.isEgg && $0.poses == nil }
        loading = false
    }

    // MARK: what they see

    func snapshots(now: Date) -> [Snapshot] {
        walkers.compactMap { w -> Snapshot? in
            if !w.state.isEgg && w.poses == nil { return nil }
            let p = w.at(now)
            let t = now.timeIntervalSinceReferenceDate
            let lift = w.height(now)
            var anim: SpriteAnimation?, idle: SpriteAnimation?
            var at = t
            if let poses = w.poses, let idles = poses[.idle] {
                idle = idles[0]
                if w.state.sleeping {
                    anim = poses[.sleep]?[0] ?? idles[0]
                } else if w.held {
                    anim = idles[0]   // facing you while you hold it
                } else if let h = w.hopAt, now.timeIntervalSince(h) < 0.7, now >= h, let hop = poses[.hop] {
                    anim = hop[w.row]
                    at = now.timeIntervalSince(h)
                } else if w.walking(now), now >= w.t0, let walk = poses[.walkRight] {
                    anim = walk[w.row]
                } else {
                    anim = idles[w.row]
                }
            }
            return Snapshot(id: w.id, state: w.state, x: p.x, z: p.z, anim: anim, idle: idle, t: at,
                            sleeping: w.state.sleeping && !w.state.isEgg, emote: emote(w, now),
                            showName: now < w.nameUntil, held: w.held, lift: lift)
        }
        .sorted { $0.z > $1.z }   // far ones first, so near ones stand in front
    }

    private func emote(_ w: Walker, _ now: Date) -> String? {
        guard let (e, until) = w.emote, now < until else { return nil }
        return e
    }

    func whistles(now: Date) -> [Call] {
        calls.filter { now.timeIntervalSince($0.at) < 0.8 }
    }

    func banner(now: Date) -> String? {
        guard let (m, at) = message, now.timeIntervalSince(at) < 2.6 else { return nil }
        return m
    }

    /// The toy, if one's out: its spot and height.
    func item(now: Date) -> ItemSpot? {
        guard let th = toss, th.claimed == nil else { return nil }
        let t = now.timeIntervalSince(th.at)
        if t < th.flight {
            let u = t / th.flight
            let peak = 50 + 60 * th.flight
            return ItemSpot(toy: th.toy, x: th.from.x + (th.to.x - th.from.x) * u,
                            z: th.from.z + (th.to.z - th.from.z) * u, height: 4 * peak * u * (1 - u))
        }
        let b = (t - th.flight) / 0.5
        let h = b < 0.6 ? 12 * sin(b / 0.6 * .pi) : b < 1 ? 4 * sin((b - 0.6) / 0.4 * .pi) : 0
        return ItemSpot(toy: th.toy, x: th.to.x, z: th.to.z, height: max(0, h))
    }

    /// That toy is already out.
    func busy(_ t: Toy) -> Bool { toss != nil }

    // MARK: what you do

    func tapped(_ id: Int, now: Date) {
        guard let i = walkers.firstIndex(where: { $0.id == id }) else { return }
        walkers[i].nameUntil = now.addingTimeInterval(2.5)
        if walkers[i].canMove {
            // stop, turn to you, hop
            stop(i, now: now)
            walkers[i].row = 0
            walkers[i].hopAt = now
            walkers[i].emote = ("♥", now.addingTimeInterval(1.5))
            walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 1.5...3))
        }
        Haptics.play(1)
        objectWillChange.send()
    }

    func pickUp(_ id: Int, now: Date) {
        guard let i = walkers.firstIndex(where: { $0.id == id }) else { return }
        stop(i, now: now)
        walkers[i].held = true
        walkers[i].dropAt = nil
        walkers[i].row = 0
        walkers[i].nameUntil = now.addingTimeInterval(1.5)
        if !walkers[i].state.isEgg && !walkers[i].state.sleeping {
            walkers[i].emote = ("!", now.addingTimeInterval(1))
        }
        objectWillChange.send()
    }

    func carry(_ id: Int, to spot: Spot, lift: CGFloat) {
        guard let i = walkers.firstIndex(where: { $0.id == id }), walkers[i].held else { return }
        walkers[i].from = spot
        walkers[i].to = spot
        walkers[i].lift = lift
        objectWillChange.send()
    }

    func drop(_ id: Int, now: Date) {
        guard let i = walkers.firstIndex(where: { $0.id == id }) else { return }
        walkers[i].held = false
        walkers[i].dropAt = now
        walkers[i].dropFrom = walkers[i].lift
        walkers[i].lift = 0
        if walkers[i].canMove {
            // lands, shakes itself off and looks around
            walkers[i].hopAt = now.addingTimeInterval(Self.fall)
            walkers[i].emote = (["♪", "!", "?"].randomElement()!, now.addingTimeInterval(1.6))
            walkers[i].row = [0, 1, 7].randomElement()!
        }
        walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 1.5...3))
        objectWillChange.send()
    }

    /// A whistle: the nearest awake one runs over (or everyone, around the spot).
    func call(to spot: Spot, everyone: Bool, now: Date) {
        calls.removeAll { now.timeIntervalSince($0.at) > 1 }
        calls.append(Call(spot: spot, at: now))
        let awake = walkers.indices.filter { walkers[$0].canMove }
        let goers: [Int]
        if everyone {
            goers = awake
        } else if let near = awake.min(by: { dist(walkers[$0].at(now), spot) < dist(walkers[$1].at(now), spot) }) {
            goers = [near]
        } else {
            goers = []
            message = ("Everyone's asleep…", now)
        }
        for (n, i) in goers.enumerated() {
            var target = spot
            if goers.count > 1 {
                // around the spot, not on top of each other
                let a = Double(n) / Double(goers.count) * 2 * .pi + 0.4
                target = Spot(x: clampX(spot.x + cos(a) * 0.2), z: clampZ(spot.z + sin(a) * 0.09))
            }
            walk(i, to: target, now: now, run: 1.8, delay: Double.random(in: 0.05...0.3))
            walkers[i].errand = .called
            walkers[i].emote = ("!", now.addingTimeInterval(1))
        }
        objectWillChange.send()
    }

    /// Off it goes: everyone awake races for it.
    func toss(_ toy: Toy, from: Spot, to: Spot, now: Date) {
        guard toss == nil else { return }
        let d = hypot(to.x - from.x, (to.z - from.z) * 2)
        let th = Toss(toy: toy, from: from, to: to, at: now, flight: 0.45 + 0.35 * min(1.5, d))
        toss = th
        let awake = walkers.indices.filter { walkers[$0].canMove }
        if awake.isEmpty { message = ("Everyone's asleep…", now) }
        // who gets there first: distance over running speed, and a moment to react
        let eta = awake.map { i in (i, 0.25 + .random(in: 0...0.3) + dist(walkers[i].at(now), to) / (walkers[i].speed * 2.2)) }
        let winner = eta.min { $0.1 < $1.1 }?.0
        for (n, (i, _)) in eta.enumerated() {
            let win = i == winner
            var target = to
            if !win {
                let a = Double(n) / Double(max(1, eta.count)) * 2 * .pi
                target = Spot(x: clampX(to.x + cos(a) * 0.24), z: clampZ(to.z + sin(a) * 0.1))
            }
            walk(i, to: target, now: now, run: 2.2, delay: 0.25 + .random(in: 0...0.3))
            walkers[i].errand = .chase(win: win)
            walkers[i].emote = ("!", now.addingTimeInterval(0.9))
        }
        objectWillChange.send()
    }

    // MARK: what they do

    /// A few times a second: anyone who's arrived or been standing long enough
    /// decides what to do next.
    func think(now: Date) {
        var changed = false
        changed = settleToss(now: now) || changed
        for i in walkers.indices where walkers[i].canMove {
            if let e = walkers[i].errand, !walkers[i].walking(now) {
                switch e {
                case .greet(let m): greet(i, m, now: now)
                case .called:
                    walkers[i].errand = nil
                    walkers[i].row = 0
                    if walkers[i].poses?[.hop] != nil { walkers[i].hopAt = now }
                    walkers[i].emote = (["♪", "♥"].randomElement()!, now.addingTimeInterval(1.6))
                    walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 2.5...4.5))
                case .chase(let win):
                    if win { break }   // settleToss
                    walkers[i].errand = nil
                    walkers[i].emote = (toss?.claimed == nil ? "!" : "…", now.addingTimeInterval(1.4))
                    walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 1.5...3))
                }
                changed = true
                continue
            }
            guard walkers[i].errand == nil, !walkers[i].walking(now), now >= walkers[i].nextThink else { continue }
            changed = true
            let here = walkers[i].at(now)
            let r = Double.random(in: 0..<1)
            let friends = walkers.indices.filter { $0 != i && !walkers[$0].state.isEgg }
            if r < 0.25, let j = friends.randomElement() {
                // go and say hello: stand beside them, on the side you're coming from
                let b = walkers[j].at(now)
                let side: Double = here.x < b.x ? -1 : 1
                let spot = Spot(x: clampX(b.x + side * 0.3), z: clampZ(b.z + Double.random(in: -0.03...0.03)))
                walk(i, to: spot, now: now)
                walkers[i].errand = .greet(walkers[j].id)
            } else if r < 0.75 {
                walk(i, to: freeSpot(for: i, from: here, now: now), now: now)
            } else {
                // stand and look around (mostly towards you)
                walkers[i].row = [0, 0, 1, 7, 2, 6, 4].randomElement()!
                walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 1.5...4))
            }
        }
        if changed { objectWillChange.send() }
    }

    /// Arrived next to a friend: face each other and say hello.
    private func greet(_ i: Int, _ m: Int, now: Date) {
        walkers[i].errand = nil
        if let j = walkers.firstIndex(where: { $0.id == m }) {
            let a = walkers[i].at(now), b = walkers[j].at(now)
            walkers[i].row = Self.row(from: a, to: b)
            let hello = ["♥", "♪", "!", "♥", "♪"].randomElement()!
            walkers[i].emote = (hello, now.addingTimeInterval(1.8))
            if walkers[j].canMove && !walkers[j].walking(now) && walkers[j].errand == nil {
                walkers[j].row = Self.row(from: b, to: a)
                walkers[j].emote = (hello, now.addingTimeInterval(1.8))
                walkers[j].nextThink = max(walkers[j].nextThink, now.addingTimeInterval(2))
                if Bool.random(), walkers[j].poses?[.hop] != nil { walkers[j].hopAt = now.addingTimeInterval(0.3) }
            }
            if Bool.random(), walkers[i].poses?[.hop] != nil { walkers[i].hopAt = now }
        }
        walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 2...4))
    }

    /// The toss, once it's down: the winner picks it up when it gets there; if
    /// the winner was picked up (or nobody was awake), the nearest one goes.
    private func settleToss(now: Date) -> Bool {
        guard var th = toss else { return false }
        if let c = th.claimed {
            if now.timeIntervalSince(c) > 1.5 { toss = nil; return true }
            return false
        }
        guard now >= th.landAt else { return false }
        var chaser = walkers.indices.first { walkers[$0].errand == .chase(win: true) && walkers[$0].canMove }
        if chaser == nil {
            chaser = walkers.indices.filter { walkers[$0].canMove }
                .min { dist(walkers[$0].at(now), th.to) < dist(walkers[$1].at(now), th.to) }
            guard let c = chaser else {
                // nobody to fetch it: it's left in the grass a while
                if now.timeIntervalSince(th.landAt) > 6 { toss = nil; return true }
                return false
            }
            walk(c, to: th.to, now: now, run: 2.2)
            walkers[c].errand = .chase(win: true)
            return true
        }
        guard let i = chaser, !walkers[i].walking(now) else { return false }
        if dist(walkers[i].at(now), th.to) > 0.08 {
            walk(i, to: th.to, now: now, run: 2.2)   // it bounced on a bit
            return true
        }
        th.claimed = now
        toss = th
        walkers[i].errand = nil
        walkers[i].row = 0
        if walkers[i].poses?[.hop] != nil { walkers[i].hopAt = now }
        walkers[i].emote = ("♥", now.addingTimeInterval(1.8))
        walkers[i].nameUntil = now.addingTimeInterval(2)
        walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 2...3.5))
        let nick = nameOf?(walkers[i].state) ?? Dex.name(Int(walkers[i].state.species))
        message = (th.toy == .ball ? "\(nick) caught the Poké Ball!" : "\(nick) ate the \(th.toy.name)!", now)
        onTreat?(walkers[i].id, th.toy)
        Haptics.play(4)
        return true
    }

    private func stop(_ i: Int, now: Date) {
        let here = walkers[i].at(now)
        walkers[i].from = here; walkers[i].to = here; walkers[i].dur = 0
        walkers[i].errand = nil
    }

    private func walk(_ i: Int, to spot: Spot, now: Date, run: Double = 1, delay: Double = 0) {
        let here = walkers[i].at(now)
        let dist = hypot(spot.x - here.x, (spot.z - here.z) * 2)
        walkers[i].from = here
        walkers[i].to = spot
        walkers[i].t0 = now.addingTimeInterval(delay)
        walkers[i].dur = dist > 0.02 ? dist / (walkers[i].speed * run) : 0
        if dist > 0.02 { walkers[i].row = Self.row(from: here, to: spot) }
        walkers[i].nextThink = now.addingTimeInterval(delay + walkers[i].dur + Double.random(in: 1.5...5))
    }

    /// Somewhere a little way off that nobody else is standing at or heading to.
    private func freeSpot(for i: Int, from here: Spot, now: Date) -> Spot {
        var best = here, bestRoom = -1.0
        for _ in 0..<8 {
            let s = Spot(x: clampX(here.x + Double.random(in: -0.9...0.9)), z: clampZ(here.z + Double.random(in: -0.4...0.4)))
            guard hypot(s.x - here.x, (s.z - here.z) * 2) > 0.3 else { continue }
            let room = walkers.indices.filter { $0 != i }
                .map { j in min(dist(s, walkers[j].to), dist(s, walkers[j].at(now))) }.min() ?? 9
            if room > bestRoom { best = s; bestRoom = room }
            if room > 0.35 { break }
        }
        return best
    }

    private func dist(_ a: Spot, _ b: Spot) -> Double { hypot(a.x - b.x, (a.z - b.z) * 2) }
    private func clampX(_ x: Double) -> Double { min(Self.xs.upperBound, max(Self.xs.lowerBound, x)) }
    private func clampZ(_ z: Double) -> Double { min(Self.zs.upperBound, max(Self.zs.lowerBound, z)) }

    /// The sprite row (direction) for walking from a to b, as it looks on screen.
    static func row(from a: Spot, to b: Spot) -> Int {
        let f = ParkField(size: CGSize(width: 0.84, height: 1))   // a watch screen's shape
        let p = f.ground(z: a.z, x: a.x), q = f.ground(z: b.z, x: b.x)
        let angle = atan2(Double(q.y - p.y), Double(q.x - p.x))   // 0 right, π/2 down (towards you)
        let k = Int((angle / (.pi / 4)).rounded())
        // right, down-right, down, down-left, left, up-left, up, up-right
        return [2, 1, 0, 7, 6, 5, 4, 3][((k % 8) + 8) % 8]
    }

    #if DEBUG
    /// Screenshots: a toss, a whistle and a lift, a few seconds apart.
    func demo() async {
        try? await Task.sleep(for: .seconds(3))
        toss(.ball, from: Spot(x: 0, z: -0.1), to: Spot(x: 0.3, z: 0.5), now: .now)
        try? await Task.sleep(for: .seconds(6))
        call(to: Spot(x: -0.4, z: 0.2), everyone: true, now: .now)
        try? await Task.sleep(for: .seconds(5))
        if let w = walkers.first(where: { $0.canMove }) {
            pickUp(w.id, now: .now)
            carry(w.id, to: Spot(x: 0.2, z: 0.1), lift: 30)
            try? await Task.sleep(for: .seconds(2))
            drop(w.id, now: .now)
        }
    }
    #endif
}
