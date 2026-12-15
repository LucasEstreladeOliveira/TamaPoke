import SwiftUI

// Dirt drawn on the creature as hygiene drops, in place of poop emoji: mud
// splotches that appear one by one and grow, specks, and a brownish cast, all
// on the sprite's own pixels (masked by the frame) and on its pixel grid.

extension PetState {
    /// 0 clean ... 1 filthy. Nothing shows above 85 hygiene; poops (which make
    /// hygiene drop faster) add a little.
    var dirt: Double {
        guard !isEgg else { return 0 }
        return max(0, min(1, (85 - Double(hygiene)) / 75 + Double(poops) * 0.08))
    }
}

enum DirtArt {
    private static let cache = NSCache<NSString, CGImage>()

    /// A dirt layer the size of one animation frame (in sprite pixels), placed
    /// from the frame's centre with the idle pose's body, so it stays put
    /// across animations (PMD frames all share their centre). Cached by level
    /// step: drawing it is a few thousand pixel tests.
    static func image(level: Double, frame: CGSize, idle: SpriteAnimation, seed: Int) -> CGImage? {
        let step = Int((max(0, min(1, level)) * 20).rounded())
        guard step > 0 else { return nil }
        let w = Int(frame.width), h = Int(frame.height)
        let key = "\(seed)-\(w)x\(h)-\(idle.topRow)-\(idle.footRow)-\(step)" as NSString
        if let img = cache.object(forKey: key) { return img }
        guard let img = draw(level: Double(step) / 20, w: w, h: h, idle: idle, seed: seed) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }

    private struct Rng {
        var s: UInt64
        mutating func next() -> Double {
            s &+= 0x9E3779B97F4A7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Double((z ^ (z >> 31)) >> 11) * 0x1p-53   // not 1 << 53: Int is 32-bit on the watch
        }
    }

    private static func hash(_ x: Int, _ y: Int, _ seed: Int) -> Double {
        var r = Rng(s: UInt64(bitPattern: Int64(x &* 73856093 ^ y &* 19349663 ^ seed &* 83492791)))
        return r.next()
    }

    private static func draw(level: Double, w: Int, h: Int, idle: SpriteAnimation, seed: Int) -> CGImage? {
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // body, relative to the frame's centre (from idle), in this frame's pixels
        let cx = Double(w) / 2, cy = Double(h) / 2
        let top = cy + Double(idle.topRow) - Double(idle.size.height) / 2
        let foot = cy + Double(idle.footRow) - Double(idle.size.height) / 2
        let bodyH = max(6, foot - top)
        // CGContext's origin is bottom-left: flip so rows count from the top
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        func dot(_ x: Int, _ y: Int, _ c: (Double, Double, Double, Double)) {
            guard x >= 0, y >= 0, x < w, y < h else { return }
            ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
            ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
        // a brownish cast over everything, deepening slowly
        ctx.setFillColor(red: 0.42, green: 0.29, blue: 0.17, alpha: 0.28 * level)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let mud = (0.42, 0.29, 0.17, 0.9), dark = (0.29, 0.2, 0.12, 0.92), wet = (0.55, 0.4, 0.24, 0.85)
        // splotches: each appears at its own level and grows
        var rng = Rng(s: UInt64(seed) &* 2654435761 &+ 1)
        let count = 10
        for i in 0..<count {
            let x = cx + (rng.next() - 0.5) * bodyH * 0.75
            let y = top + bodyH * (0.2 + 0.75 * rng.next())
            let maxR = 1.2 + 2.2 * rng.next()
            let colour = [mud, dark, wet][Int(rng.next() * 3) % 3]
            let appears = Double(i) / Double(count) * 0.8
            let grow = max(0, min(1, (level - appears) / 0.3))
            guard grow > 0 else { continue }
            let r = maxR * (0.4 + 0.6 * grow)
            for yy in Int(y - r - 1)...Int(y + r + 1) {
                for xx in Int(x - r - 1)...Int(x + r + 1) {
                    let d = hypot(Double(xx) + 0.5 - x, Double(yy) + 0.5 - y)
                    if d <= r - 0.6 * hash(xx, yy, seed + i) { dot(xx, yy, colour) }
                }
            }
        }
        // specks across the body
        for yy in Int(top)..<Int(foot) {
            for xx in Int(cx - bodyH * 0.5)..<Int(cx + bodyH * 0.5) where hash(xx, yy, seed) < level * 0.1 {
                dot(xx, yy, dark)
            }
        }
        return ctx.makeImage()
    }
}

extension View {
    /// Dirt on a sprite drawn at `frame`: put on the sprite's Image (same frame size).
    func dirt(_ level: Double, frame: CGImage, idle: SpriteAnimation, seed: Int) -> some View {
        overlay {
            if level > 0, let d = DirtArt.image(level: level, frame: CGSize(width: frame.width, height: frame.height),
                                                idle: idle, seed: seed) {
                Image(decorative: d, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .mask {
                        Image(decorative: frame, scale: 1).resizable().interpolation(.none)
                    }
                    .allowsHitTesting(false)
            }
        }
    }
}
