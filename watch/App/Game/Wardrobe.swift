import SwiftUI

/// Something to wear (AccessoryCatalog.swift has the art).
struct Accessory: Identifiable {
    enum Category: String, CaseIterable, Identifiable {
        case hats = "Hats", face = "Face", neck = "Neck", held = "Held", fun = "Fun"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .hats: "crown.fill"
            case .face: "eyeglasses"
            case .neck: "lanyardcard.fill"
            case .held: "wand.and.stars"
            case .fun: "sparkles"
            }
        }
    }

    /// Where a tap in the dressing room puts it on the Pokémon.
    enum Anchor { case head, eyes, mouth, neck, hand, beside }

    let id: String
    let name: String
    let category: Category
    let anchor: Anchor
    let art: [String]

    var width: Int { art.map(\.count).max() ?? 0 }
    var height: Int { art.count }

    static let byID: [String: Accessory] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
}

/// The accessories' pictures, made once from their pixel art.
enum AccessoryArt {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CGImage] = [:]

    static func image(_ id: String) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[id] { return c }
        guard let a = Accessory.byID[id], a.width > 0 else { return nil }
        let w = a.width, h = a.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for (y, row) in a.art.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let v = Accessory.palette[ch] else { continue }
                let i = (y * w + x) * 4
                px[i] = UInt8(v >> 16 & 0xFF); px[i + 1] = UInt8(v >> 8 & 0xFF); px[i + 2] = UInt8(v & 0xFF); px[i + 3] = 255
            }
        }
        let img = px.withUnsafeMutableBytes { buf -> CGImage? in
            CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        if let img { cache[id] = img }
        return img
    }
}

/// An accessory where it was put: its centre in sprite pixels from the centre of
/// the Pokémon's sprite frame (every PMD animation shares that centre), so it
/// stays put on any screen, at any size.
struct PlacedAccessory: Codable, Identifiable, Equatable {
    var id = UUID()
    var item: String
    var x: Double
    var y: Double
    var scale: Double = 1
    var rotation: Double = 0     // degrees
    var flipped = false
    var behind = false           // drawn behind the Pokémon (a parasol over its shoulder)
}

/// Each Pokémon's outfit, kept with the game (so it travels to the other device
/// with it, PairSync). A raised Pokémon is known by its genes (rolled when it
/// hatched, kept when it evolves), one from the game save by its Link id.
@MainActor
final class Wardrobe: ObservableObject {
    static let shared = Wardrobe()
    static let storageKey = "outfits.v1"

    @Published private(set) var outfits: [String: [PlacedAccessory]] = Wardrobe.load()

    private static func load() -> [String: [PlacedAccessory]] {
        guard let d = UserDefaults.standard.data(forKey: storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: [PlacedAccessory]].self, from: d)) ?? [:]
    }

    func reload() { outfits = Self.load() }

    static func key(for s: PetState, visitorID: String?) -> String? {
        if s.isEgg { return nil }
        if let v = visitorID { return "v-" + v }
        return "g-\(s.genes.map(String.init).joined(separator: "-"))-\(s.shiny ? 1 : 0)"
    }

    func outfit(for s: PetState, visitorID: String?) -> [PlacedAccessory] {
        Self.key(for: s, visitorID: visitorID).flatMap { outfits[$0] } ?? []
    }

    func set(_ items: [PlacedAccessory], for s: PetState, visitorID: String?) {
        guard let k = Self.key(for: s, visitorID: visitorID) else { return }
        set(items, forKey: k)
    }

    /// By its key (a traded Pokémon arrives with its outfit before it's on screen).
    func set(_ items: [PlacedAccessory], forKey k: String) {
        outfits[k] = items.isEmpty ? nil : items
        UserDefaults.standard.set(try? JSONEncoder().encode(outfits), forKey: Self.storageKey)
        PairSync.shared.localChange()
    }
}

extension GameStore {
    /// The outfit of the pet in a slot.
    func outfit(slot: Int) -> [PlacedAccessory] {
        guard team.indices.contains(slot) else { return [] }
        let s = slot == activeSlot ? state : team[slot]
        return Wardrobe.shared.outfit(for: s, visitorID: visitor(at: slot)?.id)
    }
}

/// How the Pokémon has moved in the frame shown, for what it wears to move with
/// it. An outfit is placed on the first idle frame; in any other frame each
/// accessory follows what it's on:
/// - a hat rests on the head: as high above the top of the body in the columns
///   under it as it was (a crest that folds, a head that bobs, a hop);
/// - glasses and a mouth's things follow the face (the head marker);
/// - a bow tie or a scarf, halfway between face and body;
/// - a held one, the nearer hand;
/// - anything beside it (a balloon, a sparkle), the body.
struct OutfitMotion {
    private let idle: SpriteAnimation, anim: SpriteAnimation, frame: Int

    init?(idle: SpriteAnimation, anim: SpriteAnimation, t: Double) {
        guard !idle.tops.isEmpty || !idle.heads.isEmpty else { return nil }
        self.idle = idle
        self.anim = anim
        frame = anim.index(at: t)
    }

    private func moved(_ now: CGPoint, _ then: CGPoint) -> CGSize { CGSize(width: now.x - then.x, height: now.y - then.y) }
    // without markers (nothing known but the outline), only hats move
    private var head: CGSize {
        guard let h0 = idle.heads.first, anim.heads.indices.contains(frame) else { return .zero }
        return moved(anim.heads[frame], h0)
    }
    private var body: CGSize {
        guard let c0 = idle.centres.first, anim.centres.indices.contains(frame) else { return .zero }
        return moved(anim.centres[frame], c0)
    }

    /// In sprite pixels, for an accessory placed at `p`.
    func offset(_ p: PlacedAccessory) -> CGSize {
        let a = Accessory.byID[p.item]
        let half = Double(a?.width ?? 0) * p.scale / 2, bottom = p.y + Double(a?.height ?? 0) * p.scale / 2
        let d: CGSize
        // resting on the head: a hat, or anything placed on top of the body
        let left = Int((p.x - half).rounded()), right = Int((p.x + half).rounded())
        if let t0 = idle.top(frame: 0, from: left, to: right),
           a?.anchor == .head || bottom <= Double(t0) + 2 {
            let dx = Int(head.width.rounded())
            if let t = anim.top(frame: frame, from: left + dx, to: right + dx) {
                d = CGSize(width: Double(dx), height: Double(t - t0))
            } else {
                d = head
            }
        } else {
            switch a?.anchor {
            case .eyes, .mouth, .head: d = head
            case .neck: d = CGSize(width: (head.width + body.width) / 2, height: (head.height + body.height) / 2)
            case .hand:
                // the hand it's nearer in the first idle frame
                if let ref = idle.hands.first, ref.count == 2, anim.hands.indices.contains(frame) {
                    let near = hypot(p.x - ref[0].x, p.y - ref[0].y) <= hypot(p.x - ref[1].x, p.y - ref[1].y) ? 0 : 1
                    d = moved(anim.hands[frame][near], ref[near])
                } else {
                    d = body
                }
            default: d = body
            }
        }
        // whole pixels, as the sprite moves
        return CGSize(width: d.width.rounded(), height: d.height.rounded())
    }
}

/// An outfit drawn over a Pokémon: `centre` is where its sprite frame's centre
/// is on screen, `k` points per sprite pixel, `motion` how the frame shown has moved.
struct OutfitLayer: View {
    let items: [PlacedAccessory]
    let k: CGFloat
    let centre: CGPoint
    var motion: OutfitMotion? = nil

    var body: some View {
        ZStack {
            ForEach(items) { p in
                let d = motion?.offset(p) ?? .zero
                if let img = AccessoryArt.image(p.item) {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: CGFloat(img.width) * k * p.scale, height: CGFloat(img.height) * k * p.scale)
                        .scaleEffect(x: p.flipped ? -1 : 1, y: 1)
                        .rotationEffect(.degrees(p.rotation))
                        .position(x: centre.x + (CGFloat(p.x) + d.width) * k, y: centre.y + (CGFloat(p.y) + d.height) * k)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
