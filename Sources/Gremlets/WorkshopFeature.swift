import AppKit
import GremletsCore

// The Workshop on the Mac: the meter that feeds it, where it's saved, and its window.
// The rules are in GremletsCore/Workshop.swift.

/// Reads how much you did, and nothing about what you did.
///
/// The key and click numbers come from the system's own running totals (`CGEventSource.counterForEventType`), which
/// only ever say "how many". This app never receives a key event for it, needs no permission, and could not tell
/// what was typed if it wanted to. The app in front comes from the workspace (its bundle id, not its window title).
final class WorkMeter {
    private var lastKeys: UInt32?, lastClicks: UInt32?

    private static func count(_ t: CGEventType) -> UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: t) }

    func sample(day: String, now: Double, dt: Double) -> WorkSample {
        let keys = Self.count(.keyDown), clicks = Self.count(.leftMouseDown) &+ Self.count(.rightMouseDown)
        // The totals wrap or reset at login: a jump backwards is treated as zero, never as a huge number.
        let dk = lastKeys.map { keys >= $0 ? Int(keys - $0) : 0 } ?? 0
        let dc = lastClicks.map { clicks >= $0 ? Int(clicks - $0) : 0 } ?? 0
        lastKeys = keys; lastClicks = clicks
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let front = NSWorkspace.shared.frontmostApplication
        let mine = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        return WorkSample(day: day, now: now, dt: dt, bundleID: mine ? nil : front?.bundleIdentifier, idle: idle, keys: min(dk, 400), clicks: min(dc, 200))
    }
}

final class WorkshopModel {
    private let key = "workshop.v2"
    private(set) var shop = Workshop()
    private let meter = WorkMeter()
    private var lastSave = 0.0
    /// The app in front a moment ago (name and bundle id), for "count this app as…".
    private(set) var frontApp: (name: String, id: String)?
    var onChange: () -> Void = {}

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(Workshop.self, from: d) { shop = s }
    }

    static func day(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    func save() {
        if let d = try? JSONEncoder().encode(shop) { UserDefaults.standard.set(d, forKey: key) }
        lastSave = Date().timeIntervalSince1970
    }

    func tick(elapsed: Double) -> [WorkshopEvent] {
        let now = Date().timeIntervalSince1970
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != ProcessInfo.processInfo.processIdentifier, let id = f.bundleIdentifier {
            frontApp = (f.localizedName ?? id, id)
        }
        let events = shop.feed(meter.sample(day: Self.day(), now: now, dt: elapsed))
        if !events.isEmpty || now - lastSave > 60 { save() }
        return events
    }

    func change(_ body: (inout Workshop) -> Void) { body(&shop); save(); onChange() }

    /// "42 min today · the writer is on an outline"
    var summary: String {
        let m = shop.today.minutes
        var s = m == 0 ? "Nothing counted yet today" : "\(m) min today"
        if shop.off { return "Counting is off" }
        if shop.resting { return s + " · resting" }
        if shop.current != nil { s += " · building \(shop.progress.step)" }
        return s
    }
}

/// The Workshop window: today, each Gremlet's dream, your goal and rest, and exactly what is counted.
final class WorkshopWindow: NSObject, NSWindowDelegate {
    private let model: WorkshopModel
    private let names: () -> [String: String]   // species id → name, for the ones that are out
    private var panel: NSPanel?
    private let stack = NSStackView()
    private var timer: Timer?

    init(model: WorkshopModel, names: @escaping () -> [String: String]) {
        self.model = model; self.names = names
    }

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 620), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            p.title = "Workshop"
            p.isReleasedWhenClosed = false
            p.delegate = self
            stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
            stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
            let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
            let flip = FlippedView(); flip.translatesAutoresizingMaskIntoConstraints = false
            stack.translatesAutoresizingMaskIntoConstraints = false
            flip.addSubview(stack)
            scroll.documentView = flip
            p.contentView = scroll
            NSLayoutConstraint.activate([
                flip.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
                stack.topAnchor.constraint(equalTo: flip.topAnchor), stack.leadingAnchor.constraint(equalTo: flip.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: flip.trailingAnchor), stack.bottomAnchor.constraint(equalTo: flip.bottomAnchor),
            ])
            p.center()
            panel = p
        }
        rebuild()
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.rebuild() }
    }

    func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil }

    var isOpen: Bool { panel?.isVisible == true }

    /// A picture of the window's own contents (for checking the layout without capturing the screen).
    func snapshot(to path: String) -> Bool {
        guard let v = panel?.contentView else { return false }
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        // The window's own backing colour first: the labels are drawn for it (white text in dark mode).
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            v.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); v.bounds.fill() }
            NSGraphicsContext.restoreGraphicsState()
        }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }

    // MARK: Building

    private func label(_ s: String, size: CGFloat = 13, bold: Bool = false, dim: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
        if dim { l.textColor = .secondaryLabelColor }
        l.preferredMaxLayoutWidth = 400
        return l
    }

    private func heading(_ s: String) -> NSView {
        let l = label(s.uppercased(), size: 11, bold: true, dim: true)
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last ?? l)
        return l
    }

    private func bar(_ fraction: Double) -> NSProgressIndicator {
        let b = NSProgressIndicator()
        b.isIndeterminate = false; b.minValue = 0; b.maxValue = 1; b.doubleValue = fraction; b.controlSize = .small
        b.widthAnchor.constraint(equalToConstant: 400).isActive = true
        return b
    }

    private func button(_ title: String, _ action: Selector, tag: Int = 0) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded; b.controlSize = .small; b.tag = tag
        return b
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let r = NSStackView(views: views); r.orientation = .horizontal; r.spacing = 8; r.alignment = .centerY
        return r
    }

    func rebuild() {
        guard panel != nil else { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let s = model.shop, out = names()
        func add(_ v: NSView) { stack.addArrangedSubview(v) }

        // Today
        add(label(s.today.minutes == 0 ? "Nothing counted yet today" : "\(s.today.minutes) minutes of your own work today", size: 17, bold: true))
        add(bar(min(1, s.today.total / Double(max(1, s.goalMinutes) * 60))))
        let goalLine = s.today.total >= Double(s.goalMinutes * 60) ? "Today's goal of \(s.goalMinutes) minutes is done. Anything more is a bonus."
            : "Today's goal: \(s.goalMinutes) minutes. \(max(1, s.goalMinutes - s.today.minutes)) to go, and no harm done if today isn't the day."
        add(label(goalLine, dim: true))
        add(row([button("Goal −15", #selector(goalDown)), button("Goal +15", #selector(goalUp)),
                 label("Days you've shown up: \(s.daysWorked)", dim: true)]))

        // Rest
        add(heading("Rest"))
        if let until = s.restUntil {
            let left = max(0, Int(until - Date().timeIntervalSince1970))
            add(label("Resting: \(left / 60):\(String(format: "%02d", left % 60)) left. Nothing is counted while you rest."))
        } else {
            let worked = Int(s.sinceRest / 60)
            add(label(worked >= s.restEvery ? "\(worked) minutes without a break. Your Gremlets would like one too."
                      : "\(worked) minutes since your last break. A rest is suggested every \(s.restEvery)."))
            add(button("Take a \(s.restMinutes) minute rest now", #selector(rest)))
        }

        // The dream
        add(heading("The dream"))
        let p = s.progress
        add(label(p.dream, size: 15, bold: true))
        add(bar((Double(p.stepsDone) + p.fraction) / Double(Dream.steps.count)))
        let crew = out.values.sorted()
        let who = crew.isEmpty ? "Your Gremlets are" : crew.count == 1 ? "\(crew[0]) is" : crew.dropLast().joined(separator: ", ") + " and \(crew.last!) are"
        add(label("\(who) on \(p.step) (step \(p.stepsDone + 1) of \(Dream.steps.count)). About \(p.minutesToNext) more minute\(p.minutesToNext == 1 ? "" : "s") of your work to the next step."
                  + (s.current.map { " Right now: your \($0.title.lowercased())." } ?? ""), size: 12, dim: true))
        let kinds = s.today.seconds.filter { $0.value >= 60 }.sorted { $0.value > $1.value }
            .compactMap { k, v in Calling(rawValue: k).map { "\($0.title.lowercased()) \(Int(v / 60)) min" } }
        if !kinds.isEmpty { add(label("Today it was built from: " + kinds.joined(separator: ", ") + ".", size: 12, dim: true)) }
        if !s.finished.isEmpty {
            add(label("Built so far: " + s.finished.map(\.title).joined(separator: ", ") + ".", size: 12))
        }

        // Apps
        add(heading("Which apps count"))
        if let f = model.frontApp {
            let now = s.calling(for: f.id)
            add(label("\(f.name) " + (now.map { "counts as \($0.title.lowercased())." } ?? "is not counted."), size: 12))
            let pop = NSPopUpButton(frame: .zero, pullsDown: true)
            pop.controlSize = .small
            pop.addItem(withTitle: "Count \(f.name) as…")
            for c in Calling.allCases { pop.addItem(withTitle: c.title) }
            pop.addItem(withTitle: "Never count it")
            pop.target = self; pop.action = #selector(pickCalling(_:))
            add(pop)
        } else {
            add(label("Switch to an app you work in, then come back here to choose what it counts as.", size: 12, dim: true))
        }
        let mine = s.apps.sorted { $0.key < $1.key }.map { "\($0.key): \(Calling(rawValue: $0.value)?.title.lowercased() ?? "never counted")" }
        if !mine.isEmpty { add(label("Your choices: " + mine.joined(separator: ", "), size: 11, dim: true)) }

        // What is counted
        add(heading("What Gremlets counts"))
        for line in s.ledger { add(label("•  " + line, size: 12)) }
        add(row([button(s.off ? "Turn counting on" : "Turn counting off", #selector(toggleOff)), button("Erase everything counted", #selector(erase))]))
    }

    // MARK: Actions

    @objc private func goalUp() { model.change { $0.goalMinutes = min(480, $0.goalMinutes + 15) }; rebuild() }
    @objc private func goalDown() { model.change { $0.goalMinutes = max(15, $0.goalMinutes - 15) }; rebuild() }
    @objc private func rest() { model.change { $0.startRest(now: Date().timeIntervalSince1970) }; rebuild() }
    @objc private func toggleOff() { model.change { $0.off.toggle() }; rebuild() }

    @objc private func pickCalling(_ sender: NSPopUpButton) {
        guard let f = model.frontApp else { return }
        let i = sender.indexOfSelectedItem - 1
        guard i >= 0 else { return }
        model.change { $0.set(app: f.id, to: i < Calling.allCases.count ? Calling.allCases[i] : nil) }
        rebuild()
    }

    @objc private func erase() {
        let a = NSAlert()
        a.messageText = "Erase everything the Workshop has counted?"
        a.informativeText = "Your Gremlets' dreams, your days and your app choices all go back to the start. This can't be undone."
        a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Erase")
        guard a.runModal() == .alertSecondButtonReturn else { return }
        model.change { $0 = Workshop() }
        rebuild()
    }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }
