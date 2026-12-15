import SwiftUI

/// Feeding: the food along the bottom. Drag a berry to your Pokémon (or tap it)
/// and it eats it in three bites; then the game gets it (Pet::feedBerry). Its
/// favourite berry earns hearts and is marked in the tray once found. A full
/// Pokémon turns berries down; candy is a treat it always takes (Pet::feedCandy:
/// joy, but weight).
struct FeedView: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @Environment(\.isLuminanceReduced) private var dimmed

    @State private var stage: CGSize = .zero
    @State private var held: Held?
    @State private var flight: Flight?
    @State private var meal: Meal?
    @State private var refusedAt = Date.distantPast
    @State private var crumbs: [Crumb] = []
    @State private var hearts: [Crumb] = []
    @State private var note: Note?
    @State private var meals = 0

    struct Held { let food: Food; let at: CGPoint }
    struct Flight { let food: Food; let from: CGPoint; let at: Date; static let time = 0.35 }
    struct Meal { let food: Food; let at: Date; let mouth: CGPoint; let size: CGFloat; let loved: Bool; var bites = 0 }
    struct Crumb: Identifiable {
        let id = UUID()
        let at: Date
        let from: CGPoint
        let v: CGVector
        let color: Color
        let size: CGFloat
    }
    struct Note { let text: String; let at: Date }

    private static let biteTime = 0.42
    private var busy: Bool { flight != nil || meal != nil }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: dimmed)) { tl in
                let now = tl.date
                let s = game.state
                ZStack {
                    SceneBackground(biome: Dex.biome(Int(s.species)), date: now, lightsOff: false,
                                    groundLine: groundLine(size))
                    if let set = sprites.sprite(Int(s.species), shiny: s.shiny), let idle = set.animation(.idle) {
                        creature(set, idle: idle, size: size, now: now)
                    } else {
                        ProgressView()
                    }
                    ForEach(crumbs) { c in crumb(c, now: now) }
                    if let meal { bitten(meal, now: now) }
                    if let flight { flying(flight, size: size, now: now) }
                    if let held {
                        ItemImage(food: held.food)
                            .frame(width: heldSize, height: heldSize)
                            .shadow(color: .black.opacity(0.35), radius: 0, x: 2, y: 3)
                            .position(x: held.at.x, y: held.at.y - heldSize * 0.55)
                    }
                    ForEach(hearts) { h in heart(h, now: now) }
                    hud(size: size, now: now)
                    tray(size: size)
                }
                .frame(width: size.width, height: size.height)
                .coordinateSpace(name: "feed")
            }
            .onAppear { stage = size }
            .onChange(of: size) { _, v in stage = v }
        }
        .ignoresSafeArea()
        #if DEBUG
        .task {
            // screenshots: feed its favourite a moment after opening
            guard ProcessInfo.processInfo.arguments.contains("-autofeed") else { return }
            try? await Task.sleep(for: .seconds(4))
            let f = Food.berry(Int(game.state.favoriteBerry))
            if let sp = spot() { fly(f, from: CGPoint(x: stage.width * 0.3, y: stage.height - 30), spot: sp) }
        }
        #endif
    }

    // MARK: layout

    private var trayHeight: CGFloat { BW.compact ? 44 : 92 }
    private var trayBottom: CGFloat { BW.compact ? 6 : 34 }
    private var heldSize: CGFloat { BW.compact ? 36 : 64 }

    private func groundLine(_ size: CGSize) -> CGFloat {
        guard size.height > 0 else { return 0.7 }
        return (size.height - trayHeight - trayBottom - (BW.compact ? 10 : 40)) / size.height
    }

    /// Where it stands, its scale, its mouth and how big food looks in it.
    private struct Spot { let feet: CGPoint; let k: CGFloat; let centreY: CGFloat; let mouth: CGPoint; let body: CGRect; let bite: CGFloat }

    private func spot(_ idle: SpriteAnimation, size: CGSize) -> Spot {
        let k = PetStage.scale(for: idle, stageHeight: size.height) * 1.45
        let feet = CGPoint(x: size.width / 2, y: size.height * groundLine(size))
        let centreY = feet.y - (CGFloat(idle.footRow) - idle.size.height / 2) * k
        let h = CGFloat(max(8, idle.footRow - idle.topRow))
        let mouth: CGPoint
        if let face = idle.heads.first {
            mouth = CGPoint(x: feet.x + face.x * k, y: centreY + (face.y + max(2, h * 0.08)) * k)
        } else {
            mouth = CGPoint(x: feet.x, y: feet.y - h * 0.6 * k)
        }
        let w = max(h * k * 0.9, 50)
        let body = CGRect(x: feet.x - w / 2 - 14, y: feet.y - h * k - 14, width: w + 28, height: h * k + 24)
        let bite = min(BW.compact ? 30 : 76, max(18, h * k * 0.4))
        return Spot(feet: feet, k: k, centreY: centreY, mouth: mouth, body: body, bite: bite)
    }

    private func spot() -> Spot? {
        let s = game.state
        guard stage.height > 0, let idle = sprites.sprite(Int(s.species), shiny: s.shiny)?.animation(.idle) else { return nil }
        return spot(idle, size: stage)
    }

    // MARK: the Pokémon

    private func creature(_ set: SpriteSet, idle: SpriteAnimation, size: CGSize, now: Date) -> some View {
        let sp = spot(idle, size: size)
        let refusing = now.timeIntervalSince(refusedAt) < 0.7
        // it perks up (hops) while food is held near it
        let eager = held.map { hypot($0.at.x - sp.mouth.x, $0.at.y - sp.mouth.y) < 90 } ?? false
        let anim: SpriteAnimation
        let t: Double
        if let meal {
            anim = set.animation(.eat) ?? idle
            t = now.timeIntervalSince(meal.at)
        } else if eager {
            anim = set.animation(.hop) ?? idle
            t = now.timeIntervalSinceReferenceDate
        } else {
            anim = idle
            t = now.timeIntervalSinceReferenceDate
        }
        let shake = refusing ? sin(now.timeIntervalSince(refusedAt) * 30) * 6 * (1 - now.timeIntervalSince(refusedAt) / 0.7) : 0
        return ZStack {
            Ellipse().fill(.black.opacity(0.2)).frame(width: 60, height: 12).position(sp.feet)
            Image(decorative: anim.frame(at: max(0, t)), scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: anim.size.width * sp.k, height: anim.size.height * sp.k)
                .rotationEffect(.degrees(shake), anchor: UnitPoint(x: 0.5, y: CGFloat(idle.footRow) / idle.size.height))
                .position(x: sp.feet.x, y: sp.centreY)
        }
    }

    // MARK: feeding

    private func release(_ food: Food, _ v: DragGesture.Value) {
        held = nil
        guard !busy, game.canCare, let sp = spot() else { return }
        let moved = hypot(v.translation.width, v.translation.height)
        let tapped = moved < 10
        let dropped = sp.body.insetBy(dx: -16, dy: -16).contains(v.location)
            || hypot(v.location.x - sp.mouth.x, v.location.y - sp.mouth.y) < 60
        guard tapped || dropped else { return }   // let go elsewhere: back to the tray
        give(food, from: tapped ? v.startLocation : CGPoint(x: v.location.x, y: v.location.y - heldSize * 0.55), spot: sp)
    }

    /// Off it goes to its mouth, unless it's a berry and it's full.
    private func give(_ food: Food, from: CGPoint, spot sp: Spot) {
        if case .berry = food, game.state.fullness >= 100 {
            refusedAt = Date()
            note = Note(text: "\(game.displayName) is full!", at: Date())
            Haptics.play(7)
            return
        }
        fly(food, from: from, spot: sp)
    }

    private func fly(_ food: Food, from: CGPoint, spot sp: Spot) {
        flight = Flight(food: food, from: from, at: Date())
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Flight.time))
            flight = nil
            eat(food, spot: sp)
        }
    }

    private func eat(_ food: Food, spot sp: Spot) {
        let loved = food.berry.map { Int(game.state.favoriteBerry) == $0.id } ?? false
        meal = Meal(food: food, at: Date(), mouth: sp.mouth, size: sp.bite, loved: loved)
        Task { @MainActor in
            for b in 1...3 {
                try? await Task.sleep(for: .seconds(Self.biteTime))
                meal?.bites = b
                burst(food.tint, at: sp.mouth, size: sp.bite)
                Haptics.play(3)
            }
            try? await Task.sleep(for: .seconds(0.15))
            switch food {
            case .berry(let i): game.feedBerry(i)
            case .candy: game.feedCandy()
            }
            meal = nil
            meals += 1
            let name = game.displayName
            if loved {
                let now = Date()
                hearts.removeAll { now.timeIntervalSince($0.at) > 2 }
                for i in 0..<6 {
                    hearts.append(Crumb(at: now.addingTimeInterval(Double(i) * 0.08), from: sp.mouth,
                                        v: CGVector(dx: .random(in: -40...40), dy: .random(in: -90 ... -60)),
                                        color: BW.pink, size: .random(in: 10...16)))
                }
                note = Note(text: "\(name) loves \(food.name.replacingOccurrences(of: "Berry", with: "Berries"))!", at: now)
            } else if food == .candy {
                note = Note(text: "A sweet treat!", at: Date())
            } else {
                note = Note(text: "\(name) ate the \(food.name).", at: Date())
            }
        }
    }

    private func burst(_ color: Color, at p: CGPoint, size: CGFloat) {
        let now = Date()
        crumbs.removeAll { now.timeIntervalSince($0.at) > 0.8 }
        for _ in 0..<6 {
            crumbs.append(Crumb(at: now, from: CGPoint(x: p.x + .random(in: -4...4), y: p.y),
                                v: CGVector(dx: .random(in: -70...70), dy: .random(in: -80 ... -20)),
                                color: color, size: max(2, size * .random(in: 0.08...0.14))))
        }
    }

    // MARK: drawing the food

    private func flying(_ f: Flight, size: CGSize, now: Date) -> some View {
        let sp = spot()
        let to = sp?.mouth ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let u = min(1, now.timeIntervalSince(f.at) / Flight.time)
        let e = CGFloat(1 - pow(1 - u, 2))
        let arc = min(50, hypot(to.x - f.from.x, to.y - f.from.y) * 0.3)
        let x = f.from.x + (to.x - f.from.x) * e
        let y = f.from.y + (to.y - f.from.y) * e - arc * CGFloat(sin(u * .pi))
        let w = heldSize + ((sp?.bite ?? heldSize) - heldSize) * e
        return ItemImage(food: f.food)
            .frame(width: w, height: w)
            .rotationEffect(.degrees(u * 360))
            .position(x: x, y: y)
    }

    /// The food at its mouth, with a bite taken out of it for each bite.
    private func bitten(_ m: Meal, now: Date) -> some View {
        let w = m.size
        let since = now.timeIntervalSince(m.at)
        let chomp = 1 - 0.12 * CGFloat(max(0, 1 - (since.truncatingRemainder(dividingBy: Self.biteTime)) / 0.12))
        let marks: [CGPoint] = [CGPoint(x: 0.42, y: -0.2), CGPoint(x: 0.3, y: 0.28), CGPoint(x: -0.05, y: 0.02)]
        return ItemImage(food: m.food)
            .frame(width: w, height: w)
            .overlay {
                ZStack {
                    ForEach(0..<min(m.bites, marks.count), id: \.self) { i in
                        Circle().frame(width: w * 0.5, height: w * 0.5)
                            .offset(x: marks[i].x * w, y: marks[i].y * w)
                    }
                }
                .blendMode(.destinationOut)
            }
            .compositingGroup()
            .scaleEffect(x: 1, y: chomp, anchor: .bottom)
            .position(x: m.mouth.x, y: m.mouth.y)
            .opacity(m.bites >= 3 ? 0 : 1)
    }

    private func crumb(_ c: Crumb, now: Date) -> some View {
        let t = CGFloat(now.timeIntervalSince(c.at))
        return Rectangle().fill(c.color)
            .overlay(Rectangle().stroke(.black.opacity(0.35), lineWidth: 0.5))
            .frame(width: c.size, height: c.size)
            .position(x: c.from.x + c.v.dx * t, y: c.from.y + c.v.dy * t + 260 * t * t)
            .opacity(Double(max(0, 1 - t / 0.7)))
    }

    private func heart(_ h: Crumb, now: Date) -> some View {
        let t = CGFloat(max(0, now.timeIntervalSince(h.at)))
        return Image(systemName: "heart.fill")
            .font(.system(size: h.size, weight: .bold))
            .foregroundStyle(h.color)
            .shadow(color: BW.rim.opacity(0.6), radius: 0, x: 1, y: 1)
            .position(x: h.from.x + h.v.dx * t, y: h.from.y + h.v.dy * t)
            .opacity(Double(max(0, min(1, (1.6 - t) / 0.5))))
            .scaleEffect(t < 0.15 ? t / 0.15 : 1)
    }

    // MARK: the bar, the messages and the tray

    private func hud(size: CGSize, now: Date) -> some View {
        let s = game.state
        return VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "fork.knife").font(.system(size: BW.compact ? 11 : 14, weight: .bold)).bwText(.dark)
                BWBar(label: "FOOD", value: Double(s.fullness) / 100, color: Palette.bad)
                    .frame(width: BW.compact ? 96 : 150)
                    .animation(.easeOut(duration: 0.5), value: s.fullness)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .bwPanel(.dark, radius: 9)
            .padding(.top, size.height * 0.13)
            #if DEBUG
            .accessibilityElement()
            .accessibilityIdentifier("food")
            .accessibilityLabel("fullness \(s.fullness) weight \(s.weight) joy \(s.joy)")
            #endif
            if let held {
                label(held.food.name + (known(held.food) ? " ♥" : ""))
            } else if let note, now.timeIntervalSince(note.at) < 2.4 {
                label(note.text)
            } else if meals == 0 && !busy {
                label("Give \(game.displayName) a berry", small: true)
            }
            Spacer()
        }
        .foregroundStyle(.white)
    }

    private func label(_ text: String, small: Bool = false) -> some View {
        Text(text)
            .font(.bw(BW.compact ? (small ? 12 : 13) : (small ? 15 : 17), small ? .semibold : .bold))
            .multilineTextAlignment(.center)
            .lineLimit(2).minimumScaleFactor(0.8)
            .bwText()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .bwPanel(radius: 9)
            .padding(.horizontal, 8)
    }

    /// Its favourite, once found.
    private func known(_ f: Food) -> Bool {
        game.state.berryKnown && f.berry?.id == Int(game.state.favoriteBerry)
    }

    private func tray(size: CGSize) -> some View {
        let n = CGFloat(Food.all.count)
        let gap: CGFloat = BW.compact ? 2 : 8
        let inner = min(size.width - (BW.compact ? 16 : 32), BW.compact ? 220 : 460)
        let cell = (inner - 12 - gap * (n - 1)) / n
        return HStack(spacing: gap) {
            ForEach(Food.all) { f in
                let away = held?.food == f || flight?.food == f || meal?.food == f
                VStack(spacing: 2) {
                    ItemImage(food: f)
                        .frame(width: BW.compact ? min(24, cell) : 48, height: BW.compact ? min(24, cell) : 48)
                    if !BW.compact {
                        Text(f.berry.map { String($0.name.dropLast(6)) } ?? f.name)
                            .font(.bw(11, .heavy)).bwText(.dark).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .frame(width: cell, height: trayHeight - 12)
                .overlay(alignment: .topTrailing) {
                    if known(f) {
                        Image(systemName: "heart.fill").font(.system(size: BW.compact ? 8 : 11)).foregroundStyle(BW.pink)
                            .shadow(color: BW.rim, radius: 0, x: 0.5, y: 0.5)
                            .padding(BW.compact ? 1 : 4)
                    }
                }
                .opacity(away ? 0.25 : 1)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("feed"))
                    .onChanged { v in
                        guard !busy, game.canCare else { return }
                        if held == nil { Haptics.play(1) }
                        held = Held(food: f, at: v.location)
                    }
                    .onEnded { v in release(f, v) })
                .accessibilityElement()
                .accessibilityLabel(f.name + (known(f) ? ", its favourite" : ""))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    guard !busy, game.canCare, let sp = spot() else { return }
                    give(f, from: CGPoint(x: size.width / 2, y: size.height - trayBottom - trayHeight / 2), spot: sp)
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: trayHeight)
        .bwPanel(.dark, radius: BW.compact ? 12 : 16)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, trayBottom)
    }
}
