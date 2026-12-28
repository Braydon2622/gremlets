import AppKit
import ApplicationServices
import GremletsCore

/// Puts your words into a chat in the Claude app the way you would: opens that chat, types them in its text box and
/// presses Return. It's the only way in where Claude takes them as yours, and there's one conversation, not two.
///
/// Needs macOS Accessibility. It only ever types into the text box of the very chat you wrote to, only when that box is
/// empty, and presses Return only when the box holds exactly your words. If you switch away meanwhile, it stops.
final class ClaudeBox {
    enum Result: Equatable { case sent, held(String)
        /// Its page wasn't there, so not a letter was typed: safe to try again.
        case missed(String) }
#if DEBUG
    /// The isolated test copy types into a pretend chat page, never into the real Claude.
    static let pretend = ProcessInfo.processInfo.environment["GREMLETS_FAKE_CLAUDE"] != nil
    static let app = pretend ? "test.gremlets.box" : "com.anthropic.claudefordesktop"
#else
    static let pretend = false
    static let app = "com.anthropic.claudefordesktop"
#endif
    static var allowed: Bool { AXIsProcessTrusted() }
    static var locked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }
    /// Seconds since you last pressed a key or clicked.
    static var quiet: Double { min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown), CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)) }
    static func ask() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }

    @discardableResult
    static func open(_ chat: String) -> Bool {
        guard chat.hasPrefix("local_"), chat.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }), let u = URL(string: "claude://claude.ai/epitaxy/\(chat)") else { return false }
        return pretend || NSWorkspace.shared.open(u)
    }

    private let queue = DispatchQueue(label: "gremlets.claudebox", qos: .userInitiated)

    /// `done` is called on the main queue.
    func send(_ text: String, to chat: String, look: Bool = false, done: @escaping (Result) -> Void) {
        let back = NSWorkspace.shared.frontmostApplication
        guard Self.open(chat) else { done(.held("The chat wouldn't open in Claude.")); return }
        queue.async {
            let r = Self.write(text, bundle: Self.app, page: chat, look: look)
            DispatchQueue.main.async {
                // Back to where you were, unless there's something to sort out in Claude.
                if r == .sent, let back, back.bundleIdentifier != Self.app { back.activate(options: []) }
                done(r)
            }
        }
    }

    /// The typing itself: `page` is part of the address of the page the box has to be on.
    static func write(_ text: String, bundle: String, page: String, patience: Double = 30, look: Bool = false) -> Result {
        // Claude goes back to not keeping this up once we're done: it's work for a long chat.
        defer { if let a = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { AXUIElementSetAttributeValue(AXUIElementCreateApplication(a.processIdentifier), "AXManualAccessibility" as CFString, false as CFTypeRef) } }
        let until = Date().addingTimeInterval(patience)
        let began = Date()
        var box: AXUIElement?, pid: pid_t = 0, front = false
        while box == nil, Date() < until {
            Thread.sleep(forTimeInterval: 0.25)
            guard let a = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { continue }
            pid = a.processIdentifier
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                // You went elsewhere while the chat was loading: don't pull you back.
                if front, Date().timeIntervalSince(began) > 3 { return .held("You switched away before the chat had loaded, so it wasn't sent.") }
                // (Opening a link from the background doesn't always bring its app forward.)
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, true as CFTypeRef); continue
            }
            front = true
            box = find(pid, page)
        }
        guard let box else { note(pid, page); return .missed("Claude shows that chat without a text box. Open it to see what it wants, then carry on.") }
        if look { return .held("Found after \(String(format: "%.1f", Date().timeIntervalSince(began))) s, empty: \(empty(box))") }
        let mine = { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && holds(box, page) }
        // Something of yours half-written in there stays yours. This same message, left from an earlier try, only needs its Return.
        let left = ChatDelivery.leftover(text, value(box))
        guard left || empty(box) else { return .held(ChatDelivery.inTheWay(value(box))) }
        if !focused(box) { AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, true as CFTypeRef); Thread.sleep(forTimeInterval: 0.15) }
        guard focused(box), mine() else { return .held("Couldn't get into that chat's text box.") }

        let keys = CGEventSource(stateID: .privateState)
        func press(_ code: CGKeyCode, _ words: String? = nil, shift: Bool = false) {
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: keys, virtualKey: code, keyDown: down) else { continue }
                e.flags = shift ? .maskShift : []
                if let words { let u = Array(words.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
                e.postToPid(pid)
            }
            Thread.sleep(forTimeInterval: 0.006)
        }
        for (i, p) in (left ? [] : ChatDelivery.pieces(text)).enumerated() {
            if i % 8 == 0, !(focused(box) && mine()) { return .held("You switched away while it was being typed, so it wasn't sent.") }
            switch p { case .words(let w): press(0, w); case .newLine: press(36, shift: true) }
        }
        // (A space at the end closes a list of names or commands that would otherwise take the Return.)
        if !left { press(49, " ") }
        let read = Date().addingTimeInterval(4)
        while !ChatDelivery.same(text, value(box)), Date() < read { Thread.sleep(forTimeInterval: 0.1) }
        guard ChatDelivery.same(text, value(box)) else { return .held("The text box in Claude doesn't match what you wrote, so it wasn't sent. It's still there to look at.") }
        guard focused(box), mine() else { return .held("You switched away before it was sent. It's typed in the chat, ready to go.") }
        press(36)
        let gone = Date().addingTimeInterval(4)
        while Date() < gone { Thread.sleep(forTimeInterval: 0.1); if !holds(box, page) || empty(box) { return .sent } }
        return .held("It's typed in the chat, but Claude didn't take it. Press Return there.")
    }

    // MARK: Looking

    /// Why the box wasn't found, for fixing it: kinds and sizes of what's on the page, never any words. Stays on this Mac.
    private static func note(_ pid: pid_t, _ page: String) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var out = ["\(Date()) front: \(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)"]
        func line(_ e: AXUIElement, _ depth: Int) -> String {
            let f = TextBoxFinder.frame(e), u: URL? = attr(e, kAXURLAttribute)
            return "  \(attr(e, kAXRoleAttribute) as String? ?? "?") \(attr(e, kAXSubroleAttribute) as String? ?? "-") deep \(depth) \(f.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "no frame")\(u.map { " \($0.scheme ?? "")://\($0.host ?? "")/\($0.pathComponents.dropFirst().first ?? "") this chat: \($0.absoluteString.contains(page))" } ?? "")"
        }
        if let f: AXUIElement = attr(app, kAXFocusedUIElementAttribute) { out.append("cursor in:" + line(f, 0) + " in this chat: \(holds(f, page))") } else { out.append("cursor in: nothing") }
        let wins: [AXUIElement] = attr(app, kAXWindowsAttribute) ?? []
        out.append("windows: \(wins.count), one in use: \((attr(app, kAXFocusedWindowAttribute) as AXUIElement?) != nil)")
        let started = Date()
        var list = wins.map { ($0, 0) }, next = 0, kinds: [String: Int] = [:]
        while next < list.count, next < 40_000, Date().timeIntervalSince(started) < 12 {
            let (e, d) = list[next]; next += 1
            let role: String = attr(e, kAXRoleAttribute) ?? "?"
            kinds[role, default: 0] += 1
            if d == 0 || ["AXWebArea", kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) { out.append(line(e, d) + " found at \(next), \(String(format: "%.1f", Date().timeIntervalSince(started))) s") }
            if role == kAXStaticTextRole || role == kAXImageRole { continue }
            if let kids: [AXUIElement] = attr(e, kAXChildrenAttribute) { list += kids.map { ($0, d + 1) } }
        }
        out.append("looked at \(next) of \(list.count) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s: \(kinds.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/Agents")
        try? out.joined(separator: "\n").write(to: dir.appendingPathComponent("claude-box.txt"), atomically: true, encoding: .utf8)
    }

    private static func attr<T>(_ e: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
        return v as? T
    }
    private static func value(_ e: AXUIElement) -> String { attr(e, kAXValueAttribute) ?? "" }
    private static func focused(_ e: AXUIElement) -> Bool { attr(e, kAXFocusedAttribute) ?? false }
    private static func empty(_ e: AXUIElement) -> Bool {
        let t = value(e).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FEFF}")))
        return t.isEmpty || t == (attr(e, kAXPlaceholderValueAttribute) as String?)
    }
    private static func isBox(_ e: AXUIElement) -> Bool {
        guard attr(e, kAXRoleAttribute) as String? == kAXTextAreaRole, let f = TextBoxFinder.frame(e) else { return false }
        return f.width >= 160 && f.height >= 12
    }
    /// The page an element is on is the chat we mean.
    private static func holds(_ e: AXUIElement, _ page: String) -> Bool {
        var x: AXUIElement? = e
        for _ in 0..<60 {
            guard let y = x else { return false }
            if attr(y, kAXRoleAttribute) as String? == "AXWebArea" { return isPage(y, page) }
            x = attr(y, kAXParentAttribute)
        }
        return false
    }
    private static func isPage(_ e: AXUIElement, _ page: String) -> Bool { (attr(e, kAXURLAttribute) as URL?)?.absoluteString.contains(page) ?? false }

    /// The chat's text box: the one with the cursor in it, or the lowest one on the page.
    private static func find(_ pid: pid_t, _ page: String) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        // Chromium builds this only when it's asked for.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, true as CFTypeRef)
        if let f: AXUIElement = attr(app, kAXFocusedUIElementAttribute), isBox(f), holds(f, page) { return f }
        guard let win: AXUIElement = attr(app, kAXFocusedWindowAttribute) else { return nil }
        let started = Date()
        var list: [(AXUIElement, Bool)] = [(win, false)], next = 0, best: (AXUIElement, CGFloat)?
        while next < list.count, next < 12_000, Date().timeIntervalSince(started) < 6 {
            let (e, inside) = list[next]; next += 1
            let role: String = attr(e, kAXRoleAttribute) ?? "", on = role == "AXWebArea" ? isPage(e, page) : inside
            if role == kAXStaticTextRole || role == kAXImageRole { continue }
            if on, role == kAXTextAreaRole { if isBox(e), let y = TextBoxFinder.frame(e)?.maxY, y > best?.1 ?? -.infinity { best = (e, y) }; continue }
            if let kids: [AXUIElement] = attr(e, kAXChildrenAttribute) { list += kids.map { ($0, on) } }
        }
        return best?.0
    }
}
