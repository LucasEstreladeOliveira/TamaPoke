import SwiftUI
import ImageIO

/// What you can feed: five berries (their Gen 3 bag sprites, Resources/Items) and
/// candy. Each species secretly loves one berry (Pet::lovesBerry: species % 5);
/// a berry's `id` is the engine's berry number (tp_feed_berry).
enum Food: Hashable, Identifiable {
    case berry(Int)
    case candy

    static let all: [Food] = Berry.all.map { .berry($0.id) } + [.candy]

    var id: Int {
        switch self {
        case .berry(let i): i
        case .candy: 100
        }
    }
    var berry: Berry? {
        if case .berry(let i) = self { return Berry.all[i] }
        return nil
    }
    var name: String { berry?.name ?? "Candy" }
    var image: CGImage? { berry?.image ?? ItemArt.candy }
    /// Its crumbs.
    var tint: Color { berry?.tint ?? Color(hex: 0xF06898) }
}

struct Berry: Identifiable, Hashable {
    let id: Int
    let name: String
    let file: String
    let tint: Color

    static let all: [Berry] = [
        Berry(id: 0, name: "Cheri Berry", file: "cheri_berry", tint: Color(hex: 0xE0483A)),
        Berry(id: 1, name: "Oran Berry", file: "oran_berry", tint: Color(hex: 0x5078E0)),
        Berry(id: 2, name: "Lum Berry", file: "lum_berry", tint: Color(hex: 0x58B848)),
        Berry(id: 3, name: "Pecha Berry", file: "pecha_berry", tint: Color(hex: 0xF0A890)),
        Berry(id: 4, name: "Sitrus Berry", file: "sitrus_berry", tint: Color(hex: 0xE8D048)),
    ]

    var image: CGImage? { ItemArt.image(file) }
}

/// Item pictures: the bundled berry sprites, and candy drawn here.
enum ItemArt {
    private static let cache = NSCache<NSString, CGImage>()

    static func image(_ name: String) -> CGImage? {
        if let img = cache.object(forKey: name as NSString) { return img }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Items"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        cache.setObject(img, forKey: name as NSString)
        return img
    }

    /// A wrapped sweet, 24×24 like the berries.
    static let candy: CGImage? = {
        let rows = [
            "kk...kkkkkk...kk",
            "klk.kpppwppk.klk",
            "kllkppppwpppkllk",
            "klldpppwppppdllk",
            "klldppwppppldllk",
            "kllkpwpppplpkllk",
            "klk.kpppplpk.klk",
            "kk...kkkkkk...kk",
        ]
        let colours: [Character: UInt32] = ["k": 0x3A2A3A, "p": 0xF06898, "l": 0xF8C0D8, "w": 0xFFFFFF, "d": 0xC04070]
        let n = 24, ox = 4, oy = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let c = colours[ch] else { continue }
                let i = ((oy + y) * n + ox + x) * 4
                px[i] = UInt8((c >> 16) & 0xFF); px[i + 1] = UInt8((c >> 8) & 0xFF); px[i + 2] = UInt8(c & 0xFF); px[i + 3] = 255
            }
        }
        guard let data = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}

/// An item's picture, pixel-sharp.
struct ItemImage: View {
    let food: Food
    var body: some View {
        if let img = food.image {
            Image(decorative: img, scale: 1).resizable().interpolation(.none)
        } else {
            Circle().fill(food.tint)
        }
    }
}
