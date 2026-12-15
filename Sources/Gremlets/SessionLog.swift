import AppKit
import GremletsCore

/// What one Claude Code session did, minute by minute: edits, other tools, failures, finished tasks, test runs,
/// helpers. Kept while the session runs and for the last thirty sessions after (UserDefaults `sessions.v1`), so a
/// recap card can be drawn when it ends or later from the menu (`gremlet recap`).
struct SessionRecord: Codable {
    struct Minute: Codable { var edits = 0; var tools = 0; var fails = 0 }
    var session: String
    var project: String
    var started: TimeInterval
    var ended: TimeInterval?
    /// The project's tree as it was when the session began (nil when this session planted it).
    var before: Bonsai?
    var minutes: [Minute] = []
    var tasks: [Int] = []        // minute of each finished task
    var testsPassed: [Int] = []  // minute of each green test run
    var testsFailed: [Int] = []
    var helpers = 0
    var attention = 0

    var edits: Int { minutes.reduce(0) { $0 + $1.edits } }
    var toolCalls: Int { minutes.reduce(0) { $0 + $1.edits + $1.tools } }
    var fails: Int { minutes.reduce(0) { $0 + $1.fails } }
    var seconds: TimeInterval { (ended ?? Date().timeIntervalSince1970) - started }

    /// Worth a card: something happened, or it ran a while.
    var worthRecapping: Bool { edits >= 10 || !tasks.isEmpty && seconds >= 15 * 60 }

    mutating func minute(_ now: TimeInterval = Date().timeIntervalSince1970) -> Int {
        let m = max(0, min(1440, Int((now - started) / 60)))
        while minutes.count <= m { minutes.append(Minute()) }
        return m
    }

    /// A made-up 48-minute session for `gremlet recap --sample`, so the card can be seen before a real session ends.
    static func sample(project: String = "Gremlets") -> (record: SessionRecord, after: Bonsai) {
        let now = Date().timeIntervalSince1970
        var tree = Bonsai(project: project, now: now - 86400 * 9)
        for (n, e) in [31, 18, 12].enumerated() {
            _ = tree.startSession("sample\(n)", now: tree.firstSeen + Double(n) * 7200)
            tree.branches[n].edits = e
            tree.branches[n].blooms = n == 0 ? 2 : 1
        }
        tree.branches[0].fruit = 1
        tree.endSession()
        var r = SessionRecord(session: "sample", project: project, started: now - 48 * 60, before: tree)
        r.ended = now
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        for m in 0..<49 {
            var minute = Minute()
            let busy = m < 4 ? 0.4 : m < 22 ? 1.0 : m < 30 ? 0.3 : 1.0
            minute.edits = Int((next() * 4 * busy).rounded())
            minute.tools = Int((next() * 3 + (m < 4 ? 3 : 0)).rounded())
            if m == 20 || m == 27 { minute.fails = 1 }
            r.minutes.append(minute)
        }
        r.testsFailed = [20]; r.testsPassed = [31, 44]; r.tasks = [12, 33, 47]; r.helpers = 2; r.attention = 1
        var after = tree
        _ = after.startSession("sample-live", now: r.started)
        let b = after.branches.count - 1
        after.branches[b].edits = r.edits; after.branches[b].blooms = r.tasks.count; after.branches[b].fruit = r.testsPassed.count
        after.endSession()
        return (r, after)
    }

    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        if m < 1 { return "under a minute" }
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h \(m % 60 == 0 ? "" : "\(m % 60) min")".trimmingCharacters(in: .whitespaces)
    }
}

final class SessionLog {
    private let key = "sessions.v1"
    private var active: [String: SessionRecord] = [:]
    private(set) var recent: [SessionRecord] = []

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let v = try? JSONDecoder().decode([SessionRecord].self, from: d) { recent = v }
    }

    func begin(_ session: String, project: String, before: Bonsai?) {
        if let r = active[session], r.project == project { return }   // a second prompt in the same session
        active[session] = SessionRecord(session: session, project: project, started: Date().timeIntervalSince1970, before: before)
    }

    func tool(_ session: String, edit: Bool, failed: Bool, test: Bool) {
        guard var r = active[session] else { return }
        let m = r.minute()
        if failed { r.minutes[m].fails += 1 } else if edit { r.minutes[m].edits += 1 } else { r.minutes[m].tools += 1 }
        if test { if failed { r.testsFailed.append(m) } else { r.testsPassed.append(m) } }
        active[session] = r
    }

    func task(_ session: String) { guard var r = active[session] else { return }; let m = r.minute(); r.tasks.append(m); active[session] = r }
    func helper(_ session: String) { active[session]?.helpers += 1 }
    func attention(_ session: String) { active[session]?.attention += 1 }

    /// Closes the record and keeps it. Returns it, so the platform can draw a card.
    @discardableResult
    func end(_ session: String) -> SessionRecord? {
        guard var r = active.removeValue(forKey: session) else { return nil }
        r.ended = Date().timeIntervalSince1970
        _ = r.minute(r.ended!)
        recent.append(r)
        if recent.count > 30 { recent.removeFirst(recent.count - 30) }
        if let d = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(d, forKey: key) }
        return r
    }

    func last(project: String?) -> SessionRecord? {
        guard let project, !project.isEmpty else { return recent.last }
        return recent.last { $0.project == project }
    }
}

extension SessionRecord {
    /// What it did, in a line, for a postcard in the hanging home's mailbox ("48 min · 31 edits · 3 tasks done ·
    /// tests passing").
    var postcard: Postcard? {
        guard toolCalls > 0 else { return nil }
        var parts = [seconds < 90 ? "a minute" : "\(Int((seconds / 60).rounded())) min"]
        if edits > 0 { parts.append(edits == 1 ? "1 edit" : "\(edits) edits") }
        if !tasks.isEmpty { parts.append(tasks.count == 1 ? "1 task done" : "\(tasks.count) tasks done") }
        if let pass = testsPassed.last, pass >= (testsFailed.last ?? -1) { parts.append("tests passing") }
        else if !testsFailed.isEmpty { parts.append("tests still failing") }
        if edits == 0, tasks.isEmpty { parts.append("\(toolCalls) look\(toolCalls == 1 ? "" : "s") around") }
        if helpers > 0 { parts.append(helpers == 1 ? "1 helper" : "\(helpers) helpers") }
        return Postcard(project: project, text: parts.joined(separator: " · "), at: ended ?? Date().timeIntervalSince1970)
    }
}
