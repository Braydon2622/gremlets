import WidgetKit
import SwiftUI
import GremletsCore

/// The official Gremlets widget: who's out on the Mac, what they're doing, and what Claude is up to.
/// Home Screen (small, medium, large), Lock Screen (circular, rectangular, inline) and StandBy.
@main
struct GremletsWidgetBundle: WidgetBundle {
    var body: some Widget {
        GremletsWidget()
    }
}

struct GremletsEntry: TimelineEntry {
    let date: Date
    let state: SceneState
    var play = Play()
}

struct GremletsProvider: TimelineProvider {
    func placeholder(in context: Context) -> GremletsEntry {
        GremletsEntry(date: .now, state: .live(.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (GremletsEntry) -> Void) {
        // The widget gallery: show what it'll look like, even before pairing.
        if context.isPreview {
            completion(GremletsEntry(date: .now, state: .live(.sample)))
            return
        }
        Task {
            let snap = await WidgetStore.fetch()
            completion(GremletsEntry(date: .now, state: SceneState(pairing: WidgetStore.pairing, snapshot: snap, now: .now)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GremletsEntry>) -> Void) {
        Task {
            let now = Date()
            let pairing = WidgetStore.pairing
            let snap = await WidgetStore.fetch()
            let play = PlayStore.play
            // One picture now and one a minute for the next half hour (each with everyone in a new spot), plus the
            // moments a poke or a berry runs out. Going stale (Mac quiet) and the sky's hour fall out of the same dates.
            let entries = ([now] + Wander.moments(after: now, play: play)).sorted().map { d in
                GremletsEntry(date: d, state: SceneState(pairing: pairing, snapshot: snap, now: d), play: play)
            }
            // Ask to come back in 15 minutes (iOS decides how often it really can; pairing reloads right away).
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(pairing == nil ? 6 * 3600 : 15 * 60))))
        }
    }
}

struct GremletsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: GremletsEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall: SmallScene(state: entry.state, date: entry.date, play: entry.play)
            case .systemMedium: MediumScene(state: entry.state, date: entry.date, play: entry.play)
            case .systemLarge, .systemExtraLarge: LargeScene(state: entry.state, date: entry.date, play: entry.play)
            case .accessoryCircular: CircularScene(state: entry.state)
            case .accessoryRectangular: RectangularScene(state: entry.state)
            case .accessoryInline: InlineScene(state: entry.state)
            @unknown default: SmallScene(state: entry.state, date: entry.date, play: entry.play)
            }
        }
        .containerBackground(for: .widget) {
            switch family {
            case .accessoryCircular, .accessoryRectangular, .accessoryInline: Color.clear
            default: SkyBackground(time: SkyTime(entry.date))
            }
        }
        .widgetURL(URL(string: "gremlets://open"))
    }
}

struct GremletsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.widgetKind, provider: GremletsProvider()) { entry in
            GremletsWidgetView(entry: entry)
        }
        .configurationDisplayName("Gremlets")
        .description("Your Gremlets wander around. Tap one to poke it, or tap the berry to feed them.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

#Preview("Small", as: .systemSmall) { GremletsWidget() } timeline: {
    GremletsEntry(date: .now, state: .live(.sample))
    GremletsEntry(date: .now, state: .asleep(last: .sample))
    GremletsEntry(date: .now, state: .unpaired)
}

#Preview("Medium", as: .systemMedium) { GremletsWidget() } timeline: {
    GremletsEntry(date: .now, state: .live(.sample))
}

#Preview("Large", as: .systemLarge) { GremletsWidget() } timeline: {
    GremletsEntry(date: .now, state: .live(.sample))
}

#Preview("Lock Screen", as: .accessoryRectangular) { GremletsWidget() } timeline: {
    GremletsEntry(date: .now, state: .live(.sample))
}
