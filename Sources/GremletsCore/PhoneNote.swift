import Foundation

/// The iPhone's half of the conversation (the Mac's half is `WidgetSnapshot`). The phone tells the Mac where to send
/// pushes (its notification, Live Activity and widget tokens) and asks it to do things ("show me that session").
/// It travels the same way as the Mac's notes, in reverse: sealed with the pairing key, posted to the room's own
/// `phone` channel on ntfy, which the Mac checks every few seconds.
public struct PhoneNote: Codable, Equatable, Sendable {
    public var type = "phone"
    /// Unix seconds, when the phone made it.
    public var at: Double
    /// Hex push tokens. Nil means "unchanged / unknown", never "forget it".
    public var device: String?
    /// For starting a Live Activity from the Mac (push-to-start).
    public var start: String?
    /// The running Live Activity's own token, for updating and ending it.
    public var activity: String?
    /// The Home Screen widget's token (iOS 26), for asking it to redraw now.
    public var widget: String?
    /// "show" (bring that session's window forward on the Mac), "test" (send me a test alert) or "ended" (the Live
    /// Activity was swiped away; `session` is then that one's token).
    /// Also, for the remote desk (RemoteDesk.swift): "allow", "always", "deny", "reply" (with `text`), "stop", "keep"
    /// answer the ask `ask`; "queue" gives Claude a task (`text`) for `session`, or whichever session stops first.
    public var action: String?
    public var session: String?
    public var ask: String?
    public var text: String?
    /// Which computer an action is for: "mac" or "pc". Nil means the Mac (older phones only knew the Mac).
    public var to: String?
    /// Pins (DeskPin): "pin" pins the recent project `ask`, or the link `text` named `title`; "unpin" takes `ask` off;
    /// "start" starts a new Claude Code session on pin `ask` with the message `text`; "openpin" opens a project on the Mac.
    /// Schedules (DeskSchedule): "schedule" runs `text` on pin `ask` at `when`; "unschedule" removes schedule `ask`;
    /// "runnow" runs schedule `ask` now. "transcript" asks for session `session`'s whole conversation (DeskTranscript).
    /// The main chat and the board: "board", "main", "team", "teamstop", "card", "read" (BoardNote.swift).
    public var title: String?
    /// For "schedule": the time and days, "08:00 23456" (DeskSchedule.parse(when:)).
    public var when: String?

    public init(at: Double, device: String? = nil, start: String? = nil, activity: String? = nil, widget: String? = nil,
                action: String? = nil, session: String? = nil, ask: String? = nil, text: String? = nil, to: String? = nil, title: String? = nil, when: String? = nil) {
        self.at = at; self.device = device; self.start = start; self.activity = activity; self.widget = widget
        self.action = action; self.session = session; self.ask = ask; self.text = text; self.to = to; self.title = title; self.when = when
    }

    /// The action is for this computer ("mac" or "pc").
    public func isFor(_ machine: String) -> Bool { (to ?? "mac") == machine }

    public static func decode(_ data: Data) -> PhoneNote? {
        guard let n = try? JSONDecoder().decode(PhoneNote.self, from: data), n.type == "phone" else { return nil }
        return n
    }
}

/// What the Live Activity (Lock Screen and Dynamic Island) shows. The Mac sends it as the push's `content-state`,
/// so its JSON keys are the contract; times are Unix seconds (plain numbers, so there's no date-format guessing).
public struct LiveClaude: Codable, Hashable, Sendable {
    public struct Item: Codable, Hashable, Sendable {
        public var id: String
        public var project: String
        public var state: TerrariumStatus.State
        /// When it entered this state, so the phone can show a live "for 4:12" timer.
        public var since: Double
        /// "job" for a command under `gremlet watch` (running = thinking, failed = waiting, finished = done).
        public var kind: String?
        /// What it's waiting on you for, so the Lock Screen can answer it (Allow / Deny / a quick reply).
        public var ask: Ask?
        /// This bot's own Gremlet (species id), and one for each helper it has out (`GremletCast`: no two alike).
        public var gremlet: String?
        public var crew: [String]?
        public init(id: String, project: String, state: TerrariumStatus.State, since: Double, kind: String? = nil, ask: Ask? = nil,
                    gremlet: String? = nil, crew: [String]? = nil) {
            self.id = id; self.project = project; self.state = state; self.since = since; self.kind = kind; self.ask = ask
            self.gremlet = gremlet; self.crew = crew
        }
        public var isJob: Bool { kind == "job" }
    }
    /// An open ask, small enough for a push: its id, kind ("permission", "question", "choice", "stuck", "review"),
    /// a short line, and for permissions whether "always allow" is on offer.
    public struct Ask: Codable, Hashable, Sendable {
        public var id: String
        public var kind: String
        public var title: String
        public var always: Bool?
        /// For a multiple-choice question: the first few options, short, as one-tap answers.
        public var options: [String]?
        public init(id: String, kind: String, title: String, always: Bool? = nil, options: [String]? = nil) {
            self.id = id; self.kind = kind; self.title = String(title.prefix(60)); self.always = always
            self.options = options.map { $0.prefix(3).map { String($0.prefix(24)) } }
        }
        public init(_ a: DeskAsk) {
            self.init(id: a.id, kind: a.kind.rawValue, title: a.detail.map { "\(a.title): \($0)" } ?? a.title,
                      always: a.canAlways == true ? true : nil, options: a.kind == .choice ? a.options : nil)
        }
    }
    public var sessions: [Item]
    public var doneToday: Int
    /// The Gremlet on duty (species id), drawn in the Dynamic Island.
    public var lead: String

    public init(sessions: [Item], doneToday: Int, lead: String) {
        // Whoever needs you or is working first, so a crowd of finished ones never pushes them off.
        let order: [TerrariumStatus.State] = [.waiting, .thinking, .done]
        self.sessions = Array(order.flatMap { s in sessions.filter { $0.state == s } }.prefix(Self.most)); self.doneToday = doneToday; self.lead = lead
    }
    public static let most = 6

    /// One Gremlet per bot at work (the sessions, then their helpers), as they stand on the Lock Screen.
    public struct Bot: Hashable, Sendable {
        public var gremlet: String
        public var label: String
        public var state: TerrariumStatus.State
        public var since: Double?
        public var helper = false
    }
    public var bots: [Bot] {
        let on = active ? sessions.filter { $0.state != .done } : sessions
        return on.map { Bot(gremlet: $0.gremlet ?? lead, label: $0.project, state: $0.state, since: $0.since) }
            + on.flatMap { s in (s.crew ?? []).map { Bot(gremlet: $0, label: "helper", state: .thinking, helper: true) } }
    }

    /// Waiting beats thinking beats done.
    public var headline: TerrariumStatus.State? {
        if sessions.contains(where: { $0.state == .waiting }) { return .waiting }
        if sessions.contains(where: { $0.state == .thinking }) { return .thinking }
        return sessions.isEmpty ? nil : .done
    }

    /// The session to put first: the one waiting longest, else the one working longest.
    public var top: Item? {
        sessions.filter { $0.state == .waiting }.min { $0.since < $1.since }
            ?? sessions.filter { $0.state == .thinking }.min { $0.since < $1.since }
            ?? sessions.max { $0.since < $1.since }
    }

    /// Something is still going on (the Live Activity stays up).
    public var active: Bool { sessions.contains { $0.state != .done } }

    public func json() -> [String: Any] {
        ["sessions": sessions.map { s -> [String: Any] in
            var o: [String: Any] = ["id": s.id, "project": s.project, "state": s.state.rawValue, "since": (s.since * 10).rounded() / 10]
            if let k = s.kind { o["kind"] = k }
            if let g = s.gremlet { o["gremlet"] = g }
            if let c = s.crew, !c.isEmpty { o["crew"] = c }
            if let a = s.ask {
                var ao: [String: Any] = ["id": a.id, "kind": a.kind, "title": a.title]
                if a.always == true { ao["always"] = true }
                if let o = a.options, !o.isEmpty { ao["options"] = o }
                o["ask"] = ao
            }
            return o
         },
         "doneToday": doneToday, "lead": lead]
    }
}

extension WidgetPairing {
    /// The phone's channel (the Mac's is `topic`).
    public var phoneTopic: String { "gremlets-phone-\(room)" }

    public func seal(_ n: PhoneNote) throws -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try NoteSeal.seal(try e.encode(n), key: key, room: room)
    }

    /// Phone notes in an ntfy poll response, oldest first, with each message's ntfy id (to poll from next time).
    public func phoneNotes(inPoll body: Data) -> (notes: [PhoneNote], lastID: String?) {
        guard let text = String(data: body, encoding: .utf8) else { return ([], nil) }
        let key = self.key
        var out: [PhoneNote] = [], last: String?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let d = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  msg["event"] as? String == "message" else { continue }
            if let id = msg["id"] as? String { last = id }
            guard let env = msg["message"] as? String, let plain = NoteSeal.open(env, key: key, room: room),
                  let n = PhoneNote.decode(plain) else { continue }
            out.append(n)
        }
        return (out.sorted { $0.at < $1.at }, last)
    }
}

extension Data {
    /// Push tokens travel as lowercase hex.
    public var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
