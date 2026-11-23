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
                    Image(systemName: entry.waiting > 0 ? "hand.raised.fill" : (entry.working > 0 ? "sparkles" : "checkmark"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(entry.waiting > 0 ? "\(entry.waiting)" : (entry.working > 0 ? "\(entry.working)" : "–"))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                }
            }
            .widgetAccentable()
        case .accessoryCorner:
            Image(systemName: entry.waiting > 0 ? "hand.raised.fill" : "sparkles")
                .widgetLabel(line)
        case .accessoryInline:
            Text(line)
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("Claude", systemImage: "sparkles").font(.headline).widgetAccentable()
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
