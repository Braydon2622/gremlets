import AppKit
import SwiftUI
import GremletsCore

/// What the Agents window shows and does (AgentsView.swift draws it).
final class AgentsModel: ObservableObject {
    enum Page: Hashable { case home, chats(AgentBoard.Filter), plan, mate(String), room(String), playbooks, lessons, copies, running }
    struct Draft: Equatable {
        var folder: String = FileManager.default.homeDirectoryForCurrentUser.path
        var prompt = ""
        /// Its own copy of the project (a git worktree), so two agents never edit the same files.
        var ownCopy = false
        var later = false
        /// Name, job and what it may do. It lives in this window, unless you'd rather have Terminal.
        var name = ""
        var job = ""
        var trust = Teammate.Trust.ask
        var model = ""
        var terminal = false
        var time = Date()
        /// Days it repeats on (Calendar's numbering), empty for once.
        var days: [Int] = []
        /// The plan card it came from.
        var plan: String?
    }
    struct SavedPrompt: Codable, Equatable, Identifiable { var id: String; var text: String; var used: Int; var at: Double }

    @Published private(set) var chats: [AgentChat] = []
    @Published private(set) var book = AgentBook()
    @Published var page: Page = .home { didSet { if page != oldValue { turned() } } }
    @Published var search = "" { didSet { if search != oldValue { seek() } } }
    @Published private(set) var hits: [String: String] = [:]
    @Published var selected: String? { didSet { if selected != oldValue { reply = ""; peek = nil; git = AgentFeed.Git(); loadPeek() } } }
    @Published private(set) var peek: AgentFeed.Peek?
    @Published private(set) var git = AgentFeed.Git()
    @Published var reply = ""
    @Published var draft: Draft?
    /// The window's look: "auto" follows the Mac.
    @Published var look = UserDefaults.standard.string(forKey: "agents.look") ?? "auto" { didSet { UserDefaults.standard.set(look, forKey: "agents.look"); lookChanged() } }
    var lookChanged: () -> Void = {}
    @Published var palette: String?
    @Published var palettePick = 0
    @Published private(set) var toast: String?
    @Published private(set) var asks: [String: DeskAsk] = [:]
    @Published private(set) var prompts: [SavedPrompt] = []
    @Published private(set) var limits: DeskUsage?
    @Published private(set) var schedules: [DeskSchedule] = []
    @Published private(set) var ready = false
    @Published private(set) var reading = false
    /// Bumped to put the cursor in the search field.
    @Published var searchFocus = 0

    let species: [String: LoadedSpecies]
    let cast: [String]
    let feed: AgentFeed
    let desk: DeskLink
    let team: TeamModel
    /// Conversation → the species of the Gremlet beside it on the desktop.
    var beside: () -> [String: String] = { [:] }
    /// Conversations a hook says are stopped at a prompt.
    var waiting: () -> Set<String> = { [] }
    /// One of your agents started needing you (not the ones that already did when the app opened).
    var needsYou: (AgentChat) -> Void = { _ in }
    /// Bring the window a terminal agent runs in to the front.
    var raise: (Int) -> Void = { _ in }

    private var scanning = false
    private var lastScan = 0.0, lastCatchUp = 0.0
    private var searchTurn = 0
    private let bookFile: URL, outFile: URL, errandFile: URL
    private let opened = Date().timeIntervalSince1970
    private var cutOff: [String] = []
    var isOpen = false
    /// The one on top of the hub, if you turned to it.
    @Published var need: String?
    let hints: SuggestModel
    /// Your phone shows the board, so it's kept as fresh as an open window.
    var onPhone = false
    /// In front, with you in it.
    var inUse: () -> Bool = { false }

    init(species: [String: LoadedSpecies], desk: DeskLink) {
        self.species = species; self.desk = desk
        cast = species.values.filter { $0.info.family != "versiontwo" }.map(\.info.id).sorted()
        feed = AgentFeed()
        team = TeamModel(folder: feed.folder); hints = SuggestModel(folder: feed.folder.appendingPathComponent("Team"))
        bookFile = feed.folder.appendingPathComponent("book.json"); outFile = feed.folder.appendingPathComponent("outbox.json"); errandFile = feed.folder.appendingPathComponent("errands.json")
        if let b = Salvage.file(AgentBook.self, bookFile) { book = b }
        if let p = UserDefaults.standard.savedList(SavedPrompt.self, "agents.prompts") { prompts = p }
        else {
            prompts = ["Explain how this project works, in plain words, and what state it's in.", "Find the most important bug here, show me how you know, then fix it.",
                       "Run every test. If one fails, tell me why before changing anything.", "Look over the latest changes and tell me what could go wrong."]
                .enumerated().map { SavedPrompt(id: "p\($0.offset)", text: $0.element, used: 0, at: 0) }
        }
        if let d = try? Data(contentsOf: outFile), let l = try? JSONDecoder().decode([Outgoing].self, from: d) { outbox = l }
        if let l = Salvage.file(SavedList<Errand>.self, errandFile)?.items { errands = l }
        cutOff = team.cutOff
        // You've turned this on: the answer goes there, and the main chat says so, with your words.
        hints.may = { [weak self] key, s in
            guard let self, let c = self.cards.first(where: { SuggestModel.key($0.chat, $0.line ?? "") == key && $0.kind == .waiting }), !self.isAsking(c) else { return }
            self.hints.forget(key); self.answer(c, s.answer, away: true)
            self.team.note("Answered \(c.title) for you: \u{201C}\(s.answer)\u{201D}, because you said \u{201C}\(s.because)\u{201D}. If that's wrong, tell it here with @\(c.who == "Claude" ? c.title : c.who).")
        }
        team.owes = { [weak self] id in self?.errands.contains { $0.isOpen && $0.chat == "mate-" + id } ?? false }
        team.gave = { [weak self] in self?.gave($0, title: $1, $2) }
        team.came = { [weak self] in self?.came($0, $1, $2) ?? false }
        // Copies older versions made step aside for the real chats, which are pinned so they're easy to find.
        var real: [String] = []; team.change { real = $0.retireCopies() }
        for id in real where !book.pinned.contains(id) { book.togglePin(id) }
        if !real.isEmpty { save() }
        team.changed = { [weak self] in self?.teamChanged() }
        team.say = { [weak self] in self?.say($0) }
        team.looking = { [weak self] id in guard let self else { return false }; return self.inUse() && self.isOpen && (self.page == .mate(id) || self.page == .home && self.team.team.lead?.id == id) }
        team.news = { [weak self] in
            guard let self else { return "" }
            return self.team.team.news(self.chats, alone: self.orphans.map(\.name), plans: self.book.plans, errands: self.errands, now: Date().timeIntervalSince1970)
        }
        team.find = { [weak self] name in
            guard let self else { return nil }
            if let x = self.team.team.who(name) { return x.id }
            // A project nobody has yet: someone joins for it, with the same say as the others.
            guard let p = self.orphans.first(where: { $0.name.lowercased() == name.trimmingCharacters(in: .whitespaces).lowercased() }) else { return nil }
            return self.join(p.folder!)
        }
        // (Written by the main chat, not by you, and it says so.)
        team.reach = { [weak self] title, text in self?.reach(title, ChatDelivery.note + text) }
        team.task = { [weak self] in self?.addPlan($0) }
        team.handled = { [weak self] id in self?.change { $0.seen["mate-" + id] = Date().timeIntervalSince1970 } }
    }

    // MARK: Keeping up

    /// Called every second or so. Looks at the files every few seconds while the window is open, now and then otherwise.
    func tick(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        team.tick(); pump(); carryOn(now)
        if isOpen {
            if asks != desk.asksHere { asks = desk.asksHere }
            if limits != desk.limits { limits = desk.limits }
            if schedules != desk.schedule.all { schedules = desk.schedule.all }
        }
        // (A job that's out is followed closely with the window shut too: its answer shouldn't take minutes to get here.)
        let close = isOpen || onPhone || errands.contains { ($0.state == .working || $0.state == .sending) && !$0.chat.hasPrefix("mate-") }
        guard !scanning, force || now - lastScan > (close ? 4 : 20) else { return }
        scanning = true; lastScan = now
        let wait = waiting(), finished = desk.finished, seen = book.seen, read = force || now - lastCatchUp > (close ? 12 : 120) || !ready
        if read { lastCatchUp = now }
        feed.queue.async { [feed] in
            // The list first (the app's own chats are known at once), then the words, then the list with them.
            var out = feed.scan(waiting: wait, finished: finished, seen: seen)
            if read {
                DispatchQueue.main.async { if !self.ready { self.reading = true; self.take(out, first: true) } }
                if feed.catchUp() { out = feed.scan(waiting: wait, finished: finished, seen: seen) }
            }
            let pulse = feed.pulse
            DispatchQueue.main.async { self.pulse = pulse; self.scanning = false; self.reading = false; self.take(out, first: !self.ready); self.ready = true }
        }
    }

    /// Somebody on the team started, stopped or asked something: the board shows it at once.
    private func teamChanged() { take(chats, first: !ready) }

    private func take(_ new: [AgentChat], first: Bool) {
        let own = team.conversations
        var new = team.chats(seen: book.seen) + new.filter { $0.source != .here && !own.contains($0.conversation) }
        // Something you dealt with while the files were being read stays dealt with.
        for i in new.indices where new[i].source != .here && (new[i].state == .done || new[i].state == .needsYou) && (book.seen[new[i].id] ?? 0) > lastScan { new[i].state = .idle }
        for i in new.indices where asks[new[i].conversation] != nil { new[i].state = .needsYou }
        let before = Dictionary(chats.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        let moved = new.first { $0.id == selected }?.lastActive != chats.first { $0.id == selected }?.lastActive
        if new != chats { chats = new }
        var b = book
        let near = beside()
        b.assign(AgentBoard.list(new, book: book, filter: .all) + new.filter { $0.archived }, from: cast,
                 beside: Dictionary(new.compactMap { c in near[c.conversation].map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a }), always: Set(team.team.mates.map(\.chatID)))
        if b != book { book = b; save() }
        if !first { for c in new where c.state == .needsYou && !c.archived { if let was = before[c.id], was == .working { needsYou(c) } } }
        if moved, isOpen { loadPeek() }
        bringAnswers(); suggest()
        if isOpen, selected == nil { keepSelection() }
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(book) else { return }
        try? d.write(to: bookFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: bookFile.path)
    }

    // MARK: What's on the page

    var isList: Bool { if case .chats = page { return true }; return false }
    var filter: AgentBoard.Filter { if case .chats(let f) = page { return f }; return .all }
    /// Everybody but the main chat, which has a page of its own.
    var others: [AgentChat] { let l = team.team.lead?.chatID; return chats.filter { $0.id != l } }
    var shown: [AgentChat] { AgentBoard.list(others, book: book, filter: filter, search: search, hits: Set(chats.filter { hits[$0.conversation] != nil }.map(\.id))) }
    var current: AgentChat? { chats.first { $0.id == selected } }
    func count(_ f: AgentBoard.Filter) -> Int { AgentBoard.list(others, book: book, filter: f).count }
    var needs: Int { count(.state(.needsYou)) }
    func keeper(_ c: AgentChat) -> LoadedSpecies? { (book.keepers[c.id] ?? cast.first).flatMap { species[$0] } }
    /// The Gremlet a conversation should get on the desktop: the same one it has here.
    func keeper(conversation: String) -> String? { team.mate(conversation: conversation).flatMap { book.keepers[$0.chatID] } ?? chats.first { $0.conversation == conversation }.flatMap { book.keepers[$0.id] } }

    private func keepSelection() {
        let l = shown
        if selected == nil || !l.contains(where: { $0.id == selected }) { selected = l.first?.id }
    }
    func move(_ n: Int) {
        let l = shown
        guard !l.isEmpty else { return }
        let i = l.firstIndex { $0.id == selected } ?? (n > 0 ? -1 : l.count)
        selected = l[min(max(i + n, 0), l.count - 1)].id
    }
    func pick(_ n: Int) { let l = shown; if l.indices.contains(n) { selected = l[n].id } }
    func nextWaiting() {
        guard let c = AgentBoard.nextWaiting(chats, book: book, after: selected) else { say("Nobody needs you right now."); return }
        search = ""; page = .chats(.state(.needsYou)); selected = c.id
    }

    private func seek() {
        searchTurn += 1
        let turn = searchTurn, s = search.trimmingCharacters(in: .whitespaces)
        guard s.count > 1 else { hits = [:]; keepSelection(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, turn == self.searchTurn else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                self.feed.queue.async {
                    let h = self.feed.find(s)
                    DispatchQueue.main.async { if turn == self.searchTurn { self.hits = h; self.keepSelection() } }
                }
            }
        }
        keepSelection()
    }

    private func loadPeek() {
        guard let c = current, isOpen else { return }
        let id = c.id
        feed.queue.async { [feed] in
            let p = c.source == .codex ? AgentFeed.Peek() : feed.peek(c.conversation)
            DispatchQueue.main.async { if self.selected == id, self.peek != p { self.peek = p } }
        }
        DispatchQueue.global(qos: .utility).async {
            let g = c.projectFolder == nil ? AgentFeed.Git() : AgentFeed.git(c.folder)
            DispatchQueue.main.async { if self.selected == id, self.git != g { self.git = g } }
        }
    }

    // MARK: What you can do

    func say(_ t: String) {
        toast = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.toast == t { self?.toast = nil } }
    }

    func change(_ f: (inout AgentBook) -> Void) { var b = book; f(&b); if b != book { book = b; save() } }

    /// Go to the conversation itself.
    func open(_ c: AgentChat) {
        if c.state == .done { handled(c, quietly: true) }
        switch c.source {
        case .here: let id = String(c.id.dropFirst(5)); if id == team.team.lead?.id { page = .home; talkFocus += 1; return }; page = team.askingRoom(id).map { .room($0.id) } ?? .mate(id)
        case .app where !c.gone && c.id.hasPrefix("local_"):
            ClaudeBox.open(c.id)
        case .codex:
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
            else { say("Codex isn't installed on this Mac any more.") }
        default:
            if c.live, let pid = pid(c), let w = ProcessTree.frontWindow(forDescendant: pid) { raise(w) } else { resume(c) }
        }
    }
    private func pid(_ c: AgentChat) -> Int32? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap(AgentProcess.parse) }.first { $0.conversation == c.conversation }?.pid
    }

    /// Carry on with it in Terminal: the same conversation, never a copy.
    func resume(_ c: AgentChat, saying t: String? = nil) {
        guard c.source != .codex, c.source != .here else { return open(c) }
        guard !c.gone else { say("Claude has cleaned this one up, so it can only be read here."); return }
        let folder = FileManager.default.fileExists(atPath: c.folder) ? c.folder : FileManager.default.homeDirectoryForCurrentUser.path
        let ok = PinShelf.launch(folder: folder, claude: ["--resume", c.conversation] + (t.map { ["--", $0] } ?? []))
        say(ok ? "Opening it in Terminal." : "Terminal wouldn't open.")
    }

    /// Your words to a chat: they go into that chat, in the Claude app or in Terminal, never into a copy.
    func send(_ c: AgentChat) {
        let t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if deliver(t, to: c) { reply = "" }
    }

    // MARK: Into the real chat

    /// What hasn't reached its chat yet, oldest first.
    @Published private(set) var outbox: [Outgoing] = [] { didSet { if outbox != oldValue { saveOutbox() } } }
    /// Gremlets may type into Claude's text box (macOS Accessibility). Without it, you paste and press Return yourself.
    @Published private(set) var mayType = ClaudeBox.allowed
    private let claude = ClaudeBox()
    private var typing: String?
    private func saveOutbox() {
        guard let d = try? JSONEncoder().encode(outbox) else { return }
        try? d.write(to: outFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outFile.path)
    }
    func outgoing(_ c: AgentChat) -> [Outgoing] { outbox.filter { $0.chat == c.id } }
    func takeBack(_ o: Outgoing) {
        guard typing != o.id else { return }
        outbox.removeAll { $0.id == o.id }
        for e in errands where e.isOpen && Self.goes(o, e) { edit(e.id) { $0.state = .done; $0.seen = true; $0.ended = Date().timeIntervalSince1970 } }
    }
    /// This message is that job's.
    private static func goes(_ o: Outgoing, _ e: Errand) -> Bool { o.job.map { $0 == e.id } ?? (o.chat == e.chat && o.text.hasSuffix(e.text)) }

    /// `away`: written on your phone, so nothing here can wait for you to press a key.
    @discardableResult
    func deliver(_ t: String, to c: AgentChat, away: Bool = false, job: String? = nil) -> Bool {
        if c.gone { say("Claude has cleaned this one up, so it can only be read here."); return false }
        if c.source == .codex || c.source == .here { return false }
        // A step it's in the middle of: Claude's own hook hands short words over when that's done.
        func leave() { desk.leave(t, for: c.conversation); say("\(c.title) gets it as soon as this step is finished."); objectWillChange.send() }
        // (One the Claude app no longer lists carries on in Terminal: still the same conversation.)
        if c.source == .terminal || !c.id.hasPrefix("local_") {
            if c.state == .working, t.count <= 2000 { leave() } else if !c.live { resume(c, saying: t) } else { paste(t, c) }
            return true
        }
        mayType = ClaudeBox.allowed
        if mayType || away {
            let o = Outgoing(chat: c.id, text: t, at: Date().timeIntervalSince1970, job: job)
            outbox.append(o)
            if away {
                if !mayType { team.note("This waits on your Mac: Gremlets isn't allowed to type into Claude yet. Turn it on in System Settings, Privacy & Security, Accessibility.") }
                else if ClaudeBox.locked { team.note("Your Mac is locked. This goes to \(c.title) as soon as it's unlocked.") }
            } else { go(o) }
        } else if c.state == .working, t.count <= 2000 { leave() } else { paste(t, c) }
        return true
    }
    /// Without permission to type: the chat opens with your words ready to paste.
    private func paste(_ t: String, _ c: AgentChat) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
        open(c); say("Your words are copied and the chat is open. Press ⌘V, then Return.")
    }
    /// Sends one now.
    func go(_ o: Outgoing) {
        guard typing == nil, let i = outbox.firstIndex(where: { $0.id == o.id }) else { return }
        guard ClaudeBox.allowed else { if let c = chats.first(where: { $0.id == o.chat }) { outbox.remove(at: i); paste(o.text, c) }; return }
        typing = o.id; outbox[i].held = nil; outbox[i].sent = nil; outbox[i].after = nil
        for e in errands where e.isOpen && (e.state == .sending || e.state == .stuck) && Self.goes(o, e) { edit(e.id) { $0.state = .sending; $0.why = nil } }
        // It may be in there already: Gremlets was closed right after typing it, or you put it in yourself.
        let id = chats.first { $0.id == o.chat }?.conversation
        feed.queue.async { [feed] in
            let there = id.map { ChatDelivery.landed(o.text, in: feed.peek($0).entries, since: o.at) } ?? false
            DispatchQueue.main.async { if there { self.typing = nil; self.arrived(o) } else { self.type(o) } }
        }
    }
    private func arrived(_ o: Outgoing) {
        outbox.removeAll { $0.id == o.id }
        for e in errands where e.isOpen && Self.goes(o, e) { edit(e.id) { $0.state = .stuck; $0.working(o.begun); $0.asked = o.text } }
    }
    private func type(_ o: Outgoing) {
        claude.send(o.text, to: o.chat) { [weak self] r in
            guard let self else { return }
            self.typing = nil
            switch r {
            // Return was pressed. It counts as delivered once the chat's own record has it (bringAnswers looks).
            case .sent: if let i = self.outbox.firstIndex(where: { $0.id == o.id }) { self.outbox[i].sent = Date().timeIntervalSince1970 }; self.tick(force: true)
            case .missed(let why):
                if let i = self.outbox.firstIndex(where: { $0.id == o.id }) { self.outbox[i].missed(why, now: Date().timeIntervalSince1970); self.say(self.outbox[i].held ?? "Claude wasn't ready. Gremlets tries again in a moment.") }
            case .held(let why):
                if let i = self.outbox.firstIndex(where: { $0.id == o.id }) { self.outbox[i].held = why }
                self.say(why)
            }
        }
    }
    /// Only looks for the chat's text box, for checking: nothing is typed.
    func look(_ chat: String) {
        guard typing == nil, ClaudeBox.allowed else { return }
        typing = "look"
        claude.send("", to: chat, look: true) { [weak self] r in self?.typing = nil; if case .held(let why) = r { self?.say(why); try? why.write(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/Agents/claude-look.txt"), atomically: true, encoding: .utf8) } }
    }
    /// What came while the Mac was locked or you were typing goes once neither is true. Something that didn't work waits for you.
    private func pump() {
        if isOpen, mayType != ClaudeBox.allowed { mayType = ClaudeBox.allowed }
        guard typing == nil, let o = outbox.first(where: { $0.ready(Date().timeIntervalSince1970) && !blocked($0.chat) }), ClaudeBox.allowed, !ClaudeBox.locked, ClaudeBox.quiet > 3 else { return }
        go(o)
    }
    /// It's stopped at an approval: typing there could answer that instead.
    private func blocked(_ chat: String) -> Bool { chats.first { $0.id == chat }.map { asks[$0.conversation] != nil || waiting().contains($0.conversation) } ?? false }

    // MARK: Jobs you handed out

    /// Every one of them, oldest first, kept on disk: closing the app forgets none.
    @Published private(set) var errands: [Errand] = [] { didSet { if errands != oldValue { saveErrands() } } }
    private func saveErrands() {
        guard let d = try? JSONEncoder().encode(errands) else { return }
        try? d.write(to: errandFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: errandFile.path)
    }
    private func edit(_ id: String, _ f: (inout Errand) -> Void) {
        guard let i = errands.firstIndex(where: { $0.id == id }) else { return }
        var e = errands[i]; f(&e); if e != errands[i] { errands[i] = e }
    }
    /// How long everybody busy hasn't moved.
    private var still: [String: Stillness] = [:], pulse: [String: AgentFeed.Pulse] = [:]
    private func watch(_ now: Double) {
        var s: [String: Stillness] = [:]
        for c in chats where c.state == .working || still[c.id] != nil {
            var x = still[c.id] ?? Stillness()
            x.look(c.source == .here ? team.moved(String(c.id.dropFirst(5))) : max(c.lastActive, pulse[c.id]?.moved ?? 0), busy: c.state == .working && asks[c.conversation] == nil, now: now)
            if c.state == .working { s[c.id] = x }
        }
        still = s
        // Your teammates: chats in Claude are followed in bringAnswers.
        for e in errands where e.state == .working && e.chat.hasPrefix("mate-") {
            guard let x = still[e.chat], team.status[String(e.chat.dropFirst(5))]?.asks.isEmpty != false else { continue }
            let tool = team.status[String(e.chat.dropFirst(5))].map { !$0.doing.isEmpty } ?? false
            if x.still >= Errand.patience(tool: tool).stop { edit(e.id) { $0.hang(x.still, at: team.moved(String(e.chat.dropFirst(5))), now: now) } }
        }
        for e in errands where e.state == .stuck && e.chat.hasPrefix("mate-") { if let h = e.hung, team.moved(String(e.chat.dropFirst(5))) > h + 1 { edit(e.id) { let b = $0.begun; $0.working(now); $0.begun = b } } }
    }
    var cards: [HubCard] { Hub.cards(chats, errands, main: team.team.lead?.chatID, still: still.mapValues(\.still), now: Date().timeIntervalSince1970) }
    /// Stopped at something with buttons, which the hub shows beside the chat.
    func isAsking(_ c: HubCard) -> Bool { c.chat.hasPrefix("mate-") ? team.status[String(c.chat.dropFirst(5))]?.asks.isEmpty == false : chats.first { $0.id == c.chat }.map { asks[$0.conversation] != nil } ?? false }
    func errand(_ c: HubCard) -> Errand? { errands.first { $0.id == c.errand } }

    private func gave(_ chat: String, title: String?, _ text: String) {
        let now = Date().timeIntervalSince1970, c = chats.first { $0.id == chat }, x = team.team[String(chat.dropFirst(5))]
        var e = Errand(title: title, text: text, chat: chat, name: c?.title ?? x?.name ?? "Someone", project: c?.project ?? x.map { AgentProject.name($0.folder) } ?? "", at: now)
        if x != nil { e.working(now) }
        // The message that's on its way for it.
        if let i = outbox.lastIndex(where: { $0.chat == chat && $0.job == nil && $0.text.hasSuffix(text) }) { outbox[i].job = e.id; e.asked = outbox[i].text }
        errands = Errand.kept(errands + [e], now: now)
    }
    /// Somebody on the team is done with their turn. What they were given while they were at it is in there too.
    private func came(_ mate: String, _ text: String, _ end: TeamModel.End) -> Bool {
        let now = Date().timeIntervalSince1970
        // It broke off by itself: once more, after a moment.
        if case .crashed = end, errands.last(where: { $0.chat == "mate-" + mate && $0.state == .working })?.mayRestart(now) == true { cutOff.append(mate); brokeAt = now; return true }
        // A limit isn't a crash: it goes on by itself once the limit is over.
        if case .failed = end, Errand.isLimit(text) { for e in errands where e.state == .working && e.chat == "mate-" + mate { edit(e.id) { $0.pause(until: desk.limits?.fiveHourResets, text, now: now) } }; return false }
        // Only what it was working on: an older question of its own still waits for you.
        for e in errands where e.state == .working && e.chat == "mate-" + mate {
            edit(e.id) {
                switch end {
                case .answer(let asks): $0.answered(BoardNote.clip(text, 6000), asks: asks, now: now)
                case .stopped: $0.stop("You stopped it.", now: now)
                case .failed, .crashed: $0.stop(text, now: now)
                }
            }
        }
        return false
    }
    private var brokeAt = 0.0
    /// Whoever was cut off in the middle of a job of yours picks it up again.
    private func carryOn(_ now: Double) {
        if ready { for e in errands where e.mayResume(now) && e.chat.hasPrefix("mate-") && team.status[String(e.chat.dropFirst(5))]?.busy != true {
            edit(e.id) { $0.pausedUntil = nil }; restart(e, quietly: "Claude's limit is over, so Gremlets asked \(e.name) to carry on.")
        } }
        guard !cutOff.isEmpty, ready, now - opened > 6, now - brokeAt > (cutOff.compactMap { id in errands.last { $0.chat == "mate-" + id && $0.isOpen }?.restartAfter }.max() ?? 6) else { return }
        let l = cutOff; cutOff = []
        // The main chat itself: what you said last is still unanswered, and nothing was handed out yet.
        if let lead = team.team.lead, l.contains(lead.id), team.status[lead.id]?.busy != true, let t = team.talk(lead.id).last(where: { $0.who != .note }), t.who == .you, now - t.at < 86400 {
            team.send(t.text, to: lead.id, quietly: "Gremlets was closed before this was answered, so \(lead.name) is on it again.")
        }
        for id in l where team.status[id]?.busy != true { if let e = errands.last(where: { $0.chat == "mate-" + id && $0.isOpen }) {
            // (Gremlets being closed isn't their doing, so only a crash counts.)
            if e.mayRestart(now) { if brokeAt > 0 { for x in open(e) { edit(x.id) { $0.tries += 1 } } }; restart(e, quietly: "This was cut off, so Gremlets asked \(e.name) to carry on.") }
            else { for x in open(e) { edit(x.id) { $0.stop("It was cut off before it was finished.", now: now) } } }
        } }
    }
    private func open(_ e: Errand) -> [Errand] { open(on: e.chat) }
    private func open(on chat: String) -> [Errand] { errands.filter { $0.chat == chat && $0.isOpen && $0.state != .asks } }
    /// Your words to somebody on the team, on their own page: they settle whatever waited for you there.
    func tell(mate id: String, _ t: String) {
        let now = Date().timeIntervalSince1970
        for e in errands where e.isOpen && e.chat == "mate-" + id { edit(e.id) { $0.working(now) } }
        team.send(t, to: id)
    }
    private func restart(_ e: Errand, quietly: String?) {
        let now = Date().timeIntervalSince1970, id = String(e.chat.dropFirst(5))
        guard team.team[id] != nil else { edit(e.id) { $0.stop("\($0.name) isn't on the team any more.", now: now) }; return }
        // Everything it still has on its plate, not just the last thing.
        var all = e; let l = open(e); all.text = l.map(\.text).joined(separator: "\n\n")
        for x in l { edit(x.id) { $0.state = .stuck; $0.working(now) } }
        team.send(all.carryOn, to: id, quietly: quietly)
        if team.status[id]?.busy != true { for x in l { edit(x.id) { $0.stop("It wouldn't start again.", now: now) } } }
    }
    /// Your "Carry on" on a card that's stuck.
    func again(_ c: HubCard) {
        guard let e = errand(c) else { return }
        // You're looking at it, so it gets its tries back.
        edit(e.id) { $0.tries = 0; $0.pausedUntil = nil }
        if e.chat.hasPrefix("mate-") {
            // One that hangs is stopped first; it picks up from what it saved.
            let id = String(e.chat.dropFirst(5))
            if e.hung != nil, team.status[id]?.busy == true { team.close(id) }
            restart(e, quietly: "You asked \(e.name) to carry on."); return
        }
        if let o = outbox.first(where: { Self.goes($0, e) }) {
            guard typing != o.id else { return }
            if let i = outbox.firstIndex(where: { $0.id == o.id }) { outbox[i].tries = nil; outbox[i].held = nil; outbox[i].sent = nil; outbox[i].after = nil }
            edit(e.id) { $0.state = .sending; $0.why = nil }; go(o); return
        }
        guard let to = chats.first(where: { $0.id == e.chat }) else { say("That chat isn't there any more."); return }
        if deliver(e.carryOn, to: to, job: e.id) { edit(e.id) { $0.state = .sending; $0.why = nil; $0.begun = Date().timeIntervalSince1970; $0.asked = e.carryOn } }
    }
    /// Off the hub: something finished that you've seen, or a job you don't want any more.
    func dismiss(_ c: HubCard) {
        if let e = errand(c) {
            // What's still waiting to be typed for it goes too, a "Yes" as well: it must never turn up there later.
            outbox.removeAll { Self.goes($0, e) && $0.id != typing }
            edit(e.id) { if $0.isOpen { $0.state = .done; $0.ended = Date().timeIntervalSince1970 }; $0.seen = true }
        }
        if let x = chats.first(where: { $0.id == c.chat }), x.state != .working { handled(x, quietly: true) }
    }
    func clearFinished() {
        // With the older ones of the same chat, which would only come up from behind it.
        for c in cards where c.kind == .finished { dismiss(c); for e in errands where e.chat == c.chat && !e.isOpen && !e.seen { edit(e.id) { $0.seen = true } } }
    }
    /// Your answer to a card goes to whoever asked, and what they say next comes back here.
    func hint(_ c: HubCard) -> Suggestion? { hints.on ? hints.found[SuggestModel.key(c.chat, c.line ?? "")] : nil }
    /// Looks for a suggested answer to the first question that has none yet.
    private func suggest() {
        guard hints.on, isOpen || onPhone, ready else { return }
        for c in cards where c.kind == .waiting && !isAsking(c) && c.at > Date().timeIntervalSince1970 - 86400 {
            guard let line = c.line, let q = Suggest.fits(line), let x = chats.first(where: { $0.id == c.chat }), x.source != .codex else { continue }
            let main = team.talk(team.team.lead?.id ?? "").filter { $0.who == .you }.map(\.text), here = x.source == .here ? team.talk(String(x.id.dropFirst(5))).filter { $0.who == .you }.map(\.text) : []
            let known = team.team.lessons.map(\.text) + [team.team.about].filter { !$0.isEmpty }, conversation = x.conversation, about = "\(x.title), \(x.project). " + (errand(c)?.text ?? "")
            hints.look(SuggestModel.key(c.chat, line), question: q, about: about, words: { [feed] in known + main.suffix(25) + here.suffix(25) + feed.peek(conversation, keep: 400).entries.filter { $0.role == .you }.map(\.text).suffix(25) }, on: feed.queue)
        }
    }
    func answer(_ c: HubCard, _ t: String, away: Bool = false) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let x = chats.first(where: { $0.id == c.chat }) else { return }
        ensureLead()
        if x.source == .here {
            let id = String(x.id.dropFirst(5)); if let e = errand(c) { edit(e.id) { $0.working(Date().timeIntervalSince1970) } }
            team.tell(id, t, wrote: "@\(x.title) \(t)"); return
        }
        guard deliver(t, to: x, away: away, job: c.errand) else { return }
        // The same job goes on; a chat's own question becomes one, so its answer comes back here too.
        if let e = errand(c) { edit(e.id) { $0.state = .sending; $0.begun = Date().timeIntervalSince1970; $0.result = nil; $0.ended = nil; $0.asked = t } } else { gave(x.id, title: x.title, t) }
        team.left(t, chat: x.id, wrote: "@\(x.title) \(t)")
        handled(x, quietly: true)
    }

    /// Follows the jobs that are in your Claude chats, and brings their answers back.
    private func bringAnswers() {
        let now = Date().timeIntervalSince1970, stopped = waiting()
        watch(now)
        // Every message on its way: is it in its chat? Only the chat's own record counts, not that Return was pressed.
        for o in outbox where o.id != typing {
            guard let c = chats.first(where: { $0.id == o.chat }) else { continue }
            let lost = o.held == nil && o.lost(chatBusy: c.state == .working, now: now)
            guard c.lastActive > o.at - 2 || o.sent != nil else { continue }
            feed.queue.async { [feed] in
                let there = ChatDelivery.landed(o.text, in: feed.peek(c.conversation, keep: 200).entries, since: o.at)
                DispatchQueue.main.async {
                    guard self.typing != o.id, let i = self.outbox.firstIndex(where: { $0.id == o.id }), self.outbox[i].sent == o.sent else { return }
                    if there { self.arrived(o); self.say("It's in the chat in Claude.") } else if lost { self.outbox[i].held = Outgoing.notThere }
                }
            }
        }
        for e in errands where e.isOpen && !e.chat.hasPrefix("mate-") {
            let c = chats.first { $0.id == e.chat }, o = outbox.first { Self.goes($0, e) }
            let left = c.map { c in self.left(c).contains { q in !q.text.isEmpty && (e.asked ?? e.text).hasPrefix(q.text) } } ?? false
            let quiet = still[e.chat]?.still ?? 0, tool = pulse[e.chat]?.tool ?? false
            var x = e
            let look = x.follow(.init(pending: o != nil || left, held: o?.held, state: c?.state, approval: c.map { asks[$0.conversation] != nil || stopped.contains($0.conversation) } ?? false, lastActive: max(c?.lastActive ?? 0, pulse[e.chat]?.moved ?? 0), still: quiet, tool: tool), now: now)
            if x != e { edit(e.id) { $0 = x } }
            guard look, let c else { continue }
            let since = x.begun, was = x.state
            feed.queue.async { [feed] in
                let l = feed.peek(c.conversation, keep: 400).entries
                let r = ChatDelivery.reading(x.asked, in: l, since: since), next = was == .working ? nil : ChatDelivery.saidSince((x.ended ?? since) + 1, in: l)
                DispatchQueue.main.async {
                    guard let y = self.errands.first(where: { $0.id == e.id }), y.state == was, y.begun == since else { return }
                    self.edit(e.id) { $0.read(r, next: next, lastActive: c.lastActive, now: now); if let t = $0.result { $0.result = BoardNote.clip(t, 6000) } }
                    if case .answer(let t) = r, let z = self.errands.first(where: { $0.id == e.id }), z.state != was, z.state == .asks || z.state == .done { self.team.answered(chat: e.chat, t) }
                }
            }
        }
    }
    /// The chats your main chat can hand something to: not Codex's (nothing can write to those) or cleaned-up ones.
    private var reachable: [AgentChat] { AgentBoard.list(chats, book: book, filter: .all).filter { $0.source != .here && $0.source != .codex && !$0.gone } }
    private func reach(_ title: String, _ text: String) -> String? {
        // A project's name means the one chat you have for it, if there's only one it can be.
        (reachable.first { Hub.sameName($0.title, title) } ?? Hub.only(title, in: reachable, now: Date().timeIntervalSince1970)).flatMap { reach($0, text, away: true) }
    }
    private func reach(_ c: AgentChat, _ text: String, away: Bool) -> String? {
        return deliver(text, to: c, away: away) ? c.id : nil
    }
    /// The real chat an old copy was made from.
    func original(_ mate: String) -> AgentChat? { team.team.old?.first { $0.id == mate }?.from.flatMap { id in chats.first { $0.id == id } } }

    // MARK: The team

    /// Someone new, with a Gremlet nobody else on the team has.
    @discardableResult
    func hire(folder: String, name: String = "", job: String = "", keeper: String? = nil, _ more: (inout Teammate) -> Void = { _ in }) -> String? {
        let taken = Set(team.team.mates.compactMap { book.keepers[$0.chatID] })
        let who = keeper.flatMap { taken.contains($0) ? nil : $0 } ?? cast.filter { !taken.contains($0) && !book.keepers.values.contains($0) }.pick ?? cast.filter { !taken.contains($0) }.pick ?? cast.pick
        var m = Teammate(name: team.team.free(name.isEmpty ? who.flatMap { species[$0]?.info.name } ?? "Agent" : name), job: job, folder: folder, at: Date().timeIntervalSince1970)
        more(&m)
        change { $0.keepers[m.chatID] = who }
        team.change { $0.mates.append(m) }
        return m.id
    }
    func keeper(mate id: String) -> LoadedSpecies? { (book.keepers["mate-" + id] ?? cast.first).flatMap { species[$0] } }
    func chat(mate id: String) -> AgentChat? { chats.first { $0.id == "mate-" + id } }

    /// Your projects nobody on the team looks after yet.
    var orphans: [AgentBoard.Project] {
        let have = Set(team.team.mates.filter(\.looksAfter).compactMap { AgentProject.root($0.folder) })
        return AgentBoard.projects(chats.filter { $0.source != .here }, book: book).filter { p in p.folder.map { !have.contains($0) && FileManager.default.fileExists(atPath: $0) } ?? false }
    }
    /// One for each project. They read up on it when you first talk to them, so this costs nothing.
    func makeTeam() {
        let l = orphans.prefix(12)
        for p in l { join(p.folder!) }
        say(l.isEmpty ? "Every project already has someone." : "\(l.count) new on the team, one for each project.")
    }
    @discardableResult
    func join(_ folder: String) -> String? { hire(folder: folder, job: "Looks after \(AgentProject.name(folder)). Reads up on it before answering.") { $0.trust = team.team.newTrust ?? .ask } }
    /// What everybody may do alone, now and whoever joins later.
    func trustAll(_ t: Teammate.Trust) {
        team.change { $0.newTrust = t }
        for x in team.team.mates { team.trust(x.id, t) }
        say("Everyone: \(t.title.lowercased()).")
    }

    /// The page that puts a cursor in the box you talk to the lead with.
    @Published var talkFocus = 0

    /// The main chat is always there. Somebody joins for a project the first time you want something done in it, and
    /// nothing is sent to Claude until you say something.
    func ensureLead() {
        guard team.team.lead == nil else { return }
        let home = feed.folder.appendingPathComponent("Team/Lead")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The lead only passes things on, so the quicker model does it.
        if let id = hire(folder: home.path, job: "", { $0.leads = true; $0.model = "sonnet" }) { team.load(id) }
    }
    static func chooseFolders() -> [String] {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true; p.prompt = "Add"
        return p.runModal() == .OK ? p.urls.map(\.path) : []
    }
    /// Another project for the team.
    func addProjects() {
        let ids = Self.chooseFolders().compactMap { f in team.team.mates.contains { $0.looksAfter && $0.folder == f } ? nil : join(f) }
        if let id = ids.first { page = .mate(id); say(ids.count == 1 ? "\(team.team[id]?.name ?? "Someone") looks after it now." : "\(ids.count) new on the team.") }
    }
    /// Your words to the lead.
    /// One that starts with "@" and a project's name or a chat's title goes straight there.
    /// `away`: you wrote it on your phone, so the window stays on whatever it shows.
    func tellLead(_ t: String, away: Bool = false) {
        ensureLead(); if !away { page = .home }
        let l = orphans.filter { p in !reachable.contains { $0.title.lowercased() == p.name.lowercased() } }, open = reachable
        // The longest name that fits wins, whoever has it.
        guard let (id, what) = Team.called(t, team.team.callable.map { ($0.0, "m" + $0.1) } + l.map { ($0.name, "p" + $0.folder!) } + open.map { ($0.title, "c" + $0.id) }), !id.hasPrefix("m") else { team.tellLead(t); return }
        if id.hasPrefix("p"), let c = Hub.only(AgentProject.name(String(id.dropFirst())), in: open, now: Date().timeIntervalSince1970) {
            if let r = reach(c, what, away: away) { gave(r, title: nil, what); team.left(what, chat: r, wrote: t) }
            return
        }
        if id.hasPrefix("p") { if let x = join(String(id.dropFirst())) { team.tell(x, what, wrote: t) }; return }
        guard let c = open.first(where: { "c" + $0.id == id }), let r = reach(c, what, away: away) else { return }
        gave(r, title: nil, what); team.left(what, chat: r, wrote: t)
    }
    /// Puts "@name " in the main chat's box, with the cursor after it.
    func address(_ name: String) {
        ensureLead(); page = .home
        if let l = team.team.lead { team.draft[l.id] = "@\(name) " }
        talkFocus += 1
    }
    /// Something on the task list gets going.
    func start(_ p: AgentBook.Plan) {
        change { b in if let i = b.plans.firstIndex(where: { $0.id == p.id }) { b.plans[i].lane = .now } }
        tellLead("Get this going now: \(p.text)" + (p.folder.map { " (project: \(AgentProject.name($0)))" } ?? ""))
    }
    /// Goes to it in this window.
    func show(_ c: AgentChat) { if c.source == .here { open(c) } else { search = ""; page = .chats(.all); selected = c.id } }

    /// Busy? Someone else takes this one, with their own copy of the project.
    func helper(for id: String, _ text: String) {
        guard let m = team.team[id] else { return }
        let own = Self.isRepo(AgentProject.root(m.folder) ?? m.folder)
        guard let h = hire(folder: own ? AgentProject.root(m.folder) ?? m.folder : m.folder, name: m.name, job: m.job, { $0.helps = m.id; $0.ownCopy = own; $0.trust = m.trust; $0.model = m.model }) else { return }
        team.send(text, to: h); say("\(team.team[h]?.name ?? "A helper") is on it\(own ? ", in its own copy of the project" : "").")
    }
    func openRoom(_ members: [String], name: String) {
        guard members.count > 1 else { say("A room needs at least two."); return }
        let r = Room(name: name.isEmpty ? members.compactMap { team.team[$0]?.name }.joined(separator: ", ") : name, members: members)
        team.change { $0.rooms.append(r) }
        page = .room(r.id)
    }
    func letGo(_ m: Teammate) {
        let a = NSAlert()
        a.messageText = "Let \(m.name) go?"
        a.informativeText = "Its chat here is deleted, and it leaves its rooms and playbooks. Files it changed stay as they are."
        a.addButton(withTitle: "Let Go"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        page = m.leads == true ? .home : .chats(.all); team.letGo(m.id)
    }

    private func turned() {
        keepSelection()
        if page == .home { if let l = team.team.lead { team.load(l.id); if let c = chat(mate: l.id), c.state == .done { handled(c, quietly: true) } }; return }
        guard case .mate(let id) = page else { if page == .copies { lookAtCopies() }; if page == .running { lookAtRunning() }; return }
        team.load(id); selected = "mate-" + id
        if let c = chat(mate: id), c.state == .done { handled(c, quietly: true) }
    }

    // MARK: Copies of projects, and what's running

    struct Copy: Identifiable, Equatable { var id: String { path }; var path: String; var project: String; var root: String; var branch: String?; var changed: Int; var extra: Int; var used: Double; var who: String? }
    struct Running: Identifiable, Equatable { var id: Int32; var title: String; var place: String; var cpu: Double; var memory: Double; var chat: String?; var ours: Bool }
    @Published private(set) var copies: [Copy]?
    @Published private(set) var running: [Running]?

    func lookAtCopies() {
        let roots = Set(folders.compactMap { AgentProject.root($0) }), who = chats
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [Copy] = []
            for r in roots.sorted() where Self.isRepo(r) {
                let l = AgentBoard.worktrees(AgentFeed.run(["-C", r, "worktree", "list", "--porcelain"]) ?? "")
                guard let main = l.first else { continue }
                for w in l.dropFirst() where FileManager.default.fileExists(atPath: w.path) {
                    let g = AgentFeed.git(w.path)
                    let extra = Int((AgentFeed.run(["-C", w.path, "rev-list", "--count", "HEAD", "^" + main.head]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
                    let at = Double((AgentFeed.run(["-C", w.path, "log", "-1", "--format=%ct"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                    // Somebody whose conversation lives in it.
                    let c = who.filter { $0.folder == w.path || $0.folder.hasPrefix(w.path + "/") }.max { $0.lastActive < $1.lastActive }
                    out.append(Copy(path: w.path, project: (r as NSString).lastPathComponent, root: r, branch: w.branch, changed: g.changed, extra: g.repo ? extra : 1, used: max(at, c?.lastActive ?? 0), who: c?.title))
                }
            }
            DispatchQueue.main.async { self.copies = out.sorted { $0.used > $1.used } }
        }
    }
    /// Only ever a copy with nothing in it that isn't in the project already; git checks again itself.
    func remove(_ c: Copy) {
        guard c.changed == 0, c.extra == 0 else { return }
        guard !chats.contains(where: { $0.state == .working && $0.folder.hasPrefix(c.path) }), !team.team.mates.contains(where: { $0.workFolder == c.path }) else { say("Someone still works in that one."); return }
        let a = NSAlert()
        a.messageText = "Remove this copy of \(c.project)?"
        a.informativeText = "\(c.path)\n\nEverything in it is already in the project."
        a.addButton(withTitle: "Remove Copy"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        say(AgentFeed.run(["-C", c.root, "worktree", "remove", c.path]) != nil ? "Removed." : "Git wouldn't remove it, so it's still there.")
        lookAtCopies()
    }
    func lookAtRunning() {
        let ours = team.running, who = chats
        DispatchQueue.global(qos: .userInitiated).async {
            let ps = AgentFeed.run(["-axo", "pid=,ppid=,pcpu=,rss=,comm="], tool: "/bin/ps") ?? ""
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
            let known = Dictionary(((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
                .compactMap { (try? Data(contentsOf: $0)).flatMap(AgentProcess.parse) }.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            let l = AgentBoard.processes(ps).map { p -> Running in
                let k = known[p.pid], c = k.flatMap { k in who.first { $0.conversation == k.conversation || $0.id == k.host } }, mine = ours[p.pid] ?? ours[p.parent]
                return Running(id: p.pid, title: mine ?? c?.title ?? "Claude", place: mine != nil ? "This window" : c.map { $0.source.label ?? "Claude app" } ?? "Somewhere else", cpu: p.cpu, memory: p.memory, chat: c?.id, ours: mine != nil)
            }
            DispatchQueue.main.async { self.running = l.sorted { $0.memory > $1.memory } }
        }
    }

    func left(_ c: AgentChat) -> [DeskQueued] { desk.left(for: c.conversation) }
    func takeBack(_ q: DeskQueued) { desk.takeBack(q.id); objectWillChange.send() }
    func stop(_ c: AgentChat) { if c.source == .here { team.stop(String(c.id.dropFirst(5))); return }; desk.stop(c.conversation); say("It stops before its next step.") }

    func answer(_ a: DeskAsk, _ action: String, text: String? = nil) { desk.answer(a.id, action: action, text: text); asks = desk.asksHere }
    func handBack(_ a: DeskAsk) { desk.handBack(a.id); asks = desk.asksHere }

    func handled(_ c: AgentChat, quietly: Bool = false) {
        change { $0.seen[c.id] = Date().timeIntervalSince1970 }
        if let i = chats.firstIndex(where: { $0.id == c.id }) { chats[i].state = c.state == .working ? .working : .idle }
        if !quietly { keepSelection() }
    }
    func pin(_ c: AgentChat) { change { $0.togglePin(c.id) } }
    func isTidied(_ c: AgentChat) -> Bool { book.tidied.contains(c.id) }
    func tidy(_ c: AgentChat) {
        let next = shown.drop { $0.id != c.id }.dropFirst().first?.id
        change { if !$0.tidied.insert(c.id).inserted { $0.tidied.remove(c.id) } }
        if !shown.contains(where: { $0.id == c.id }) { selected = next; keepSelection() }
    }
    func reveal(_ c: AgentChat) { if let f = c.projectFolder { NSWorkspace.shared.open(URL(fileURLWithPath: f)) } }
    func openPullRequest(_ c: AgentChat) { if let u = c.pullRequest.flatMap(URL.init(string:)), u.scheme == "https" { NSWorkspace.shared.open(u) } }

    // MARK: New agents

    /// Folders to choose from: your projects, newest first.
    var folders: [String] { AgentBoard.projects(chats, book: book).compactMap(\.folder).filter { FileManager.default.fileExists(atPath: $0) } }
    static func isRepo(_ folder: String) -> Bool { FileManager.default.fileExists(atPath: folder + "/.git") }

    func newAgent(prompt: String = "", plan: AgentBook.Plan? = nil) {
        var d = Draft()
        if case .project(let p) = filter, let f = AgentBoard.projects(chats, book: book).first(where: { $0.name == p })?.folder { d.folder = f }
        else if let f = current?.projectFolder, FileManager.default.fileExists(atPath: f) { d.folder = f }
        if let f = plan?.folder { d.folder = f }
        d.prompt = plan?.text ?? prompt; d.plan = plan?.id
        // Somebody's already busy in there: suggest a separate copy.
        d.ownCopy = Self.isRepo(d.folder) && chats.contains { $0.state == .working && $0.projectFolder == d.folder }
        palette = nil; draft = d
    }

    func start() {
        guard let d = draft else { return }
        let t = d.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { say("Tell it what to do first."); return }
        if d.later {
            desk.pins.saw(folder: d.folder)
            let id = d.folder == FileManager.default.homeDirectoryForCurrentUser.path ? PinShelf.home : DeskPin.id(folder: d.folder)
            if id != PinShelf.home { desk.pins.pin(project: id) }
            let c = Calendar.current.dateComponents([.hour, .minute], from: d.time)
            let when = String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0) + (d.days.isEmpty ? "" : " " + d.days.sorted().map(String.init).joined())
            guard let s = desk.schedule.add(pin: id, title: (d.folder as NSString).lastPathComponent, message: t, when: when) else { say("That couldn't be scheduled."); return }
            schedules = desk.schedule.all; say("Planned: \(s.when()).")
        } else if d.terminal {
            let own = d.ownCopy && Self.isRepo(d.folder)
            guard PinShelf.launch(folder: d.folder, claude: (own ? ["--worktree=gremlet-\(UUID().uuidString.prefix(4).lowercased())"] : []) + ["--", t]) else { say("Terminal wouldn't open."); return }
            say("A new agent is starting in Terminal.")
        } else if let id = hire(folder: d.folder, name: d.name.trimmingCharacters(in: .whitespaces), job: d.job.trimmingCharacters(in: .whitespaces), { $0.trust = d.trust; $0.model = d.model; $0.ownCopy = d.ownCopy && Self.isRepo(d.folder) }) {
            page = .mate(id); team.send(t, to: id)
        }
        if !d.later {
            if let p = d.plan { change { b in if let i = b.plans.firstIndex(where: { $0.id == p }) { b.plans[i].lane = .now } } }
        }
        remember(t)
        draft = nil
    }
    private func remember(_ t: String) {
        let now = Date().timeIntervalSince1970
        if let i = prompts.firstIndex(where: { $0.text == t }) { prompts[i].used += 1; prompts[i].at = now }
        else if t.count <= 400 { prompts.append(SavedPrompt(id: UUID().uuidString, text: t, used: 1, at: now)) }
        prompts = Array(prompts.sorted { ($0.used, $0.at) > ($1.used, $1.at) }.prefix(30)); savePrompts()
    }
    func forget(_ p: SavedPrompt) { prompts.removeAll { $0.id == p.id }; savePrompts() }
    private func savePrompts() { if let d = try? JSONEncoder().encode(prompts) { UserDefaults.standard.set(d, forKey: "agents.prompts") } }

    /// The lead says where everyone stands.
    func roundUp() {
        page = .home
        guard let l = team.team.lead, team.status[l.id]?.busy != true else { return }
        team.send("Where does everything stand, and what needs me first?", to: l.id)
    }

    // MARK: The plan

    func addPlan(_ text: String, chat: AgentChat? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        change { $0.plans.append(.init(id: UUID().uuidString, text: t, lane: .next, folder: chat?.projectFolder, chat: chat?.id, at: Date().timeIntervalSince1970)) }
        if chat != nil { say("It's on the plan, under Next.") }
    }
    func shift(_ p: AgentBook.Plan, _ n: Int) { change { $0.shift(p.id, by: n) } }
    func remove(_ p: AgentBook.Plan) { change { $0.plans.removeAll { $0.id == p.id } } }
    func go(to p: AgentBook.Plan) { if let c = p.chat, c.hasPrefix("mate-") { page = .mate(String(c.dropFirst(5))) } else if let c = p.chat { search = ""; page = .chats(.all); selected = c } }
    func unschedule(_ s: DeskSchedule) { desk.schedule.remove(s.id); schedules = desk.schedule.all }

    // MARK: The copies

    var keeps: Bool {
        get { AgentFeed.keeps }
        set {
            objectWillChange.send(); AgentFeed.keeps = newValue
            guard newValue else { say("No new copies. The ones already kept stay until you delete them."); return }
            feed.queue.async { [feed] in feed.startOver() }
            lastCatchUp = 0; say("Keeping copies again.")
        }
    }
    func deleteCopies() {
        let a = NSAlert()
        a.messageText = "Delete the copies Gremlets kept?"
        a.informativeText = "Conversations Claude has already cleaned up will be gone for good. Claude's own files aren't touched. Gremlets also stops keeping new copies."
        a.addButton(withTitle: "Delete Copies"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        AgentFeed.keeps = false; objectWillChange.send()
        feed.queue.async { [feed] in feed.forgetWords() }
        say("The copies are deleted.")
    }

    // MARK: ⌘K

    struct Command: Identifiable { var id: String; var title: String; var detail: String; var chat: AgentChat?; var run: () -> Void }
    var commands: [Command] {
        let q = (palette ?? "").lowercased().split(separator: " ")
        func fits(_ s: String) -> Bool { let l = s.lowercased(); return q.allSatisfy { l.contains($0) } }
        let c = current
        var acts: [Command] = [
            Command(id: "home", title: "Main chat", detail: "Talk to everyone from one place", run: { self.page = .home; self.talkFocus += 1 }),
            Command(id: "new", title: "New agent", detail: "N", run: { self.newAgent() }),
            Command(id: "next", title: "Next one that needs you", detail: "W", run: { self.nextWaiting() }),
            Command(id: "round", title: "Round everyone up", detail: "Your main chat says where they all stand", run: { self.roundUp() }),
            Command(id: "plan", title: "Tasks", detail: "", run: { self.page = .plan }),
            Command(id: "playbooks", title: "Playbooks", detail: "Jobs that go step by step", run: { self.page = .playbooks }),
            Command(id: "lessons", title: "Lessons", detail: "What every agent knows about you", run: { self.page = .lessons }),
            Command(id: "copies", title: "Project copies", detail: "", run: { self.page = .copies }),
            Command(id: "running", title: "Running now", detail: "", run: { self.page = .running }),
        ]
        if let c, c.state != .idle, c.state != .working { acts.append(Command(id: "handled", title: "Mark as handled: \(c.title)", detail: "H", run: { self.handled(c) })) }
        let projects = AgentBoard.projects(chats, book: book).map { p in Command(id: "p-" + p.name, title: "Project: \(p.name)", detail: "\(p.count) chats", run: { self.search = ""; self.page = .chats(.project(p.name)) }) }
        let people = AgentBoard.list(chats, book: book, filter: .all).map { c in
            Command(id: c.id, title: c.title, detail: c.project, chat: c, run: { self.search = ""; if c.source == .here { self.open(c) } else { self.page = .chats(.all); self.selected = c.id } })
        } + team.team.rooms.map { r in Command(id: r.id, title: r.name, detail: "Room", run: { self.page = .room(r.id) }) }
        let all = q.isEmpty ? people.prefix(6) + acts + projects.prefix(4) : people + acts + projects
        return Array(all.filter { q.isEmpty || fits($0.title + " " + $0.detail) }.prefix(12))
    }
    func runPick() {
        let c = commands
        guard c.indices.contains(palettePick) else { return }
        palette = nil; c[palettePick].run()
    }
}
