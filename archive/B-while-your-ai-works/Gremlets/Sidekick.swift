import AppKit
import Carbon.HIToolbox
import Network
import GremletsCore

/// Sidekick: a Gremlet does a task on the Mac for you while you watch. Claude Code (headless, your own plan) sees the
/// screen through screenshots and the front window's controls, and acts only through the tools below. A Gremlet
/// flies to each spot before it clicks, a pill at the top says what it's doing, and you can stop it any time with
/// Esc, the Stop button, or by clicking the Gremlet. It asks before sending, buying or deleting anything, and it never
/// types into password fields.
final class Sidekick {
    struct Hooks {
        var gremlet: () -> (name: String, species: LoadedSpecies)?
        var say: (String) -> Void
        var finished: (_ task: String, _ summary: String) -> Void
    }

    private let hooks: Hooks
    private let runner = ClaudeRunner()
    private var bridge: SidekickBridge?
    private var puppet: SidekickPuppet?
    private var pill: SidekickPill?
    private var monitors: [Any] = []
    private var deadline: Timer?
    private var task = ""
    private var steps = 0
    private var summary: String?
    private var lastShot: SidekickFrame?
    private var lastControls: [ScreenReader.Control] = []
    private var pendingAsk: ((Bool) -> Void)?
    /// Marks the clicks and keys we post ourselves, so they're never mistaken for the user's.
    static let ours: Int64 = 0x4752_4D53

    init(hooks: Hooks) { self.hooks = hooks }

    var isRunning: Bool { bridge != nil }

    // MARK: Starting and stopping

    func start(_ task: String) {
        let t = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard !isRunning else { hooks.say("I'm already on a task. Press Esc to stop it first."); return }
        guard #available(macOS 14, *) else { hooks.say("Sidekick needs macOS 14 (Sonoma) or newer."); return }
        guard ScreenReader.canRead else {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            hooks.say("To work your Mac I need Accessibility. Turn on Gremlets in System Settings → Privacy & Security → Accessibility, then try again.")
            return
        }
        guard ScreenReader.canSee else {
            _ = CGRequestScreenCaptureAccess()
            hooks.say("To see the screen I need Screen Recording. Turn on Gremlets in System Settings → Privacy & Security → Screen Recording, then try again.")
            return
        }
        guard ClaudeRunner.binary != nil else { hooks.say("Sidekick runs on Claude Code. Install it from claude.com/claude-code and sign in once."); return }

        self.task = t
        steps = 0; summary = nil; lastShot = nil; lastControls = []
        let token = UUID().uuidString
        let b = SidekickBridge(token: token) { [weak self] tool, args, reply in
            guard let self else { reply(["error": "Sidekick has stopped."]); return }
            self.handle(tool, args, reply: reply)
        }
        guard let port = b.start() else { hooks.say("Sidekick couldn't start (no local port)."); return }
        bridge = b

        let folder = ClaudeRunner.workFolder
        let script = folder.appendingPathComponent("sidekick-mcp.py")
        try? SidekickBridge.script.write(to: script, atomically: true, encoding: .utf8)
        let config: [String: Any] = ["mcpServers": ["sidekick": [
            "command": "/usr/bin/python3", "args": [script.path],
            "env": ["SIDEKICK_PORT": "\(port)", "SIDEKICK_TOKEN": token]]]]
        let configURL = folder.appendingPathComponent("sidekick-mcp.json")
        if let data = try? JSONSerialization.data(withJSONObject: config) { try? data.write(to: configURL, options: .atomic) }
        // Readable only by this user: the token lets whatever holds it drive the Mac while a run is going.
        for u in [script, configURL] { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path) }

        showChrome()
        pill?.set("Getting started…")
        let args = ["-p", "--model", "sonnet", "--tools", "", "--strict-mcp-config", "--mcp-config", configURL.path,
                    "--allowedTools", "mcp__sidekick", "--setting-sources", "project", "--no-session-persistence",
                    "--system-prompt", SidekickBrief.system(now: Date())]
        runner.stream(args, stdin: "The user's task: \(t)", env: [:], timeout: SidekickBrief.maxMinutes * 60, event: { [weak self] e in
            self?.event(e)
        }, done: { [weak self] _, failure in
            self?.ended(failure?.description)
        })
    }

    /// Stops the run now (Esc, Stop, or a click on the Gremlet).
    func stop(_ why: String = "Stopped.") {
        guard isRunning else { return }
        summary = summary ?? why
        pendingAsk?(false); pendingAsk = nil
        runner.stop()
        ended(nil)
    }

    private func ended(_ failure: String?) {
        guard isRunning else { return }
        bridge?.stop(); bridge = nil
        deadline?.invalidate(); deadline = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        pendingAsk?(false); pendingAsk = nil
        let text = summary ?? failure ?? "Done."
        pill?.set(text, finished: true)
        puppet?.celebrate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            guard let self, !self.isRunning else { return }
            self.pill?.close(); self.pill = nil
            self.puppet?.close(); self.puppet = nil
        }
        hooks.finished(task, text)
    }

    private func showChrome() {
        pill?.close(); puppet?.close()
        let p = SidekickPill(stop: { [weak self] in self?.stop() }, answer: { [weak self] yes in
            self?.pendingAsk?(yes); self?.pendingAsk = nil
        })
        pill = p
        if let g = hooks.gremlet() {
            puppet = SidekickPuppet(species: g.species, tapped: { [weak self] in self?.stop() })
            p.name = g.name
        }
        // Esc anywhere stops it (ours aren't Esc, but check the mark anyway).
        let esc: (NSEvent) -> Void = { [weak self] e in
            guard e.keyCode == UInt16(kVK_Escape), e.cgEvent?.getIntegerValueField(.eventSourceUserData) != Sidekick.ours else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: esc) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in esc(e); return e }) { monitors.append(l) }
        deadline = Timer.scheduledTimer(withTimeInterval: SidekickBrief.maxMinutes * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop("Out of time, so I stopped (Sidekick runs are capped at \(Int(SidekickBrief.maxMinutes)) minutes).") }
        }
    }

    /// Claude's own words between tool calls show in the pill too.
    private func event(_ e: [String: Any]) {
        guard e["type"] as? String == "assistant", let msg = e["message"] as? [String: Any],
              let content = msg["content"] as? [[String: Any]] else { return }
        for c in content where c["type"] as? String == "text" {
            if let t = (c["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                pill?.set(DeskText.clip(t.replacingOccurrences(of: "\n", with: " "), 140))
            }
        }
    }

    // MARK: Tools

    private func handle(_ tool: String, _ a: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        let acts: Set<String> = ["click", "type", "key", "scroll", "open_app"]
        if acts.contains(tool) {
            steps += 1
            if steps > SidekickBrief.maxSteps {
                reply(["error": "Out of steps (\(SidekickBrief.maxSteps)). Call finish and say how far you got."]); return
            }
        }
        switch tool {
        case "look": look(reply)
        case "click": click(a, reply)
        case "type": type(a, reply)
        case "key": key(a, reply)
        case "scroll": scroll(a, reply)
        case "open_app": openApp(a, reply)
        case "progress":
            let t = DeskText.clip((a["text"] as? String) ?? "", 120)
            pill?.set(t); puppet?.hop()
            reply(["text": "ok"])
        case "ask_user": ask(a, reply)
        case "finish":
            summary = DeskText.clip((a["summary"] as? String) ?? "Done.", 400)
            reply(["text": "Thanks. You can stop now."])
        default: reply(["error": "Unknown tool \(tool)."])
        }
    }

    private func look(_ reply: @escaping ([String: Any]) -> Void) {
        guard #available(macOS 14, *) else { reply(["error": "Needs macOS 14."]); return }
        Task { @MainActor in
            guard let (img, frame) = await ScreenReader.screenshot(), let jpeg = ScreenReader.png(img) else {
                reply(["error": "Couldn't take a screenshot. Screen Recording may be off for Gremlets."]); return
            }
            let c = ScreenReader.controls(limit: 120)
            lastShot = frame
            lastControls = c.items
            var lines = ["Front app: \(c.app)" + (c.window.map { ", window \"\($0)\"" } ?? ""),
                         "Screenshot is \(frame.shot.w)x\(frame.shot.h); x,y for click/scroll are in its pixels."]
            if ScreenReader.focusIsSecure() { lines.append("The focused field is a password field: don't type into it, ask the user.") }
            if c.items.isEmpty {
                lines.append("No controls listed for this window; use x,y from the screenshot.")
            } else {
                lines.append("Controls (id, role, label, centre x,y):")
                for it in c.items {
                    let p = frame.picture(x: it.frame.midX, y: it.frame.midY)
                    lines.append("\(it.id) \(it.role) \"\(it.label)\" \(p.x),\(p.y)")
                }
            }
            reply(["text": lines.joined(separator: "\n"), "image": jpeg.base64EncodedString()])
        }
    }

    /// Where a click or scroll lands, on screen (top-left origin), from a control id or screenshot x,y.
    private func target(_ a: [String: Any]) -> (CGPoint, String)? {
        if let id = (a["id"] as? NSNumber)?.intValue, let c = lastControls.first(where: { $0.id == id }) {
            return (CGPoint(x: c.frame.midX, y: c.frame.midY), c.label.isEmpty ? c.role : "\"\(c.label)\"")
        }
        if let x = (a["x"] as? NSNumber)?.doubleValue, let y = (a["y"] as? NSNumber)?.doubleValue,
           let f = lastShot, let p = f.screen(x: x, y: y) {
            return (CGPoint(x: p.x, y: p.y), "\(Int(x)),\(Int(y))")
        }
        return nil
    }

    private func click(_ a: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        guard let (pt, what) = target(a) else {
            reply(["error": lastShot == nil ? "Call look first." : "Give a control id from the last look, or x,y inside the screenshot."]); return
        }
        let double = (a["double"] as? Bool) ?? false
        let right = (a["right"] as? Bool) ?? false
        pill?.set("Clicking \(what)")
        fly(to: pt) {
            Self.click(at: pt, right: right, count: double ? 2 : 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { reply(["text": "Clicked \(what). Look again to see what changed."]) }
        }
    }

    private func type(_ a: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        let text = (a["text"] as? String) ?? ""
        guard !text.isEmpty else { reply(["error": "Nothing to type."]); return }
        if ScreenReader.focusIsSecure() {
            reply(["error": "That's a password field. Ask the user to type it themselves (ask_user), then carry on."]); return
        }
        pill?.set("Typing \(DeskText.clip(text.replacingOccurrences(of: "\n", with: " "), 50))")
        puppet?.hop()
        Self.type(text) { reply(["text": "Typed \(text.count) characters."]) }
    }

    private func key(_ a: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        let raw = (a["keys"] as? String) ?? ""
        guard let combo = SidekickKeys.parse(raw) else { reply(["error": "I don't know the key \"\(raw)\". Use names like cmd+s, return, tab, esc, down."]); return }
        if let no = SidekickKeys.refused(combo) { reply(["error": no]); return }
        pill?.set("Pressing \(raw)")
        Self.press(combo)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { reply(["text": "Pressed \(raw)."]) }
    }

    private func scroll(_ a: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        let dir = ((a["direction"] as? String) ?? "down").lowercased()
        let amount = max(1, min(20, (a["amount"] as? NSNumber)?.intValue ?? 5))
        let go = {
            let lines = Int32(amount * 3)
            let (dy, dx): (Int32, Int32) = switch dir {
            case "up": (lines, 0)
            case "left": (0, lines)
            case "right": (0, -lines)
            default: (-lines, 0)
            }
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
            e?.setIntegerValueField(.eventSourceUserData, value: Sidekick.ours)
            e?.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { reply(["text": "Scrolled \(dir)."]) }
        }
        pill?.set("Scrolling \(dir)")
        if let (pt, _) = target(a) {
            fly(to: pt) { Self.move(to: pt); go() }
        } else { go() }
    }

    private func openApp(_ a: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        let name = ((a["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { reply(["error": "Give an app name, like Numbers or Safari."]); return }
        let blocked = ["system settings", "system preferences", "terminal", "keychain access", "iterm", "script editor"]
        if blocked.contains(name.lowercased()) { reply(["error": "Sidekick doesn't open \(name). Ask the user to do that part."]); return }
        pill?.set("Opening \(name)")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", name]
        p.terminationHandler = { proc in
            let ok = proc.terminationStatus == 0
            DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 1.2 : 0)) {
                reply(ok ? ["text": "Opened \(name). Look to see it."] : ["error": "There's no app called \(name)."])
            }
        }
        do { try p.run() } catch { reply(["error": "Couldn't open \(name)."]) }
    }

    private func ask(_ a: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        let q = DeskText.clip((a["question"] as? String) ?? "Go ahead?", 300)
        pendingAsk?(false)
        NSSound(named: "Tink")?.play()
        pill?.ask(q)
        puppet?.hop()
        pendingAsk = { [weak self] yes in
            self?.pill?.set(yes ? "Going ahead." : "Okay, not doing that.")
            reply(["text": yes ? "The user said yes." : "The user said no. Don't do it; finish or try another way they'd be happy with."])
        }
    }

    // MARK: Moving the Gremlet and posting input

    private func fly(to pt: CGPoint, then: @escaping () -> Void) {
        guard let puppet else { then(); return }
        puppet.fly(to: pt, then: then)
    }

    private static func post(_ e: CGEvent?) {
        e?.setIntegerValueField(.eventSourceUserData, value: ours)
        e?.post(tap: .cghidEventTap)
    }

    static func move(to pt: CGPoint) {
        post(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left))
    }

    static func click(at pt: CGPoint, right: Bool, count: Int) {
        move(to: pt)
        let (downT, upT, button): (CGEventType, CGEventType, CGMouseButton) = right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
        for n in 1...count {
            let d = CGEvent(mouseEventSource: nil, mouseType: downT, mouseCursorPosition: pt, mouseButton: button)
            let u = CGEvent(mouseEventSource: nil, mouseType: upT, mouseCursorPosition: pt, mouseButton: button)
            d?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
            u?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
            post(d); post(u)
        }
    }

    static func press(_ c: SidekickKeys.Combo) {
        var flags: CGEventFlags = []
        if c.command { flags.insert(.maskCommand) }
        if c.shift { flags.insert(.maskShift) }
        if c.option { flags.insert(.maskAlternate) }
        if c.control { flags.insert(.maskControl) }
        let d = CGEvent(keyboardEventSource: nil, virtualKey: c.key, keyDown: true)
        let u = CGEvent(keyboardEventSource: nil, virtualKey: c.key, keyDown: false)
        d?.flags = flags; u?.flags = flags
        post(d); post(u)
    }

    /// Types text a few characters at a time (newlines press Return), then calls back.
    static func type(_ text: String, done: @escaping () -> Void) {
        var parts: [String] = []
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if i > 0 { parts.append("\n") }
            var s = Substring(line)
            while !s.isEmpty { parts.append(String(s.prefix(16))); s = s.dropFirst(16) }
        }
        func next(_ i: Int) {
            guard i < parts.count else { done(); return }
            let p = parts[i]
            if p == "\n" {
                press(SidekickKeys.Combo(key: UInt16(kVK_Return)))
            } else {
                let units = Array(p.utf16)
                let d = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
                let u = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
                d?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                u?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(d); post(u)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { next(i + 1) }
        }
        next(0)
    }
}

// MARK: - The Gremlet that does the clicking

/// A Gremlet in its own little window that flies to each spot before a click. Clicking it stops the run.
final class SidekickPuppet {
    private let window: NSPanel
    private let view: PuppetView
    private let species: LoadedSpecies
    private var timer: Timer?
    private var start = Date()
    private var mode = "idle"
    private var facingLeft = false
    private let size: CGSize

    init(species: LoadedSpecies, tapped: @escaping () -> Void) {
        self.species = species
        let s = max(2, species.info.scale)
        size = CGSize(width: Double(species.info.frameWidth) * s, height: Double(species.info.frameHeight) * s)
        window = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        view = PuppetView(frame: NSRect(origin: .zero, size: size))
        view.tapped = tapped
        window.contentView = view
        // Start next to the mouse.
        let m = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: m.x + 24, y: m.y - size.height - 8))
        window.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        tick()
    }

    private func tick() {
        let t = Date().timeIntervalSince(start)
        let name = species.info.animations[mode] != nil ? mode : "idle"
        let i = species.info.frame(name, at: t)
        guard i < species.frames.count else { return }
        view.image = species.frames[i]
        view.mirrored = facingLeft
        view.needsDisplay = true
    }

    private func set(_ m: String) { if mode != m { mode = m; start = Date() } }

    /// Flies so the Gremlet's feet land just beside `pt` (screen coordinates, top-left origin), then calls back.
    func fly(to pt: CGPoint, then: @escaping () -> Void) {
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        let cocoa = NSPoint(x: pt.x, y: screenH - pt.y)
        let dest = NSPoint(x: cocoa.x + 6, y: cocoa.y - size.height + 4)
        let from = window.frame.origin
        let dist = hypot(dest.x - from.x, dest.y - from.y)
        if dist < 4 { then(); return }
        facingLeft = dest.x < from.x
        set(species.info.animations["jump"] != nil ? "jump" : "walk")
        let duration = min(0.8, max(0.25, Double(dist) / 1800))
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrameOrigin(dest)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.set("idle")
                then()
            }
        })
    }

    func hop() {
        set(species.info.animations["jump"] != nil ? "jump" : "idle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.set("idle") }
    }

    func celebrate() {
        for name in ["dance", "celebrate", "jump"] where species.info.animations[name] != nil { set(name); return }
    }

    func close() {
        timer?.invalidate(); timer = nil
        window.orderOut(nil)
    }
}

private final class PuppetView: NSView {
    var image: CGImage?
    var mirrored = false
    var tapped: () -> Void = {}
    override func draw(_ dirtyRect: NSRect) {
        guard let img = image, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .none
        if mirrored { ctx.translateBy(x: bounds.width, y: 0); ctx.scaleBy(x: -1, y: 1) }
        ctx.draw(img, in: bounds)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { tapped() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

// MARK: - The pill at the top of the screen

/// Says what the Gremlet is doing, with Stop; turns into Yes / No when it asks before something big.
final class SidekickPill {
    private let window: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let stopButton: NSButton
    private let yes: NSButton
    private let no: NSButton
    var name = "Your Gremlet"

    init(stop: @escaping () -> Void, answer: @escaping (Bool) -> Void) {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 44), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .screenSaver
        window.hasShadow = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let bg = NSVisualEffectView(frame: window.contentRect(forFrameRect: window.frame))
        bg.material = .hudWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 22
        bg.layer?.masksToBounds = true
        window.contentView = bg

        stopButton = ClosureButton(title: "Stop (esc)", action: stop)
        yes = ClosureButton(title: "Yes, go ahead", action: { answer(true) })
        no = ClosureButton(title: "No", action: { answer(false) })
        yes.keyEquivalent = "\r"
        for b in [stopButton, yes, no] { b.bezelStyle = .rounded; b.controlSize = .small }
        yes.isHidden = true; no.isHidden = true

        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 2
        let dot = NSImageView(image: NSImage(systemSymbolName: "cursorarrow.motionlines", accessibilityDescription: nil) ?? NSImage())
        dot.contentTintColor = .controlAccentColor
        let row = NSStackView(views: [dot, label, no, yes, stopButton])
        row.orientation = .horizontal
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bg.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: bg.leadingAnchor), row.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            row.topAnchor.constraint(equalTo: bg.topAnchor), row.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
        ])
        place(height: 44)
        window.orderFrontRegardless()
    }

    private func place(height: CGFloat) {
        guard let s = NSScreen.main?.visibleFrame else { return }
        window.setFrame(NSRect(x: s.midX - 280, y: s.maxY - height - 8, width: 560, height: height), display: true)
    }

    func set(_ text: String, finished: Bool = false) {
        label.stringValue = finished ? text : "\(name): \(text)"
        yes.isHidden = true; no.isHidden = true
        stopButton.isHidden = finished
        place(height: text.count > 60 ? 60 : 44)
    }

    func ask(_ q: String) {
        label.stringValue = "\(name) asks: \(q)"
        yes.isHidden = false; no.isHidden = false
        place(height: 60)
        window.makeKey()
    }

    func close() { window.orderOut(nil) }
}

private final class ClosureButton: NSButton {
    private var run: () -> Void = {}
    convenience init(title: String, action: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        run = action
        target = self
        self.action = #selector(fire)
    }
    @objc private func fire() { run() }
}

// MARK: - The bridge Claude's tools talk to

/// A tiny HTTP endpoint on 127.0.0.1 (a random port, for one run) that the Sidekick MCP script calls. Every request
/// needs the run's token. Answers can take as long as they need (ask_user waits for you).
final class SidekickBridge: @unchecked Sendable {
    typealias Handler = @MainActor (_ tool: String, _ args: [String: Any], _ reply: @escaping ([String: Any]) -> Void) -> Void
    private let token: String
    private let handler: Handler
    private var listener: NWListener?

    init(token: String, handler: @escaping Handler) {
        self.token = token
        self.handler = handler
    }

    /// Starts listening and returns the port.
    func start() -> UInt16? {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: params) else { return nil }
        l.newConnectionHandler = { [weak self] c in
            c.start(queue: .main)
            self?.read(c, Data())
        }
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { s in
            switch s { case .ready, .failed, .cancelled: ready.signal(); default: break }
        }
        l.start(queue: .global())
        _ = ready.wait(timeout: .now() + 2)
        listener = l
        return l.port?.rawValue
    }

    func stop() { listener?.cancel(); listener = nil }

    private func read(_ c: NWConnection, _ got: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { c.cancel(); return }
            var all = got
            if let data { all.append(data) }
            if let (head, body) = Self.split(all) {
                let length = Int(Self.header("content-length", in: head) ?? "0") ?? 0
                if body.count >= length {
                    self.answer(c, head: head, body: body.prefix(length)); return
                }
            }
            if complete || error != nil || all.count > 1_000_000 { c.cancel(); return }
            self.read(c, all)
        }
    }

    private static func split(_ d: Data) -> (String, Data)? {
        guard let r = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        return (String(decoding: d[..<r.lowerBound], as: UTF8.self), d[r.upperBound...])
    }

    private static func header(_ name: String, in head: String) -> String? {
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].lowercased() == name { return parts[1].trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    private func answer(_ c: NWConnection, head: String, body: Data) {
        let send: ([String: Any], Int) -> Void = { obj, status in
            let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
            let h = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Forbidden")\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
            c.send(content: Data(h.utf8) + data, completion: .contentProcessed { _ in c.cancel() })
        }
        let first = head.components(separatedBy: "\r\n").first ?? ""
        guard first.hasPrefix("POST /tool "), Self.header("x-sidekick-token", in: head) == token,
              let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let tool = obj["tool"] as? String else {
            send(["error": "forbidden"], 403); return
        }
        let args = obj["args"] as? [String: Any] ?? [:]
        let h = handler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                var sent = false
                h(tool, args) { r in
                    guard !sent else { return }
                    sent = true
                    send(r, 200)
                }
            }
        }
    }

    /// The MCP server Claude Code starts for a Sidekick run (standard library Python, stdio JSON-RPC).
    static let script = #"""
#!/usr/bin/env python3
"""Sidekick tools for one Gremlets run. Talks only to the Gremlets app on 127.0.0.1 with the run's token."""
import json, os, sys, urllib.request

PORT = os.environ.get("SIDEKICK_PORT", "0")
TOKEN = os.environ.get("SIDEKICK_TOKEN", "")

def obj(props, req=()):
    return {"type": "object", "properties": props, "required": list(req)}

TOOLS = [
    {"name": "look", "description": "Take a screenshot of the screen and list the front window's controls (id, role, label, centre x,y in screenshot pixels). Call before acting and after anything that changes the screen.", "inputSchema": obj({})},
    {"name": "click", "description": "Click a control by id (from the last look), or at x,y in the last screenshot's pixels.", "inputSchema": obj({"id": {"type": "integer"}, "x": {"type": "number"}, "y": {"type": "number"}, "double": {"type": "boolean"}, "right": {"type": "boolean"}})},
    {"name": "type", "description": "Type text into the focused field. A newline presses Return. Never for passwords.", "inputSchema": obj({"text": {"type": "string", "maxLength": 4000}}, ["text"])},
    {"name": "key", "description": "Press a key or shortcut, e.g. cmd+n, cmd+shift+s, return, tab, esc, down, delete.", "inputSchema": obj({"keys": {"type": "string"}}, ["keys"])},
    {"name": "scroll", "description": "Scroll up, down, left or right, optionally over a control id or x,y.", "inputSchema": obj({"direction": {"type": "string", "enum": ["up", "down", "left", "right"]}, "amount": {"type": "integer", "minimum": 1, "maximum": 20}, "id": {"type": "integer"}, "x": {"type": "number"}, "y": {"type": "number"}}, ["direction"])},
    {"name": "open_app", "description": "Open or bring forward an app by name, e.g. Numbers, Safari, Notes, Mail.", "inputSchema": obj({"name": {"type": "string"}}, ["name"])},
    {"name": "ask_user", "description": "Ask the user a yes/no question and wait. Required before sending, posting, submitting, buying, paying, deleting or anything that can't be undone.", "inputSchema": obj({"question": {"type": "string", "maxLength": 300}}, ["question"])},
    {"name": "progress", "description": "Tell the user in a few plain words what you're doing now.", "inputSchema": obj({"text": {"type": "string", "maxLength": 120}}, ["text"])},
    {"name": "finish", "description": "Say what you did (or why you stopped), in one or two sentences. Call this last.", "inputSchema": obj({"summary": {"type": "string", "maxLength": 400}}, ["summary"])},
]
NAMES = {t["name"] for t in TOOLS}

def call(tool, args):
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/tool", data=json.dumps({"tool": tool, "args": args}).encode(),
                                 headers={"Content-Type": "application/json", "X-Sidekick-Token": TOKEN}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            return json.loads(r.read().decode() or "{}")
    except Exception as e:
        return {"error": f"Gremlets didn't answer ({e.__class__.__name__}). The run may have been stopped; call finish."}

def handle(msg):
    method, mid = msg.get("method"), msg.get("id")
    if method == "initialize":
        return {"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": msg.get("params", {}).get("protocolVersion", "2024-11-05"),
                "capabilities": {"tools": {}}, "serverInfo": {"name": "sidekick", "version": "1.0"}}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": mid, "result": {"tools": TOOLS}}
    if method == "tools/call":
        p = msg.get("params", {})
        name = p.get("name")
        if name not in NAMES:
            return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32602, "message": f"unknown tool {name}"}}
        r = call(name, p.get("arguments") or {})
        content = []
        if r.get("image"):
            content.append({"type": "image", "data": r["image"], "mimeType": "image/jpeg"})
        content.append({"type": "text", "text": r.get("error") or r.get("text") or "ok"})
        return {"jsonrpc": "2.0", "id": mid, "result": {"content": content, "isError": bool(r.get("error"))}}
    if method == "ping":
        return {"jsonrpc": "2.0", "id": mid, "result": {}}
    if mid is None:
        return None
    return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"method not found: {method}"}}

for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        out = handle(json.loads(line))
    except Exception as e:
        out = None
    if out is not None:
        sys.stdout.write(json.dumps(out) + "\n")
        sys.stdout.flush()
"""#
}
