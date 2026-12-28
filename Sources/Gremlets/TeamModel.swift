import AppKit
import AVFoundation
import GremletsCore

/// Your team at work: starts the agents, keeps what's said, and moves rooms, jobs and timers along.
/// (GremletsCore/Team.swift has the rules, TeamView.swift draws it.)
final class TeamModel: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    struct Line: Codable, Equatable, Identifiable {
        enum Who: String, Codable { case you, agent, tool, note }
        var id = UUID().uuidString
        var who: Who
        var text: String
        var at = Date().timeIntervalSince1970
        /// Offers in a reply, until you take or leave them.
        var lesson: String?
        var hands: [Hand]?
        var pictures: [String]?
        struct Hand: Codable, Equatable { var name: String; var text: String }
        /// In the lead's chat: work it gave a teammate, or that teammate's answer (`from` is the teammate).
        var given: [Given]?
        var from: String?
        /// `chat`: a chat outside the team that has it, instead of a teammate.
        struct Given: Codable, Equatable { var mate: String; var text: String; var chat: String?; var title: String? }
    }
    struct Status: Equatable {
        var busy = false
        var typing = ""
        var doing = ""
        var asks: [LiveAsk] = []
        /// Its sub-agents for what it's doing now.
        var subs: [SubAgent] = []
        var out: Int { subs.filter { !$0.back }.count }
        /// It runs on an API key, which costs money on top of your plan.
        var key = false
    }

    @Published private(set) var team = Team()
    @Published private(set) var status: [String: Status] = [:]
    @Published private(set) var lines: [String: [Line]] = [:]
    /// What you're typing to each of them.
    @Published var draft: [String: String] = [:]
    @Published private(set) var reading: String?

    /// Something the board shows has changed.
    var changed: () -> Void = {}
    var say: (String) -> Void = { _ in }
    /// The chat is in front of you right now.
    var looking: (String) -> Bool = { _ in false }
    var handled: (String) -> Void = { _ in }
    /// What the lead reads with your message, whom a name means (someone may join for it), and a task for the list.
    var news: () -> String = { "" }
    var find: (String) -> String? = { _ in nil }
    var task: (String) -> Void = { _ in }
    /// Another chat by its title: it joins the team, or (while it's busy) the words are left for it.
    var reach: (_ title: String, _ text: String) -> String? = { _, _ in nil }
    /// Who is doing something for the lead, and how much it has handed out for this message of yours.
    private var errands = Set<String>(), handedOut = 0
    /// Somebody was given a job (their chat's id, a title, the words), and how it went. AgentsModel keeps the list.
    var gave: (_ chat: String, _ title: String?, _ text: String) -> Void = { _, _, _ in }
    enum End { case answer(asks: Bool), failed, crashed, stopped }
    /// True: it broke off and is started again by itself, so there's nothing to tell you yet.
    var came: (_ mate: String, _ text: String, End) -> Bool = { _, _, _ in false }
    /// Has a job that isn't finished: its answer comes back to the main chat.
    var owes: (_ mate: String) -> Bool = { _ in false }
    /// Who was in the middle of something when Gremlets closed last time.
    private(set) var cutOff: [String] = []
    private var crashed = Set<String>()
    /// You answered the last thing this conversation was waiting for.
    var answered: (String) -> Void = { _ in }

    private var live: [String: LiveAgent] = [:]
    /// What each has said this turn, and words not shown yet.
    private var turn: [String: String] = [:], coming: [String: String] = [:]
    /// Sub-agents that carry on after a turn ends, what was said before the latest turn, and the check that nothing follows.
    private var away: [String: Set<String>] = [:], before: [String: String] = [:], settling: [String: DispatchWorkItem] = [:]
    private var showing = false
    /// Conversations that are just starting, by id, with who has them.
    private var starting: [String: String] = [:]
    /// The job each is doing a step of, and the steps already handed out.
    private var onJob: [String: String] = [:], handed = Set<String>(), stopped = Set<String>()
    private let folder: URL
    private let speaker = AVSpeechSynthesizer()
    private var now: Double { Date().timeIntervalSince1970 }

    init(folder: URL) {
        self.folder = folder.appendingPathComponent("Team")
        super.init()
        speaker.delegate = self
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let d = try? Data(contentsOf: self.folder.appendingPathComponent("team.json")) {
            if let t = try? JSONDecoder().decode(Team.self, from: d) { team = t }
            // Can't be read: set it aside rather than write over it.
            else { try? FileManager.default.moveItem(at: self.folder.appendingPathComponent("team.json"), to: self.folder.appendingPathComponent("team-unreadable-\(Int(now)).json")) }
        }
        for i in team.mates.indices where team.mates[i].busy {
            cutOff.append(team.mates[i].id)
            team.mates[i].busy = false; team.mates[i].asks = true; team.mates[i].last = "Cut off when Gremlets closed. Tell it to carry on."
            add(team.mates[i].id, Line(who: .note, text: Self.cutNote))
        }
        for i in team.jobs.indices where team.jobs[i].state == .working { team.jobs[i].state = .stuck }
        for i in team.rooms.indices { team.rooms[i].queue = [] }
    }

    // MARK: Keeping

    private func write<T: Encodable>(_ v: T, _ name: String) {
        guard let d = try? JSONEncoder().encode(v) else { return }
        let u = folder.appendingPathComponent(name)
        try? d.write(to: u, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }
    func change(_ f: (inout Team) -> Void) {
        var t = team; f(&t)
        guard t != team else { return }
        team = t; write(t, "team.json"); changed()
    }
    /// A teammate's chat, read the first time it's needed.
    func talk(_ id: String) -> [Line] { lines[id] ?? [] }
    func load(_ id: String) {
        guard lines[id] == nil else { return }
        lines[id] = Salvage.file(SavedList<Line>.self, folder.appendingPathComponent(id + ".json"))?.items ?? []
    }
    private func add(_ id: String, _ l: Line) { load(id); lines[id, default: []].append(l); if lines[id]!.count > 600 { lines[id]!.removeFirst(100) }; if l.who != .tool { write(lines[id]!, id + ".json") } }

    // MARK: The board

    var conversations: Set<String> { Set((team.mates + (team.old ?? [])).compactMap(\.conversation) + team.rooms.flatMap { $0.conversations.values }) }
    /// Whose conversation this is.
    func mate(conversation c: String) -> Teammate? { team.mates.first { $0.conversation == c } ?? starting[c].flatMap { team[$0] } }
    /// A room where they're waiting for your answer.
    func askingRoom(_ id: String) -> Room? { team.rooms.first { status[Self.key($0.id, id)]?.asks.isEmpty == false } }
    func job(waitingWith id: String) -> TeamJob? { team.jobs.first { ($0.state == .yourOK || $0.state == .stuck) && $0.owner == id } }
    /// Your teammates as conversations, for the same list as everyone else.
    func chats(seen: [String: Double]) -> [AgentChat] {
        team.mates.map { m in
            let s = status[m.id] ?? Status(), asked = s.asks.first ?? askingRoom(m.id).flatMap { status[Self.key($0.id, m.id)]?.asks.first }
            var c = AgentChat(id: m.chatID, conversation: m.conversation ?? m.chatID, source: .here, title: m.name, folder: m.folder,
                              note: asked.map { $0.questions.first?.text ?? $0.title } ?? (s.busy && !s.doing.isEmpty ? s.doing : m.last), lastActive: m.lastActive)
            c.state = AgentBoard.state(busy: s.busy, waiting: asked != nil || job(waitingWith: m.id) != nil, asks: m.asks, turnEnded: m.conversation == nil ? 0 : m.lastActive, focused: 0, seen: seen[c.id] ?? 0, now: now)
            c.live = s.busy; c.subs = s.subs; c.model = m.model.isEmpty ? nil : m.model
            return c
        }
    }

    // MARK: Talking to one

    static let cutNote = "Cut off when Gremlets closed. Say \"carry on\" and it picks up where it was."
    /// `quietly`: Gremlets says it, not you, so the chat only shows this note.
    func send(_ text: String, to id: String, quietly: String? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let m = team[id] else { return }
        // It's picked up again by itself, so "say carry on" no longer holds.
        if quietly != nil, let l = lines[id]?.last, l.who == .note, l.text == Self.cutNote { lines[id]!.removeLast() }
        add(id, quietly.map { Line(who: .note, text: $0) } ?? Line(who: .you, text: t))
        if m.leads != true, owes(id) { errands.insert(id) }
        if status[id]?.busy == true, !status[id]!.asks.isEmpty { add(id, Line(who: .note, text: "\(m.name) reads this once you've answered what it's asking.")) }
        else if status[id]?.busy == true, status[id]?.doing.isEmpty == false { add(id, Line(who: .note, text: "\(m.name) is in the middle of a step and reads this right after it.")) }
        if m.leads == true { handedOut = 0 }
        let new = UUID().uuidString.lowercased(); starting[new] = id
        guard let a = agent(id, folder: m.workFolder.flatMap { m.conversation != nil && FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? m.folder,
                            arguments: LiveLine.arguments(m, brief: team.brief(m), conversation: m.conversation, talkOnly: m.leads == true, newID: new)) else {
            add(id, Line(who: .note, text: FileManager.default.fileExists(atPath: m.folder) ? "Claude Code wouldn't start." : "Its folder isn't there any more: \(m.folder)")); return
        }
        status[id, default: Status()].busy = true
        change { $0[id]?.busy = true; $0[id]?.lastActive = now; $0[id]?.asks = false }
        a.send(LiveLine.say(m.leads == true ? "\(news())\n\n[The person says:]\n\(t)" : t)); changed()
    }

    /// The lead gives a teammate something to do, at once: you asked for it. What's risky is still asked about there.
    private func give(_ hands: [TeamReply.Hand], by lead: String) -> [Line.Given] {
        var out: [Line.Given] = []
        for h in hands {
            guard handedOut < Team.mostHands else { add(lead, Line(who: .note, text: "That's enough for one message, so \(h.name) wasn't given anything. Say so if you want it.")); break }
            if team.who(h.name) == nil, let c = reach(h.name, h.text) {
                handedOut += 1; gave(c, h.title, h.text)
                out.append(.init(mate: "", text: h.text, chat: c, title: h.title))
                continue
            }
            guard let to = find(h.name), to != lead else { add(lead, Line(who: .note, text: "Nobody is called \(h.name), so this wasn't handed over: \(h.text)")); continue }
            handedOut += 1; pass(h.text, to: to, by: lead, title: h.title); out.append(.init(mate: to, text: h.text, title: h.title))
        }
        return out
    }
    private func pass(_ text: String, to id: String, by lead: String, title: String?) {
        errands.insert(id); gave("mate-" + id, title, text)
        send("From \(team[lead]?.name ?? "the lead"), for the person you both work for: \(text)", to: id)
        if status[id]?.busy != true { errands.remove(id); _ = came(id, talk(id).last?.text ?? "It wouldn't start.", .failed) }
    }
    /// "@Juniper …" to the lead goes straight to Juniper, without a word from the lead.
    func tellLead(_ text: String) {
        guard let lead = team.lead else { return }
        guard let (id, t) = team.addressed(text) else { send(text, to: lead.id); return }
        tell(id, t, wrote: text)
    }
    /// Your words, straight to somebody, kept in the main chat with their answer.
    func tell(_ id: String, _ t: String, wrote: String) {
        guard let lead = team.lead else { return }
        add(lead.id, Line(who: .you, text: wrote))
        errands.insert(id); if !owes(id) { gave("mate-" + id, nil, t) }; send(t, to: id)
        if status[id]?.busy != true { errands.remove(id); _ = came(id, talk(id).last?.text ?? "It wouldn't start.", .failed) }
        add(lead.id, Line(who: .agent, text: "", given: [.init(mate: id, text: t)]))
    }
    /// A real chat's answer, brought back to the main chat that passed your words on.
    func answered(chat: String, _ text: String) {
        guard let lead = team.lead else { return }
        add(lead.id, Line(who: .agent, text: BoardNote.clip(text, 6000), from: chat)); changed()
    }
    func note(_ text: String) { if let l = team.lead { add(l.id, Line(who: .note, text: text)); changed() } }
    func left(_ t: String, chat: String, wrote: String) {
        guard let lead = team.lead else { return }
        add(lead.id, Line(who: .you, text: wrote)); add(lead.id, Line(who: .agent, text: "", given: [.init(mate: "", text: t, chat: chat)]))
    }

    private func agent(_ key: String, folder: String, arguments: @autoclosure () -> [String]) -> LiveAgent? {
        if let a = live[key] { return a }
        guard FileManager.default.fileExists(atPath: folder) else { return nil }
        let a = LiveAgent()
        a.on = { [weak self, weak a] e in guard let self, let a, self.live[key] === a else { return }; for x in e { self.took(x, key) } }
        a.ended = { [weak self, weak a] why in
            guard let self, let a, self.live[key] === a else { return }
            self.live[key] = nil
            if self.status[key]?.busy == true { self.crashed.insert(key); self.finished(key, error: why.isEmpty ? "It stopped before it was finished." : DeskText.clip(why, 300)) }
        }
        guard a.start(folder: folder, arguments: arguments(), quiet: place(key) != nil) else { return nil }
        live[key] = a; turn[key] = ""
        return a
    }

    private func took(_ e: LiveEvent, _ key: String) {
        let room = place(key)
        switch e {
        case .started(let c, let f, let k):
            settling.removeValue(forKey: key)?.cancel()
            if let t = turn[key], !t.isEmpty { before[key] = t; turn[key] = "" }
            status[key, default: Status()].busy = true; status[key]!.key = k
            if let room { if team.rooms.first(where: { $0.id == room.room })?.conversations[room.mate] != c { change { t in if let i = t.rooms.firstIndex(where: { $0.id == room.room }) { t.rooms[i].conversations[room.mate] = c } } } }
            else { change { $0[key]?.conversation = c; $0[key]?.workFolder = f; $0[key]?.busy = true } }
        case .typing(let t):
            coming[key, default: ""] += t
            // A few times a second is plenty to read along.
            if !showing { showing = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.showing = false; self?.flush() } }
        case .tool(let n, let d):
            let t = d.isEmpty ? n : "\(n): \(d.replacingOccurrences(of: (team[key]?.workFolder ?? "-") + "/", with: ""))"
            status[key, default: Status()].doing = t
            if room == nil { add(key, Line(who: .tool, text: t)) }
            changed()
        case .said(let s):
            coming[key] = nil; status[key, default: Status()].typing = ""
            turn[key] = turn[key].flatMap { $0.isEmpty ? nil : $0 + "\n\n" + s } ?? s
            guard room == nil else { return }
            let r = TeamReply(s)
            let me = team[key]
            r.tasks.forEach(task)
            if me?.leads == true {
                let text = r.text + (r.tasks.isEmpty ? "" : (r.text.isEmpty ? "" : "\n\n") + r.tasks.map { "On your task list: " + $0 }.joined(separator: "\n"))
                add(key, Line(who: .agent, text: text, lesson: r.lesson))
                let given = give(r.hands, by: key)
                if !given.isEmpty { add(key, Line(who: .agent, text: "", given: given)) }
                return
            }
            add(key, Line(who: .agent, text: r.text, lesson: r.lesson, hands: r.hands.isEmpty ? nil : r.hands.map { .init(name: $0.name, text: $0.text) },
                          pictures: r.pictures.map { $0.hasPrefix("/") ? $0 : (me?.folder ?? "") + "/" + $0 }.filter { FileManager.default.fileExists(atPath: $0) }.nonEmpty))
        case .ask(let a): status[key, default: Status()].asks.append(a); changed()
        case .settled(let id): status[key]?.asks.removeAll { $0.id == id }; changed()
        case .ran(let call): if status[key]?.asks.contains(where: { $0.call == call }) == true { status[key]?.asks.removeAll { $0.call == call }; changed() }
        case .sent(let a): if status[key, default: Status()].subs.contains(where: { $0.id == a.id }) == false { status[key]!.subs.append(a) }; changed()
        case .back(let id):
            if let i = status[key]?.subs.firstIndex(where: { $0.id == id }) { status[key]!.subs[i].back = true; changed() }
            // They're all back: it says so in a turn of its own. If that never comes, what it said last is its answer.
            if settling[key] == nil, waiting.contains(key), status[key]?.out == 0 { waiting.remove(key); settle(key, 30) }
        case .away(let l): away[key] = Set(l)
        case .done(let error): turnOver(key, error)
        }
    }
    /// Its turn has ended, but its sub-agents are still out.
    private var waiting = Set<String>()
    private func settle(_ key: String, _ wait: Double) {
        let w = DispatchWorkItem { [weak self] in self?.settling[key] = nil; self?.finished(key, error: nil) }
        settling[key]?.cancel(); settling[key] = w; DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
    }
    /// The end of a turn isn't the end of the work while sub-agents are out: their results bring another turn.
    private func turnOver(_ key: String, _ error: String?) {
        waiting.remove(key)
        guard error == nil, !stopped.contains(key), place(key) == nil, var s = status[key], !s.subs.isEmpty else { finished(key, error: error); return }
        for i in s.subs.indices where away[key]?.contains(s.subs[i].id) != true { s.subs[i].back = true }
        s.typing = ""; coming[key] = nil
        if s.out > 0 { waiting.insert(key); s.doing = "Waiting for \(s.out) sub-agent\(s.out == 1 ? "" : "s")" }
        status[key] = s
        if s.out == 0 { settle(key, 3) }
        changed()
    }
    private func flush() { for (k, t) in coming { status[k, default: Status()].typing += t }; coming = [:] }

    private func finished(_ key: String, error: String?) {
        let said = turn[key].flatMap { $0.isEmpty ? nil : $0 } ?? before[key] ?? ""; turn[key] = ""; coming[key] = nil
        before[key] = nil; away[key] = nil; waiting.remove(key); settling.removeValue(forKey: key)?.cancel()
        let k = status[key]?.key ?? false
        status[key] = Status(key: k)
        if let r = place(key) { stopped.remove(key); answered(r.room, r.mate, said, error: error); return }
        // You stopped it: that's not something going wrong.
        let halted = stopped.remove(key) != nil, broke = crashed.remove(key) != nil, error = halted ? "Stopped." : error
        if let error { add(key, Line(who: .note, text: error)) } else if let l = lines[key] { write(l, key + ".json") }
        let last = TeamReply(said).text, asks = !halted && (error != nil || DeskText.question(last) != nil)
        change {
            $0[key]?.busy = false; $0[key]?.lastActive = now; $0[key]?.asks = asks
            $0[key]?.last = error ?? (last.isEmpty ? nil : DeskText.clip(last.replacingOccurrences(of: #"[*`#]+"#, with: "", options: .regularExpression).split(whereSeparator: \.isWhitespace).joined(separator: " "), 300))
            if let j = onJob[key], let i = $0.jobs.firstIndex(where: { $0.id == j }) { if error != nil { $0.jobs[i].state = .stuck } else { $0.jobs[i].finished(last, asks: asks) } }
        }
        onJob[key] = nil
        let again = key != team.lead?.id && came(key, error ?? last, halted ? .stopped : broke ? .crashed : error != nil ? .failed : .answer(asks: asks))
        if again { change { $0[key]?.asks = false } }
        if !again, errands.remove(key) != nil, let lead = team.lead { add(lead.id, Line(who: .agent, text: error ?? (last.isEmpty ? "Finished, without a word." : last.count > 2500 ? last.prefix(2500) + "…" : last), from: key)) }
        if looking(key), !asks { handled(key) }
        changed(); moveJobs()
    }

    func stop(_ key: String) { guard status[key]?.busy == true else { return }; stopped.insert(key)
        // Sub-agents would carry on without it, so then all of it stops. It picks up from its saved conversation.
        if status[key]?.out ?? 0 > 0 { live[key]?.quit() } else { live[key]?.send(LiveLine.stop(UUID().uuidString)) } }
    /// When something last came from it.
    func moved(_ key: String) -> Double { max(live[key]?.heard ?? 0, team[key]?.lastActive ?? 0) }
    /// Ends one that hangs. What it had done is saved, and the next message picks it up.
    func close(_ key: String) {
        guard let a = live.removeValue(forKey: key) else { return }
        a.quit(); status[key] = Status(key: status[key]?.key ?? false); turn[key] = ""; coming[key] = nil; before[key] = nil; away[key] = nil
        waiting.remove(key); stopped.remove(key); settling.removeValue(forKey: key)?.cancel()
        change { $0[key]?.busy = false }
    }
    private func answer(_ key: String, _ a: LiveAsk, _ d: Data) { live[key]?.send(d); status[key]?.asks.removeAll { $0.id == a.id }; if status[key]?.asks.isEmpty == true, let c = team[key]?.conversation { answered(c) }; changed() }
    func allow(_ key: String, _ a: LiveAsk, forNow: Bool = false) { answer(key, a, LiveLine.allow(a, forNow: forNow)) }
    func deny(_ key: String, _ a: LiveAsk, why: String = "") { answer(key, a, LiveLine.deny(a, why)) }
    func choose(_ key: String, _ a: LiveAsk, _ picks: [String: String]) { answer(key, a, LiveLine.choose(a, picks)) }

    /// New settings, name or lessons count from its next start.
    /// What it may do alone changes at once, also in the middle of something. What it's already asking still needs your answer.
    func trust(_ id: String, _ t: Teammate.Trust) {
        guard team[id]?.leads != true, team[id]?.trust != t else { return }
        change { $0[id]?.trust = t }
        live[id]?.send(LiveLine.trust(t, id: UUID().uuidString)); changed()
    }
    func restart(_ id: String) { if status[id]?.busy != true { live[id]?.close(); live[id] = nil } }
    /// An empty head: same agent, same lessons, new conversation.
    func startFresh(_ id: String) {
        guard status[id]?.busy != true else { return }
        restart(id); change { $0[id]?.conversation = nil; $0[id]?.workFolder = nil; $0[id]?.last = nil; $0[id]?.asks = false }
        add(id, Line(who: .note, text: "Starting fresh. It keeps its job and lessons, not this conversation."))
    }
    func letGo(_ id: String) {
        live[id]?.quit(); live[id] = nil; status[id] = nil; lines[id] = nil
        for k in live.keys where place(k)?.mate == id { live[k]?.quit(); live[k] = nil; status[k] = nil }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(id + ".json"))
        change { $0.letGo(id) }
    }
    func note(_ id: String, _ t: String) { add(id, Line(who: .note, text: t)) }
    func seed(_ id: String, _ l: [Line]) { lines[id] = l; write(l, id + ".json") }

    // MARK: Offers in a reply

    func keepLesson(_ id: String, _ l: Line, everyone: Bool) {
        guard let t = l.lesson, let m = team[id] else { return }
        teach(t, project: everyone || m.leads == true ? nil : AgentProject.name(m.folder)); clear(id, l) { $0.lesson = nil }
    }
    func teach(_ t: String, project: String?) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !team.lessons.contains(where: { $0.text == t && $0.project == project }) else { return }
        change { $0.lessons.append(Lesson(text: t, project: project, at: now)) }
        for id in Array(live.keys) where place(id) == nil { restart(id) }
        say(project.map { "Everyone on \($0) knows now." } ?? "Everyone knows now.")
    }
    func hand(_ id: String, _ l: Line, _ h: Line.Hand) {
        guard let to = team.mates.first(where: { $0.name.lowercased() == h.name.lowercased() }) else { say("Nobody on the team is called \(h.name)."); return }
        send("From \(team[id]?.name ?? "a teammate"): \(h.text)", to: to.id); clear(id, l) { $0.hands?.removeAll { $0 == h } }
        say("\(to.name) has it.")
    }
    func clear(_ id: String, _ l: Line, _ f: (inout Line) -> Void) {
        guard let i = lines[id]?.firstIndex(where: { $0.id == l.id }) else { return }
        f(&lines[id]![i]); write(lines[id]!, id + ".json")
    }

    // MARK: Rooms

    private func place(_ key: String) -> (room: String, mate: String)? { let p = key.split(separator: "/"); return p.count == 3 ? (String(p[1]), String(p[2])) : nil }
    static func key(_ room: String, _ mate: String) -> String { "room/\(room)/\(mate)" }
    func room(_ id: String) -> Room? { team.rooms.first { $0.id == id } }
    /// Who's talking in it now.
    func speaking(_ r: Room) -> String? { r.members.first { status[Self.key(r.id, $0)]?.busy == true } }

    func tell(_ id: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        change { x in if let i = x.rooms.firstIndex(where: { $0.id == id }) { x.rooms[i].youSay(t, names: x.names, at: now) } }
        moveRoom(id)
    }
    private func moveRoom(_ id: String) {
        guard let r = room(id), speaking(r) == nil, let who = r.queue.first, let m = team[who] else { return }
        let key = Self.key(id, who)
        guard let a = agent(key, folder: m.folder, arguments: LiveLine.arguments(m, brief: team.brief(m, room: r), conversation: r.conversations[who], talkOnly: true)) else { answered(id, who, "", error: "its folder isn't there any more"); return }
        status[key, default: Status()].busy = true
        a.send(LiveLine.say(r.turn(for: who, names: team.names)))
    }
    private func answered(_ id: String, _ who: String, _ said: String, error: String?) {
        change { t in
            guard let i = t.rooms.firstIndex(where: { $0.id == id }) else { return }
            if let error { t.rooms[i].queue.removeAll { $0 == who }; t.rooms[i].said.append(.init(who: "!", text: "\(t[who]?.name ?? "Someone") couldn't answer: \(error)", at: now)) }
            // You stopped them: what comes in late isn't a turn.
            else if t.rooms[i].queue.contains(who) { t.rooms[i].reply(who, said, names: t.names, at: now) }
        }
        moveRoom(id)
    }
    func hush(_ id: String) {
        guard let r = room(id) else { return }
        for m in r.members { stop(Self.key(id, m)) }
        change { t in if let i = t.rooms.firstIndex(where: { $0.id == id }) { t.rooms[i].queue = [] } }
    }
    func closeRoom(_ id: String) {
        for m in room(id)?.members ?? [] { let k = Self.key(id, m); live[k]?.quit(); live[k] = nil; status[k] = nil }
        change { $0.rooms.removeAll { $0.id == id } }
    }

    // MARK: Jobs

    func startJob(_ text: String, _ b: Playbook, _ mate: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !b.steps.isEmpty, team[mate] != nil else { return }
        change { $0.jobs.insert(TeamJob(text: t, playbook: b, mate: mate, at: now), at: 0) }
        moveJobs()
    }
    func approve(_ j: TeamJob) {
        if let m = team[j.owner] { handled(m.id) }
        change { t in if let i = t.jobs.firstIndex(where: { $0.id == j.id }) { t.jobs[i].approve() } }; moveJobs()
    }
    func again(_ j: TeamJob, _ note: String) {
        guard let i = team.jobs.firstIndex(where: { $0.id == j.id }) else { return }
        change { $0.jobs[i].again() }
        handed.remove("\(j.id) \(j.step)"); moveJobs(note: note)
    }
    /// Gives every step that's ready to its owner, as soon as they're free.
    private func moveJobs(note: String? = nil) {
        for j in team.jobs where j.state == .working {
            let step = "\(j.id) \(j.step)", who = j.owner
            guard !handed.contains(step) else { continue }
            guard team[who] != nil else { change { t in if let i = t.jobs.firstIndex(where: { $0.id == j.id }) { t.jobs[i].state = .stuck } }; continue }
            guard status[who]?.busy != true else { continue }
            handed.insert(step); onJob[who] = j.id
            send(j.message(note: note), to: who)
            if status[who]?.busy != true { onJob[who] = nil; change { t in if let i = t.jobs.firstIndex(where: { $0.id == j.id }) { t.jobs[i].state = .stuck } } }
        }
    }

    // MARK: Every second or so

    func tick() {
        let t = now
        // One nobody has talked to for ten minutes goes to sleep. It wakes with everything it knew.
        for (k, a) in live where status[k]?.busy != true && t - a.lastUsed > 600 { live[k] = nil; a.close() }
        for x in team.timers where x.isDue(Date()) {
            change { b in if x.days.isEmpty { b.timers.removeAll { $0.id == x.id } } else if let i = b.timers.firstIndex(where: { $0.id == x.id }) { b.timers[i].last = t } }
            send(x.text, to: x.mate)
        }
    }
    func quitAll() { for a in live.values { a.quit() } }
    /// Who's in the middle of something.
    var working: [String] { team.mates.filter { status[$0.id]?.busy == true }.map(\.name) }
    /// Process ids of the ones running now.
    var running: [Int32: String] { Dictionary(live.map { ($0.value.pid, place($0.key).flatMap { p in team[p.mate].map { "\($0.name), in \(room(p.room)?.name ?? "a room")" } } ?? team[$0.key]?.name ?? "Agent") }, uniquingKeysWith: { a, _ in a }) }

    // MARK: Out loud

    /// The one being read now: an older one that was cut short doesn't count as the end of it.
    private var spoken: AVSpeechUtterance?
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { DispatchQueue.main.async { if u === self.spoken { self.reading = nil } } }

    func readAloud(_ l: Line) {
        let was = reading
        speaker.stopSpeaking(at: .immediate); reading = nil
        guard was != l.id else { return }
        reading = l.id
        let u = AVSpeechUtterance(string: l.text.replacingOccurrences(of: #"```[\s\S]*?```|[*`#]+"#, with: "", options: .regularExpression))
#if DEBUG
        if ProcessInfo.processInfo.environment["GREMLETS_FAKE_CLAUDE"] != nil { u.volume = 0 }
#endif
        spoken = u; speaker.speak(u)
    }
}

private extension Array { var nonEmpty: Self? { isEmpty ? nil : self } }
