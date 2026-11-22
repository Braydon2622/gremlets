import WidgetKit
import SwiftUI
import GremletsCore

/// The official Gremlets widget: who's out on the Mac, what they're doing, and what Claude is up to.
/// Home Screen (small, medium, large), Lock Screen (circular, rectangular, inline) and StandBy.
@main
struct GremletsWidgetBundle: WidgetBundle {
    var body: some Widget {
        GremletsWidget()
        ClaudeLiveActivity()
    }
}

struct GremletsEntry: TimelineEntry {
    let date: Date
    let state: SceneState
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
            var entries = [GremletsEntry(date: now, state: SceneState(pairing: pairing, snapshot: snap, now: now))]
            // If the Mac goes quiet before the next refresh, tuck the Gremlets in on time.
            if let s = snap {
                let stale = Date(timeIntervalSince1970: s.at + WidgetSnapshot.staleAfter + 1)
                if stale > now && stale < now.addingTimeInterval(60 * 60) {
                    entries.append(GremletsEntry(date: stale, state: SceneState(pairing: pairing, snapshot: snap, now: stale)))
                }
            }
            // The sky changes with the hour: redraw on the hour so dawn / day / dusk / night line up.
            let nextHour = Calendar.current.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
            if nextHour < now.addingTimeInterval(60 * 60) {
                entries.append(GremletsEntry(date: nextHour, state: SceneState(pairing: pairing, snapshot: snap, now: nextHour)))
            }
            entries.sort { $0.date < $1.date }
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
            case .systemSmall: SmallScene(state: entry.state, date: entry.date)
            case .systemMedium: MediumScene(state: entry.state, date: entry.date)
            case .systemLarge, .systemExtraLarge: LargeScene(state: entry.state, date: entry.date)
            case .accessoryCircular: CircularScene(state: entry.state)
            case .accessoryRectangular: RectangularScene(state: entry.state)
            case .accessoryInline: InlineScene(state: entry.state)
            @unknown default: SmallScene(state: entry.state, date: entry.date)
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
        .description("What Claude is doing on your Mac, with live timers. Tap the Mac button to bring a session forward.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
        .pushHandler(GremletsPushHandler.self)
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
