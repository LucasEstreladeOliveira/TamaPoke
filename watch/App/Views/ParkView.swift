import SwiftUI

/// The park: the whole team out together on a meadow. Each Pokémon wanders
/// about, stops to look around, walks over to a teammate to say hello, and naps
/// if it's asleep; eggs sit in the grass. Tap one and it turns to you, hops and
/// shows its name. Only for looking at: nothing here changes the pets' needs.
struct ParkView: View {
    @EnvironmentObject var game: GameStore
    @Environment(\.isLuminanceReduced) private var dimmed
    @StateObject private var park = Park()
    @ObservedObject private var wardrobe = Wardrobe.shared

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation(minimumInterval: 1.0 / 15, paused: dimmed)) { tl in
                let now = tl.date
                let field = ParkField(size: size)
                let snaps = park.snapshots(now: now)
                ZStack {
                    SceneBackground(biome: 0, date: now, lightsOff: false, groundLine: Fetch.horizon)
                    ForEach(snaps) { s in walker(s, field, now: now) }
                    if park.loading && snaps.isEmpty {
                        ProgressView()
                    } else if !park.loading && snaps.isEmpty {
                        Text("Your team's sprites aren't downloaded yet.")
                            .font(.footnote).multilineTextAlignment(.center).padding()
                            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { v in
                    if let id = hit(v.location, snaps, field) { park.tapped(id, now: .now) }
                })
            }
        }
        .ignoresSafeArea()
        .task { await park.start(team: team) }
        .task(id: dimmed) {
            guard !dimmed else { return }
            while !Task.isCancelled {
                park.think(now: .now)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Every slot, with the active pet's live state (the team copy can lag it).
    private var team: [PetState] {
        game.team.indices.map { $0 == game.activeSlot ? game.state : game.team[$0] }
    }

    // MARK: drawing

    /// How big a Pokémon is drawn at depth z: every one the same height, as on
    /// the home screen (a bit smaller, so six fit), shrinking smoothly with distance.
    private func zoom(_ idle: SpriteAnimation, _ f: ParkField, z: Double) -> CGFloat {
        PetStage.scale(for: idle, stageHeight: f.size.height) * 0.66 * f.scale(z)
    }

    private func walker(_ s: Park.Snapshot, _ f: ParkField, now: Date) -> some View {
        let feet = f.ground(z: s.z, x: s.x)
        let sc = f.scale(s.z)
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
            })
        } else {
            let w = 30 * sc * 1.6, h = 36 * sc * 1.6
            let wobble = sin(now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 600) * 2 + Double(s.id)) * 4
            bodyTop = feet.y - h
            figure = AnyView(
                EggShape(cracks: Int(s.state.eggCracks), rarity: Int(s.state.eggRarity), t: 0)
                    .frame(width: w, height: h)
                    .rotationEffect(.degrees(wobble), anchor: .bottom)
                    .position(x: feet.x, y: feet.y - h / 2))
        }
        return ZStack {
            Ellipse().fill(.black.opacity(0.2))
                .frame(width: 40 * sc, height: 11 * sc)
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
                    Text(game.name(of: s.state)).fontWeight(.semibold)
                    if !s.state.isEgg { Text("Lv \(s.state.level)").foregroundStyle(.secondary) }
                }
                .font(.system(size: 11))
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(.black.opacity(0.55), in: Capsule())
                .foregroundStyle(.white)
                .position(x: min(max(feet.x, 50), f.size.width - 50), y: feet.y + 10)
            }
        }
    }

    /// The Pokémon under a tap: the nearest one (lowest on screen) whose body is there.
    private func hit(_ p: CGPoint, _ snaps: [Park.Snapshot], _ f: ParkField) -> Int? {
        var best: (Int, Double)?
        for s in snaps {
            let feet = f.ground(z: s.z, x: s.x)
            let sc = f.scale(s.z)
            let height: CGFloat = s.idle.map { CGFloat($0.footRow - $0.topRow) * zoom($0, f, z: s.z) } ?? 58 * sc
            let half = max(18, height * 0.55)
            let box = CGRect(x: feet.x - half, y: feet.y - height - 8, width: half * 2, height: height + 16)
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
    func ground(z: Double, x: Double) -> CGPoint {
        let s = scale(z)
        let horizon = size.height * Fetch.horizon, near = size.height * 0.9
        let far = scale(1)
        let depth = (s - far) / (1 - far)   // 1 near … 0 at the horizon
        return CGPoint(x: size.width / 2 + CGFloat(x) * size.width * 0.43 * (0.6 + 0.4 * s),
                       y: horizon + (near - horizon) * depth)
    }
}

/// What the park's Pokémon are up to.
@MainActor
final class Park: ObservableObject {
    struct Spot { var x: Double; var z: Double }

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
        var meeting: Int?   // walking over to say hello to this one

        func at(_ now: Date) -> Spot {
            guard dur > 0 else { return to }
            let u = min(1, max(0, now.timeIntervalSince(t0) / dur))
            return Spot(x: from.x + (to.x - from.x) * u, z: from.z + (to.z - from.z) * u)
        }
        func walking(_ now: Date) -> Bool { dur > 0 && now.timeIntervalSince(t0) < dur }
        var canMove: Bool { !state.isEgg && !state.sleeping && poses != nil }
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
    }

    @Published private(set) var loading = true
    private var walkers: [Walker] = []
    private var started = false

    /// The park's bounds in the field (x: -1 left … 1 right, z: 0 near … 1 far).
    private static let xs = -0.85...0.85, zs = 0.0...0.85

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
            var anim: SpriteAnimation?, idle: SpriteAnimation?
            if let poses = w.poses, let idles = poses[.idle] {
                idle = idles[0]
                if w.state.sleeping {
                    anim = poses[.sleep]?[0] ?? idles[0]
                } else if let h = w.hopAt, now.timeIntervalSince(h) < 0.7, let hop = poses[.hop] {
                    anim = hop[w.row]
                    return Snapshot(id: w.id, state: w.state, x: p.x, z: p.z, anim: anim, idle: idle,
                                    t: now.timeIntervalSince(h), sleeping: false, emote: emote(w, now),
                                    showName: now < w.nameUntil)
                } else if w.walking(now), let walk = poses[.walkRight] {
                    anim = walk[w.row]
                } else {
                    anim = idles[w.row]
                }
            }
            return Snapshot(id: w.id, state: w.state, x: p.x, z: p.z, anim: anim, idle: idle, t: t,
                            sleeping: w.state.sleeping && !w.state.isEgg, emote: emote(w, now),
                            showName: now < w.nameUntil)
        }
        .sorted { $0.z > $1.z }   // far ones first, so near ones stand in front
    }

    private func emote(_ w: Walker, _ now: Date) -> String? {
        guard let (e, until) = w.emote, now < until else { return nil }
        return e
    }

    // MARK: what they do

    func tapped(_ id: Int, now: Date) {
        guard let i = walkers.firstIndex(where: { $0.id == id }) else { return }
        walkers[i].nameUntil = now.addingTimeInterval(2.5)
        if walkers[i].canMove {
            // stop, turn to you, hop
            let here = walkers[i].at(now)
            walkers[i].from = here; walkers[i].to = here; walkers[i].dur = 0
            walkers[i].meeting = nil
            walkers[i].row = 0
            walkers[i].hopAt = now
            walkers[i].emote = ("♥", now.addingTimeInterval(1.5))
            walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 1.5...3))
        }
        Haptics.play(1)
        objectWillChange.send()
    }

    /// A few times a second: anyone who's arrived or been standing long enough
    /// decides what to do next.
    func think(now: Date) {
        var changed = false
        for i in walkers.indices where walkers[i].canMove {
            // arrived next to a friend: face each other and say hello
            if let m = walkers[i].meeting, !walkers[i].walking(now) {
                walkers[i].meeting = nil
                if let j = walkers.firstIndex(where: { $0.id == m }) {
                    let a = walkers[i].at(now), b = walkers[j].at(now)
                    walkers[i].row = Self.row(from: a, to: b)
                    let hello = ["♥", "♪", "!", "♥", "♪"].randomElement()!
                    walkers[i].emote = (hello, now.addingTimeInterval(1.8))
                    if walkers[j].canMove && !walkers[j].walking(now) {
                        walkers[j].row = Self.row(from: b, to: a)
                        walkers[j].emote = (hello, now.addingTimeInterval(1.8))
                        walkers[j].nextThink = max(walkers[j].nextThink, now.addingTimeInterval(2))
                        if Bool.random(), walkers[j].poses?[.hop] != nil { walkers[j].hopAt = now.addingTimeInterval(0.3) }
                    }
                    if Bool.random(), walkers[i].poses?[.hop] != nil { walkers[i].hopAt = now }
                }
                walkers[i].nextThink = now.addingTimeInterval(Double.random(in: 2...4))
                changed = true
                continue
            }
            guard !walkers[i].walking(now), now >= walkers[i].nextThink else { continue }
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
                walkers[i].meeting = walkers[j].id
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

    private func walk(_ i: Int, to spot: Spot, now: Date) {
        let here = walkers[i].at(now)
        let dist = hypot(spot.x - here.x, (spot.z - here.z) * 2)
        guard dist > 0.05 else { return }
        walkers[i].from = here
        walkers[i].to = spot
        walkers[i].t0 = now
        walkers[i].dur = dist / walkers[i].speed
        walkers[i].row = Self.row(from: here, to: spot)
        walkers[i].nextThink = now.addingTimeInterval(walkers[i].dur + Double.random(in: 1.5...5))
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
}
