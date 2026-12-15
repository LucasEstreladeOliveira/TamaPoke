import SwiftUI
import WidgetKit

/// Keeps the watch-face complication in step with the pet on screen: writes
/// what it shows to the App Group and reloads it only when that changes.
@MainActor
final class ComplicationBridge {
    static let shared = ComplicationBridge()

    private var last: ComplicationData?
    private var imagesFor = ""   // pet whose frames are saved
    private var rendering = ""   // pet whose frames are being made

    init() {
        let saved = ComplicationStore.load()
        last = saved
        imagesFor = saved?.images ?? ""
    }

    func update(_ s: PetState, name: String) {
        guard ComplicationStore.folder != nil else { return }
        let key = s.isEgg ? "egg-\(s.eggRarity)" : "\(s.species)-\(s.shiny)"
        let d = ComplicationData(name: name, species: Int(s.species), level: Int(s.level), isEgg: s.isEgg,
                                 sleeping: s.sleeping, shiny: s.shiny, images: imagesFor == key ? key : imagesFor)
        if d != last {
            last = d
            ComplicationStore.save(d)
            WidgetCenter.shared.reloadAllTimelines()
        }
        if key != imagesFor && key != rendering { makeImages(for: s, key: key) }
    }

    private func makeImages(for s: PetState, key: String) {
        rendering = key
        if s.isEgg {
            let r = ImageRenderer(content: EggShape(cracks: 0, rarity: Int(s.eggRarity), t: 0).frame(width: 26, height: 32))
            r.scale = 2
            if let egg = r.cgImage { finish(key, awake: egg, asleep: egg) } else { rendering = "" }
            return
        }
        let dex = Int(s.species), shiny = s.shiny
        Task {
            guard let set = try? await SpriteStore.shared.sprite(dex: dex, shiny: shiny),
                  let idle = set.animation(.idle)?.frames.first else {
                rendering = ""  // offline: try again on a later update
                return
            }
            let sleep = set.animations[.sleep]?.frames.first ?? idle
            finish(key, awake: Self.trim(idle), asleep: Self.trim(sleep))
        }
    }

    private func finish(_ key: String, awake: CGImage, asleep: CGImage) {
        rendering = ""
        ComplicationStore.saveImages(awake: awake, asleep: asleep)
        imagesFor = key
        if var d = last {
            d.images = key
            last = d
            ComplicationStore.save(d)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Crop a sprite frame to the creature (PMD frames have wide empty margins),
    /// keeping it square so it centres in round slots.
    static func trim(_ img: CGImage) -> CGImage {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where px[(y * w + x) * 4 + 3] > 16 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return img }
        let side = max(maxX - minX, maxY - minY) + 3
        let cx = (minX + maxX + 1) / 2, cy = (minY + maxY + 1) / 2
        let rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
        // draw into a square canvas (the crop may run past the frame's edges)
        guard let out = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        out.interpolationQuality = .none
        // CGContext's origin is bottom-left; the bitmap rows above were top-down
        out.draw(img, in: CGRect(x: -rect.minX, y: rect.maxY - CGFloat(h), width: CGFloat(w), height: CGFloat(h)))
        return out.makeImage() ?? img
    }
}
