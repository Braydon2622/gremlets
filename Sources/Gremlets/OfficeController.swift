import AppKit
import GremletsCore
import UserNotifications

/// Runs the Back Office (BACK-OFFICE.md, step 1): the event model in GremletsCore (`Office`), the door on
/// 127.0.0.1:7777 (`OfficeServer`), the building (`OfficeRenderer`), the Settings window, the week-long event log on
/// disk, and `--office-demo` (fake events, so it can be filmed without real data; nothing from the demo is saved).
/// Read-only everywhere: it only shows what it's told.
final class OfficeController: NSObject {
    let office = Office()
    private let world: World
    private unowned let overlay: OverlayController
    private(set) var renderer: OfficeRenderer!
    private var server: OfficeServer!
    private var window: NSWindow?
    private var demoTimer: Timer?
    private var demoN = 0, demoEventN = -1
    private(set) var lastSelfTest = ""
    private var bigWindow: OfficeWindow?
    /// The pull adapters (the store, the bots, the projects) and the Discord listener.
    let feeds = OfficeFeeds()
    let discord = DiscordWatcher()
    /// Office events for a Terrarium iPad on the bridge (the app sends them, sealed).
    var onMirror: ([String: Any]) -> Void = { _ in }
    /// A Gremlet says something (the app's bubbles).
    var say: (String) -> Void = { _ in }
    private(set) var demo = CommandLine.arguments.contains("--office-demo")

    private static var logURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Gremlets", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("office-events.jsonl")
    }

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "office.on") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "office.on"); apply() }
    }
    var notifyUrgent: Bool {
        get { UserDefaults.standard.bool(forKey: "office.notify") }
        set {
            UserDefaults.standard.set(newValue, forKey: "office.notify")
            if newValue { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        }
    }

    /// The local secret scripts send in X-Office-Secret (made on first run; Keychain only).
    private lazy var secretValue: String? = Secrets.get("office.secret")
    var secret: String {
        if let s = secretValue { return s }
        let s = NoteSeal.newSecret(); Secrets.set(s, for: "office.secret"); secretValue = s; return s
    }

    init(world: World, overlay: OverlayController) {
        self.world = world
        self.overlay = overlay
        super.init()
        if let saved = UserDefaults.standard.array(forKey: "office.rooms") as? [String] {
            office.rooms = Set(saved.compactMap(OfficeRoom.init))
            // Rooms built after the list was saved start switched on.
            let known = Set(UserDefaults.standard.array(forKey: "office.roomsKnown") as? [String] ?? OfficeRoom.allCases.filter { $0 != .farm }.map(\.rawValue))
            for r in OfficeRoom.allCases where !known.contains(r.rawValue) { office.rooms.insert(r) }
            UserDefaults.standard.set(office.rooms.map(\.rawValue), forKey: "office.rooms")
        }
        UserDefaults.standard.set(OfficeRoom.allCases.map(\.rawValue), forKey: "office.roomsKnown")
        if !demo, let d = try? Data(contentsOf: OfficeController.logURL) { office.loadLog(d, now: Date().timeIntervalSince1970) }
        renderer = OfficeRenderer(overlay: overlay, world: world, office: office)
        renderer.visible = { [weak self] in self?.enabled ?? false }
        bigWindow = OfficeWindow(office: office) { [weak self] in self?.renderer.scene() ?? OfficeScene(rooms: [], t: 0, night: false) }
        server = OfficeServer(secret: { [weak self] in self?.secret }, onEvent: { [weak self] body in self?.door(body) ?? (409, "{}") })
        server.onState = { [weak self] in self?.refreshWindow() }
        feeds.ingest = { [weak self] e in self?.ingest(e) }
        discord.onLetter = { [weak self] e in self?.ingest(e) }
        discord.onState = { [weak self] in self?.refreshWindow() }
        apply()
        if demo { startDemo() }
    }

    private func apply() {
        if enabled { server.start(); feeds.start(); discord.start() } else { server.stop(); feeds.stop(); discord.stop() }
        refreshWindow()
    }

    /// An event through the door.
    private func door(_ body: Data) -> (Int, String) {
        guard enabled else { return (409, #"{"ok":false,"error":"the Back Office is switched off"}"#) }
        do {
            let e = try OfficeEvent.parse(body, now: Date().timeIntervalSince1970)
            guard let r = office.receive(e, now: e.at) else { return (409, #"{"ok":false,"error":"that room is switched off (or not built yet)"}"#) }
            react(r)
            save()
            return (202, #"{"ok":true}"#)
        } catch let err as OfficeEvent.ParseError {
            let why: String
            switch err { case .notJSON: why = "send a JSON object"; case .missing(let k): why = "missing \(k)"; case .bad(let k): why = "bad \(k)" }
            return (400, #"{"ok":false,"error":"\#(why)"}"#)
        } catch { return (400, #"{"ok":false}"#) }
    }

    /// An event from a feed (or a `gremlet office pin`).
    func ingest(_ e: OfficeEvent) {
        guard enabled, !demo, let r = office.receive(e, now: Date().timeIntervalSince1970) else { return }
        react(r)
        save()
    }

    /// A Claude session changed state (ClaudeBuddy, via the app).
    func claudeState(session: String, project: String, state: TerrariumStatus.State?, at now: Double) {
        guard enabled, !demo else { return }
        if let r = office.claudeState(session: session, project: project, state: state, now: now) { react(r); save() }
    }

    private func react(_ r: OfficeReaction) {
        renderer.show(r)
        if !demo {
            let reached = office.milestones(now: Date().timeIntervalSince1970)
            if !reached.isEmpty { renderer.fireworks(); for m in reached { say(m) } }
        }
        mirror()
        if case .urgent(_, let e) = r {
            if let id = world.officeMessenger() { overlay.showBubble("🪧 " + e.title, on: id, seconds: 25) }
            if notifyUrgent && !demo {
                let n = UNMutableNotificationContent(); n.title = "Back Office"; n.body = e.title
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil))
            }
        }
        refreshWindow()
    }

    private func save() {
        guard !demo else { return }
        try? office.encodedLog().write(to: OfficeController.logURL, options: .atomic)
    }

    func render() { renderer.render() }

    @objc func showOffice() { bigWindow?.show() }

    /// The last few events, for the Terrarium's strip (sealed by the bridge; titles only).
    private func mirror() {
        let recent = office.log.suffix(5).map { e -> [String: Any] in ["source": e.source, "kind": e.kind, "title": String(e.title.prefix(40)), "severity": e.severity.rawValue, "at": e.at] }
        onMirror(["type": "office", "events": recent])
    }

    /// Once a day after 6pm, with something to report: the day's card goes into Pictures › Gremlets › Back Office.
    /// And from 9am, the morning standup: yesterday's numbers, as a postcard in the porch mailbox.
    func housekeeping() {
        guard enabled, !demo else { return }
        let now = Date(), hour = Calendar.current.component(.hour, from: now)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: now)
        if hour >= 9, UserDefaults.standard.string(forKey: "office.standupDay") != day, world.mailboxSpot != nil {
            UserDefaults.standard.set(day, forKey: "office.standupDay")
            if let text = office.standup(now: now.timeIntervalSince1970) { postStandup(text) }
        }
        guard hour >= 18, UserDefaults.standard.string(forKey: "office.reportDay") != day, !office.today(now: now.timeIntervalSince1970).isEmpty else { return }
        UserDefaults.standard.set(day, forKey: "office.reportDay")
        if OfficeReportCard.make(office, scene: renderer.scene()) != nil { say("Today's Back Office report card is in Pictures › Gremlets › Back Office 🗂") }
    }

    /// The app posts it (and saves the mailbox).
    var postStandup: (String) -> Void = { _ in }

    /// `gremlet office standup`: yesterday's card now (or nil when nothing happened yesterday).
    func standupNow() -> String? {
        guard let text = office.standup(now: Date().timeIntervalSince1970) else { return nil }
        postStandup(text); return text
    }

    @objc func saveReport() {
        guard let url = OfficeReportCard.make(office, scene: renderer.scene()) else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// `gremlet office demo`: the demo events, for a minute or two, without relaunching (nothing saved meanwhile).
    func toggleDemo() -> Bool {
        if demoTimer != nil {
            // Back to the real thing: the demo's events go, and the saved week comes back.
            demoTimer?.invalidate(); demoTimer = nil; demo = false
            office.loadLog((try? Data(contentsOf: OfficeController.logURL)) ?? Data(), now: Date().timeIntervalSince1970)
            return false
        }
        demo = true; startDemo(); return true
    }

    /// `gremlet office selftest`: knocks on the door the way a script would, with the real secret (it never leaves the
    /// app), with none and with a wrong one. Calls back with the three status codes.
    func selfTest(_ done: @escaping ([Int]) -> Void) {
        let url = URL(string: "http://127.0.0.1:\(OfficeServer.defaultPort)/event")!
        let body = Data(#"{"source":"claude","kind":"selftest","title":"The door works","detail":"gremlet office selftest","severity":"good"}"#.utf8)
        var codes: [Int] = []
        func knock(_ secret: String?, then: @escaping () -> Void) {
            var r = URLRequest(url: url); r.httpMethod = "POST"; r.httpBody = body; r.timeoutInterval = 3
            if let secret { r.setValue(secret, forHTTPHeaderField: "X-Office-Secret") }
            URLSession.shared.dataTask(with: r) { _, resp, _ in
                DispatchQueue.main.async { codes.append((resp as? HTTPURLResponse)?.statusCode ?? 0); then() }
            }.resume()
        }
        knock(secret) { knock(nil) { knock("wrong") { self.lastSelfTest = codes.map(String.init).joined(separator: ","); done(codes) } } }
    }

    /// `gremlet office test [info|good|warn|urgent]`: a fake Workshop event now.
    func fake(_ sev: OfficeEvent.Severity) -> Bool {
        let now = Date().timeIntervalSince1970
        guard enabled, let r = office.receive(OfficeEvent(source: "claude", kind: "test", title: "Test (\(sev.rawValue))", detail: "gremlet office test", severity: sev, at: now), now: now) else { return false }
        react(r)
        return true
    }

    // MARK: Demo

    private func startDemo() {
        demoTimer?.invalidate()
        let now = Date().timeIntervalSince1970
        office.claudeState(session: "demo-1", project: "Gremlets", state: .thinking, now: now)
        office.claudeState(session: "demo-2", project: "PhotoToPart", state: .thinking, now: now)
        demoTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Date().timeIntervalSince1970
            self.demoN += 1
            switch self.demoN % 8 {
            case 2: if let r = self.office.claudeState(session: "demo-2", project: "PhotoToPart", state: .waiting, now: now) { self.react(r) }
            case 4: if let r = self.office.claudeState(session: "demo-1", project: "Gremlets", state: .done, now: now) { self.react(r) }
            case 5:
                self.office.claudeState(session: "demo-1", project: "Gremlets", state: .thinking, now: now)
                self.office.claudeState(session: "demo-2", project: "PhotoToPart", state: .thinking, now: now)
                self.office.douse(.workshop)
            default:
                self.demoEventN += 1
                if let r = self.office.receive(Office.demoEvent(self.demoEventN, now: now), now: now) { self.react(r) }
            }
        }
    }

    /// Settings → Test: a fake event for that room.
    @objc private func test(_ sender: NSButton) {
        guard let room = OfficeRoom(rawValue: sender.identifier?.rawValue ?? "") else { return }
        let now = Date().timeIntervalSince1970
        let e: OfficeEvent
        switch room {
        case .workshop: e = OfficeEvent(source: "claude", kind: "test", title: "Test: Workshop", detail: "A fake event from Settings", severity: .good, at: now)
        case .railroad: e = OfficeEvent(source: "amazon", kind: "sale", title: "Test sale", detail: "A fake event from Settings", amount: 9.99, severity: .good, at: now)
        case .aquarium: e = OfficeEvent(source: "crypto", kind: "position", title: "Test bot", detail: "size 1", amount: Double.random(in: -5...5), severity: .info, at: now)
        case .postOffice: e = OfficeEvent(source: "discord", kind: "mention", title: "Test letter", detail: "A fake message from Settings", severity: .info, at: now)
        case .factory: e = OfficeEvent(source: "n8n", kind: "run", title: "Test run", detail: "A fake event from Settings", severity: Bool.random() ? .good : .urgent, at: now)
        case .board: e = OfficeEvent(source: "board", kind: "reminder", title: "Test reminder", detail: "A fake note from Settings (gremlet office clear \"Test reminder\")", severity: .info, at: now)
        case .farm: e = OfficeEvent(source: "farm", kind: "test", title: "Test lap", detail: "A fake trade from Settings (not counted)", amount: Double.random(in: -60...60).rounded(), severity: .info, at: now)
        }
        if let r = office.receive(e, now: now) { react(r) } else { NSSound.beep() }
    }

    // MARK: Settings window

    @objc func showSettings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 900), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Back Office"
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        refreshWindow(force: true)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func refreshWindow(force: Bool = false) {
        guard let w = window, force || w.isVisible else { return }
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        func label(_ s: String, bold: Bool = false, small: Bool = false, color: NSColor = .labelColor) -> NSTextField {
            let t = NSTextField(wrappingLabelWithString: s)
            t.font = bold ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: small ? 11 : 12)
            t.textColor = color; t.preferredMaxLayoutWidth = 480
            return t
        }
        let on = NSButton(checkboxWithTitle: "Back Office on (the building in the bottom-right corner, and the door below)", target: self, action: #selector(toggleOn(_:)))
        on.state = enabled ? .on : .off
        stack.addArrangedSubview(on)
        let top = NSStackView(); top.orientation = .horizontal; top.spacing = 8
        for (title, sel) in [("Open the Back Office", #selector(showOffice)), ("Today's Report Card", #selector(saveReport))] {
            let b = NSButton(title: title, target: self, action: sel); b.bezelStyle = .rounded; top.addArrangedSubview(b)
        }
        stack.addArrangedSubview(top)
        stack.addArrangedSubview(label("Rooms (all built; each one wakes up when its events arrive)", bold: true))
        for room in OfficeRoom.allCases {
            let row = NSStackView(); row.orientation = .horizontal; row.spacing = 8
            let box = NSButton(checkboxWithTitle: room.title + (room.built ? "" : " (coming next)"), target: self, action: #selector(toggleRoom(_:)))
            box.identifier = NSUserInterfaceItemIdentifier(room.rawValue)
            box.state = office.rooms.contains(room) ? .on : .off
            box.isEnabled = room.built
            box.toolTip = room.blurb
            row.addArrangedSubview(box)
            if room.built {
                let t = NSButton(title: "Test", target: self, action: #selector(test(_:)))
                t.identifier = NSUserInterfaceItemIdentifier(room.rawValue); t.controlSize = .small; t.bezelStyle = .rounded
                row.addArrangedSubview(t)
            }
            stack.addArrangedSubview(row)
            let how = label(room.howTo, small: true, color: .secondaryLabelColor)
            how.font = .monospacedSystemFont(ofSize: 9.5, weight: .regular)
            stack.addArrangedSubview(how)
        }
        stack.addArrangedSubview(label("The door", bold: true))
        let state = server.listening ? "Open on http://127.0.0.1:\(OfficeServer.defaultPort)/event (this Mac only)." : enabled ? "Closed: \(server.failure ?? "starting…")" : "Closed (Back Office is off)."
        stack.addArrangedSubview(label(state, small: true, color: server.listening ? .systemGreen : .secondaryLabelColor))
        stack.addArrangedSubview(label("Any script, bot or n8n workflow can report an event with one request. Send the local secret in an X-Office-Secret header:", small: true))
        let example = label("curl -X POST http://127.0.0.1:7777/event -H 'X-Office-Secret: …' \\\n  -d '{\"source\":\"n8n\",\"title\":\"Nightly sync finished\",\"severity\":\"good\"}'", small: true, color: .secondaryLabelColor)
        example.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        stack.addArrangedSubview(example)
        let row = NSStackView(); row.orientation = .horizontal; row.spacing = 8
        let copy = NSButton(title: "Copy Secret", target: self, action: #selector(copySecret)); copy.bezelStyle = .rounded
        let fresh = NSButton(title: "Make a New Secret", target: self, action: #selector(newSecret)); fresh.bezelStyle = .rounded
        row.addArrangedSubview(copy); row.addArrangedSubview(fresh)
        stack.addArrangedSubview(row)
        stack.addArrangedSubview(label("severity: info = a small animation · good = + a sparkle · warn = the room's lantern lights · urgent = a Gremlet walks to the edge of the screen holding a sign.", small: true, color: .secondaryLabelColor))
        let notify = NSButton(checkboxWithTitle: "Also send a macOS notification for urgent events", target: self, action: #selector(toggleNotify(_:)))
        notify.state = notifyUrgent ? .on : .off
        stack.addArrangedSubview(notify)
        stack.addArrangedSubview(label("Discord (Post Office)", bold: true))
        let dstate: String
        switch discord.state {
        case .off: dstate = discord.token == nil ? "Not set up yet: paste your bot's token below." : "Off."
        case .connecting: dstate = "Connecting…"
        case .connected(let n): dstate = "Listening as \(n) (never posts)."
        case .failed(let why): dstate = "Not connected: \(why)"
        }
        stack.addArrangedSubview(label(dstate, small: true, color: { if case .connected = discord.state { return .systemGreen }; return .secondaryLabelColor }()))
        let drow = NSStackView(); drow.orientation = .horizontal; drow.spacing = 6
        let tok = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 210, height: 22)); tok.placeholderString = discord.token == nil ? "Bot token" : "Bot token (saved)"
        tok.widthAnchor.constraint(equalToConstant: 210).isActive = true; tok.identifier = NSUserInterfaceItemIdentifier("discordToken")
        let uid = NSTextField(frame: NSRect(x: 0, y: 0, width: 150, height: 22)); uid.placeholderString = "Your user ID (optional, found automatically)"; uid.stringValue = discord.userID ?? ""
        uid.widthAnchor.constraint(equalToConstant: 150).isActive = true; uid.identifier = NSUserInterfaceItemIdentifier("discordUser")
        let save = NSButton(title: "Save & Connect", target: self, action: #selector(saveDiscord(_:))); save.bezelStyle = .rounded
        drow.addArrangedSubview(tok); drow.addArrangedSubview(uid); drow.addArrangedSubview(save)
        stack.addArrangedSubview(drow)
        let paste = NSButton(title: "Paste Token from Clipboard & Connect", target: self, action: #selector(pasteDiscord(_:))); paste.bezelStyle = .rounded
        stack.addArrangedSubview(paste)
        let every = NSButton(checkboxWithTitle: "Every message in my servers (not only mentions of me and DMs)", target: self, action: #selector(toggleEverything(_:)))
        every.state = discord.everything ? .on : .off
        stack.addArrangedSubview(every)
        stack.addArrangedSubview(label("Make the bot: discord.com/developers → New Application → Bot → Reset Token (copy it) and switch on Message Content Intent → OAuth2 → URL Generator: scope \"bot\", permission \"Read Message History\" + \"View Channels\" → open the link and add it to your server. Your user ID: Discord Settings → Advanced → Developer Mode on, then right-click your name → Copy User ID.", small: true, color: .secondaryLabelColor))
        stack.addArrangedSubview(label("Keys", bold: true))
        stack.addArrangedSubview(label("Connected, read-only: the Railroad reads ~/Desktop/amazon listings/system/data (sales and orders), the Aquarium reads the crypto bot's snapshot and PredictionBot's database, the Notice Board reads every project's STATUS.md. No keys needed for those; the Discord token is the only one, kept in a private file on this Mac (not in the repo).", small: true, color: .secondaryLabelColor))
        let today = office.today(now: Date().timeIntervalSince1970)
        stack.addArrangedSubview(label("Today: \(today.count) event\(today.count == 1 ? "" : "s") · kept 7 days" + (demo ? " · demo mode (nothing saved)" : ""), small: true, color: .secondaryLabelColor))
        w.contentView = stack
    }

    @objc private func toggleOn(_ b: NSButton) { enabled = b.state == .on }
    @objc private func toggleEverything(_ b: NSButton) { UserDefaults.standard.set(b.state == .on, forKey: "discord.everything") }
    /// Paste never worked in the token box (no Edit menu): this takes the token straight from the clipboard.
    @objc private func pasteDiscord(_ sender: NSButton) {
        let tok = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard tok.split(separator: ".").count == 3, !tok.contains(" ") else {
            sender.title = "Clipboard isn't a bot token: copy it again"; return
        }
        Secrets.set(tok, for: "discord.token")
        discord.stop(); if enabled { discord.start() }
        refreshWindow()
    }
    @objc private func saveDiscord(_ sender: NSButton) {
        func field(_ id: String) -> NSTextField? {
            var stack: [NSView] = [window?.contentView].compactMap { $0 }
            while let v = stack.popLast() { if let f = v as? NSTextField, f.identifier?.rawValue == id { return f }; stack += v.subviews }
            return nil
        }
        let tok = field("discordToken")?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let uid = field("discordUser")?.stringValue.filter(\.isNumber) ?? ""
        if !tok.isEmpty { Secrets.set(tok, for: "discord.token") }
        UserDefaults.standard.set(uid, forKey: "discord.user")
        discord.stop(); if enabled { discord.start() }
        refreshWindow()
    }
    @objc private func toggleNotify(_ b: NSButton) { notifyUrgent = b.state == .on }
    @objc private func toggleRoom(_ b: NSButton) {
        guard let room = OfficeRoom(rawValue: b.identifier?.rawValue ?? "") else { return }
        if b.state == .on { office.rooms.insert(room) } else { office.rooms.remove(room) }
        UserDefaults.standard.set(office.rooms.map(\.rawValue), forKey: "office.rooms")
    }
    @objc private func copySecret() {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(secret, forType: .string)
    }
    @objc private func newSecret() {
        let s = NoteSeal.newSecret(); Secrets.set(s, for: "office.secret"); secretValue = s
        copySecret()
        refreshWindow()
    }
}
