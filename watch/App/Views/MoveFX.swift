import SwiftUI

/// A move being used: its effect plays from the attacker to the target.
struct Strike: Identifiable {
    let id = UUID()
    let move: Move
    let byMe: Bool
    let at: Date
    let strong: Bool
    let seed = Double.random(in: 0..<1000)

    /// When it lands (seconds after `at`): a special move flies across first;
    /// a physical one lands at the lunge's peak.
    var impact: Double { move.special ? (strong ? 0.42 : 0.3) : Battle.lungeLength / 2 }
    var burst: Double { strong ? 0.85 : 0.5 }
    var length: Double { impact + burst }
}

/// The effect of a move, drawn in type: flames for Fire, droplets for Water,
/// leaves for Grass, bolts for Electric and so on. Special moves send something
/// across (a fireball, a stream, a beam) before the burst on the target.
struct StrikeFX: View {
    let strike: Strike
    let from: CGPoint
    let to: CGPoint
    /// About the target's height / 40: how big the particles are.
    let unit: CGFloat
    let now: Date

    var body: some View {
        Canvas { ctx, _ in
            let t = now.timeIntervalSince(strike.at)
            guard t >= 0, t < strike.length else { return }
            var fx = MoveFX(ctx: ctx, type: strike.move.type, strong: strike.strong, seed: strike.seed,
                            unit: unit * (strike.strong ? 1.5 : 1), from: from, to: to)
            if strike.move.special && t < strike.impact {
                fx.projectile(CGFloat(t / strike.impact), t: t)
            } else if t >= strike.impact {
                fx.burst(CGFloat((t - strike.impact) / strike.burst), t: t)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct MoveFX {
    var ctx: GraphicsContext
    let type: String
    let strong: Bool
    let seed: Double
    let unit: CGFloat
    let from: CGPoint
    let to: CGPoint

    private var count: Int { strong ? 22 : 13 }

    /// The same "random" number for the same i and j all through the effect.
    private func r(_ i: Int, _ j: Int = 0) -> CGFloat {
        let x = sin(Double(i) * 12.9898 + Double(j) * 78.233 + seed) * 43758.5453
        return CGFloat(x - x.rounded(.down))
    }

    private func lerp(_ a: CGPoint, _ b: CGPoint, _ u: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
    }

    private func c(_ hex: UInt32, _ a: Double = 1) -> Color { Color(hex: hex).opacity(a) }

    private func dot(_ p: CGPoint, _ radius: CGFloat, _ color: Color) {
        guard radius > 0.2 else { return }
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)), with: .color(color))
    }

    private func star(_ p: CGPoint, points: Int, outer: CGFloat, inner: CGFloat, rotation: CGFloat = 0) -> Path {
        var path = Path()
        for i in 0..<(points * 2) {
            let a = CGFloat(i) * .pi / CGFloat(points) + rotation - .pi / 2
            let rad = i % 2 == 0 ? outer : inner
            let q = CGPoint(x: p.x + cos(a) * rad, y: p.y + sin(a) * rad)
            if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        path.closeSubpath()
        return path
    }

    private func diamond(_ p: CGPoint, w: CGFloat, h: CGFloat, rotation: CGFloat) -> Path {
        let pts = [CGPoint(x: 0, y: -h), CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: -w, y: 0)].map {
            CGPoint(x: p.x + $0.x * cos(rotation) - $0.y * sin(rotation), y: p.y + $0.x * sin(rotation) + $0.y * cos(rotation))
        }
        var path = Path()
        path.addLines(pts)
        path.closeSubpath()
        return path
    }

    /// A jagged line, re-jagged 20 times a second.
    private func zigzag(_ a: CGPoint, _ b: CGPoint, t: Double, k: Int, jag: CGFloat) -> Path {
        let flick = Int(t * 20)
        let n = 6
        var path = Path()
        path.move(to: a)
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(1, hypot(dx, dy))
        let nx = -dy / len, ny = dx / len
        for i in 1..<n {
            let u = CGFloat(i) / CGFloat(n)
            let off = (r(flick * 7 + i, k) - 0.5) * 2 * jag
            path.addLine(to: CGPoint(x: a.x + dx * u + nx * off, y: a.y + dy * u + ny * off))
        }
        path.addLine(to: b)
        return path
    }

    private var tint: Color { TypeChart.colour(type) }

    // MARK: across the field (special moves)

    mutating func projectile(_ u: CGFloat, t: Double) {
        let head = lerp(from, to, u)
        let s = unit
        switch type {
        case "Fire", "Dragon":
            let (core, mid, edge): (UInt32, UInt32, UInt32) = type == "Fire" ? (0xFFF3A0, 0xFFA030, 0xE0401E) : (0xE6D8FF, 0x8A5CFF, 0x3A2AA8)
            for i in 0..<8 {   // embers trailing
                let back = lerp(from, to, max(0, u - CGFloat(i) * 0.06))
                dot(CGPoint(x: back.x + (r(i, 1) - 0.5) * 6 * s, y: back.y + (r(i, 2) - 0.5) * 6 * s),
                    (3.5 - CGFloat(i) * 0.35) * s, c(edge, 0.8 - Double(i) * 0.09))
            }
            dot(head, 7 * s, c(edge))
            dot(head, 5 * s, c(mid))
            dot(head, 2.6 * s, c(core))
        case "Water":
            for i in 0..<10 {
                let p = lerp(from, to, max(0, u - CGFloat(i) * 0.05))
                let wob = sin(t * 30 + Double(i)) * 2
                dot(CGPoint(x: p.x, y: p.y + CGFloat(wob) * s), (3.4 - CGFloat(i) * 0.15) * s, c(0x4F86F0, 0.9))
                dot(CGPoint(x: p.x - s, y: p.y - s + CGFloat(wob) * s), 1.2 * s, c(0xDDEBFF, 0.9))
            }
        case "Electric":
            let bolt = zigzag(from, head, t: t, k: 0, jag: 7 * s)
            ctx.stroke(bolt, with: .color(c(0xF7D02C)), style: StrokeStyle(lineWidth: 3.5 * s, lineCap: .round, lineJoin: .round))
            ctx.stroke(bolt, with: .color(.white), style: StrokeStyle(lineWidth: 1.3 * s, lineCap: .round, lineJoin: .round))
            dot(head, 4 * s, c(0xFFF7B0))
        case "Ice":
            var beam = Path(); beam.move(to: from); beam.addLine(to: head)
            ctx.stroke(beam, with: .color(c(0x96D9D6, 0.9)), style: StrokeStyle(lineWidth: 5 * s, lineCap: .round))
            ctx.stroke(beam, with: .color(.white), style: StrokeStyle(lineWidth: 1.8 * s, lineCap: .round))
            for i in 0..<5 {
                let p = lerp(from, head, r(i, 3))
                ctx.fill(diamond(p, w: 2 * s, h: 4 * s, rotation: CGFloat(t) * 6 + CGFloat(i)), with: .color(.white))
            }
        case "Grass":
            for i in 0..<6 {
                let p = lerp(from, to, max(0, u - CGFloat(i) * 0.07))
                let side = sin(Double(i) * 2 + t * 12) * 8
                leaf(CGPoint(x: p.x, y: p.y + CGFloat(side) * s), size: 4 * s, rotation: CGFloat(t * 14) + CGFloat(i), i: i)
            }
        case "Psychic":
            for i in 0..<3 {
                let p = lerp(from, to, max(0, u - CGFloat(i) * 0.12))
                let rad = (5 + CGFloat(i) * 2) * s
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)),
                           with: .color(c(0xF95587, 0.9 - Double(i) * 0.25)), lineWidth: 2 * s)
            }
        case "Ghost", "Dark":
            let (ring, core): (UInt32, UInt32) = type == "Ghost" ? (0x735797, 0x2A1838) : (0x4A3A50, 0x15101A)
            for i in 0..<5 {
                let p = lerp(from, to, max(0, u - CGFloat(i) * 0.06))
                dot(CGPoint(x: p.x + CGFloat(sin(t * 20 + Double(i))) * 3 * s, y: p.y), (4 - CGFloat(i) * 0.6) * s, c(ring, 0.5))
            }
            dot(head, 7 * s, c(ring))
            dot(head, 4.5 * s, c(core))
        case "Fairy":
            for i in 0..<7 {
                let p = lerp(from, to, max(0, u - CGFloat(i) * 0.06))
                ctx.fill(star(CGPoint(x: p.x + (r(i, 4) - 0.5) * 10 * s, y: p.y + (r(i, 5) - 0.5) * 10 * s),
                              points: 4, outer: 3.5 * s, inner: 1.2 * s, rotation: CGFloat(t) * 4),
                         with: .color(i % 2 == 0 ? c(0xFFC0E0) : .white))
            }
        case "Flying":
            for i in 0..<3 {
                let p = lerp(from, to, max(0, u - CGFloat(i) * 0.1))
                var arc = Path()
                arc.addArc(center: p, radius: 7 * s, startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
                ctx.stroke(arc, with: .color(.white.opacity(0.9 - Double(i) * 0.25)), lineWidth: 2.2 * s)
            }
        default:   // an orb of its colour with sparks behind
            for i in 0..<6 {
                let p = lerp(from, to, max(0, u - CGFloat(i) * 0.06))
                dot(p, (3.2 - CGFloat(i) * 0.4) * s, tint.opacity(0.7 - Double(i) * 0.1))
            }
            dot(head, 6 * s, tint)
            dot(head, 3 * s, .white.opacity(0.9))
        }
    }

    private func leaf(_ p: CGPoint, size: CGFloat, rotation: CGFloat, i: Int) {
        var g = ctx
        g.translateBy(x: p.x, y: p.y)
        g.rotate(by: .radians(rotation))
        let shape = Path(ellipseIn: CGRect(x: -size, y: -size * 0.45, width: size * 2, height: size * 0.9))
        g.fill(shape, with: .color(i % 2 == 0 ? c(0x5DBB3F) : c(0x8BD85A)))
        var vein = Path(); vein.move(to: CGPoint(x: -size, y: 0)); vein.addLine(to: CGPoint(x: size, y: 0))
        g.stroke(vein, with: .color(c(0x2F7A22)), lineWidth: max(0.5, size * 0.15))
    }

    // MARK: on the target

    mutating func burst(_ u: CGFloat, t: Double) {
        guard u >= 0, u <= 1 else { return }
        let p = to, s = unit, n = count
        let fade = Double(1 - u)
        // a flash where it lands
        if u < 0.22 {
            dot(p, (strong ? 8 + 26 * u : 5 + 14 * u) * s, .white.opacity(Double((strong ? 0.7 : 0.5) * (1 - u / 0.22))))
        }
        switch type {
        case "Fire", "Dragon":
            let colours: [UInt32] = type == "Fire" ? [0xFFF3A0, 0xFFC040, 0xFF8A2A, 0xE0401E] : [0xE6D8FF, 0xA47CFF, 0x6A48F0, 0x3A2AA8]
            for i in 0..<n {
                let life = min(1, u * (0.8 + r(i) * 0.5))
                let a = r(i, 1) * 2 * .pi
                let spread = (6 + 18 * life) * s * (0.5 + r(i, 2))
                let swirl = type == "Dragon" ? CGFloat(sin(Double(life) * 8 + Double(i))) * 6 * s : 0
                let q = CGPoint(x: p.x + cos(a) * spread * 0.7 + swirl, y: p.y + sin(a) * spread * 0.4 - 34 * life * s * (0.6 + r(i, 3)))
                let col = colours[min(3, Int(life * 4))]
                dot(q, (5.5 - 4 * life) * s * (0.7 + r(i, 4) * 0.6), c(col, Double(1 - life * 0.85)))
            }
        case "Water":
            for i in 0..<n {
                let a = -CGFloat.pi * (0.1 + 0.8 * r(i))
                let v = (22 + 22 * r(i, 1)) * s
                let q = CGPoint(x: p.x + cos(a) * v * u, y: p.y + sin(a) * v * u + 70 * u * u * s)
                dot(q, 3 * s * (0.7 + r(i, 2) * 0.6), c(0x4F86F0, fade))
                dot(CGPoint(x: q.x - 0.8 * s, y: q.y - 0.8 * s), 1 * s, .white.opacity(fade))
            }
            let w = (10 + 30 * u) * s
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - w, y: p.y + 6 * s - w * 0.3, width: w * 2, height: w * 0.6)),
                       with: .color(c(0xBFD8FF, fade)), lineWidth: 2 * s)
        case "Grass":
            for i in 0..<n {
                let a = r(i) * 2 * .pi + u * 5
                let rad = (8 + 22 * u) * s * (0.6 + r(i, 1) * 0.6)
                var g = self
                g.ctx.opacity = fade
                g.leaf(CGPoint(x: p.x + cos(a) * rad, y: p.y + sin(a) * rad * 0.7), size: 4 * s, rotation: a * 2 + u * 8, i: i)
            }
        case "Electric":
            for k in 0..<(strong ? 7 : 4) {
                let a = r(k, 9) * 2 * .pi + CGFloat(Int(t * 20)) * 0.4
                let len = (22 + 18 * r(k, 8)) * s
                let end = CGPoint(x: p.x + cos(a) * len, y: p.y + sin(a) * len)
                let bolt = zigzag(p, end, t: t, k: k, jag: 5 * s)
                ctx.stroke(bolt, with: .color(c(0xF7D02C, fade)), style: StrokeStyle(lineWidth: 3 * s, lineCap: .round, lineJoin: .round))
                ctx.stroke(bolt, with: .color(.white.opacity(fade)), style: StrokeStyle(lineWidth: 1.1 * s, lineCap: .round, lineJoin: .round))
            }
            if Int(t * 20) % 2 == 0 { dot(p, 9 * s, c(0xFFF7B0, 0.5 * fade)) }
        case "Ice":
            for i in 0..<n {
                let a = r(i) * 2 * .pi
                let rad = (4 + 28 * u) * s * (0.5 + r(i, 1))
                let q = CGPoint(x: p.x + cos(a) * rad, y: p.y + sin(a) * rad)
                ctx.fill(diamond(q, w: 2.2 * s, h: 4.5 * s, rotation: a + u * 3), with: .color(i % 3 == 0 ? .white.opacity(fade) : c(0x96D9D6, fade)))
            }
        case "Fighting", "Normal":
            let rad = (strong ? 10 + 22 * min(1, u * 2) : 5 + 11 * min(1, u * 2)) * s
            ctx.fill(star(p, points: 8, outer: rad, inner: rad * 0.5, rotation: r(1) * 0.6),
                     with: .color(.white.opacity(fade)))
            ctx.stroke(star(p, points: 8, outer: rad, inner: rad * 0.5, rotation: r(1) * 0.6),
                       with: .color((type == "Fighting" ? c(0xE0602A) : c(0xA8A77A)).opacity(fade)), lineWidth: 2 * s)
            for i in 0..<6 {
                let a = CGFloat(i) / 6 * 2 * .pi + r(i) * 0.3
                var line = Path()
                line.move(to: CGPoint(x: p.x + cos(a) * rad * 1.1, y: p.y + sin(a) * rad * 1.1))
                line.addLine(to: CGPoint(x: p.x + cos(a) * rad * 1.6, y: p.y + sin(a) * rad * 1.6))
                ctx.stroke(line, with: .color(.white.opacity(fade)), lineWidth: 1.6 * s)
            }
        case "Poison":
            for i in 0..<n {
                let life = min(1, u * (0.8 + r(i) * 0.4))
                let q = CGPoint(x: p.x + (r(i, 1) - 0.5) * 30 * s + CGFloat(sin(Double(life) * 9 + Double(i))) * 3 * s,
                                y: p.y + 8 * s - 36 * life * s * (0.5 + r(i, 2)))
                let rad = (2 + 3.5 * r(i, 3)) * s * (life > 0.85 ? 1.4 : 1)
                dot(q, rad, c(0xA33EA1, 0.65 * Double(1 - life)))
                ctx.stroke(Path(ellipseIn: CGRect(x: q.x - rad, y: q.y - rad, width: rad * 2, height: rad * 2)),
                           with: .color(c(0xE4A6F0, Double(1 - life))), lineWidth: 0.8 * s)
            }
        case "Ground", "Rock":
            let rock = type == "Rock"
            for i in 0..<(n * 2 / 3) {
                let q: CGPoint
                if rock {   // falling on it, then bouncing off
                    let land = min(1, u * 2.5)
                    let after = max(0, u - 0.4)
                    q = CGPoint(x: p.x + (r(i) - 0.5) * 28 * s + (r(i, 4) - 0.5) * 40 * s * after,
                                y: p.y - 60 * s * (1 - land) + (r(i, 1) - 0.5) * 14 * s - 30 * s * after * (1 - after * 2))
                } else {    // thrown up from the ground under it
                    let a = -CGFloat.pi * (0.15 + 0.7 * r(i))
                    let v = (24 + 20 * r(i, 1)) * s
                    q = CGPoint(x: p.x + cos(a) * v * u, y: p.y + 14 * s + sin(a) * v * u * 1.4 + 80 * u * u * s)
                }
                let w = (3 + 3 * r(i, 2)) * s
                let rect = Path(CGRect(x: q.x - w, y: q.y - w * 0.8, width: w * 2, height: w * 1.6))
                ctx.fill(rect, with: .color(rock ? c(0x9A8F72, fade) : c(0xC89A50, fade)))
                ctx.stroke(rect, with: .color(c(0x4A3A24, fade)), lineWidth: 0.8 * s)
            }
            if !rock {
                let w = (14 + 24 * u) * s
                dot(CGPoint(x: p.x, y: p.y + 14 * s), 0, .clear)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - w, y: p.y + 12 * s - w * 0.2, width: w * 2, height: w * 0.4)),
                         with: .color(c(0xE2BF65, 0.5 * fade)))
            }
        case "Flying":
            for i in 0..<(strong ? 5 : 3) {
                var arc = Path()
                let start = Double(u) * 540 + Double(i) * 120
                arc.addArc(center: p, radius: (10 + 6 * CGFloat(i)) * s * (0.8 + u * 0.5),
                           startAngle: .degrees(start), endAngle: .degrees(start + 110), clockwise: false)
                ctx.stroke(arc, with: .color(.white.opacity(0.9 * fade)), style: StrokeStyle(lineWidth: 2.2 * s, lineCap: .round))
            }
        case "Psychic":
            for i in 0..<3 {
                let v = max(0, min(1, u * 1.6 - CGFloat(i) * 0.25))
                let rad = (6 + 30 * v) * s
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad * 0.8, width: rad * 2, height: rad * 1.6)),
                           with: .color(c(0xF95587, Double(1 - v))), lineWidth: 2.4 * s)
            }
            for i in 0..<6 {
                let a = r(i) * 2 * .pi + u * 3
                ctx.fill(star(CGPoint(x: p.x + cos(a) * 20 * s * u, y: p.y + sin(a) * 16 * s * u), points: 4, outer: 3 * s, inner: 1 * s),
                         with: .color(c(0xFFC2D6, fade)))
            }
        case "Bug":
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2 * .pi + t * 9 * (i % 2 == 0 ? 1 : -1)
                let rad = (10 + 10 * r(i)) * s
                let q = CGPoint(x: p.x + CGFloat(cos(a)) * rad, y: p.y + CGFloat(sin(a * 2)) * rad * 0.5)
                dot(q, 1.8 * s, c(0xA6B91A, fade))
                dot(CGPoint(x: q.x + 1.2 * s, y: q.y - 0.8 * s), 0.9 * s, .white.opacity(0.7 * fade))
            }
        case "Ghost":
            for i in 0..<n {
                let a = r(i) * 2 * .pi + u * 4
                let rad = (4 + 26 * u) * s * (0.6 + r(i, 1) * 0.5)
                dot(CGPoint(x: p.x + cos(a) * rad, y: p.y + sin(a) * rad * 0.8 - 10 * u * s), (4 - 2 * u) * s, c(0x735797, 0.75 * fade))
            }
            dot(p, 10 * s * (1 - u), c(0x2A1838, 0.6 * fade))
        case "Dark", "Steel":
            let dark = type == "Dark"
            for k in 0..<(strong ? 3 : 2) {
                let v = max(0, min(1, u * 2.4 - CGFloat(k) * 0.35))
                guard v > 0 else { continue }
                let a = CGFloat(k) * 0.9 + 0.7
                let len = 26 * s
                let start = CGPoint(x: p.x - cos(a) * len, y: p.y - sin(a) * len)
                let end = CGPoint(x: p.x + cos(a) * len, y: p.y + sin(a) * len)
                var slash = Path(); slash.move(to: start); slash.addLine(to: lerp(start, end, v))
                ctx.stroke(slash, with: .color(dark ? c(0x6A4A80, fade) : c(0xE8E8F2, fade)), style: StrokeStyle(lineWidth: 5 * s, lineCap: .round))
                ctx.stroke(slash, with: .color(dark ? c(0x15101A, fade) : .white.opacity(fade)), style: StrokeStyle(lineWidth: 2 * s, lineCap: .round))
            }
            if !dark {
                for i in 0..<5 {
                    let q = CGPoint(x: p.x + (r(i) - 0.5) * 40 * s, y: p.y + (r(i, 1) - 0.5) * 30 * s)
                    ctx.fill(star(q, points: 4, outer: 4 * s * (1 - u), inner: 1.2 * s), with: .color(.white.opacity(fade)))
                }
            }
        case "Fairy":
            for i in 0..<n {
                let a = r(i) * 2 * .pi
                let rad = (6 + 24 * u) * s * (0.6 + r(i, 1) * 0.6)
                let q = CGPoint(x: p.x + cos(a) * rad, y: p.y + sin(a) * rad * 0.8 - 12 * u * s)
                ctx.fill(star(q, points: 4, outer: 3.6 * s, inner: 1.2 * s, rotation: u * 3),
                         with: .color(i % 3 == 0 ? .white.opacity(fade) : c(0xFF9CCF, fade)))
            }
            for i in 0..<3 {
                let q = CGPoint(x: p.x + (CGFloat(i) - 1) * 14 * s, y: p.y - 10 * s - 26 * u * s)
                ctx.draw(Text("♥").font(.system(size: 9 * s, weight: .heavy)).foregroundStyle(c(0xF0507A, fade)), at: q)
            }
        default:
            for i in 0..<n {
                let a = r(i) * 2 * .pi
                let rad = (4 + 26 * u) * s
                dot(CGPoint(x: p.x + cos(a) * rad, y: p.y + sin(a) * rad), 2.5 * s, tint.opacity(fade))
            }
        }
    }
}
