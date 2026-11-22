import SwiftUI
import WidgetKit
import GremletsCore

// The stats widget (small, medium, large) and the evening recap card the app shows and shares: how much Claude did
// today and all time, over the same landscape as the main widget.

extension SceneState {
    var stats: StatsSummary? { snapshot?.stats ?? lastStats }
    /// Stats from the last note even when the Mac has gone quiet (asleep: still worth looking at).
    private var lastStats: StatsSummary? { if case .asleep(let last) = self { return last?.stats } else { return nil } }
}

private let statTint = Color(red: 0.55, green: 0.78, blue: 1.0)
private let warm = Color(red: 1.0, green: 0.68, blue: 0.30)

struct StatBlock: View {
    var value: String
    var label: String
    var big = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: big ? 30 : 19, weight: .heavy, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: 10, weight: .semibold)).textCase(.uppercase).opacity(0.65).lineLimit(1)
        }
    }
}

/// Minutes of work in each hour of today, as little bars (the current hour bright).
struct HourBars: View {
    var hours: [Int]
    var labels = true
    var body: some View {
        let now = Calendar.current.component(.hour, from: Date())
        let top = max(10, hours.max() ?? 0)
        VStack(spacing: 2) {
            GeometryReader { g in
                HStack(alignment: .bottom, spacing: 1.5) {
                    ForEach(0..<24, id: \.self) { h in
                        let v = h < hours.count ? hours[h] : 0
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(h == now ? warm : statTint.opacity(v > 0 ? 0.85 : 0.22))
                            .frame(height: max(2, g.size.height * CGFloat(v) / CGFloat(top)))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            if labels {
                HStack {
                    Text("12a"); Spacer(); Text("6a"); Spacer(); Text("12p"); Spacer(); Text("6p"); Spacer(); Text("11p")
                }
                .font(.system(size: 8, weight: .bold)).opacity(0.5)
            }
        }
    }
}

/// Tasks per day for the last week, today last.
struct WeekBars: View {
    var week: [Int]
    var body: some View {
        let top = max(1, week.max() ?? 1)
        let letters: [String] = (0..<7).reversed().map { back in
            let d = Calendar.current.date(byAdding: .day, value: -back, to: Date())!
            return String(d.formatted(.dateTime.weekday(.narrow)))
        }
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<7, id: \.self) { i in
                let v = i < week.count ? week[i] : 0
                VStack(spacing: 2) {
                    if v > 0 { Text("\(v)").font(.system(size: 9, weight: .heavy)).opacity(0.8) }
                    RoundedRectangle(cornerRadius: 3)
                        .fill(i == 6 ? warm : statTint.opacity(v > 0 ? 0.85 : 0.22))
                        .frame(height: max(3, 34 * CGFloat(v) / CGFloat(top)))
                    Text(letters[i]).font(.system(size: 9, weight: .bold)).opacity(0.55)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The landscape behind the stats, darkened so white numbers read on it.
struct StatsBackdrop: View {
    var state: SceneState
    var date: Date
    var size: Backdrop.Size
    var body: some View {
        ZStack {
            SceneBackdrop(state: state, date: date, size: size)
            LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.2), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
    }
}

private struct NoStats: View {
    var state: SceneState
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Claude stats").font(.headline.weight(.heavy))
            Text(state == .unpaired ? "Open Gremlets to pair with your Mac." : "Waiting for your Mac. Update Gremlets there if this stays.")
                .font(.caption).opacity(0.8)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct StatsSmall: View {
    var state: SceneState
    var body: some View {
        if let s = state.stats {
            VStack(alignment: .leading, spacing: 2) {
                Text("Today").font(.caption2.weight(.heavy)).textCase(.uppercase).opacity(0.7)
                Text(StatsSummary.duration(minutes: s.workMinutes))
                    .font(.system(size: 30, weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                HStack(spacing: 8) {
                    Label("\(s.tasks)", systemImage: "checkmark.circle.fill")
                    if s.streak > 0 { Label("\(s.streak)", systemImage: "flame.fill").foregroundStyle(warm) }
                }
                .font(.caption.weight(.bold))
                Spacer(minLength: 4)
                HourBars(hours: s.hours, labels: false).frame(height: 26)
            }
            .foregroundStyle(.white)
            .padding(13)
        } else { NoStats(state: state) }
    }
}

struct StatsMedium: View {
    var state: SceneState
    var body: some View {
        if let s = state.stats {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Claude today").font(.caption2.weight(.heavy)).textCase(.uppercase).opacity(0.7)
                    StatBlock(value: StatsSummary.duration(minutes: s.workMinutes), label: "at work", big: true)
                    HStack(spacing: 12) {
                        StatBlock(value: "\(s.tasks)", label: "tasks")
                        StatBlock(value: "\(s.edits)", label: "edits")
                        StatBlock(value: "\(s.tests)", label: "tests ✓")
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HourBars(hours: s.hours).frame(height: 64)
                    HStack(spacing: 6) {
                        Image(systemName: "flame.fill").foregroundStyle(warm)
                        Text(s.streak > 0 ? "\(s.streak)-day streak" : "Start a streak").lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(s.lifeTasks) all time").opacity(0.7).lineLimit(1)
                    }
                    .font(.caption2.weight(.bold))
                }
            }
            .foregroundStyle(.white)
            .padding(14)
        } else { NoStats(state: state) }
    }
}

struct StatsLarge: View {
    var state: SceneState
    var date: Date
    var body: some View {
        if let s = state.stats {
            GeometryReader { g in
                let groundY = g.size.height * (1 - Backdrop.ground(.large))
                ZStack(alignment: .topLeading) {
                    GremletCrew(gremlets: Array(state.gremlets.prefix(3)), spots: [0.56, 0.68, 0.44],
                                groundY: groundY, size: g.size.width * 0.13, width: g.size.width)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Claude today · \(date.formatted(.dateTime.weekday(.wide).month().day()))")
                            .font(.caption.weight(.heavy)).opacity(0.8)
                        Text(StatsSummary.duration(minutes: s.workMinutes))
                            .font(.system(size: 46, weight: .heavy, design: .rounded))
                        Text(s.topProject.map { "most on \($0)" } ?? "of Claude at work").font(.subheadline.weight(.semibold)).opacity(0.85)
                    }
                    .foregroundStyle(.white).legible(true)
                    .padding(16)
                    StatsPanel(s: s, week: false)
                        .padding(12)
                        .frame(width: g.size.width - 24)
                        .glass(true, radius: 16)
                        .position(x: g.size.width / 2, y: groundY + (g.size.height - groundY) / 2 - 4)
                }
            }
        } else { NoStats(state: state) }
    }
}

/// Today's numbers, the hour chart, and all-time numbers.
struct StatsPanel: View {
    var s: StatsSummary
    var week: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                StatBlock(value: "\(s.tasks)", label: "tasks").frame(maxWidth: .infinity, alignment: .leading)
                StatBlock(value: "\(s.sessions)", label: "sessions").frame(maxWidth: .infinity, alignment: .leading)
                StatBlock(value: "\(s.edits)", label: "edits").frame(maxWidth: .infinity, alignment: .leading)
                StatBlock(value: "\(s.tests)", label: "tests ✓").frame(maxWidth: .infinity, alignment: .leading)
            }
            HourBars(hours: s.hours).frame(height: week ? 54 : 34)
            if week {
                Text("This week").font(.system(size: 10, weight: .heavy)).textCase(.uppercase).opacity(0.65)
                WeekBars(week: s.week)
            }
            Rectangle().fill(.white.opacity(0.15)).frame(height: 0.7)
            HStack(spacing: 0) {
                StatBlock(value: "\(s.lifeTasks)", label: "tasks ever").frame(maxWidth: .infinity, alignment: .leading)
                StatBlock(value: s.lifeMinutes >= 600 ? "\(s.lifeMinutes / 60)h" : StatsSummary.duration(minutes: s.lifeMinutes),
                          label: "hours ever").frame(maxWidth: .infinity, alignment: .leading)
                StatBlock(value: "\(s.activeDays)", label: "days").frame(maxWidth: .infinity, alignment: .leading)
                StatBlock(value: "\(s.bestStreak)", label: "best streak").frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 5) {
                Image(systemName: "flame.fill").foregroundStyle(warm)
                Text(s.streak > 0 ? "\(s.streak)-day streak" : "No streak yet")
                Spacer(minLength: 0)
                if s.bestDayTasks > 0 { Text("Best day: \(s.bestDayTasks) tasks").opacity(0.7) }
            }
            .font(.caption2.weight(.bold))
        }
        .foregroundStyle(.white)
    }
}

/// The evening recap, as a card: the landscape with the Gremlets, today's story, the week, and all time.
/// Shown in the app and shared as a picture.
struct RecapCard: View {
    var state: SceneState
    var date: Date = .now
    var body: some View {
        if let s = state.stats {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    GeometryReader { g in
                        let groundY = g.size.height * 0.74
                        ZStack {
                            Diorama(date: date, mood: s.tasks > 0 ? .done : nil, ground: 0.26, cottageAt: 0.86,
                                    pixel: 4, weather: state.weather)
                            GremletCrew(gremlets: Array(state.gremlets.prefix(4)), spots: [0.16, 0.32, 0.48, 0.64],
                                        groundY: groundY, size: 46, width: g.size.width)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(date.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.caption.weight(.heavy)).opacity(0.85)
                        Text("Today with Claude").font(.title2.weight(.heavy))
                    }
                    .foregroundStyle(Scenery(date: date, weather: state.weather).ink)
                    .legible(Scenery(date: date, weather: state.weather).isDark)
                    .padding(16)
                }
                .frame(height: 170)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        StatBlock(value: StatsSummary.duration(minutes: s.workMinutes), label: "Claude at work", big: true)
                        Spacer()
                        if let p = s.topProject {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(p).font(.headline.weight(.heavy)).lineLimit(1)
                                Text("top project · \(StatsSummary.duration(minutes: s.topProjectMinutes))")
                                    .font(.system(size: 10, weight: .semibold)).textCase(.uppercase).opacity(0.65)
                            }
                        }
                    }
                    StatsPanel(s: s, week: true)
                    HStack {
                        Image(systemName: "leaf.fill").foregroundStyle(TerrariumStatus.State.done.tint)
                        Text("Gremlets").font(.caption.weight(.heavy))
                        Spacer()
                        Text(s.recapLine).font(.system(size: 9, weight: .semibold)).opacity(0.6).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                }
                .foregroundStyle(.white)
                .padding(16)
                .background(LinearGradient(colors: [Color(red: 0.10, green: 0.13, blue: 0.20), Color(red: 0.06, green: 0.08, blue: 0.13)],
                                           startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }
}

extension SceneState {
    /// The weather at the Mac, when it has a city set (Gremlets menu → Weather).
    var weather: Sky? {
        switch self {
        case .live(let s): return s.weather.flatMap { Sky(rawValue: $0) }
        case .asleep(let last): return last?.weather.flatMap { Sky(rawValue: $0) }
        case .unpaired: return nil
        }
    }
    var tempC: Double? { snapshot?.tempC }
}

extension Sky {
    func symbol(night: Bool) -> String {
        switch self {
        case .clear: night ? "moon.stars.fill" : "sun.max.fill"
        case .cloudy: night ? "cloud.moon.fill" : "cloud.sun.fill"
        case .fog: "cloud.fog.fill"
        case .drizzle: "cloud.drizzle.fill"
        case .rain: "cloud.rain.fill"
        case .storm: "cloud.bolt.rain.fill"
        case .snow: "cloud.snow.fill"
        }
    }
}

/// "☁ 41°" in the corner (in the phone's own units).
struct WeatherTag: View {
    var state: SceneState
    var date: Date
    var body: some View {
        if let w = state.weather {
            HStack(spacing: 3) {
                Image(systemName: w.symbol(night: Scenery(date: date).isDark)).symbolRenderingMode(.multicolor)
                if let t = state.tempC {
                    Text(Measurement(value: t, unit: UnitTemperature.celsius)
                        .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0)))))
                }
            }
        }
    }
}
