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
    }
}

struct MacWidgetEntry: TimelineEntry {
    let date: Date
    let state: SceneState
    var play = Play()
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
        let play = PlayStore.play
        // One picture now and one a minute for the next half hour (everyone in a new spot each time), plus the moments
        // a poke or a berry runs out. Going stale and the sky's hour fall out of the same per-minute dates.
        let entries = ([now] + Wander.moments(after: now, play: play)).sorted().map { d in
            MacWidgetEntry(date: d, state: MacWidgetData.state(snap, at: d), play: play)
        }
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
            case .systemSmall: SmallScene(state: entry.state, date: entry.date, play: entry.play)
            case .systemMedium: MediumScene(state: entry.state, date: entry.date, play: entry.play)
            default: LargeScene(state: entry.state, date: entry.date, play: entry.play)
            }
        }
        .containerBackground(for: .widget) { SkyBackground(time: SkyTime(entry.date)) }
        .widgetURL(URL(string: "gremlets://open"))
    }
}

struct GremletsMacWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: MacWidget.kind, provider: MacWidgetProvider()) { entry in
            MacWidgetView(entry: entry)
        }
        .configurationDisplayName("Gremlets")
        .description("Your Gremlets wander around. Click one to poke it, or click the berry to feed them.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
