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
    private var demoN = 0
    private(set) var lastSelfTest = ""
    let demo = CommandLine.arguments.contains("--office-demo")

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
    private lazy var secretValue: String? = Keychain.get("office.secret")
    var secret: String {
        if let s = secretValue { return s }
        let s = NoteSeal.newSecret(); Keychain.set(s, for: "office.secret"); secretValue = s; return s
    }

    init(world: World, overlay: OverlayController) {
        self.world = world
        self.overlay = overlay
        super.init()
        if let saved = UserDefaults.standard.array(forKey: "office.rooms") as? [String] { office.rooms = Set(saved.compactMap(OfficeRoom.init)) }
        if !demo, let d = try? Data(contentsOf: OfficeController.logURL) { office.loadLog(d, now: Date().timeIntervalSince1970) }
        renderer = OfficeRenderer(overlay: overlay, world: world, office: office)
        renderer.visible = { [weak self] in self?.enabled ?? false }
        server = OfficeServer(secret: { [weak self] in self?.secret }, onEvent: { [weak self] body in self?.door(body) ?? (409, "{}") })
        server.onState = { [weak self] in self?.refreshWindow() }
        apply()
        if demo { startDemo() }
    }

    private func apply() {
        if enabled { server.start() } else { server.stop() }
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

    /// A Claude session changed state (ClaudeBuddy, via the app).
    func claudeState(session: String, project: String, state: TerrariumStatus.State?, at now: Double) {
        guard enabled, !demo else { return }
        if let r = office.claudeState(session: session, project: project, state: state, now: now) { react(r); save() }
    }

    private func react(_ r: OfficeReaction) {
        renderer.show(r)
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
        demoTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Date().timeIntervalSince1970
            self.demoN += 1
            switch self.demoN % 6 {
            case 2: if let r = self.office.claudeState(session: "demo-2", project: "PhotoToPart", state: .waiting, now: now) { self.react(r) }
            case 4: if let r = self.office.claudeState(session: "demo-1", project: "Gremlets", state: .done, now: now) { self.react(r) }
            case 5:
                self.office.claudeState(session: "demo-1", project: "Gremlets", state: .thinking, now: now)
                self.office.claudeState(session: "demo-2", project: "PhotoToPart", state: .thinking, now: now)
                self.office.douse(.workshop)
            default:
                if let r = self.office.receive(Office.demoEvent(self.demoN, now: now), now: now) { self.react(r) }
            }
        }
    }

    /// Settings → Test: a fake event for that room.
    @objc private func test(_ sender: NSButton) {
        guard let room = OfficeRoom(rawValue: sender.identifier?.rawValue ?? "") else { return }
        let now = Date().timeIntervalSince1970
        let sev: OfficeEvent.Severity = [.info, .good, .warn, .urgent][Int.random(in: 0..<4)]
        let e = OfficeEvent(source: room == .workshop ? "claude" : room.rawValue, kind: "test", title: "Test: \(room.title) (\(sev.rawValue))", detail: "A fake event from Settings", severity: sev, at: now)
        if let r = office.receive(e, now: now) { react(r) } else { NSSound.beep() }
    }

    // MARK: Settings window

    @objc func showSettings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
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
        stack.addArrangedSubview(label("Rooms", bold: true))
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
        stack.addArrangedSubview(label("Keys", bold: true))
        stack.addArrangedSubview(label("None needed yet: the Workshop reads Claude Code from this Mac. Rooms that need a key will ask for it here, and it goes in the Keychain.", small: true, color: .secondaryLabelColor))
        let today = office.today(now: Date().timeIntervalSince1970)
        stack.addArrangedSubview(label("Today: \(today.count) event\(today.count == 1 ? "" : "s") · kept 7 days" + (demo ? " · demo mode (nothing saved)" : ""), small: true, color: .secondaryLabelColor))
        w.contentView = stack
    }

    @objc private func toggleOn(_ b: NSButton) { enabled = b.state == .on }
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
        let s = NoteSeal.newSecret(); Keychain.set(s, for: "office.secret"); secretValue = s
        copySecret()
        refreshWindow()
    }
}
