import Foundation

/// Claude's work, counted per day on the Mac: for the iPhone's stats widget, the evening recap and the app's cards.
/// Fed by the session state changes the Gremlets already hear about (thinking / waiting / done) and by tool events
/// (edits, test runs). Kept forever, one small record per day.
public struct DayStats: Codable, Equatable, Sendable {
    public var tasks = 0
    public var sessions = 0
    /// Seconds Claude spent working (in the thinking state), all sessions together.
    public var workSeconds: Double = 0
    public var edits = 0
    /// Green test runs.
    public var tests = 0
    /// Times Claude stopped to ask for you.
    public var needs = 0
    /// Project → seconds of work.
    public var projects: [String: Double] = [:]
    /// Seconds of work in each hour of the day (0...23).
    public var hours: [Double] = Array(repeating: 0, count: 24)
    public init() {}
}

/// What travels to the phone (small: the whole note must stay under ntfy's 4 KB).
public struct StatsSummary: Codable, Equatable, Sendable {
    public var day: String
    // Today
    public var tasks = 0, sessions = 0, edits = 0, tests = 0, needs = 0
    public var workMinutes = 0
    public var projects = 0
    public var topProject: String?
    public var topProjectMinutes = 0
    /// Minutes of work in each hour today.
    public var hours: [Int] = []
    /// The last seven days, oldest first (today last): tasks, and minutes of work.
    public var week: [Int] = []
    public var weekMinutes: [Int] = []
    // Lifetime
    public var lifeTasks = 0, lifeSessions = 0, lifeEdits = 0, lifeTests = 0
    public var lifeMinutes = 0
    public var activeDays = 0
    /// Days in a row with at least one finished task, up to today (or yesterday, if today hasn't started).
    public var streak = 0, bestStreak = 0
    public var bestDayTasks = 0
    /// The first day on record (yyyy-MM-dd).
    public var since: String?

    public init(day: String) { self.day = day }
}

public final class StatsBook {
    public private(set) var days: [String: DayStats]
    private var working: [String: (project: String, since: Double)] = [:]
    private var counted: [String: String] = [:]   // session → the day it was counted as a session
    /// A single stretch of "thinking" counts for at most this long (a session left hanging shouldn't add hours).
    public static let maxStretch: Double = 2 * 3600

    public init(days: [String: DayStats] = [:]) { self.days = days }

    public static func dayKey(_ t: Double, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func change(_ day: String, _ f: (inout DayStats) -> Void) {
        var d = days[day] ?? DayStats()
        f(&d)
        days[day] = d
    }

    /// A session changed state (`nil`: it ended). Call only for real changes.
    public func state(session: String, project: String, state: TerrariumStatus.State?, at t: Double) {
        if let w = working.removeValue(forKey: session) { addWork(project: w.project, from: w.since, to: t) }
        guard let state else { counted[session] = nil; return }
        let day = Self.dayKey(t)
        if counted[session] != day {
            counted[session] = day
            change(day) { $0.sessions += 1 }
        }
        switch state {
        case .thinking: working[session] = (project, t)
        case .done: change(day) { $0.tasks += 1 }
        case .waiting: change(day) { $0.needs += 1 }
        }
    }

    public func tool(edit: Bool, testPassed: Bool, at t: Double) {
        guard edit || testPassed else { return }
        change(Self.dayKey(t)) { if edit { $0.edits += 1 }; if testPassed { $0.tests += 1 } }
    }

    /// Adds work time, split across the hours (and days) it fell in.
    func addWork(project: String, from start: Double, to end: Double) {
        var t = start
        let stop = min(end, start + Self.maxStretch)
        let cal = Calendar.current
        while t < stop {
            let date = Date(timeIntervalSince1970: t)
            let nextHour = cal.dateInterval(of: .hour, for: date)?.end.timeIntervalSince1970 ?? (t + 3600)
            let seg = min(stop, nextHour) - t
            let hour = cal.component(.hour, from: date)
            change(Self.dayKey(t)) {
                $0.workSeconds += seg
                $0.hours[hour] += seg
                $0.projects[project, default: 0] += seg
            }
            t += max(seg, 1)
        }
    }

    /// Old session records (from before stats were kept), so lifetime numbers don't start at zero.
    public func seed(day: String, sessions: Int, tasks: Int, edits: Int, tests: Int) {
        change(day) { $0.sessions += sessions; $0.tasks += tasks; $0.edits += edits; $0.tests += tests }
    }

    /// Today's and lifetime numbers, with work still in progress counted up to `now`. `name` turns a project into
    /// what the phone may see ("Project 2" unless project names are shown).
    public func summary(now: Double, name: (String) -> String) -> StatsSummary {
        // Count running stretches as if they stopped now, on a copy.
        let copy = StatsBook(days: days)
        for (_, w) in working { copy.addWork(project: w.project, from: w.since, to: now) }
        let all = copy.days
        let today = Self.dayKey(now)
        let d = all[today] ?? DayStats()
        var s = StatsSummary(day: today)
        s.tasks = d.tasks; s.sessions = d.sessions; s.edits = d.edits; s.tests = d.tests; s.needs = d.needs
        s.workMinutes = Int(d.workSeconds / 60)
        s.projects = d.projects.filter { $0.value >= 30 }.count
        if let top = d.projects.max(by: { $0.value < $1.value }), top.value >= 60 {
            s.topProject = name(top.key); s.topProjectMinutes = Int(top.value / 60)
        }
        s.hours = d.hours.map { Int(($0 / 60).rounded()) }
        let cal = Calendar.current
        let keys: [String] = (0..<7).reversed().map { back in
            Self.dayKey(cal.date(byAdding: .day, value: -back, to: Date(timeIntervalSince1970: now))!.timeIntervalSince1970)
        }
        s.week = keys.map { all[$0]?.tasks ?? 0 }
        s.weekMinutes = keys.map { Int((all[$0]?.workSeconds ?? 0) / 60) }
        for (_, v) in all {
            s.lifeTasks += v.tasks; s.lifeSessions += v.sessions; s.lifeEdits += v.edits; s.lifeTests += v.tests
            s.lifeMinutes += Int(v.workSeconds / 60)
            if v.tasks > 0 || v.workSeconds >= 60 { s.activeDays += 1 }
            s.bestDayTasks = max(s.bestDayTasks, v.tasks)
        }
        s.since = all.keys.min()
        // Streaks of days with a finished task.
        func active(_ k: String) -> Bool { (all[k]?.tasks ?? 0) > 0 }
        var day = Date(timeIntervalSince1970: now)
        if !active(today) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        while active(Self.dayKey(day.timeIntervalSince1970)) {
            s.streak += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        var run = 0, prev: Date?
        for k in all.keys.sorted() where active(k) {
            guard let date = Self.date(k) else { continue }
            if let p = prev, cal.dateComponents([.day], from: p, to: date).day == 1 { run += 1 } else { run = 1 }
            s.bestStreak = max(s.bestStreak, run)
            prev = date
        }
        s.bestStreak = max(s.bestStreak, s.streak)
        return s
    }

    static func date(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }
}

extension StatsSummary {
    /// "2h 13m", "47m".
    public static func duration(minutes m: Int) -> String {
        m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    /// The evening recap's one line.
    public var recapLine: String {
        var parts = ["\(tasks) task\(tasks == 1 ? "" : "s") done"]
        if workMinutes > 0 { parts.append("\(Self.duration(minutes: workMinutes)) of Claude at work") }
        if projects > 1 { parts.append("\(projects) projects") }
        var line = parts.joined(separator: " · ")
        if let p = topProject { line += ". Most time on \(p)." }
        if streak > 1 { line += " \(streak)-day streak." }
        return line
    }
}
