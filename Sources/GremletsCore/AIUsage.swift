import Foundation

// "Strava for AI": what every AI you use did, counted per day, per tool and per computer.
// Readers (AIUsageReaders.swift) turn each tool's own logs into `AIEvent`s; `AIUsageBook` buckets them by day and
// works out the time figures. Counts only: no prompt text is kept, just how many words it had.

/// The AI tools Gremlets can count.
public enum AISource: String, Codable, CaseIterable, Sendable, Comparable {
    case claudeCode, codex, geminiCLI, claudeChat, chatgpt, gemini, grok, ollama

    public var name: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .geminiCLI: return "Gemini CLI"
        case .claudeChat: return "Claude.ai"
        case .chatgpt: return "ChatGPT"
        case .gemini: return "Gemini"
        case .grok: return "Grok"
        case .ollama: return "Local models"
        }
    }
    /// The tools phones up to iPhone 1.1 (21) know. A stats note lists the others separately so those phones
    /// still read it.
    public static let first: Set<AISource> = [.claudeCode, .codex, .claudeChat, .chatgpt, .ollama]
    /// Counted from an export you import (the whole history each time), not from logs on this computer.
    public var imported: Bool { [.claudeChat, .chatgpt, .gemini, .grok].contains(self) }
    public static func < (a: AISource, b: AISource) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// One thing that happened in an AI tool.
public struct AIEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// You sent something: how many words.
        case prompt(words: Int)
        /// The AI answered (or did a step): tokens and the words it wrote back.
        case reply(input: Int, output: Int, cached: Int, words: Int, model: String?)
        /// The AI worked without a reply we can see (local model requests): seconds of compute.
        case compute(seconds: Double)
    }
    public var source: AISource
    public var at: Date
    public var session: String
    public var kind: Kind
    public init(source: AISource, at: Date, session: String, kind: Kind) {
        self.source = source; self.at = at; self.session = session; self.kind = kind
    }
}

/// One tool's day.
public struct AIDay: Codable, Equatable, Sendable {
    public var prompts = 0
    /// Words you wrote to it.
    public var wordsWritten = 0
    /// Words it wrote back.
    public var wordsBack = 0
    public var replies = 0
    public var inputTokens = 0
    public var outputTokens = 0
    /// Tokens read back from the prompt cache (counted apart: they're cheap and huge).
    public var cachedTokens = 0
    public var sessions = 0
    /// Seconds you were on it: stretches of back-and-forth with no gap over five minutes.
    public var activeSeconds: Double = 0
    /// Seconds it was actually working: from each prompt to its last reply (capped), plus local compute.
    public var workingSeconds: Double = 0
    /// Model → tokens (input + output).
    public var models: [String: Int] = [:]
    /// Seconds of activity in each hour of the day (0...23).
    public var hours: [Double] = Array(repeating: 0, count: 24)
    public init() {}

    public var tokens: Int { inputTokens + outputTokens }

    public static func + (a: AIDay, b: AIDay) -> AIDay {
        var d = a
        d.prompts += b.prompts; d.wordsWritten += b.wordsWritten; d.wordsBack += b.wordsBack; d.replies += b.replies
        d.inputTokens += b.inputTokens; d.outputTokens += b.outputTokens; d.cachedTokens += b.cachedTokens
        d.sessions += b.sessions; d.activeSeconds += b.activeSeconds; d.workingSeconds += b.workingSeconds
        d.models.merge(b.models, uniquingKeysWith: +)
        d.hours = zip(d.hours, b.hours.count == 24 ? b.hours : Array(repeating: 0, count: 24)).map(+)
        return d
    }
}

/// Every day, every tool, on this computer.
public struct AIUsageBook: Codable, Equatable, Sendable {
    /// "yyyy-MM-dd" (local) → tool → day.
    public var days: [String: [AISource: AIDay]] = [:]
    public init() {}

    /// A gap longer than this ends a stretch of being "on" an AI.
    public static let sessionGap: TimeInterval = 5 * 60
    /// The longest gap between two steps of one turn (a reply, a tool finishing) that still counts as the AI
    /// working: a long build or test run fits; a reply hours later is you coming back, not work.
    public static let stepGap: TimeInterval = 15 * 60
    /// Bumped when the counting rules change, so each computer counts its logs again from the start.
    public static let rules = 2

    public static func dayKey(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Where each session left off, so logs can be read a little at a time and still add up.
    public struct Tail: Codable, Equatable, Sendable {
        public var lastAt: Date
        public var day: String
        public var promptAt: Date?
        public var creditedTo: Date?
    }
    /// "source|session" → where it left off (pruned after two days).
    public var tails: [String: Tail] = [:]

    /// Adds events. Each session's events must arrive in time order (as they sit in its log).
    public mutating func add(_ events: [AIEvent], calendar: Calendar = .current) {
        for e in events {
            let key = "\(e.source.rawValue)|\(e.session)"
            let k = Self.dayKey(e.at, calendar: calendar)
            var tail = tails[key]
            if let t = tail, e.at < t.lastAt { continue }     // already counted (a log read twice)
            var d = days[k]?[e.source] ?? AIDay()
            if tail?.day != k { d.sessions += 1 }
            switch e.kind {
            case .prompt(let w):
                d.prompts += 1; d.wordsWritten += w
            case .reply(let i, let o, let c, let w, let m):
                if w > 0 { d.replies += 1 }
                d.inputTokens += i; d.outputTokens += o; d.cachedTokens += c; d.wordsBack += w
                if let m, !m.isEmpty, i + o > 0 { d.models[m, default: 0] += i + o }
            case .compute(let sec):
                d.workingSeconds += sec; d.activeSeconds += sec
                let h = calendar.component(.hour, from: e.at)
                if d.hours.count == 24 { d.hours[h] += sec }
            }
            days[k, default: [:]][e.source] = d
            if case .compute = e.kind { tails[key] = Tail(lastAt: e.at, day: k); continue }
            // Time on it: every gap of five minutes or less; a new stretch starts with one minute.
            if let t = tail, e.at.timeIntervalSince(t.lastAt) <= Self.sessionGap {
                credit(e.source, from: t.lastAt, to: e.at, working: false, calendar: calendar)
            } else {
                credit(e.source, from: e.at, to: e.at.addingTimeInterval(60), working: false, calendar: calendar)
            }
            // Working: the whole turn, from your prompt through every reply and tool result that follows, step by
            // step; a step longer than `stepGap` is a pause, not work. No cap on the turn: a two-hour run is two hours.
            switch e.kind {
            case .prompt:
                tail?.promptAt = e.at; tail?.creditedTo = e.at
                if tail == nil { tail = Tail(lastAt: e.at, day: k, promptAt: e.at, creditedTo: e.at) }
            case .reply:
                if tail?.promptAt != nil, let from = tail?.creditedTo, e.at > from {
                    if e.at.timeIntervalSince(from) <= Self.stepGap { credit(e.source, from: from, to: e.at, working: true, calendar: calendar) }
                    tail?.creditedTo = e.at
                }
            case .compute: break
            }
            if tail == nil { tail = Tail(lastAt: e.at, day: k) }
            tail!.lastAt = e.at; tail!.day = k
            tails[key] = tail
        }
        if let newest = events.map(\.at).max() {
            let cutoff = newest.addingTimeInterval(-2 * 86400)
            tails = tails.filter { $0.value.lastAt > cutoff }
        }
    }

    /// Spreads a stretch of time over the days and hours it covers.
    private mutating func credit(_ s: AISource, from a: Date, to b: Date, working: Bool, calendar: Calendar) {
        var t = a
        while t < b {
            let hourStart = calendar.dateInterval(of: .hour, for: t)?.start ?? t
            let next = min(b, hourStart.addingTimeInterval(3600))
            let secs = next.timeIntervalSince(t)
            let k = Self.dayKey(t, calendar: calendar)
            var d = days[k]?[s] ?? AIDay()
            if working { d.workingSeconds += secs } else {
                d.activeSeconds += secs
                let h = calendar.component(.hour, from: t)
                if d.hours.count == 24 { d.hours[h] += secs }
            }
            days[k, default: [:]][s] = d
            t = next
        }
    }

    /// Drops everything one tool counted (before re-importing a chat export, which always holds the whole history).
    public mutating func clear(_ source: AISource) {
        tails = tails.filter { !$0.key.hasPrefix(source.rawValue + "|") }
        for k in days.keys { days[k]?[source] = nil; if days[k]?.isEmpty == true { days[k] = nil } }
    }

    public func day(_ key: String) -> AIDay { (days[key] ?? [:]).values.reduce(AIDay(), +) }
    public func total(_ source: AISource? = nil) -> AIDay {
        days.values.reduce(AIDay()) { acc, tools in
            acc + (source.map { tools[$0] ?? AIDay() } ?? tools.values.reduce(AIDay(), +))
        }
    }
    public var sources: [AISource] { Set(days.values.flatMap(\.keys)).sorted() }
    /// Days with any activity, newest first.
    public var activeDays: [String] { days.keys.sorted(by: >) }

    /// Days in a row up to today (or yesterday, so the streak survives until you open an AI today).
    public func streak(today: Date = Date(), calendar: Calendar = .current) -> Int {
        var n = 0
        var d = today
        if days[Self.dayKey(d, calendar: calendar)] == nil { d = calendar.date(byAdding: .day, value: -1, to: d)! }
        while days[Self.dayKey(d, calendar: calendar)] != nil {
            n += 1
            d = calendar.date(byAdding: .day, value: -1, to: d)!
        }
        return n
    }
}

/// How a computer is doing, for the phone's Computers screen.
public struct ComputerStat: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var model: String
    /// ProcessInfo thermal state: 0 nominal, 1 fair, 2 serious, 3 critical.
    public var thermal: Int
    /// Battery temperature in °C, on laptops (the one temperature macOS gives without admin rights).
    public var batteryC: Double?
    /// CPU busy, 0...1 (1-minute load average over cores).
    public var cpu: Double
    /// Memory in use, 0...1.
    public var memory: Double
    public var batteryPercent: Int?
    public var charging: Bool?
    public var uptimeHours: Double
    /// AI work on this computer today.
    public var aiTokensToday: Int
    public var aiWorkingMinutesToday: Int
    public var at: Date
    public init(id: String, name: String, model: String, thermal: Int, batteryC: Double?, cpu: Double, memory: Double,
                batteryPercent: Int?, charging: Bool?, uptimeHours: Double, aiTokensToday: Int, aiWorkingMinutesToday: Int, at: Date) {
        self.id = id; self.name = name; self.model = model; self.thermal = thermal; self.batteryC = batteryC; self.cpu = cpu
        self.memory = memory; self.batteryPercent = batteryPercent; self.charging = charging; self.uptimeHours = uptimeHours
        self.aiTokensToday = aiTokensToday; self.aiWorkingMinutesToday = aiWorkingMinutesToday; self.at = at
    }
    public static let thermalWords = ["Cool", "Warm", "Hot", "Too hot"]
    public var heat: String { Self.thermalWords[max(0, min(3, thermal))] }
}

/// What a computer sends the phone (kept small: it rides the sealed note channel).
public struct AIStatsNote: Codable, Equatable, Sendable {
    public struct Tool: Codable, Equatable, Sendable {
        public var source: AISource
        public var today: AIDay
        public var lifetime: AIDay
        public init(source: AISource, today: AIDay, lifetime: AIDay) { self.source = source; self.today = today; self.lifetime = lifetime }
    }
    public var computer: ComputerStat
    public var tools: [Tool]
    /// Tools sent in the compact form even though older phones know them (when the note is too big for the relay:
    /// better that an older phone misses one than that every phone does).
    var squeezed: Set<AISource> = []
    private enum CodingKeys: String, CodingKey {
        case computer, tools, moreTools, weekTokens, weekWorkingMinutes, streak, activeDays, firstDay, day
    }
    /// Reads a tool it doesn't know as nothing, so a newer computer's note still opens.
    private struct Lenient: Decodable { var tool: Tool?; init(from d: Decoder) throws { tool = try? Tool(from: d) } }
    /// The newer tools ride in `moreTools` as plain number lists (only phones that know them read it), so a note
    /// with every tool still fits ntfy's 4 KB: [source, today, lifetime, top model, its tokens].
    private struct Compact: Codable {
        var tool: Tool?
        init(_ t: Tool) { tool = t }
        static func nums(_ d: AIDay) -> [Double] {
            [Double(d.prompts), Double(d.wordsWritten), Double(d.wordsBack), Double(d.replies), Double(d.inputTokens),
             Double(d.outputTokens), Double(d.cachedTokens), Double(d.sessions), d.activeSeconds.rounded(), d.workingSeconds.rounded()]
        }
        static func day(_ n: [Double]) -> AIDay {
            var d = AIDay()
            func at(_ i: Int) -> Double { i < n.count ? n[i] : 0 }
            d.prompts = Int(at(0)); d.wordsWritten = Int(at(1)); d.wordsBack = Int(at(2)); d.replies = Int(at(3))
            d.inputTokens = Int(at(4)); d.outputTokens = Int(at(5)); d.cachedTokens = Int(at(6)); d.sessions = Int(at(7))
            d.activeSeconds = at(8); d.workingSeconds = at(9)
            return d
        }
        init(from dec: Decoder) throws {
            var c = try dec.unkeyedContainer()
            guard let s = AISource(rawValue: try c.decode(String.self)) else { tool = nil; return }
            let today = Self.day(try c.decode([Double].self)), life = Self.day(try c.decode([Double].self))
            var t = Tool(source: s, today: today, lifetime: life)
            if let m = try? c.decode(String.self), let n = try? c.decode(Int.self) { t.lifetime.models = [m: n] }
            tool = t
        }
        func encode(to enc: Encoder) throws {
            guard let t = tool else { return }
            var c = enc.unkeyedContainer()
            try c.encode(t.source.rawValue)
            try c.encode(Self.nums(t.today))
            try c.encode(Self.nums(t.lifetime))
            if let top = t.lifetime.models.max(by: { $0.value < $1.value }) { try c.encode(top.key); try c.encode(top.value) }
        }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        computer = try c.decode(ComputerStat.self, forKey: .computer)
        tools = try c.decode([Lenient].self, forKey: .tools).compactMap(\.tool)
            + ((try? c.decodeIfPresent([Compact].self, forKey: .moreTools)) ?? []).compactMap(\.tool)
        weekTokens = try c.decode([Int].self, forKey: .weekTokens)
        weekWorkingMinutes = try c.decode([Int].self, forKey: .weekWorkingMinutes)
        streak = try c.decode(Int.self, forKey: .streak)
        activeDays = try c.decode(Int.self, forKey: .activeDays)
        firstDay = try c.decodeIfPresent(String.self, forKey: .firstDay)
        day = try c.decode(String.self, forKey: .day)
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(computer, forKey: .computer)
        let plain = { (t: Tool) in AISource.first.contains(t.source) && !squeezed.contains(t.source) }
        try c.encode(tools.filter(plain), forKey: .tools)
        let more = tools.filter { !plain($0) }
        if !more.isEmpty { try c.encode(more.map(Compact.init), forKey: .moreTools) }
        try c.encode(weekTokens, forKey: .weekTokens)
        try c.encode(weekWorkingMinutes, forKey: .weekWorkingMinutes)
        try c.encode(streak, forKey: .streak)
        try c.encode(activeDays, forKey: .activeDays)
        try c.encodeIfPresent(firstDay, forKey: .firstDay)
        try c.encode(day, forKey: .day)
    }
    /// The last 7 days, oldest first: tokens per day, all tools.
    public var weekTokens: [Int]
    /// The last 7 days, oldest first: minutes the AIs worked.
    public var weekWorkingMinutes: [Int]
    public var streak: Int
    public var activeDays: Int
    public var firstDay: String?
    public var day: String
    public init(computer: ComputerStat, tools: [Tool], weekTokens: [Int], weekWorkingMinutes: [Int], streak: Int,
                activeDays: Int, firstDay: String?, day: String) {
        self.computer = computer; self.tools = tools; self.weekTokens = weekTokens; self.weekWorkingMinutes = weekWorkingMinutes
        self.streak = streak; self.activeDays = activeDays; self.firstDay = firstDay; self.day = day
    }

    /// Builds the note from a book. Hours and the model list are trimmed to keep it small.
    public static func make(book: AIUsageBook, computer: ComputerStat, now: Date = Date(), calendar: Calendar = .current) -> AIStatsNote {
        let today = AIUsageBook.dayKey(now, calendar: calendar)
        func slim(_ d: AIDay) -> AIDay {
            var d = d
            let top = d.models.sorted { $0.value > $1.value }.prefix(3)
            d.models = Dictionary(uniqueKeysWithValues: top.map { ($0.key, $0.value) })
            d.hours = d.hours.map { ($0 / 60).rounded() * 60 }
            return d
        }
        let tools = book.sources.map { s in
            Tool(source: s, today: slim(book.days[today]?[s] ?? AIDay()), lifetime: { var l = slim(book.total(s)); l.hours = []; return l }())
        }
        var weekT: [Int] = [], weekW: [Int] = []
        for back in (0..<7).reversed() {
            let d = book.day(AIUsageBook.dayKey(calendar.date(byAdding: .day, value: -back, to: now)!, calendar: calendar))
            weekT.append(d.tokens); weekW.append(Int(d.workingSeconds / 60))
        }
        return AIStatsNote(computer: computer, tools: tools, weekTokens: weekT, weekWorkingMinutes: weekW,
                           streak: book.streak(today: now, calendar: calendar), activeDays: book.days.count,
                           firstDay: book.days.keys.min(), day: today)
    }

    public var todayAll: AIDay { tools.map(\.today).reduce(AIDay(), +) }
    public var lifetimeAll: AIDay { tools.map(\.lifetime).reduce(AIDay(), +) }
}

/// Big numbers the way people brag about them: 1.2M, 34.5K, 812.
public func flexNumber(_ n: Int) -> String {
    let v = Double(n)
    switch abs(v) {
    case 1_000_000_000...: return String(format: v >= 10_000_000_000 ? "%.0fB" : "%.1fB", v / 1_000_000_000)
    case 1_000_000...: return String(format: v >= 10_000_000 ? "%.0fM" : "%.1fM", v / 1_000_000)
    case 10_000...: return String(format: "%.0fK", v / 1_000)
    case 1_000...: return String(format: "%.1fK", v / 1_000)
    default: return "\(n)"
    }
}

/// "3 h 12 min", "45 min", "under a minute".
public func flexDuration(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m < 1 { return "under a minute" }
    if m < 60 { return "\(m) min" }
    return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
}
