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
    @Published var search = "" { didSet { if search != oldValue { look() } } }
    @Published private(set) var hits: [String: String] = [:]
    @Published var selected: String? { didSet { if selected != oldValue { reply = ""; peek = nil; git = AgentFeed.Git(); loadPeek() } } }
    @Published private(set) var peek: AgentFeed.Peek?
    @Published private(set) var git = AgentFeed.Git()
    @Published var reply = ""
    @Published var draft: Draft?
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
    private let bookFile: URL, outFile: URL
    var isOpen = false
    /// Your phone shows the board, so it's kept as fresh as an open window.
    var onPhone = false
    /// In front, with you in it.
    var inUse: () -> Bool = { false }

    init(species: [String: LoadedSpecies], desk: DeskLink) {
        self.species = species; self.desk = desk
        cast = species.values.filter { $0.info.family != "versiontwo" }.map(\.info.id).sorted()
        feed = AgentFeed()
        team = TeamModel(folder: feed.folder)
        bookFile = feed.folder.appendingPathComponent("book.json"); outFile = feed.folder.appendingPathComponent("outbox.json")
        if let b = Salvage.file(AgentBook.self, bookFile) { book = b }
        if let p = UserDefaults.standard.savedList(SavedPrompt.self, "agents.prompts") { prompts = p }
        else {
            prompts = ["Explain how this project works, in plain words, and what state it's in.", "Find the most important bug here, show me how you know, then fix it.",
                       "Run every test. If one fails, tell me why before changing anything.", "Look over the latest changes and tell me what could go wrong."]
                .enumerated().map { SavedPrompt(id: "p\($0.offset)", text: $0.element, used: 0, at: 0) }
        }
        if let d = try? Data(contentsOf: outFile), let l = try? JSONDecoder().decode([Outgoing].self, from: d) { outbox = l }
        // Copies older versions made step aside for the real chats, which are pinned so they're easy to find.
        var real: [String] = []; team.change { real = $0.retireCopies() }
        for id in real where !book.pinned.contains(id) { book.togglePin(id) }
        if !real.isEmpty { save() }
        team.changed = { [weak self] in self?.teamChanged() }
        team.say = { [weak self] in self?.say($0) }
        team.looking = { [weak self] id in guard let self else { return false }; return self.inUse() && self.isOpen && (self.page == .mate(id) || self.page == .home && self.team.team.lead?.id == id) }
        team.news = { [weak self] in
            guard let self else { return "" }
            return self.team.team.news(self.chats, alone: self.orphans.map(\.name), plans: self.book.plans, now: Date().timeIntervalSince1970)
        }
        team.find = { [weak self] name in
            guard let self else { return nil }
            if let x = self.team.team.who(name) { return x.id }
            // A project nobody has yet: someone joins for it, with the same say as the others.
            guard let p = self.orphans.first(where: { $0.name.lowercased() == name.trimmingCharacters(in: .whitespaces).lowercased() }) else { return nil }
            return self.join(p.folder!)
        }
        // (Written by the main chat, not by you, and it says so.)
        team.reach = { [weak self] title, text in self?.reach(title, "(Passed on by my Gremlets main chat, an AI, from what I asked it.) " + text) }
        team.task = { [weak self] in self?.addPlan($0) }
        team.handled = { [weak self] id in self?.change { $0.seen["mate-" + id] = Date().timeIntervalSince1970 } }
    }

    // MARK: Keeping up

    /// Called every second or so. Looks at the files every few seconds while the window is open, now and then otherwise.
    func tick(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        team.tick(); pump()
        if isOpen {
            if asks != desk.asksHere { asks = desk.asksHere }
            if limits != desk.limits { limits = desk.limits }
            if schedules != desk.schedule.all { schedules = desk.schedule.all }
        }
        guard !scanning, force || now - lastScan > (isOpen || onPhone ? 4 : 20) else { return }
        scanning = true; lastScan = now
        let wait = waiting(), seen = book.seen, read = force || now - lastCatchUp > (isOpen || onPhone ? 12 : 120) || !ready
        if read { lastCatchUp = now }
        feed.queue.async { [feed] in
            // The list first (the app's own chats are known at once), then the words, then the list with them.
            var out = feed.scan(waiting: wait, seen: seen)
            if read {
                DispatchQueue.main.async { if !self.ready { self.reading = true; self.take(out, first: true) } }
                if feed.catchUp() { out = feed.scan(waiting: wait, seen: seen) }
            }
            DispatchQueue.main.async { self.scanning = false; self.reading = false; self.take(out, first: !self.ready); self.ready = true }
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
        bringAnswers()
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

    private func look() {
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
    /// Chats the main chat passed something to, and when: their answer comes back to it.
    private var expecting: [String: Double] = [:]
    private func saveOutbox() {
        guard let d = try? JSONEncoder().encode(outbox) else { return }
        try? d.write(to: outFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outFile.path)
    }
    func outgoing(_ c: AgentChat) -> [Outgoing] { outbox.filter { $0.chat == c.id } }
    func takeBack(_ o: Outgoing) { if typing != o.id { outbox.removeAll { $0.id == o.id } } }

    /// `away`: written on your phone, so nothing here can wait for you to press a key.
    @discardableResult
    func deliver(_ t: String, to c: AgentChat, away: Bool = false) -> Bool {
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
            let o = Outgoing(chat: c.id, text: t, at: Date().timeIntervalSince1970)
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
        typing = o.id; outbox[i].held = nil
        claude.send(o.text, to: o.chat) { [weak self] r in
            guard let self else { return }
            self.typing = nil
            switch r {
            case .sent: self.outbox.removeAll { $0.id == o.id }; self.say("Sent. It's in the chat in Claude too."); self.tick(force: true)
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
        guard typing == nil, let o = outbox.first(where: { $0.held == nil }), ClaudeBox.allowed, !ClaudeBox.locked, ClaudeBox.quiet > 3 else { return }
        go(o)
    }
    private func bringAnswers() {
        for (id, at) in expecting {
            guard let c = chats.first(where: { $0.id == id }), c.state != .working, c.lastActive > at, !outbox.contains(where: { $0.chat == id }) else { continue }
            feed.queue.async { [feed] in
                guard let t = ChatDelivery.answer(in: feed.peek(c.conversation).entries, since: at) else { return }
                DispatchQueue.main.async { if self.expecting[id] == at { self.expecting[id] = nil; self.team.answered(chat: id, t) } }
            }
        }
    }
    /// The chats your main chat can hand something to: not Codex's (nothing can write to those) or cleaned-up ones.
    private var reachable: [AgentChat] { AgentBoard.list(chats, book: book, filter: .all).filter { $0.source != .here && $0.source != .codex && !$0.gone } }
    private func reach(_ title: String, _ text: String) -> String? {
        let t = title.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”")).lowercased()
        return reachable.first { $0.title.lowercased() == t }.flatMap { reach($0, text, away: true) }
    }
    private func reach(_ c: AgentChat, _ text: String, away: Bool) -> String? {
        expecting[c.id] = Date().timeIntervalSince1970
        return deliver(text, to: c, away: away) ? c.id : nil
    }
    /// The real chat an old copy was made from.
    func original(_ mate: String) -> AgentChat? { team.team.old?.first { $0.id == mate }?.from.flatMap { id in chats.first { $0.id == id } } }

    // MARK: The team

    /// Someone new, with a Gremlet nobody else on the team has.
    @discardableResult
    func hire(folder: String, name: String = "", job: String = "", keeper: String? = nil, _ more: (inout Teammate) -> Void = { _ in }) -> String? {
        let taken = Set(team.team.mates.compactMap { book.keepers[$0.chatID] })
        let who = keeper.flatMap { taken.contains($0) ? nil : $0 } ?? cast.filter { !taken.contains($0) && !book.keepers.values.contains($0) }.randomElement() ?? cast.filter { !taken.contains($0) }.randomElement() ?? cast.randomElement()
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
        if id.hasPrefix("p") { if let x = join(String(id.dropFirst())) { team.tell(x, what, wrote: t) }; return }
        guard let c = open.first(where: { "c" + $0.id == id }), let r = reach(c, what, away: away) else { return }
        team.left(what, chat: r, wrote: t)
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
