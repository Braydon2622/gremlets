import Foundation

// How a computer's `AIStatsNote` gets to the phone, and how the phone adds up several computers.
//
// The note rides the same sealed channel as the widget note (`NoteSeal` with the pairing key): on CloudKit in its own
// record (`a-<room>` from the Mac, `ap-<room>` from a PC), on ntfy.sh on the widget's topic, wrapped as
// `{"type":"aistats","note":…}` so the widget's reader skips it. ntfy takes at most 4 KB a message, so the note is
// trimmed to fit before it's sealed.

/// The wrapper an `AIStatsNote` travels in.
struct AIStatsEnvelope: Codable {
    var type = "aistats"
    var note: AIStatsNote
}

extension AIStatsNote {
    /// JSON for the relay, under `maxBytes` (before sealing, which adds about a third). Trims what matters least
    /// first: today's hour-by-hour figures, then the model lists, then the quietest tools go compact (newer phones
    /// still read them), then the quietest tools.
    public func relayData(maxBytes: Int = AIStatsNote.maxRelayBytes) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        var n = self
        func size() throws -> Data { try e.encode(AIStatsEnvelope(note: n)) }
        var d = try size()
        if d.count <= maxBytes { return d }
        for i in n.tools.indices { n.tools[i].today.hours = [] }
        d = try size(); if d.count <= maxBytes { return d }
        for i in n.tools.indices { n.tools[i].today.models = [:]; n.tools[i].lifetime.models = n.tools[i].lifetime.models.max { $0.value < $1.value }.map { [$0.key: $0.value] } ?? [:] }
        d = try size(); if d.count <= maxBytes { return d }
        n.tools.sort { $0.lifetime.tokens + $0.today.tokens > $1.lifetime.tokens + $1.today.tokens }
        for t in n.tools.reversed() where AISource.first.contains(t.source) {
            n.squeezed.insert(t.source)
            d = try size(); if d.count <= maxBytes { return d }
        }
        while n.tools.count > 1 {
            n.tools.removeLast()
            d = try size(); if d.count <= maxBytes { return d }
        }
        return d
    }

    /// ntfy's limit is 4096 bytes; sealing turns 2800 bytes into about 3800.
    public static let maxRelayBytes = 2800

    public static func decodeRelay(_ data: Data) -> AIStatsNote? {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let env = try? dec.decode(AIStatsEnvelope.self, from: data), env.type == "aistats" else { return nil }
        return env.note
    }
}

extension WidgetPairing {
    /// Seals a computer's AI stats for the relay.
    public func seal(_ n: AIStatsNote) throws -> String {
        try NoteSeal.seal(try n.relayData(), key: key, room: room)
    }

    /// Opens a sealed CloudKit record's bytes as AI stats.
    public func openAIStats(_ data: Data?) -> AIStatsNote? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return AIStatsNote.decodeRelay(plain)
    }

    /// The newest AI stats from each computer in an ntfy poll response.
    public func latestAIStats(inPoll body: Data) -> [AIStatsNote] {
        guard let text = String(data: body, encoding: .utf8) else { return [] }
        var best: [String: AIStatsNote] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let d = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  msg["event"] as? String == "message", let env = msg["message"] as? String,
                  let plain = NoteSeal.open(env, key: key, room: room),
                  let n = AIStatsNote.decodeRelay(plain) else { continue }
            if let have = best[n.computer.id], have.computer.at >= n.computer.at { continue }
            best[n.computer.id] = n
        }
        return Array(best.values)
    }
}

/// Every computer's AI stats added up, for the phone's Stats tab, its share card and the stats widget.
public struct AISummary: Equatable, Sendable {
    public struct Tool: Equatable, Sendable, Identifiable {
        public var source: AISource
        public var today: AIDay
        public var lifetime: AIDay
        public var id: AISource { source }
    }
    public var today = AIDay()
    public var lifetime = AIDay()
    /// Busiest tool first (lifetime tokens, then prompts).
    public var tools: [Tool] = []
    /// The last 7 days, oldest first, every computer together.
    public var weekTokens = Array(repeating: 0, count: 7)
    public var weekWorkingMinutes = Array(repeating: 0, count: 7)
    /// The longest current streak on any one computer (the phone can't see which days the others were busy).
    public var streak = 0
    /// Days with any AI use, on the busiest computer.
    public var activeDays = 0
    public var firstDay: String?
    /// Most recently heard from first.
    public var computers: [ComputerStat] = []
    /// Model → tokens, all time, biggest first.
    public var topModels: [(name: String, tokens: Int)] = []
    public init() {}

    public var weekTokenTotal: Int { weekTokens.reduce(0, +) }
    public var weekWorkingSeconds: Double { Double(weekWorkingMinutes.reduce(0, +)) * 60 }
    public var isEmpty: Bool { lifetime.tokens == 0 && lifetime.prompts == 0 && lifetime.workingSeconds == 0 }
    /// Tokens across every computer today: the "shared work" figure.
    public var sharedTokensToday: Int { computers.map(\.aiTokensToday).reduce(0, +) }

    public static func == (a: AISummary, b: AISummary) -> Bool {
        a.today == b.today && a.lifetime == b.lifetime && a.tools == b.tools && a.weekTokens == b.weekTokens
            && a.weekWorkingMinutes == b.weekWorkingMinutes && a.streak == b.streak && a.activeDays == b.activeDays
            && a.firstDay == b.firstDay && a.computers == b.computers
            && a.topModels.map(\.name) == b.topModels.map(\.name) && a.topModels.map(\.tokens) == b.topModels.map(\.tokens)
    }

    /// Adds up the computers' notes. A note from an earlier day counts toward lifetime and the week (shifted to line
    /// up with today), not today; its streak only counts if it was still going yesterday.
    public static func combine(_ notes: [AIStatsNote], now: Date = Date(), calendar: Calendar = .current) -> AISummary {
        var s = AISummary()
        let todayKey = AIUsageBook.dayKey(now, calendar: calendar)
        var perTool: [AISource: Tool] = [:]
        var models: [String: Int] = [:]
        for n in notes {
            let ago = daysBetween(n.day, todayKey, calendar: calendar)
            guard ago >= 0 else { continue }
            for t in n.tools {
                var tool = perTool[t.source] ?? Tool(source: t.source, today: AIDay(), lifetime: AIDay())
                if ago == 0 { tool.today = tool.today + t.today }
                tool.lifetime = tool.lifetime + t.lifetime
                perTool[t.source] = tool
                models.merge(t.lifetime.models, uniquingKeysWith: +)
            }
            for i in 0..<7 {
                // Note index i is `6 - i` days before the note's day; that's `6 - i + ago` days before today.
                let j = i - ago
                if j >= 0, i < n.weekTokens.count { s.weekTokens[j] += n.weekTokens[i] }
                if j >= 0, i < n.weekWorkingMinutes.count { s.weekWorkingMinutes[j] += n.weekWorkingMinutes[i] }
            }
            if ago <= 1 { s.streak = max(s.streak, n.streak) }
            s.activeDays = max(s.activeDays, n.activeDays)
            if let f = n.firstDay, s.firstDay.map({ f < $0 }) ?? true { s.firstDay = f }
            var c = n.computer
            if ago > 0 { c.aiTokensToday = 0; c.aiWorkingMinutesToday = 0 }
            s.computers.append(c)
        }
        s.tools = perTool.values.sorted { ($0.lifetime.tokens, $0.lifetime.prompts) > ($1.lifetime.tokens, $1.lifetime.prompts) }
        s.today = s.tools.map(\.today).reduce(AIDay(), +)
        s.lifetime = s.tools.map(\.lifetime).reduce(AIDay(), +)
        s.computers.sort { $0.at > $1.at }
        s.topModels = models.sorted { $0.value > $1.value }.prefix(5).map { (name: $0.key, tokens: $0.value) }
        return s
    }

    /// Whole days from `a` to `b` ("yyyy-MM-dd"), or -1 if either doesn't read.
    static func daysBetween(_ a: String, _ b: String, calendar: Calendar) -> Int {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let x = f.date(from: a), let y = f.date(from: b) else { return -1 }
        return calendar.dateComponents([.day], from: x, to: y).day ?? -1
    }
}
