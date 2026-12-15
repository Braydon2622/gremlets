import AppKit
import Network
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
    private let perf = PerfMonitor(enabled: ProcessInfo.processInfo.environment["GREMLETS_PERF"] == "1")

    private let rosterKey = "roster"

    // Companion features.
    private let bonds = BondStore()
    private let focus = FocusTimer()
    // The Workshop: your real work moves each Gremlet's own dream along.
    private let workshop = WorkshopModel()
    private lazy var homeWindow = HomeWindow { [unowned self] in self.menuParts() }
    private lazy var workshopWindow = WorkshopWindow(model: workshop) { [weak self] in
        Dictionary((self?.world.creatures ?? []).map { ($0.species.id, $0.species.name) }, uniquingKeysWith: { a, _ in a })
    }
    private var lastWorkshopTend = 0.0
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
        if let data = d.data(forKey: "stats.days.v1"), let v = try? JSONDecoder().decode([String: DayStats].self, from: data) { days = v }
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
    /// The Gremlet that helps you: the first one out.
    private var guide: Creature? { world.creatures.first }
    private var compactPreviewUntil: CFTimeInterval = 0
    let dock = DockWatcher()
    private var liftKeysSince: CFTimeInterval?
    private lazy var weatherService = WeatherService(world: world)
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
    private var seasonOverride: (Int, Date)?
    private var nightOverride: (Bool, Date)?
    private let launchTime = CACurrentMediaTime()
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
        return b
    }()

#if !PUBLIC_BUILD
    /// The Back Office (docs/plans/BACK-OFFICE.md).
    private(set) var office: OfficeController!
#endif

    // MARK: Claude sessions

    /// A Claude session changed state: the stats hear about it (and the Back Office).
    private func claudeState(session: String, project: String, state: TerrariumStatus.State?) {
        let now = Date().timeIntervalSince1970
        stats.state(session: session, project: project, state: state, at: now)
        saveStats(force: true)
#if !PUBLIC_BUILD
        office?.claudeState(session: session, project: project, state: state, at: now)
#endif
    }

    private var hideDuringCalls: Bool {
        get { UserDefaults.standard.object(forKey: "hideDuringCalls") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hideDuringCalls") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // No windows of its own, so macOS's automatic termination thought it could quietly quit it (Nov 11: it kept
        // vanishing). It's always meant to be running.
        ProcessInfo.processInfo.disableAutomaticTermination("Gremlets live on the desktop")
        ProcessInfo.processInfo.disableSuddenTermination()
        // No menu bar of our own, but an Edit menu so ⌘X/⌘C/⌘V/⌘A work in text fields (Settings).
        let main = NSMenu(), editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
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
#if !PUBLIC_BUILD
        office = OfficeController(world: world, overlay: overlay)
        overlay.office = office
        office.say = { [weak self] text in if let self, let id = self.world.say() { self.overlay.showBubble(text, on: id, seconds: 8) } }
        office.quiet = { [weak self] in guard let self else { return false }; return self.focus.isFocusing || self.presence.isHidden }
        office.postStandup = { [weak self] text in
            guard let self else { return }
            self.world.post(Postcard(project: "Back Office", text: text, at: Date().timeIntervalSince1970))
            self.saveMoss()
        }
#endif
        overlay.onGardenChange = { [weak self] in self?.rebuildMenu() }
        overlay.onWorkerClicked = { [weak self] c in self?.focusSession(of: c) }
        refreshEnvironment()
        world.loadGrove(UserDefaults.standard.data(forKey: groveKey).flatMap(Grove.decode) ?? Grove())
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
        if let d = UserDefaults.standard.data(forKey: "house.mail"), let m = try? JSONDecoder().decode([Postcard].self, from: d) { world.mailbox = m }
        if let d = UserDefaults.standard.data(forKey: "winFlags.v1"), let f = try? JSONDecoder().decode([WinFlag].self, from: d) { world.loadWinFlags(f) }
        world.houseDaisiesDay = UserDefaults.standard.integer(forKey: "house.daisiesDay")
        // Houses built by older versions take the shape of today's pictures.
        world.refitHouses { h in Biome(rawValue: h.biome).map { BuildArt.fit($0) } }
        let storedSide = UserDefaults.standard.object(forKey: "nursery.side") as? Double ?? 0
        world.nurserySide = storedSide == 0 ? 1 : storedSide
        world.loadBonsai(UserDefaults.standard.data(forKey: bonsaiKey).flatMap(BonsaiBook.decode) ?? BonsaiBook())
        restoreRoster()
        setUpCompanion()
        setUpMenuBar()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.overlay.rebuildScreens()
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
        guard !paused, !presence.isHidden else {
            if presence.isHidden { schedule(rate: 2) }   // nothing on screen: just keep an ear out for "show"
            return
        }

        // Window polling is the most expensive thing we do, so its rate adapts: fast while a window that a
        // creature stands on is moving (so riding a dragged window is smooth), slow otherwise.
        let movingRecently = now - lastWindowChange < 0.6
        // Window frames matter most for creatures standing on a window (they ride it); otherwise they only
        // affect jump targets and landings, which tolerate a few hundred ms of staleness.
        let anyoneOnWindow = world.creatures.contains { ($0.groundOwner ?? -1) >= 0 || $0.activity == .airborne || $0.job?.windowID != nil }
        let pollInterval = movingRecently ? 1.0 / 60 : (anyoneOnWindow ? 0.1 : 0.35)
        if now - lastWindowPoll >= pollInterval { refreshEnvironment() }

        world.cursor = Vec2(Double(NSEvent.mouseLocation.x), Double(NSEvent.mouseLocation.y))
        world.wallClock = Date().timeIntervalSince1970
        // The cursor elevator: while ⌃⌥ (and nothing else) is held with no button down, a cloud rides under the pointer.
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
        overlay.updateClickThrough()
        perf.tick(now: now, rate: currentRate)

        var wanted = movingRecently || overlay.isInteracting ? 60 : world.desiredTickRate
        if overlay.hasBubbles { wanted = max(wanted, 24) }
        if world.spectacle != nil || !world.playBalls.isEmpty || world.ferry != nil || world.merchant != nil || showcase.running || world.creatures.contains(where: { $0.grapple != nil || $0.gliding }) { wanted = 60 }
        if overlay.hasProps { wanted = max(wanted, 12) }   // creations follow their window   // keep a speech bubble following its Gremlet smoothly
#if !PUBLIC_BUILD
        if office?.renderer.animating == true { wanted = max(wanted, 30) }   // the Back Office's hover zoom
#endif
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
            let ridden = Set(world.creatures.compactMap { $0.groundOwner }.filter { $0 >= 0 })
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
        // Switched only after the screens are in place, so the floats in and out of full screen aim at the real
        // floor and the real perches.
        if isFull != world.compact { world.compact = isFull; schedule(rate: 60) }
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
        UserDefaults.standard.set(world.creatures.map(\.species.id), forKey: rosterKey)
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
        let menu = NSMenu(), settings = NSMenu(), more = NSMenu(), focusMenu = NSMenu()
        var headerText = "Gremlets: \(world.creatures.count) out" + (world.mossMinutes >= 10 ? (world.mossThirsty ? " · the moss is thirsty" : " · the moss is thriving") : "")
        switch presence.hidden {
        case .call?: headerText = "Gremlets: hiding while you're on a call"
        case .manual?: headerText = "Gremlets: hidden (⌃⌥G to bring them back)"
        case nil: if presence.isAway { headerText += " · napping until you're back" }
        }
        if let card = world.postcard {
            let pc = NSMenuItem(title: "💌 A postcard from \(card.from)", action: #selector(openPostcard), keyEquivalent: "")
            pc.target = self
            menu.addItem(pc); parts.postcard = pc
        }
        let header = NSMenuItem(title: headerText, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header); parts.header = header

        let shopItem = NSMenuItem(title: "Workshop · " + workshop.summary, action: #selector(openWorkshop), keyEquivalent: "w")
        shopItem.target = self
        shopItem.toolTip = "Your own work moves your Gremlets' dreams along. Counts only: never what you type."
        menu.addItem(shopItem); parts.workshop = shopItem
        if workshop.shop.sinceRest >= Double(workshop.shop.restEvery * 60), !workshop.shop.resting {
            let r = NSMenuItem(title: "Take a \(workshop.shop.restMinutes) Minute Rest", action: #selector(workshopRest), keyEquivalent: "")
            r.target = self
            menu.addItem(r); parts.rest = r
        }

        menu.addItem(.separator())
        let add = NSMenuItem(title: "Add a Gremlet", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        // Group the 50 species by family so the menu stays browsable.
        let families: [(String, String)] = [("animal", "Animals"), ("insect", "Insects & Bugs"), ("dragon", "Dragons"),
                                            ("dino", "Dinosaurs"), ("mythic", "Mythical Beasts"), ("spirit", "Spirits"), ("guardian", "Guardians"), ("versionone", "Gremlets Version One"), ("versiontwo", "Gremlets Version Two")]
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
        bud.toolTip = "While Claude Code works, a Gremlet works next to its window, and tells you when Claude is done or needs you."
        settings.addItem(bud)
        if let made = buddy.log.todaySummary {
            let m = NSMenuItem(title: "Made with Claude today: \(made)", action: nil, keyEquivalent: "")
            m.isEnabled = false
            menu.addItem(m); parts.made = m
        }
        more.addItem(.separator())
        parts.grove = groveMenuItem(); more.addItem(parts.grove!)
        parts.bonsai = bonsaiMenuItem(); more.addItem(parts.bonsai!)
        let journal = NSMenuItem(title: "Open Journal", action: #selector(openJournal), keyEquivalent: "")
        journal.target = self
        journal.toolTip = "A page a day with a flower pressed into it: the work you did, the dream it went into, and what the Gremlets found. Stays on your Mac."
        more.addItem(journal); parts.journal = journal
        let ctl = NSMenuItem(title: controls.enabled && !controls.trusted ? "Stand on Buttons and Search Bars · allow in System Settings" : "Stand on Buttons and Search Bars",
                             action: #selector(toggleControls), keyEquivalent: "")
        ctl.target = self
        ctl.state = controls.enabled ? .on : .off
        ctl.toolTip = "Gremlets can stand on the address bar, search fields and buttons of the app you're using. Needs Accessibility access (System Settings › Privacy & Security › Accessibility). Reads only where controls are, never what's in them, and skips web page content."
        // The seed book: which plants you've grown so far.
        let book = overlay.seedBook
        // Your Mac: the opt-in features that need a permission.
        // Weather where you are (off until you name a city).
        let wx = NSMenuItem(title: weatherService.summary.map { "Weather · " + $0 } ?? "Weather…", action: nil, keyEquivalent: "")
        wx.toolTip = "Rain splashes on your window tops, snow piles up along them, wind sends the kites up. Only shows where it lands, never across your work."
        let wxMenu = NSMenu()
        let setCity = NSMenuItem(title: weatherService.place == nil ? "Set Your City…" : "Change City…", action: #selector(askWeatherCity), keyEquivalent: "")
        setCity.target = self
        wxMenu.addItem(setCity)
        if weatherService.place != nil {
            let off = NSMenuItem(title: "Turn Weather Off", action: #selector(weatherOff), keyEquivalent: "")
            off.target = self
            wxMenu.addItem(off)
        }
        let note = NSMenuItem(title: "From Open-Meteo: only the city leaves your Mac", action: nil, keyEquivalent: "")
        note.isEnabled = false
        wxMenu.addItem(note)
        wx.submenu = wxMenu
        menu.addItem(wx); parts.weather = wx
#if !PUBLIC_BUILD
        let bo = NSMenuItem(title: "Back Office…", action: #selector(OfficeController.showSettings), keyEquivalent: "")
        bo.target = office
        bo.toolTip = "Your AI crew and live feeds as one tiny pixel office (Settings, the local door, test events)."
        let bom = NSMenu()
        for (title, sel) in [("Open the Back Office", #selector(OfficeController.showOffice)), ("Today's Report Card", #selector(OfficeController.saveReport)), ("Settings…", #selector(OfficeController.showSettings))] {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: ""); it.target = office; bom.addItem(it)
        }
        bo.submenu = bom
        bo.title = "Back Office"
        menu.addItem(bo); parts.backOffice = bo
#endif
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

        let pause = NSMenuItem(title: paused ? "Resume" : "Pause", action: #selector(togglePause), keyEquivalent: "p")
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
        // Hand the pieces over loose (each item can only sit in one menu at a time).
        menu.removeAllItems(); more.removeAllItems()
        let settingsItems = settings.items; settings.removeAllItems()
        let focusItems = focusMenu.items; focusMenu.removeAllItems()
        for it in settingsItems { parts.settings.addItem(it) }
        for it in focusItems { parts.focus.addItem(it) }
        parts.focusTitle = focus.label.map { "Focus Timer · \($0) left" } ?? "Focus Timer"
        parts.pause = pause; parts.hide = hide; parts.quit = quit
        return parts
    }

    /// The menu bar: short on purpose. Everything else lives in the Home window.
    private func buildMenuItems() -> [NSMenuItem] {
        let p = menuParts()
        var items: [NSMenuItem] = []
        if let pc = p.postcard { items.append(pc) }
        if let h = p.header { items.append(h) }
        let home = NSMenuItem(title: "Open Gremlets Home…", action: #selector(openHome), keyEquivalent: "h")
        home.target = self
        home.toolTip = "Your Gremlets, the Workshop, focus, the grove and the settings, all in one window."
        items.append(home)
        if let w = p.workshop { items.append(w) }
        if let r = p.rest { items.append(r) }
        let focusItem = NSMenuItem(title: p.focusTitle, action: nil, keyEquivalent: "")
        focusItem.submenu = p.focus
        items.append(focusItem)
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

    func applicationWillTerminate(_ notification: Notification) { bonds.save(); workshop.save() }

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
        paused.toggle()
        overlay.paused = paused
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
        // One journal: your work, the dream, and the day's finds (the old Garden Journal and Scrapbook, merged).
        let journalPage: () -> String = { [weak self] in
            guard let self else { return "" }
            let shop = self.workshop.shop
            var work: [String: WorkDay] = [:]
            for d in shop.history + [shop.today] { work[d.day] = d }
            return Scrapbook.page(log: self.dayLog, work: work, dreams: shop.finished)
        }
        server.pages["/scrapbook"] = journalPage
        server.pages["/journal"] = journalPage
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
        weatherService.onChange = { [weak self] in self?.schedule(rate: 60); self?.rebuildMenu() }
        weatherService.restart()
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
        if CommandLine.arguments.contains("--focus-demo") { focus.breakMinutes = 0.25; focus.startFocus(minutes: 0.25) }
    }

    private func handleControl(method: String, path: String, query: [String: String]) -> (Int, String) {
        let name = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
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
                return #"{"gremlet":"\#(c.species.id)","phase":"\#(j.phase)","blocks":\#(j.blocks),"work":\#(Int(j.workSeconds)),"window":\#(j.windowID.map(String.init) ?? "null"),"side":\#(j.shelfSide.map { String(Int($0)) } ?? "null"),"label":"\#(j.label ?? "")"}"#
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
            return (200, #"{"ok":true,"gremlets":[\#(ids)],"focus":\#(f),"paused":\#(paused),"hidden":\#(h),"away":\#(presence.isAway),"focusToday":\#(Int(focusLog.todayMinutes)),"streak":\#(focusLog.streak),"busy":[\#(busy)],"claude":[\#(jobs)],"ledges":\#(world.terminalLedges.count),"trees":[\#(trees)],"expeditions":[\#(runs)],"chests":[\#(chests)],"who":[\#(who)],"door":\#(world.door.map { String(Int($0)) } ?? "null"),"flags":\#(world.flags.count),"ziplines":\#(world.ziplines.count),"stairs":\#(world.stairs.count),"rails":\#(world.rails.count),"widgets":\#(world.widgetIDs.count),"pantry":\#(world.pantry),"care":\#(world.homeCare),"houseStage":\#(world.houseStage),"birds":\#(world.birds.count),"critters":\#(world.critters.count),"ownDay":\#(world.ownDay),"barrel":\#((world.rainBarrel * 100).rounded() / 100),"patch":"\#(world.patchSaved)","mail":\#(world.mailbox.count),"unread":\#(world.unreadMail),"mailOpen":\#(world.mailOpen),"lanterns":\#(world.mossLanterns.count),"seeds":"\#(world.seedTinSaved)","leaves":\#((world.porchLeaves * 100).rounded() / 100),"snow":\#((world.roofSnow * 100).rounded() / 100),"jar":\#(world.fireflyJar),"hive":\#(world.hasHive),"basket":\#(world.basket.map { "\"\($0.phase)\"" } ?? "null"),"basketLanding":\#(world.basketLanding().map { String(Int($0.y)) } ?? "null"),"ax":\#(AXIsProcessTrusted()),"menuBar":[\#(world.menuBars.map { b in b.map { b in "[" + b.clear.map { "[\(Int($0.lo)),\(Int($0.hi))]" }.joined(separator: ",") + "]" } ?? "null" }.joined(separator: ","))],"topWalks":[\#(world.surfaces.filter { t in t.kind == .windowTop && t.y > (world.screens.first?.maxY ?? .infinity) - 40 }.map { "[\(Int($0.minX)),\(Int($0.maxX)),\(Int($0.y))]" }.joined(separator: ","))]}"#)
        }
        guard method == "POST" else { return (405, #"{"ok":false,"error":"use POST"}"#) }
        switch name {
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
        case "open-home":
            // `gremlet open-home`: open the Home window.
            homeWindow.show()
#if !PUBLIC_BUILD
            if let path = query["shot"], path.hasPrefix("/private/tmp/") { _ = homeWindow.snapshot(to: path, settings: query["settings"] == "1") }
#endif
            return (200, "{\"ok\":true}")
        case "workshop":
            // `gremlet workshop`: today's counts (and `?open=1` opens the window).
            if query["open"] == "1" { workshopWindow.show() }
#if !PUBLIC_BUILD
            if let path = query["shot"], path.hasPrefix("/private/tmp/") { workshopWindow.show(); _ = workshopWindow.snapshot(to: path) }
#endif
            let w = workshop.shop
            return (200, #"{"ok":true,"minutes":\#(w.today.minutes),"keys":\#(w.today.keys),"clicks":\#(w.today.clicks),"current":"\#(w.current?.rawValue ?? "")","front":"\#(workshop.frontApp?.id ?? "")","off":\#(w.off),"dream":"\#(w.progress.dream)","step":"\#(w.progress.step)"}"#)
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
        case "season":
            let names = ["winter": 1, "spring": 4, "summer": 7, "autumn": 10, "fall": 10]
            let arg = (query["name"] ?? "auto").lowercased()
            if arg == "auto" { seasonOverride = nil } else if let m = names[arg] ?? Int(arg), (1...12).contains(m) { seasonOverride = (m, Date().addingTimeInterval(600)) }
            else { return (400, #"{"ok":false,"error":"season must be winter, spring, summer, autumn, a month number or auto"}"#) }
            housekeeping(elapsed: 0); overlay.fx.rebuild(); overlay.bonsaiFX.rebuild(); schedule(rate: 60)
            return (200, #"{"ok":true,"month":\#(world.month)}"#)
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
#if !PUBLIC_BUILD
        case "office":
            switch query["do"] ?? "status" {
            case "selftest":
                office.selfTest { codes in NSLog("Back Office selftest: \(codes)") }
                return (202, #"{"ok":true,"note":"knocking; see gremlet office status in a second"}"#)
            case "test":
                let sev = OfficeEvent.Severity(rawValue: query["severity"] ?? "good") ?? .good
                return office.fake(sev) ? (200, #"{"ok":true}"#) : (409, #"{"ok":false,"error":"Back Office is off"}"#)
            case "settings":
                office.showSettings(); return (200, #"{"ok":true}"#)
            case "open":
                office.showOffice(); return (200, #"{"ok":true}"#)
            case "report":
                office.saveReport(); return (200, #"{"ok":true}"#)
            case "demo":
                let on = office.toggleDemo(); return (200, #"{"ok":true,"demo":\#(on)}"#)
            case "sync":
                office.feeds.now(); return (200, #"{"ok":true}"#)
            case "pin", "clear", "update":
                // From a Claude session (or a script on this Mac): a note on the Notice Board.
                let title = Self.decoded(query["title"] ?? "").trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty else { return (400, #"{"ok":false,"error":"title= please"}"#) }
                let kind = query["do"] == "pin" ? "reminder" : query["do"] == "clear" ? "cleared" : "updated"
                let link = Self.decoded(query["link"] ?? "")
                let detail = Self.decoded(query["detail"] ?? "")
                office.ingest(OfficeEvent(source: "board", kind: kind, title: String(title.prefix(80)), detail: detail.isEmpty ? nil : String(detail.prefix(200)),
                                          severity: kind == "reminder" ? .warn : .info, link: link.hasPrefix("https://") ? link : nil, at: Date().timeIntervalSince1970))
                return (200, #"{"ok":true}"#)
            case "event":
                // Any room, from a Claude session or a script on this Mac: the same JSON the door takes.
                let body = Data(Self.decoded(query["json"] ?? "").utf8)
                guard let e = try? OfficeEvent.parse(body, now: Date().timeIntervalSince1970) else { return (400, #"{"ok":false,"error":"json= one event, like the door takes"}"#) }
                office.ingest(e)
                return (200, #"{"ok":true}"#)
            case "standup":
                guard world.mailboxSpot != nil else { return (409, #"{"ok":false,"error":"no hanging home showing"}"#) }
                guard let text = office.standupNow() else { return (404, #"{"ok":false,"error":"nothing happened yesterday"}"#) }
                return (200, #"{"ok":true,"text":"\#(text.replacingOccurrences(of: "\"", with: "'"))"}"#)
            case "visit":
                guard let id = world.floatToOffice() else { return (409, #"{"ok":false,"error":"nobody free to go"}"#) }
                return (200, #"{"ok":true,"who":\#(id)}"#)
            case "rain":
                office.renderer.previewRainUntil = CACurrentMediaTime() + 20; return (200, #"{"ok":true}"#)
            case "lap":
                office.renderer.runLap(Double(query["pnl"] ?? "") ?? 40); return (200, #"{"ok":true}"#)
            case "fireworks":
                office.renderer.fireworks(); return (200, #"{"ok":true}"#)
            case "board":
                let notes = office.office.notes.map { ["title": $0.title, "reminder": $0.reminder, "detail": $0.detail ?? ""] as [String: Any] }
                let data = (try? JSONSerialization.data(withJSONObject: ["ok": true, "notes": notes])) ?? Data()
                return (200, String(data: data, encoding: .utf8) ?? "{}")
            default:
                let o = office.office, now = Date().timeIntervalSince1970
                return (200, #"{"ok":true,"on":\#(office.enabled),"events":\#(o.log.count),"today":\#(o.today(now: now).count),"desks":\#(o.workersAtDesks),"lantern":\#(o.lanternOn(.workshop, now: now)),"flag":\#(o.flagUp(now: now)),"lastSelfTest":"\#(office.lastSelfTest)","fish":[\#(o.fish.values.map { "\"\($0.name) \(String(format: "%.2f", $0.pnl))\($0.paused ? " zz" : "")\($0.error ? " murky" : "")\"" }.joined(separator: ","))],"sales":\#(o.report(now: now).sales),"discord":"\#(office.discord.state)","mail":"\#(office.mailState)","phone":"\#(PhoneSource.state)","roofs":"\#(world.officeRoofs.map { "\(Int($0.minX))-\(Int($0.maxX))@\(Int($0.y))" }.joined(separator: " "))","floor":"\#(world.surfaces.filter { $0.kind == .floor }.map { "\($0.ownerID):\(Int($0.y))" }.joined(separator: " "))","level":\#(office.level),"points":\#(office.points)}"#)
            }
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
        case "weather":
            // Preview a sky for two minutes (rain, drizzle, storm, snow, wind, clear), start a snow-Gremlet, or set the city.
            if let city = query["city"].map(Self.decoded), !city.isEmpty {
                weatherService.setCity(city) { [weak self] _ in self?.rebuildMenu() }
                return (202, #"{"ok":true,"looking_up":true}"#)
            }
            if query["do"] == "snowman" {
                guard world.startSnowmanNow() else { return (409, #"{"ok":false,"error":"nobody free on the floor right now"}"#) }
                schedule(rate: 60)
                return (200, #"{"ok":true}"#)
            }
            if let s = query["sky"] {
                if s == "live" { world.setWeather(nil, previewSeconds: 0) }
                else if s == "wind" { world.setWeather(LocalWeather(sky: .clear, windKmh: 35, place: "preview"), previewSeconds: 120) }
                else if let sky = Sky(rawValue: s) { world.setWeather(LocalWeather(sky: sky, windKmh: sky == .storm ? 30 : 8, tempC: sky == .snow ? -2 : 10, place: "preview"), previewSeconds: 120) }
                else { return (400, #"{"ok":false,"error":"sky is one of clear, cloudy, fog, drizzle, rain, storm, snow, wind, live"}"#) }
                schedule(rate: 60)
            }
            let w = world.weather
            return (200, #"{"ok":true,"sky":"\#(w?.sky.rawValue ?? "off")","wind_kmh":\#(Int(w?.windKmh ?? 0)),"snow":\#(Int(world.snowDepth * 100)),"snowmen":\#(world.snowmen.count),"place":"\#(weatherService.place?.name ?? "")"}"#)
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
                m = WrappedPoster.gather(year: y, month: mo, world: world, log: dayLog, sessions: buddy.sessionLog.recent, stats: stats.days, shop: workshop.shop)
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
            let style = query["style"].flatMap { ShelfStyle(rawValue: $0) }
            guard world.startHobbyNearCursor(craft: craft, onWindow: shelf, style: style) else {
                return (409, #"{"ok":false,"error":"no free Gremlet on the floor or a window"}"#)
            }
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
            inCall = SystemSignals.cameraInUse() || SystemSignals.microphoneInUse()
        }
        idleSeconds = SystemSignals.idleSeconds()
        world.userActive = idleSeconds < 90 && !presence.isHidden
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

    private func saveBonsai() {
        if let d = world.bonsaiBook.encoded() { UserDefaults.standard.set(d, forKey: bonsaiKey) }
        bonsaiDirty = false
    }

    private func saveGrove() {
        if let d = world.grove.encoded() { UserDefaults.standard.set(d, forKey: groveKey) }
    }

    private func housekeeping(elapsed: Double) {
        updatePresence()
        workshopTick(elapsed: elapsed)
        if world.userActive { postMorningCard() }
#if !PUBLIC_BUILD
        office?.housekeeping()
        office?.checkQuiet()
#endif
        // Where each one spends its time (for its favourite spot); out of full screen only, so it's their own choice.
        if !world.compact && !presence.isHidden {
            for c in world.creatures { if let p = world.placeName(of: c) { bonds.addSpot(c.species.id, p, seconds: min(elapsed, 2)) } }
            if Int(CACurrentMediaTime()) % 300 == 0 { bonds.save() }
        }
        // Claude Code used on this Mac in the last day? If not, the Gremlets keep their own busy day.
        world.claudeAround = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "claude.lastSeen") < 18 * 3600
        dock.tick(now: CACurrentMediaTime(), fullScreen: world.compact)
        // Lunchtime picnic (once a day, around noon) and a blanket late at night (once a night), while you're here.
        if world.userActive && !world.compact && !presence.isHidden && Int(CACurrentMediaTime()) % 15 == 0 {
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
        if Int(CACurrentMediaTime()) % 20 == 0 {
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
        world.eventsAllowed = epicEvents && !paused && !presence.isHidden && !focus.isFocusing
        if bonsaiDirty || Int(CACurrentMediaTime()) % 60 == 0 { saveBonsai() }
        world.checkLanternFestival(hour: Calendar.current.component(.hour, from: Date()))
        // Unless you've chosen a side, the nursery hangs on whichever screen edge has fewer desktop icons.
        if (UserDefaults.standard.object(forKey: "nursery.side") as? Double ?? 0) == 0, icons.enabled, let main = NSScreen.screens.first {
            let f = main.frame
            let left = icons.visible.filter { $0.rect.midX < f.minX + 190 }.count, right = icons.visible.filter { $0.rect.midX > f.maxX - 190 }.count
            let side: Double = left < right ? -1 : 1
            if side != world.nurserySide { world.nurserySide = side }
        }
        // Once: what's new in this version, from whoever's out.
        if !UserDefaults.standard.bool(forKey: "tour.grownWorld"), Int(CACurrentMediaTime() - launchTime) > 25, world.userActive, !presence.isHidden, let id = world.say() {
            UserDefaults.standard.set(true, forKey: "tour.grownWorld")
            overlay.showBubble("New: your Claude projects grow bonsai on their terminals now. Start a Claude Code session and watch, or try 'gremlet demo'. The Journal is in the menu.", on: id, seconds: 16)
            world.receive(.wave)
        }
        if Int(CACurrentMediaTime()) % 60 == 0 {
            world.checkWishwillow(day: Int(Date().timeIntervalSinceReferenceDate / 86400))
            saveGrove()
        }
        // Clear nights bring the odd meteor shower (about one every couple of hours of evening work).
        if world.isNight && world.userActive && world.spectacle == nil && Double.random(in: 0..<1) < elapsed / (100 * 60) {
            world.requestEvent(.meteors)
        }
        focus.update()
        careTick(elapsed)
        buddy.tick()
        dailyMoments()
        if icons.enabled && Int(Date().timeIntervalSince1970) % 15 == 0 { icons.refresh() }
        // Seasons and night-time for the garden; now and then a shooting star at night grants a wish.
        let cal = Calendar.current, nowDate = Date()
        // Previews (gremlet season winter / gremlet night on) hold for ten minutes.
        if let (m, until) = seasonOverride, Date() < until { world.month = m } else { seasonOverride = nil; world.month = cal.component(.month, from: nowDate) }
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
        if Int(CACurrentMediaTime()) % 60 == 0 {
            for id in Set(world.creatures.map(\.species.id)) { bonds.markSeenToday(id) }
            bonds.save()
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


    /// Typing fast for a while: the Gremlets hush and tiptoe. A pause after a long stretch: they stretch and play.
    /// (Only when the last key was pressed, from the system's idle counter: no key logging, no permission.)
    private func updateTyping() {
        let now = CACurrentMediaTime()
        guard now - lastTypingCheck >= 0.25 else { return }
        lastTypingCheck = now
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
        if let start = typingSince, now - start > 12, !world.hushed { world.hushed = true }
    }

    /// Double-click a Gremlet: it turns and waves, and a little card says who it is, how long you've been together and
    /// where it likes to be.
    /// Right-click a Gremlet: what it could do for you right now.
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

    private func sayHello(_ id: Int) {
        guard let c = world.creatures.first(where: { $0.id == id }) else { return }
        world.sayHello(c)
        let key = c.species.id
        let days = bonds.daysTogether(key)
        let together = days <= 1 ? "We met today!" : "We've been together \(days) days."
        let spot = bonds.favouriteSpot(key).map { " Favourite spot: \($0)." } ?? ""
        overlay.showBubble("Hi, I'm \(c.species.name)! \(together)\(spot)", on: id, seconds: 6)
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
            let worked = workshop.shop.today.minutes
            if worked > 0 { bits.append(worked >= 60 ? "\(worked / 60) h \(worked % 60) min of your work" : "\(worked) min of your work") }
            if focusLog.todayMinutes >= 1 { bits.append("\(Int(focusLog.todayMinutes.rounded())) min focused") }
            if overlay.seedBook.today > 0 { bits.append("\(overlay.seedBook.today) plants grown") }
            return bits.isEmpty ? "Long day? Remember to rest. We'll be here tomorrow. 🌙" : "Today: " + bits.joined(separator: ", ") + ". Nice work! Time to rest? 🌙"
        }()
        let show: () -> Void = { [weak self] in
            self?.world.receive(.wave)
            self?.overlay.showBubble(line, on: id, seconds: 8)
            // In the morning, what yesterday added up to (the garden journal has the rest).
            // In the evening, today's flower goes into the scrapbook.
            if kind == "evening", let self, let k = Scrapbook.pressed(self.dayLog[Date()]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                    self.overlay.showBubble("Pressed a \(k == .berries ? "berry sprig" : k == .dandelion ? "dandelion" : k.rawValue) into today's journal page.", on: id, seconds: 7)
                }
            }
            if kind == "morning", let y = self?.dayLog.yesterdayLine {
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) { self?.overlay.showBubble(y + " The journal's in the menu.", on: id, seconds: 10) }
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
            case "journal": openJournal()
            case "scrapbook": openJournal()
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

    @objc private func askWeatherCity() {
        let alert = NSAlert()
        alert.messageText = "Weather where you are"
        alert.informativeText = "Type your city. The Gremlets get the weather there from Open-Meteo every 20 minutes (no account, no location permission)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "e.g. Portland"
        field.stringValue = weatherService.place?.name ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "Use This City"); alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        weatherService.setCity(field.stringValue) { [weak self] found in
            if found == nil {
                let a = NSAlert(); a.messageText = "Couldn't find that city"; a.informativeText = "Try just the city's name, like \"Austin\"."; a.runModal()
            }
            self?.rebuildMenu()
        }
    }

    @objc private func weatherOff() { weatherService.place = nil; rebuildMenu() }


    /// Clicking a Claude session's Gremlet brings its window to the front (Terminal: that exact window).
    private func focusSession(of c: Creature) {
        guard let wid = c.job?.windowID,
              let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(wid)) as? [[String: Any]])?.first,
              let pid = info[kCGWindowOwnerPID as String] as? Int32, let app = NSRunningApplication(processIdentifier: pid) else { return }
        overlay.showBubble("This way! →", on: c.id, seconds: 1.5)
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

    @objc private func openWorkshop() { workshopWindow.show() }
    @objc func openHome() { homeWindow.show() }
    @objc private func workshopRest() {
        workshop.change { $0.startRest(now: Date().timeIntervalSince1970) }
        if let id = world.creatures.first?.id { overlay.showBubble("Rest time. Back in \(workshop.shop.restMinutes).", on: id, seconds: 4) }
        rebuildMenu()
    }

    /// The Gremlet working beside you: the same one for the whole session, the one nearest the pointer when it began.
    private var workshopBuddy: Int?
    private func crafter() -> Creature? {
        if let id = workshopBuddy, let c = world.creatures.first(where: { $0.id == id }) { return c }
        let cur = world.cursor ?? Vec2(0, 0)
        let free = world.creatures.filter { $0.job == nil || $0.job?.isHobby == true }
        let pick = free.min { abs($0.pos.x - cur.x) + abs($0.pos.y - cur.y) < abs($1.pos.x - cur.x) + abs($1.pos.y - cur.y) }
        workshopBuddy = pick?.id
        return pick
    }

    /// Once a second: what you did moves the dreams along, and the Gremlet whose craft it is works beside you.
    private var workshopQuarters = 0, workshopQuarterDay = ""
    private func workshopTick(elapsed: Double) {
        let events = workshop.tick(elapsed: elapsed)
        world.youAreWorking = workshop.shop.current != nil && !workshop.shop.resting
        let now = CACurrentMediaTime()
        // While you work, its creation grows from your work (a nudge every little while, not a clock of its own).
        if workshop.shop.current != nil, let g = crafter(), g.job?.isHobby == true, now - lastWorkshopTend > 45 {
            lastWorkshopTend = now
            world.tendCreation(workerID: g.id)
        }
        // Every 15 minutes of your own work feeds the Grove like a finished Claude task does: its plants grow, new
        // plots open, and there's another dig for gems to trade with the merchant.
        let quarter = workshop.shop.today.minutes / 15
        if workshopQuarterDay != workshop.shop.today.day { workshopQuarterDay = workshop.shop.today.day; workshopQuarters = quarter }
        if quarter > workshopQuarters {
            workshopQuarters = quarter
            world.feedGrove()
            saveGrove()
        }
        guard !events.isEmpty else { return }
        for e in events {
            switch e {
            case .began:
                guard let g = crafter() else { break }
                if g.job == nil { _ = world.startHobby(g) }
                overlay.showBubble(["Let's go.", "I'll work too.", "Side by side."].randomElement()!, on: g.id, seconds: 3)
            case .paused:
                if workshop.shop.current == nil {
                    if let g = crafter(), g.job?.isHobby == true { world.endJob(g.id) }
                    workshopBuddy = nil
                }
            case .step(_, let step, _):
                sounds.play(.bloom)
                if let g = crafter() {
                    world.tendCreation(workerID: g.id)
                    overlay.showBubble("Done: \(step)!", on: g.id, seconds: 5)
                }
            case .dreamFinished(let title):
                sounds.play(.milestone)
                world.celebrate(around: crafter()?.id)
                if let g = crafter() ?? world.creatures.first { overlay.showBubble("\(title) is finished. We did it!", on: g.id, seconds: 8) }
            case .goalReached(let m):
                sounds.play(.fruit)
                if let g = world.creatures.first { overlay.showBubble("\(m) minutes today. That's the goal!", on: g.id, seconds: 6) }
            case .restSuggested(let m):
                if let g = (workshop.shop.current != nil ? crafter() : nil) ?? world.creatures.first {
                    overlay.showBubble("\(m) minutes straight. Rest with me?", on: g.id, seconds: 8)
                }
            case .restOver:
                if let g = world.creatures.first { overlay.showBubble("Rested. Ready when you are.", on: g.id, seconds: 5) }
            }
        }
        if workshopWindow.isOpen { workshopWindow.rebuild() }
    }

    // MARK: Overgrowth

    private let mossKey = "moss.v1"
    private var lastMossSave: CFTimeInterval = 0
    func saveMoss() {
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
        let item = NSMenuItem(title: "Grove · \(g.tasks) feeding\(g.tasks == 1 ? "" : "s")", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        func info(_ t: String, tip: String? = nil) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; i.toolTip = tip; sub.addItem(i) }
        info("Every 15 minutes of your work (and every Claude task) grows every plant here.")
        let houses = g.village.filter { !$0.biome.hasPrefix("item:") && $0.biome != "mine" }.count
        info("Today: \(world.tasksToday) feeding\(world.tasksToday == 1 ? "" : "s") · village: \(houses) building\(houses == 1 ? "" : "s")")
        sub.addItem(.separator())
        for p in g.plants {
            let bar = String(repeating: "■", count: Int((p.levelProgress * 6).rounded())) + String(repeating: "□", count: 6 - Int((p.levelProgress * 6).rounded()))
            info("\(p.kind.name)  Lv \(p.level)  \(p.level < 5 ? bar : "MAX")", tip: p.kind.power.prefix(1).uppercased() + p.kind.power.dropFirst())
        }
        if let next = g.nextUnlock {
            let k = GroveKind.allCases[min(g.plants.count, GroveKind.allCases.count - 1)]
            info("Next plot (\(k.name)) in \(next - g.tasks) more feeding\(next - g.tasks == 1 ? "" : "s")")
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

    @objc private func openJournal() {
        let port = ProcessInfo.processInfo.environment["GREMLETS_PORT"] ?? "47920"
        if let url = URL(string: "http://127.0.0.1:\(port)/journal") { NSWorkspace.shared.open(url) }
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
        let m = WrappedPoster.gather(year: c.year ?? 2026, month: c.month ?? 1, world: world, log: dayLog, sessions: buddy.sessionLog.recent, stats: stats.days, shop: workshop.shop)
        guard let url = WrappedPoster.make(m, world: world) else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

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
