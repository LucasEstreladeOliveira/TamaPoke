#if os(watchOS)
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
        // "-anim": frames saved before the complication animated were a single still
        let key = s.isEgg ? "egg-\(s.eggRarity)" : "\(s.species)-\(s.shiny)-anim"
        let d = ComplicationData(name: name, species: Int(s.species), level: Int(s.level), isEgg: s.isEgg,
                                 sleeping: s.sleeping, shiny: s.shiny, images: imagesFor == key ? key : imagesFor,
                                 frames: last?.frames)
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
            if let egg = r.cgImage { finish(key, awake: [egg], durations: nil, asleep: egg) } else { rendering = "" }
            return
        }
        let dex = Int(s.species), shiny = s.shiny
        Task {
            guard let set = try? await SpriteStore.shared.sprite(dex: dex, shiny: shiny),
                  let idle = set.animation(.idle), let still = idle.frames.first else {
                rendering = ""  // offline: try again on a later update
                return
            }
            let sleep = set.animations[.sleep]?.frames.first ?? still
            // one crop for every idle frame, so the creature doesn't jitter between them
            let awake = Self.trim(idle.frames)
            finish(key, awake: awake, durations: awake.count > 1 ? idle.durations : nil, asleep: Self.trim([sleep])[0])
        }
    }

    /// The app is going to the background: start a new (short) animated stretch
    /// on the watch face, at most every 10 minutes.
    private var lastWake = Date.distantPast

    func appWillRest() {
        guard ComplicationStore.folder != nil, last?.frames != nil,
              Date().timeIntervalSince(lastWake) > 600 else { return }
        lastWake = Date()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func finish(_ key: String, awake: [CGImage], durations: [Double]?, asleep: CGImage) {
        rendering = ""
        ComplicationStore.saveImages(awake: awake, asleep: asleep)
        imagesFor = key
        if var d = last {
            d.images = key
            d.frames = durations
            last = d
            ComplicationStore.save(d)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Crop sprite frames (all the same size) to the creature: PMD frames have
    /// wide empty margins. One square box covers every frame, so an animation
    /// keeps its place, and it centres in round slots.
    static func trim(_ imgs: [CGImage]) -> [CGImage] {
        guard let first = imgs.first else { return imgs }
        let w = first.width, h = first.height
        var minX = w, minY = h, maxX = -1, maxY = -1
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for img in imgs where img.width == w && img.height == h {
            for i in px.indices { px[i] = 0 }
            guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return imgs }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            for y in 0..<h {
                for x in 0..<w where px[(y * w + x) * 4 + 3] > 16 {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= minX else { return imgs }
        let side = max(maxX - minX, maxY - minY) + 3
        let cx = (minX + maxX + 1) / 2, cy = (minY + maxY + 1) / 2
        let rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
        return imgs.map { img in
            // draw into a square canvas (the crop may run past the frame's edges)
            guard let out = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
            out.interpolationQuality = .none
            // CGContext's origin is bottom-left; the bitmap rows above were top-down
            out.draw(img, in: CGRect(x: -rect.minX, y: rect.maxY - CGFloat(img.height),
                                     width: CGFloat(img.width), height: CGFloat(img.height)))
            return out.makeImage() ?? img
        }
    }
}

#else
import Foundation

/// The iPhone has no watch-face complication (the watch app keeps its own).
@MainActor
final class ComplicationBridge {
    static let shared = ComplicationBridge()
    func update(_ state: PetState, name: String) {}
    func appWillRest() {}
}
#endif
