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
    /// Activity was swiped away).
    /// Also, for the remote desk (RemoteDesk.swift): "allow", "always", "deny", "reply" (with `text`), "stop", "keep"
    /// answer the ask `ask`; "queue" gives Claude a task (`text`) for `session`, or whichever session stops first.
    public var action: String?
    public var session: String?
    public var ask: String?
    public var text: String?
    /// Which computer an action is for: "mac" or "pc". Nil means the Mac (older phones only knew the Mac).
    public var to: String?

    public init(at: Double, device: String? = nil, start: String? = nil, activity: String? = nil, widget: String? = nil,
                action: String? = nil, session: String? = nil, ask: String? = nil, text: String? = nil, to: String? = nil) {
        self.at = at; self.device = device; self.start = start; self.activity = activity; self.widget = widget
        self.action = action; self.session = session; self.ask = ask; self.text = text; self.to = to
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
        public init(id: String, project: String, state: TerrariumStatus.State, since: Double, kind: String? = nil) {
            self.id = id; self.project = project; self.state = state; self.since = since; self.kind = kind
        }
        public var isJob: Bool { kind == "job" }
    }
    public var sessions: [Item]
    public var doneToday: Int
    /// The Gremlet on duty (species id), drawn in the Dynamic Island.
    public var lead: String

    public init(sessions: [Item], doneToday: Int, lead: String) {
        self.sessions = Array(sessions.prefix(4)); self.doneToday = doneToday; self.lead = lead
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
