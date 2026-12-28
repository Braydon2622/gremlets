import Foundation

/// The Agents window's front page, for the iPhone: your main chat, whoever is waiting for an answer, and every
/// project with its chats and their sub-agents. The Mac only makes one while the phone is looking (the phone says so
/// with "board" every half minute), seals it with the pairing key and keeps it in its own record (`CloudBox.Slot.board`).
///
/// What the phone sends back, as `PhoneNote` actions: "board" (I'm looking), "main" (`text` for the main chat), "team"
/// (answers question `ask` of agent `session`; `title` is allow, always, deny or choose, `text` your words or the picks
/// from `picks(_:)`), "teamstop" (stops chat `session`), "card" (does `title`, answer, again or dismiss, on card `ask` as long as it still says `session`, its
/// mark; `text` is your answer) and "read" (send chat `session` as a `DeskTranscript`).
public struct BoardNote: Codable, Equatable, Sendable {
    public struct Sub: Codable, Equatable, Sendable {
        public var what: String
        public var back: Bool
        public init(what: String, back: Bool = false) { self.what = what; self.back = back }
    }
    /// Work handed to somebody: who has it, and how it's going (nil once they've been given something newer).
    public struct Given: Codable, Equatable, Sendable {
        public var name: String
        /// The project it's on, when its name doesn't say.
        public var about: String?
        public var face: String?
        public var text: String
        public var state: String?
        public var out: Int?
        public init(name: String, about: String? = nil, face: String? = nil, text: String, state: String? = nil, out: Int? = nil) {
            self.name = name; self.about = about; self.face = face; self.text = text; self.state = state; self.out = out
        }
    }
    public struct Said: Codable, Equatable, Identifiable, Sendable {
        public enum Who: String, Codable, Sendable { case you, agent, note }
        public var id: String
        public var who: Who
        public var text: String
        public var at: Double
        /// An agent's answer, brought back by the main chat.
        public var from: String?
        public var about: String?
        public var face: String?
        public var given: [Given]?
        public init(id: String, who: Who, text: String, at: Double, from: String? = nil, about: String? = nil, face: String? = nil, given: [Given]? = nil) {
            self.id = id; self.who = who; self.text = text; self.at = at; self.from = from; self.about = about; self.face = face; self.given = given
        }
    }
    public struct Ask: Codable, Equatable, Identifiable, Sendable {
        public struct Question: Codable, Equatable, Sendable {
            public var text: String
            public var options: [String]
            public var many: Bool
            public init(text: String, options: [String], many: Bool = false) { self.text = text; self.options = options; self.many = many }
        }
        public var id: String
        /// Which agent's chat it belongs to, as the Mac knows it.
        public var key: String
        public var name: String
        public var about: String?
        public var face: String?
        public var title: String
        public var detail: String?
        public var plan: Bool
        public var always: Bool
        public var questions: [Question]
        /// A small JPEG of the picture it wants to look at.
        public var picture: Data?
        public init(id: String, key: String, name: String, about: String? = nil, face: String? = nil, title: String, detail: String? = nil, plan: Bool = false, always: Bool = false, questions: [Question] = [], picture: Data? = nil) {
            self.picture = picture; self.id = id; self.key = key; self.name = name; self.about = about; self.face = face; self.title = title; self.detail = detail; self.plan = plan; self.always = always; self.questions = questions
        }
    }
    public struct Row: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var name: String
        public var face: String?
        /// needsYou, working, done or idle.
        public var state: String
        public var note: String?
        public var at: Double
        /// Looks after the project.
        public var leads: Bool
        /// Can be told something with "@name", stopped, and read from here.
        public var tell: Bool
        /// Where it lives, if it isn't the Claude app.
        public var place: String?
        public var subs: [Sub]
        public var out: Int { subs.filter { !$0.back }.count }
        public init(id: String, name: String, face: String? = nil, state: String, note: String? = nil, at: Double, leads: Bool = false, tell: Bool = true, place: String? = nil, subs: [Sub] = []) {
            self.id = id; self.name = name; self.face = face; self.state = state; self.note = note; self.at = at; self.leads = leads; self.tell = tell; self.place = place; self.subs = subs
        }
    }
    public struct Group: Codable, Equatable, Identifiable, Sendable {
        public var name: String
        public var tell: Bool
        public var rows: [Row]
        /// Resting chats left out to keep the note small.
        public var more: Int
        public var id: String { name }
        public var up: Int { rows.filter { $0.state != "idle" }.count }
        public init(name: String, tell: Bool, rows: [Row], more: Int = 0) { self.name = name; self.tell = tell; self.rows = rows; self.more = more }
    }

    /// One job on the hub: waiting, stuck, working, sending or finished, in the order they matter.
    public struct Card: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var kind: String
        public var title: String
        public var who: String
        public var project: String
        public var line: String?
        public var face: String?
        public var at: Double
        /// The very question you see (`mark(_:)`). An answer goes nowhere once it's a different one.
        public var mark: String
        public var yesNo: Bool
        /// A Claude chat or an agent: your words can reach it.
        public var canAnswer: Bool
        /// It goes on by itself then (a limit).
        public var until: Double?
        /// What you'd probably say, and your own words it rests on.
        public var hint: String?
        public var because: String?
        public init(id: String, kind: String, title: String, who: String, project: String, line: String? = nil, face: String? = nil, at: Double, yesNo: Bool = false, canAnswer: Bool = true, until: Double? = nil, hint: String? = nil, because: String? = nil) {
            self.id = id; self.kind = kind; self.title = title; self.who = who; self.project = project; self.line = line; self.face = face; self.at = at; self.mark = Self.mark(kind + (line ?? "")); self.yesNo = yesNo; self.canAnswer = canAnswer; self.until = until; self.hint = hint; self.because = because
        }
        /// The same on every device and after every restart, which Swift's own hashes aren't.
        public static func mark(_ s: String) -> String { String(s.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36) }
        public var needsYou: Bool { kind == "waiting" || kind == "stuck" }
    }

    public var type = "board"
    public var at: Double
    /// The main chat's Gremlet.
    public var name: String
    public var face: String?
    public var busy = false
    public var typing: String?
    public var doing: String?
    public var subs: [Sub] = []
    public var said: [Said] = []
    public var asks: [Ask] = []
    /// The hub's cards. Nil from a Mac that doesn't know them yet.
    public var cards: [Card]?
    public var groups: [Group] = []
    /// Answering from the iPhone is switched off on the Mac, so there's nothing here but that.
    public var off: Bool?

    public init(at: Double, name: String, face: String? = nil) { self.at = at; self.name = name; self.face = face }

    public static func decode(_ data: Data) -> BoardNote? {
        guard let n = try? JSONDecoder().decode(BoardNote.self, from: data), n.type == "board" else { return nil }
        return n
    }

    // MARK: Building it

    public static let mostSaid = 60, mostChars = 4000, mostResting = 12, mostBytes = 500_000

    public static func clip(_ s: String, _ n: Int = mostChars) -> String { s.count > n ? String(s.prefix(n)) + "…" : s }

    /// Everything that's up, and the latest of what rests.
    public static func rows(_ all: [Row]) -> (rows: [Row], more: Int) {
        var resting = 0
        let l = all.filter { r in
            guard r.state == "idle", !r.leads else { return true }
            resting += 1
            return resting <= mostResting
        }
        return (l, all.count - l.count)
    }

    /// The same page, whenever it was made. What's being typed is left out of `calmly`, so it can go less often.
    public func same(as o: BoardNote, calmly: Bool = false) -> Bool {
        var a = self, b = o
        a.at = 0; b.at = 0
        if calmly { a.typing = nil; b.typing = nil; a.doing = nil; b.doing = nil }
        return a == b
    }

    /// Small enough for its record: the oldest words go first, then the quietest projects.
    public func fitted(_ most: Int = mostBytes) -> BoardNote {
        var n = self
        while let d = try? JSONEncoder().encode(n), d.count > most {
            if let i = n.asks.lastIndex(where: { $0.picture != nil }) { n.asks[i].picture = nil }
            else if n.said.count > 10 { n.said.removeFirst(max(1, n.said.count / 4)) }
            else if let c = n.cards, c.count > 5 { n.cards = c.filter(\.needsYou).isEmpty ? Array(c.prefix(5)) : c.count > c.filter(\.needsYou).count ? c.filter(\.needsYou) : Array(c.prefix(c.count / 2)) }
            else if n.groups.count > 1 { n.groups.removeLast(max(1, n.groups.count / 4)) }
            else { break }
        }
        return n
    }

    // MARK: What the phone shows

    public var rows: [Row] { groups.flatMap(\.rows) }
    public var needs: Int { max(asks.count + (cards ?? []).filter(\.needsYou).count, rows.filter { $0.state == "needsYou" }.count) }
    public var working: Int { rows.filter { $0.state == "working" }.count }
    public var out: Int { rows.reduce(0) { $0 + $1.out } + subs.filter { !$0.back }.count }

    /// Projects with only the chats that match, by project name, title or what they last said.
    public func found(_ s: String) -> [Group] {
        let w = s.lowercased().split(whereSeparator: \.isWhitespace)
        guard !w.isEmpty else { return groups }
        return groups.compactMap { g in
            let l = g.rows.filter { r in
                let t = "\(g.name) \(r.name) \(r.note ?? "") \(r.subs.map(\.what).joined(separator: " "))".lowercased()
                return w.allSatisfy { t.contains($0) }
            }
            return l.isEmpty ? nil : Group(name: g.name, tell: g.tell, rows: l)
        }
    }

    /// Your picks travel as JSON, by question.
    public static func picks(_ p: [String: String]) -> String { (try? JSONEncoder().encode(p)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
    public static func picks(from s: String?) -> [String: String]? { s.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) } }
}

/// Your words on their way to the Mac, shown until its main chat has them.
public struct BoardSending: Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var at: Double
    public var failed = false
    public init(id: String, text: String, at: Double) { self.id = id; self.text = text; self.at = at }

    /// The ones the Mac hasn't shown yet. Each line of yours there settles one, so the same words twice stay two.
    public static func left(_ l: [BoardSending], in n: BoardNote?) -> [BoardSending] {
        guard let n else { return l }
        var there = n.said.filter { $0.who == .you }
        return l.filter { s in
            // (The two clocks needn't agree to the minute.)
            guard let i = there.firstIndex(where: { $0.at > s.at - 90 && $0.text == BoardNote.clip(s.text) }) else { return true }
            there.remove(at: i)
            return false
        }
    }
}

extension WidgetPairing {
    public func seal(_ n: BoardNote) throws -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try NoteSeal.seal(try e.encode(n), key: key, room: room)
    }
    public func openBoard(_ data: Data?) -> BoardNote? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return BoardNote.decode(plain)
    }
}
