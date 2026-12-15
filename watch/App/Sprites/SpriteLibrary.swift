import CoreGraphics
import SwiftUI

/// What views read sprites from: returns what is loaded and quietly starts
/// loading what is not (views redraw when it arrives). Keeps a few full sets and
/// any number of small thumbnails.
@MainActor
final class SpriteLibrary: ObservableObject {
    static let shared = SpriteLibrary()

    @Published private(set) var sets: [SpriteStore.Key: SpriteSet] = [:]
    @Published private(set) var thumbs: [SpriteStore.Key: CGImage] = [:]
    @Published private(set) var failed: Set<SpriteStore.Key> = []

    private var order: [SpriteStore.Key] = []
    private var pending: Set<SpriteStore.Key> = []
    private var pendingThumbs: Set<SpriteStore.Key> = []
    private var failedAt: [SpriteStore.Key: Date] = [:]
    private let keepSets = 8

    func sprite(_ dex: Int, shiny: Bool) -> SpriteSet? {
        guard dex >= 1 else { return nil }
        let key = SpriteStore.key(dex: dex, shiny: shiny)
        if let s = sets[key] { return s }
        guard !pending.contains(key), canRetry(key) else { return nil }
        pending.insert(key)
        Task {
            let result = try? await SpriteStore.shared.sprite(dex: dex, shiny: shiny)
            pending.remove(key)
            if let result {
                failed.remove(key)
                sets[key] = result
                order.removeAll { $0 == key }
                order.append(key)
                while order.count > keepSets { sets[order.removeFirst()] = nil }
            } else {
                failedAt[key] = Date()
                failed.insert(key)
            }
        }
        return nil
    }

    func thumbnail(_ dex: Int, shiny: Bool = false) -> CGImage? {
        let key = SpriteStore.key(dex: dex, shiny: shiny)
        if let t = thumbs[key] { return t }
        guard !pendingThumbs.contains(key), canRetry(key) else { return nil }
        pendingThumbs.insert(key)
        Task {
            let t = try? await SpriteStore.shared.thumbnail(dex: dex, shiny: shiny)
            pendingThumbs.remove(key)
            if let t { thumbs[key] = t; failed.remove(key) } else { failedAt[key] = Date(); failed.insert(key) }
        }
        return nil
    }

    func hasFailed(_ dex: Int, shiny: Bool) -> Bool { failed.contains(SpriteStore.key(dex: dex, shiny: shiny)) }

    func retry(_ dex: Int, shiny: Bool) {
        let key = SpriteStore.key(dex: dex, shiny: shiny)
        failedAt[key] = nil
        failed.remove(key)
        _ = sprite(dex, shiny: shiny)
    }

    func prefetch(_ dex: Int, shiny: Bool) {
        guard dex >= 1 else { return }
        Task.detached(priority: .utility) { await SpriteStore.shared.prefetch(dex: dex, shiny: shiny) }
    }

    func clearDownloads() async {
        await SpriteStore.shared.clearCache()
        sets.removeAll()
        order.removeAll()
    }

    private func canRetry(_ key: SpriteStore.Key) -> Bool {
        guard let t = failedAt[key] else { return true }
        return Date().timeIntervalSince(t) > 20  // offline: don't hammer the network every frame
    }
}
