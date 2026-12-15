import SwiftUI
import WidgetKit

/// The watch-face complication: the pet you have selected, awake or asleep.
/// The app rewrites its data and asks for a reload whenever that changes (sleep
/// only changes from the app), so a single entry with no schedule is enough.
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

    func getTimeline(in context: Context, completion: @escaping (Timeline<PetEntry>) -> Void) {
        completion(Timeline(entries: [current()], policy: .never))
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
