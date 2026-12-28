import AppKit
import Network
import UniformTypeIdentifiers
import Carbon.HIToolbox
import ServiceManagement
import GremletsCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var species: [String: LoadedSpecies] = [:]
    private let world = World()
    private var overlay: OverlayController!
    private var statusItem: NSStatusItem!
    private var defaultStatusImage: NSImage?
    private var lastIconSwap: CFTimeInterval = 0
    private var timer: Timer?
    private var currentRate: Double = 0
    private var lastTick = CACurrentMediaTime()
    private var lastWindowPoll: Double = 0
    private var lastWindowChange: Double = -10
    private var lastWindowSignature: [Int: Rect] = [:]
    private var paused = false
    private var voice = Voice()
    private let perf = PerfMonitor(enabled: ProcessInfo.processInfo.environment["GREMLETS_PERF"] == "1")

    private let rosterKey = "roster"

    // Companion features.
    private let bonds = BondStore()
    private let focus = FocusTimer()
    private lazy var homeWindow = HomeWindow { [unowned self] in self.menuParts() }
    private var control: ControlServer?
    private var lastHousekeeping = CACurrentMediaTime()
    private var lastTitle: String? = ""
    private var remindersOn: Bool {
        get { UserDefaults.standard.bool(forKey: "reminders") }
        set { UserDefaults.standard.set(newValue, forKey: "reminders") }
    }
    private var lastReminder = Date()
    /// Little events (meteor showers, festivals, the ferry, the merchant) on or off.
    private var epicEvents: Bool {
        get { UserDefaults.standard.object(forKey: "events.epic") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "events.epic") }
    }
    private let groveKey = "grove.v1"
    private let bonsaiKey = "bonsai.v1"
    private var bonsaiDirty = false
    /// The saved garden has been read. Before that nothing is saved, or an empty garden would go over it.
    private var gardenLoaded = false
    /// When each regular chore is next due (a chore on "% 60 == 0" was skipped whenever no tick landed on that second).
    private var nextDue: [String: CFTimeInterval] = [:]
    private var nextReminderIsWater = true


    // Presence: hide on calls / boss key, nap while you're away, calmer on Low Power Mode.
    private var presence = PresenceTracker()
    private var manuallyHidden = false
    private var hideHotKey: HotKey?
    private let focusLog = FocusLogStore()
    private let garden = FocusGardenModel()
    private let meetings = MeetingWatcher()
    private var lastCareCheck = 0.0, lastHungryNudge = -1e9, lastBedtimeNudge = -1e9, lastMusicCheck = 0.0, lastMeetingCheck = 0.0
    /// Claude's work per day, for the phone's stats and the evening recap (ClaudeStats.swift).
    private lazy var stats: StatsBook = {
        let d = UserDefaults.standard
        var days: [String: DayStats] = [:]
        if let v = d.savedMap(DayStats.self, "stats.days.v1") { days = v }
        let book = StatsBook(days: days)
        if !d.bool(forKey: "stats.seeded") {
            // Start lifetime numbers from the sessions already on record.
            for r in buddy.sessionLog.recent {
                book.seed(day: StatsBook.dayKey(r.started), sessions: 1, tasks: r.tasks.count, edits: r.edits, tests: r.testsPassed.count)
            }
            if let data = try? JSONEncoder().encode(book.days) { d.set(data, forKey: "stats.days.v1") }
            d.set(true, forKey: "stats.seeded")
        }
        return book
    }()
    private var statsSavedAt: Double = 0
    private func saveStats(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        guard force || now - statsSavedAt > 30 else { return }
        statsSavedAt = now
        if let data = try? JSONEncoder().encode(stats.days) { UserDefaults.standard.set(data, forKey: "stats.days.v1") }
    }
    /// The iPhone widget (ios/, WidgetLink.swift).
    private let widget = WidgetLink()
    /// Every AI on this Mac, counted ("Strava for AI", AIStatsFeed.swift): Home's AI stats and the phone's Stats tab.
    private lazy var aiFeed: AIStatsFeed = {
        let f = AIStatsFeed()
        f.pairing = { [weak self] in self?.widget.pairing ?? self?.statsJoin }
        f.joinedOnly = { [weak self] in self?.widget.pairing == nil && self?.statsJoin != nil }
        f.onChange = { [weak self] in self?.rebuildMenu() }
        return f
    }()
    /// Pushes to the paired iPhone: alerts, the Live Activity and widget redraws (PushLink.swift).
    private lazy var push: PushLink = {
        let p = PushLink(pairing: { [weak self] in self?.widget.pairing })
        p.onShowSession = { [weak self] id in self?.showSession(id: id) }
        p.onChange = { [weak self] in self?.rebuildMenu() }
        p.onDesk = { [weak self] n in guard let self else { return }; if !self.board.phone(n) { self.desk.phone(n) } }
        p.hasOpenAsk = { [weak self] id in self?.desk.hasOpen(session: id) ?? false }
        p.fastPoll = { [weak self] in self.map { $0.desk.wantsFastPoll || $0.board.watched } ?? false }
        return p
    }()
    /// The remote desk: Claude's prompts answered from the iPhone, queued tasks, `gremlet watch` jobs, the overnight
    /// report and the stuck / usage guards (DeskLink.swift).
    private lazy var desk: DeskLink = {
        let k = DeskLink()
        k.phoneReady = { [weak self] in
            guard let self else { return false }
            return self.widget.isPaired && self.push.hasKey && self.push.phoneKnown
        }
        k.pairing = { [weak self] in self?.widget.pairing }
        k.shortID = { [weak self] key in self?.claudeBoard.id(forKey: key) }
        k.key = { [weak self] id in self?.claudeBoard.key(forID: id) }
        k.projectName = { [weak self] p in self.map { $0.claudeBoard.name(p, showNames: $0.phoneNames) } ?? p }
        k.showDetails = { [weak self] in self?.phoneNames ?? false }
        k.doneAlerts = { [weak self] in self?.push.doneAlerts ?? true }
        k.liveSessions = { [weak self] in self?.buddy.openSessions ?? [:] }
        k.sendAlert = { [weak self] title, body, category, urgent, extra, collapse in
            self?.push.sendDesk(title: title, body: body, category: category, urgent: urgent, extra: extra, collapse: collapse)
        }
        k.jobsChanged = { [weak self] alert in
            guard let self else { return }
            if self.widget.isPaired { self.push.liveChanged(self.liveClaude(), alert: alert) }
        }
        k.say = { [weak self] text in
            guard let self, let id = self.world.say() else { return }
            self.overlay.handle(self.world.drainEvents())
            self.overlay.showBubble(text, on: id, seconds: 8)
        }
        k.lookingAtAgents = { [weak self] in self?.agents.isInUse ?? false }
        k.asksPosted = { DispatchQueue.main.async { [weak self] in self?.push.widgetNoteSent() } }
        k.onChange = { [weak self] in
            guard let self else { return }
            self.rebuildMenu()
            // An ask opened or was answered: the Lock Screen's answer buttons follow (no-op when nothing changed).
            if self.widget.isPaired { self.push.liveChanged(self.liveClaude(), alert: nil) }
        }
        return k
    }()
    /// Every AI conversation in one window (AgentsWindow.swift).
    private lazy var agents: AgentsWindow = {
        let m = AgentsModel(species: species, desk: desk)
        m.beside = { [weak self] in self?.buddy.keepers ?? [:] }
        m.waiting = { [weak self] in Set((self?.claudeBoard.waiting ?? []).map { $0.lowercased() }) }
        m.raise = { [weak self] w in self?.raise(window: w) }
        m.team.answered = { [weak self] c in
            guard let self, let id = self.buddy.creatureID(session: c) else { return }
            self.world.jobAnswered(id)
        }
        m.needsYou = { [weak self] c in
            guard let self, !self.agents.isInUse else { return }
            // Its own Gremlet tells you if it's out; otherwise whoever is.
            let own = self.buddy.creatureID(session: c.conversation)
            guard let id = own.flatMap({ id in self.world.creatures.contains { $0.id == id } ? id : nil }) ?? self.world.say() else { return }
            self.overlay.handle(self.world.drainEvents())
            if c.source == .here, id == own { self.world.jobNeedsAttention(id) }
            self.overlay.showBubble(DeskText.clip(c.note ?? "It's waiting for you.", 140), on: id, seconds: 12, name: c.title, note: c.source == .here ? "Needs you · right-click me to answer" : "Needs you · ⌃⌥A shows everyone")
        }
        return AgentsWindow(model: m)
    }()
    /// The main chat and the board on the iPhone (BoardLink.swift).
    private lazy var board = BoardLink(model: agents.model, desk: desk)
    private var agentsHotKey: HotKey?
    @objc func openAgents() { agents.show() }
    @objc func openAgentsNeeding() { agents.show(needsYou: true) }
    @objc private func openAgent(_ item: NSMenuItem) { agents.show(chat: item.representedObject as? String) }

    /// What each Claude session is doing, with short ids and "Project 1"-style names, for the iPhone (TerrariumNote.swift).
    /// (UserDefaults keys keep their old "terrarium." names so existing pairings and settings carry over.)
    private let claudeBoard: TerrariumBoard = {
        let b = TerrariumBoard()
        if let d = UserDefaults.standard.dictionary(forKey: "terrarium.aliases") as? [String: Int] { b.aliases = d }
        return b
    }()
    /// Send project names (and Claude's summaries) to the iPhone; off, it sees "Project 1", "Project 2"…
    private var phoneNames: Bool {
        get { UserDefaults.standard.bool(forKey: "terrarium.names") }
        set { UserDefaults.standard.set(newValue, forKey: "terrarium.names") }
    }
    /// The Gremlet that helps you: the first one out.
    private var guide: Creature? { world.creatures.first }
    private var compactPreviewUntil: CFTimeInterval = 0
    let dock = DockWatcher()
    private var liftKeysSince: CFTimeInterval?
    /// Watching the Mac: battery, the network, the screenshot tool.
    private let netMonitor = NWPathMonitor()
    private var online: Bool?
    private var batteryLowShown = false
    private var lastBatteryCheck: CFTimeInterval = 0
    private var screenshotWasVisible = false
    private let icons = DesktopIcons()
    private let controls = AppControls()
    private let dayLog = DayLog()
    private let sounds = GardenSounds()
    private var soundsAllowed: Bool { sounds.enabled && !focus.isFocusing && !presence.isHidden && !paused }
    private var nightOverride: (Bool, Date)?
    private let launchTime = CACurrentMediaTime()
    private let textBoxes = TextBoxFinder()
    private lazy var showcase: Showcase = {
        let sc = Showcase(world: world, buddy: buddy)
        sc.onFinish = { [weak self] in self?.rebuildMenu() }
        return sc
    }()
    private var lastMorning = UserDefaults.standard.string(forKey: "companion.lastMorning") ?? ""
    private var lastEvening = UserDefaults.standard.string(forKey: "companion.lastEvening") ?? ""
    private lazy var buddy: ClaudeBuddy = {
        let b = ClaudeBuddy(world: world, overlay: overlay)
        b.onChange = { [weak self] in self?.rebuildMenu() }
        b.onSessionEnded = { [weak self] r, after in self?.sessionEnded(r, after: after) }
        b.onState = { [weak self] session, project, state in self?.claudeState(session: session, project: project, state: state) }
        b.onTool = { [weak self] edit, test in
            self?.stats.tool(edit: edit, testPassed: test, at: Date().timeIntervalSince1970)
            self?.saveStats()
        }
        b.onToolCall = { [weak self] session, project, failed in self?.desk.tool(session: session, project: project, failed: failed) }
        b.onUsage = { [weak self] q in self?.desk.usage(q) }
        b.onStart = { [weak self] session in self?.desk.sessionStarted(session) }
        b.onFolder = { [weak self] path in self?.desk.pins.saw(folder: path) }
        b.keeper = { [weak self] key in self?.agents.model.keeper(conversation: key) }
        b.invite = { [weak self] sp in self?.invite(sp) }
        b.onTranscript = { [weak self] key, path in self?.desk.sawTranscript(key: key, path: path) }
        return b
    }()


    // MARK: Claude sessions

    /// A Claude session changed state: the stats and the iPhone hear about it.
    private func claudeState(session: String, project: String, state: TerrariumStatus.State?) {
        let now = Date().timeIntervalSince1970
        let shortID = claudeBoard.id(forKey: session)
        if claudeBoard.record(session: session, project: project, state: state, at: now) {
            UserDefaults.standard.set(claudeBoard.aliases, forKey: "terrarium.aliases")
            if state == .done { widget.countDone(); desk.taskDone(project: project, summary: buddy.summaries[session]) }
            offerWidgets(claude: true)
            if widget.isPaired {
                push.claudeChanged(session: shortID ?? claudeBoard.id(forKey: session) ?? session,
                                   project: claudeBoard.name(project, showNames: phoneNames), state: state,
                                   live: liveClaude(), summary: phoneNames ? buddy.summaries[session] : nil)
            }
        }
        stats.state(session: session, project: project, state: state, at: now)
        saveStats(force: true)
    }

    // MARK: The iPhone (ios/): widgets, Live Activity, alerts and the remote

    /// Which Gremlet stands for which bot on the phone, and the helpers it last heard about.
    private var phoneCast = GremletCast()
    private var phoneHelpers: [String: Int] = [:]

    /// Hands the current picture to the iPhone widget while paired.
    private func offerWidgets(claude: Bool = false) {
        agents.model.tick()
        let badge = agents.isOpen && agents.model.needs > 0 ? "\(agents.model.needs)" : nil
        if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
        guard widget.isPaired else { desk.tick(); return }
        board.tick()
        let snap = widgetSnapshot()
        widget.offer(snap, claude: claude) { [weak self] in self?.push.widgetNoteSent() }
        push.maybeRecap(snap.stats, extra: desk.recapExtras())
        let helpers = botHelpers()
        if helpers != phoneHelpers { phoneHelpers = helpers; push.liveChanged(liveClaude(), alert: nil) }
        desk.tick()
    }

    /// What the Live Activity shows: Claude's sessions with when each entered its state, and the Gremlet on duty.
    private func liveClaude() -> LiveClaude {
        let status = claudeBoard.snapshot(showNames: phoneNames)
        let now = Date().timeIntervalSince1970
        let asks = desk.liveAsks(), helpers = botHelpers()
        var items: [LiveClaude.Item] = status.sessions.map {
            .init(id: $0.id, project: $0.project, state: $0.state, since: $0.since ?? now, ask: $0.state == .waiting ? asks[$0.id] : nil)
        } + desk.liveItems()
        // A Gremlet of its own for each bot: the one beside it here if the phone has it, else one nobody else has.
        var beside: [String: String] = [:]
        for i in items {
            if let key = claudeBoard.key(forID: i.id), let c = world.creatures.first(where: { $0.id == buddy.creatureID(session: key) }) { beside[i.id] = c.species.id }
        }
        let crew = Dictionary(uniqueKeysWithValues: items.map { i in (i.id, i.state == .done ? [] : (0..<(helpers[i.id] ?? 0)).map { "\(i.id)/\($0)" }) })
        let pool = (world.creatures.map(\.species.id) + species.keys.sorted()).filter { !$0.hasSuffix("2") }   // (those aren't on the phone)
        let cast = phoneCast.assign(items.flatMap { [$0.id] + (crew[$0.id] ?? []) }, prefer: beside, pool: pool)
        for n in items.indices {
            items[n].gremlet = cast[items[n].id]
            let c = (crew[items[n].id] ?? []).compactMap { cast[$0] }
            items[n].crew = c.isEmpty ? nil : c
        }
        var live = LiveClaude(sessions: items, doneToday: widget.doneToday, lead: "kindlet")
        live.lead = live.top?.gremlet ?? pool.first ?? "kindlet"
        return live
    }

    /// How many helpers (subagents) each session has out, by the board's short id.
    private func botHelpers() -> [String: Int] {
        var out: [String: Int] = [:]
        for s in claudeBoard.snapshot(showNames: false).sessions {
            guard let key = claudeBoard.key(forID: s.id), let id = buddy.creatureID(session: key),
                  let j = world.creatures.first(where: { $0.id == id })?.job, j.helpers > 0 else { continue }
            out[s.id] = j.helpers
        }
        return out
    }

    /// "Show on Mac" from the phone: bring that Claude session's window to the front.
    private func showSession(id: String) {
        guard let key = claudeBoard.key(forID: id), let cid = buddy.creatureID(session: key),
              let c = world.creatures.first(where: { $0.id == cid }) else { return }
        NSApp.activate(ignoringOtherApps: true)
        focusSession(of: c)
    }

    /// What the iPhone widget shows: who's out (Claude's helpers first), Claude's sessions, and today's finished tasks.
    private func widgetSnapshot() -> WidgetSnapshot {
        let out = world.creatures.sorted { ($0.job?.kind == .claude ? 0 : 1) < ($1.job?.kind == .claude ? 0 : 1) }
        let status = claudeBoard.snapshot(showNames: phoneNames)
        var snap = WidgetSnapshot(at: Date().timeIntervalSince1970,
                                  gremlets: out.map { .init(species: $0.species.id, name: $0.species.name, doing: WidgetLink.doing($0)) },
                                  sessions: status.sessions.map { .init(project: $0.project, state: $0.state, id: $0.id, since: $0.since) },
                                  doneToday: widget.doneToday)
        if widget.isPaired { snap.pushReady = push.hasKey }
        snap.stats = stats.summary(now: snap.at, name: { self.claudeBoard.name($0, showNames: self.phoneNames) })
        return snap
    }

    /// The iPhone section of the menu (and of Home's settings): pair with a QR code, or the paired phone's settings.
    private func iPhoneMenuItem() -> NSMenuItem {
        guard widget.isPaired else {
            if statsJoin != nil {
                let w = NSMenuItem(title: "iPhone: sending stats", action: nil, keyEquivalent: "")
                return w
            }
            let w = NSMenuItem(title: "Connect iPhone…", action: #selector(connectIPhone), keyEquivalent: "")
            w.target = self
            w.toolTip = "On the iPhone, open Gremlets and tap Copy Code, then pick this. Your AI stats, Claude's approvals and chats show up there."
            return w
        }
        let w = NSMenuItem(title: "iPhone", action: nil, keyEquivalent: "")
        let wm = NSMenu()
        let code = NSMenuItem(title: "Show Widget Code…", action: #selector(addWidget), keyEquivalent: ""); code.target = self; wm.addItem(code)
        let off = NSMenuItem(title: "Stop Sending to the iPhone", action: #selector(removeWidget), keyEquivalent: ""); off.target = self; wm.addItem(off)
        wm.addItem(.separator())
        let status = !push.hasKey ? "Alerts: not available on this Mac yet" : (push.phoneKnown ? "Alerts: on" : "Alerts: open Gremlets on the iPhone once")
        wm.addItem(NSMenuItem(title: status, action: nil, keyEquivalent: ""))
        if let e = push.lastError { wm.addItem(NSMenuItem(title: "Last problem: \(e)", action: nil, keyEquivalent: "")) }
        if RelayBudget.limited {
            let r = NSMenuItem(title: "The relay's daily limit is used up: widget updates are paused for now", action: nil, keyEquivalent: "")
            r.toolTip = "ntfy.sh takes about 250 messages a day from one internet connection. Alerts still arrive (they go through Apple)."
            wm.addItem(r)
        }
        let test = NSMenuItem(title: "Send a Test Alert", action: push.hasKey && push.phoneKnown ? #selector(sendTestPush) : nil, keyEquivalent: "")
        test.target = self; wm.addItem(test)
        let here = NSMenuItem(title: "Alert Me Even When I'm at the Mac", action: #selector(toggleAlertsWhileHere), keyEquivalent: "")
        here.target = self; here.state = push.alertsWhileHere ? .on : .off
        here.toolTip = "Off: the iPhone only buzzes when this Mac has been idle for two minutes."
        wm.addItem(here)
        let done = NSMenuItem(title: "Alert When Claude Finishes", action: #selector(toggleDoneAlerts), keyEquivalent: "")
        done.target = self; done.state = push.doneAlerts ? .on : .off
        wm.addItem(done)
        let recap = NSMenuItem(title: "Evening Recap at 9 PM", action: #selector(toggleRecap), keyEquivalent: "")
        recap.target = self; recap.state = push.recapOn ? .on : .off
        recap.toolTip = "A summary of what Claude did today, sent to the iPhone at 9 PM."
        wm.addItem(recap)
        let names = NSMenuItem(title: "Show Project Names on the iPhone", action: #selector(togglePhoneNames), keyEquivalent: "")
        names.target = self; names.state = phoneNames ? .on : .off
        names.toolTip = "Off: the iPhone shows \"Project 1\", \"Project 2\" instead of your project names, and no summaries, on widgets, alerts and the Lock Screen. The Chat tab in the app always shows names."
        wm.addItem(names)
        wm.addItem(.separator())
        let hooks = ClaudeSetup.installed
        let remoteStatus = !hooks ? "iPhone remote: not set up for Claude Code yet"
            : (desk.needCount > 0 ? "iPhone remote: \(desk.needCount) waiting on the phone" : "iPhone remote: on")
        wm.addItem(NSMenuItem(title: remoteStatus, action: nil, keyEquivalent: ""))
        let setup = NSMenuItem(title: hooks ? "Turn Off the iPhone Remote for Claude Code" : "Set Up the iPhone Remote for Claude Code",
                               action: #selector(setUpRemote), keyEquivalent: "")
        setup.target = self
        setup.toolTip = "Adds (or removes) the Gremlets hooks in Claude Code's settings (~/.claude/settings.json). A backup is kept."
        wm.addItem(setup)
        let cloud = CloudRelay.shared
        let relay = cloud.ready ? (cloud.lastError.map { "Relay: iCloud (problem: \($0))" } ?? "Relay: iCloud")
                                : "Relay: ntfy.sh (add the CloudKit key to switch to iCloud)"
        wm.addItem(NSMenuItem(title: relay, action: nil, keyEquivalent: ""))
        let remote = NSMenuItem(title: "Answer Claude from the iPhone When I'm Away", action: #selector(toggleDesk), keyEquivalent: "")
        remote.target = self; remote.state = desk.enabled ? .on : .off
        remote.toolTip = "After 5 minutes away from the Mac, Claude's permission prompts and questions go to the iPhone. Touch the Mac and they come back here."
        wm.addItem(remote)
        let morning = NSMenuItem(title: "Overnight Report at 7 AM", action: #selector(toggleMorning), keyEquivalent: "")
        morning.target = self; morning.state = desk.morningOn ? .on : .off
        wm.addItem(morning)
        let guards = NSMenuItem(title: "Warn When Claude Is Stuck or Near Its Limit", action: #selector(toggleGuards), keyEquivalent: "")
        guards.target = self; guards.state = desk.guardsOn ? .on : .off
        wm.addItem(guards)
        w.submenu = wm
        w.toolTip = "Widgets, the Live Activity, alerts and answering Claude from your iPhone."
        return w
    }

    // MARK: AI stats ("Strava for AI")

    private func aiHomeStats() -> AIHomeStats {
        let t = aiFeed.today, l = aiFeed.lifetime
        return AIHomeStats(ready: aiFeed.scanned, todayTokens: t.tokens, todayWorking: t.workingSeconds, todayPrompts: t.prompts,
                           lifetimeTokens: l.tokens, streak: aiFeed.streak, skippedCompressed: aiFeed.skippedCompressed)
    }

    /// This Mac's stats-only link to an iPhone that's paired with another Mac (or no Mac): the code from the phone's
    /// Stats → Add a Computer. Kept in Secrets (the code is the key).
    private var statsJoin: WidgetPairing? = Secrets.get("aistats.join").flatMap { WidgetPairing(link: $0) }

    /// Finds a pairing code ("room-secret", or a gremlets:// link) anywhere in some text, such as "Gremlets code: …".
    static func findCode(_ text: String) -> WidgetPairing? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let p = WidgetPairing(link: t) { return p }
        if let r = t.range(of: "gremlets://[^\\s]+", options: .regularExpression), let p = WidgetPairing(link: String(t[r])) { return p }
        if let r = t.range(of: "[A-Za-z0-9]{6,}-[A-Za-z0-9]{12,}", options: .regularExpression) { return WidgetPairing(link: String(t[r])) }
        return nil
    }

    /// The AI menu's iPhone line: where this Mac's stats go, and joining an iPhone by its code.
    private func aiPhoneItems() -> [NSMenuItem] {
        if widget.isPaired {
            return [NSMenuItem(title: "Stats go to your paired iPhone", action: nil, keyEquivalent: "")]
        }
        if statsJoin != nil {
            let off = NSMenuItem(title: "Disconnect iPhone", action: #selector(leaveStatsPhone), keyEquivalent: "")
            off.target = self
            return [NSMenuItem(title: "Sending stats to your iPhone", action: nil, keyEquivalent: ""), off]
        }
        let join = NSMenuItem(title: "Connect iPhone…", action: #selector(connectIPhone), keyEquivalent: "")
        join.target = self
        join.toolTip = "On the iPhone: Gremlets → Copy Code. Get it onto this Mac (Universal Clipboard does it), then pick this."
        return [join]
    }

    /// The one way in: a code from the iPhone on the clipboard links this Mac; without one, say where to get it
    /// (or show a QR code for the iPhone to scan instead).
    @objc private func connectIPhone() {
        if Self.findCode(NSPasteboard.general.string(forType: .string) ?? "") != nil { joinStatsPhone(); return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Copy the code from your iPhone first"
        a.informativeText = "1. On your iPhone, open Gremlets and tap Copy Code.\n2. With Universal Clipboard it's on this Mac a moment later (or send it to yourself and copy it here).\n3. Pick Connect iPhone… again.\n\nOr show a code here for the iPhone to scan with its Camera."
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Show a Code to Scan")
        if a.runModal() == .alertSecondButtonReturn { addWidget() }
    }

    @objc private func joinStatsPhone() {
        let clip = NSPasteboard.general.string(forType: .string) ?? ""
        let a = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        guard let p = Self.findCode(clip) else {
            a.messageText = "No Gremlets code on the clipboard"
            a.informativeText = "On your iPhone, open Gremlets and tap Copy Code (on the Stats tab, or Add a Computer). With Universal Clipboard it's on this Mac a moment later (or send it to yourself and copy it here). Then pick Connect iPhone… again."
            a.alertStyle = .warning
            a.runModal()
            return
        }
        // The iPhone's first computer: this Mac becomes its Mac (stats, Claude's approvals, chats, the widget).
        if !widget.isPaired, statsJoin == nil, WidgetPairing.isMain(clip) {
            widget.adopt(p); push.forgetPhone(); aiFeed.resetSent()
            offerWidgets(claude: true)
            aiFeed.offer(force: true)
            rebuildMenu()
            a.messageText = "Connected to your iPhone"
            a.informativeText = "Your AI stats show on the iPhone's Stats tab in a minute or two, and Claude's questions and approvals on its Claude tab. Keep Gremlets running (it lives in the menu bar). Only numbers and the cards you'd see are sent, sealed with your code."
            a.runModal()
            return
        }
        Secrets.set(p.code, for: "aistats.join")
        statsJoin = p
        aiFeed.resetSent()
        aiFeed.offer(force: true)
        rebuildMenu()
        a.messageText = "Connected"
        a.informativeText = "This Mac's AI stats go to your iPhone now, sealed with your code, about every 20 minutes while Gremlets is running. It shows up under Stats → Computers and on the Claude tab."
        a.runModal()
    }

    @objc private func leaveStatsPhone() {
        Secrets.delete("aistats.join")
        statsJoin = nil
        rebuildMenu()
    }

    /// The menu bar's AI Stats: today in one line, and the import.
    private func aiMenuItem(_ p: MenuParts) -> NSMenuItem {
        let a = p.ai ?? aiHomeStats()
        let item = NSMenuItem(title: a.ready ? "AI Today: \(flexNumber(a.todayTokens)) tokens · \(flexDuration(a.todayWorking)) working" : "AI Stats: counting…",
                              action: nil, keyEquivalent: "")
        let m = NSMenu()
        for line in a.lines { m.addItem(NSMenuItem(title: line, action: nil, keyEquivalent: "")) }
        m.addItem(.separator())
        if let imp = p.importAI { m.addItem(imp) }
        m.addItem(.separator())
        for i in aiPhoneItems() { m.addItem(i) }
        item.submenu = m
        return item
    }

    @objc private func importAIExport() {
        let panel = NSOpenPanel()
        panel.title = "Import an AI chat export"
        panel.message = "ChatGPT, Claude.ai, Grok or Google Gemini (Takeout, JSON): pick the .zip you downloaded, or the JSON inside it."
        panel.allowedContentTypes = [.zip, .json]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        aiFeed.importExport(url) { ok, message in
            let a = NSAlert()
            a.messageText = ok ? "Imported" : "Couldn't import that"
            a.informativeText = message
            if !ok { a.alertStyle = .warning }
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
    }

    @objc private func addWidget() {
        if !widget.isPaired { widget.pair(); push.forgetPhone(); aiFeed.resetSent() }
        offerWidgets(claude: true)
        if let url = URL(string: "http://127.0.0.1:\(ControlServer.defaultPort)/widget") { NSWorkspace.shared.open(url) }
        rebuildMenu()
    }

    @objc private func removeWidget() {
        widget.unpair()
        push.forgetPhone()
        rebuildMenu()
    }

    @objc private func sendTestPush() { push.sendTest() }
    @objc private func toggleAlertsWhileHere() { push.alertsWhileHere.toggle(); rebuildMenu() }
    @objc private func toggleDoneAlerts() { push.doneAlerts.toggle(); rebuildMenu() }
    @objc private func toggleRecap() { push.recapOn.toggle(); rebuildMenu() }
    @objc private func toggleDesk() { desk.enabled.toggle(); rebuildMenu() }
    @objc private func toggleMorning() { desk.morningOn.toggle(); rebuildMenu() }
    @objc private func toggleGuards() { desk.guardsOn.toggle(); rebuildMenu() }
    @objc private func togglePhoneNames() { phoneNames.toggle(); offerWidgets(claude: true); rebuildMenu() }

    @objc private func setUpRemote() {
        let a = NSAlert()
        do {
            if ClaudeSetup.installed {
                try ClaudeSetup.remove()
                a.messageText = "The iPhone remote is off"
                a.informativeText = "Claude Code's Gremlets hooks are gone (a backup of your settings is beside them in ~/.claude). Claude sessions that are already open keep them until they restart."
            } else {
                try ClaudeSetup.install()
                a.messageText = "The iPhone remote is on"
                a.informativeText = "New Claude Code sessions send their prompts, questions and finished work to your iPhone after you've been away from the Mac for 5 minutes. Sessions that are already open pick it up when they restart."
            }
        } catch {
            a.messageText = "Couldn't change Claude Code's settings"
            a.informativeText = error.localizedDescription
        }
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
        rebuildMenu()
    }

    private var hideDuringCalls: Bool {
        get { UserDefaults.standard.object(forKey: "hideDuringCalls") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hideDuringCalls") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // No windows of its own, so macOS's automatic termination thought it could quietly quit it (Nov 11: it kept
        // vanishing). It's always meant to be running.
        ProcessInfo.processInfo.disableAutomaticTermination("Gremlets live on the desktop")
        // Replies from the network are used once. Keeping them wrote gigabytes a day to the disk.
        URLCache.shared = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0)
        ProcessInfo.processInfo.disableSuddenTermination()
        // First launch: open Home, so a new user sees where things are (the menu bar icon is easy to miss).
        if !UserDefaults.standard.bool(forKey: "home.welcomed") {
            UserDefaults.standard.set(true, forKey: "home.welcomed")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.openHome() }
        } else if let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == AEEventID(kAEOpenApplication),
                  e.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue != OSType(keyAELaunchedAsLogInItem), ProcessInfo.processInfo.systemUptime > 180 {
            // You opened it yourself (it didn't start with the Mac): you want the window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.agents.show() }
        }
        // No menu bar of our own, but an Edit menu so ⌘X/⌘C/⌘V/⌘A work in text fields (Settings).
        let main = NSMenu(), editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        // (The first menu carries the app's name while the Agents window is open.)
        let appItem = NSMenuItem(), appMenu = NSMenu()
        for (t, sel, key) in [("Agents", #selector(openAgents), ""), ("Garden", #selector(openHome), ""), ("Settings…", #selector(openSettings), ",")] { appMenu.addItem(withTitle: t, action: sel, keyEquivalent: key).target = self }
        appMenu.addItem(.separator())
        // ⌘Q out of habit shouldn't stop agents in the middle of something: it closes the window.
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")
        appMenu.addItem(withTitle: "Quit Gremlets Completely", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        appItem.submenu = appMenu; main.addItem(appItem)
        editItem.submenu = edit; main.addItem(editItem); NSApp.mainMenu = main
        world.gardenInMoss = true; world.topCornerPerches = true; world.dayFollowsClaude = true; world.crittersOn = true
        // The tidy desktop: no village or road on the floor, no vines up the screen's sides, one small corner plant.
        world.villageOn = false
        world.railsOn = false
        world.edgeVines = false
        world.rotateGrove = true
        species = SpriteLibrary.loadAll()
        guard !species.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "No Gremlet sprites found"
            alert.informativeText = "Expected sprite sheets in the app's Species folder or \(SpriteLibrary.userSpeciesFolder.path)."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        overlay = OverlayController(world: world, species: species)
        overlay.onGardenChange = { [weak self] in self?.rebuildMenu() }
        overlay.onWorkerClicked = { [weak self] c in self?.focusSession(of: c) }
        refreshEnvironment()
        world.loadGrove(UserDefaults.standard.saved(Grove.self, groveKey) ?? Grove())
        // A fresh Mac starts with a little moss already creeping in, so there's something to see (and tend) at once.
        world.mossMinutes = UserDefaults.standard.object(forKey: mossKey) as? Double ?? 45
        world.mossCare = UserDefaults.standard.object(forKey: "moss.care") as? Double ?? 1
        world.houseDaisies = UserDefaults.standard.integer(forKey: "house.daisies")
        world.pantry = UserDefaults.standard.integer(forKey: "house.pantry")
        world.homeCare = UserDefaults.standard.integer(forKey: "house.care")
        if let b = UserDefaults.standard.object(forKey: "house.barrel") as? Double { world.rainBarrel = b }
        if let p = UserDefaults.standard.string(forKey: "house.patch") { world.patchSaved = p }
        if let p = UserDefaults.standard.string(forKey: "house.seeds") { world.seedTinSaved = p }
        world.porchLeaves = UserDefaults.standard.double(forKey: "house.leaves")
        world.roofSnow = UserDefaults.standard.double(forKey: "house.snow")
        world.fireflyJar = UserDefaults.standard.integer(forKey: "house.jar")
        if let f = UserDefaults.standard.savedMap(Double.self, "friends.v1") { world.loadFriendships(f) }
        if let t = UserDefaults.standard.savedMap(TreeCare.self, "treecare.v1") { world.loadTreeCare(t) }
        if let m = UserDefaults.standard.savedList(Postcard.self, "house.mail") { world.mailbox = m }
        if let f = UserDefaults.standard.savedList(WinFlag.self, "winFlags.v1") { world.loadWinFlags(f) }
        world.houseDaisiesDay = UserDefaults.standard.integer(forKey: "house.daisiesDay")
        // Houses built by older versions take the shape of today's pictures.
        world.refitHouses { h in Biome(rawValue: h.biome).map { BuildArt.fit($0) } }
        let storedSide = UserDefaults.standard.object(forKey: "nursery.side") as? Double ?? 0
        world.nurserySide = storedSide == 0 ? 1 : storedSide
        world.loadBonsai(UserDefaults.standard.saved(BonsaiBook.self, bonsaiKey) ?? BonsaiBook())
        gardenLoaded = true
        restoreRoster()
        setUpCompanion()
        setUpMenuBar()
        aiFeed.start()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.overlay.rebuildScreens()
            self?.refreshEnvironment()
        }
        world.gentle = Motion.reduced
        Motion.watch { [weak self] in
            self?.world.gentle = Motion.reduced
            self?.overlay.rebuildScreens()   // everything drawn again, swaying or still
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.saveAll() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.frontPID = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            self?.refreshEnvironment()
        }
        // Spaces switch: the visible windows change all at once, so re-read them right away.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshEnvironment()
        }
        schedule(rate: 60)
    }

    // MARK: Loop

    private func schedule(rate: Double) {
        guard rate != currentRate else { return }
        currentRate = rate
        timer?.invalidate()
        let t = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2 / rate // let macOS coalesce wakeups to save power
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = now - lastTick
        lastTick = now
        if now - lastHousekeeping >= 1 { housekeeping(elapsed: now - lastHousekeeping); lastHousekeeping = now }
        guard !presence.isHidden else { schedule(rate: 2); return }   // nothing on screen: just keep an ear out for "show"
        guard !paused else {
            // Off: only the hanging houses, so there's something to click to come back.
            schedule(rate: 4)
            if now - lastWindowPoll >= 1 { refreshEnvironment() }
            overlay.renderOff(); overlay.updateClickThrough()
            return
        }

        // Window polling is the most expensive thing we do, so its rate adapts: fast while a window that a
        // creature stands on is moving (so riding a dragged window is smooth), slow otherwise.
        let movingRecently = now - lastWindowChange < 0.6
        // Window frames matter most for creatures standing on a window (they ride it); otherwise they only
        // affect jump targets and landings, which tolerate a few hundred ms of staleness.
        let anyoneOnWindow = world.creatures.contains { ($0.groundOwner ?? -1) >= 0 || world.isOnTextBox($0) || $0.activity == .airborne || $0.job?.windowID != nil }
        // (Windows are dragged with a button down, so that's when to look often. Without one, a few times a second does:
        // switching apps and spaces tells us at once.)
        if NSEvent.pressedMouseButtons != 0 { lastButton = now }
        let pollInterval = movingRecently ? 1.0 / 60 : !anyoneOnWindow ? 0.4 : now - lastButton < 0.5 ? 1.0 / 20 : 0.25
        if now - lastWindowPoll >= pollInterval { refreshEnvironment() }

        let mouse = overlay.pretendMouse ?? NSEvent.mouseLocation
        world.cursor = Vec2(Double(mouse.x), Double(mouse.y))
        world.wallClock = Date().timeIntervalSince1970
        // The cursor elevator: while ⌃⌥ (and nothing else) is held with no button down, a leaf rides under the pointer.
        let mods = NSEvent.modifierFlags.intersection([.control, .option, .command, .shift])
        // Held for half a second first, so a quick ⌃⌥ shortcut (like ⌃⌥G) doesn't launch anyone.
        let held = mods == [.control, .option] && NSEvent.pressedMouseButtons == 0 && !paused && !manuallyHidden
        if held { if liftKeysSince == nil { liftKeysSince = now } } else { liftKeysSince = nil }
        let lifting = held && now - (liftKeysSince ?? now) >= 0.5
        if lifting || world.lift != nil { world.setLift(lifting ? world.cursor : nil); schedule(rate: 60) }
        world.step(dt)
        let events = world.drainEvents()
        trackBond(events)
        overlay.handle(events)
        let groveEvents = world.drainGroveEvents()
        overlay.fx.handle(groveEvents)
        if !showcase.running {
            for e in groveEvents {
                if case .fed = e { dayLog.add { $0.tasks += 1 } }
                if case .houseAdded = e { dayLog.add { $0.houses += 1 }; if soundsAllowed { sounds.play(.house) } }
            }
        }
        if groveEvents.contains(where: {
            switch $0 { case .fed, .wish, .houseAdded, .planted, .cornerCleared: return true; default: return false }
        }) { saveGrove() }
        overlay.fx.handle(world.drainSpectacleEvents())
        overlay.handleClaude(world.drainClaudeEvents())
        let growth = world.drainBonsaiEvents()
        if !growth.isEmpty {
            overlay.bonsaiFX.handle(growth); bonsaiDirty = true
            if soundsAllowed {
                for e in growth {
                    switch e {
                    case .grew(_, "bloom", _): sounds.play(.bloom)
                    case .grew(_, "fruit", _): sounds.play(.fruit)
                    case .sprouted: sounds.play(.sprout)
                    case .milestone: sounds.play(.milestone)
                    default: break
                    }
                }
            }
            if !showcase.running {
                var leavesByProject: [String: Int] = [:]
                for case .grew(let p, "leaf", _) in growth { leavesByProject[p, default: 0] += 1 }
                let leaves = leavesByProject.values.reduce(0, +)
                if leaves > 0 {
                    dayLog.add { d in
                        d.edits += leaves
                        var pr = d.projects ?? [:]
                        for (p, n) in leavesByProject { pr[p, default: 0] += n }
                        d.projects = pr
                    }
                }
            }
        }
        overlay.fx.handle(world.drainBuildEvents())
        overlay.fx.handle(world.drainTerrainEvents())
        let runs = world.drainExpeditionEvents()
        overlay.fx.handle(runs)
        let team = world.drainTeamEvents()
        overlay.fx.handle(team)
        let mossEvents = world.drainMossEvents(), sproutEvents = world.drainSproutEvents()
        overlay.fx.handle(mossEvents)
        overlay.fx.handle(sproutEvents)
        Scrapbook.record(sproutEvents, moss: mossEvents, into: dayLog)
        overlay.fx.handle(world.drainGardenEvents())
        overlay.ecoFX.handle(world.drainEcoEvents())
        let home = world.drainHomeEvents()
        overlay.ecoFX.handle(home)
        if !showcase.running, !home.isEmpty { recordHome(home) }
        updateTyping()
        overlay.fx.handle(world.drainPlanEvents())
        watchTheMac()
        let mossNow = CACurrentMediaTime()
        if mossNow - lastMossSave > 30 { lastMossSave = mossNow; saveMoss() }
        let trades = world.drainMerchantEvents()
        overlay.fx.handle(trades)
        if trades.contains(where: { if case .sold = $0 { return true }; return false }) { saveGrove(); rebuildMenu() }
        let adventures = world.drainAdventureEvents()
        overlay.fx.handle(adventures)
        if adventures.contains(where: { if case .gemFound = $0 { return true }; return false }) {
            saveGrove(); rebuildMenu()
            if soundsAllowed { sounds.play(.gem) }
            if !showcase.running { dayLog.add { $0.gems += adventures.filter { if case .gemFound = $0 { return true }; return false }.count } }
        }
        overlay.render()
        overlay.mouseMoved()
        overlay.updateClickThrough()
        perf.tick(now: now, rate: currentRate)

        var wanted = movingRecently || overlay.isInteracting ? 60 : world.desiredTickRate
        if overlay.hasBubbles { wanted = max(wanted, 24) }
        if world.spectacle != nil || !world.playBalls.isEmpty || world.ferry != nil || world.merchant != nil || showcase.running || world.creatures.contains(where: { $0.grapple != nil }) { wanted = 60 }
        if overlay.hasProps { wanted = max(wanted, 12) }   // creations follow their window   // keep a speech bubble following its Gremlet smoothly
        if let cap = presence.maxTickRate(presenceInput()), !overlay.isInteracting { wanted = min(wanted, cap) }
        schedule(rate: wanted)
    }

    private func refreshEnvironment() {
        lastWindowPoll = CACurrentMediaTime()
        let wins = WindowTracker.snapshot()
        var sig: [Int: Rect] = [:]
        for w in wins { sig[w.id] = w.frame }
        if sig != lastWindowSignature {
            // Only count it as "moving" if a window someone is standing on changed.
            let ridden = Set(world.creatures.compactMap { world.isOnTextBox($0) ? $0.job?.windowID : $0.groundOwner }.filter { $0 >= 0 })
            if ridden.contains(where: { lastWindowSignature[$0] != sig[$0] }) { lastWindowChange = lastWindowPoll }
            lastWindowSignature = sig
        }
        var extra: [Surface] = []
        if icons.enabled {
            icons.updateVisibility(windows: wins)
            extra = icons.surfaces(excluding: overlay.liftedIcons)
        }
        // Real controls in the front app (address bars, search fields, buttons), if you've turned it on.
        extra += controls.surfaces(now: CACurrentMediaTime())
        if !extra.isEmpty || !world.iconSurfaces.isEmpty { world.iconSurfaces = extra }
        // Full screen (an app filling the whole main screen, menu bar and all): everything keeps to the corners, and
        // the floor is the true bottom of the screen (the Dock is tucked away).
        let isFull = WindowTracker.fullScreenSpace || CACurrentMediaTime() < compactPreviewUntil
        // The hanging house: under the notch normally; in the top-right corner while an app is full screen.
        world.notchHome = isFull ? Self.cornerHome() : Self.notchHome()
        // (Below the notch band, where a full-screen app's content starts.)
        let screens = isFull ? NSScreen.screens.map { s -> Rect in
            let top: Double
            if #available(macOS 12, *) { top = Double(s.safeAreaInsets.top) } else { top = 0 }
            return Rect(x: s.frame.minX, y: s.frame.minY, w: s.frame.width, h: s.frame.height - top)
        } : WindowTracker.screens()
        world.setEnvironment(screens: screens, windowsFrontToBack: wins, menuBars: isFull ? [] : MenuBarSense.bars())
        // Where the AIs' text boxes are, for whoever's helping them.
        let aiWindows = Set(world.creatures.compactMap { $0.job?.kind == .claude ? $0.job?.windowID : nil } + [world.typingWindow].compactMap { $0 })
        let boxes = textBoxes.boxes(for: aiWindows, windows: world.windows, now: CACurrentMediaTime())
        if boxes != world.textBoxes { world.textBoxes = boxes }
        for t in world.drainTaughtBoxes() {
            guard let app = textBoxes.teach(t, windows: world.windows) else { continue }
            if let c = world.creatures.first(where: { $0.job?.windowID == t.window }) { overlay.showBubble("I'll sit here in \(app) from now on", on: c.id, seconds: 4) }
        }
        // Switched only after the screens are in place, so the floats in and out of full screen aim at the real
        // floor and the real perches.
        if isFull != world.compact { world.compact = isFull; schedule(rate: 60) }
    }

    // MARK: Guests

    /// Gremlets that only came out because an agent of theirs is working, and since when they've had nothing to do.
    private var guests: [Int: Date] = [:]
    private static let mostGuests = 6

    /// This one, or anyone not out yet, drops in for as long as there's work.
    private func invite(_ want: String?) -> Int? {
        guard !paused, guests.count < Self.mostGuests else { return nil }
        let out = Set(world.creatures.map(\.species.id))
        guard let id = want ?? species.keys.filter({ !out.contains($0) && species[$0]?.info.family != "versiontwo" }).randomElement(), !out.contains(id), let sp = species[id] else { return nil }
        let vf = NSScreen.main?.visibleFrame ?? .zero
        let c = world.spawn(sp.info, at: Vec2(Double.random(in: vf.minX + 80...max(vf.minX + 81, vf.maxX - 80)), Double(vf.maxY) - sp.info.pointSize.y - 4))
        world.setBond(bonds.bond(id).strength, forSpecies: id)
        guests[c.id] = Date()
        schedule(rate: 60)
        return c.id
    }
    /// The work's done and it has had a minute to show you: it waves and goes.
    private func seeGuestsOff() {
        for (id, since) in guests {
            guard let c = world.creatures.first(where: { $0.id == id }) else { guests[id] = nil; continue }
            if c.job?.kind == .claude { guests[id] = Date(); continue }
            guard Date().timeIntervalSince(since) > 60, c.activity != .dragged else { continue }
            guests[id] = Date()   // once
            world.sayGoodbye(id)
            schedule(rate: 60)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self, let c = self.world.creatures.first(where: { $0.id == id }), c.job?.kind != .claude else { return }
                self.world.remove(id); self.guests[id] = nil; self.overlay.render()
            }
        }
    }

    // MARK: Roster

    private func restoreRoster() {
        let args = CommandLine.arguments
        var ids: [String]
        if let i = args.firstIndex(of: "--spawn"), i + 1 < args.count {
            ids = args[i + 1].split(separator: ",").map(String.init)
        } else {
            ids = UserDefaults.standard.stringArray(forKey: rosterKey) ?? []
        }
        ids = ids.filter { species[$0] != nil }
        if ids.isEmpty {
            // First launch: the three starters.
            ids = ["kindlet", "flurrie", "dandelet"].filter { species[$0] != nil }
        }
        if ids.isEmpty, let first = species.keys.sorted().first { ids = [first] }
        for id in ids {
            world.spawn(species[id]!.info)
        }
        saveRoster()
    }

    private func saveRoster() {
        // A friend's visiting Gremlets aren't yours to keep: they stay out of the saved roster.
        UserDefaults.standard.set(world.creatures.filter { guests[$0.id] == nil }.map(\.species.id), forKey: rosterKey)
    }

    // MARK: Menu bar

    private func setUpMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let img = MenuLogo.image(.idle)
        statusItem.button?.image = img
        defaultStatusImage = img
        statusItem.button?.toolTip = "Gremlets"
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        // Refresh in place so countdowns are current (swapping the menu object while it opens isn't allowed).
        menu.removeAllItems()
        for item in buildMenuItems() { menu.addItem(item) }
    }

    private func rebuildMenu() {
        guard statusItem != nil else { return }      // callbacks can fire during launch, before the menu bar item exists
        // The menu fills itself in fresh each time it opens (menuWillOpen), so it's only built once here: rebuilding
        // it on every change cost real CPU (Nov 11).
        guard statusItem.menu == nil else { return }
        let menu = NSMenu()
        menu.delegate = self
        for item in buildMenuItems() { menu.addItem(item) }
        statusItem.menu = menu
    }

    /// Everything the app can do, as menu items: the menu bar shows a few, the Home window shows them all.
    func menuParts() -> MenuParts {
        var parts = MenuParts()
        parts.agents = agentsItem()
        let menu = NSMenu(), settings = NSMenu(), more = NSMenu(), focusMenu = NSMenu()
        var headerText = "Gremlets: \(world.creatures.count) out" + (world.mossMinutes >= 10 ? (world.mossThirsty ? " · the moss is thirsty" : " · the moss is thriving") : "")
        switch presence.hidden {
        case .call?: headerText = "Gremlets: hiding while you're on a call"
        case .manual?: headerText = "Gremlets: hidden (⌃⌥G to bring them back)"
        case nil: break   // (what they're up to is `buddyLine`'s to say, and nobody else's)
        }
        parts.comingUp = world.comingUp()
        parts.dayFlower = world.dayFlowerLine
        if let card = world.postcard {
            let pc = NSMenuItem(title: "💌 A postcard from \(card.from)", action: #selector(openPostcard), keyEquivalent: "")
            pc.target = self
            menu.addItem(pc); parts.postcard = pc
        }
        let header = NSMenuItem(title: headerText, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header); parts.header = header

        // Your buddy: what they see you doing, and how they're spending it (always tending the garden).
        let buddyItem = NSMenuItem(title: buddyLine, action: #selector(openHome), keyEquivalent: "")
        buddyItem.target = self
        buddyItem.toolTip = "Your Gremlets react to what you're doing on your Mac (from which app is in front, never what's in it) and keep the garden going all day."
        menu.addItem(buddyItem); parts.workshop = buddyItem

        menu.addItem(.separator())
        let add = NSMenuItem(title: "Add a Gremlet", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        // Group the 50 species by family so the menu stays browsable.
        let families: [(String, String)] = [("animal", "Animals"), ("insect", "Insects & Bugs"), ("dragon", "Dragons"),
                                            ("dino", "Dinosaurs"), ("mythic", "Mythical Beasts"), ("spirit", "Spirits"), ("guardian", "Guardians")] + Self.versionTwoFamily
        let known = Set(families.map(\.0))
        for (key, title) in families + [("", "Custom")] {
            let members = species.values
                .filter { key.isEmpty ? !known.contains($0.info.family) : $0.info.family == key }
                .sorted { $0.info.name < $1.info.name }
            guard !members.isEmpty else { continue }
            let famItem = NSMenuItem(title: "\(title) (\(members.count))", action: nil, keyEquivalent: "")
            let famMenu = NSMenu()
            let addAll = NSMenuItem(title: "Add All \(title) (\(members.count))", action: #selector(addFamily(_:)), keyEquivalent: "")
            addAll.target = self
            addAll.representedObject = members.map(\.info.id)
            addAll.toolTip = "Every \(title) Gremlet that isn't out yet drops in at once."
            famMenu.addItem(addAll)
            famMenu.addItem(.separator())
            for sp in members {
                let item = NSMenuItem(title: "\(sp.info.name)  ·  \(sp.info.element)", action: #selector(addCreature(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = sp.info.id
                item.image = NSImage(cgImage: sp.frames[0], size: NSSize(width: 22, height: 22))
                item.toolTip = sp.info.blurb
                famMenu.addItem(item)
            }
            famItem.submenu = famMenu
            sub.addItem(famItem)
        }
        sub.addItem(.separator())
        let party = NSMenuItem(title: "Surprise Party (5 random)", action: #selector(addRandomParty), keyEquivalent: "")
        party.target = self
        sub.addItem(party)
        add.submenu = sub
        menu.addItem(add); parts.add = add

        if !world.creatures.isEmpty {
            let remove = NSMenuItem(title: "Send One Home", action: nil, keyEquivalent: "")
            let rsub = NSMenu()
            for c in world.creatures {
                let item = NSMenuItem(title: "\(c.species.name) #\(c.id)", action: #selector(removeCreature(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = c.id
                rsub.addItem(item)
            }
            remove.submenu = rsub
            menu.addItem(remove); parts.sendOne = remove
            let all = NSMenuItem(title: "Send Everyone Home", action: #selector(sendEveryoneHome), keyEquivalent: "")
            all.target = self
            all.toolTip = "Everyone waves goodbye and leaves the screen. Add them back any time from Add a Gremlet."
            menu.addItem(all); parts.sendAll = all
        }

        // Your Gremlets: bond with each one that's out.
        if !world.creatures.isEmpty {
            let mine = NSMenuItem(title: "Your Gremlets", action: nil, keyEquivalent: "")
            let msub = NSMenu()
            var seen = Set<String>()
            for c in world.creatures where seen.insert(c.species.id).inserted {
                let b = bonds.bond(c.species.id)
                let hearts = String(repeating: "♥", count: b.level + 1) + String(repeating: "♡", count: 4 - b.level)
                let item = NSMenuItem(title: "\(c.species.name)   \(hearts)  \(b.name)", action: nil, keyEquivalent: "")
                if let img = species[c.species.id]?.frames.first { item.image = NSImage(cgImage: img, size: NSSize(width: 22, height: 22)) }
                let detail = NSMenu()
                let hours = b.hoursTogether < 1 ? "\(Int(b.hoursTogether * 60)) min" : String(format: "%.1f h", b.hoursTogether)
                var lines = ["Together \(b.daysTogether) day\(b.daysTogether == 1 ? "" : "s") · \(hours)",
                             "Petted \(b.pets)× · Poked \(b.pokes)×"]
                if let next = b.pointsToNext { lines.append("\(Int(next.rounded(.up))) points to \(Bond.levelNames[b.level + 1])") }
                else { lines.append("The closest bond there is") }
                if b.level >= 2 { lines.append("Shows off its signature move when petted") }
                for l in lines { let li = NSMenuItem(title: l, action: nil, keyEquivalent: ""); li.isEnabled = false; detail.addItem(li) }
                item.submenu = detail
                msub.addItem(item)
            }
            let tip = NSMenuItem(title: "Pet them (rub the cursor over them) · hold ⌃⌥ to give one a ride on your pointer", action: nil, keyEquivalent: "")
            tip.isEnabled = false
            msub.addItem(.separator()); msub.addItem(tip)
            parts.friends = world.bestFriends.map { "Best friends: \($0.0.species.name) and \($0.1.species.name)" }
            mine.submenu = msub
            more.addItem(mine); parts.roster = mine
        }

        // Focus buddy.
        if let label = focus.label {
            let state = NSMenuItem(title: focus.isFocusing ? "Focusing · \(label) left" : label + " left", action: nil, keyEquivalent: "")
            state.isEnabled = false
            focusMenu.addItem(state)
            let stop = NSMenuItem(title: "Stop Focus Timer", action: #selector(stopFocus), keyEquivalent: "")
            stop.target = self
            focusMenu.addItem(stop)
        } else {
            for m in [25, 50] {
                let f = NSMenuItem(title: "Focus for \(m) min", action: #selector(startFocus(_:)), keyEquivalent: "")
                f.target = self
                f.representedObject = m
                focusMenu.addItem(f)
            }
        }
        let mins = Int(focusLog.todayMinutes.rounded())
        if mins > 0 {
            let line = "Today: \(mins) min focused"
            let st = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            st.isEnabled = false
            st.toolTip = "Gremlets that keep you company through a focus session grow closer to you."
            focusMenu.addItem(st)
        }
        // The Focus Garden and the daily snack.
        focusMenu.addItem(.separator())
        let g = garden.garden
        let gl = NSMenuItem(title: g.total == 0 ? "🌱 Focus Garden: finish a session to plant the first seed" : "🌱 Focus Garden: \(g.total) plant\(g.total == 1 ? "" : "s") grown" + (g.plantsOn(FocusGardenModel.today) > 0 ? " · \(g.plantsOn(FocusGardenModel.today)) today" : ""), action: nil, keyEquivalent: "")
        gl.isEnabled = false
        gl.toolTip = "Every focus session grows a plant in the planter at the bottom-left of your screen. Wander off to something distracting and it droops until you're back."
        focusMenu.addItem(gl)
        if !g.plants.isEmpty {
            let watered = g.lastWatered == FocusGardenModel.today
            let w = NSMenuItem(title: watered ? "💧 Watered today" : "💧 Water the Focus Garden", action: watered ? nil : #selector(waterGarden), keyEquivalent: "")
            w.target = self; w.isEnabled = !watered
            focusMenu.addItem(w)
        }
        let fed = garden.care.fedToday(FocusGardenModel.today)
        let snack = NSMenuItem(title: fed ? "🍓 Snack given today" : "🍓 Give the Gremlets a snack",
                               action: #selector(giveSnackFromMenu), keyEquivalent: "")
        snack.target = self
        snack.toolTip = "Once a day your Gremlets would love a berry (you can also right-click one → Give a berry). Skip a day and nothing bad happens."
        focusMenu.addItem(snack)
        let ic = NSMenuItem(title: "Play with Desktop Icons", action: #selector(toggleIcons), keyEquivalent: "")
        ic.target = self
        ic.state = icons.enabled ? .on : .off
        ic.toolTip = icons.lastError ?? "Gremlets sit on your desktop icons, make them boing, and borrow them for a bit. Nothing on your desktop is moved. macOS will ask once to let Gremlets read icon positions from Finder."
        settings.addItem(ic)
        if icons.enabled, let err = icons.lastError {
            let e = NSMenuItem(title: "  ⚠︎ " + err, action: nil, keyEquivalent: ""); e.isEnabled = false
            settings.addItem(e)
        }
        let meet = NSMenuItem(title: "Meeting Heads-Up (Calendar)", action: #selector(toggleMeetings), keyEquivalent: "")
        meet.target = self
        meet.state = meetings.enabled ? .on : .off
        meet.toolTip = "Five minutes before a calendar event, a Gremlet holds up a little clock. macOS asks once for Calendar access; only start times and titles are read, on this Mac."
        settings.addItem(meet)
        let bud = NSMenuItem(title: "Help with Claude Code", action: #selector(toggleBuddy), keyEquivalent: "")
        bud.target = self
        bud.state = buddy.enabled ? .on : .off
        bud.toolTip = "While Claude Code, Codex or Gemini works, a Gremlet sits on its text box and tends a little garden there. When it's done, the Gremlet wanders off again. Drag it to another spot in the window and it'll sit there instead."
        settings.addItem(bud)
        if buddy.enabled, !AXIsProcessTrusted() {
            let exact = NSMenuItem(title: "Find the Text Box Exactly…", action: #selector(allowTextBox), keyEquivalent: "")
            exact.target = self
            exact.toolTip = "Right now it goes by where the text box usually is. Allow Gremlets under Accessibility and it follows the real one as it moves and grows. For this, only the box's position is read, never what you type. The same permission lets a message you send from the Agents window be typed into its Claude chat."
            settings.addItem(exact)
        }
        if let made = buddy.log.todaySummary {
            let m = NSMenuItem(title: "Made with Claude today: \(made)", action: nil, keyEquivalent: "")
            m.isEnabled = false
            menu.addItem(m); parts.made = m
        }
        more.addItem(.separator())
        parts.grove = groveMenuItem(); more.addItem(parts.grove!)
        parts.bonsai = bonsaiMenuItem(); more.addItem(parts.bonsai!)
        let ctl = NSMenuItem(title: controls.enabled && !controls.trusted ? "Stand on Buttons and Search Bars · allow in System Settings" : "Stand on Buttons and Search Bars",
                             action: #selector(toggleControls), keyEquivalent: "")
        ctl.target = self
        ctl.state = controls.enabled ? .on : .off
        ctl.toolTip = "Gremlets can stand on the address bar, search fields and buttons of the app you're using. Needs Accessibility access (System Settings › Privacy & Security › Accessibility). Reads only where controls are, never what's in them, and skips web page content."
        // The seed book: which plants you've grown so far.
        let book = overlay.seedBook
        // Your Mac: the opt-in features that need a permission.
        let sb = NSMenuItem(title: "Seed Book (\(book.found)/\(PlantKind.allCases.count))", action: nil, keyEquivalent: "")
        let sbMenu = NSMenu()
        for rarity in 0...4 {
            if rarity > 0 { sbMenu.addItem(.separator()) }
            for k in PlantKind.allCases where k.rarity == rarity {
                let n = book.count(k), gold = book.goldenCount(k)
                let when = k.seasonName.map { " · \($0) only" } ?? ""
                var line = n > 0 ? "\(k.name) · \(k.rarityName) · grown \(n)×" : "??? · \(k.rarityName)\(when)"
                if gold > 0 { line += " · ✨ \(gold) golden" }
                let it = NSMenuItem(title: line, action: nil, keyEquivalent: "")
                it.isEnabled = false
                sbMenu.addItem(it)
            }
        }
        sbMenu.addItem(.separator())
        for text in ["Rare seeds turn up more often during focus sessions", "Some plants only grow in their season, or at night",
                     "Legend says poking a busy gardener can dig something up"] {
            let tip = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            tip.isEnabled = false
            sbMenu.addItem(tip)
        }
        sb.submenu = sbMenu
        more.addItem(.separator())
        more.addItem(sb); parts.seedBook = sb
        if world.wishes > 0 {
            let wi = NSMenuItem(title: "✨ A wish is waiting: the next seed will be special", action: nil, keyEquivalent: "")
            wi.isEnabled = false
            more.addItem(wi); parts.wish = wi
        }
        if book.today > 0 {
            let t = NSMenuItem(title: "Grown today: \(book.today) plant\(book.today == 1 ? "" : "s")", action: nil, keyEquivalent: "")
            t.isEnabled = false
            more.addItem(t); parts.grownToday = t
        }
        let snd = NSMenuItem(title: "Sounds", action: #selector(toggleSounds), keyEquivalent: "")
        snd.target = self
        snd.state = sounds.enabled ? .on : .off
        snd.toolTip = "Tiny chimes when a flower opens on a tree, a fruit ripens, a house joins the village or a gem turns up. Quiet, and never during focus sessions."
        settings.addItem(snd)
        let rem = NSMenuItem(title: "Water & Stretch Reminders", action: #selector(toggleReminders), keyEquivalent: "")
        rem.target = self
        rem.state = remindersOn ? .on : .off
        settings.addItem(rem)
        let cli = NSMenuItem(title: "Copy Terminal Command Setup", action: #selector(copyCLISetup), keyEquivalent: "")
        cli.target = self
        cli.toolTip = "Lets scripts and test runners make your Gremlets react (gremlet pass / fail / done)."
        more.addItem(cli); parts.cli = cli

        let pause = NSMenuItem(title: paused ? "Turn Gremlets On" : "Turn Gremlets Off", action: #selector(togglePause), keyEquivalent: "p")
        pause.target = self
        let hide = NSMenuItem(title: manuallyHidden ? "Show Gremlets" : "Hide Gremlets", action: #selector(toggleHidden), keyEquivalent: "g")
        hide.keyEquivalentModifierMask = [.control, .option]
        hide.target = self
        hide.toolTip = "Works anywhere with ⌃⌥G"
        let calls = NSMenuItem(title: "Hide During Calls", action: #selector(toggleHideDuringCalls), keyEquivalent: "")
        calls.target = self
        calls.state = hideDuringCalls ? .on : .off
        calls.toolTip = "Slip away whenever an app uses your camera or microphone (Zoom, Meet, FaceTime…), so they never end up in a screen share."
        settings.addItem(calls)

        let login = NSMenuItem(title: "Start When I Log In", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        settings.addItem(login)

        let folder = NSMenuItem(title: "Open Custom Sprites Folder…", action: #selector(openSpritesFolder), keyEquivalent: "")
        folder.target = self
        more.addItem(folder); parts.folder = folder

        let quit = NSMenuItem(title: "Quit Gremlets", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        settings.addItem(.separator())
        let permHeader = NSMenuItem(title: "Extras that need your permission", action: nil, keyEquivalent: ""); permHeader.isEnabled = false
        settings.addItem(permHeader)
        settings.addItem(ctl)
        let dk = NSMenuItem(title: dock.enabled && !dock.trusted ? "Play on the Dock · allow in System Settings" : "Play on the Dock",
                            action: #selector(toggleDock), keyEquivalent: "")
        dk.target = self
        dk.state = dock.enabled && dock.trusted ? .on : .off
        dk.toolTip = "Gremlets hop across your Dock icons, cheer apps you open (an icon's bounce sends whoever's on it flying), knock on icons with a new badge and nap on the Trash. Uses Accessibility (the same permission as above) to see where the icons are. Nothing is clicked."
        settings.addItem(dk)
        parts.iPhone = iPhoneMenuItem()
        parts.ai = aiHomeStats()
        let imp = NSMenuItem(title: "Import Chat Export (ChatGPT, Claude, Grok, Gemini)…", action: #selector(importAIExport), keyEquivalent: "")
        imp.target = self
        imp.toolTip = "Counts your history from the export each site gives you. ChatGPT: Settings › Data controls › Export. Claude.ai: Settings › Privacy › Export data. Grok: accounts.x.ai › Download your data. Gemini: Google Takeout › My Activity (JSON). Only the counts are kept."
        parts.importAI = imp
        // Hand the pieces over loose (each item can only sit in one menu at a time).
        menu.removeAllItems(); more.removeAllItems()
        let settingsItems = settings.items; settings.removeAllItems()
        let focusItems = focusMenu.items; focusMenu.removeAllItems()
        for it in settingsItems { parts.settings.addItem(it) }
        for it in focusItems { parts.focus.addItem(it) }
        parts.focusTitle = focus.label.map { "Focus Timer · \($0) left" } ?? "Focus Timer"
        parts.isOn = !paused && !manuallyHidden; parts.isHidden = manuallyHidden
        parts.pause = pause; parts.hide = hide; parts.quit = quit
        return parts
    }

    private func agentsItem() -> NSMenuItem {
        let waiting = agents.model.needs
        let all = NSMenuItem(title: waiting > 0 ? "Agents: \(waiting) need\(waiting == 1 ? "s" : "") you…" : "Agents…", action: waiting > 0 ? #selector(openAgentsNeeding) : #selector(openAgents), keyEquivalent: "a")
        all.keyEquivalentModifierMask = [.control, .option]
        all.target = self
        all.toolTip = "Every AI conversation on this Mac: who's working, who needs you, what's finished."
        return all
    }

    /// The menu bar: short on purpose. Everything else lives in the Home window.
    private func buildMenuItems() -> [NSMenuItem] {
        let p = menuParts()
        var items: [NSMenuItem] = []
        if let pc = p.postcard { items.append(pc) }
        if let h = p.header { items.append(h) }
        let home = NSMenuItem(title: "Open Gremlets Home…", action: #selector(openHome), keyEquivalent: "h")
        home.target = self
        home.toolTip = "Your Gremlets, focus, the grove and the settings, all in one window."
        items.append(home)
        items.append(agentsItem())
        if let w = p.workshop { items.append(w) }
        if let r = p.rest { items.append(r) }
        let focusItem = NSMenuItem(title: p.focusTitle, action: nil, keyEquivalent: "")
        focusItem.submenu = p.focus
        items.append(focusItem)
        items.append(aiMenuItem(p))
        if let ph = p.iPhone { items.append(ph) }
        items.append(.separator())
        if let x = p.pause { items.append(x) }
        if let x = p.hide { items.append(x) }
        items.append(.separator())
        if let q = p.quit { items.append(q) }
        return items
    }

    @objc private func addCreature(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let sp = species[id] else { return }
        // Drop in from the top of the screen the cursor is on.
        let m = NSEvent.mouseLocation
        let scr = NSScreen.screens.first { $0.frame.contains(m) } ?? NSScreen.main
        let vf = scr?.visibleFrame ?? .zero
        let x = min(max(Double(m.x), vf.minX + 60), vf.maxX - 60)
        world.spawn(sp.info, at: Vec2(x, Double(vf.maxY) - sp.info.pointSize.y - 4))
        bonds.markSeenToday(id)
        world.setBond(bonds.bond(id).strength, forSpecies: id)
        saveRoster()
        rebuildMenu()
        schedule(rate: 60)
    }

    /// Opened again (from Applications, Spotlight or the Dock) while it's running: that's you wanting the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { agents.show(); return false }
    /// The checks' way of pressing "Quit Anyway".
    var quitAnyway = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let busy = agents.model.team.working
        guard !busy.isEmpty, !quitAnyway else { return .terminateNow }
        let a = NSAlert()
        a.messageText = busy.count == 1 ? "\(busy[0]) is in the middle of something" : "\(busy.count) agents are in the middle of something"
        a.informativeText = "Quitting cuts them off. They can carry on where they were next time."
        a.addButton(withTitle: "Keep Going"); a.addButton(withTitle: "Quit Anyway")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { saveAll(); agents.model.feed.queue.sync { agents.model.feed.flush() }; agents.model.team.quitAll() }

    @objc private func addRandomParty() {
        var picks: [LoadedSpecies] = []
        let out = Set(world.creatures.map(\.species.id))
        for sp in species.values.shuffled() where picks.count < 5 && !out.contains(sp.info.id) { picks.append(sp) }
        if picks.isEmpty { return }
        let m = NSEvent.mouseLocation
        let vf = (NSScreen.screens.first { $0.frame.contains(m) } ?? NSScreen.main)?.visibleFrame ?? .zero
        for (i, sp) in picks.enumerated() {
            let x = Double(vf.minX) + Double(vf.width) * (0.2 + 0.15 * Double(i))
            world.spawn(sp.info, at: Vec2(x, Double(vf.maxY) - sp.info.pointSize.y - 4))
            bonds.markSeenToday(sp.info.id)
            world.setBond(bonds.bond(sp.info.id).strength, forSpecies: sp.info.id)
        }
        saveRoster()
        rebuildMenu()
        schedule(rate: 60)
    }

    @objc private func removeCreature(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        world.remove(id)
        overlay.render()
        saveRoster()
        rebuildMenu()
    }

    @objc private func togglePause() {
        setOn(paused)
    }

    /// On or off, remembered for next time. Off: everyone goes in and only the hanging houses stay, lights out.
    private func setOn(_ on: Bool) {
        paused = !on
        UserDefaults.standard.set(paused, forKey: "power.off")
        overlay.paused = paused
        lastTick = CACurrentMediaTime()
        schedule(rate: on ? 60 : 4)
        rebuildMenu()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "This works when Gremlets runs from Gremlets.app (not `swift run`).\n\n\(error.localizedDescription)"
            alert.runModal()
        }
        rebuildMenu()
    }

    // MARK: Companion

    private func setUpCompanion() {
        for c in world.creatures {
            bonds.markSeenToday(c.species.id)
            world.setBond(bonds.bond(c.species.id).strength, forSpecies: c.species.id)
        }
        bonds.save()
        overlay.gardenFX.model = garden
        focus.onFocusStart = { [weak self] in
            guard let self else { return }
            self.world.focusMode = true
            self.garden.begin(minutes: self.focus.focusMinutes)
            if let id = self.world.say() { self.overlay.showBubble("I planted a seed in the Focus Garden. Let's grow it! 🌱", on: id, seconds: 4) }
            self.rebuildMenu()
        }
        focus.onBreakStart = { [weak self] in
            guard let self else { return }
            // A finished session: log it, and every Gremlet that kept you company grows a little closer.
            self.focusLog.record(minutes: self.focus.focusMinutes)
            for id in Set(self.world.creatures.map(\.species.id)) {
                let before = self.bonds.bond(id).level
                self.bonds.addFocusSession(id)
                let after = self.bonds.bond(id)
                if after.level > before, let c = self.world.creatures.first(where: { $0.species.id == id }) {
                    self.world.setBond(after.strength, forSpecies: id); self.overlay.bondLevelUp(c)
                }
            }
            self.bonds.save()
            self.world.receive(.pass); self.schedule(rate: 60)
            self.plantFinished(self.garden.finish())
            self.rebuildMenu()
        }
        focus.onBreakEnd = { [weak self] in self?.world.receive(.done); self?.rebuildMenu() }
        let server = ControlServer { [weak self] method, path, query in
            guard let self else { return (404, "{}") }
            return self.handleControl(method: method, path: path, query: query)
        }
        server.pages["/widget"] = { [weak self] in self?.widget.pairPage() ?? "" }
        overlay.onClicked = { [weak self] c, asleep in self?.answerClick(c, wasAsleep: asleep) }
        overlay.onHouseClicked = { [weak self] r in self?.homeWindow.show(beside: r) }
        overlay.onHouseMenu = { [weak self] p in self?.houseMenu(at: p) }
        if UserDefaults.standard.bool(forKey: "power.off") { DispatchQueue.main.async { [weak self] in self?.setOn(false) } }
        overlay.onDoubleClick = { [weak self] id in self?.sayHello(id) }
        overlay.onRightClick = { [weak self] id in self?.showAskMenu(id) }
        world.questBoard = nil
        // The Dock: icons to hop on, apps opening and quitting, badges.
        dock.onChange = { [weak self] icons in self?.world.dockIcons = icons }
        dock.onOpened = { [weak self] app in self?.world.dockAppOpened(app); self?.schedule(rate: 60) }
        dock.onQuit = { [weak self] app in self?.world.dockAppQuit(app); self?.schedule(rate: 60) }
        dock.onBadge = { [weak self] app in self?.world.dockBadgeAppeared(app); self?.schedule(rate: 60) }
        overlay.icons = icons
        icons.onChange = { [weak self] in self?.rebuildMenu() }
        icons.refresh()
        // No weather or location (Braydon, Dec 15): forget any city saved by an older version.
        UserDefaults.standard.removeObject(forKey: "weather.place")
        netMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let now = path.status == .satisfied
                if let was = self.online, was != now { self.world.machineSignal(now ? .online : .offline); self.schedule(rate: 60) }
                self.online = now
            }
        }
        netMonitor.start(queue: DispatchQueue(label: "gremlets.net"))
        server.start()
        control = server
        // Boss key: ⌃⌥G hides/shows every Gremlet instantly.
        hideHotKey = HotKey(keyCode: kVK_ANSI_G, modifiers: controlKey | optionKey, id: 1) { [weak self] in self?.toggleHidden() }
        // ⌃⌥A: every agent, from anywhere.
        agentsHotKey = HotKey(keyCode: kVK_ANSI_A, modifiers: controlKey | optionKey, id: 2) { [weak self] in self?.agents.toggle() }
        if CommandLine.arguments.contains("--focus-demo") { focus.breakMinutes = 0.25; focus.startFocus(minutes: 0.25) }
    }

    private func handleControl(method: String, path: String, query: [String: String]) -> (Int, String) {
        let name = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        if name == "mcp" {
            return handleMCP(query)
        }
        if name == "status" {
            let ids = world.creatures.map { "\"\($0.species.id)\"" }.joined(separator: ",")
            let primaryTop = Double(NSScreen.screens.first?.frame.maxY ?? 0)
            let busy = world.creatures.compactMap { c -> String? in
                guard let j = c.job else { return nil }
                // Top-left based screen coordinates, the same as `screencapture -R`.
                return #"{"gremlet":"\#(c.species.id)","craft":"\#(j.craft.rawValue)","shelf":\#(j.shelfSide != nil),"x":\#(Int(c.pos.x)),"y":\#(Int(primaryTop - c.pos.y))}"#
            }.joined(separator: ",")
            let f = focus.label.map { "\"\($0)\"" } ?? "null"
            let h = presence.hidden.map { "\"\($0.rawValue)\"" } ?? "null"
            let jobs = world.creatures.compactMap { c -> String? in
                guard let j = c.job, j.kind == .claude else { return nil }
                return #"{"gremlet":"\#(c.species.id)","phase":"\#(j.phase)","blocks":\#(j.blocks),"work":\#(Int(j.workSeconds)),"window":\#(j.windowID.map(String.init) ?? "null"),"side":\#(j.shelfSide.map { String(Int($0)) } ?? "null"),"label":"\#(j.label ?? "")","onTextBox":\#(world.isOnTextBox(c)),"box":\#(j.windowID.flatMap { world.textBoxes[$0] }.map { "[\(Int($0.minX)),\(Int($0.maxX)),\(Int($0.up))]" } ?? "null"),"exact":\#(textBoxes.isExact),"pose":"\#(c.workingPose ?? "")"}"#
            }.joined(separator: ",")
            let trees = world.bonsaiPlacements.map { #"{"project":"\#($0.project)","slot":\#($0.slot),"window":\#($0.windowID.map(String.init) ?? "null"),"x":\#(Int($0.base.x)),"y":\#(Int($0.base.y)),"scale":\#($0.scale)}"# }.joined(separator: ",")
            // Expeditions underway (legs done / planned, the current move), chests and what's been built.
            let runs = world.creatures.compactMap { c -> String? in
                guard let ex = c.expedition else { return nil }
                let goal: String = { if case .treasure(let id) = ex.goal { return "chest \(id)" }; return "summit" }()
                return #"{"gremlet":"\#(c.species.id)","goal":"\#(goal)","phase":"\#(ex.phase)","leg":\#(ex.index),"legs":[\#(ex.methods.map { "\"\($0.rawValue)\"" }.joined(separator: ","))],"x":\#(Int(c.pos.x)),"y":\#(Int(primaryTop - c.pos.y)),"activity":"\#(c.activity)"}"#
            }.joined(separator: ",")
            let who = world.creatures.map { c -> String in
                #"{"id":\#(c.id),"species":"\#(c.species.id)","activity":"\#(c.activity)","grounded":\#(c.isGrounded),"x":\#(Int(c.pos.x)),"y":\#(Int(primaryTop - c.pos.y)),"job":\#(c.job != nil),"home":\#(c.homeUntil != nil),"ground":\#(c.groundOwner.map(String.init) ?? "null")}"#
            }.joined(separator: ",")
            let chests = world.chests.map { #"{"id":\#($0.id),"x":\#(Int($0.pos.x)),"y":\#(Int(primaryTop - $0.pos.y)),"golden":\#($0.golden),"carriedBy":\#($0.carriedBy.map(String.init) ?? "null")}"# }.joined(separator: ",")
            return (200, #"{"ok":true,"gremlets":[\#(ids)],"focus":\#(f),"paused":\#(paused),"hidden":\#(h),"away":\#(presence.isAway),"focusToday":\#(Int(focusLog.todayMinutes)),"streak":\#(focusLog.streak),"busy":[\#(busy)],"claude":[\#(jobs)],"ledges":\#(world.terminalLedges.count),"trees":[\#(trees)],"expeditions":[\#(runs)],"chests":[\#(chests)],"who":[\#(who)],"door":\#(world.door.map { String(Int($0)) } ?? "null"),"flags":\#(world.flags.count),"ziplines":\#(world.ziplines.count),"stairs":\#(world.stairs.count),"rails":\#(world.rails.count),"widgets":\#(world.widgetIDs.count),"pantry":\#(world.pantry),"care":\#(world.homeCare),"houseStage":\#(world.houseStage),"birds":\#(world.birds.count),"critters":\#(world.critters.count),"ownDay":\#(world.ownDay),"pace":"\#(world.pace?.rawValue ?? "none")","barrel":\#((world.rainBarrel * 100).rounded() / 100),"patch":"\#(world.patchSaved)","mail":\#(world.mailbox.count),"unread":\#(world.unreadMail),"mailOpen":\#(world.mailOpen),"lanterns":\#(world.mossLanterns.count),"seeds":"\#(world.seedTinSaved)","leaves":\#((world.porchLeaves * 100).rounded() / 100),"snow":\#((world.roofSnow * 100).rounded() / 100),"jar":\#(world.fireflyJar),"hive":\#(world.hasHive),"basket":\#(world.basket.map { "\"\($0.phase)\"" } ?? "null"),"basketLanding":\#(world.basketLanding().map { String(Int($0.y)) } ?? "null"),"ax":\#(AXIsProcessTrusted()),"menuBar":[\#(world.menuBars.map { b in b.map { b in "[" + b.clear.map { "[\(Int($0.lo)),\(Int($0.hi))]" }.joined(separator: ",") + "]" } ?? "null" }.joined(separator: ","))],"topWalks":[\#(world.surfaces.filter { t in t.kind == .windowTop && t.y > (world.screens.first?.maxY ?? .infinity) - 40 }.map { "[\(Int($0.minX)),\(Int($0.maxX)),\(Int($0.y))]" }.joined(separator: ","))]}"#)
        }
        guard method == "POST" else { return (405, #"{"ok":false,"error":"use POST"}"#) }
        switch name {
#if DEBUG
        case "typing":   // test builds only: as if you were typing in the first helper's window
            pretendTypingUntil = CACurrentMediaTime() + (Double(query["seconds"] ?? "") ?? 0)
            world.typingStage = query["stage"] == "paused" ? .paused : query["stage"] == "glance" ? .glance : .writing
            world.typedKeys = Int(query["keys"] ?? "") ?? 20
            world.typingWindow = pretendTypingUntil > CACurrentMediaTime() ? world.creatures.compactMap { $0.job?.kind == .claude ? $0.job?.windowID : nil }.first : nil
            return (200, #"{"ok":\#(world.typingWindow != nil)}"#)
        case "tree":   // `gremlet tree water|prune|shake|hug|read|nap|swing|lounge|dangle|lookout|hide`
            #if DEBUG
            if let x = query["drop"].flatMap(Double.init), let t = world.bonsaiPlacements.first, let c = world.creatures.first(where: { $0.job == nil }) {
                world.beginDrag(c, at: c.pos, time: 0); world.drag(c, to: t.base + Vec2(x, 60), time: 0.5); world.endDrag(c, time: 2)
            }
            #endif
            let ok = TreeChore(rawValue: query["do"] ?? "").map { world.startTreeChore($0) } ?? false
            schedule(rate: 60)
            return (200, #"{"ok":\#(ok)}"#)
        case "mouse":   // test builds only: as if the pointer were here, for the see-through bubble
            overlay.pretendMouse = query["x"].flatMap(Double.init).flatMap { x in query["y"].flatMap(Double.init).map { CGPoint(x: x, y: $0) } }
            overlay.updateSeeThrough()
            return (200, #"{"ok":true,"overTree":\#(overlay.seeThrough.overTree),"trees":[\#((overlay.fx.treeLayers + overlay.bonsaiFX.treeLayers + overlay.shelfTrees).map { "[\(Int($0.frame.minX)),\(Int($0.frame.minY)),\(Int($0.frame.width)),\(Int($0.frame.height))]" }.joined(separator: ","))]}"#)
        case "motion":   // test builds only: flips Reduce Motion the way the system tells of it, and counts what never stops moving
            if query["plants"] == "1" { world.showAllPlants() }
            if let r = query["reduced"] {
                Motion.pretend = r == "1"
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            }
            var endless: [String: Int] = [:]
            func look(_ l: CALayer) {
                for k in l.animationKeys() ?? [] where l.animation(forKey: k)?.repeatCount == .infinity { endless[k, default: 0] += 1 }
                for s in l.sublayers ?? [] { look(s) }
            }
            for s in overlay.screenRefs { look(s.root) }
            return (200, #"{"ok":true,"reduced":\#(Motion.reduced),"gentle":\#(world.gentle),"endless":\#(endless.values.reduce(0, +)),"which":"\#(endless.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))"}"#)
        case "film":   // test builds only (Film.swift)
            let notes = overlay.film(query, prepare: { c in
                if query["bare"] == "1" { world.mossMinutes = 0 }
                if let m = query["moss"].flatMap(Double.init) { world.mossMinutes = m }
                world.filmReady(c, asleep: query["asleep"] == "1", doing: query["do"] ?? "")
            }, step: {
                world.step(1.0 / 60)
                overlay.handle(world.drainEvents()); overlay.fx.handle(world.drainMossEvents())
            })
            lastTick = CACurrentMediaTime()
            return notes.map { (200, $0) } ?? (400, #"{"ok":false}"#)
        case "snapshot":
            // Test builds only: the Gremlets' own layers, drawn to a PNG (nothing of the screen behind them).
            guard let path = query["path"], let r = overlay.screenRefs.first else { return (400, #"{"ok":false}"#) }
            let k = 2.0, w = Int(r.frame.width * k), h = Int(r.frame.height * k)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (500, #"{"ok":false}"#) }
            ctx.scaleBy(x: k, y: k)
            ctx.interpolationQuality = .none
            // (Drawing a layer to a picture goes by the order they were added, not their depth: put them in order first.)
            r.root.sublayers = (r.root.sublayers ?? []).enumerated().sorted { ($0.element.zPosition, $0.offset) < ($1.element.zPosition, $1.offset) }.map(\.element)
            CATransaction.flush()
            (r.root.presentation() ?? r.root).render(in: ctx)
            guard let img = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return (500, #"{"ok":false}"#) }
            try? png.write(to: URL(fileURLWithPath: path))
            return (200, #"{"ok":true}"#)
#endif
        case "focus":
            let minutes = Double(query["minutes"] ?? "") ?? 25
            focus.startFocus(minutes: min(max(minutes, 1), 180))
        case "hide", "show":
            manuallyHidden = name == "hide"
            updatePresence()
            return (200, #"{"ok":true}"#)
        case "unfocus":
            plantFinished(garden.finish(minFocusSeconds: 300))
            focus.stop(); world.focusMode = false; rebuildMenu()
#if !PUBLIC_BUILD
        case "test-click":
            // Test only: a click at a global point (bottom-left origin), as if the mouse went down there.
            guard let x = query["x"].flatMap(Double.init), let y = query["y"].flatMap(Double.init) else { return (400, #"{"ok":false}"#) }
            let what = overlay.whatsAt(CGPoint(x: x, y: y))
            overlay.mouseDown(at: CGPoint(x: x, y: y), time: CACurrentMediaTime())
            if let dy = query["drag"].flatMap(Double.init) { overlay.mouseDragged(to: CGPoint(x: x, y: y + dy), time: CACurrentMediaTime()) }
            overlay.mouseUp(at: CGPoint(x: x, y: y + (query["drag"].flatMap(Double.init) ?? 0)), time: CACurrentMediaTime())
            return (200, #"{"ok":true,"home":\#(homeWindow.isOpen),"on":\#(!paused),"hit":"\#(what)","houses":[\#(overlay.fx.houseLayers.compactMap { l in l is HouseLayer ? overlay.screenFrame(root: l.superlayer ?? l).map { "[\(Int(l.frame.minX + $0.minX)),\(Int(l.frame.minY + $0.minY)),\(Int(l.frame.width)),\(Int(l.frame.height))]" } : nil }.joined(separator: ","))]}"#)
#endif
        case "power":
            // `gremlet power on|off`: the switch in the Gremlets window.
            setOn((query["on"] ?? "1") != "0")
            return (200, #"{"ok":true,"on":\#(!paused)}"#)
        case "agents":
            // Opens a chat in Claude and says whether its text box can be found. Types and sends nothing.
            if let c = query["look"] { agents.model.look(c); return (200, #"{"ok":true}"#) }
            // `gremlet agents`: open the Agents window.
#if DEBUG
            if query["unseen"] == nil { agents.show() }
#else
            agents.show()
#endif
#if DEBUG
            let m = agents.model
            switch query["page"] ?? "" { case "plan": m.page = .plan; case "needs": m.page = .chats(.state(.needsYou)); case "all": m.page = .chats(.all); default: break }
            if let q = query["search"] { m.search = q }
            if let id = query["pick"] { m.selected = id }
            if let q = query["palette"] { m.palette = q }
            if query["new"] != nil { m.newAgent(prompt: "Tidy up the settings page") }
            if let k = query["press"].flatMap(UInt16.init), let ch = query["char"], let n = agents.windowNumber,
               let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: query["cmd"] != nil ? .command : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: k) { NSApp.postEvent(e, atStart: false) }
            if let t = query["plan"]?.removingPercentEncoding { m.addPlan(t, chat: query["for"].flatMap { id in m.chats.first { $0.id == id } }) }
            if let t = query["leave"]?.removingPercentEncoding, let c = m.current { m.reply = t; if c.state == .working { m.send(c) } }
            if query["handled"] != nil, let c = m.current { m.handled(c) }
            if let a = query["answer"], let k = m.asks.values.first { m.answer(k, a) }
            if query["next"] != nil { m.nextWaiting() }
            if let who = query["menu"], let t = m.team.team.mates.first(where: { $0.name == who }) {
                let l = answerItems(t)
                if let pick = query["choose"]?.removingPercentEncoding { l.first { $0.title == pick }.map(runItem) }
                return (200, String(decoding: (try? JSONSerialization.data(withJSONObject: ["items": l.map(\.title), "out": t.conversation.flatMap { buddy.creatureID(session: $0) }.flatMap { id in world.creatures.first { $0.id == id }?.species.id } ?? "", "keeper": m.book.keepers[t.chatID] ?? "", "all": world.creatures.map(\.species.id), "saved": UserDefaults.standard.stringArray(forKey: rosterKey) ?? [], "bubble": overlay.hasBubbles, "waiting": world.creatures.contains { $0.job?.needsYou == true }] as [String: Any])) ?? Data(), as: UTF8.self))
            }
            if let op = query["do"], op.hasPrefix("phone") { return (200, board.test(op, query.mapValues { $0.removingPercentEncoding ?? $0 })) }
            if let op = query["do"] { return (200, teamTest(m, op, query.mapValues { $0.removingPercentEncoding ?? $0 })) }
            if query["shut"] != nil { agents.toggle(); return (200, #"{"ok":true}"#) }
            if query["close"] != nil { m.draft = nil; m.palette = nil }
            if let path = query["shot"], path.hasPrefix("/private/tmp/") { _ = agents.snapshot(to: path) }
            return (200, #"{"ok":true,"ready":\#(m.ready),"chats":\#(m.chats.count),"shown":[\#(m.shown.map { "[\"\($0.id)\",\"\($0.state)\",\"\(m.book.keepers[$0.id] ?? "")\"]" }.joined(separator: ","))],"hits":\#(m.hits.count),"asks":\#(m.asks.count),"selected":"\#(m.selected ?? "")","palette":\#(m.palette != nil),"draft":\#(m.draft != nil),"left":\#(m.current.map { m.left($0).count } ?? 0),"pins":\#(m.book.pinned.count),"inUse":\#(agents.isInUse)}"#)
#else
            return (200, "{\"ok\":true}")
#endif
        case "open-home":
            // `gremlet open-home`: open the Home window.
            homeWindow.show()
#if !PUBLIC_BUILD
            if let path = query["shot"], path.hasPrefix("/private/tmp/") { _ = homeWindow.snapshot(to: path, settings: query["settings"] == "1") }
#endif
            return (200, "{\"ok\":true}")
        case "event":
            guard let k = SpectacleKind(rawValue: query["kind"] ?? "") else { return (400, #"{"ok":false,"error":"kind must be meteors, festival or lanterns"}"#) }
            guard world.startEvent(k) else { return (409, #"{"ok":false,"error":"an event is already running"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "demo":
            // A scripted Claude session on the front window; the reply names the screen region worth recording.
            let seconds = min(120, max(20, Double(query["seconds"] ?? "") ?? 42))
            let pid = query["pid"].flatMap { Int32($0) }
            guard let r = showcase.start(seconds: seconds, pid: pid) else {
                return (409, #"{"ok":false,"error":"no front window with room above it (or a demo is already running)"}"#)
            }
            schedule(rate: 60)
            return (200, #"{"ok":true,"seconds":\#(Int(seconds)),"region":"\#(Int(r.minX)),\#(Int(r.minY)),\#(Int(r.width)),\#(Int(r.height))"}"#)
        case "night":
            let arg = (query["on"] ?? "auto").lowercased()
            if arg == "auto" { nightOverride = nil } else { nightOverride = (["on", "1", "true", "yes"].contains(arg), Date().addingTimeInterval(600)) }
            housekeeping(elapsed: 0); overlay.fx.rebuild(); overlay.bonsaiFX.rebuild(); schedule(rate: 60)
            return (200, #"{"ok":true,"night":\#(world.isNight)}"#)
#if !PUBLIC_BUILD   // ambient extras: they happen on their own; triggering them is for testing
        case "kite":
            guard world.startKiteWithAnyone() else {
                return (409, #"{"ok":false,"error":"nobody free to fly one right now"}"#)
            }
            return (200, #"{"ok":true}"#)
#endif
        case "postcard":
            // A sample postcard in the mailbox (what a session finishing while you're away leaves).
            guard world.mailboxSpot != nil else { return (409, #"{"ok":false,"error":"no hanging home showing"}"#) }
            world.post(Postcard(project: query["project"] ?? "Gremlets", text: query["text"] ?? "48 min · 31 edits · 3 tasks done · tests passing", at: Date().timeIntervalSince1970))
            saveMoss()
            schedule(rate: 60)
            return (200, #"{"ok":true,"unread":\#(world.unreadMail)}"#)
        case "patch":
            // Sow the vegetable patch now (ripe=1: ready to pick).
            guard world.sowPatchNow(ripe: query["ripe"] == "1") else { return (409, #"{"ok":false,"error":"the nest hut isn't out (full screen, or widgets in both top corners)"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true,"patch":"\#(world.patchSaved)"}"#)
        case "porch":
            // Pile up autumn leaves or snow on the nest hut now (to try the sweeping), or clear them.
            switch query["what"] ?? "leaves" {
            case "snow": world.roofSnow = 1
            case "clear": world.roofSnow = 0; world.porchLeaves = 0
            default: world.porchLeaves = 1
            }
            schedule(rate: 60)
            return (200, #"{"ok":true,"leaves":\#(world.porchLeaves),"snow":\#(world.roofSnow)}"#)
        case "jar":
            // Fireflies in the jar now.
            world.fireflyJar = World.jarMax
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "seeds":
            // Seeds from a friend for the patch now.
            guard let crop = world.newFriendCrop, world.receiveSeeds(crop, by: world.say()) else { return (409, #"{"ok":false,"error":"the seed tin has every kind already"}"#) }
            saveMoss()
            return (200, #"{"ok":true,"seeds":"\#(world.seedTinSaved)"}"#)
        case "morningcard":
            // Yesterday's postcard in the mailbox now.
            guard postMorningCard(force: true) else { return (409, #"{"ok":false,"error":"nothing to tell about yesterday"}"#) }
            return (200, #"{"ok":true}"#)
        case "lanterns":
            // Someone sets a lantern out on the moss now.
            guard world.hangLanternNow() else { return (409, #"{"ok":false,"error":"nobody free on a window top"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "bird":
            // A bird drops by now.
            guard world.spawnBird() else { return (409, #"{"ok":false,"error":"one's already here"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "family":
            // gremlet family <key>: Add a Gremlet ▸ <family> ▸ Add All (key: animal, guardian, versiontwo, …).
            let key = query["name"] ?? ""
            let ids = species.values.filter { $0.info.family == key }.map(\.info.id).sorted()
            guard !ids.isEmpty else { return (404, #"{"ok":false,"error":"no family by that name"}"#) }
            let n = addAll(ids)
            return (200, #"{"ok":true,"added":\#(n)}"#)
        case "home":
            // gremlet home: everyone waves goodbye and leaves the screen, same as the menu's Send Everyone Home.
            let n = sendAllHome()
            return (200, #"{"ok":true,"sent":\#(n)}"#)
        case "nudge":
            guard world.nudgeHome() else { return (409, #"{"ok":false,"error":"no hanging home showing (or just nudged)"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "pantry":
            if let n = query["n"].flatMap(Int.init) { world.pantry = max(0, min(World.pantryMax, n)); saveMoss() }
            if let n = query["care"].flatMap(Int.init) { world.homeCare = max(0, n); saveMoss() }
            return (200, #"{"ok":true,"pantry":\#(world.pantry),"care":\#(world.homeCare),"stage":\#(world.houseStage)}"#)
        case "ask":
            // gremlet ask <idea> [name]: what the right-click menu does (no idea: lists what each could do).
            let pool = world.creatures.filter { c in query["name"].map { $0.isEmpty || c.species.id == $0 || c.species.name.lowercased() == $0.lowercased() } ?? true }
            guard let raw = query["idea"], !raw.isEmpty else {
                let list = pool.map { c in #"{"gremlet":"\#(c.species.id)","ideas":[\#(world.ideas(for: c).map { "\"\($0.rawValue)\"" }.joined(separator: ","))]}"# }
                return (200, "[\(list.joined(separator: ","))]")
            }
            guard let idea = Idea(rawValue: raw) else { return (400, #"{"ok":false,"error":"unknown idea"}"#) }
            guard let c = pool.first(where: { world.ideas(for: $0).contains(idea) }), world.ask(c, idea) else {
                return (409, #"{"ok":false,"error":"nobody can do that from where they are right now"}"#)
            }
            overlay.ecoFX.handle(world.drainEcoEvents())
            schedule(rate: 60)
            return (200, #"{"ok":true,"gremlet":"\#(c.species.id)"}"#)
#if !PUBLIC_BUILD   // ambient extras: they happen on their own; triggering them is for testing
        case "stairs":
            guard world.startStairsWithAnyone() else {
                return (409, #"{"ok":false,"error":"nowhere to build up to: a Gremlet standing on a floor or window needs another window's top 90 to 480 points above it, with room beside it"}"#)
            }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
#endif
        case "moss":
            // Preview the overgrowth at a number of minutes of Claude work (0 clears it), or set someone to work on it.
            if let what = query["do"] {
                guard world.startMossActivity(what) else { return (409, #"{"ok":false,"error":"nobody free near moss for that (climb needs vines: 40+ minutes of moss)"}"#) }
                schedule(rate: 60)
                return (200, #"{"ok":true}"#)
            }
            if let v = query["minutes"].flatMap(Double.init) { world.mossMinutes = v.clamped(0, World.mossMax); saveMoss() }
            schedule(rate: 60)
            return (200, #"{"ok":true,"minutes":\#(Int(world.mossMinutes)),"care":\#(Int(world.mossCare * 100))}"#)
        case "picnic":
            guard world.startPicnic() else { return (409, #"{"ok":false,"error":"no one free for a picnic"}"#) }
            schedule(rate: 60); return (200, #"{"ok":true}"#)
        case "blanket":
            guard world.bringBlanket(towardX: Double(NSEvent.mouseLocation.x)) else { return (409, #"{"ok":false,"error":"no one free"}"#) }
            schedule(rate: 60); return (200, #"{"ok":true}"#)
        case "friendseed":
            guard world.friendSeed(tint: 0x8FD3FF) else { return (409, #"{"ok":false,"error":"no window top to grow on"}"#) }
            schedule(rate: 60); return (200, #"{"ok":true}"#)
        case "stretch":
            world.stretchBreak(); schedule(rate: 60); return (200, #"{"ok":true}"#)
        case "critters":
            // A ladybug, a bee and a little snail come out onto the moss now.
            let n = world.crittersNow()
            guard n > 0 else { return (409, #"{"ok":false,"error":"no window top for them"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true,"critters":\#(n)}"#)
        case "dock":
            // Someone hops along the Dock now (needs Play on the Dock + Accessibility).
            guard world.dockHopNow() else {
                return (409, dock.trusted ? #"{"ok":false,"error":"no Dock icons along the bottom (hidden, on a side, or full screen)"}"# : #"{"ok":false,"error":"allow Gremlets in System Settings > Privacy & Security > Accessibility"}"#)
            }
            schedule(rate: 60)
            return (200, #"{"ok":true,"icons":\#(world.dockIcons.count)}"#)
        case "fireflies":
            // A few fireflies come out over the moss now (night or not) for a couple of minutes.
            guard world.firefliesNow() else { return (409, #"{"ok":false,"error":"no moss or window top for them"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
#if !PUBLIC_BUILD
        case "quest":
            // gremlet quest [done N | undo N | add TEXT | remove N]: the list only (the corner board is gone).
            switch query["do"] ?? "" {
            case "done": if let n = query["n"].flatMap(Int.init) { quests.setDone(n, true) }
            case "undo": if let n = query["n"].flatMap(Int.init) { quests.setDone(n, false) }
            case "add": quests.add(Self.decoded(query["text"] ?? ""))
            case "remove": if let n = query["n"].flatMap(Int.init) { quests.remove(n) }
            default: break
            }
            let list = quests.steps.enumerated().map { i, st in "\(st.done ? "[x]" : "[ ]") \(i + 1). \(st.text)" }.joined(separator: "\n")
            return (200, list + "\n")
#endif
        case "sprout":
            // Something ready to pick comes up in the moss on a window top (daisy, mushroom, berries, dandelion).
            let kind = query["kind"].flatMap { MossSprout.Kind(rawValue: $0) }
            guard world.sproutNow(kind) else { return (409, #"{"ok":false,"error":"no window top to grow on"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "garden":
            switch query["do"] ?? "" {
            case "water": waterGarden()
            case "plant":   // a test plant (gremlet garden plant [stage]) without waiting out a session
                let stage = Int(query["stage"] ?? "") ?? 4
                garden.begin(minutes: 1)
                _ = garden.advance(Double(stage) * 15, distracted: false)
                plantFinished(garden.finish())
            case "snack": giveSnackFromMenu()
            default: break
            }
            schedule(rate: 60)
            return (200, garden.statusJSON)
        case "boost":
            guard world.startBoostWithAnyone() else { return (409, #"{"ok":false,"error":"no pair free near a window just out of jumping reach"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "react":
            // Demo the reactions to the Mac without waiting for them: screenshot, battery, plugged, offline, online.
            let sig: MachineSignal?
            switch query["name"] ?? "" {
            case "screenshot": sig = .screenshot
            case "battery": sig = .batteryLow(percent: 9)
            case "plugged": sig = .pluggedIn
            case "offline": sig = .offline
            case "online": sig = .online
            case "meeting": overlay.meetingTitle = "Team sync"; sig = .meetingSoon
            case "bedtime": sig = .lateNight
            case "hungry": sig = .hungry
            case "fed": sig = .fed
            case "music": world.lastMusicDanceReset(); sig = .music
            case "distracted": sig = .distracted
            case "back": sig = .focusBack
            default: sig = nil
            }
            guard let sig else { return (400, #"{"ok":false,"error":"name must be screenshot, battery, plugged, offline, online, meeting, bedtime, hungry, fed, music, distracted or back"}"#) }
            world.machineSignal(sig)
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
#if !PUBLIC_BUILD   // ambient extras: they happen on their own; triggering them is for testing
        case "expedition":
            guard world.startExpeditionWithAnyone(.summit) else {
                return (409, #"{"ok":false,"error":"no route up: nobody free, or nothing standable high enough above them"}"#)
            }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
#endif
#if !PUBLIC_BUILD   // ambient extras: they happen on their own; triggering them is for testing
        case "chest":
            guard let id = world.spawnChest() else {
                return (409, #"{"ok":false,"error":"nowhere to hide a chest: it needs a window top or ledge 220 points or more above the floor"}"#)
            }
            let going = world.startExpeditionWithAnyone(.treasure(id))
            schedule(rate: 60)
            return (200, #"{"ok":true,"chest":\#(id),"expedition":\#(going)}"#)
#endif
#if !PUBLIC_BUILD   // ambient extras: they happen on their own; triggering them is for testing
        case "cart":
            guard world.startRailWithAnyone() else {
                return (409, #"{"ok":false,"error":"no window wide enough for a rail (420 points or more along the top, with nobody free)"}"#)
            }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
#endif
        case "wrapped":
            let m: WrappedPoster.Month
            if query["sample"] == "1" {
                m = WrappedPoster.sample()
            } else {
                let parts = Self.decoded(query["month"] ?? "").split(separator: "-").compactMap { Int($0) }
                let c = Calendar.current.dateComponents([.year, .month], from: Date())
                let (y, mo) = parts.count == 2 && (1...12).contains(parts[1]) ? (parts[0], parts[1]) : (c.year ?? 2026, c.month ?? 1)
                m = WrappedPoster.gather(year: y, month: mo, world: world, log: dayLog, sessions: buddy.sessionLog.recent, stats: stats.days)
                if m.edits == 0 && m.tasks == 0 && !m.hasWork { return (404, #"{"ok":false,"error":"nothing logged for that month yet (try gremlet wrapped --sample)"}"#) }
            }
            guard let url = WrappedPoster.make(m, world: world) else { return (500, #"{"ok":false}"#) }
            return (200, #"{"ok":true,"path":"\#(url.path)"}"#)
        case "plant":
            world.rotateGroveNow()
            schedule(rate: 60)
            let k = world.grove.featured.flatMap { $0 >= 0 ? world.grove.plants[$0].kind.rawValue : nil } ?? "none"
            return (200, #"{"ok":true,"plant":"\#(k)"}"#)
        case "compact":
            // Preview full-screen mode for 30 seconds (it follows the real full-screen state after that).
            compactPreviewUntil = query["off"] == nil ? CACurrentMediaTime() + 30 : 0
            refreshEnvironment()
            schedule(rate: 60)
            return (200, #"{"ok":true,"compact":\#(world.compact)}"#)
        case "notch":
            guard world.notchHomeShowing else { return (409, #"{"ok":false,"error":"a window is in the space under the notch, so the home is tucked away"}"#) }
            guard world.startNotchTrip() else { return (409, #"{"ok":false,"error":"nobody can find a way up right now (it needs windows reaching up toward the top of the screen)"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
        case "merchant":
            guard world.callMerchant() else { return (409, #"{"ok":false,"error":"the merchant is already here"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
#if !PUBLIC_BUILD   // ambient extras: they happen on their own; triggering them is for testing
        case "ferry":
            if query["cross"] != nil {
                guard world.sendFerryThroughDoor() else { return (409, #"{"ok":false,"error":"no screen linked and open (gremlet link), or the ferry is already leaving"}"#) }
                schedule(rate: 60)
                return (200, #"{"ok":true}"#)
            }
            guard world.callFerry() else { return (409, #"{"ok":false,"error":"the ferry is already out, or there's no high window to dock at"}"#) }
            schedule(rate: 60)
            return (200, #"{"ok":true}"#)
#endif
        case "grove/feed":
            let n = min(50, max(1, Int(query["tasks"] ?? "") ?? 1))
            for _ in 0..<n { world.feedGrove() }
            saveGrove()
            return (200, #"{"ok":true,"tasks":\#(world.grove.tasks)}"#)
        case "wish":   // shh: a little easter egg, not in the help text
            wishOnAStar()
            return (200, #"{"ok":true,"wish":"granted"}"#)
        case "hobby":
            let craft = query["craft"].flatMap { Craft(rawValue: $0) }
            let shelf: Bool? = query["shelf"].map { $0 == "1" }
            let style = query["style"].flatMap { ShelfStyle(rawValue: $0) }.flatMap { $0.retired ? nil : $0 }
            guard world.startHobbyNearCursor(craft: craft, onWindow: shelf, style: style) else {
                return (409, #"{"ok":false,"error":"no free Gremlet on the floor or a window"}"#)
            }
        case "desk/ask":
            return desk.ask(query["_body"])
        case "desk/wait":
            return desk.wait(query)
        case "job":
            return desk.job(query, decoded: Self.decoded)
        case "claude":
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "claude.lastSeen")
            world.claudeAround = true
            let r = buddy.handle(query)
            schedule(rate: 60)
            return r
        case "say":
            guard let text = SpeechText.clean(query["text"]) else { return (400, #"{"ok":false,"error":"text is required"}"#) }
            let seconds = min(max(Double(query["seconds"] ?? "") ?? 8, 2), 60)
            guard let id = world.say() else { return (409, #"{"ok":false,"error":"no Gremlets are out"}"#) }
            overlay.handle(world.drainEvents())
            overlay.render()
            overlay.showBubble(text, on: id, seconds: seconds)
        default:
            guard let signal = Signal(rawValue: name) else { return (404, #"{"ok":false,"error":"unknown action"}"#) }
            world.receive(signal)
        }
        schedule(rate: 60)
        return (200, #"{"ok":true}"#)
    }

    /// Bond bookkeeping from world events; celebrates when a bond levels up.
    private func trackBond(_ events: [WorldEvent]) {
        for e in events {
            let id: Int, petted: Bool
            switch e {
            case .petted(let i): id = i; petted = true
            case .poked(let i): id = i; petted = false
            default: continue
            }
            guard let c = world.creatures.first(where: { $0.id == id }) else { continue }
            let before = bonds.bond(c.species.id).level
            if petted { bonds.addPet(c.species.id) } else { bonds.addPoke(c.species.id) }
            let after = bonds.bond(c.species.id)
            if after.level > before {
                world.setBond(after.strength, forSpecies: c.species.id)
                overlay.bondLevelUp(c)
                rebuildMenu()
            }
        }
    }

    /// Once a second: menu bar timer text, focus phases, reminders, time-together and late-night sleepiness.
    private func presenceInput() -> PresenceInput {
        PresenceInput(now: CACurrentMediaTime(), manuallyHidden: manuallyHidden, inCall: inCall,
                      hideDuringCalls: hideDuringCalls, idleSeconds: idleSeconds, lowPower: lowPower)
    }
    private var inCall = false, idleSeconds = 0.0, lowPower = false, lastCallCheck = 0.0
    private var lastTypingCheck = 0.0, typingSince: Double?, lastFriendSeedDay = ""
#if !PUBLIC_BUILD
    let quests = QuestStore()
#endif

    /// Reads camera/mic/idle/power once a second and applies hide / show / away / welcome-back.
    private func updatePresence() {
        // Camera and microphone are checked every few seconds (walking the audio process list is not free).
        let t = CACurrentMediaTime()
        if !hideDuringCalls { inCall = false } else if t - lastCallCheck >= 3 {
            lastCallCheck = t
            inCall = SystemSignals.cameraInUse() || !VoiceInput.isListening && SystemSignals.microphoneInUse()
        }
        idleSeconds = SystemSignals.idleSeconds()
        world.userActive = idleSeconds < 90 && !presence.isHidden
#if DEBUG
        if ProcessInfo.processInfo.environment["GREMLETS_PRETEND_IDLE"] == "0" { world.userActive = true }
#endif
        lowPower = SystemSignals.lowPowerMode
        for e in presence.update(presenceInput()) {
            switch e {
            case .hide:
                overlay.hidden = true
            case .show:
                overlay.hidden = false
                lastTick = CACurrentMediaTime()       // don't simulate the time they were away in one giant step
                refreshEnvironment()
                schedule(rate: 30)
            case .away:
                world.receive(.sleep)
            case .welcomeBack:
                world.receive(.wake)
                schedule(rate: 60)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.world.receive(.wave) }
                // Postcards came while you were away: someone mentions it.
                if world.unreadMail > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
                        guard let self, let id = self.world.say() else { return }
                        let n = self.world.unreadMail
                        self.overlay.showBubble(n == 1 ? "A postcard came! 📬" : "\(n) postcards came! 📬", on: id, seconds: 3)
                    }
                }
            }
            rebuildMenu()
        }
    }

    @objc private func sendEveryoneHome() { sendAllHome() }

    /// Everyone waves goodbye, then leaves the screen (like Send One Home, all at once). Returns how many.
    @discardableResult
    private func sendAllHome() -> Int {
        let leaving = world.creatures.map(\.id)
        guard !leaving.isEmpty else { return 0 }
        for id in leaving { world.sayGoodbye(id) }
        schedule(rate: 60)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self else { return }
            for id in leaving where self.world.creatures.contains(where: { $0.id == id }) { self.world.remove(id) }
            self.overlay.render()
            self.saveRoster()
            self.rebuildMenu()
        }
        return leaving.count
    }

    /// Add a Gremlet ▸ <family> ▸ Add All: every one in the family that isn't out yet drops in, spread across the screen.
    @objc private func addFamily(_ sender: NSMenuItem) {
        guard let ids = sender.representedObject as? [String] else { return }
        addAll(ids)
    }

    @discardableResult
    private func addAll(_ ids: [String]) -> Int {
        let out = Set(world.creatures.map(\.species.id))
        let todo = ids.filter { !out.contains($0) && species[$0] != nil }
        guard !todo.isEmpty else { return 0 }
        let m = NSEvent.mouseLocation
        let vf = (NSScreen.screens.first { $0.frame.contains(m) } ?? NSScreen.main)?.visibleFrame ?? .zero
        var added = 0
        for (i, id) in todo.enumerated() {
            guard let sp = species[id] else { break }
            let x = Double(vf.minX) + Double(vf.width) * (Double(i) + 0.5) / Double(todo.count)
            world.spawn(sp.info, at: Vec2(x, Double(vf.maxY) - sp.info.pointSize.y - 4))
            bonds.markSeenToday(id)
            world.setBond(bonds.bond(id).strength, forSpecies: id)
            added += 1
        }
        guard added > 0 else { return 0 }
        saveRoster()
        rebuildMenu()
        schedule(rate: 60)
        return added
    }

    @objc private func toggleHidden() {
        manuallyHidden.toggle()
        updatePresence()
    }

    @objc private func toggleHideDuringCalls() {
        hideDuringCalls.toggle()
        updatePresence()
        rebuildMenu()
    }

    /// Everything that grows, saved together: on quitting, when the Mac goes to sleep, and once a minute.
    private func saveAll() {
        guard gardenLoaded else { return }
        saveGrove(); saveBonsai(); saveMoss(); bonds.save(); saveFriendships(); saveStats(force: true)
    }

    private func saveFriendships() {
        guard let data = try? JSONEncoder().encode(world.friendships) else { return }
        UserDefaults.standard.set(data, forKey: "friends.v1")
        // (The show's own tree isn't anybody's to look after.)
        if !showcase.running, let care = try? JSONEncoder().encode(world.treeCare) { UserDefaults.standard.set(care, forKey: "treecare.v1") }
    }

    /// True once every `seconds`, by the clock rather than by catching the right second.
    private func due(_ chore: String, every seconds: Double) -> Bool {
        let now = CACurrentMediaTime()
        guard now >= nextDue[chore] ?? 0 else { return false }
        nextDue[chore] = now + seconds
        return true
    }

    private func saveBonsai() {
        guard !showcase.running else { return }   // the show plays with a garden of its own
        if let d = world.bonsaiBook.encoded() { UserDefaults.standard.set(d, forKey: bonsaiKey) }
        bonsaiDirty = false
    }

    private func saveGrove() {
        guard !showcase.running else { return }
        if let d = world.grove.encoded() { UserDefaults.standard.set(d, forKey: groveKey) }
    }

    private func housekeeping(elapsed: Double) {
        updatePresence()
        if world.userActive { postMorningCard() }
        _ = claudeBoard.prune(now: Date().timeIntervalSince1970)
        // The iPhone widget posts only when the scene changed or the heartbeat is due.
        offerWidgets()
        // Where each one spends its time (for its favourite spot); out of full screen only, so it's their own choice.
        if !world.compact && !presence.isHidden {
            for c in world.creatures { if let p = world.placeName(of: c) { bonds.addSpot(c.species.id, p, seconds: min(elapsed, 2)) } }
        }
        if due("pace", every: 10) { readYourPace() }
        // Claude Code used on this Mac in the last day? If not, the Gremlets keep their own busy day.
        world.claudeAround = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "claude.lastSeen") < 18 * 3600
        dock.tick(now: CACurrentMediaTime(), fullScreen: world.compact)
        // Lunchtime picnic (once a day, around noon) and a blanket late at night (once a night), while you're here.
        if world.userActive && !world.compact && !presence.isHidden && due("treats", every: 15) {
            let hour = Calendar.current.component(.hour, from: Date()), day = BondStore.dayKey()
            if hour == 12, UserDefaults.standard.string(forKey: "garden.lastPicnic") != day, world.startPicnic() {
                UserDefaults.standard.set(day, forKey: "garden.lastPicnic")
            }
            if hour >= 0 && hour < 4, UserDefaults.standard.string(forKey: "garden.lastBlanket") != day,
               world.bringBlanket(towardX: Double(NSEvent.mouseLocation.x)) {
                UserDefaults.standard.set(day, forKey: "garden.lastBlanket")
            }
        }
        // Anniversaries: a flower crown all day, and a line in the scrapbook.
        if due("anniversaries", every: 20) {
            let crowned = Set(world.creatures.filter { bonds.isAnniversary($0.species.id) }.map(\.id))
            world.birthdayIDs = crowned
            for c in world.creatures where crowned.contains(c.id) && !world.crowned.contains(c.id) {
                let line = "\(c.species.name): \(bonds.daysTogether(c.species.id)) days together"
                if !(dayLog[Date()].anniversaries ?? []).contains(line) {
                    dayLog.add { $0.anniversaries = ($0.anniversaries ?? []) + [line] }
                    overlay.showBubble("It's our \(bonds.daysTogether(c.species.id))th day together! 🌸", on: c.id, seconds: 6)
                }
            }
            world.crowned = crowned
        }
        world.eventsAllowed = epicEvents && !Motion.reduced && !paused && !presence.isHidden && !focus.isFocusing
        if bonsaiDirty { saveBonsai() }
        world.checkLanternFestival(hour: Calendar.current.component(.hour, from: Date()))
        // Unless you've chosen a side, the nursery hangs on whichever screen edge has fewer desktop icons.
        if (UserDefaults.standard.object(forKey: "nursery.side") as? Double ?? 0) == 0, icons.enabled, let main = NSScreen.screens.first {
            let f = main.frame
            let left = icons.visible.filter { $0.rect.midX < f.minX + 190 }.count, right = icons.visible.filter { $0.rect.midX > f.maxX - 190 }.count
            let side: Double = left < right ? -1 : 1
            if side != world.nurserySide { world.nurserySide = side }
        }
        if due("wish", every: 60) { world.checkWishwillow(day: Int(Date().timeIntervalSinceReferenceDate / 86400)) }
        // Clear nights bring the odd meteor shower (about one every couple of hours of evening work).
        if world.isNight && world.userActive && world.spectacle == nil && Double.random(in: 0..<1) < elapsed / (100 * 60) {
            world.requestEvent(.meteors)
        }
        focus.update()
        careTick(elapsed)
        buddy.tick()
        seeGuestsOff()
        dailyMoments()
        if icons.enabled, world.userActive, due("icons", every: 45) { icons.refresh() }
        // Seasons and night-time for the garden; now and then a shooting star at night grants a wish.
        let cal = Calendar.current, nowDate = Date()
        // Previews (gremlet season winter / gremlet night on) hold for ten minutes.
        world.month = 7   // always summer (Braydon, Dec 15: one season, no seasons)
        if let (n, until) = nightOverride, Date() < until { world.isNight = n } else { nightOverride = nil; world.isNight = PropArt.isEvening }
        if world.isNight && world.userActive && !presence.isHidden && Double.random(in: 0..<1) < elapsed / (40 * 60) {
            wishOnAStar()
        }
        // The menu bar says what the Claude sessions need, when the focus timer isn't using it.
        let jobs = world.creatures.compactMap { $0.job }.filter { $0.kind == .claude && $0.phase != .leaving }
        let needs = jobs.filter(\.needsYou).count
        // Kept short: a crowded menu bar (a notch, a recording indicator) hides the widest item first. One session is
        // told by the tree icon alone; words only when Claude needs you or several sessions run.
        let claudeLabel: String? = jobs.count > 1 ? (needs > 0 ? "\(needs) need\(needs == 1 ? "s" : "") you" : "\(jobs.count) growing") : nil
        let title = focus.label ?? claudeLabel
        // The logo shows how Claude's doing at a glance.
        // (Swapped at most every couple of seconds: the status bar re-lays out on every image change, and a burst of
        // edits during a recording once made the item disappear until the next title change.)
        let tickNow = CACurrentMediaTime()
        if tickNow - lastIconSwap > 2.5 {
            // The logo: a third leaf on its sprout while Claude works, a lantern while Claude waits for you.
            let working = jobs.contains { $0.phase == .working && world.time - $0.lastToolTime < 90 }
            let wantIcon = MenuLogo.image(needs > 0 ? .waiting : working ? .working : .idle)
            if statusItem.button?.image !== wantIcon { statusItem.button?.image = wantIcon; lastIconSwap = tickNow }
        }
        if title != lastTitle {
            statusItem.button?.title = title.map { " " + $0 } ?? ""
            statusItem.button?.imagePosition = .imageLeading
            if (title == nil) != (lastTitle == nil) { rebuildMenu() }
            lastTitle = title
        }
        if !paused && !presence.isHidden && !presence.isAway {
            for id in Set(world.creatures.map(\.species.id)) { bonds.addTime(id, seconds: elapsed) }
        }
        if remindersOn && !focus.isFocusing && Date().timeIntervalSince(lastReminder) > 45 * 60 {
            world.receive(nextReminderIsWater ? .water : .stretch)
            nextReminderIsWater.toggle()
            lastReminder = Date()
            schedule(rate: 60)
        }
        let hour = Calendar.current.component(.hour, from: Date())
        world.sleepyFactor = (hour >= 23 || hour < 5) ? 3 : 1     // gentle "time to log off" hint
        if due("save", every: 60) {
            for id in Set(world.creatures.map(\.species.id)) { bonds.markSeenToday(id) }
            saveAll()
        }
    }

    @objc private func startFocus(_ sender: NSMenuItem) {
        focus.startFocus(minutes: Double(sender.representedObject as? Int ?? 25))
    }

    @objc private func stopFocus() {
        plantFinished(garden.finish(minFocusSeconds: 300))
        focus.stop()
        world.focusMode = false
        world.receive(.wake)
        rebuildMenu()
    }


    private var typing = TypingWatch(), pretendTypingUntil = 0.0, lastButton = 0.0
    /// The app in front, kept up to date by the system telling us (asking for it every frame isn't free).
    private lazy var frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    /// Typing in an AI's window: the Gremlets keep clear of the text until you send it (see `TypingWatch`).
    /// (Only how many keys were pressed, from the system's own counter: never which ones, and no permission needed.)
    private func updateTypingWindow(_ now: Double) {
        if now < pretendTypingUntil { return }
        if world.typingSent { world.typingSent = false; typing.sent(now) }
        let pid = frontPID
        let front = world.windowOrder.first { WindowTracker.owners[$0]?.pid == pid }
            .flatMap { id in world.windows[id].flatMap { TextBoxFinder.usual(WindowTracker.owners[id]?.name ?? "", $0) } != nil ? id : nil }
        typing.update(now, count: CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown), front: front)
        world.typingWindow = typing.window; world.typingStage = typing.stage; world.typedKeys = typing.keys
    }

    /// Typing fast for a while: the Gremlets hush and tiptoe. A pause after a long stretch: they stretch and play.
    /// (Only when the last key was pressed, from the system's idle counter: no key logging, no permission.)
    private func updateTyping() {
        let now = CACurrentMediaTime()
        guard now - lastTypingCheck >= 0.08 else { return }
        lastTypingCheck = now
        updateTypingWindow(now)
        let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        if sinceKey < 1.2 {
            if typingSince == nil { typingSince = now }
        } else if sinceKey > 4, let start = typingSince {
            let streak = now - sinceKey - start
            typingSince = nil
            if world.hushed {
                world.hushed = false
                if streak > 30 && !world.compact { world.stretchBreak() }
            }
        }
        world.youAreTyping = typingSince != nil
        if let start = typingSince, now - start > 12, !world.hushed { world.hushed = true }
    }

    /// Double-click a Gremlet: it turns and waves, and a little card says who it is, how long you've been together and
    /// where it likes to be.
    /// Right-click a Gremlet: what it could do for you right now.
    /// A teammate waiting for you: what it wants, and your answer, right on its Gremlet.
    private func answerItems(_ m: Teammate) -> [NSMenuItem] {
        guard let a = agents.model.team.status[m.id]?.asks.first else { return [] }
        func item(_ t: String, _ run: (() -> Void)?) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: run == nil ? nil : #selector(runItem(_:)), keyEquivalent: ""); i.target = self; i.isEnabled = run != nil; i.representedObject = run; return i
        }
        let team = agents.model.team
        var out = [NSMenuItem.separator(), item("\(m.name): \(a.questions.first?.text ?? a.title)", nil)]
        // More than a line or two is for the window, where you can read all of it.
        if a.questions.count == 1, !a.questions[0].many {
            out += a.questions[0].options.map { o in item(o) { team.choose(m.id, a, [a.questions[0].text: o]) } }
        } else if a.questions.isEmpty, a.tool != "ExitPlanMode", let d = a.detail ?? Optional(a.title), d.count <= 140, !d.contains("\n") {
            if a.detail != nil { out.append(item(d, nil)) }
            out += [item("Allow Once") { team.allow(m.id, a) }, item("No") { team.deny(m.id, a) }]
        }
        return out + [.separator()]
    }
    @objc private func runItem(_ i: NSMenuItem) { (i.representedObject as? () -> Void)?() }

    private func showAskMenu(_ id: Int) {
        guard let c = world.creatures.first(where: { $0.id == id }) else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let mood = c.isAsleep || c.homeUntil != nil ? "fast asleep" : c.energy > 0.65 ? "full of beans" : c.energy > 0.3 ? "content" : "a bit sleepy"
        let head = NSMenuItem(title: "\(c.species.name) · \(mood)", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        if let j = c.job, j.kind == .claude {
            let busy = NSMenuItem(title: "Busy on your session\(j.label.map { ": \($0)" } ?? "")", action: nil, keyEquivalent: "")
            busy.isEnabled = false
            menu.addItem(busy)
            let key = buddy.sessionKey(ofCreature: id)
            if let m = key.flatMap(agents.model.team.mate(conversation:)) { answerItems(m).forEach(menu.addItem) }
            if let chat = key.flatMap({ key in agents.model.chats.first { $0.conversation == key } }) {
                let go = NSMenuItem(title: "Show its agent", action: #selector(openAgent(_:)), keyEquivalent: "")
                go.target = self; go.representedObject = chat.id
                menu.addItem(go)
            }
        }
        let ideas = world.ideas(for: c)
        if !ideas.isEmpty {
            menu.addItem(.separator())
            for idea in ideas {
                let item = NSMenuItem(title: idea.title, action: #selector(askPicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [id, idea.rawValue] as [Any]
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let hello = NSMenuItem(title: "Say hello", action: #selector(askPicked(_:)), keyEquivalent: "")
        hello.target = self
        hello.representedObject = [id, "hello"] as [Any]
        menu.addItem(hello)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func askPicked(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any], let id = pair.first as? Int, let raw = pair.last as? String,
              let c = world.creatures.first(where: { $0.id == id }) else { return }
        if raw == "hello" { sayHello(id); return }
        guard let idea = Idea(rawValue: raw) else { return }
        if world.ask(c, idea) {
            overlay.ecoFX.handle(world.drainEcoEvents())
            if idea == .snack { snackGiven(by: id) }
            if [.snack].contains(idea) == false, Int.random(in: 0..<2) == 0 {
                overlay.showBubble(["On it!", "Okay!", "Ooh, yes!", "Can do!"].randomElement()!, on: id, seconds: 1.4)
            }
        } else {
            overlay.showBubble(["Hmm, not right now.", "Can't from here!", "Maybe later?"].randomElement()!, on: id, seconds: 1.6)
        }
        schedule(rate: 60)
    }

    /// You clicked one: it answers, in its own words.
    private func answerClick(_ c: Creature, wasAsleep: Bool) {
        let n = voice.click(c.id, now: CACurrentMediaTime())
        let moment: Voice.Moment, sp = c.species
        var note: String?
        if wasAsleep { moment = .woken }
        else if n >= 3 { moment = .pestered(n) }
        else if let j = c.job, j.kind == .claude {
            let ai = buddy.ai(for: c.id)
            note = [PropArt.status(j), PropArt.numbers(j)].compactMap { $0 }.joined(separator: " · ")
            moment = j.needsYou ? .needsYou(ai: ai) : j.phase == .finished || j.phase == .leaving ? .done
                : j.weather == .rain || j.weather == .storm ? .failed : .working(j.lastTool, ai: ai)
        } else { moment = .idle(hour: Calendar.current.component(.hour, from: Date()), days: bonds.daysTogether(sp.id)) }
        overlay.showBubble(voice.line(sp.id, moment), on: c.id, seconds: 4, name: sp.name, note: note)
        // It hops first, then turns to you and says it.
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasAsleep ? 1.2 : 0.55)) { [weak self] in self?.world.talk(c, seconds: 1.9) }
        schedule(rate: 60)
    }

    private func sayHello(_ id: Int) {
        guard let c = world.creatures.first(where: { $0.id == id }) else { return }
        world.sayHello(c)
        let key = c.species.id, days = bonds.daysTogether(key)
        let spot = bonds.favouriteSpot(key).map { " · likes \($0)" } ?? ""
        // (Two clicks: it introduces itself properly, with what you've been through together in small print.)
        overlay.showBubble("I'm \(c.species.name). " + voice.line(key, .idle(hour: 12, days: 0), roll: 1), on: id, seconds: 6,
                           name: c.species.name, note: (days <= 1 ? "met today" : "\(days) days together") + spot)
        world.talk(c, seconds: 2.2)
        schedule(rate: 60)
    }

    /// Good morning the first time you're around each day; a recap of the day in the evening.
    // MARK: Focus Garden, daily care, real life

    /// A finished focus session's plant goes into the garden, with a little cheer.
    private func plantFinished(_ p: FocusPlant?) {
        guard let p else { return }
        let name = FocusGardenModel.plantNames[p.kind]
        let words = p.stage >= 4 ? "Your \(name) bloomed! 🌼" : p.stage >= 2 ? "Your \(name) is growing! 🌿" : "A little \(name) sprout. Every session counts 🌱"
        if let id = world.say() { overlay.showBubble(words, on: id, seconds: 4) }
        overlay.gardenFX.burst([Effects.petal, Effects.sparkle, Effects.leaf])
    }

    /// A berry was given (right-click → Give a berry, or the menu): today's care, and the streak.
    private func snackGiven(by id: Int) {
        let first = !garden.care.fedToday(FocusGardenModel.today)
        let milestone = garden.fed()
        world.machineSignal(.fed)
        if let m = milestone {
            overlay.showBubble("\(m)-day snack streak! You're the best 💚", on: id, seconds: 4)
            if let c = world.creatures.first(where: { $0.id == id }), let (si, pt) = overlay.localPoint(c, dy: 20) {
                overlay.burst([Effects.heart, Effects.star, Effects.sparkle], si: si, at: pt, count: 12, dx: -40...40, dy: 10...70, duration: 1.4)
            }
            world.receive(.dance)
        } else if first {
            overlay.showBubble(["Yum, thank you! 🍓", "Berries! 🍓", "So sweet, thank you! 🍓"].randomElement()!, on: id, seconds: 2.6)
        }
        rebuildMenu()
    }

    /// About once a second: the focus run, and every so often the care nudges, music, meetings and bedtime.
    private func careTick(_ dt: Double) {
        let t = CACurrentMediaTime()
        if focus.isFocusing, garden.run != nil {
            let f = RealLife.frontmost()
            let me = f.bundleID == Bundle.main.bundleIdentifier
            let distracted = !me && !presence.isAway && Distraction.isDistracting(bundleID: f.bundleID, title: f.title)
            switch garden.advance(min(dt, 5), distracted: distracted) {
            case 1:
                world.machineSignal(.distracted)
                if !world.creatures.contains(where: { $0.sign == .waiting }), let id = world.say() {
                    overlay.showBubble("Your seedling is waiting for you 🌱", on: id, seconds: 3)
                }
            case -1: world.machineSignal(.focusBack)
            default: break
            }
        }
        let quiet = paused || presence.isHidden || presence.isAway || focus.isFocusing || inCall
        // Music: a little dance every couple of minutes while a music app is playing.
        if t - lastMusicCheck >= 6 {
            lastMusicCheck = t
            if !quiet, RealLife.musicPlaying() { world.machineSignal(.music) }
        }
        // A calendar event in five minutes (opt-in).
        if t - lastMeetingCheck >= 30 {
            lastMeetingCheck = t
            if !presence.isHidden, let title = meetings.upcoming() {
                overlay.meetingTitle = title
                world.machineSignal(.meetingSoon)
            }
        }
        guard t - lastCareCheck >= 60 else { return }
        lastCareCheck = t
        let hour = FocusGardenModel.hour, active = world.userActive && idleSeconds < 120
        // Hungry: not fed by the afternoon. At most every couple of hours, and only while you're around.
        if !quiet, active, garden.hungry, t - lastHungryNudge > 2 * 3600 {
            lastHungryNudge = t
            world.machineSignal(.hungry)
        }
        // Still up after midnight: a gentle moon sign, at most every 45 minutes.
        if !quiet, active, hour < 4, t - lastBedtimeNudge > 45 * 60 {
            lastBedtimeNudge = t
            world.machineSignal(.lateNight)
        }
    }

    @objc private func giveSnackFromMenu() {
        guard let c = world.creatures.first(where: { world.ideas(for: $0).contains(.snack) }) else {
            if let id = world.say() { overlay.showBubble("Wake us up first! 😴", on: id, seconds: 2) }
            return
        }
        if world.ask(c, .snack) { overlay.ecoFX.handle(world.drainEcoEvents()); snackGiven(by: c.id) }
    }

    @objc private func waterGarden() {
        garden.water()
        overlay.gardenFX.burst([Effects.rain, Effects.sparkle, Effects.bubble])
        if let id = world.say() { overlay.showBubble(["Ahh, the plants love that 💧", "Fresh water! 🌿", "The garden says thank you 💧"].randomElement()!, on: id, seconds: 2.6) }
        rebuildMenu()
    }

    @objc private func toggleMeetings() {
        meetings.enabled.toggle()
        rebuildMenu()
    }

    private func dailyMoments() {
        guard world.userActive, !presence.isHidden, let c = world.creatures.filter({ $0.isGrounded && $0.job == nil }).randomElement(),
              species[c.species.id] != nil else { return }
        let today = BondStore.dayKey()
        let hour = Calendar.current.component(.hour, from: Date())
        var kind: String?
        if lastMorning != today && hour >= 5 && hour < 12 { kind = "morning"; lastMorning = today; UserDefaults.standard.set(today, forKey: "companion.lastMorning") }
        else if lastEvening != today && hour >= 18 { kind = "evening"; lastEvening = today; UserDefaults.standard.set(today, forKey: "companion.lastEvening") }
        guard let kind else { return }
        let id = c.id
        let line: String = {
            guard kind == "evening" else { return ["Good morning! The garden missed you.", "Morning! Ready when you are. ☀️"].randomElement()! }
            var bits: [String] = []
            if focusLog.todayMinutes >= 1 { bits.append("\(Int(focusLog.todayMinutes.rounded())) min focused") }
            if overlay.seedBook.today > 0 { bits.append("\(overlay.seedBook.today) plants grown") }
            return bits.isEmpty ? "Long day? Remember to rest. We'll be here tomorrow. 🌙" : "Today: " + bits.joined(separator: ", ") + ". Nice work! Time to rest? 🌙"
        }()
        let show: () -> Void = { [weak self] in
            self?.world.receive(.wave)
            self?.overlay.showBubble(line, on: id, seconds: 8)
            // In the morning, what yesterday added up to.
            if kind == "morning", let y = self?.dayLog.yesterdayLine {
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) { self?.overlay.showBubble(y, on: id, seconds: 10) }
            }
        }
        show()
    }

    /// gremlets://say?text=…, gremlets://focus?minutes=50, gremlets://hobby, gremlets://journal,
    /// gremlets://wrapped, gremlets://wish, gremlets://dance … (for Shortcuts, Raycast, Alfred, scripts).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "gremlets" {
            let action = (url.host ?? "") + url.path
            var q: [String: String] = [:]
            for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { q[item.name] = item.value.map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0 } }
            switch action {
            case "wrapped": saveWrapped()
            case "demo": playDemo()
            default: _ = handleControl(method: "POST", path: "/" + action, query: q)
            }
        }
    }

    /// A shooting star: the next seed planted will be something special.
    private func wishOnAStar() {
        overlay.shootingStar()
        world.makeWish()
        if let c = world.creatures.filter({ $0.isGrounded }).randomElement() {
            overlay.showBubble("A shooting star! Make a wish ✨", on: c.id, seconds: 4)
        }
        schedule(rate: 60)
        rebuildMenu()
    }


    /// Opens the postcard a traveller brought home: a little pixel card of where it went, and takes in the mail.
    @objc private func openPostcard() {
        guard let card = world.postcard else { return }
        let W = 420.0, H = 260.0
        let img = NSImage(size: NSSize(width: W, height: H))
        img.lockFocus()
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.interpolationQuality = .none
        // A sky, a meadow, the traveller, and the hanging house in the corner.
        NSGradient(colors: [NSColor(red: 0.55, green: 0.78, blue: 0.98, alpha: 1), NSColor(red: 0.97, green: 0.92, blue: 0.82, alpha: 1)])?.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)
        NSColor(red: 0.42, green: 0.70, blue: 0.32, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: 54).fill()
        let house = NotchArt.house(lit: true, month: world.month, stage: world.houseStage)
        ctx.draw(house, in: CGRect(x: W - 130, y: H - 30 - Double(house.height) * 4, width: Double(house.width) * 4, height: Double(house.height) * 4))
        if let sp = species[card.species], let frame = sp.frames.first {
            let s = 4.0
            ctx.draw(frame, in: CGRect(x: 60, y: 50, width: Double(frame.width) * s, height: Double(frame.height) * s))
        }
        let name = species[card.species]?.info.name ?? "A Gremlet"
        NSAttributedString(string: "Greetings from \(card.from)!", attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .heavy), .foregroundColor: NSColor(red: 0.15, green: 0.17, blue: 0.27, alpha: 1)]).draw(at: NSPoint(x: 24, y: H - 46))
        NSAttributedString(string: "Love, \(name)", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor(red: 0.15, green: 0.17, blue: 0.27, alpha: 0.8)]).draw(at: NSPoint(x: 26, y: H - 72))
        NSColor(white: 1, alpha: 0.9).setStroke(); let b = NSBezierPath(rect: NSRect(x: 6, y: 6, width: W - 12, height: H - 12)); b.lineWidth = 4; b.stroke()
        img.unlockFocus()
        let a = NSAlert()
        a.messageText = "A postcard from \(card.from)"
        a.informativeText = "\(name) brought it home and left it in the mailbox."
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: W, height: H)); view.image = img
        a.accessoryView = view
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
        world.postcard = nil
        world.mailWaiting = false
        rebuildMenu()
    }

    // MARK: Homes, weather, sessions

    /// Full screen: the house hangs in the top-right corner, below the notch band.
    static func cornerHome() -> NotchHome? {
        guard let s = NSScreen.screens.first else { return nil }
        let top: Double
        if #available(macOS 12, *) { top = Double(s.safeAreaInsets.top) } else { top = 0 }
        return NotchHome(minX: s.frame.maxX - 206, maxX: s.frame.maxX - 12, menuBottom: s.frame.maxY - top)
    }

    /// The built-in screen's notch (MacBooks from 2021 on): its left and right edges and the bottom of the menu bar.
    static func notchHome() -> NotchHome? {
        guard let s = NSScreen.screens.first else { return nil }
        if #available(macOS 12, *), s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            let lo = s.frame.minX + l.maxX, hi = s.frame.minX + r.minX
            if hi - lo > 60, hi - lo < 400 { return NotchHome(minX: lo, maxX: hi, menuBottom: s.visibleFrame.maxY) }
        }
        // No notch: the house hangs from the middle of the menu bar instead.
        return NotchHome(minX: s.frame.midX - 95, maxX: s.frame.midX + 95, menuBottom: s.visibleFrame.maxY)
    }



    /// Clicking a Claude session's Gremlet brings its window to the front (Terminal: that exact window).
    private func focusSession(of c: Creature) {
        guard let wid = c.job?.windowID,
              CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(wid)) != nil else { return }
        overlay.showBubble("This way! →", on: c.id, seconds: 1.5)
        raise(window: wid)
    }

    private func raise(window wid: Int) {
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(wid)) as? [[String: Any]])?.first,
              let pid = info[kCGWindowOwnerPID as String] as? Int32, let app = NSRunningApplication(processIdentifier: pid) else { return }
        if app.localizedName == "Terminal" {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "tell application \"Terminal\"", "-e", "set index of window id \(wid) to 1", "-e", "activate", "-e", "end tell"]
            p.standardError = FileHandle.nullDevice
            try? p.run()
        } else {
            app.activate()
        }
    }


    // MARK: Workshop

    @objc func openHome() { homeWindow.show() }
    @objc func openSettings() { homeWindow.show(settings: true) }

    /// Right click on a hanging house: the four things you'd want in a hurry.
    private func houseMenu(at p: CGPoint) {
        let m = NSMenu(), parts = menuParts()
        for (t, sel) in [("Agents", #selector(openAgents)), ("Open Gremlets", #selector(openHome)), ("Settings", #selector(openSettings))] {
            let it = NSMenuItem(title: t, action: sel, keyEquivalent: ""); it.target = self; m.addItem(it)
        }
        m.addItem(.separator())
        for it in [parts.pause, parts.hide].compactMap({ $0 }) { m.addItem(it) }
        m.addItem(.separator())
        parts.quit.map { m.addItem($0) }
        m.popUp(positioning: nil, at: p, in: nil)
    }

    /// What you're up to on the Mac (the app in front, music or video playing, away from the keys): the Gremlets
    /// match your pace, and now and then one says something cute about it. Quiet during calls and the focus timer.
    private var chatter = Chatter()
    static let musicApps = ["com.apple.Music", "com.spotify.client", "com.tidal.desktop", "com.deezer.deezer-desktop", "com.apple.podcasts"]
    /// Gremlets Version Two: only in Braydon's own build, for testing (they come with the vinyl toys).
#if PUBLIC_BUILD
    private static let versionTwoFamily: [(String, String)] = []
#else
    private static let versionTwoFamily: [(String, String)] = [("versiontwo", "Gremlets Version Two (testing)")]
#endif
    private var yourActivity: MacActivity?
    private var busySeconds = 0.0

    /// "You're coding · they're hard at work in the garden"
    /// The one line that says what they're doing just now, in the menu and on Home.
    private var buddyLine: String {
        if paused { return "They're off just now" }
        switch presence.hidden {
        case .call?: return "They're out of sight while you're on a call"
        case .manual?: return "They're out of sight until you bring them back"
        case nil: if presence.isAway { return "You're away · they're napping until you're back" }
        }
        let you: String
        switch yourActivity {
        case .claude: you = "You're working with Claude"
        case .coding: you = "You're coding"
        case .design: you = "You're designing"
        case .writing: you = "You're writing"
        case .email: you = "You're on email"
        case .numbers: you = "You're in a spreadsheet"
        case .music: you = "You're listening to music"
        case .video: you = "You're watching something"
        case .browsing: you = "You're browsing"
        case .chatting: you = "You're chatting"
        case .gaming: you = "You're gaming"
        case .idle: you = "You're away"
        case nil: you = "Hanging out"
        }
        let them: String
        switch world.pace {
        case .busy: them = "they're hard at work in the garden"
        case .music: them = "they're gardening to the beat"
        case .watching: them = "they're tending the plants quietly"
        case .play: them = "they're gardening and playing"
        case .away: them = "they're keeping the garden going"
        case nil: them = "they're tending the garden"
        }
        return you + " · " + them
    }

    private func readYourPace() {
        let ws = NSWorkspace.shared
        let front = ws.frontmostApplication
        let mine = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let music = ws.runningApplications.contains { a in Self.musicApps.contains(a.bundleIdentifier ?? "") && SystemSignals.isPlayingAudio(pid: a.processIdentifier) }
        let frontAudio = front.map { SystemSignals.isPlayingAudio(pid: $0.processIdentifier) } ?? false
        let idle = SystemSignals.idleSeconds()
        let activity = MacActivity.classify(front: mine ? nil : front?.bundleIdentifier, frontPlayingAudio: frontAudio, musicPlaying: music, idleSeconds: idle)
        let pace: World.Pace?
        switch activity {
        case .claude, .coding, .design, .writing, .email, .numbers: pace = .busy
        case .music: pace = .music
        case .video: pace = .watching
        case .browsing, .chatting, .gaming: pace = .play
        case .idle: pace = .away
        case nil: pace = idle > 300 ? .away : nil
        }
        world.pace = pace
        world.youAreWorking = pace == .busy
        yourActivity = activity
        // Every 15 minutes of you being busy feeds the Grove (it used to come from the Workshop's count).
        if pace == .busy { busySeconds += 10; if busySeconds >= 900 { busySeconds = 0; world.feedGrove(); saveGrove() } }
        let onCall = SystemSignals.cameraInUse() || SystemSignals.microphoneInUse()
        guard UserDefaults.standard.object(forKey: "chatter.on") as? Bool ?? true, !onCall, !paused, !presence.isHidden, !focus.isFocusing, !world.compact,
              let line = chatter.update(activity, now: CACurrentMediaTime()), let id = world.say() else { return }
        overlay.showBubble(line, on: id, seconds: 5)
    }
    // MARK: Overgrowth

    private let mossKey = "moss.v1"
    private var lastMossSave: CFTimeInterval = 0
    func saveMoss() {
        guard !showcase.running else { return }   // (moss grows at top speed in the show, and none of it is yours)
        UserDefaults.standard.set(world.mossMinutes, forKey: mossKey)
        UserDefaults.standard.set(world.mossCare, forKey: "moss.care")
        UserDefaults.standard.set(world.houseDaisies, forKey: "house.daisies")
        UserDefaults.standard.set(world.pantry, forKey: "house.pantry")
        UserDefaults.standard.set(world.homeCare, forKey: "house.care")
        UserDefaults.standard.set(world.rainBarrel, forKey: "house.barrel")
        UserDefaults.standard.set(world.patchSaved, forKey: "house.patch")
        UserDefaults.standard.set(world.seedTinSaved, forKey: "house.seeds")
        UserDefaults.standard.set(world.porchLeaves, forKey: "house.leaves")
        UserDefaults.standard.set(world.roofSnow, forKey: "house.snow")
        UserDefaults.standard.set(world.fireflyJar, forKey: "house.jar")
        if let d = try? JSONEncoder().encode(world.mailbox) { UserDefaults.standard.set(d, forKey: "house.mail") }
        if let d = try? JSONEncoder().encode(world.winFlags) { UserDefaults.standard.set(d, forKey: "winFlags.v1") }
        UserDefaults.standard.set(world.houseDaisiesDay, forKey: "house.daisiesDay")
    }

    // MARK: Watching the Mac

    /// Cheap checks each tick: the screenshot tool appearing (pose!), and every half minute the battery.
    private func watchTheMac() {
        let shot = WindowTracker.screenshotToolVisible
        if shot && !screenshotWasVisible { world.machineSignal(.screenshot); schedule(rate: 60) }
        screenshotWasVisible = shot
        let now = CACurrentMediaTime()
        guard now - lastBatteryCheck > 30 else { return }
        lastBatteryCheck = now
        guard let b = SystemSignals.battery() else { return }
        if !b.charging && b.percent <= 15 && !batteryLowShown {
            batteryLowShown = true
            world.machineSignal(.batteryLow(percent: b.percent))
        } else if b.charging && batteryLowShown {
            batteryLowShown = false
            world.machineSignal(.pluggedIn)
        } else if b.percent > 20 {
            batteryLowShown = false
        }
    }

    private func groveMenuItem() -> NSMenuItem {
        let g = world.grove
        let item = NSMenuItem(title: "Corner Plants · \(g.plants.count) plant\(g.plants.count == 1 ? "" : "s")", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        func info(_ t: String, tip: String? = nil) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; i.toolTip = tip; sub.addItem(i) }
        info("Every 15 minutes of your work, and every AI task, counts as a task and grows every plant here.")
        let houses = g.village.filter { !$0.biome.hasPrefix("item:") && $0.biome != "mine" }.count
        info("Today: \(world.tasksToday) task\(world.tasksToday == 1 ? "" : "s") · village: \(houses) building\(houses == 1 ? "" : "s")")
        sub.addItem(.separator())
        for p in g.plants {
            let bar = String(repeating: "■", count: Int((p.levelProgress * 6).rounded())) + String(repeating: "□", count: 6 - Int((p.levelProgress * 6).rounded()))
            info("\(p.kind.name)  Lv \(p.level)  \(p.level < 5 ? bar : "MAX")", tip: p.kind.power.prefix(1).uppercased() + p.kind.power.dropFirst())
        }
        if let next = g.nextUnlock {
            info("Next plant in \(next - g.tasks) more task\(next - g.tasks == 1 ? "" : "s")")
        }
        sub.addItem(.separator())
        func action(_ t: String, _ sel: Selector, tag: Int = 0, tip: String? = nil) {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: ""); i.target = self; i.tag = tag; i.toolTip = tip; sub.addItem(i)
        }
        action("Start a Meteor Shower", #selector(summonEvent(_:)), tag: 1, tip: "Shooting stars drop star shards. Every shard the Gremlets catch grows the grove.")
        action("Bloom Festival", #selector(summonEvent(_:)), tag: 2)
        action("Lantern Festival", #selector(summonEvent(_:)), tag: 3, tip: "Paper lanterns rise from the village, one for each Claude task you finished today. Happens on its own on evenings after 8+ tasks.")
#if !PUBLIC_BUILD
        action("Call the Sky Ferry", #selector(callFerry), tip: "A little flying boat docks beside a high window; Gremlets hop aboard and ride to another one.")
#endif
        action("Play a Claude Session Demo", #selector(playDemo), tip: "A scripted 40-second Claude session on your front window: the tree takes root, edits build, helpers arrive, a storm then a rainbow, the house moves to the village. Nothing is kept. 'gremlet demo' records it too.")
        action("Save This Month, Wrapped", #selector(saveWrapped), tip: "Your month as one poster: hours of your own work, the days you showed up, the dreams you built together, a calendar shaded by each day. Saved to Pictures › Gremlets and copied.")
        action("Call the Merchant", #selector(callMerchant), tip: "A traveling merchant trades your gems for things for the village: lamp posts, a well, a hot spring, a windmill, a flower arch.")
        let next = VillageItem.allCases.first { !world.owns($0) }
        if let n = next {
            let cost = n.cost.map { "\($0.value) \($0.key.rawValue)" }.joined(separator: ", ")
            info("Next for the village: \(n.name) (\(cost))\(world.canAfford(n) ? " ✓ ready" : "")")
        }
        let gems = GemKind.allCases.compactMap { k -> String? in let n = g.gems[k.rawValue] ?? 0; return n > 0 ? "\(k.name) \(n)" : nil }
        sub.addItem(.separator())
        info(gems.isEmpty ? "Mine: no gems yet (\(g.digCharges) dig\(g.digCharges == 1 ? "" : "s") earned)" : "Gems: " + gems.joined(separator: ", "),
             tip: "Every Claude task, and every 15 minutes of your own work, earns a dig. Gremlets go into the mine (it opens once the grove has 3 plots) and come back with gems.")
        let epic = NSMenuItem(title: "Surprise Events", action: #selector(toggleEpic), keyEquivalent: "")
        epic.target = self
        epic.state = epicEvents ? .on : .off
        epic.toolTip = "Quiet little moments: a meteor shower on some nights, a festival when a plant maxes out. Never during focus sessions or calls."
        sub.addItem(epic)
        item.submenu = sub
        return item
    }

    /// Every project's bonsai: species, sessions, edits, flowers, fruit; and which side the nursery hangs on.
    private func bonsaiMenuItem() -> NSMenuItem {
        let trees = world.bonsaiBook.trees.sorted { $0.lastSeen > $1.lastSeen }
        let item = NSMenuItem(title: "Bonsai · \(trees.count) project\(trees.count == 1 ? "" : "s")", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        func info(_ t: String, tip: String? = nil) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; i.toolTip = tip; sub.addItem(i) }
        info("Each project you work on with Claude grows a tree on its terminal: a branch per session, a leaf per edit, a flower per finished task, fruit when tests pass.")
        if trees.isEmpty { info("No trees yet. Start a Claude Code session and one will take root.") }
        sub.addItem(.separator())
        for t in trees.prefix(12) {
            let live = world.bonsaiPlacements.contains { $0.project == t.project && $0.slot < 0 }
            var parts = ["\(t.project)  ·  \(t.species.name.lowercased())", "\(t.sessions) session\(t.sessions == 1 ? "" : "s")", "\(t.edits) edit\(t.edits == 1 ? "" : "s")"]
            if t.blooms > 0 { parts.append("\(t.blooms) ✿") }
            if t.fruit > 0 { parts.append("\(t.fruit) ●") }
            info((live ? "● " : "") + parts.joined(separator: "  ·  "), tip: live ? "Growing on its terminal right now" : "Resting in the nursery")
        }
        sub.addItem(.separator())
        let side = NSMenuItem(title: "Nursery on the Right Side", action: #selector(toggleNurserySide), keyEquivalent: "")
        side.target = self
        side.state = world.nurserySide > 0 ? .on : .off
        side.toolTip = "Trees rest on bracket shelves up the side of your main screen between sessions."
        sub.addItem(side)
        item.submenu = sub
        return item
    }

    // MARK: Claude talking to the Gremlets (scripts/gremlets-mcp.py)

    private func handleMCP(_ q: [String: String]) -> (Int, String) {
        func esc(_ s: String) -> String { String(String(data: (try? JSONSerialization.data(withJSONObject: [s])) ?? Data(), encoding: .utf8)?.dropFirst().dropLast() ?? "\"\"") }
        let project = Self.decoded(q["project"] ?? "")
        let worker = world.creatures.first { $0.job?.kind == .claude && $0.job?.label == project }
            ?? world.creatures.first { $0.job?.kind == .claude } ?? world.creatures.first
        let text = String(Self.decoded(q["text"] ?? q["message"] ?? q["reason"] ?? q["current"] ?? "").prefix(80))
        schedule(rate: 60)
        switch q["action"] ?? "" {
        case "pin":
            // Claude pins a page (an artifact it made, or one you pinned on claude.ai) to the phone's home screen.
            guard let p = desk.pins.pin(link: Self.decoded(q["url"] ?? ""), title: q["title"].map(Self.decoded)) else {
                return (400, #"{"ok":false,"error":"url must be an https link"}"#)
            }
            return (200, #"{"ok":true,"pinned":\#(esc(p.title))}"#)
        case "brief":
            // The morning briefing: one card on the phone (and an alert on its Lock Screen).
            let b = DeskBrief(at: Date().timeIntervalSince1970, headline: Self.decoded(q["headline"] ?? ""),
                              top: DeskBrief.items(q["top"].map(Self.decoded)), prep: DeskBrief.items(q["prep"].map(Self.decoded)),
                              skip: DeskBrief.items(q["skip"].map(Self.decoded)))
            guard !b.isEmpty else { return (400, #"{"ok":false,"error":"give a headline and at least one priority"}"#) }
            desk.postBrief(b)
            return (200, #"{"ok":true,"sent":\#(widget.isPaired ? "true" : "false")}"#)
        case "nudge":
            let now = Date().timeIntervalSince1970
            guard let n = DeskNudge.make(id: "n-" + String(UInt64(now * 1000), radix: 36), text: Self.decoded(q["text"] ?? ""),
                                         detail: q["detail"].map(Self.decoded), when: q["when"].map(Self.decoded),
                                         place: q["place"].map(Self.decoded), leaving: q["leaving"] == "True" || q["leaving"] == "true",
                                         now: now) else {
                return (400, #"{"ok":false,"error":"give text, and a place or a future time (2026-12-08T17:30, 17:30, tomorrow 9:00)"}"#)
            }
            desk.addNudge(n)
            return (200, #"{"ok":true,"reminder":\#(esc(n.line(now: now)))}"#)
        case "goals", "goal_log", "week":
            // Weekly goals and the weekly review never shipped on the phone (the draft is in archive/B-while-your-ai-works).
            return (501, #"{"ok":false,"error":"weekly goals and reviews aren't in this version of Gremlets yet"}"#)
        case "say":
            guard let w = worker, !text.isEmpty else { return (400, #"{"ok":false,"error":"nothing to say, or no Gremlets out"}"#) }
            overlay.showBubble(text, on: w.id, seconds: 6)
            return (200, #"{"ok":true,"gremlet":\#(esc(w.species.name))}"#)
        case "celebrate":
            world.celebrate(around: worker?.id)
            if let w = worker {
                overlay.sparkle(at: w.pos + Vec2(0, w.size.y))
                overlay.showBubble(text.isEmpty ? "🎉" : "🎉 " + text, on: w.id, seconds: 4)
            }
            return (200, #"{"ok":true}"#)
        case "plan":
            guard let w = worker, w.job?.kind == .claude, let total = q["total"].flatMap(Int.init), let done = q["done"].flatMap(Int.init) else {
                return (409, #"{"ok":false,"error":"no Claude session Gremlet for this project right now (the plan shows on its terminal)"}"#)
            }
            world.claudePlan(workerID: w.id, total: total, done: done)
            if !text.isEmpty { overlay.showBubble("Next: " + text, on: w.id, seconds: 4) }
            return (200, #"{"ok":true}"#)
        case "request_review":
            guard let w = worker else { return (409, #"{"ok":false,"error":"no Gremlets out"}"#) }
            world.requestReview(workerID: w.id)
            overlay.showBubble(text.isEmpty ? "Come take a look?" : text, on: w.id, seconds: 10)
            return (200, #"{"ok":true}"#)
        case "status":
            let list = world.creatures.map { c -> String in
                let doing: String = c.job?.kind == .claude ? "helping Claude on \(c.job?.label ?? "a project")"
                    : c.expedition != nil ? "on an expedition" : c.isSwinging ? "on the tree swing" : c.isPerched || c.job?.isTreetop == true ? "playing in a tree" : c.isClimbing ? "climbing a vine" : c.isAsleep ? "asleep" : "\(c.activity)"
                return #"{"name":\#(esc(c.species.name)),"doing":\#(esc(doing))}"#
            }.joined(separator: ",")
            return (200, #"{"ok":true,"gremlets":[\#(list)],"moss_minutes":\#(Int(world.mossMinutes))}"#)
        default:
            return (400, #"{"ok":false,"error":"unknown action"}"#)
        }
    }

    /// Query values arrive raw from the control server.
    static func decoded(_ raw: String) -> String {
        raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
    }

    /// The hanging home's happenings, for the day log (and so the morning postcard).
    private func recordHome(_ events: [HomeEvent]) {
        var harvests = 0, birds = 0, suppers = 0, lanterns = 0
        for e in events {
            switch e {
            case .harvested: harvests += 1
            case .birdLanded: birds += 1
            case .supper: suppers += 1
            case .lanternHung: lanterns += 1
            default: break
            }
        }
        guard harvests + birds + suppers + lanterns > 0 else { return }
        dayLog.add { d in
            d.harvests = (d.harvests ?? 0) + harvests; d.birds = (d.birds ?? 0) + birds
            d.suppers = (d.suppers ?? 0) + suppers; d.lanterns = (d.lanterns ?? 0) + lanterns
        }
    }

    /// Once a morning, the first time you're about: a postcard in the mailbox about yesterday.
    @discardableResult
    private func postMorningCard(force: Bool = false) -> Bool {
        let today = BondStore.dayKey()
        let hour = Calendar.current.component(.hour, from: Date())
        guard force || (hour >= 5 && UserDefaults.standard.string(forKey: "mail.morningDay") != today), world.mailboxSpot != nil else { return false }
        if !force { UserDefaults.standard.set(today, forKey: "mail.morningDay") }
        guard let text = dayLog.yesterdayCard else { return false }
        world.post(Postcard(project: "Yesterday", text: text, at: Date().timeIntervalSince1970))
        saveMoss()
        return true
    }

    /// A Claude session ended while you were away: it leaves a postcard in the mailbox.
    private func sessionEnded(_ r: SessionRecord, after: Bonsai?) {
        // You're away: it leaves a postcard in the mailbox (what got done), to read when you're back.
        if presence.isAway || idleSeconds > 120, r.toolCalls > 0, let card = r.postcard {
            world.post(card)
            saveMoss()
        }
        rebuildMenu()
    }

    @objc private func toggleSounds() { sounds.enabled.toggle(); if sounds.enabled { sounds.play(.bloom) }; rebuildMenu() }

    @objc private func toggleNurserySide() {
        world.nurserySide = -world.nurserySide
        UserDefaults.standard.set(world.nurserySide, forKey: "nursery.side")
        rebuildMenu()
    }

    @objc private func summonEvent(_ sender: NSMenuItem) {
        let k: SpectacleKind = [.meteors, .festival, .lanterns][max(0, min(2, sender.tag - 1))]
        world.startEvent(k)
        schedule(rate: 60)
    }

    @objc private func toggleEpic() { epicEvents.toggle(); rebuildMenu() }

    @objc private func callFerry() { world.callFerry(); schedule(rate: 60) }
    @objc private func callMerchant() { world.callMerchant(); schedule(rate: 60) }

    @objc private func playDemo() {
        if showcase.start() == nil { NSSound.beep() }
        schedule(rate: 60)
    }

    @objc private func saveWrapped() {
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        let m = WrappedPoster.gather(year: c.year ?? 2026, month: c.month ?? 1, world: world, log: dayLog, sessions: buddy.sessionLog.recent, stats: stats.days)
        guard let url = WrappedPoster.make(m, world: world) else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func allowTextBox() { controls.requestAccess() }

    @objc private func toggleDock() {
        if dock.enabled && !dock.trusted { controls.requestAccess(); return }
        dock.enabled.toggle()
        if dock.enabled && !dock.trusted { controls.requestAccess() }
        rebuildMenu()
    }

    @objc private func toggleControls() {
        controls.enabled.toggle()
        if controls.enabled && !controls.trusted { controls.requestAccess() }
        rebuildMenu()
    }

    @objc private func toggleIcons() {
        icons.enabled.toggle()
        if icons.enabled { icons.refresh() }
        rebuildMenu()
    }

    @objc private func toggleBuddy() {
        buddy.enabled.toggle()
        rebuildMenu()
    }

    @objc private func toggleReminders() {
        remindersOn.toggle()
        lastReminder = Date()
        rebuildMenu()
    }

    @objc private func copyCLISetup() {
        let repoScript = SpriteLibrary.builtInFolder?.deletingLastPathComponent().appendingPathComponent("scripts/gremlet").path
        let text = """
        # Gremlets terminal command. Paste into your shell config (~/.zshrc):
        gremlet() { curl -s -m 2 -X POST -H 'X-Gremlets: 1' "http://127.0.0.1:\(ControlServer.defaultPort)/$1" >/dev/null; }
        # Then:  npm test && gremlet pass || gremlet fail
        #        gremlet done  (after any long command)
        # Full version with `gremlet run <cmd>` and auto-react to long commands: \(repoScript ?? "scripts/gremlet in the Gremlets repo")
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func openSpritesFolder() {
        let url = SpriteLibrary.userSpeciesFolder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}

/// Logs average CPU usage of this process (set GREMLETS_PERF=1). Used for the README's performance numbers.
final class PerfMonitor {
    private let enabled: Bool
    private var windowStart = CACurrentMediaTime()
    private var cpuStart = PerfMonitor.cpuSeconds()
    private var ticks = 0

    init(enabled: Bool) { self.enabled = enabled }

    static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    func tick(now: Double, rate: Double) {
        guard enabled else { return }
        ticks += 1
        if now - windowStart >= 10 {
            let cpu = PerfMonitor.cpuSeconds()
            let pct = (cpu - cpuStart) / (now - windowStart) * 100
            print(String(format: "[perf] cpu %.2f%%  ticks/s %.1f  rate %.0f Hz", pct, Double(ticks) / (now - windowStart), rate))
            fflush(stdout)
            windowStart = now; cpuStart = cpu; ticks = 0
        }
    }
}
