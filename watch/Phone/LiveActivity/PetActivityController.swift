import ActivityKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Starts, updates and ends the Lock Screen's Live Activity (PetActivity.swift).
/// The switch is on the Team page; once on, it follows the Pokémon on screen
/// whenever the game changes, here or from the watch (PairSync wakes the app).
/// iOS ends an activity after 8 hours: opening the app starts it again.
@MainActor
final class PetActivityController: ObservableObject {
    static let shared = PetActivityController()
    private static let onKey = "live.on"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: PetActivityController.onKey)
    @Published private(set) var running = false

    private var last: PetActivityAttributes.ContentState?
    private var spriteKey = ""
    private var sprite: Data?

    /// Live Activities are allowed for this app (Settings → TamaPoke → Live Activities).
    var allowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    private var current: Activity<PetActivityAttributes>? {
        Activity<PetActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.onKey)
        if on {
            let g = GameStore.shared
            last = nil
            update(g.state, name: g.name(of: g.state))
        } else {
            endAll()
        }
    }

    /// The game changed: show it (only when something on the Lock Screen would change).
    func update(_ s: PetState, name: String) {
        guard enabled else { return }
        var c = content(s, name: name)
        if let a = current {
            running = true
            guard let l = last, !same(l, c) else {
                // nothing to show anew: keep the countdown it has
                if last == nil { last = c; send(a, c) }
                return
            }
            if l.next == c.next, let at = l.nextAt, let now = c.nextAt, abs(at.timeIntervalSince(now)) < 90 {
                c.nextAt = at   // the same moment, give or take: don't restart the countdown
            }
            last = c
            send(a, c)
        } else {
            guard allowed else { running = false; return }
            do {
                _ = try Activity.request(attributes: PetActivityAttributes(),
                                         content: ActivityContent(state: c, staleDate: Date().addingTimeInterval(8 * 3600)),
                                         pushType: nil)
                last = c
                running = true
            } catch {
                running = false
            }
        }
    }

    private func send(_ a: Activity<PetActivityAttributes>, _ c: PetActivityAttributes.ContentState) {
        Task { await a.update(ActivityContent(state: c, staleDate: Date().addingTimeInterval(8 * 3600))) }
    }

    private func endAll() {
        running = false
        last = nil
        for a in Activity<PetActivityAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// The same on the Lock Screen (the time it was read doesn't count).
    private func same(_ a: PetActivityAttributes.ContentState, _ b: PetActivityAttributes.ContentState) -> Bool {
        var x = a, y = b
        x.updated = .distantPast; y.updated = .distantPast
        x.nextAt = nil; y.nextAt = nil
        return x == y
    }

    // MARK: what it shows

    private func content(_ s: PetState, name: String) -> PetActivityAttributes.ContentState {
        let now = Date()
        var next: String?
        var at: Date?
        if s.isEgg {
            // an egg hatches on its own 3 minutes after it was laid
            next = "Hatching"
            at = now.addingTimeInterval(Double(max(0, 3 - Int(s.ageMinutes))) * 60)
        } else if s.sleeping {
            if s.energy < 100 {
                next = "Rested"
                at = now.addingTimeInterval(Double((100 - Int(s.energy) + 5) / 6) * 60)
            }
        } else {
            // the app's time-away rules: food drops 2 a minute, the rest 1
            let soon: [(String, Int)] = [
                ("Hungry", (Int(s.fullness) - 30) / 2), ("Sad", Int(s.joy) - 30),
                ("Tired", Int(s.energy) - 30), ("Dirty", Int(s.hygiene) - 30),
            ]
            if let first = soon.min(by: { $0.1 < $1.1 }) {
                if first.1 <= 0 {
                    next = "Needs care now"
                } else {
                    next = first.0
                    at = now.addingTimeInterval(Double(first.1) * 60)
                }
            }
        }
        return PetActivityAttributes.ContentState(
            name: name, level: Int(s.level), shiny: s.shiny, isEgg: s.isEgg, sleeping: s.sleeping,
            food: Int(s.fullness), joy: Int(s.joy), energy: Int(s.energy), clean: Int(s.hygiene),
            updated: now, next: next, nextAt: at, sprite: s.isEgg ? nil : spritePNG(Int(s.species), shiny: s.shiny))
    }

    /// The image cropped to its opaque pixels.
    private static func trimmed(_ img: CGImage) -> CGImage {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return img }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where px[(y * w + x) * 4 + 3] > 0 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return img }
        // the bitmap's rows run top to bottom, as cropping counts them
        return img.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) ?? img
    }

    /// Its thumbnail as a PNG, if it's small enough for a Live Activity.
    private func spritePNG(_ species: Int, shiny: Bool) -> Data? {
        let key = "\(species)-\(shiny)"
        if key == spriteKey { return sprite }
        guard let full = SpriteLibrary.shared.thumbnail(species, shiny: shiny) else { return nil }
        let img = Self.trimmed(full)   // no empty border: the Pokémon fills the Dynamic Island's space
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest), out.length < 2800 else { return nil }
        spriteKey = key
        sprite = out as Data
        return sprite
    }
}
