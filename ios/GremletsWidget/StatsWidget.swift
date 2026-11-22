import WidgetKit
import SwiftUI
import GremletsCore

/// Claude Stats: today's work time, tasks, edits and tests, the hour-by-hour chart, and all-time numbers with the
/// streak. Same data and refresh as the main widget (the Mac sends the numbers in its note).
struct GremletsStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GremletsStats", provider: GremletsProvider()) { entry in
            GremletsStatsView(state: entry.state, date: entry.date)
        }
        .configurationDisplayName("Claude Stats")
        .description("How much Claude did today and all time, with your streak.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
        .pushHandler(GremletsPushHandler.self)
    }
}

struct GremletsStatsView: View {
    @Environment(\.widgetFamily) private var family
    var state: SceneState
    var date: Date

    var body: some View {
        Group {
            switch family {
            case .systemSmall: StatsSmall(state: state)
            case .systemMedium: StatsMedium(state: state)
            default: StatsLarge(state: state, date: date)
            }
        }
        .containerBackground(for: .widget) {
            switch family {
            case .systemSmall: StatsBackdrop(state: state, date: date, size: .small)
            case .systemMedium: StatsBackdrop(state: state, date: date, size: .medium)
            default: StatsBackdrop(state: state, date: date, size: .large)
            }
        }
        .widgetURL(URL(string: "gremlets://open"))
    }
}
