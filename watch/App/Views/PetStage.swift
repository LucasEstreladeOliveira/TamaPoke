import SwiftUI

/// The animated creature (or egg) standing on the scene's ground line.
struct PetStage: View {
    let state: PetState
    var groundLine: CGFloat = 0.74
    /// What it's wearing (the iPhone's dressing room).
    var outfit: [PlacedAccessory] = []
    @EnvironmentObject var sprites: SpriteLibrary
    @Environment(\.isLuminanceReduced) private var dimmed

    private struct Pose {
        var dex: Int
        var action: PetAction
        var x: CGFloat = 0
        var opacity: Double = 1
        var silhouette = false
    }

    var body: some View {
        GeometryReader { geo in
            // 12 fps: PMD frames mostly last 0.1 s or more, and every redraw costs battery
            TimelineView(.animation(minimumInterval: 1.0 / 12, paused: dimmed)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                ZStack {
                    if state.isEgg {
                        egg(t: t, size: geo.size)
                    } else {
                        creature(t: t, size: geo.size)
                    }
                }
            }
        }
    }

    // MARK: egg

    private func egg(t: Double, size: CGSize) -> some View {
        let wobble = state.eggCracks > 0 ? sin(t * 9) * Double(state.eggCracks) * 4 : sin(t * 1.5) * 2
        let w = min(size.width * 0.3, 60)
        return EggShape(cracks: Int(state.eggCracks), rarity: Int(state.eggRarity), t: t)
            .frame(width: w, height: w * 1.25)
            .rotationEffect(.degrees(wobble), anchor: .bottom)
            .position(x: size.width / 2, y: size.height * groundLine - w * 0.62)
    }

    // MARK: creature

    private func pose(t: Double, width: CGFloat) -> Pose {
        let s = state
        let cur = Int(s.species)
        if s.evolving {
            // the board's flicker: old and new form alternate faster and faster, as silhouettes
            let p = Double(s.evolveT)
            if p < 0.12 { return Pose(dex: Int(s.prevSpecies), action: .idle) }
            if p > 0.88 { return Pose(dex: cur, action: .hop) }
            let q = (p - 0.12) / 0.76
            let period = 0.6 - 0.5 * q
            // remainder first: t / period passes Int.max on the watch, where Int is 32-bit
            let old = (t / period).truncatingRemainder(dividingBy: 2) < 1
            return Pose(dex: old ? Int(s.prevSpecies) : cur, action: .idle, silhouette: true)
        }
        if s.ceremony != 0 {
            let c = CGFloat(s.ceremonyT)
            let fade = 1 - max(0, Double(c) - 0.45) / 0.55
            if s.ceremony == UInt8(TP_CER_RUNAWAY) {
                return Pose(dex: cur, action: .walkLeft, x: -c * width * 0.9, opacity: fade)
            }
            return Pose(dex: cur, action: .walkRight, x: c * width * 0.6, opacity: fade)
        }
        if s.sleeping { return Pose(dex: cur, action: .sleep) }
        if s.eating { return Pose(dex: cur, action: .eat) }
        if s.heart { return Pose(dex: cur, action: .hop) }
        if s.mood == UInt8(TP_MOOD_SAD) || s.energy < 20 || dimmed { return Pose(dex: cur, action: .idle) }
        // wander: 0 -> right -> left -> 0, with pauses
        let r = width * 0.2
        let c = t.truncatingRemainder(dividingBy: 18)
        func lerp(_ a: CGFloat, _ b: CGFloat, _ f: Double) -> CGFloat { a + (b - a) * CGFloat(f) }
        switch c {
        case ..<4: return Pose(dex: cur, action: .idle)
        case ..<6: return Pose(dex: cur, action: .walkRight, x: lerp(0, r, (c - 4) / 2))
        case ..<9: return Pose(dex: cur, action: .idle, x: r)
        case ..<13: return Pose(dex: cur, action: .walkLeft, x: lerp(r, -r, (c - 9) / 4))
        case ..<16: return Pose(dex: cur, action: .idle, x: -r)
        default: return Pose(dex: cur, action: .walkRight, x: lerp(-r, 0, (c - 16) / 2))
        }
    }

    @ViewBuilder
    private func creature(t: Double, size: CGSize) -> some View {
        let p = pose(t: t, width: size.width)
        let gy = size.height * groundLine
        if let set = sprites.sprite(p.dex, shiny: state.shiny), let anim = set.animation(p.action),
           let idle = set.animation(.idle) {
            let scale = Self.scale(for: idle, stageHeight: size.height)
            let frame = anim.frame(at: t)
            let w = anim.size.width * scale, h = anim.size.height * scale
            let cy = gy - (CGFloat(anim.footRow) - anim.size.height / 2) * scale
            let headY = gy - CGFloat(idle.footRow - idle.topRow) * scale
            let img = Image(decorative: frame, scale: 1).resizable().interpolation(.none)
            let dressed = !outfit.isEmpty && !p.silhouette && p.action != .sleep && !state.evolving
            let centre = CGPoint(x: size.width / 2 + p.x, y: cy)
            let motion = dressed ? OutfitMotion(idle: idle, anim: anim, t: t) : nil
            if dressed {
                OutfitLayer(items: outfit.filter(\.behind), k: scale, centre: centre, motion: motion).opacity(p.opacity)
            }
            Group {
                if p.silhouette {
                    img.renderingMode(.template).foregroundStyle(.white)
                } else {
                    img
                }
            }
            .frame(width: w, height: h)
            .dirt(p.silhouette ? 0 : state.dirt, frame: frame, idle: idle, seed: p.dex)
            .position(x: size.width / 2 + p.x, y: cy)
            .opacity(p.opacity)
            // dressed, except asleep (lying down) and while it changes form
            if dressed {
                OutfitLayer(items: outfit.filter { !$0.behind }, k: scale, centre: centre, motion: motion).opacity(p.opacity)
            }
            effects(t: t, x: size.width / 2 + p.x, headY: headY)
        } else if sprites.hasFailed(p.dex, shiny: state.shiny) {
            VStack(spacing: 2) {
                Image(systemName: "wifi.exclamationmark").font(.title3)
                Text("Sprite needs\ninternet").font(.system(size: 11)).multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
            .padding(6)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            .position(x: size.width / 2, y: gy - 30)
            .onTapGesture { sprites.retry(p.dex, shiny: state.shiny) }
        } else {
            ProgressView().position(x: size.width / 2, y: gy - 24)
        }
    }

    /// Points per sprite pixel, from the idle pose so every action keeps one size.
    /// Multiples of 0.5 pt = whole device pixels on a 2x screen: crisp pixel art.
    static func scale(for idle: SpriteAnimation, stageHeight: CGFloat) -> CGFloat {
        // every Pokémon looks the same size, whatever its sprite's: by the area it
        // covers (height alone made squat ones like Eevee look big next to
        // Pikachu's tall ears). No rounding to half steps and no 3.5× cap: both
        // left some smaller than others.
        let h = CGFloat(max(8, idle.footRow - idle.topRow))
        let w = idle.bodyWidth > 0 ? CGFloat(max(8, idle.bodyWidth)) : h
        // as tall as before for a typical upright one (about 4 wide to 5 tall)
        let body = (h * w).squareRoot() * 1.12
        return min(8, max(0.5, stageHeight * 0.3 / body))
    }

    @ViewBuilder
    private func effects(t: Double, x: CGFloat, headY: CGFloat) -> some View {
        if state.heart && state.ceremony == 0 {
            let rise = CGFloat((t * 18).truncatingRemainder(dividingBy: 14))
            Image(systemName: "heart.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: 0xF0507A))
                .position(x: x + 14, y: headY - 6 - rise)
        }
        if state.dirt > 0.6 && state.ceremony == 0 && !state.evolving {
            // stink lines, wavering up
            ForEach(0..<2, id: \.self) { i in
                let k = (t * 0.5 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                Text("~")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(hex: 0x9DB070).opacity(0.9 * (1 - k)))
                    .rotationEffect(.degrees(90))
                    .position(x: x + (i == 0 ? -14 : 12) + CGFloat(sin(t * 4 + Double(i) * 2)) * 2, y: headY - 2 - 16 * k)
            }
        }
        if state.sleeping {
            let k = (t * 0.8).truncatingRemainder(dividingBy: 1)
            Text("z")
                .font(.system(size: 12 + 6 * k, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(1 - k))
                .position(x: x + 16 + 10 * k, y: headY - 4 - 18 * k)
        } else if state.mood == UInt8(TP_MOOD_SAD) && state.ceremony == 0 && !state.evolving {
            Image(systemName: "drop.fill")
                .font(.system(size: 10))
                .foregroundStyle(Color(hex: 0x7EC8F0))
                .position(x: x + 16, y: headY + 4 + CGFloat(sin(t * 3)) * 2)
        }
    }
}
