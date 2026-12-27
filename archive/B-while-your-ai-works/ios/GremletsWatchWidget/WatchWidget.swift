import SwiftUI
import WidgetKit
import GremletsCore

/// The watch face complication: how many things Claude is waiting on you for (on the Mac and the PC) and how many
/// sessions are working. It reads CloudKit itself on its own schedule, and the watch app refreshes it when opened.
struct ClaudeEntry: TimelineEntry {
    var date: Date
    var waiting: Int
    var working: Int
    var top: String?
    var paired: Bool
}

struct ClaudeProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClaudeEntry { ClaudeEntry(date: .now, waiting: 1, working: 2, top: "Gremlets", paired: true) }

    func getSnapshot(in context: Context, completion: @escaping (ClaudeEntry) -> Void) {
        completion(cached() ?? placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClaudeEntry>) -> Void) {
        Task {
            _ = await WatchStore.fetch()
            let e = cached() ?? ClaudeEntry(date: .now, waiting: 0, working: 0, top: nil, paired: WatchStore.pairing != nil)
            // Again in 15 minutes (watchOS spaces these out as it likes).
            completion(Timeline(entries: [e], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }

    private func cached() -> ClaudeEntry? {
        guard let s = WatchStore.summary else { return nil }
        return ClaudeEntry(date: .now, waiting: s.waiting, working: s.working, top: s.top, paired: true)
    }
}

struct ClaudeComplication: View {
    @Environment(\.widgetFamily) private var family
    var entry: ClaudeEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: entry.waiting > 0 ? "hand.raised.fill" : (entry.working > 0 ? "ellipsis.bubble.fill" : "checkmark"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(entry.waiting > 0 ? "\(entry.waiting)" : (entry.working > 0 ? "\(entry.working)" : "–"))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                }
            }
            .widgetAccentable()
        case .accessoryCorner:
            Image(systemName: entry.waiting > 0 ? "hand.raised.fill" : "bubble.left.fill")
                .widgetLabel(line)
        case .accessoryInline:
            Text(line)
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("Claude", systemImage: "bubble.left.fill").font(.headline).widgetAccentable()
                Text(line).font(.body)
                if let t = entry.top, entry.waiting > 0 { Text(t).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var line: String {
        if !entry.paired { return "Pair in Gremlets" }
        if entry.waiting > 0 { return "\(entry.waiting) waiting on you" }
        if entry.working > 0 { return "\(entry.working) working" }
        return "Nothing waiting"
    }
}

@main
struct GremletsWatchWidgets: WidgetBundle {
    var body: some Widget {
        GremletsWatchWidget()
        TodayWidget()
    }
}

struct GremletsWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GremletsWatchClaude", provider: ClaudeProvider()) { e in
            ClaudeComplication(entry: e).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Claude")
        .description("What Claude is waiting on you for.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

// MARK: Today

/// The morning briefing on the watch face: the headline and top priorities, until the day is over.
struct TodayEntry: TimelineEntry {
    var date: Date
    var headline: String?
    var priorities: [String]
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: .now, headline: "Busy morning, quiet afternoon", priorities: ["Send the deck to Sam", "1:1 with Priya at 2", "Gym"])
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : cached())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        Task {
            _ = await WatchStore.fetch()
            completion(Timeline(entries: [cached()], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }

    private func cached() -> TodayEntry {
        guard let s = WatchStore.summary, let at = s.briefAt, Date().timeIntervalSince1970 - at < 18 * 3600 else {
            return TodayEntry(date: .now, headline: nil, priorities: [])
        }
        return TodayEntry(date: .now, headline: s.headline, priorities: s.priorities ?? [])
    }
}

struct TodayComplication: View {
    @Environment(\.widgetFamily) private var family
    var entry: TodayEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(entry.priorities.first.map { "1. \($0)" } ?? "No briefing today")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "sun.max.fill").font(.system(size: 13, weight: .semibold))
                    Text(entry.priorities.isEmpty ? "–" : "\(entry.priorities.count)").font(.system(size: 16, weight: .bold, design: .rounded))
                }
            }
            .widgetAccentable()
        default:
            VStack(alignment: .leading, spacing: 1) {
                Label(entry.headline ?? "Today", systemImage: "sun.max.fill").font(.headline).lineLimit(1).widgetAccentable()
                if entry.priorities.isEmpty {
                    Text("No briefing yet").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(entry.priorities.prefix(3).enumerated()), id: \.offset) { i, t in
                        Text("\(i + 1). \(t)").font(.caption).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GremletsWatchToday", provider: TodayProvider()) { e in
            TodayComplication(entry: e).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Your morning briefing: the top three for today.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}
