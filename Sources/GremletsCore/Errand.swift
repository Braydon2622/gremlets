import Foundation

// MARK: - Jobs you hand out from the hub. Each one is written down the moment it's given and followed until its answer
// is back, so closing the app, a crash or a held message never loses it. Nothing here touches the disk or the screen
// (AgentsModel.swift does), so all of it can be tested.

public struct Errand: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case sending, working, asks, stuck, done }
    public var id: String
    /// A few words, for its card.
    public var title: String
    /// All of what was handed over.
    public var text: String
    /// Who has it: an AgentChat's id.
    public var chat: String
    /// What they were called then, in case they're gone later.
    public var name: String
    public var project: String
    public var at: Double
    public var state = State.sending
    /// When it was typed into their chat, or when you last answered them: their answer comes after this.
    public var begun: Double
    public var ended: Double?
    /// Their answer, or their question.
    public var result: String?
    /// Why it's stuck.
    public var why: String?
    /// How often it was started again by itself.
    public var tries = 0
    /// You've seen how it ended.
    public var seen = false
    /// The latest words its chat got for it (your answer, or "carry on"), if they aren't `text`: its answer comes after them.
    public var asked: String?
    /// Claude's limit is reached; it goes on by itself then.
    public var pausedUntil: Double?
    /// It stopped moving in the middle, and this is when it last moved.
    public var hung: Double?

    public init(id: String = UUID().uuidString, title: String? = nil, text: String, chat: String, name: String, project: String, at: Double) {
        self.id = id; self.text = text; self.chat = chat; self.name = name; self.project = project; self.at = at; begun = at
        self.title = title.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : DeskTranscript.clip($0, 70) } ?? Self.short(text)
    }

    /// By itself, at most this often.
    public static let mostTries = 2
    /// A chat that went quiet without a word for this long has stopped.
    public static let quietFor = 600.0
    /// Busy without a sign of life: worth a mention after the first, stopped after the second. A long build or a helper
    /// that's out gets more time. (Only while the Mac was awake to see it.)
    public static func patience(tool: Bool) -> (mention: Double, stop: Double) { tool ? (1800, 7200) : (600, 1800) }
    public var isOpen: Bool { state != .done }

    /// The first thing it says, in a few words.
    public static func short(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        var end = line.endIndex
        for m in [". ", "! ", "? ", ": ", "; "] { if let r = line.range(of: m), r.lowerBound < end, line.distance(from: line.startIndex, to: r.lowerBound) > 8 { end = m == "? " ? line.index(after: r.lowerBound) : r.lowerBound } }
        let s = line[..<end].trimmingCharacters(in: .whitespaces)
        guard s.count > 62 else { return s }
        // Whole words only.
        let cut = s.prefix(60)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    public mutating func working(_ now: Double) {
        if state != .working { state = .working; begun = now }
        why = nil; ended = nil; result = nil; seen = false; pausedUntil = nil; hung = nil
    }
    /// They're finished, or ask you something.
    public mutating func answered(_ t: String, asks: Bool, now: Double) {
        state = asks ? .asks : .done; result = t; ended = now; why = nil; seen = false; pausedUntil = nil; hung = nil
    }
    public mutating func stop(_ why: String, now: Double) { state = .stuck; self.why = why; ended = now; seen = false }

    /// How things look for a job in one of your Claude chats.
    public struct Sight: Equatable, Sendable {
        /// Your words haven't reached the chat yet, and why, if they're held up.
        public var pending: Bool, held: String?
        /// nil: the chat isn't on the list (yet).
        public var state: AgentChat.State?
        /// It's stopped at an approval.
        public var approval: Bool
        public var lastActive: Double
        /// How long nothing has moved while it's busy, and whether it's waiting for a command or a helper.
        public var still: Double, tool: Bool
        public init(pending: Bool, held: String? = nil, state: AgentChat.State?, approval: Bool = false, lastActive: Double, still: Double = 0, tool: Bool = false) { self.pending = pending; self.held = held; self.state = state; self.approval = approval; self.lastActive = lastActive; self.still = still; self.tool = tool }
    }
    /// Follows it one step. True when the chat has gone quiet, so its answer should be there to read.
    public mutating func follow(_ s: Sight, now: Double) -> Bool {
        guard isOpen else { return false }
        if s.pending {
            if let h = s.held { if state != .stuck || why != h { stop(h, now: now) } } else if state != .sending { state = .sending; why = nil }
            return false
        }
        if state == .sending { let since = begun; working(now); begun = since }
        guard let st = s.state else {
            if state == .working, now - begun > Self.quietFor { stop("That chat isn't there any more.", now: now) }
            return false
        }
        if s.approval { if state != .working { working(now) }; return false }
        if st == .working {
            if state == .working {
                if s.still >= Self.patience(tool: s.tool).stop { hang(s.still, at: s.lastActive, now: now) }
            } else if hung.map({ s.lastActive > $0 + 1 }) ?? true {
                // Moving again by itself: still the same job. (Otherwise you answered it in Claude.)
                let since = begun, same = hung != nil
                working(now); if same { begun = since }
            }
            return false
        }
        // It asked or stopped, and something has happened there since: there may be more to read.
        if state != .working { return s.lastActive > (ended ?? begun) + 2 }
        return s.lastActive > begun - 2 || now - begun > Self.quietFor
    }
    public mutating func hang(_ still: Double, at: Double, now: Double) { stop("Nothing has moved for \(Self.span(still)). It may be hanging.", now: now); hung = at }
    static func span(_ s: Double) -> String { s < 5400 ? "\(Int(s / 60)) minutes" : "\(Int((s / 3600).rounded())) hours" }

    /// What the chat's own record says, now that it's quiet. `next`: what you said there after it asked or stopped.
    public mutating func read(_ r: ChatDelivery.Reading, next: DeskTranscript.Entry? = nil, lastActive: Double, now: Double) {
        guard isOpen else { return }
        if state != .working {
            // A question stays yours until you've said something.
            if let n = next, let at = n.at { working(at); asked = n.text; return }
            guard state == .stuck, case .answer = r else { return }
        }
        switch r {
        case .answer(let t): answered(t, asks: DeskText.question(t) != nil, now: now)
        case .trouble(let kind, let t): if now - lastActive > 5 { stop(Self.trouble(kind, t), now: now) }
        // (A moment's grace: the next step may be about to start.)
        case .partway: if now - lastActive > 60 { stop("It stopped in the middle, before it was finished.", now: now) }
        case .nothing: quiet(lastActive: lastActive, now: now)
        }
    }
    public static func trouble(_ kind: String, _ text: String) -> String {
        switch kind {
        case "rate_limit": return "Claude's limit is reached. " + DeskText.clip(text, 160)
        case "authentication_failed": return "Claude isn't signed in there. Open the chat and sign in."
        default: return "Claude had trouble: " + DeskText.clip(text, 160)
        }
    }
    public static func isLimit(_ text: String) -> Bool { let t = text.lowercased(); return ["hit your limit", "limit reached", "usage limit", "limit is reached", "rate limit"].contains { t.contains($0) } }
    /// It waits for the limit to be over instead of trying: that costs none of its tries.
    public mutating func pause(until: Double?, _ why: String, now: Double) {
        stop(why, now: now)
        if let u = until, u > now, u - now < 6 * 3600 { pausedUntil = u }
    }
    public func mayResume(_ now: Double) -> Bool { state == .stuck && pausedUntil.map { now > $0 + 60 && now - at < 86400 } ?? false }
    /// How long before it's started again after breaking off.
    public var restartAfter: Double { tries == 0 ? 6 : 30 }

    /// The chat is quiet and there's no answer to read.
    public mutating func quiet(lastActive: Double, now: Double) {
        if state == .working, now - max(begun, lastActive) > Self.quietFor { stop("It stopped without an answer.", now: now) }
    }

    /// Whether it may be started again by itself. Old ones wait for you.
    public func mayRestart(_ now: Double) -> Bool { isOpen && state != .asks && tries < Self.mostTries && now - at < 86400 }
    /// What somebody hears who was cut off.
    public var carryOn: String { "You were cut off in the middle of this. Look at what's already done, then carry on from there and finish it: \(text)" }

    /// Keeps the list short: the open ones, and what was finished in the last two weeks.
    public static func kept(_ l: [Errand], now: Double) -> [Errand] { let done = Set(l.filter { !$0.isOpen && now - ($0.ended ?? $0.at) < 14 * 86400 }.suffix(300).map(\.id)); return l.filter { $0.isOpen || done.contains($0.id) } }
}

/// How long somebody busy hasn't moved. Counted from look to look, so the hours a Mac sleeps don't add up.
public struct Stillness: Equatable, Sendable {
    var mark = 0.0, looked = 0.0
    public private(set) var still = 0.0
    public init() {}
    /// `mark`: anything that changes when it moves.
    public mutating func look(_ m: Double, busy: Bool, now: Double) {
        if !busy || m != mark { still = 0 } else { still += min(max(0, now - looked), 60) }
        mark = m; looked = now
    }
}

/// One card on the hub: a job you handed out, or a chat that's up to something by itself.
public struct HubCard: Equatable, Identifiable, Sendable {
    public enum Kind: Int, Sendable { case waiting, stuck, working, sending, finished }
    public var id: String
    public var kind: Kind
    public var title: String
    public var who: String
    public var project: String
    /// What they ask, what they're doing, or what came out of it.
    public var line: String?
    public var chat: String
    public var errand: String?
    public var at: Double
    /// Busy, but nothing has moved for this many seconds.
    public var quiet: Double? = nil

    /// Where a job is: handed over, being worked on, answered.
    public var step: Int { switch kind { case .sending: return 1; case .working, .waiting, .stuck: return 2; case .finished: return 3 } }
    public var status: String {
        switch kind { case .waiting: return "Waits for you"; case .stuck: return "Stopped"; case .working: return "Working"; case .sending: return "On its way"; case .finished: return "Finished" }
    }
}

public enum Hub {
    /// Everything that's moving, each thing once: what waits for you first, then what's being worked on, then what's done.
    public static func cards(_ chats: [AgentChat], _ errands: [Errand], main: String?, still: [String: Double] = [:], now: Double) -> [HubCard] {
        let by = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [HubCard] = [], covered = Set<String>()
        for e in errands.reversed() where e.isOpen || !e.seen && now - (e.ended ?? e.at) < 3 * 86400 {
            let c = by[e.chat]
            // Only the latest finished one of a chat; and not while that chat is on to something else.
            if !e.isOpen, covered.contains(e.chat) { continue }
            covered.insert(e.chat)
            let kind: HubCard.Kind, line: String?
            switch e.state {
            // You talked to it directly, and it's going again.
            case .stuck where e.chat.hasPrefix("mate-") && c?.state == .working && e.hung == nil, .asks where e.chat.hasPrefix("mate-") && c?.state == .working: kind = .working; line = c?.note
            case .stuck: kind = .stuck; line = e.why
            case .sending: kind = .sending; line = nil
            case .asks: kind = .waiting; line = e.result.map(DeskText.lastQuestion) ?? c?.note
            case .done: kind = .finished; line = e.result
            case .working:
                // Not the question you've just answered.
                kind = c?.state == .needsYou ? .waiting : .working; line = kind == .working && DeskText.question(c?.note ?? "") != nil ? nil : c?.note
            }
            out.append(HubCard(id: e.id, kind: kind, title: e.title, who: c?.title ?? e.name, project: c?.project ?? e.project, line: line, chat: e.chat, errand: e.id, at: e.ended ?? e.begun))
        }
        for c in chats where c.id != main && !c.archived && !covered.contains(c.id) && c.state != .idle {
            out.append(HubCard(id: c.id, kind: c.state == .needsYou ? .waiting : c.state == .working ? .working : .finished, title: c.title, who: c.source.label ?? "Claude", project: c.project, line: c.note, chat: c.id, errand: nil, at: c.lastActive))
        }
        for i in out.indices where out[i].kind == .working { if let s = still[out[i].chat], s >= Errand.patience(tool: false).mention { out[i].quiet = s } }
        return out.sorted { ($0.kind.rawValue, -$0.at, $0.id) < ($1.kind.rawValue, -$1.at, $1.id) }
    }

    /// "2 working, 1 waits for you"
    public static func headline(_ l: [HubCard]) -> String {
        let busy = l.filter { $0.kind == .working || $0.kind == .sending }.count, wait = l.filter { $0.kind == .waiting || $0.kind == .stuck }.count
        switch (busy, wait) {
        case (0, 0): return "All quiet. What's next?"
        case (0, _): return wait == 1 ? "1 waits for you" : "\(wait) wait for you"
        case (_, 0): return "\(busy) working, nothing waits for you"
        default: return "\(busy) working, \(wait) \(wait == 1 ? "waits" : "wait") for you"
        }
    }

    /// A question a plain Yes or No answers. When in doubt it isn't, and you write the answer.
    public static func yesNo(_ line: String?) -> Bool {
        guard let l = line?.lowercased() else { return false }
        if l.contains("reply yes") || l.contains("yes or no") || l.contains("yes or a no") { return true }
        guard l.filter({ $0 == "?" }).count == 1, let end = l.firstIndex(of: "?") else { return false }
        let q = (l[..<end].split(whereSeparator: { ".!\n:".contains($0) }).last.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
        guard !q.contains(" or "), !q.contains("which") else { return false }
        return ["want me to", "should i", "shall i", "may i", "can i", "do you want", "is it ok", "is that ok", "would you like", "ok to", "okay to", "ready for me to"].contains { q.hasPrefix($0 + " ") || q.contains(", " + $0 + " ") }
    }

    /// The same name, however it was written: titles come back without their colon, or with other quotes.
    public static func sameName(_ a: String, _ b: String) -> Bool {
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let x = plain(a); return x.isEmpty ? a == b : x == plain(b)
    }
    /// The one chat a project's name can only mean: the only one in the Claude app that was used in the last week.
    public static func only(_ project: String, in chats: [AgentChat], now: Double) -> AgentChat? {
        let l = chats.filter { $0.source == .app && !$0.archived && !$0.gone && now - $0.lastActive < 7 * 86400 && $0.project.lowercased() == project.trimmingCharacters(in: .whitespaces).lowercased() }
        return l.count == 1 ? l[0] : nil
    }
}
