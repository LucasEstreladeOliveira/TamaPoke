import SwiftUI
import UIKit

/// The pet's habitat (the board's biomes: 0 meadow, 1 beach, 2 forest,
/// 3 volcano, 4 mountain, 5 snow), lit by the real time of day.
///
/// Pixel art from tools/make_watch_scenes.py, drawn at 1.5 or 2 points a pixel
/// (close to the sprites' own zoom) with its ground line on the stage's, where
/// the pet stands. A strip of clouds drifts across, a pixel at a time.
struct SceneBackground: View {
    let biome: Int
    let date: Date
    let lightsOff: Bool
    var groundLine: CGFloat = 0.74

    @Environment(\.isLuminanceReduced) private var dimmed

    enum Light: String { case day, dusk, night }

    var light: Light {
        var h = Calendar.current.component(.hour, from: date)
        #if DEBUG
        if let forced = UserDefaults.standard.string(forKey: "hour").flatMap(Int.init) { h = forced }  // -hour 12
        #endif
        if (7..<18).contains(h) { return .day }
        if (18..<20).contains(h) || h == 6 { return .dusk }
        return .night
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let p = SceneArt.pointsPerPixel(for: size, groundLine: groundLine)
            let sceneW = SceneArt.width * p, sceneH = SceneArt.height * p
            let top = size.height * groundLine - SceneArt.groundRow * p
            let name = "\(SceneArt.biomes[min(max(biome, 0), 5)])_\(light.rawValue)"
            ZStack(alignment: .topLeading) {
                if let img = SceneArt.image(name) {
                    Image(uiImage: img).interpolation(.none).resizable()
                        .frame(width: sceneW, height: sceneH)
                        .offset(x: (size.width - sceneW) / 2, y: top)
                }
                if let clouds = SceneArt.image(name + "_clouds") {
                    TimelineView(.periodic(from: .now, by: dimmed ? 3600 : 2)) { tl in  // still while dimmed
                        // one pixel every 2 s: a full loop in about 7 minutes
                        let step = dimmed ? 0 : Int((tl.date.timeIntervalSinceReferenceDate / 2).truncatingRemainder(dividingBy: 1_000_000))
                        let shift = CGFloat(step % Int(SceneArt.cloudWidth)) * p
                        let stripW = SceneArt.cloudWidth * p
                        HStack(spacing: 0) {
                            ForEach(0..<2, id: \.self) { _ in
                                Image(uiImage: clouds).interpolation(.none).resizable()
                                    .frame(width: stripW, height: SceneArt.cloudHeight * p)
                            }
                        }
                        .offset(x: (size.width - sceneW) / 2 - shift, y: top + SceneArt.cloudY * p)
                    }
                }
                if lightsOff {
                    Color.black.opacity(0.5)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
        }
        .background(Color.black)
    }
}

/// The scene images and their geometry (keep in sync with make_watch_scenes.py).
enum SceneArt {
    static let biomes = ["meadow", "beach", "forest", "volcano", "mountain", "snow"]
    static let width: CGFloat = 112, height: CGFloat = 144
    static let groundRow: CGFloat = 144 - 38
    static let cloudWidth: CGFloat = 224, cloudHeight: CGFloat = 40, cloudY: CGFloat = 30

    /// The smallest of 1.5 / 2 / 2.5... points a pixel that still covers the
    /// screen with the ground line in place (whole device pixels on a 2x screen).
    static func pointsPerPixel(for size: CGSize, groundLine: CGFloat) -> CGFloat {
        let need = max(size.width / width,
                       size.height * groundLine / groundRow,
                       size.height * (1 - groundLine) / (height - groundRow))
        return max(1.5, (need * 2).rounded(.up) / 2)
    }

    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ name: String) -> UIImage? {
        if let img = cache.object(forKey: name as NSString) { return img }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Scenes"),
              let img = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}

/// The egg, drawn: its spots tell the rarity (green common, blue rare, gold legendary).
struct EggShape: View {
    let cracks: Int
    let rarity: Int
    let t: Double

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let rect = CGRect(x: w * 0.1, y: h * 0.05, width: w * 0.8, height: h * 0.9)
            var egg = Path()
            egg.move(to: CGPoint(x: rect.midX, y: rect.minY))
            egg.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.62),
                         control1: CGPoint(x: rect.midX + rect.width * 0.42, y: rect.minY),
                         control2: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.3))
            egg.addCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                         control1: CGPoint(x: rect.maxX, y: rect.maxY - rect.height * 0.1),
                         control2: CGPoint(x: rect.midX + rect.width * 0.3, y: rect.maxY))
            egg.addCurve(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.62),
                         control1: CGPoint(x: rect.midX - rect.width * 0.3, y: rect.maxY),
                         control2: CGPoint(x: rect.minX, y: rect.maxY - rect.height * 0.1))
            egg.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                         control1: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.3),
                         control2: CGPoint(x: rect.midX - rect.width * 0.42, y: rect.minY))
            ctx.fill(egg, with: .color(Color(hex: 0xFBF6E6)))
            let spot: Color = rarity >= 3 ? Color(hex: 0xE2B33C) : rarity == 2 ? Color(hex: 0x4F93C4) : Color(hex: 0x58B868)
            var inner = ctx
            inner.clip(to: egg)
            for (x, y, r) in [(0.3, 0.35, 0.12), (0.66, 0.28, 0.09), (0.55, 0.62, 0.14), (0.25, 0.72, 0.08), (0.8, 0.6, 0.07)] {
                inner.fill(Path(ellipseIn: CGRect(x: rect.minX + rect.width * x - rect.width * r,
                                                  y: rect.minY + rect.height * y - rect.width * r,
                                                  width: rect.width * r * 2, height: rect.width * r * 2)),
                           with: .color(spot))
            }
            if rarity >= 3 {  // legendary shimmer
                let s = (sin(t * 3) + 1) / 2
                inner.fill(egg, with: .color(.white.opacity(0.15 * s)))
            }
            ctx.stroke(egg, with: .color(Color(hex: 0x2A2A36)), lineWidth: 1.5)
            // cracks: one more per tap
            for c in 0..<min(cracks, 3) {
                var p = Path()
                let y0 = rect.minY + rect.height * (0.3 + 0.15 * Double(c))
                let x0 = rect.minX + rect.width * (c % 2 == 0 ? 0.2 : 0.45)
                p.move(to: CGPoint(x: x0, y: y0))
                for k in 1...4 {
                    p.addLine(to: CGPoint(x: x0 + rect.width * 0.09 * Double(k), y: y0 + (k % 2 == 0 ? -5 : 5)))
                }
                ctx.stroke(p, with: .color(Color(hex: 0x2A2A36)), lineWidth: 1.2)
            }
        }
    }
}
