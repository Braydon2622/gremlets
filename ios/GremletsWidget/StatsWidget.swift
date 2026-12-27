import WidgetKit
import SwiftUI
import GremletsCore

/// AI Stats: today's tokens and working time across every AI and computer, with the Gremlet reacting to Claude
/// ("Strava for AI"). Until a computer has sent AI stats it shows the Claude numbers from the widget note (today's
/// work time, tasks, edits and tests, the hour-by-hour chart and the streak). Same refresh as the main widget.
struct GremletsStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GremletsStats", provider: GremletsProvider()) { entry in
            GremletsStatsView(state: entry.state, date: entry.date, ai: entry.ai)
        }
        .configurationDisplayName("AI Stats")
        .description("Tokens and working time today across every AI you use, with your streak.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
        .contentMarginsDisabled()
        .pushHandler(GremletsPushHandler.self)
    }
}

struct GremletsStatsView: View {
    @Environment(\.widgetFamily) private var family
    var state: SceneState
    var date: Date
    var ai: AISummary? = nil

    var body: some View {
        Group {
            switch family {
            case .systemSmall: if let ai { AIStatsSmall(summary: ai, state: state) } else { StatsSmall(state: state) }
            case .systemMedium: if let ai { AIStatsMedium(summary: ai, state: state) } else { StatsMedium(state: state) }
            case .accessoryRectangular:
                if let ai { AIStatsRectangular(summary: ai, state: state) }
                else { Label(state == .unpaired ? "Open Gremlets to pair" : "AI stats on the way", systemImage: "bolt.fill").font(.system(size: 13, weight: .semibold)) }
            default: StatsLarge(state: state, date: date)
            }
        }
        .containerBackground(for: .widget) {
            switch family {
            case .accessoryRectangular: Color.clear
            case .systemSmall: StatsBackdrop(state: state, date: date, size: .small)
            case .systemMedium: StatsBackdrop(state: state, date: date, size: .medium)
            default: StatsBackdrop(state: state, date: date, size: .large)
            }
        }
        .widgetURL(URL(string: "gremlets://open"))
    }
}

#Preview("AI small", as: .systemSmall) { GremletsStatsWidget() } timeline: {
    GremletsEntry(date: .now, state: .live(.sample), ai: AISample.summary)
}

#Preview("AI medium", as: .systemMedium) { GremletsStatsWidget() } timeline: {
    GremletsEntry(date: .now, state: .live(.sample), ai: AISample.summary)
}

#Preview("AI Lock Screen", as: .accessoryRectangular) { GremletsStatsWidget() } timeline: {
    GremletsEntry(date: .now, state: .live(.sample), ai: AISample.summary)
}
