import SwiftUI
import WidgetKit

/// The watch-face complication: the pet you have selected, awake or asleep.
/// The app rewrites its data and asks for a reload whenever that changes (sleep
/// only changes from the app). Asleep it is one still entry. Awake, WidgetKit
/// can't run an animation, so the timeline schedules the idle animation's
/// frames one entry each, at most one a second, for a while after you used the
/// app (it asks for a reload when it goes to the background), then rests on a
/// still frame: an all-day animation keeps waking the watch and drains it.
struct PetEntry: TimelineEntry {
    let date: Date
    let data: ComplicationData?
    let image: UIImage?
}

struct PetProvider: TimelineProvider {
    func placeholder(in context: Context) -> PetEntry {
        PetEntry(date: .now, data: .sample, image: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PetEntry) -> Void) {
        completion(current())
    }

    /// How long it animates after each reload, and its shortest frame: every
    /// entry is rendered by the extension and redrawn on the face, so few and slow.
    static let span: TimeInterval = 15 * 60
    static let minFrame: TimeInterval = 1
    static let maxEntries = 900

    func getTimeline(in context: Context, completion: @escaping (Timeline<PetEntry>) -> Void) {
        let entry = current()
        guard let d = entry.data, !d.sleeping, !d.isEgg,
              let durations = d.frames, durations.count > 1,
              let frames = ComplicationStore.awakeFrames(count: durations.count) else {
            completion(Timeline(entries: [entry], policy: .never))
            return
        }
        var entries: [PetEntry] = []
        var t = Date.now, i = 0
        let end = t.addingTimeInterval(Self.span)
        while t < end && entries.count < Self.maxEntries {
            entries.append(PetEntry(date: t, data: d, image: frames[i]))
            // frames shorter than the floor are folded into the next one
            var step = durations[i]
            i = (i + 1) % frames.count
            while step < Self.minFrame && i != 0 {
                step += durations[i]
                i = (i + 1) % frames.count
            }
            t.addTimeInterval(max(step, Self.minFrame))
        }
        entries.append(PetEntry(date: t, data: d, image: frames[0]))   // then rest, still
        completion(Timeline(entries: entries, policy: .never))
    }

    private func current() -> PetEntry {
        let d = ComplicationStore.load()
        return PetEntry(date: .now, data: d, image: d.flatMap { ComplicationStore.image(asleep: $0.sleeping && !$0.isEgg) })
    }
}

struct PetComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PetEntry

    var body: some View {
        ComplicationView(family: family, data: entry.data, image: entry.image)
            .containerBackground(for: .widget) { Color.clear }
    }
}

@main
struct TamaPokeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TamaPokePet", provider: PetProvider()) { entry in
            PetComplicationView(entry: entry)
        }
        .configurationDisplayName("TamaPoke")
        .description("Your Pokémon, awake or asleep.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}
