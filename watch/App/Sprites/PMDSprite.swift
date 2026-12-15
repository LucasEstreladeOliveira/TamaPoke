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
    /// Per frame, in sprite pixels from the frame's centre, for what's worn to move
    /// with the Pokémon (OutfitMotion): its head (the face) and body, from the
    /// sprite's offsets sheet (or PMDDecoder.track without one); its two hands
    /// (only from offsets); and the top of the body in each column (`Int16.max`
    /// where the column is empty), for a hat to rest on.
    var heads: [CGPoint] = []
    var centres: [CGPoint] = []
    var hands: [[CGPoint]] = []
    var tops: [[Int16]] = []

    var cycle: Double { durations.reduce(0, +) }

    func frame(at t: Double) -> CGImage { frames[index(at: t)] }

    func index(at t: Double) -> Int {
        guard frames.count > 1, cycle > 0 else { return 0 }
        var x = t.truncatingRemainder(dividingBy: cycle)
        for (i, d) in durations.enumerated() {
            if x < d { return i }
            x -= d
        }
        return frames.count - 1
    }

    /// The top of the body in the columns `from...to` (centre-relative) of frame `i`.
    func top(frame i: Int, from: Int, to: Int) -> Int? {
        guard tops.indices.contains(i) else { return nil }
        let w = Int(size.width), col = tops[i]
        var best = Int16.max
        for x in max(0, from + w / 2)...max(0, min(w - 1, to + w / 2)) where x < col.count { best = min(best, col[x]) }
        return best == .max ? nil : Int(best)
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
    static func decode(animData: Data, sheets: [String: Data], offsets: [String: Data] = [:],
                       row: Int? = nil) throws -> SpriteSet {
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
            guard var a = slice(sheet: sheet, anim: anim, row: row ?? action.row) else { continue }
            if row == nil {   // what's worn moves with it (not needed in battle)
                dress(&a, anim: anim, row: action.row, offsets: offsets[sheetName].flatMap(cgImage))
            }
            out[action] = a
        }
        guard let idle = out[.idle] else { throw SpriteError.noIdle }
        if row == nil {
            // without an offsets sheet, find the head and feet by matching (slower)
            for (k, a) in out where a.heads.isEmpty {
                let (heads, bases) = track(idle: idle, anim: a)
                out[k]?.heads = heads
                out[k]?.centres = bases
            }
        }
        return SpriteSet(animations: out)
    }

    /// What an outfit needs to move with this animation: the top of the body in
    /// each frame, and the offsets sheet's markers when there is one.
    static func dress(_ a: inout SpriteAnimation, anim: AnimData.Anim, row: Int, offsets: CGImage?) {
        a.tops = a.frames.map { columnTops($0, width: anim.width, height: anim.height) }
        if let o = offsets, let m = markers(sheet: o, anim: anim, row: row, count: a.frames.count) {
            a.heads = m.heads; a.centres = m.centres; a.hands = m.hands
        }
    }

    /// Each column's top opaque row, centre-relative (`Int16.max`: empty).
    static func columnTops(_ f: CGImage, width: Int, height: Int) -> [Int16] {
        let m = mask(f, width: width, height: height)
        return (0..<width).map { x in
            for y in 0..<height where m[y * width + x] { return Int16(y - height / 2) }
            return .max
        }
    }

    /// The offsets sheet's markers (PMD SpriteCollab): one pixel each per frame,
    /// black the head, green the body's centre, red and blue the hands. A frame
    /// missing one (two markers on one pixel) borrows it from the frame before.
    static func markers(sheet: CGImage, anim: AnimData.Anim, row: Int, count: Int)
        -> (heads: [CGPoint], centres: [CGPoint], hands: [[CGPoint]])? {
        let fw = anim.width, fh = anim.height
        let rows = sheet.height / fh
        let r = rows > row ? row : 0
        guard sheet.width >= count * fw, sheet.height >= (r + 1) * fh,
              let strip = sheet.cropping(to: CGRect(x: 0, y: r * fh, width: count * fw, height: fh)) else { return nil }
        let w = count * fw
        var buf = [UInt8](repeating: 0, count: w * fh * 4)
        buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: fh, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(strip, in: CGRect(x: 0, y: 0, width: w, height: fh))
        }
        var heads: [CGPoint] = [], centres: [CGPoint] = [], hands: [[CGPoint]] = []
        var any = false
        for f in 0..<count {
            var head: CGPoint?, centre: CGPoint?, red: CGPoint?, blue: CGPoint?
            for y in 0..<fh {
                for x in 0..<fw {
                    let i = (y * w + f * fw + x) * 4
                    guard buf[i + 3] >= 200 else { continue }
                    let (rr, gg, bb) = (buf[i], buf[i + 1], buf[i + 2])
                    let p = CGPoint(x: Double(x - fw / 2), y: Double(y - fh / 2))
                    if rr < 60 && gg < 60 && bb < 60 { head = p }
                    else if gg > 200 && rr < 60 && bb < 60 { centre = p }
                    else if rr > 200 && gg < 60 && bb < 60 { red = p }
                    else if bb > 200 && rr < 60 && gg < 60 { blue = p }
                }
            }
            if head != nil || centre != nil { any = true }
            let c = centre ?? centres.last ?? head ?? .zero
            let h = head ?? heads.last ?? c
            centres.append(c)
            heads.append(h)
            hands.append([red ?? hands.last?[0] ?? c, blue ?? hands.last?[1] ?? c])
        }
        return any ? (heads, centres, hands) : nil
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

    /// Which pixels of a frame are opaque, row by row from the top.
    static func mask(_ f: CGImage, width: Int, height: Int) -> [Bool] {
        let bytesPerRow = width * 4
        var buf = [UInt8](repeating: 0, count: bytesPerRow * height)
        buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(f, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return (0..<(width * height)).map { buf[$0 * 4 + 3] >= 128 }
    }

    /// Where the head and the feet are in each frame of `anim` (SpriteAnimation
    /// .heads, .centres: the feet here). A part of the body in the first idle frame (the upper half,
    /// the lowest third), with a margin of the empty space around it, is matched
    /// against each frame: the shift where the most pixels agree is how far that
    /// part has moved. The whole part counts, so ears that fold or a tail that
    /// swings don't throw it off, and the empty margin keeps it from sinking into
    /// the rest of the body.
    static func track(idle: SpriteAnimation, anim: SpriteAnimation) -> (heads: [CGPoint], bases: [CGPoint]) {
        let iw = Int(idle.size.width), ih = Int(idle.size.height)
        let ref = mask(idle.frames[0], width: iw, height: ih)
        var top = ih, foot = 0, left = iw, right = 0
        for y in 0..<ih { for x in 0..<iw where ref[y * iw + x] {
            top = min(top, y); foot = max(foot, y + 1); left = min(left, x); right = max(right, x + 1)
        } }
        let head = CGPoint(x: 0, y: Double(top) - Double(ih) / 2)
        let base = CGPoint(x: 0, y: Double(foot) - Double(ih) / 2)
        let n = anim.frames.count
        guard top < foot else { return (Array(repeating: head, count: n), Array(repeating: base, count: n)) }
        let body = foot - top

        // a window of the reference, centre-relative: (x, y, opaque)
        func window(_ rows: Range<Int>) -> [(Int, Int, Bool)] {
            var w: [(Int, Int, Bool)] = []
            for y in max(0, rows.lowerBound)..<min(ih, rows.upperBound) {
                for x in max(0, left - 2)..<min(iw, right + 2) { w.append((x - iw / 2, y - ih / 2, ref[y * iw + x])) }
            }
            return w
        }
        let upper = window((top - 3)..<(top + max(2, body / 2)))
        let lower = window((foot - max(2, body / 3))..<(foot + 3))
        let aw = Int(anim.size.width), ah = Int(anim.size.height)
        let rx = min(10, max(3, body / 3)), ry = min(18, max(4, body / 2))

        func shift(_ win: [(Int, Int, Bool)], in cur: [Bool]) -> (Int, Int) {
            var best = (score: -1, dx: 0, dy: 0)
            func tryShift(_ dx: Int, _ dy: Int) {
                var score = 0
                for (x, y, o) in win {
                    let cx = x + dx + aw / 2, cy = y + dy + ah / 2
                    let c = cx >= 0 && cx < aw && cy >= 0 && cy < ah && cur[cy * aw + cx]
                    if c == o { score += 1 }
                }
                // ties: the smaller move
                if score > best.score || (score == best.score && abs(dx) + abs(dy) < abs(best.dx) + abs(best.dy)) {
                    best = (score, dx, dy)
                }
            }
            // every other shift, then the ones around the best of those
            for dy in stride(from: -ry, through: ry, by: 2) { for dx in stride(from: -rx, through: rx, by: 2) { tryShift(dx, dy) } }
            let (cx, cy) = (best.dx, best.dy)
            for dy in (cy - 1)...(cy + 1) { for dx in (cx - 1)...(cx + 1) where dx != cx || dy != cy { tryShift(dx, dy) } }
            return (best.dx, best.dy)
        }

        var heads: [CGPoint] = [], bases: [CGPoint] = []
        for f in anim.frames {
            let cur = mask(f, width: aw, height: ah)
            let h = shift(upper, in: cur), b = shift(lower, in: cur)
            heads.append(CGPoint(x: head.x + Double(h.0), y: head.y + Double(h.1)))
            bases.append(CGPoint(x: base.x + Double(b.0), y: base.y + Double(b.1)))
        }
        return (heads, bases)
    }
}
