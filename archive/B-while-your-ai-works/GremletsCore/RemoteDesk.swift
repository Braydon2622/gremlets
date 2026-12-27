import Foundation

// MARK: - The remote desk: Claude's questions, your answers, queued tasks and long jobs, between the Mac and the iPhone.
//
// While you're away from the Mac, Claude Code's hooks (scripts/gremlet-phone-gate) hand the moments that need you to
// the Gremlets app instead of showing them in the terminal: a permission prompt, a question when Claude stops, a
// multiple-choice question. The app sends them to the phone as alerts with buttons, and the answer comes back through
// the pairing's sealed channel (`PhoneNote`). The moment you touch the Mac again, anything still open goes back to the
// terminal as usual.
//
// The Mac also posts a sealed `DeskNote` (beside the widget's snapshot, on the same channel) so the app can list what's
// open, what's queued, the jobs running under `gremlet watch`, the overnight report and how much of Claude's usage
// limit is left.

/// One thing waiting on you.
public struct DeskAsk: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Claude wants to use a tool (run a command, edit a file...): Allow / Deny (/ Always allow).
        case permission
        /// Claude stopped; you can reply and it carries on.
        case question
        /// Claude asked a multiple-choice question (AskUserQuestion): pick an option or type an answer.
        case choice
        /// Claude seems stuck in a loop: Stop / Let it run.
        case stuck
        /// Claude finished with changes in the repo: Commit / Ask for changes / Discard (the diff is in `DeskReviews`).
        case review
    }
    public var id: String
    /// The board's short session id ("s3").
    public var session: String
    public var project: String
    public var kind: Kind
    /// A short line: "Run a command", "Edit a file", "Claude is done".
    public var title: String
    /// What exactly: the command, the file, Claude's question.
    public var detail: String?
    /// For `.choice`: the option labels, in order.
    public var options: [String]?
    /// For `.permission`: Claude Code offered an "always allow" rule for this.
    public var canAlways: Bool?
    public var at: Double

    public init(id: String, session: String, project: String, kind: Kind, title: String, detail: String? = nil,
                options: [String]? = nil, canAlways: Bool? = nil, at: Double) {
        self.id = id; self.session = session; self.project = project; self.kind = kind; self.title = title
        self.detail = detail; self.options = options; self.canAlways = canAlways; self.at = at
    }

    /// The alert's category on the phone (which buttons it has).
    public var category: String {
        switch kind {
        case .permission: canAlways == true ? "APPROVE_ALWAYS" : "APPROVE"
        case .question, .choice: "REPLY"
        case .stuck: "STUCK"
        case .review: "REVIEW"
        }
    }

    /// False for a plain "Claude is done" note: nothing to answer or approve, only a place to give the next step.
    public var needsYou: Bool { !(kind == .question && title == "Claude is done") }

    public static func newID() -> String {
        let a = Array("abcdefghijkmnpqrstuvwxyz23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<10).map { _ in a[Int(rng.next() % UInt64(a.count))] })
    }
}

/// How the phone (or the Mac itself) settled an ask.
public enum DeskAnswer: Equatable, Sendable {
    case allow, always, deny
    case reply(String)
    case stop, keepGoing
    /// A change review: commit it, or put it away (`git stash`, so nothing is lost).
    case commit, discard
    /// Hand it back to the terminal (you came back to the Mac, or nobody answered in time).
    case pass

    /// From a phone note's action and text.
    public init?(action: String, text: String?) {
        switch action {
        case "allow": self = .allow
        case "always": self = .always
        case "deny": self = .deny
        case "reply":
            guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            self = .reply(String(t.prefix(2000)))
        case "stop": self = .stop
        case "keep": self = .keepGoing
        case "commit": self = .commit
        case "discard": self = .discard
        default: return nil
        }
    }

    /// For the hook script: {"state": ..., "text": ...}.
    public var wire: [String: String] {
        switch self {
        case .allow: ["state": "allow"]
        case .always: ["state": "always"]
        case .deny: ["state": "deny"]
        case .reply(let t): ["state": "reply", "text": t]
        case .stop: ["state": "stop"]
        case .keepGoing: ["state": "pass"]
        case .commit: ["state": "commit"]
        case .discard: ["state": "discard"]
        case .pass: ["state": "pass"]
        }
    }
}

/// A task you typed (or said to Siri) for Claude to do when it next stops.
public struct DeskQueued: Codable, Equatable, Sendable {
    public var id: String
    /// The session it's for, or nil for "whichever stops first".
    public var session: String?
    public var text: String
    public var at: Double
    public init(id: String, session: String?, text: String, at: Double) { self.id = id; self.session = session; self.text = text; self.at = at }
}

/// A long command run under `gremlet watch`.
public struct DeskJob: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case running, done, failed }
    public var id: String
    public var name: String
    public var state: State
    public var started: Double
    public var ended: Double?
    /// 0...100, when the command prints a percentage.
    public var pct: Int?
    public var code: Int?
    /// The last lines it printed (failures only), trimmed.
    public var tail: String?
    public init(id: String, name: String, state: State, started: Double) { self.id = id; self.name = name; self.state = state; self.started = started }

    public var seconds: Double { (ended ?? Date().timeIntervalSince1970) - started }
}

/// Claude's plan limits, from the status line (`rate_limits`), for the "you'll hit your limit at 3 PM" warning.
public struct DeskUsage: Codable, Equatable, Sendable {
    /// 0...100 of the five-hour window, and when it resets (Unix seconds).
    public var fiveHour: Double?
    public var fiveHourResets: Double?
    public var week: Double?
    public var weekResets: Double?
    /// When the five-hour window will run out at the current pace, if before it resets.
    public var runsOutAt: Double?
    public var at: Double
    public init(at: Double) { self.at = at }
}

/// What happened while you were away overnight, for the morning card.
public struct DeskOvernight: Codable, Equatable, Sendable {
    public var day: String
    public var from: Double
    public var tasks = 0
    public var projects: [String] = []
    public var jobsDone = 0, jobsFailed = 0
    public var lines: [String] = []
    public init(day: String, from: Double) { self.day = day; self.from = from }

    public var headline: String {
        var parts: [String] = []
        if tasks > 0 {
            parts.append("\(tasks) task\(tasks == 1 ? "" : "s") done" + (projects.isEmpty ? "" : " in " + DeskText.list(projects)))
        }
        if jobsDone > 0 { parts.append("\(jobsDone) job\(jobsDone == 1 ? "" : "s") finished") }
        if jobsFailed > 0 { parts.append("\(jobsFailed) failed") }
        return parts.isEmpty ? "A quiet night." : parts.joined(separator: " · ")
    }
}

/// A Claude session's latest reply, so the phone can show your recent chats and answer any of them.
public struct DeskChat: Codable, Equatable, Sendable {
    /// The session's short id (what a queued task is sent to).
    public var session: String
    public var project: String
    /// What Claude said when it last stopped (line breaks kept).
    public var text: String
    public var at: Double
    /// That reply ends with a question.
    public var asking: Bool?
    /// Set when the session was started from the phone (Siri's Ask Claude): the id it sent, so it can find the reply.
    public var origin: String?
    /// What the chat is about: its first prompt, shortened (DeskText.topic). Nil from older hooks.
    public var topic: String?

    /// How many chats a note carries, how far back, and how much of each reply.
    public static let keep = 24
    public static let window: Double = 3 * 24 * 3600
    public static let textLimit = 1500

    public init(session: String, project: String, text: String, at: Double, asking: Bool? = nil) {
        self.session = session; self.project = project; self.text = text; self.at = at; self.asking = asking
    }

    /// The chat for a Stop hook's last message (nil when Claude said nothing).
    public static func from(stop message: String, session: String, project: String, at: Double) -> DeskChat? {
        let text = DeskText.excerpt(DeskText.message(message), textLimit)
        guard !text.isEmpty else { return nil }
        return DeskChat(session: session, project: project, text: text, at: at, asking: DeskText.lastQuestion(message).contains("?"))
    }

    /// Adds (or replaces) a session's chat, keeping the newest `keep` from the last three days.
    /// The card's title: the topic (the chat's name in Claude, else its first prompt); from a computer that doesn't
    /// send one yet, the first sentence of the reply, so cards don't all read as the folder's name.
    public var title: String {
        if let t = topic, !t.isEmpty { return t }
        return DeskText.topic(text).map { DeskText.clip($0, 60) } ?? project
    }

    /// The same prompt started more than one session: a scheduled (or repeated) task, not a conversation.
    /// `known` carries keys seen recurring before, so a daily task stays one after older runs drop off.
    public static func recurring(_ chats: [DeskChat], known: Set<String> = []) -> Set<String> {
        var sessions: [String: Set<String>] = [:]
        for c in chats { if let k = c.topicKey { sessions[k, default: []].insert(c.session) } }
        return known.union(sessions.filter { $0.value.count > 1 }.map(\.key))
    }

    /// The topic, lowercased and without digits, so "Snapshot 02:16" and "Snapshot 03:16" match.
    public var topicKey: String? {
        guard let t = topic, !t.isEmpty else { return nil }
        return String(t.lowercased().filter { !$0.isNumber }.split(whereSeparator: \.isWhitespace).joined(separator: " ")) + "|" + project.lowercased()
    }

    public static func record(_ c: DeskChat, in chats: [DeskChat]) -> [DeskChat] {
        let fresh = chats.filter { $0.session != c.session && c.at - $0.at < window } + [c]
        return Array(fresh.sorted { $0.at > $1.at }.prefix(keep))
    }
}

/// Something pinned on the phone's home screen: a project on the Mac (open it there, or start Claude on something in
/// it) or a Claude page, such as an artifact (open the link, or start Claude on something about it).
/// A project's folder never leaves the Mac: the phone only knows its id and name.
public struct DeskPin: Codable, Equatable, Sendable, Identifiable {
    /// Not a pin: "start Claude in the home folder", for things shared from other apps that aren't about a project.
    public static let home = "home"
    public enum Kind: String, Codable, Sendable { case project, artifact }
    public var id: String
    public var kind: Kind
    public var title: String
    /// The link, for an artifact.
    public var url: String?
    /// When it was pinned (or, for a recent project that isn't pinned, last worked on).
    public var at: Double

    public init(id: String, kind: Kind, title: String, url: String? = nil, at: Double) {
        self.id = id; self.kind = kind; self.title = title; self.url = url; self.at = at
    }

    /// At most this many pins, and recent projects offered for pinning.
    public static let keep = 24
    public static let offer = 8

    /// A pasted or shared link, cleaned up: an https link (claude.ai artifacts and pages, or anything else). Nil if
    /// it isn't a web link.
    public static func link(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t), u.scheme == "https", let host = u.host, host.contains("."), t.count <= 500 else { return nil }
        return u
    }

    /// A title for a link that came without one: "Artifact" for a claude.ai artifact, else the site's name.
    public static func title(for url: URL) -> String {
        let host = (url.host ?? "").replacingOccurrences(of: "www.", with: "")
        if host.hasSuffix("claude.ai") { return url.path.contains("/artifact") ? "Artifact" : "Claude page" }
        return host
    }

    /// The id for an artifact link (the same link always gets the same id).
    public static func id(link: String) -> String { "a-" + String(DeskText.fnv(link), radix: 36) }
    /// The id for a project folder.
    public static func id(folder: String) -> String { "p-" + String(DeskText.fnv(folder), radix: 36) }
}

/// The Mac's desk, sealed beside the widget note (type "desk"). Kept small: ntfy caps a note at 4 KB.
public struct DeskNote: Codable, Equatable, Sendable {
    public var type = "desk"
    public var at: Double
    public var asks: [DeskAsk] = []
    public var queue: [DeskQueued] = []
    public var jobs: [DeskJob] = []
    public var overnight: DeskOvernight?
    public var usage: DeskUsage?
    /// Sessions the phone can stop or send a task to right now: short id → project.
    public var sessions: [String: String] = [:]
    /// Sessions sitting at a stop the phone can answer (a task sent there starts at once).
    public var listening: [String] = []
    /// Which computer this desk is: "mac" (nil from older Macs) or "pc".
    public var machine: String?
    /// How that computer hears the phone: "cloud" (CloudKit) or "ntfy" (nil means ntfy).
    public var via: String?
    /// Each session's latest reply from Claude, newest first (nil from older computers).
    public var recent: [DeskChat]?
    /// What you pinned (newest first), and recent projects you could pin (nil from older computers).
    public var pins: [DeskPin]?
    public var projects: [DeskPin]?
    /// Claude on a schedule (DeskSchedule.swift), nil from older computers.
    public var schedules: [DeskSchedule]?
    /// Today's briefing and the nudges Claude left (DeskAssistant.swift), nil from older computers.
    public var brief: DeskBrief?
    public var nudges: [DeskNudge]?
    /// This week's goals and the last weekly review (DeskGoals.swift), nil from older computers.
    public var goals: [DeskGoal]?
    public var week: DeskWeekReview?
    /// Hand-offs (HandOff.swift): open tasks and the last few shipped, newest first; and the shipping numbers.
    public var tasks: [DeskTask]?
    public var ships: DeskShips?

    public init(at: Double) { self.at = at }

    public var isPC: Bool { machine == "pc" }

    public func sameDesk(as o: DeskNote) -> Bool {
        asks == o.asks && queue == o.queue && jobs == o.jobs && overnight == o.overnight && usage == o.usage
            && sessions == o.sessions && listening == o.listening && machine == o.machine && via == o.via && recent == o.recent
            && pins == o.pins && projects == o.projects && schedules == o.schedules && brief == o.brief && nudges == o.nudges
            && goals == o.goals && week == o.week && tasks == o.tasks && ships == o.ships
    }

    /// Trims to fit a note: fewer asks and jobs, shorter details. `compact` is for ntfy's 4 KB messages; through
    /// CloudKit a question keeps its whole text and its line breaks, so the phone can show all of it.
    public func fitted(compact: Bool = true) -> DeskNote {
        var n = self
        // What needs you goes first; plain "Claude is done" notes only fill whatever room is left.
        let need = asks.filter(\.needsYou).suffix(4)
        let done = asks.filter { !$0.needsYou }.suffix(4 - need.count)
        let keep = Set(need.map(\.id) + done.map(\.id))
        n.asks = asks.filter { keep.contains($0.id) }.map { a in
            var a = a
            a.detail = a.detail.map { compact ? DeskText.clip($0, 220) : DeskText.excerpt($0, DeskText.fullDetail) }
            return a
        }
        n.queue = Array(queue.suffix(4)).map { q in var q = q; q.text = DeskText.clip(q.text, 160); return q }
        n.jobs = Array(jobs.suffix(4)).map { j in var j = j; j.tail = j.tail.map { DeskText.clip($0, 200) }; return j }
        n.overnight?.lines = Array((overnight?.lines ?? []).prefix(4)).map { DeskText.clip($0, 90) }
        n.recent = recent.map { chats in
            Array(chats.sorted { $0.at > $1.at }.prefix(compact ? 2 : DeskChat.keep)).map { c in
                var c = c
                c.text = compact ? DeskText.clip(c.text, 160) : DeskText.excerpt(c.text, DeskChat.textLimit)
                return c
            }
        }
        func fit(_ p: DeskPin) -> DeskPin { var p = p; p.title = DeskText.clip(p.title, compact ? 40 : 80); return p }
        n.pins = pins.map { Array($0.prefix(compact ? 6 : DeskPin.keep)).map(fit) }
        n.projects = projects.map { Array($0.prefix(compact ? 3 : DeskPin.offer)).map(fit) }
        n.schedules = schedules.map { Array($0.prefix(compact ? 4 : DeskSchedule.keep)).map { var s = $0
            s.message = DeskText.clip(s.message, compact ? 60 : 400); s.title = DeskText.clip(s.title, compact ? 40 : 80); return s } }
        n.brief = brief?.fitted(compact: compact)
        n.nudges = nudges.map { Array($0.prefix(compact ? 4 : DeskNudge.keep)).map { $0.fitted(compact: compact) } }
        n.goals = goals.map { $0.prefix(DeskGoal.keep).map { $0.fitted(compact: compact, now: at) } }
        n.week = week?.fitted(compact: compact)
        n.tasks = tasks.map { Array($0.prefix(compact ? 3 : 12)).map { t in
            var t = t
            if compact { t.summary = t.summary.map { DeskText.clip($0, 120) }; t.plan = nil; t.risks = t.risks.map { Array($0.prefix(1)) } }
            return t
        } }
        return n
    }

    public static func decode(_ data: Data) -> DeskNote? {
        guard let n = try? JSONDecoder().decode(DeskNote.self, from: data), n.type == "desk" else { return nil }
        return n
    }
}

extension WidgetPairing {
    public func seal(_ n: DeskNote) throws -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try NoteSeal.seal(try e.encode(n), key: key, room: room)
    }

    /// The newest desk note in an ntfy poll response.
    public func latestDesk(inPoll body: Data) -> DeskNote? {
        guard let text = String(data: body, encoding: .utf8) else { return nil }
        let key = self.key
        var best: DeskNote?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let d = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  msg["event"] as? String == "message", let env = msg["message"] as? String,
                  let plain = NoteSeal.open(env, key: key, room: room),
                  let n = DeskNote.decode(plain) else { continue }
            if best == nil || n.at > best!.at { best = n }
        }
        return best
    }
}

// MARK: - Reviewing Claude's changes from the phone

/// What Claude changed in its repo before it stopped: the files, the diff, and whether the tests it ran passed.
/// The hook gathers it (`git diff HEAD` plus new files); the phone shows it with Commit / Ask for changes / Discard.
public struct DeskReview: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public var path: String
        /// "M" changed, "A" new, "D" deleted, "R" renamed.
        public var status: String
        public var added: Int
        public var removed: Int
        public init(path: String, status: String, added: Int, removed: Int) {
            self.path = path; self.status = status; self.added = added; self.removed = removed
        }
    }
    /// The ask it belongs to.
    public var id: String
    public var project: String
    public var branch: String?
    public var files: [File]
    /// The unified diff, trimmed to `maxDiff`.
    public var diff: String
    public var truncated: Bool
    /// "passed", "failed" or nil (no tests run this turn), and the command that decided it.
    public var tests: String?
    public var testCommand: String?
    /// Claude's own last words about it.
    public var summary: String?
    public var at: Double

    public static let maxDiff = 60_000
    public static let maxFiles = 60

    public init(id: String, project: String, branch: String?, files: [File], diff: String, tests: String?, testCommand: String?,
                summary: String?, at: Double) {
        self.id = id; self.project = project; self.branch = branch
        self.files = Array(files.prefix(Self.maxFiles))
        self.truncated = diff.utf8.count > Self.maxDiff
        self.diff = self.truncated ? String(decoding: Data(diff.utf8).prefix(Self.maxDiff), as: UTF8.self) : diff
        self.tests = tests; self.testCommand = testCommand; self.summary = summary; self.at = at
    }

    /// The real totals when the list was cut to `maxFiles` (nil from an older hook: the list is everything).
    public var count: Int?
    public var addedTotal: Int?
    public var removedTotal: Int?

    public var fileCount: Int { max(count ?? 0, files.count) }
    public var added: Int { addedTotal ?? files.reduce(0) { $0 + $1.added } }
    public var removed: Int { removedTotal ?? files.reduce(0) { $0 + $1.removed } }

    /// "3 files · +120 −14 · tests passed"
    public var line: String {
        var parts = ["\(fileCount) file\(fileCount == 1 ? "" : "s")", "+\(added) −\(removed)"]
        if let tests { parts.append("tests \(tests)") }
        return parts.joined(separator: " · ")
    }

    /// From the hook's `review` object (scripts/gremlet-phone-gate, gremlets-pc).
    public init?(hook j: [String: Any], id: String, project: String, at: Double) {
        let files = (j["files"] as? [[String: Any]] ?? []).compactMap { f -> File? in
            guard let p = f["path"] as? String, !p.isEmpty else { return nil }
            return File(path: String(p.prefix(300)), status: String((f["status"] as? String ?? "M").prefix(1)),
                        added: f["added"] as? Int ?? 0, removed: f["removed"] as? Int ?? 0)
        }
        guard !files.isEmpty else { return nil }
        let tests = (j["tests"] as? String).flatMap { ["passed", "failed"].contains($0) ? $0 : nil }
        self.init(id: id, project: project, branch: (j["branch"] as? String).map { String($0.prefix(80)) }, files: files,
                  diff: j["diff"] as? String ?? "", tests: tests, testCommand: (j["testCommand"] as? String).map { DeskText.clip($0, 120) },
                  summary: (j["summary"] as? String).map { DeskText.clip($0, 600) }, at: at)
        count = j["count"] as? Int
        addedTotal = j["added"] as? Int
        removedTotal = j["removed"] as? Int
    }

    /// The diff split per file, for the phone's file-by-file view.
    public var perFile: [(path: String, lines: [Substring])] { Self.split(diff) }

    /// A git diff, file by file.
    public static func split(_ diff: String) -> [(path: String, lines: [Substring])] {
        var out: [(String, [Substring])] = []
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("diff --git ") {
                let path = line.split(separator: " ").last.map { $0.hasPrefix("b/") ? String($0.dropFirst(2)) : String($0) } ?? ""
                out.append((path, []))
            } else if !out.isEmpty {
                out[out.count - 1].1.append(line)
            }
        }
        return out
    }
}

/// The latest reviews (newest last), in their own sealed record: diffs are too big for the desk note.
public struct DeskReviews: Codable, Equatable, Sendable {
    public var type = "reviews"
    public var reviews: [DeskReview] = []
    public init() {}
    public static let keep = 3

    public mutating func add(_ r: DeskReview) {
        reviews.removeAll { $0.id == r.id }
        reviews.append(r)
        if reviews.count > Self.keep { reviews.removeFirst(reviews.count - Self.keep) }
    }

    public func review(_ id: String) -> DeskReview? { reviews.first { $0.id == id } }

    public static func decode(_ data: Data) -> DeskReviews? {
        guard let r = try? JSONDecoder().decode(DeskReviews.self, from: data), r.type == "reviews" else { return nil }
        return r
    }
}

extension WidgetPairing {
    public func seal(_ r: DeskReviews) throws -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try NoteSeal.seal(try e.encode(r), key: key, room: room)
    }
}

// MARK: - Text

public enum DeskText {
    /// A stable 64-bit FNV-1a hash (Swift's own hashValue changes on every launch).
    public static func fnv(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }

    public static func clip(_ s: String, _ n: Int) -> String {
        let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.count <= n ? t : String(t.prefix(n - 1)) + "…"
    }

    /// The most of a question or message the phone gets (through CloudKit).
    public static let fullDetail = 4000

    /// Like `clip`, but keeps the line breaks (paragraphs, lists, code), dropping only extra blank lines.
    public static func excerpt(_ s: String, _ n: Int) -> String {
        var lines: [String] = []
        for l in s.components(separatedBy: "\n").map({ $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }) {
            if l.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(l)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        let t = lines.joined(separator: "\n")
        return t.count <= n ? t : String(t.prefix(n - 1)) + "…"
    }

    /// Claude's whole last message, readable as plain text (no Markdown markers).
    public static func message(_ m: String) -> String {
        let cleaned = m.replacingOccurrences(of: "```", with: "").replacingOccurrences(of: "**", with: "")
        return excerpt(cleaned, fullDetail)
    }

    /// "A", "A and B", "A, B and 2 more".
    public static func list(_ xs: [String]) -> String {
        switch xs.count {
        case 0: return ""
        case 1: return xs[0]
        case 2: return "\(xs[0]) and \(xs[1])"
        case 3: return "\(xs[0]), \(xs[1]) and \(xs[2])"
        default: return "\(xs[0]), \(xs[1]) and \(xs.count - 2) more"
        }
    }

    /// "4m 12s", "1h 05m".
    public static func duration(_ s: Double) -> String {
        let t = Int(max(0, s))
        if t < 60 { return "\(t)s" }
        if t < 3600 { return "\(t / 60)m \(String(format: "%02d", t % 60))s" }
        return "\(t / 3600)h \(String(format: "%02d", (t % 3600) / 60))m"
    }

    /// What a permission prompt is for, in a few words, and the one detail that matters (the command, the file).
    public static func permission(tool: String, input: [String: Any]) -> (title: String, detail: String?) {
        func s(_ k: String) -> String? { (input[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func file(_ p: String?) -> String? { p.map { ($0 as NSString).lastPathComponent } }
        switch tool {
        case "Bash": return ("Run a command", s("command").map { excerpt($0, 2000) })
        case "Edit", "MultiEdit": return ("Edit \(file(s("file_path")) ?? "a file")", s("file_path"))
        case "Write": return ("Write \(file(s("file_path")) ?? "a file")", s("file_path"))
        case "NotebookEdit": return ("Edit a notebook", s("notebook_path"))
        case "Read": return ("Read \(file(s("file_path")) ?? "a file")", s("file_path"))
        case "WebFetch": return ("Open a web page", s("url"))
        case "WebSearch": return ("Search the web", s("query"))
        case "Glob", "Grep": return ("Search files", s("pattern"))
        case "Task", "Agent": return ("Start a helper agent", s("description"))
        case "ExitPlanMode": return ("Start on the plan", s("plan").map { excerpt($0, fullDetail) })
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.components(separatedBy: "__")
                return ("Use \(parts.count > 1 ? parts[1] : "a tool"): \(parts.count > 2 ? parts[2...].joined(separator: "__") : tool)", nil)
            }
            return ("Use \(tool)", nil)
        }
    }

    /// The part of Claude's last message worth showing on a Lock Screen: its last paragraph (where a question goes).
    public static func lastQuestion(_ message: String) -> String {
        let cleaned = message.replacingOccurrences(of: "```", with: "")
            .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        let paras = cleaned.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let pick = paras.last(where: { $0.contains("?") }) ?? paras.last ?? ""
        return clip(pick, 240)
    }

    /// A reply like "2" picks the second option.
    public static func choose(_ reply: String, from options: [String]) -> String {
        let t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(t), (1...options.count).contains(n) { return options[n - 1] }
        if let o = options.first(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { return o }
        return t
    }

    /// The last percentage a command printed ("Uploading 42%", "[=====> ] 63 %").
    public static func percent(in line: String) -> Int? {
        var best: Int?
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            if chars[i] == "%" {
                var j = i - 1
                while j >= 0 && chars[j] == " " { j -= 1 }
                let end = j
                while j >= 0 && (chars[j].isNumber || chars[j] == ".") { j -= 1 }
                if end > j, let v = Double(String(chars[(j + 1)...end])), v >= 0, v <= 100 { best = Int(v) }
            }
            i += 1
        }
        return best
    }
}

// MARK: - Guards

/// Notices a session going round in circles: many failed tool calls in a short time, with few successes between.
public struct LoopGuard {
    public var window: Double = 10 * 60
    public var minFailures = 6
    /// After warning about a session, stay quiet about it this long.
    public var quiet: Double = 30 * 60
    private var events: [String: [(at: Double, failed: Bool)]] = [:]
    private var warned: [String: Double] = [:]

    public init() {}

    /// Records a tool call; returns how many failures in the window when it's time to warn.
    public mutating func record(session: String, failed: Bool, at now: Double) -> Int? {
        var list = events[session, default: []].filter { now - $0.at <= window }
        list.append((now, failed))
        events[session] = list
        guard failed else { return nil }
        let fails = list.filter(\.failed).count
        guard fails >= minFailures, Double(fails) / Double(list.count) >= 0.5 else { return nil }
        if let w = warned[session], now - w < quiet { return nil }
        warned[session] = now
        return fails
    }

    public mutating func forget(_ session: String) { events[session] = nil; warned[session] = nil }
}

/// Watches the five-hour usage window and warns once per window when Claude is on course to run out before it resets.
public struct UsageGuard {
    private var samples: [(at: Double, pct: Double)] = []
    private var warnedFor: Double?
    public init() {}

    /// Takes a reading; returns the projected run-out time (also set on the result) and whether to warn now.
    public mutating func read(pct: Double, resets: Double?, at now: Double) -> (runsOutAt: Double?, warn: Bool) {
        if let last = samples.last, pct + 5 < last.pct { samples.removeAll() }   // a new window started
        samples.append((now, pct))
        samples = samples.filter { now - $0.at <= 45 * 60 }
        guard let first = samples.first, now - first.at >= 5 * 60, pct > first.pct else { return (nil, false) }
        let rate = (pct - first.pct) / (now - first.at)   // percent per second
        let out = now + (100 - pct) / rate
        guard let resets, out < resets - 5 * 60 else { return (nil, false) }
        let warn = pct >= 60 && out - now < 90 * 60 && warnedFor != resets
        if warn { warnedFor = resets }
        return (out, warn)
    }
}

/// Things that happened, for the overnight report (the Mac keeps two days of them).
public struct DeskEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case task, jobDone, jobFailed, asked, answered, queued }
    public var kind: Kind
    public var project: String
    public var text: String?
    public var at: Double
    public init(kind: Kind, project: String, text: String? = nil, at: Double) { self.kind = kind; self.project = project; self.text = text; self.at = at }
}

public enum MorningReport {
    /// The report hour, and where "overnight" starts (the evening recap covers the day up to 9 PM).
    public static let hour = 7
    public static let fromHour = 21

    /// The overnight window ending at `now`: from 9 PM yesterday.
    public static func window(now: Double, calendar: Calendar = .current) -> Double {
        let d = Date(timeIntervalSince1970: now)
        let today9 = calendar.date(bySettingHour: fromHour, minute: 0, second: 0, of: d)!
        let start = today9 > d ? calendar.date(byAdding: .day, value: -1, to: today9)! : today9
        return start.timeIntervalSince1970
    }

    public static func make(events: [DeskEvent], openAsks: Int, now: Double, calendar: Calendar = .current) -> DeskOvernight? {
        let from = window(now: now, calendar: calendar)
        let night = events.filter { $0.at >= from && $0.at <= now }
        guard night.contains(where: { $0.kind == .task || $0.kind == .jobDone || $0.kind == .jobFailed }) || openAsks > 0 else { return nil }
        var r = DeskOvernight(day: StatsBook.dayKey(now, calendar: calendar), from: from)
        let tasks = night.filter { $0.kind == .task }
        r.tasks = tasks.count
        var seen: [String] = []
        for t in tasks where !seen.contains(t.project) { seen.append(t.project) }
        r.projects = seen
        r.jobsDone = night.filter { $0.kind == .jobDone }.count
        r.jobsFailed = night.filter { $0.kind == .jobFailed }.count
        for t in tasks.suffix(3) { r.lines.append(t.text.map { "\(t.project): \($0)" } ?? "\(t.project): done") }
        for j in night.filter({ $0.kind == .jobFailed }).suffix(2) { r.lines.append("✗ \(j.project)" + (j.text.map { ": \($0)" } ?? "")) }
        if openAsks > 0 { r.lines.append("\(openAsks) still waiting on you") }
        return r
    }
}

extension DeskText {
    /// A chat's title from its first prompt: wrappers Claude Code adds (reminders, caveats, pasted blocks) are
    /// dropped, a slash command keeps its name, and the first sentence is kept, at most 70 characters.
    /// Mirrored in scripts/gremlet-phone-gate (Python) and windows/gremlets-gate.js.
    public static func topic(_ prompt: String) -> String? {
        var t = prompt
        for tag in ["system-reminder", "local-command-caveat", "local-command-stdout", "command-message", "command-args"] {
            t = t.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: "<command-name>\\s*([^<]*?)\\s*</command-name>", with: "$1 ", options: .regularExpression)
        let pasted = t.range(of: "<pasted_content[^>]*>([\\s\\S]*?)</pasted_content>", options: .regularExpression)
        let rest = t.replacingOccurrences(of: "<pasted_content[^>]*>[\\s\\S]*?</pasted_content>", with: " ", options: .regularExpression)
        // Only pasted text: name it after what was pasted.
        if rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let p = pasted {
            t = String(t[p]).replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        } else {
            t = rest
        }
        t = t.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[A-Za-z0-9_\\-]{24,}", with: "•••", options: .regularExpression)   // keys and tokens stay off the phone
        let line = t.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        var s = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let end = s.range(of: "[.?!](\\s|$)", options: .regularExpression), s.distance(from: s.startIndex, to: end.lowerBound) >= 12 {
            s = String(s[..<end.lowerBound]) + (s[end.lowerBound] == "?" ? "?" : "")
        }
        guard !s.isEmpty else { return nil }
        let first = s.prefix(1).uppercased() + s.dropFirst()
        return clip(first, 70)
    }
}
