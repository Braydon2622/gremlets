import Foundation

/// A goal for the week ("Gym, 3 times", "Write, 5 times"): you tick it off on the phone (or with Siri), and Claude
/// can tick it off too when it sees the evidence (a workout on the calendar, commits in the side project). How the
/// week is going decides how your Gremlet looks: thriving, growing or wilting.
public struct DeskGoal: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// Times a week.
    public var per: Int
    /// How Claude can tell it happened ("a Workout event on my calendar", "commits in ~/Code/novel"). Optional.
    public var how: String?
    /// When it was ticked off (Unix seconds), the last few weeks.
    public var marks: [Double]
    /// Claude's last word on it ("Two runs on the calendar, one more to go").
    public var note: String?
    public var created: Double

    public static let keep = 6
    public static let titleLimit = 60, howLimit = 200, noteLimit = 160
    /// Weeks of ticks kept (for the history strip).
    public static let weeksKept = 5

    public init(id: String, title: String, per: Int, how: String? = nil, marks: [Double] = [], note: String? = nil, created: Double) {
        self.id = id
        self.title = DeskText.clip(title.trimmingCharacters(in: .whitespacesAndNewlines), Self.titleLimit)
        self.per = min(max(per, 1), 21)
        let h = how?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.how = h.isEmpty ? nil : DeskText.clip(h, Self.howLimit)
        self.marks = marks
        self.note = note.map { DeskText.clip($0, Self.noteLimit) }
        self.created = created
    }

    public static func newID() -> String { "g-" + DeskAsk.newID().prefix(8) }

    /// Ticks in the week holding `now`.
    public func count(now: Double, calendar: Calendar = .current) -> Int {
        let w = DeskWeekMath.week(of: now, calendar: calendar)
        return marks.filter { $0 >= w.start && $0 < w.end }.count
    }

    /// 0...1: this week's ticks against the target.
    public func progress(now: Double, calendar: Calendar = .current) -> Double {
        min(1, Double(count(now: now, calendar: calendar)) / Double(per))
    }

    /// "2 of 3 this week".
    public func line(now: Double, calendar: Calendar = .current) -> String {
        "\(count(now: now, calendar: calendar)) of \(per) this week"
    }

    /// Adds `n` ticks at `at`, forgetting ones older than the weeks kept.
    public mutating func mark(_ n: Int = 1, at: Double, calendar: Calendar = .current) {
        for i in 0..<max(0, min(n, 21)) { marks.append(at + Double(i) * 0.001) }
        let oldest = DeskWeekMath.week(of: at, calendar: calendar).start - Double(Self.weeksKept - 1) * 7 * 86400
        marks = marks.filter { $0 >= oldest }.sorted()
    }

    /// Takes back the latest tick this week (a mistaken tap).
    public mutating func unmark(now: Double, calendar: Calendar = .current) {
        let w = DeskWeekMath.week(of: now, calendar: calendar)
        if let i = marks.lastIndex(where: { $0 >= w.start && $0 < w.end }) { marks.remove(at: i) }
    }

    /// For the ntfy note (4 KB): only this week's ticks, short words.
    public func fitted(compact: Bool, now: Double) -> DeskGoal {
        guard compact else { return self }
        var g = self
        let w = DeskWeekMath.week(of: now)
        g.marks = marks.filter { $0 >= w.start }
        g.how = how.map { DeskText.clip($0, 60) }
        g.note = note.map { DeskText.clip($0, 60) }
        return g
    }
}

/// The weekly review Claude leaves (gremlets_week): how it went and what's next.
public struct DeskWeekReview: Codable, Equatable, Sendable {
    public enum Mood: String, Codable, Sendable { case great, okay, rough }
    public var at: Double
    public var mood: Mood
    public var headline: String
    public var wins: [String]
    public var next: [String]

    public init(at: Double, mood: Mood, headline: String, wins: [String] = [], next: [String] = []) {
        self.at = at; self.mood = mood
        self.headline = DeskText.clip(headline.trimmingCharacters(in: .whitespacesAndNewlines), 120)
        self.wins = Array(wins.prefix(4)).map { DeskText.clip($0, 100) }
        self.next = Array(next.prefix(3)).map { DeskText.clip($0, 100) }
    }

    public var isEmpty: Bool { headline.isEmpty && wins.isEmpty }

    /// Shown for a week.
    public func current(now: Double) -> Bool { now - at < 7 * 86400 }

    public var alertBody: String {
        var lines = wins.map { "✓ \($0)" }
        lines += next.map { "→ \($0)" }
        return lines.joined(separator: "\n")
    }

    public func fitted(compact: Bool) -> DeskWeekReview {
        guard compact else { return self }
        return DeskWeekReview(at: at, mood: mood, headline: DeskText.clip(headline, 80),
                              wins: wins.prefix(2).map { DeskText.clip($0, 50) }, next: next.prefix(2).map { DeskText.clip($0, 50) })
    }
}

/// Weeks, scores and how the Gremlet is doing.
public enum DeskWeekMath {
    public enum Health: String, Sendable {
        case thriving, growing, wilting, resting

        public var words: String {
            switch self {
            case .thriving: "Thriving"
            case .growing: "Growing"
            case .wilting: "Wilting a bit"
            case .resting: "No goals yet"
            }
        }
    }

    /// The calendar week (the locale's first weekday) holding `t`.
    public static func week(of t: Double, calendar: Calendar = .current) -> (start: Double, end: Double) {
        let d = Date(timeIntervalSince1970: t)
        guard let i = calendar.dateInterval(of: .weekOfYear, for: d) else { return (t - 7 * 86400, t + 1) }
        return (i.start.timeIntervalSince1970, i.end.timeIntervalSince1970)
    }

    /// 0...1: the average of every goal's progress this week.
    public static func score(_ goals: [DeskGoal], now: Double, calendar: Calendar = .current) -> Double {
        guard !goals.isEmpty else { return 0 }
        return goals.map { $0.progress(now: now, calendar: calendar) }.reduce(0, +) / Double(goals.count)
    }

    /// How far through the week we are (0 on the first morning, 1 at the end).
    public static func elapsed(now: Double, calendar: Calendar = .current) -> Double {
        let w = week(of: now, calendar: calendar)
        return min(1, max(0, (now - w.start) / (w.end - w.start)))
    }

    /// Thriving when you're on pace (or done), wilting when well behind where the week is, growing in between.
    /// Early in the week nobody wilts.
    public static func health(_ goals: [DeskGoal], now: Double, calendar: Calendar = .current) -> Health {
        guard !goals.isEmpty else { return .resting }
        let s = score(goals, now: now, calendar: calendar)
        let pace = elapsed(now: now, calendar: calendar)
        if s >= 0.999 || s >= pace - 0.05 && s > 0 { return .thriving }
        if pace < 0.3 || s >= pace * 0.5 { return .growing }
        return .wilting
    }

    /// Past weeks' scores, oldest first (not this week), as far back as the ticks go.
    public static func history(_ goals: [DeskGoal], now: Double, weeks: Int = 4, calendar: Calendar = .current) -> [Double] {
        guard !goals.isEmpty else { return [] }
        return (1...weeks).reversed().map { back in
            let t = week(of: now, calendar: calendar).start - Double(back) * 7 * 86400 + 3600
            let live = goals.filter { $0.created < week(of: t, calendar: calendar).end }
            guard !live.isEmpty else { return -1 }
            return score(live, now: t, calendar: calendar)
        }.filter { $0 >= 0 }
    }

    /// The goals as Claude sees them (gremlets_goals): one line each.
    public static func listing(_ goals: [DeskGoal], now: Double, calendar: Calendar = .current) -> String {
        guard !goals.isEmpty else { return "No goals set. The user adds them in the Gremlets iPhone app (Home → Goals)." }
        return goals.map { g in
            var s = "- \(g.title) [id \(g.id)]: \(g.line(now: now, calendar: calendar))"
            if let h = g.how { s += ". How to tell: \(h)" }
            if let n = g.note { s += ". Last note: \(n)" }
            return s
        }.joined(separator: "\n")
    }

    /// The goal a name points at: its id, or its title (case aside, or a word of it).
    public static func find(_ name: String, in goals: [DeskGoal]) -> DeskGoal? {
        let s = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        return goals.first { $0.id.lowercased() == s } ?? goals.first { $0.title.lowercased() == s }
            ?? goals.first { $0.title.lowercased().contains(s) || s.contains($0.title.lowercased()) }
    }
}
