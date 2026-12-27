import WidgetKit
import SwiftUI
import GremletsCore

/// The Gremlets widget for the Mac desktop and Notification Center (macOS 14 and later): who's out, what they're
/// doing, and what Claude is up to. It draws the same pictures as the iPhone widget (ios/Shared), but needs no pairing
/// and no network: Gremlets on this same Mac writes its latest snapshot into the shared App Group folder
/// (Sources/Gremlets/MacWidgetFeed.swift) and asks WidgetKit to redraw whenever something worth a glance changes.
@main
struct GremletsMacWidgetBundle: WidgetBundle {
    var body: some Widget {
        GremletsMacWidget()
        GremletsMacStatsWidget()
    }
}

struct MacWidgetEntry: TimelineEntry {
    let date: Date
    let state: SceneState
}

enum MacWidgetData {
    /// The newest snapshot Gremlets wrote, or nil if Gremlets has never run (or the folder can't be read).
    static var snapshot: WidgetSnapshot? {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MacWidget.group),
              let d = try? Data(contentsOf: dir.appendingPathComponent(MacWidget.file)) else { return nil }
        return WidgetSnapshot.decode(d)
    }

    /// Live while Gremlets keeps the file fresh; asleep once it stops (quit, Mac asleep) or before it ever ran.
    static func state(_ snap: WidgetSnapshot?, at date: Date) -> SceneState {
        guard let s = snap else { return .asleep(last: nil) }
        return s.isStale(now: date.timeIntervalSince1970) ? .asleep(last: s) : .live(s)
    }
}

struct MacWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacWidgetEntry {
        MacWidgetEntry(date: .now, state: .live(.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (MacWidgetEntry) -> Void) {
        // The widget gallery shows the example scene; on the desktop, the real one (or the example if there is none yet).
        let snap = MacWidgetData.snapshot
        if context.isPreview && snap == nil {
            completion(MacWidgetEntry(date: .now, state: .live(.sample)))
        } else {
            completion(MacWidgetEntry(date: .now, state: MacWidgetData.state(snap, at: .now)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MacWidgetEntry>) -> Void) {
        let now = Date()
        let snap = MacWidgetData.snapshot
        var entries = [MacWidgetEntry(date: now, state: MacWidgetData.state(snap, at: now))]
        // If Gremlets goes quiet before the next refresh, tuck the Gremlets in on time.
        if let s = snap {
            let stale = Date(timeIntervalSince1970: s.at + WidgetSnapshot.staleAfter + 1)
            if stale > now && stale < now.addingTimeInterval(60 * 60) {
                entries.append(MacWidgetEntry(date: stale, state: MacWidgetData.state(snap, at: stale)))
            }
        }
        // The sky follows the clock: a fresh picture every 20 minutes for the next two hours (sun, moon, light).
        for k in 1...6 {
            let d = now.addingTimeInterval(Double(k) * 20 * 60)
            entries.append(MacWidgetEntry(date: d, state: MacWidgetData.state(snap, at: d)))
        }
        entries.sort { $0.date < $1.date }
        // Gremlets asks for a redraw whenever something changes; this is only the fallback.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

struct MacWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: MacWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall: SmallScene(state: entry.state, date: entry.date)
            case .systemMedium: MediumScene(state: entry.state, date: entry.date)
            default: LargeScene(state: entry.state, date: entry.date)
            }
        }
        .containerBackground(for: .widget) {
            switch family {
            case .systemSmall: SceneBackdrop(state: entry.state, date: entry.date, size: .small)
            case .systemMedium: SceneBackdrop(state: entry.state, date: entry.date, size: .medium)
            default: SceneBackdrop(state: entry.state, date: entry.date, size: .large)
            }
        }
        .widgetURL(URL(string: "gremlets://open"))
    }
}

struct GremletsMacWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: MacWidget.kind, provider: MacWidgetProvider()) { entry in
            MacWidgetView(entry: entry)
        }
        .configurationDisplayName("Gremlets")
        .description("What Claude is doing, with live timers. Click the Mac button to bring a session forward.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
