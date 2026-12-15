import SwiftUI
import UIKit
import WidgetKit

// Shared by the app and its widget extension (the watch-face complication).
// The app writes the pet on screen into the App Group: a small JSON plus
// pre-cut sprite frames (the idle animation, and one asleep frame). The extension only reads them, so it
// never needs the network or the game engine.

struct ComplicationData: Codable, Equatable {
    var name: String
    var species: Int
    var level: Int
    var isEgg: Bool
    var sleeping: Bool
    var shiny: Bool
    var images: String     // which pet the saved frames show ("" = none yet)
    var frames: [Double]? = nil  // seconds per saved idle frame (nil: one still frame)

    static let sample = ComplicationData(name: "Pikachu", species: 25, level: 12, isEgg: false,
                                         sleeping: false, shiny: false, images: "")
}

enum ComplicationStore {
    static var groupID: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "TPAppGroup") as? String,
              !id.isEmpty, !id.contains("$(") else { return nil }
        return id
    }

    /// Looked up once: the app asks on every game tick.
    static let folder: URL? = {
        guard let id = groupID,
              let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { return nil }
        return base.appendingPathComponent("Complication", isDirectory: true)
    }()

    private static func file(_ name: String) -> URL? { folder?.appendingPathComponent(name) }

    static func load() -> ComplicationData? {
        guard let url = file("pet.json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ComplicationData.self, from: data)
    }

    static func save(_ d: ComplicationData) {
        guard let dir = folder, let data = try? JSONEncoder().encode(d) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent("pet.json"), options: .atomic)
    }

    static func saveImages(awake: [CGImage], asleep: CGImage) {
        guard let dir = folder, let first = awake.first else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var files = [("awake.png", first), ("asleep.png", asleep)]
        for (i, img) in awake.enumerated() { files.append(("awake_\(i).png", img)) }
        for (name, img) in files {
            if let png = UIImage(cgImage: img).pngData() {
                try? png.write(to: dir.appendingPathComponent(name), options: .atomic)
            }
        }
    }

    static func image(asleep: Bool) -> UIImage? {
        if asleep, let url = file("asleep.png"), let img = UIImage(contentsOfFile: url.path) { return img }
        guard let url = file("awake.png") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// The idle animation's frames, or nil if any is missing.
    static func awakeFrames(count: Int) -> [UIImage]? {
        var out: [UIImage] = []
        for i in 0..<count {
            guard let url = file("awake_\(i).png"), let img = UIImage(contentsOfFile: url.path) else { return nil }
            out.append(img)
        }
        return out
    }
}

/// The complication itself, for every watch-face slot.
struct ComplicationView: View {
    let family: WidgetFamily
    let data: ComplicationData?
    let image: UIImage?

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryCorner: corner
        case .accessoryInline: inline
        default: rectangular
        }
    }

    private var sleeping: Bool { data?.sleeping == true && data?.isEgg == false }

    private var status: String {
        guard let d = data else { return "Open TamaPoke" }
        if d.isEgg { return "Egg" }
        return d.sleeping ? "Sleeping" : "Awake"
    }

    private var statusIcon: String {
        guard let d = data, !d.isEgg else { return "oval.portrait" }
        return d.sleeping ? "moon.zzz.fill" : "sun.max.fill"
    }

    @ViewBuilder
    private var sprite: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
                .opacity(sleeping ? 0.85 : 1)
                .contentTransition(.identity)
                .transition(.identity)
        } else {
            Image(systemName: "questionmark.circle").resizable().scaledToFit().padding(4).foregroundStyle(.secondary)
        }
    }

    private var zzz: some View {
        Text("z\u{2009}Z")
            .font(.system(size: 9, weight: .heavy, design: .rounded))
            .foregroundStyle(Color(red: 0.62, green: 0.72, blue: 1))
            .widgetAccentable()
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            sprite.padding(5)
            if sleeping {
                zzz.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 3).padding(.trailing, 4)
            }
        }
    }

    private var corner: some View {
        ZStack {
            AccessoryWidgetBackground()
            sprite.padding(3)
        }
        .widgetLabel {
            if let d = data, !d.isEgg {
                Text("\(d.name) · \(d.sleeping ? "zZ" : "Lv \(d.level)")")
            } else {
                Text(status)
            }
        }
    }

    private var inline: some View {
        Label {
            if let d = data { Text("\(d.name) · \(status)") } else { Text(status) }
        } icon: {
            Image(systemName: statusIcon)
        }
    }

    private var rectangular: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                sprite.frame(width: 46, height: 46)
                if sleeping { zzz.offset(x: 4, y: -2) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(data?.name ?? "TamaPoke")
                    .font(.headline)
                    .lineLimit(1)
                    .widgetAccentable()
                if let d = data, !d.isEgg {
                    Text("Lv \(d.level)").font(.caption2).foregroundStyle(.secondary)
                }
                Label(status, systemImage: statusIcon)
                    .font(.caption2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
