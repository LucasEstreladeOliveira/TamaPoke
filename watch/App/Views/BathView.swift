import SwiftUI

/// Bath: scrub your Pokémon with your finger. Suds foam up where you scrub and
/// its dirt fades; once it's clean, water rinses the suds off, it sparkles, and
/// the game gets its bath (Pet::clean: hygiene back to 100, poops gone). The
/// dirtier it is, the longer the scrub.
struct BathView: View {
    @EnvironmentObject var game: GameStore
    @EnvironmentObject var sprites: SpriteLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isLuminanceReduced) private var dimmed

    @State private var startDirt: Double?     // how dirty it was when the bath began
    @State private var scrubbed: CGFloat = 0
    @State private var sinceTick: CGFloat = 0
    @State private var last: CGPoint?
    @State private var touchedAt = Date.distantPast
    @State private var leanX: CGFloat = 0
    @State private var bubbles: [Bubble] = []
    @State private var suds: [Bubble] = []    // foam left on it until the rinse
    @State private var cleanAt: Date?

    struct Bubble: Identifiable {
        let id = UUID()
        let at: Date
        let p: CGPoint
        let r: CGFloat
        let drift: CGFloat
    }

    /// Points of scrubbing for a full bath: a little for a clean one, a lot for a filthy one.
    private var needed: CGFloat { 220 + 900 * CGFloat(startDirt ?? 0) }
    private var progress: Double { cleanAt != nil ? 1 : min(1, Double(scrubbed / needed)) }
    private var dirtNow: Double { (startDirt ?? 0) * (1 - progress) }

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
                    ForEach(suds) { b in sud(b, now: now) }
                    ForEach(bubbles) { b in bubble(b, now: now) }
                    rinse(size: size, now: now)
                    hud(size: size, now: now)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in scrub(at: v.location, size: size) }
                    .onEnded { _ in last = nil })
            }
        }
        .ignoresSafeArea()
        .onAppear { if startDirt == nil { startDirt = game.state.dirt } }
    }

    // MARK: the Pokémon (same stage as petting)

    private func layout(_ idle: SpriteAnimation, size: CGSize) -> (feet: CGPoint, k: CGFloat, body: CGRect) {
        let k = max(1, (PetStage.scale(for: idle, stageHeight: size.height) * 1.6 * 2).rounded() / 2)
        let feet = CGPoint(x: size.width / 2, y: size.height * 0.8)
        let h = CGFloat(max(8, idle.footRow - idle.topRow)) * k
        let w = max(h * 0.9, 50)
        let body = CGRect(x: feet.x - w / 2 - 14, y: feet.y - h - 14, width: w + 28, height: h + 24)
        return (feet, k, body)
    }

    private func creature(_ set: SpriteSet, idle: SpriteAnimation, size: CGSize, now: Date) -> some View {
        let (feet, k, _) = layout(idle, size: size)
        let happy = cleanAt.map { now.timeIntervalSince($0) > 1.2 && now.timeIntervalSince($0) < 2 } ?? false
        let asleep = game.state.sleeping
        let anim = happy ? (set.animation(.hop) ?? idle) : asleep ? (set.animation(.sleep) ?? idle) : idle
        let t = happy ? now.timeIntervalSince(cleanAt!) - 1.2 : now.timeIntervalSinceReferenceDate
        let frame = anim.frame(at: max(0, t))
        let touching = now.timeIntervalSince(touchedAt) < 0.15
        let wiggle = touching ? CGFloat(abs(sin(now.timeIntervalSinceReferenceDate * 16))) : 0
        let centreY = feet.y - (CGFloat(idle.footRow) - idle.size.height / 2) * k
        return ZStack {
            Ellipse().fill(.black.opacity(0.2)).frame(width: 60, height: 12).position(feet)
            Image(decorative: frame, scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: anim.size.width * k, height: anim.size.height * k)
                .dirt(dirtNow, frame: frame, idle: idle, seed: Int(game.state.species))
                .scaleEffect(x: 1 + wiggle * 0.03, y: 1 - wiggle * 0.04, anchor: .bottom)
                .rotationEffect(.degrees(touching ? Double(leanX) * 4 : 0),
                                anchor: UnitPoint(x: 0.5, y: CGFloat(idle.footRow) / idle.size.height))
                .animation(.easeOut(duration: 0.15), value: touching)
                .position(x: feet.x, y: centreY)
        }
    }

    // MARK: scrubbing

    private func scrub(at p: CGPoint, size: CGSize) {
        guard cleanAt == nil else { return }
        let s = game.state
        guard let idle = sprites.sprite(Int(s.species), shiny: s.shiny)?.animation(.idle) else { return }
        let body = layout(idle, size: size).body
        defer { last = p }
        guard body.contains(p), let last else { return }
        let d = hypot(p.x - last.x, p.y - last.y)
        guard d > 0.5 else { return }
        touchedAt = Date()
        if abs(p.x - last.x) > 1 { leanX = p.x > last.x ? 1 : -1 }
        scrubbed += d
        sinceTick += d
        if sinceTick >= 14 {
            sinceTick = 0
            let now = Date()
            bubbles.removeAll { now.timeIntervalSince($0.at) > 1.3 }
            bubbles.append(Bubble(at: now, p: p, r: .random(in: 3...7), drift: .random(in: -14...14)))
            if suds.count < 22 {
                suds.append(Bubble(at: now, p: CGPoint(x: p.x + .random(in: -8...8), y: p.y + .random(in: -8...8)),
                                   r: .random(in: 4...9), drift: 0))
            }
            if Int.random(in: 0..<3) == 0 { Haptics.play(3) }
        }
        if scrubbed >= needed {
            cleanAt = Date()
            game.clean()
            Haptics.play(4)
        }
    }

    private func bubble(_ b: Bubble, now: Date) -> some View {
        let age = now.timeIntervalSince(b.at)
        let u = CGFloat(min(1, age / 1.2))
        return Circle()
            .fill(.white.opacity(0.25))
            .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 1))
            .overlay(Circle().fill(.white).frame(width: b.r * 0.5, height: b.r * 0.5).offset(x: -b.r * 0.3, y: -b.r * 0.3))
            .frame(width: b.r * 2, height: b.r * 2)
            .position(x: b.p.x + b.drift * u, y: b.p.y - 34 * u)
            .opacity(Double(1 - max(0, u - 0.7) / 0.3))
            .scaleEffect(age > 1.1 ? 1.4 : 1)   // pop
    }

    /// Foam that stays on it while you scrub, washed off by the rinse.
    private func sud(_ b: Bubble, now: Date) -> some View {
        let rinse = cleanAt.map { max(0, now.timeIntervalSince($0) - 0.2) } ?? 0
        let fall = CGFloat(rinse) * 60
        return Circle()
            .fill(.white.opacity(0.9))
            .overlay(Circle().stroke(Color(hex: 0xCDE8F5), lineWidth: 1))
            .frame(width: b.r * 2, height: b.r * 2)
            .position(x: b.p.x, y: b.p.y + fall)
            .opacity(max(0, 1 - rinse / 0.9))
    }

    /// Water pouring over it when it's clean, then sparkles.
    @ViewBuilder
    private func rinse(size: CGSize, now: Date) -> some View {
        if let cleanAt {
            let t = now.timeIntervalSince(cleanAt)
            if t < 1.1 {
                ForEach(0..<14, id: \.self) { i in
                    let x = size.width * (0.3 + 0.4 * CGFloat(i) / 13)
                    let y = (CGFloat(t) * 1.6 + CGFloat((i * 37) % 10) / 10) .truncatingRemainder(dividingBy: 1) * size.height * 0.75
                    Capsule().fill(Color(hex: 0x8FD3F5).opacity(0.85))
                        .frame(width: 3, height: 9)
                        .position(x: x, y: size.height * 0.1 + y)
                }
            } else if t < 3 {
                ForEach(0..<5, id: \.self) { i in
                    let a = Double(i) / 5 * 2 * .pi + t
                    Image(systemName: "sparkle")
                        .font(.system(size: 12 + 4 * CGFloat(sin(t * 6 + Double(i))), weight: .bold))
                        .foregroundStyle(.white)
                        .position(x: size.width / 2 + CGFloat(cos(a)) * 44, y: size.height * 0.58 + CGFloat(sin(a)) * 34)
                        .opacity(max(0, min(1, (3 - t) / 0.6)))
                }
            }
        }
    }

    // MARK: meter and buttons

    private func hud(size: CGSize, now: Date) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "bubbles.and.sparkles.fill").font(.system(size: 12))
                    .shadow(color: .black.opacity(0.6), radius: 0, x: 1, y: 1)
                Capsule().fill(.black.opacity(0.45))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(.white).frame(width: g.size.width * progress)
                        }
                    }
                    .overlay(Capsule().stroke(.black.opacity(0.5), lineWidth: 1))
                    .frame(width: 70, height: 7)
            }
            .padding(.top, size.height * 0.13)
            #if DEBUG
            .accessibilityElement()
            .accessibilityIdentifier("bath")
            .accessibilityLabel("progress \(Int(progress * 100)) hygiene \(game.state.hygiene) poops \(game.state.poops)")
            #endif
            if let cleanAt, now.timeIntervalSince(cleanAt) > 1.1 {
                Text("Squeaky clean! ✨")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
            } else if scrubbed == 0 {
                Text("Scrub \(game.displayName)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.5), in: Capsule())
            }
            Spacer()
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(cleanAt == nil ? .gray.opacity(0.7) : Color(hex: 0x4FB4C4))
                .controlSize(.mini)
                .frame(width: 90)
                .padding(.bottom, size.height * 0.02)
        }
        .foregroundStyle(.white)
    }
}
