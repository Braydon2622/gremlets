import WidgetKit
import SwiftUI
import GremletsCore

/// Claude Stats on the Mac desktop: the same cards as the iPhone's, from the snapshot Gremlets writes here.
struct GremletsMacStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GremletsMacStats", provider: MacWidgetProvider()) { entry in
            MacStatsView(entry: entry)
        }
        .configurationDisplayName("Claude Stats")
        .description("How much Claude did today and all time, with your streak.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct MacStatsView: View {
    @Environment(\.widgetFamily) private var family
    var entry: MacWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall: StatsSmall(state: entry.state)
            case .systemMedium: StatsMedium(state: entry.state)
            default: StatsLarge(state: entry.state, date: entry.date)
            }
        }
        .containerBackground(for: .widget) {
            switch family {
            case .systemSmall: StatsBackdrop(state: entry.state, date: entry.date, size: .small)
            case .systemMedium: StatsBackdrop(state: entry.state, date: entry.date, size: .medium)
            default: StatsBackdrop(state: entry.state, date: entry.date, size: .large)
            }
        }
        .widgetURL(URL(string: "gremlets://open"))
    }
}
