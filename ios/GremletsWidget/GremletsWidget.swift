import WidgetKit
import SwiftUI
import GremletsCore

/// The official Gremlets widget: who's out on the Mac, what they're doing, and what Claude is up to.
/// Home Screen (small, medium, large), Lock Screen (circular, rectangular, inline) and StandBy.
@main
struct GremletsWidgetBundle: WidgetBundle {
    var body: some Widget {
        GremletsWidget()
        GremletsStatsWidget()
        ClaudeLiveActivity()
    }
}

struct GremletsEntry: TimelineEntry {
    let date: Date
    let state: SceneState
    /// The PC's desk (its sessions and what's waiting there), for the Lock Screen's Mission Control.
    var pc: DeskNote? = nil
    /// The Mac's oldest open ask, answerable right on the widget.
    var ask: LiveClaude.Item? = nil
    /// Every computer's AI stats, added up (the stats widget's AI faces).
    var ai: AISummary? = nil
}

struct GremletsProvider: TimelineProvider {
    func placeholder(in context: Context) -> GremletsEntry {
        GremletsEntry(date: .now, state: .live(.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (GremletsEntry) -> Void) {
        // The widget gallery: show what it'll look like, even before pairing.
        if context.isPreview {
            completion(GremletsEntry(date: .now, state: .live(.sample), ai: AISample.summary))
            return
        }
        Task {
            let snap = await WidgetStore.fetch()
            completion(GremletsEntry(date: .now, state: SceneState(pairing: WidgetStore.pairing, snapshot: snap, now: .now),
                                     ai: Self.ai(WidgetStore.aiStats, now: .now)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GremletsEntry>) -> Void) {
        Task {
            let now = Date()
            let pairing = WidgetStore.pairing
            let fetched = await WidgetStore.fetchAll()
            let snap = fetched.snapshot, pc = fetched.pcDesk
            // An ask more than 10 minutes old has likely been answered at the Mac (the desk note comes back on change).
            let ask = LiveClaude.Item.oldestAsk(in: fetched.desk).flatMap { now.timeIntervalSince1970 - (fetched.desk?.at ?? 0) < 600 ? $0 : nil }
            let ai = Self.ai(fetched.ai, now: now)
            var entries = [GremletsEntry(date: now, state: SceneState(pairing: pairing, snapshot: snap, now: now), pc: pc, ask: ask, ai: ai)]
            // If the Mac goes quiet before the next refresh, tuck the Gremlets in on time.
            if let s = snap {
                let stale = Date(timeIntervalSince1970: s.at + WidgetSnapshot.staleAfter + 1)
                if stale > now && stale < now.addingTimeInterval(60 * 60) {
                    entries.append(GremletsEntry(date: stale, state: SceneState(pairing: pairing, snapshot: snap, now: stale), pc: pc, ai: ai))
                }
            }
            // The sky follows the clock: a fresh picture every 20 minutes for the next two hours (sun, moon, light).
            for k in 1...6 {
                let d = now.addingTimeInterval(Double(k) * 20 * 60)
                entries.append(GremletsEntry(date: d, state: SceneState(pairing: pairing, snapshot: snap, now: d), pc: pc,
                                             ai: Self.ai(fetched.ai, now: d)))
            }
            entries.sort { $0.date < $1.date }
            // Ask to come back in 15 minutes (iOS decides how often it really can; pairing reloads right away).
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(pairing == nil ? 6 * 3600 : 15 * 60))))
        }
    }
}

extension GremletsProvider {
    /// The computers' AI stats as of `now` (nil when there are none yet).
    static func ai(_ notes: [AIStatsNote], now: Date) -> AISummary? {
        let s = AISummary.combine(notes, now: now)
        return s.isEmpty ? nil : s
    }
}

struct GremletsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: GremletsEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall: SmallScene(state: entry.state, date: entry.date)
            case .systemMedium: MediumScene(state: entry.state, date: entry.date, ask: entry.ask)
            case .systemLarge, .systemExtraLarge: LargeScene(state: entry.state, date: entry.date)
            case .accessoryCircular: CircularScene(state: entry.state, pc: entry.pc)
            case .accessoryRectangular: RectangularScene(state: entry.state, pc: entry.pc, ask: entry.ask)
            case .accessoryInline: InlineScene(state: entry.state)
            @unknown default: SmallScene(state: entry.state, date: entry.date)
            }
        }
        .containerBackground(for: .widget) {
            switch family {
            case .accessoryCircular, .accessoryRectangular, .accessoryInline: Color.clear
            case .systemSmall: SceneBackdrop(state: entry.state, date: entry.date, size: .small)
            case .systemMedium: SceneBackdrop(state: entry.state, date: entry.date, size: .medium)
            default: SceneBackdrop(state: entry.state, date: entry.date, size: .large)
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
