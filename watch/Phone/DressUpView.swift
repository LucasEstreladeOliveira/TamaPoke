import SwiftUI

/// The dressing room: put accessories on your Pokémon, in a pink room with a
/// ring of sparkles around it (after the Pokémon Musical's dressing room, with a
/// handier way to work). Tap an accessory to put it where it goes (a hat on the
/// head, glasses on the eyes) or drag it onto the Pokémon; drag what it wears to
/// move it, pinch and twist to size and turn it, drag it off the stage to take it
/// off. OK! keeps the outfit: it's worn on the watch too (Wardrobe, PairSync).
struct DressUpView: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @ObservedObject private var wardrobe = Wardrobe.shared

    @State private var slot: Int?
    @State private var items: [PlacedAccessory] = []
    @State private var saved: [PlacedAccessory] = []
    @State private var history: [[PlacedAccessory]] = []
    @State private var selection: UUID?
    @State private var category: Accessory.Category = .hats
    @State private var toast: String?
    @State private var moveStart: CGPoint?
    @State private var pinchStart: Double?
    @State private var twistStart: Double?

    private static let pink = Color(hex: 0xF0507A)
    private static let ink = Color(hex: 0x5A2840)

    private var current: Int { slot ?? game.activeSlot }
    private var pet: PetState? {
        guard game.team.indices.contains(current) else { return nil }
        var s = current == game.activeSlot ? game.state : game.team[current]
        #if DEBUG
        // checking accessories on other species: `-species 817`
        if let n = Self.debugArg("-species").flatMap(Int16.init) { s.species = n }
        #endif
        return s
    }

    #if DEBUG
    private static func debugArg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
    /// `-pose walkRight`: that animation instead of idle (checking accessories).
    private static let debugPose = debugArg("-pose").flatMap(PetAction.init(rawValue:))
    #endif
    private var selectedIndex: Int? { items.firstIndex { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            header
            stage
                .frame(maxHeight: .infinity)
            if let i = selectedIndex { editBar(i).transition(.move(edge: .bottom).combined(with: .opacity)) }
            drawer
        }
        .background(Self.room.ignoresSafeArea())
        .overlay(alignment: .top) { toastView }
        .animation(.spring(duration: 0.25), value: selection)
        .onAppear { load() }
        .onDisappear { keep(quietly: true) }
        .onChange(of: current) { _, _ in load() }
        .onChange(of: game.team.count) { _, _ in if !game.team.indices.contains(current) { slot = nil } }
    }

    // MARK: the room

    private static var room: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0xFFC3D8), Color(hex: 0xF79BBE)], startPoint: .top, endPoint: .bottom)
            Canvas { ctx, size in   // music notes and sparkles on the wallpaper
                var rng = SplitMix(seed: 7)
                let marks = ["♪", "♫", "✦", "♪", "✧"]
                for i in 0..<46 {
                    let p = CGPoint(x: rng.next() * size.width, y: rng.next() * size.height)
                    let t = Text(marks[i % marks.count]).font(.system(size: 12 + 10 * rng.next(), weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.28))
                    ctx.draw(t, at: p)
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Dress Up")
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .foregroundStyle(Self.ink)
                Spacer()
                Button {
                    undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 16, weight: .bold))
                        .frame(width: 38, height: 38).background(.white.opacity(0.7), in: Circle())
                }
                .disabled(history.isEmpty)
                .accessibilityLabel("Undo")
                Button {
                    change { items.removeAll() }
                    selection = nil
                } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .bold))
                        .frame(width: 38, height: 38).background(.white.opacity(0.7), in: Circle())
                }
                .disabled(items.isEmpty)
                .accessibilityLabel("Take everything off")
            }
            .foregroundStyle(Self.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(game.team.enumerated()), id: \.offset) { i, s0 in
                        let s = i == game.activeSlot ? game.state : s0
                        petChip(s, slot: i)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func petChip(_ s: PetState, slot i: Int) -> some View {
        let on = i == current
        return Button {
            keep(quietly: true)
            slot = i
        } label: {
            HStack(spacing: 6) {
                Group {
                    if s.isEgg {
                        EggShape(cracks: 0, rarity: Int(s.eggRarity), t: 0)
                    } else if let t = sprites.thumbnail(Int(s.species), shiny: s.shiny) {
                        Image(decorative: t, scale: 1).resizable().interpolation(.none).scaledToFit()
                    }
                }
                .frame(width: 28, height: 28)
                Text(game.name(of: s)).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
            }
            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
            .background(on ? Self.pink : .white.opacity(0.75), in: Capsule())
            .foregroundStyle(on ? .white : Self.ink)
        }
        .buttonStyle(.plain)
        .disabled(s.isEgg)
        .opacity(s.isEgg ? 0.5 : 1)
    }

    // MARK: the stage

    private struct Fit {
        let k: CGFloat          // points per sprite pixel
        let centre: CGPoint     // the sprite frame's centre
        let idle: SpriteAnimation
    }

    private func fit(_ idle: SpriteAnimation, in size: CGSize) -> Fit {
        let k = PetStage.scale(for: idle, stageHeight: size.height * 1.45)
        let ground = size.height * 0.8
        let centre = CGPoint(x: size.width / 2, y: ground - (CGFloat(idle.footRow) - idle.size.height / 2) * k)
        return Fit(k: k, centre: centre, idle: idle)
    }

    private var stage: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                SparkleRing(size: size)
                if let pet, !pet.isEgg, let set = sprites.sprite(Int(pet.species), shiny: pet.shiny),
                   let idle = set.animation(.idle) {
                    let f = fit(idle, in: size)
                    Ellipse().fill(Color(hex: 0xD9668F).opacity(0.35))
                        .frame(width: max(80, CGFloat(idle.bodyWidth) * f.k * 1.3), height: 22)
                        .position(x: size.width / 2, y: size.height * 0.8)
                    TimelineView(.animation(minimumInterval: 1.0 / 12)) { tl in
                        // what it wears moves with it (OutfitMotion), as on the home screen
                        let t = tl.date.timeIntervalSinceReferenceDate
                        #if DEBUG
                        let shown = Self.debugPose.flatMap { set.animation($0) } ?? idle
                        #else
                        let shown = idle
                        #endif
                        let motion = OutfitMotion(idle: idle, anim: shown, t: t)
                        ZStack {
                            ForEach(items.filter(\.behind)) { p in placed(p, f, stage: size, motion: motion) }
                            Image(decorative: shown.frame(at: t), scale: 1)
                                .resizable().interpolation(.none)
                                .frame(width: shown.size.width * f.k, height: shown.size.height * f.k)
                                .position(f.centre)
                                .allowsHitTesting(false)
                            ForEach(items.filter { !$0.behind }) { p in placed(p, f, stage: size, motion: motion) }
                        }
                    }
                    Color.clear
                        .contentShape(Rectangle())
                        .dropDestination(for: String.self) { ids, at in
                            guard let id = ids.first else { return false }
                            add(id, at: at, f)
                            return true
                        }
                        .allowsHitTesting(false)
                } else if pet?.isEgg == true {
                    note("Eggs can't dress up yet.\nHatch it first!")
                } else if let pet, sprites.hasFailed(Int(pet.species), shiny: pet.shiny) {
                    note("Its sprite needs the internet once.")
                } else {
                    ProgressView().tint(Self.ink)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { selection = nil }
            .dropDestination(for: String.self) { ids, at in
                guard let id = ids.first, let f = currentFit(size) else { return false }
                add(id, at: at, f)
                return true
            }
            .simultaneousGesture(pinch)
            .simultaneousGesture(twist)
        }
    }

    private func currentFit(_ size: CGSize) -> Fit? {
        guard let pet, !pet.isEgg, let idle = sprites.sprite(Int(pet.species), shiny: pet.shiny)?.animation(.idle) else { return nil }
        return fit(idle, in: size)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .multilineTextAlignment(.center)
            .foregroundStyle(Self.ink)
            .padding(16)
            .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
    }

    /// One worn accessory: tap to pick it, drag to move it (off the stage takes it off).
    @ViewBuilder
    private func placed(_ p: PlacedAccessory, _ f: Fit, stage: CGSize, motion: OutfitMotion?) -> some View {
        if let img = AccessoryArt.image(p.item) {
            let d = motion?.offset(p) ?? .zero
            let w = CGFloat(img.width) * f.k * p.scale, h = CGFloat(img.height) * f.k * p.scale
            let on = p.id == selection
            Image(decorative: img, scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: w, height: h)
                .scaleEffect(x: p.flipped ? -1 : 1, y: 1)
                .overlay {
                    if on {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(.white, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                            .padding(-5)
                            .shadow(color: Self.pink, radius: 2)
                    }
                }
                .rotationEffect(.degrees(p.rotation))
                .frame(width: max(44, w), height: max(44, h))
                .contentShape(Rectangle())
                .onTapGesture { selection = p.id }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .local)
                        .onChanged { v in
                            guard let i = items.firstIndex(where: { $0.id == p.id }) else { return }
                            if moveStart == nil {
                                moveStart = CGPoint(x: items[i].x, y: items[i].y)
                                history.append(items)
                                selection = p.id
                            }
                            items[i].x = Double(moveStart!.x + v.translation.width / f.k)
                            items[i].y = Double(moveStart!.y + v.translation.height / f.k)
                        }
                        .onEnded { _ in
                            moveStart = nil
                            // dragged off the stage: taken off
                            guard let i = items.firstIndex(where: { $0.id == p.id }) else { return }
                            let at = CGPoint(x: f.centre.x + CGFloat(items[i].x) * f.k, y: f.centre.y + CGFloat(items[i].y) * f.k)
                            if at.x < -10 || at.x > stage.width + 10 || at.y < -10 || at.y > stage.height + 10 {
                                items.remove(at: i)
                                selection = nil
                                Haptics.play(0)
                            }
                        }
                )
                .position(x: f.centre.x + (CGFloat(p.x) + d.width) * f.k, y: f.centre.y + (CGFloat(p.y) + d.height) * f.k)
                .accessibilityLabel(Accessory.byID[p.item]?.name ?? p.item)
        }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                guard let i = selectedIndex else { return }
                if pinchStart == nil { pinchStart = items[i].scale; history.append(items) }
                items[i].scale = min(3, max(0.5, pinchStart! * Double(v.magnification)))
            }
            .onEnded { _ in pinchStart = nil }
    }

    private var twist: some Gesture {
        RotateGesture()
            .onChanged { v in
                guard let i = selectedIndex else { return }
                if twistStart == nil { twistStart = items[i].rotation; history.append(items) }
                items[i].rotation = twistStart! + v.rotation.degrees
            }
            .onEnded { _ in twistStart = nil }
    }

    // MARK: the picked accessory

    private func editBar(_ i: Int) -> some View {
        let p = items[i]
        return HStack(spacing: 4) {
            Text(Accessory.byID[p.item]?.name ?? "")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Self.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            tool("minus.magnifyingglass", "Smaller") { items[i].scale = max(0.5, items[i].scale - 0.25) }
            tool("plus.magnifyingglass", "Bigger") { items[i].scale = min(3, items[i].scale + 0.25) }
            tool("rotate.left", "Turn left") { items[i].rotation -= 15 }
            tool("rotate.right", "Turn right") { items[i].rotation += 15 }
            tool("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip") { items[i].flipped.toggle() }
            tool(p.behind ? "square.3.layers.3d.top.filled" : "square.3.layers.3d.bottom.filled",
                 p.behind ? "In front" : "Behind") { items[i].behind.toggle() }
            tool("trash", "Take off") {
                items.remove(at: i)
                selection = nil
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func tool(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            change(action)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(Self.pink.opacity(0.14), in: Circle())
                .foregroundStyle(Self.pink)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: the drawer

    private var drawer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Accessory.Category.allCases) { c in
                    Button {
                        category = c
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: c.icon).font(.system(size: 15, weight: .semibold))
                            Text(c.rawValue).font(.system(size: 11, weight: .bold, design: .rounded))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(category == c ? Self.pink : Self.pink.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(category == c ? .white : Self.pink)
                    }
                    .buttonStyle(.plain)
                }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                    ForEach(Accessory.all.filter { $0.category == category }) { a in tile(a) }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 128)
            Button {
                keep(quietly: false)
            } label: {
                Text("OK!")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(Self.pink)
                    .frame(width: 150, height: 50)
                    .background(.white, in: Capsule())
                    .overlay(Capsule().stroke(Self.pink.opacity(0.5), lineWidth: 3))
                    .shadow(color: Self.pink.opacity(0.35), radius: 6, y: 3)
            }
            .buttonStyle(.plain)
            .disabled(pet?.isEgg != false)
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .background(Color(hex: 0xFFF3F7).opacity(0.96), in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26))
    }

    private func tile(_ a: Accessory) -> some View {
        let worn = items.filter { $0.item == a.id }.count
        return Button {
            guard let pet, !pet.isEgg, let idle = sprites.sprite(Int(pet.species), shiny: pet.shiny)?.animation(.idle) else { return }
            change { items.append(Self.wearing(a, on: idle)) }
            selection = items.last?.id
            Haptics.play(1)
        } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 12).fill(.white)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Self.pink.opacity(0.25), lineWidth: 1.5))
                if let img = AccessoryArt.image(a.id) {
                    let z = floor(min(40 / CGFloat(img.width), 40 / CGFloat(img.height)) * 2) / 2
                    Image(decorative: img, scale: 1).resizable().interpolation(.none)
                        .frame(width: CGFloat(img.width) * z, height: CGFloat(img.height) * z)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if worn > 0 {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13)).foregroundStyle(Self.pink).padding(3)
                }
            }
            .frame(height: 56)
        }
        .buttonStyle(.plain)
        .draggable(a.id) {
            if let img = AccessoryArt.image(a.id) {
                Image(decorative: img, scale: 1).resizable().interpolation(.none)
                    .frame(width: CGFloat(img.width) * 4, height: CGFloat(img.height) * 4)
            }
        }
        .accessibilityLabel(a.name)
    }

    // MARK: editing

    /// Where a tap puts an accessory: from the sprite's body (its rows and width).
    static func wearing(_ a: Accessory, on idle: SpriteAnimation) -> PlacedAccessory {
        let top = Double(idle.topRow) - idle.size.height / 2
        let foot = Double(idle.footRow) - idle.size.height / 2
        let body = max(6, foot - top)
        let half = Double(idle.bodyWidth > 0 ? idle.bodyWidth : Int(body * 0.8)) / 2
        let w = Double(a.width), h = Double(a.height)
        let spot: (Double, Double)
        switch a.anchor {
        case .head: spot = (0, top + max(3, body * 0.16) - h / 2)   // sits on, a little into, the top of the head
        case .eyes: spot = (0, top + body * 0.3)
        case .mouth: spot = (0, top + body * 0.45)
        case .neck: spot = (0, top + body * 0.52)
        case .hand: spot = (half * 0.85, top + body * 0.55 - h * 0.25)
        case .beside: spot = (half + 2 + w / 2, top + body * 0.15)
        }
        return PlacedAccessory(item: a.id, x: spot.0, y: spot.1)
    }

    private func add(_ id: String, at point: CGPoint, _ f: Fit) {
        guard Accessory.byID[id] != nil else { return }
        change {
            items.append(PlacedAccessory(item: id, x: Double((point.x - f.centre.x) / f.k), y: Double((point.y - f.centre.y) / f.k)))
        }
        selection = items.last?.id
        Haptics.play(1)
    }

    private func change(_ f: () -> Void) {
        history.append(items)
        if history.count > 60 { history.removeFirst() }
        f()
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        items = last
        if selectedIndex == nil { selection = nil }
    }

    private func load() {
        items = game.outfit(slot: current)
        saved = items
        history = []
        selection = nil
        #if DEBUG
        // screenshots: `-wear tophat,shades,…` puts those on where a tap would
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-wear"), i + 1 < args.count, let pet {
            if let idle = sprites.sprite(Int(pet.species), shiny: pet.shiny)?.animation(.idle) {
                items = args[i + 1].split(separator: ",").compactMap { Accessory.byID[String($0)] }.map { Self.wearing($0, on: idle) }
                if args.contains("-keep") { keep(quietly: true) }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { load() }   // its sprite is still loading
            }
        }
        #endif
    }

    /// Wear it: kept with the game, so the watch has it too.
    private func keep(quietly: Bool) {
        guard let pet, !pet.isEgg else { return }
        if items != saved {
            wardrobe.set(items, for: pet, visitorID: game.visitor(at: current)?.id)
            saved = items
        }
        selection = nil
        if !quietly {
            Haptics.play(4)
            show(items.isEmpty ? "Back to its usual look" : "Looking good! It's wearing it on your watch too.")
        }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation { if toast == text { toast = nil } }
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            Label(toast, systemImage: "sparkles")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Self.pink, in: Capsule())
                .shadow(radius: 6, y: 3)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// The ring of sparkles around the stage, twinkling.
private struct SparkleRing: View {
    let size: CGSize

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 6)) { tl in
            Canvas { ctx, sz in
                let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
                let c = CGPoint(x: sz.width / 2, y: sz.height * 0.5)
                let rx = sz.width * 0.42, ry = sz.height * 0.42
                for i in 0..<34 {
                    let a = Double(i) / 34 * 2 * .pi
                    let p = CGPoint(x: c.x + CGFloat(cos(a)) * rx, y: c.y + CGFloat(sin(a)) * ry)
                    let tw = 0.5 + 0.5 * sin(t * 2.2 + Double(i) * 1.7)
                    let r = CGFloat(1.5 + 2.5 * tw)
                    if i % 3 == 0 {
                        ctx.draw(Text("✦").font(.system(size: 9 + 6 * tw, weight: .black)).foregroundStyle(.white.opacity(0.5 + 0.5 * tw)), at: p)
                    } else {
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                                 with: .color(.white.opacity(0.35 + 0.5 * tw)))
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

/// A tiny seeded random generator (the wallpaper's marks stay where they are).
struct SplitMix {
    private var s: UInt64
    init(seed: UInt64) { s = seed }
    mutating func next() -> Double {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) * 0x1p-53
    }
}
