import SwiftUI
import WidgetKit
import GremletsCore

// "Strava for AI": the stats card you share, and the stats widget's AI faces. Same night-landscape look as the Claude
// recap (StatsCards.swift), with a Gremlet on every card that reacts to what Claude is doing.

extension AISource {
    var tint: Color {
        switch self {
        case .claudeCode: Color(red: 0.95, green: 0.55, blue: 0.33)
        case .codex: Color(red: 0.45, green: 0.80, blue: 0.62)
        case .geminiCLI: Color(red: 0.42, green: 0.58, blue: 0.98)
        case .gemini: Color(red: 0.55, green: 0.66, blue: 1.0)
        case .grok: Color(red: 0.42, green: 0.46, blue: 0.54)
        case .claudeChat: Color(red: 0.98, green: 0.74, blue: 0.52)
        case .chatgpt: Color(red: 0.40, green: 0.72, blue: 0.95)
        case .ollama: Color(red: 0.74, green: 0.60, blue: 0.98)
        }
    }
    var symbol: String {
        switch self {
        case .claudeCode: "terminal.fill"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .geminiCLI: "terminal"
        case .gemini: "sparkle"
        case .grok: "bolt.horizontal.fill"
        case .claudeChat: "bubble.left.and.bubble.right.fill"
        case .chatgpt: "sparkles"
        case .ollama: "cpu.fill"
        }
    }
}

extension ComputerStat {
    var heatTint: Color {
        switch thermal {
        case 0: Color(red: 0.45, green: 0.80, blue: 0.62)
        case 1: Color(red: 0.98, green: 0.78, blue: 0.35)
        case 2: Color(red: 0.98, green: 0.52, blue: 0.30)
        default: Color(red: 0.95, green: 0.30, blue: 0.30)
        }
    }
}

let flexInk = Color(red: 0.08, green: 0.10, blue: 0.16)
let flexWarm = Color(red: 1.0, green: 0.68, blue: 0.30)
let flexCool = Color(red: 0.55, green: 0.78, blue: 1.0)

/// What a Gremlet on a card is up to: it follows Claude.
enum GremletMood: Equatable {
    case working, needsYou, done, resting, asleep

    init(state: SceneState) {
        switch state {
        case .unpaired: self = .resting
        case .asleep: self = .asleep
        case .live(let s):
            switch s.claude {
            case .waiting: self = .needsYou
            case .thinking: self = .working
            case .done: self = .done
            case nil: self = .resting
            }
        }
    }

    var doing: WidgetSnapshot.Doing {
        switch self {
        case .working: .working
        case .needsYou: .gardening   // the "look" pose: it's looking at you
        case .done: .playing
        case .resting: .wandering
        case .asleep: .sleeping
        }
    }
    var line: String {
        switch self {
        case .working: "Claude is working"
        case .needsYou: "Claude needs you"
        case .done: "Claude is done"
        case .resting: "All quiet"
        case .asleep: "Computer asleep"
        }
    }
}

/// A Gremlet, with a little sign when Claude needs you.
struct MoodGremlet: View {
    var species: String
    var mood: GremletMood
    var step = 0
    var body: some View {
        GremletSprite(species: species, doing: mood.doing, step: step)
            .overlay(alignment: .topTrailing) {
                if mood == .needsYou {
                    Text("!").font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(flexInk)
                        .frame(width: 18, height: 18).background(flexWarm, in: Circle())
                        .offset(x: -2, y: 12)
                }
            }
    }
}

extension SceneState {
    /// The Gremlet that fronts the cards: Claude's helper if there is one, else the first one out.
    var leadSpecies: String { gremlets.first { $0.doing == .working }?.species ?? gremlets.first?.species ?? "kindlet" }
}

// MARK: The share card

enum AIPeriod: String, CaseIterable, Identifiable {
    case today = "Today", week = "This Week", lifetime = "Lifetime"
    var id: String { rawValue }
}

/// The numbers a card shows for one period.
struct AIFlex {
    var tokens: Int
    var working: Double
    var stats: [(value: String, label: String)]

    init(_ s: AISummary, _ p: AIPeriod) {
        switch p {
        case .today:
            tokens = s.today.tokens; working = s.today.workingSeconds
            stats = [("\(s.today.prompts)", "prompts"), (flexNumber(s.today.wordsWritten), "words written"),
                     (flexDuration(s.today.activeSeconds), "on it")]
        case .week:
            tokens = s.weekTokenTotal; working = s.weekWorkingSeconds
            stats = [("\(s.weekTokens.filter { $0 > 0 }.count)/7", "active days"), ("\(s.streak)", "day streak"),
                     (flexNumber(s.weekTokens.max() ?? 0), "best day")]
        case .lifetime:
            tokens = s.lifetime.tokens; working = s.lifetime.workingSeconds
            stats = [(flexNumber(s.lifetime.prompts), "prompts"), (flexNumber(s.lifetime.wordsWritten), "words written"),
                     ("\(s.activeDays)", "active days")]
        }
    }
}

/// The card you share: 4:5 (1080×1350 when rendered at 3x of 360×450), Strava style. Big numbers, the tools, the
/// week, and a Gremlet standing on the hill.
struct AIShareCard: View {
    var summary: AISummary
    var period: AIPeriod
    var species: String
    var mood: GremletMood = .done
    var date: Date = .now
    /// Rounded in the app; square in the shared picture (other apps round or crop it themselves).
    var corner: CGFloat = 28

    var body: some View {
        let f = AIFlex(summary, period)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.11, green: 0.14, blue: 0.24), Color(red: 0.05, green: 0.07, blue: 0.12)],
                           startPoint: .top, endPoint: .bottom)
            // The landscape along the bottom, the Gremlet on it.
            GeometryReader { g in
                let h = g.size.height * 0.30
                ZStack(alignment: .bottom) {
                    Diorama(date: date, mood: nil, ground: 0.42, cottageAt: 0.84, pixel: 3)
                        .frame(height: h)
                        .mask(LinearGradient(colors: [.clear, .black, .black], startPoint: .top, endPoint: .bottom))
                    MoodGremlet(species: species, mood: mood)
                        .frame(width: 74, height: 74)
                        .position(x: g.size.width * 0.24, y: g.size.height - h * 0.42 - 30)
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(period == .today ? date.formatted(.dateTime.weekday(.wide).month(.wide).day()) : period.rawValue)
                        .font(.system(size: 12, weight: .heavy)).textCase(.uppercase).opacity(0.7)
                    Spacer()
                    Label("Gremlets", systemImage: "leaf.fill").font(.system(size: 11, weight: .heavy)).opacity(0.75)
                }
                Text("AI tokens").font(.system(size: 13, weight: .bold)).opacity(0.75).padding(.top, 14)
                Text(flexNumber(f.tokens))
                    .font(.system(size: 76, weight: .black, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(LinearGradient(colors: [.white, flexCool], startPoint: .top, endPoint: .bottom))
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "bolt.fill").foregroundStyle(flexWarm)
                    Text(flexDuration(f.working)).font(.system(size: 22, weight: .heavy, design: .rounded))
                    Text("of AI at work").font(.system(size: 13, weight: .semibold)).opacity(0.7)
                }
                HStack(spacing: 0) {
                    ForEach(Array(f.stats.enumerated()), id: \.offset) { _, s in
                        StatBlock(value: s.value, label: s.label).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 16)
                ToolStrip(summary: summary, period: period).padding(.top, 16)
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    if summary.streak > 1 {
                        Label("\(summary.streak)-day streak", systemImage: "flame.fill")
                            .font(.system(size: 12, weight: .heavy)).foregroundStyle(flexWarm)
                            .padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.35), in: Capsule())
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .frame(width: 360, height: 450)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    /// The picture for the share sheet: 1080×1350.
    @MainActor func image() -> Image? { uiImage().map { Image(uiImage: $0) } }

    @MainActor func uiImage() -> UIImage? {
        var square = self
        square.corner = 0
        let r = ImageRenderer(content: square)
        r.scale = 3
        return r.uiImage
    }
}

/// Each tool's share as a stacked bar, with the leaders named.
struct ToolStrip: View {
    var summary: AISummary
    var period: AIPeriod
    var body: some View {
        let parts: [(AISource, Int)] = summary.tools.map { t in
            (t.source, period == .today ? t.today.tokens : t.lifetime.tokens)
        }.filter { $0.1 > 0 }
        let total = max(1, parts.map(\.1).reduce(0, +))
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { p in
                        RoundedRectangle(cornerRadius: 3).fill(p.0.tint)
                            .frame(width: max(4, (g.size.width - CGFloat(parts.count) * 2) * CGFloat(p.1) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 8)
            HStack(spacing: 10) {
                ForEach(parts.prefix(3), id: \.0) { p in
                    HStack(spacing: 4) {
                        Circle().fill(p.0.tint).frame(width: 7, height: 7)
                        Text(p.0.name).font(.system(size: 11, weight: .bold)).lineLimit(1)
                        Text("\(Int((Double(p.1) / Double(total) * 100).rounded()))%").font(.system(size: 11, weight: .semibold)).opacity(0.6)
                    }
                }
            }
        }
    }
}

// MARK: The stats widget's AI faces

/// Tokens per day for the last week, today bright.
struct TokenWeekBars: View {
    var week: [Int]
    var height: CGFloat = 34
    var body: some View {
        let top = max(1, week.max() ?? 1)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<7, id: \.self) { i in
                let v = i < week.count ? week[i] : 0
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(i == 6 ? flexWarm : flexCool.opacity(v > 0 ? 0.85 : 0.22))
                    .frame(height: max(3, height * CGFloat(v) / CGFloat(top)))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height, alignment: .bottom)
    }
}

struct AIStatsSmall: View {
    var summary: AISummary
    var state: SceneState
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 1) {
                Text("AI today").font(.caption2.weight(.heavy)).textCase(.uppercase).opacity(0.7)
                Text(flexNumber(summary.today.tokens))
                    .font(.system(size: 34, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                Text("tokens").font(.system(size: 10, weight: .bold)).textCase(.uppercase).opacity(0.6)
                Spacer(minLength: 2)
                Label(flexDuration(summary.today.workingSeconds), systemImage: "bolt.fill").font(.caption.weight(.heavy))
                if summary.streak > 0 { Label("\(summary.streak)", systemImage: "flame.fill").font(.caption.weight(.heavy)).foregroundStyle(flexWarm) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            MoodGremlet(species: state.leadSpecies, mood: GremletMood(state: state)).frame(width: 46, height: 46)
        }
        .foregroundStyle(.white)
        .padding(13)
    }
}

struct AIStatsMedium: View {
    var summary: AISummary
    var state: SceneState
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("AI today").font(.caption2.weight(.heavy)).textCase(.uppercase).opacity(0.7)
                StatBlock(value: flexNumber(summary.today.tokens), label: "tokens", big: true)
                HStack(spacing: 12) {
                    StatBlock(value: flexDuration(summary.today.workingSeconds), label: "working")
                    StatBlock(value: "\(summary.today.prompts)", label: "prompts")
                }
                Spacer(minLength: 0)
                Text("\(flexNumber(summary.lifetime.tokens)) lifetime").font(.caption2.weight(.bold)).opacity(0.7)
            }
            VStack(alignment: .trailing, spacing: 6) {
                HStack(alignment: .bottom) {
                    if summary.streak > 0 {
                        Label("\(summary.streak)-day streak", systemImage: "flame.fill").font(.caption2.weight(.heavy)).foregroundStyle(flexWarm)
                    }
                    Spacer(minLength: 0)
                    MoodGremlet(species: state.leadSpecies, mood: GremletMood(state: state)).frame(width: 44, height: 44)
                }
                TokenWeekBars(week: summary.weekTokens, height: 46)
                Text(GremletMood(state: state).line).font(.caption2.weight(.bold)).opacity(0.75).lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
    }
}

/// Lock Screen: today's tokens and working time.
struct AIStatsRectangular: View {
    var summary: AISummary
    var state: SceneState
    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Label("AI today", systemImage: "bolt.fill").font(.system(size: 12, weight: .semibold)).opacity(0.8)
                Text("\(flexNumber(summary.today.tokens)) tokens").font(.system(size: 17, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    .widgetAccentable()
                Text(flexDuration(summary.today.workingSeconds) + " working").font(.system(size: 12, weight: .semibold)).opacity(0.8).lineLimit(1)
            }
            Spacer(minLength: 0)
            MoodGremlet(species: state.leadSpecies, mood: GremletMood(state: state)).frame(width: 34, height: 34)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
