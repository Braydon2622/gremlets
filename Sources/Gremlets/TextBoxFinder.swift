import AppKit
import ApplicationServices
import GremletsCore

/// Finds the text box in an AI's window, so the Gremlet helping that AI can sit on its top edge.
///
/// With Accessibility allowed, it asks the app where its text field is: position and size only, never what's typed.
/// Without it, it goes by where that app usually keeps its box. Put the Gremlet down somewhere in the window and that
/// becomes the place for that app instead.
final class TextBoxFinder {
    private struct Exact { var box: TextBox; var size: CGSize }
    private var exact: [Int: Exact] = [:]
    private var scanning = false
    private var lastScan = 0.0
    /// The field found in each window, asked again for just its place; and when a whole window was last searched.
    private var fields: [Int: AXUIElement] = [:], searched: [Int: Double] = [:]   // (only on `queue`)
    private let queue = DispatchQueue(label: "gremlets.textbox", qos: .utility)
    private let taughtKey = "textBox.taught"

    /// Whether the last reading came from the app itself (for the menu and /status).
    var isExact: Bool { !exact.isEmpty }

    /// The boxes for these windows (the ones an AI is working in), nearest thing to exact first.
    func boxes(for ids: Set<Int>, windows: [Int: Rect], now: Double) -> [Int: TextBox] {
        exact = exact.filter { ids.contains($0.key) }
        guard !ids.isEmpty else { return [:] }
        if AXIsProcessTrusted(), !scanning, now - lastScan > 1.5 { scan(ids, windows, now) }
        var out: [Int: TextBox] = [:]
        for id in ids {
            guard let w = windows[id], let app = WindowTracker.owners[id]?.name else { continue }
            if let e = exact[id], abs(Double(e.size.width) - w.w) < 2 { out[id] = e.box }
            else if let t = taught(app, w) { out[id] = t }
            else { out[id] = Self.usual(app, w) }
        }
        return out
    }

    /// (A terminal's text area is its whole window: the usual place is better than asking.)
    static let terminals: Set = ["Terminal", "iTerm2", "Ghostty", "Warp", "WezTerm", "kitty", "Alacritty"]

    /// Where an app keeps its text box in its default layout.
    static func usual(_ app: String, _ w: Rect) -> TextBox? {
        guard w.w >= 360, w.h >= 260 else { return nil }
        switch app {
        case "Claude":
            // Right of the sidebar, in the stretch the box covers with and without the side pane open.
            // (A small window folds the sidebar away: the box starts by the left edge.)
            if w.w < TextBox.narrow { return TextBox(minX: 38, maxX: max(218, w.w * 0.42), up: 86) }
            return TextBox(minX: w.w * 0.36, maxX: w.w * 0.55, up: 86)
        case "ChatGPT", "Codex":
            return TextBox(minX: w.w * 0.36, maxX: w.w * 0.62, up: 96)
        case _ where terminals.contains(app):
            // The prompt runs the width of the window, just above its bottom.
            return TextBox(minX: 8, maxX: w.w - 12, up: 78)
        default:
            // An editor's AI panel can be anywhere: the window's top edge, as before.
            return nil
        }
    }

    // MARK: Put down by you

    func teach(_ t: TaughtBox, windows: [Int: Rect]) -> String? {
        guard exact[t.window] == nil, let app = WindowTracker.owners[t.window]?.name, let w = windows[t.window], w.w > 0 else { return nil }
        var all = UserDefaults.standard.dictionary(forKey: taughtKey) as? [String: [Double]] ?? [:]
        all[app] = [t.box.minX / w.w, t.box.maxX / w.w, t.box.up]
        UserDefaults.standard.set(all, forKey: taughtKey)
        return app
    }

    private func taught(_ app: String, _ w: Rect) -> TextBox? {
        guard let v = (UserDefaults.standard.dictionary(forKey: taughtKey) as? [String: [Double]])?[app], v.count == 3,
              v[2] < w.h - 80 else { return nil }
        return TextBox(minX: v[0] * w.w, maxX: v[1] * w.w, up: v[2])
    }

    // MARK: Read from the app

    private func scan(_ ids: Set<Int>, _ windows: [Int: Rect], _ now: Double) {
        lastScan = now
        let top = Double(NSScreen.screens.first?.frame.height ?? 0)
        let jobs = ids.compactMap { id -> (Int, pid_t, CGRect, String)? in
            guard let w = windows[id], let o = WindowTracker.owners[id] else { return nil }
            return (id, o.pid, CGRect(x: w.minX, y: top - w.maxY, width: w.w, height: w.h), o.name)
        }
        scanning = true
        queue.async { [weak self] in
            guard let self else { return }
            var found: [Int: Exact] = [:]
            for (id, pid, frame, name) in jobs where !Self.terminals.contains(name) {
                let search = now - (self.searched[id] ?? -100) > 12
                guard let r = Self.read(pid: pid, window: frame, known: self.fields[id], search: search) else {
                    if search { self.searched[id] = now }
                    self.fields[id] = nil; continue
                }
                self.fields[id] = r.field
                found[id] = Exact(box: r.box, size: frame.size)
            }
            let live = Set(jobs.map(\.0))
            self.fields = self.fields.filter { live.contains($0.key) }; self.searched = self.searched.filter { live.contains($0.key) }
            DispatchQueue.main.async {
                // (Focus somewhere else for a moment: keep the last reading.)
                self.exact.merge(found) { _, new in new }
                self.scanning = false
            }
        }
    }

    /// Developer tool: `Gremlets --find-boxes` prints where each AI window's text box is, read and guessed, and exits.
    static func printIfRequested() {
        guard CommandLine.arguments.contains("--find-boxes") else { return }
        let top = Double(NSScreen.screens.first?.frame.height ?? 0)
        print("accessibility:", AXIsProcessTrusted())
        for w in WindowTracker.snapshot() {
            guard let o = WindowTracker.owners[w.id], usual(o.name, w.frame) != nil else { continue }
            let f = CGRect(x: w.frame.minX, y: top - w.frame.maxY, width: w.frame.w, height: w.frame.h)
            let t0 = Date()
            let read = terminals.contains(o.name) ? nil : read(pid: o.pid, window: f)?.box
            print(o.name, w.id, f, "\n  read ", read as Any, String(format: "%.2fs", Date().timeIntervalSince(t0)), "\n  usual", usual(o.name, w.frame) as Any)
        }
        exit(0)
    }

    private static func attr<T>(_ e: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p: AXValue = attr(e, kAXPositionAttribute), let s: AXValue = attr(e, kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p, .cgPoint, &pt); AXValueGetValue(s, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }

    /// The focused text field, or the lowest wide one in the window; then outwards to the edge of the box drawn round it.
    /// `known` is the field found last time; `search` allows going through the whole window if it's gone.
    static func read(pid: pid_t, window: CGRect, known: AXUIElement? = nil, search: Bool = true) -> (box: TextBox, field: AXUIElement)? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        func fits(_ f: CGRect) -> Bool {
            window.insetBy(dx: -2, dy: -2).contains(f) && f.width >= 160 && f.height < window.height * 0.5 && f.midY > window.midY
        }
        var field: AXUIElement?
        if let known, let r = frame(known), fits(r) { field = known }
        if field == nil, let f: AXUIElement = attr(app, kAXFocusedUIElementAttribute), let role: String = attr(f, kAXRoleAttribute),
           ["AXTextArea", "AXTextField"].contains(role), let r = frame(f), fits(r) { field = f }
        if field == nil, search {
            let started = Date()
            guard let wins: [AXUIElement] = attr(app, kAXWindowsAttribute),
                  let win = wins.first(where: { frame($0).map { abs($0.minX - window.minX) < 3 && abs($0.minY - window.minY) < 3 && abs($0.width - window.width) < 3 } ?? false }) else { return nil }
            // Breadth first and bounded: a long chat is a lot of page.
            var queue: [AXUIElement] = [win], next = 0, best = -CGFloat.infinity
            while next < queue.count, next < 1500, Date().timeIntervalSince(started) < 1.5 {
                let e = queue[next]; next += 1
                let role: String = attr(e, kAXRoleAttribute) ?? ""
                if ["AXTextArea", "AXTextField"].contains(role) {
                    if let r = frame(e), fits(r), r.maxY > best { best = r.maxY; field = e }
                    continue
                }
                if role == "AXStaticText" || role == "AXImage" { continue }
                if let kids: [AXUIElement] = attr(e, kAXChildrenAttribute) { queue += kids.prefix(80) }
            }
        }
        guard let field, let inner = frame(field) else { return nil }
        // Outwards while the frame only gets a little bigger: padding, then the rounded box. The page itself is far taller.
        var box = inner, e = field
        for _ in 0..<12 {
            guard let up: AXUIElement = attr(e, kAXParentAttribute), let r = frame(up) else { break }
            guard r.height <= inner.height + 90, r.width <= inner.width + 140 else { break }
            if r.minY < box.minY - 0.5 { box = r }
            e = up
        }
        return (TextBox(minX: Double(box.minX - window.minX) + 6, maxX: Double(box.maxX - window.minX) - 6, up: Double(window.maxY - box.minY), known: true), field)
    }
}
