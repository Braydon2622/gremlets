import Foundation

// MARK: - Every AI conversation on this Mac in one list: who's working, who needs you, what's done and what's asleep,
// sorted by project. The Agents window (AgentsWindow.swift) shows it; AgentFeed.swift reads the files. Nothing here
// touches the disk, so all of it can be tested.

/// A sub-agent: someone a chat sent out to do one piece of its work.
public struct SubAgent: Equatable, Identifiable, Sendable {
    public var id: String
    public var what: String
    public var back = false
    public init(id: String, what: String, back: Bool = false) { self.id = id; self.what = what; self.back = back }

    /// Claude's own note about one (agent-….meta.json beside the conversation).
    public static func parse(_ data: Data, id: String) -> SubAgent? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return SubAgent(id: id, what: AgentChat.tidy(j["description"] as? String) ?? j["agentType"] as? String ?? "Helping", back: j["finished"] as? Bool ?? false)
    }
}

/// One conversation with an AI.
public struct AgentChat: Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable { case app, terminal, codex, here
        /// Where it lives, if it isn't the Claude app.
        public var label: String? { switch self { case .app: return nil; case .terminal: return "Terminal"; case .codex: return "Codex"; case .here: return "Your team" } }
    }
    public enum State: Int, Codable, Sendable, CaseIterable {
        case needsYou, working, done, idle
        public var title: String {
            switch self { case .needsYou: return "Needs you"; case .working: return "Working"; case .done: return "Finished"; case .idle: return "Resting" }
        }
    }

    /// The Claude app's id for it, or the conversation's own id.
    public var id: String
    /// The conversation's own id: its file's name, and what `claude --resume` takes.
    public var conversation: String
    public var source: Source
    public var title: String
    public var folder: String
    public var state: State
    /// Why it needs you, or how its last turn went.
    public var note: String?
    public var lastActive: Double
    /// Its process is open now.
    public var live = false
    public var turns: Int?
    public var model: String?
    /// Archived in the Claude app.
    public var archived = false
    public var starred = false
    public var branch: String?
    public var pullRequest: String?
    /// Claude has cleaned the conversation up; only the copy kept here is left.
    public var gone = false
    /// Who it has sent out for the work it's doing now.
    public var subs: [SubAgent] = []

    public init(id: String, conversation: String, source: Source, title: String, folder: String, state: State = .idle, note: String? = nil, lastActive: Double) {
        self.id = id; self.conversation = conversation; self.source = source; self.title = title; self.folder = folder
        self.state = state; self.note = note; self.lastActive = lastActive
    }

    /// The folder's project. Copies of a project (git worktrees) count as the project itself; the Claude app's
    /// throwaway folders are "Loose chats".
    public var project: String { AgentProject.name(folder) }
    public var projectFolder: String? { AgentProject.root(folder) }
}

public enum AgentProject {
    public static let loose = "Loose chats"

    /// The project's own folder, or nil for a chat that isn't about one.
    public static func root(_ folder: String, home: String = NSHomeDirectory()) -> String? {
        var f = folder
        while f.count > 1, f.hasSuffix("/") { f.removeLast() }
        if f.isEmpty || f == "/" || f == home || f.contains("/scratch-workspaces/") || f.hasSuffix(Team.leadFolder) { return nil }
        for mark in ["/.claude/worktrees/", "/.worktrees/"] {
            if let r = f.range(of: mark) { f = String(f[..<r.lowerBound]) }
        }
        return f
    }
    public static func name(_ folder: String, home: String = NSHomeDirectory()) -> String {
        root(folder, home: home).map { ($0 as NSString).lastPathComponent } ?? loose
    }
    /// Which copy of the project it works in, if it isn't the project folder itself.
    public static func copy(_ folder: String) -> String? {
        for mark in ["/.claude/worktrees/", "/.worktrees/"] {
            if let r = folder.range(of: mark) { return folder[r.upperBound...].split(separator: "/").first.map(String.init) }
        }
        return nil
    }
}

// MARK: Reading what Claude and Codex keep

/// A running Claude, from its own little file in ~/.claude/sessions.
public struct AgentProcess: Equatable, Sendable {
    public var pid: Int32
    public var conversation: String
    public var host: String?
    public var folder: String
    public var busy: Bool
    /// It has stopped at a permission prompt or a question.
    public var waiting: Bool
    public var name: String?
    public var updated: Double

    public static func parse(_ data: Data) -> AgentProcess? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (j["pid"] as? NSNumber)?.int32Value, let s = j["sessionId"] as? String else { return nil }
        let status = (j["status"] as? String ?? "").lowercased()
        let at = ((j["statusUpdatedAt"] ?? j["updatedAt"] ?? j["startedAt"]) as? NSNumber)?.doubleValue ?? 0
        return AgentProcess(pid: pid, conversation: s, host: j["hostSessionId"] as? String, folder: j["cwd"] as? String ?? "", busy: status == "busy",
                            waiting: status == "waiting" || !((j["waitingFor"] as? String) ?? "").isEmpty, name: j["name"] as? String, updated: at / 1000)
    }
}

extension AgentChat {
    /// The Claude app's record of a conversation.
    public static func fromApp(_ data: Data) -> (chat: AgentChat, turnEnded: Double, focused: Double, asks: Bool)? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = j["sessionId"] as? String else { return nil }
        func t(_ k: String) -> Double { ((j[k] as? NSNumber)?.doubleValue ?? 0) / 1000 }
        let sum = j["postTurnSummary"] as? [String: Any] ?? [:]
        let need = tidy(sum["needs_action"] as? String), detail = tidy(sum["status_detail"] as? String)
        var c = AgentChat(id: id, conversation: j["cliSessionId"] as? String ?? id, source: .app,
                          title: tidy(j["title"] as? String) ?? "Untitled chat",
                          folder: (j["originCwd"] ?? j["cwd"]) as? String ?? "", note: need ?? detail,
                          lastActive: max(t("lastActivityAt"), t("createdAt")))
        if let cwd = j["cwd"] as? String, AgentProject.copy(cwd) != nil { c.folder = cwd }
        c.archived = j["isArchived"] as? Bool ?? false
        c.starred = j["isStarred"] as? Bool ?? false
        c.turns = (j["completedTurns"] as? NSNumber)?.intValue
        c.model = j["model"] as? String
        return (c, t("lastTurnEdgeAt"), t("lastFocusedAt"), need != nil || sum["status_category"] as? String == "blocked")
    }

    /// A line of Codex's list of conversations.
    public static func fromCodex(_ line: String) -> AgentChat? {
        guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let id = j["id"] as? String else { return nil }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        let raw = j["updated_at"] as? String ?? ""
        // Codex writes 5 or 6 decimals; the formatter wants 3.
        let short = raw.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let at = (iso.date(from: raw) ?? plain.date(from: short))?.timeIntervalSince1970 ?? 0
        return AgentChat(id: "codex-" + id, conversation: id, source: .codex, title: tidy(j["thread_name"] as? String) ?? "Codex chat", folder: "", lastActive: at)
    }

    static func tidy(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? nil : t
    }
}

/// What a conversation file says about itself, for the ones the Claude app doesn't list (Claude in a terminal).
public struct AgentFileFacts: Codable, Equatable, Sendable {
    public var title: String?
    public var firstWords: String?
    public var folder: String?
    public var branch: String?
    public var model: String?
    public var pullRequest: String?
    public var turns = 0
    /// Started by a script, not by you.
    public var automated = false
    /// It ran inside the Claude app.
    public var inApp = false
    /// The last thing said, and by whom.
    public var last: AgentTranscript.Said?
    public init() {}
}

/// Reads new lines of a Claude conversation file: the words (for search and peeking) and its facts.
public enum AgentTranscript {
    /// One file of Claude's for a conversation.
    public struct Log: Equatable, Sendable {
        public var id: String, path: String, size: UInt64, changed: Double
        public init(id: String, path: String, size: UInt64, changed: Double) { self.id = id; self.path = path; self.size = size; self.changed = changed }
    }
    /// The new file says the same as the old one up to `at`. (The old one may be gone: then the folder was only renamed.)
    public static func goesOn(_ old: String, _ new: String, at: UInt64) -> Bool {
        guard at > 0, let a = FileHandle(forReadingAtPath: old) else { return true }
        defer { try? a.close() }
        guard let b = FileHandle(forReadingAtPath: new) else { return false }
        defer { try? b.close() }
        let n = min(at, 65_536)
        guard (try? a.seek(toOffset: at - n)) != nil, (try? b.seek(toOffset: at - n)) != nil, let x = try? a.read(upToCount: Int(n)), let y = try? b.read(upToCount: Int(n)) else { return false }
        return x == y
    }
    /// The one that counts for each conversation. When a project's folder moves, Claude goes on in a copy beside the new
    /// place and leaves the old one behind: only the newest is the conversation as it is now.
    public static func current(_ l: [Log]) -> [Log] {
        var best: [String: Log] = [:]
        for x in l { if let b = best[x.id], (b.changed, b.size, b.path) >= (x.changed, x.size, x.path) { continue }; best[x.id] = x }
        return l.filter { best[$0.id] == $0 }
    }
    public struct Said: Codable, Equatable, Sendable {
        public var you: Bool
        public var text: String
        public var at: Double?
        public init(you: Bool, text: String, at: Double? = nil) { self.you = you; self.text = text; self.at = at }
    }
    /// The end of a conversation file: its last step was asking for a command, and the command isn't back yet.
    public static func midTool(_ tail: Data) -> Bool {
        var open = Set<String>()
        for l in tail.split(separator: 10) {
            guard let o = try? JSONSerialization.jsonObject(with: l) as? [String: Any], o["isSidechain"] as? Bool != true, let c = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            for b in c {
                if b["type"] as? String == "tool_use", let i = b["id"] as? String { open.insert(i) }
                if b["type"] as? String == "tool_result", let i = b["tool_use_id"] as? String { open.remove(i) }
            }
        }
        return !open.isEmpty
    }
    private static let marks = ["\"type\":\"user\"", "\"type\":\"assistant\"", "\"type\":\"custom-title\"", "\"type\":\"pr-link\""].map { Array($0.utf8) }
    private static let textMark = Array("\"type\":\"text\"".utf8), resultMark = Array("\"tool_result\"".utf8)

    private static func has(_ mark: [UInt8], _ p: UnsafeRawPointer, _ n: Int) -> Bool { n >= mark.count && memmem(p, n, mark, mark.count) != nil }

    /// Most lines are tool results and bookkeeping, some of them megabytes. Their type is near the start or the end,
    /// so a look at both ends says whether a line is worth parsing.
    private static func wanted(_ p: UnsafeRawPointer, _ n: Int) -> Bool {
        let head = min(n, 3000), tail = min(n, 2000)
        guard n < 4_000_000, let m = marks.firstIndex(where: { has($0, p, head) || has($0, p + (n - tail), tail) }) else { return false }
        if m == 0 { return !has(resultMark, p, head) }
        return m != 1 || has(textMark, p, head)
    }

    /// `chunk` holds whole lines.
    public static func read(_ chunk: Data, into facts: inout AgentFileFacts) -> [Said] {
        var lines: [Data] = []
        chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard var p = raw.baseAddress else { return }
            let end = p + raw.count
            while p < end {
                let stop = memchr(p, 10, end - p).map { UnsafeRawPointer($0) } ?? end
                if stop > p, wanted(p, stop - p) { lines.append(Data(bytes: p, count: stop - p)) }
                p = stop + 1
            }
        }
        var out: [Said] = []
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for line in lines {
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            switch o["type"] as? String {
            case "custom-title": facts.title = AgentChat.tidy(o["customTitle"] as? String) ?? facts.title
            case "pr-link": facts.pullRequest = o["prUrl"] as? String ?? facts.pullRequest
            case "user", "assistant":
                guard o["isMeta"] as? Bool != true, o["isCompactSummary"] as? Bool != true, o["isSidechain"] as? Bool != true, let msg = o["message"] as? [String: Any] else { continue }
                let you = o["type"] as? String == "user"
                if let c = o["cwd"] as? String, !c.isEmpty { facts.folder = c }
                if let b = o["gitBranch"] as? String, !b.isEmpty, b != "HEAD" { facts.branch = b }
                if let e = o["entrypoint"] as? String { facts.automated = e.hasPrefix("sdk"); facts.inApp = e == "claude-desktop" }
                if !you, let md = msg["model"] as? String, !md.hasPrefix("<") { facts.model = md }
                let at = (o["timestamp"] as? String).flatMap { iso.date(from: $0)?.timeIntervalSince1970 }
                var texts: [String] = []
                if let s = msg["content"] as? String { texts = [s] }
                else { texts = (msg["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String } }
                for t in texts {
                    guard let clean = you ? DeskTranscript.userText(t) : AgentChat.tidy(t).map({ _ in t.trimmingCharacters(in: .whitespacesAndNewlines) }) else { continue }
                    if you { facts.turns += 1; if facts.firstWords == nil { facts.firstWords = AgentChat.tidy(clean).map { DeskTranscript.clip($0, 80) } } }
                    out.append(Said(you: you, text: DeskTranscript.clip(clean, 6000), at: at))
                }
            default: continue
            }
        }
        if let l = out.last { facts.last = Said(you: l.you, text: DeskTranscript.clip(l.text, 400), at: l.at) }
        return out
    }
}

// MARK: Putting it together

/// What you decided about your conversations. Only Gremlets knows these: the chats themselves aren't touched.
public struct AgentBook: Codable, Equatable, Sendable {
    /// Something to do, on the plan: now, next or later.
    public struct Plan: Codable, Equatable, Identifiable, Sendable {
        public enum Lane: Int, Codable, CaseIterable, Sendable {
            case now, next, later, done
            public var title: String { switch self { case .now: return "Now"; case .next: return "Next"; case .later: return "Later"; case .done: return "Done" } }
        }
        public var id: String
        public var text: String
        public var lane: Lane
        /// The project folder it's about.
        public var folder: String?
        /// The conversation working on it.
        public var chat: String?
        public var at: Double
        public init(id: String, text: String, lane: Lane, folder: String? = nil, chat: String? = nil, at: Double) {
            self.id = id; self.text = text; self.lane = lane; self.folder = folder; self.chat = chat; self.at = at
        }
    }

    public var pinned: [String] = []
    public var tidied: Set<String> = []
    /// When you last looked at a chat (or marked it handled) here.
    public var seen: [String: Double] = [:]
    /// Which Gremlet looks after which chat (species ids).
    public var keepers: [String: String] = [:]
    public var plans: [Plan] = []
    public init() {}

    private enum CodingKeys: String, CodingKey { case pinned, tidied, seen, keepers, plans }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        pinned = try c.decodeIfPresent([String].self, forKey: .pinned) ?? []
        tidied = try c.decodeIfPresent(Set<String>.self, forKey: .tidied) ?? []
        seen = try c.decodeIfPresent([String: Double].self, forKey: .seen) ?? [:]
        keepers = try c.decodeIfPresent([String: String].self, forKey: .keepers) ?? [:]
        plans = try c.decodeIfPresent(SavedList<Plan>.self, forKey: .plans)?.items ?? []
    }

    public mutating func togglePin(_ id: String) { if let i = pinned.firstIndex(of: id) { pinned.remove(at: i) } else { pinned.append(id) } }

    /// Moves a plan a lane along (or back).
    public mutating func shift(_ id: String, by n: Int) {
        guard let i = plans.firstIndex(where: { $0.id == id }), let l = Plan.Lane(rawValue: plans[i].lane.rawValue + n) else { return }
        plans[i].lane = l
    }

    /// Every chat gets its own Gremlet and keeps it. `busy`: the one already beside it on the desktop.
    /// The chats come in the order they're shown, so the ones you see first never share a Gremlet.
    public mutating func assign(_ chats: [AgentChat], from cast: [String], beside busy: [String: String] = [:], always: Set<String> = []) {
        guard !cast.isEmpty else { return }
        var used = Set<String>(), next: [String: String] = [:]
        // A teammate is always the same Gremlet.
        for c in chats where always.contains(c.id) { if let k = keepers[c.id], cast.contains(k), used.insert(k).inserted { next[c.id] = k } }
        for c in chats where next[c.id] == nil { if let k = busy[c.id], cast.contains(k), used.insert(k).inserted { next[c.id] = k } }
        for c in chats where next[c.id] == nil { if let k = keepers[c.id], cast.contains(k), used.insert(k).inserted { next[c.id] = k } }
        for c in chats where next[c.id] == nil {
            let start = Int(c.id.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) } % UInt64(cast.count))
            let order = (0..<cast.count).map { cast[(start + $0) % cast.count] }
            let k = order.first { !used.contains($0) } ?? order[0]
            used.insert(k); next[c.id] = k
        }
        keepers.merge(next) { $1 }
    }
}

public enum AgentBoard {
    /// Something waiting on you stops nagging after this long: it's still there, resting, with its reason.
    public static let needsFor: Double = 7 * 86400

    /// The state of a chat from what's known about it.
    public static func state(busy: Bool, waiting: Bool, asks: Bool, turnEnded: Double, focused: Double, seen: Double, now: Double) -> AgentChat.State {
        if waiting { return .needsYou }
        if busy { return .working }
        let recent = now - turnEnded < needsFor && turnEnded > 0
        if asks, recent, seen < turnEnded { return .needsYou }
        if recent, max(focused, seen) < turnEnded { return .done }
        return .idle
    }

    public enum Filter: Hashable, Sendable {
        case all, state(AgentChat.State), pinned, tidied, project(String)
    }

    /// The chats a filter and a search leave, most urgent first and then newest. `hits`: chats whose words match.
    public static func list(_ chats: [AgentChat], book: AgentBook, filter: Filter, search: String = "", hits: Set<String> = []) -> [AgentChat] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace)
        return chats.filter { c in
            let away = c.archived || book.tidied.contains(c.id)
            switch filter {
            // A search looks everywhere, tidied away or not.
            case .all: if away && words.isEmpty { return false }
            case .state(let s): if away || c.state != s { return false }
            case .pinned: if !book.pinned.contains(c.id) && !c.starred { return false }
            case .tidied: if !away { return false }
            case .project(let p): if away || c.project != p { return false }
            }
            guard !words.isEmpty else { return true }
            let hay = [c.title, c.project, c.note ?? "", c.branch ?? "", c.source == .codex ? "codex" : "claude", c.source.label ?? ""].joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) } || hits.contains(c.id)
        }.sorted { a, b in
            if a.state != b.state { return a.state.rawValue < b.state.rawValue }
            let pa = book.pinned.contains(a.id), pb = book.pinned.contains(b.id)
            if pa != pb { return pa }
            return a.lastActive != b.lastActive ? a.lastActive > b.lastActive : a.id < b.id
        }
    }

    public struct Project: Equatable, Sendable {
        public var name: String
        public var folder: String?
        public var count: Int
        public var needs: Int
        public var latest: Double
    }

    /// Projects with how many chats they have and how many need you, busiest first; loose chats last.
    public static func projects(_ chats: [AgentChat], book: AgentBook) -> [Project] {
        let open = chats.filter { !$0.archived && !book.tidied.contains($0.id) }
        var out: [Project] = []
        for (name, l) in Dictionary(grouping: open, by: { $0.project }) {
            let needs = l.filter { $0.state == .needsYou }.count
            out.append(Project(name: name, folder: l.compactMap { $0.projectFolder }.first, count: l.count, needs: needs, latest: l.map { $0.lastActive }.max() ?? 0))
        }
        return out.sorted { a, b in
            let la = a.name == AgentProject.loose, lb = b.name == AgentProject.loose
            if la != lb { return lb }
            return a.latest != b.latest ? a.latest > b.latest : a.name < b.name
        }
    }

    /// A project with everybody in it: who leads it, and its other chats.
    public struct Group: Equatable, Identifiable, Sendable {
        public var name: String
        public var folder: String?
        public var lead: AgentChat?
        public var chats: [AgentChat]
        public var id: String { name }
        public var everyone: [AgentChat] { (lead.map { [$0] } ?? []) + chats }
        /// Anyone in it who isn't resting.
        public var up: Int { everyone.filter { $0.state != .idle }.count }
    }
    /// Every chat, by project: whoever needs you first, then who's working, then the latest. Loose chats come last
    /// unless something is going on there. `leads`: the chats of the teammates who look after a project; `main`: the
    /// chat you hand everything to, which belongs to no project.
    public static func groups(_ chats: [AgentChat], book: AgentBook, leads: Set<String>, main: String?) -> [Group] {
        let l = list(chats.filter { $0.id != main }, book: book, filter: .all)
        let out = Dictionary(grouping: l, by: \.project).map { name, l -> Group in
            let lead = l.first { leads.contains($0.id) }
            return Group(name: name, folder: l.compactMap(\.projectFolder).first, lead: lead, chats: l.filter { $0.id != lead?.id })
        }
        func rank(_ g: Group) -> (Int, Int, Double) {
            let s = g.everyone.map(\.state.rawValue).min() ?? 3
            return (s, s == AgentChat.State.idle.rawValue && g.name == AgentProject.loose ? 1 : 0, -(g.everyone.map(\.lastActive).max() ?? 0))
        }
        return out.sorted { a, b in let x = rank(a), y = rank(b); return x != y ? x < y : a.name < b.name }
    }

    /// The one to look at next: the longest waiting.
    public static func nextWaiting(_ chats: [AgentChat], book: AgentBook, after id: String? = nil) -> AgentChat? {
        let w = list(chats, book: book, filter: .state(.needsYou)).sorted { $0.lastActive < $1.lastActive }
        guard let id, let i = w.firstIndex(where: { $0.id == id }) else { return w.first }
        return w[(i + 1) % w.count]
    }

    /// "now", "5 min", "3 h", "2 d".
    /// For a sentence: "just now", "7 min ago".
    public static func ago(_ at: Double, now: Double) -> String { let a = age(at, now: now); return a == "now" || a.isEmpty ? "just now" : a + " ago" }
    public static func age(_ at: Double, now: Double) -> String {
        let s = max(0, now - at)
        if at <= 0 { return "" }
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        return "\(Int(s / 86400)) d"
    }

    /// A chat's title as a teammate's name: its first few words.
    public static func short(_ title: String) -> String {
        let all = title.split(separator: " ")
        var words: [Substring] = [], n = 0
        for w in all { if !words.isEmpty, n + w.count > 23 { break }; words.append(w); n += w.count + 1 }
        // Cut in the middle of a phrase, it mustn't end in "for the".
        let small: Set = ["a", "an", "the", "for", "of", "to", "in", "on", "at", "and", "or", "with", "from", "by", "my", "that", "is"]
        if words.count < all.count { while words.count > 1, small.contains(words[words.count - 1].lowercased()) { words.removeLast() } }
        return String(words.joined(separator: " ").prefix(28))
    }

    /// `git worktree list --porcelain`: the project itself first, then its copies.
    public static func worktrees(_ s: String) -> [(path: String, head: String, branch: String?)] {
        s.components(separatedBy: "\n\n").compactMap { b in
            var path: String?, head = "", branch: String?
            for l in b.split(separator: "\n") {
                if l.hasPrefix("worktree ") { path = String(l.dropFirst(9)) } else if l.hasPrefix("HEAD ") { head = String(l.dropFirst(5)) } else if l.hasPrefix("branch refs/heads/") { branch = String(l.dropFirst(18)) }
            }
            return path.map { ($0, head, branch) }
        }
    }

    /// The Claudes and Codexes in `ps -axo pid=,ppid=,pcpu=,rss=,comm=`. Memory in MB.
    public static func processes(_ ps: String) -> [(pid: Int32, parent: Int32, cpu: Double, memory: Double)] {
        ps.split(separator: "\n").compactMap { l in
            let f = l.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = Int32(f[0]), let up = Int32(f[1]), let cpu = Double(f[2]), let kb = Double(f[3]) else { return nil }
            let name = f[4].split(separator: "/").last.map(String.init) ?? ""
            guard name == "claude" || name == "codex" || f[4].contains("/claude/versions/") else { return nil }
            return (pid, up, cpu, kb / 1024)
        }
    }
}
