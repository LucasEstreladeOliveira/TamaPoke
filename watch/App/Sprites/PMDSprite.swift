import CoreGraphics
import Foundation
import ImageIO

/// The animations TamaPoke uses, mapped to PMD SpriteCollab animation names and
/// sheet rows. Same choice as tools/pack_pmd.py: rows are directions
/// (0 down, 2 right, 6 left); single-row sheets use row 0.
enum PetAction: String, CaseIterable, Sendable {
    case idle, walkLeft, walkRight, sleep, eat, hurt, hop, attack

    var animName: String {
        switch self {
        case .idle: "Idle"
        case .walkLeft, .walkRight: "Walk"
        case .sleep: "Sleep"
        case .eat: "Eat"
        case .hurt: "Hurt"
        case .hop: "Hop"
        case .attack: "Attack"
        }
    }

    var row: Int {
        switch self {
        case .walkLeft: 6
        case .walkRight: 2
        default: 0
        }
    }

    /// What to show when the species has no such animation (only ~1/4 have Eat).
    var fallback: PetAction? {
        switch self {
        case .eat: .attack
        case .hop: .idle
        case .attack, .hurt, .sleep, .walkLeft, .walkRight: .idle
        case .idle: nil
        }
    }

    /// Every PNG file name a full sprite set needs.
    static var sheetNames: Set<String> { Set(allCases.map(\.animName)) }
}

struct SpriteAnimation: Sendable {
    let frames: [CGImage]
    let durations: [Double]  // seconds per frame
    let size: CGSize         // frame size in sprite pixels
    let footRow: Int         // lowest opaque row (+1) across frames, to stand on the ground
    let topRow: Int          // highest opaque row across frames
    var bodyWidth = 0        // opaque columns across frames (0: not measured)

    var cycle: Double { durations.reduce(0, +) }

    func frame(at t: Double) -> CGImage {
        guard frames.count > 1, cycle > 0 else { return frames[0] }
        var x = t.truncatingRemainder(dividingBy: cycle)
        for (i, d) in durations.enumerated() {
            if x < d { return frames[i] }
            x -= d
        }
        return frames[frames.count - 1]
    }
}

struct SpriteSet: Sendable {
    let animations: [PetAction: SpriteAnimation]

    func animation(_ action: PetAction) -> SpriteAnimation? {
        var a: PetAction? = action
        while let cur = a {
            if let anim = animations[cur] { return anim }
            a = cur.fallback
        }
        return animations.values.first
    }

    var thumbnail: CGImage? { animation(.idle)?.frames.first }
}

/// Parsed AnimData.xml: name -> (frame size, durations) with CopyOf resolved.
struct AnimData {
    struct Anim { let width: Int; let height: Int; let durations: [Int]; let sheet: String }
    let anims: [String: Anim]

    /// Sheet (PNG base name) used by each animation we need.
    func sheet(for name: String) -> String? { anims[name]?.sheet }

    init(xml: Data) throws {
        let parser = AnimDataParser()
        let p = XMLParser(data: xml)
        p.delegate = parser
        guard p.parse() else { throw SpriteError.badAnimData }
        var out: [String: Anim] = [:]
        for raw in parser.anims {
            if let w = raw.width, let h = raw.height {
                out[raw.name] = Anim(width: w, height: h, durations: raw.durations, sheet: raw.name)
            }
        }
        for raw in parser.anims where raw.width == nil {
            if let copy = raw.copyOf, let target = out[copy] { out[raw.name] = target }
        }
        anims = out
    }
}

enum SpriteError: Error {
    case badAnimData, noIdle, badImage
}

private final class AnimDataParser: NSObject, XMLParserDelegate {
    struct Raw { var name = ""; var width: Int?; var height: Int?; var durations: [Int] = []; var copyOf: String? }
    var anims: [Raw] = []
    private var cur: Raw?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "Anim" { cur = Raw() }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "Name": cur?.name = v
        case "FrameWidth": cur?.width = Int(v)
        case "FrameHeight": cur?.height = Int(v)
        case "Duration": if let d = Int(v) { cur?.durations.append(d) }
        case "CopyOf": cur?.copyOf = v
        case "Anim": if let c = cur { anims.append(c) }; cur = nil
        default: break
        }
        text = ""
    }
}

enum PMDDecoder {
    /// PMD durations are game frames at 60 fps; the board plays them 1.4x slower
    /// with a 70 ms floor (pack_pmd.py) because the original pace feels rushed.
    static func seconds(_ frames: Int) -> Double { max(0.07, Double(frames) / 60.0 * 1.4) }

    /// Build a sprite set from AnimData.xml and the sheets that exist (`sheet` -> PNG data).
    /// With `row`, only idle, attack and hurt, seen from that direction (a battle).
    static func decode(animData: Data, sheets: [String: Data], row: Int? = nil) throws -> SpriteSet {
        let data = try AnimData(xml: animData)
        var out: [PetAction: SpriteAnimation] = [:]
        var images: [String: CGImage] = [:]
        for action in row == nil ? PetAction.allCases : [.idle, .attack, .hurt] {
            guard let anim = data.anims[action.animName] else { continue }
            let sheetName = anim.sheet
            if images[sheetName] == nil, let png = sheets[sheetName] {
                images[sheetName] = cgImage(png)
            }
            guard let sheet = images[sheetName] else { continue }
            if let a = slice(sheet: sheet, anim: anim, row: row ?? action.row) { out[action] = a }
        }
        guard out[.idle] != nil else { throw SpriteError.noIdle }
        return SpriteSet(animations: out)
    }

    static func cgImage(_ png: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func slice(sheet: CGImage, anim: AnimData.Anim, row: Int) -> SpriteAnimation? {
        let fw = anim.width, fh = anim.height
        guard fw > 0, fh > 0 else { return nil }
        let rows = sheet.height / fh
        let r = rows > row ? row : 0
        let n = min(anim.durations.count, sheet.width / fw, 24)
        guard n > 0 else { return nil }
        var frames: [CGImage] = []
        for i in 0..<n {
            guard let f = sheet.cropping(to: CGRect(x: i * fw, y: r * fh, width: fw, height: fh)) else { return nil }
            frames.append(f)
        }
        let (top, foot, width) = opaqueRows(frames, width: fw, height: fh)
        return SpriteAnimation(frames: frames,
                               durations: anim.durations.prefix(n).map(seconds),
                               size: CGSize(width: fw, height: fh),
                               footRow: foot, topRow: top, bodyWidth: width)
    }

    /// Topmost and bottommost (+1) rows with an opaque pixel in any frame, and
    /// how many columns wide the opaque part is.
    static func opaqueRows(_ frames: [CGImage], width: Int, height: Int) -> (Int, Int, Int) {
        var top = height, foot = 0, left = width, right = 0
        let bytesPerRow = width * 4
        var buf = [UInt8](repeating: 0, count: bytesPerRow * height)
        let space = CGColorSpaceCreateDeviceRGB()
        for f in frames {
            buf.withUnsafeMutableBytes { ptr in
                ptr.initializeMemory(as: UInt8.self, repeating: 0)
                guard let ctx = CGContext(data: ptr.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                ctx.draw(f, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            // the bitmap's first row in memory is the top of the image
            for y in 0..<height {
                var any = false
                let base = y * bytesPerRow
                var x = 3
                while x < bytesPerRow {
                    if buf[base + x] >= 128 { any = true; left = min(left, x / 4); right = max(right, x / 4 + 1) }
                    x += 4
                }
                if any { top = min(top, y); foot = max(foot, y + 1) }
            }
        }
        return top >= foot ? (0, height, width) : (top, foot, right - left)
    }
}
