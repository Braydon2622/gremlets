import AppKit
import Carbon.HIToolbox
import SwiftUI
import GremletsCore

/// The quick bar: double-tap ⌘ (or ⌥⌘G) anywhere and a Gremlet pops up by the cursor. It's the front door to
/// hand-offs (HandOffDesk.swift): type what you want ("fix this", "make the button blue") and a Gremlet takes it,
/// with what's on screen and the right project worked out for you. With nothing typed it shows what needs you,
/// what's working, and what's back for review; the review inbox ships, retries or sends back each one.
final class QuickBar: NSObject {
    /// What the app gives the quick bar.
    struct Hooks {
        var hub: () -> DeskNote
        var act: (PhoneNote) -> Void
        var desk: HandOffDesk
        /// Which project a hand-off is for (screen and typed words), and every project to pick from instead.
        var findProject: (_ context: ScreenContext?, _ typed: String) -> ProjectFinder.Pick?
        var known: () -> [KnownProject]
        var sidekick: (String) -> Void
        var gremlet: () -> (name: String, frames: [CGImage], idle: SpeciesInfo.Animation)?
        /// A species' frames, for the Gremlet on each task card.
        var frames: (_ species: String) -> (name: String, frames: [CGImage], idle: SpeciesInfo.Animation)?
        var say: (String) -> Void
    }

    let model: QuickBarModel
    private var panel: QuickPanel?
    private var monitors: [Any] = []
    private var detector = DoubleTapDetector()
    private var hotKey: EventHotKeyRef?
    private var refresh: Timer?

    var doubleTapEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "quickbar.doubleTap") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "quickbar.doubleTap") }
    }

    init(hooks: Hooks) {
        model = QuickBarModel(hooks: hooks)
        super.init()
        model.close = { [weak self] in self?.hide() }
    }

    // MARK: Opening

    func start() {
        installMonitors()
        installHotKey()
    }

    /// Double-tap ⌘ needs Accessibility (macOS only shows other apps' key presses to trusted apps); ⌥⌘G always works.
    private func installMonitors() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        let handler: (NSEvent) -> Void = { [weak self] e in MainActor.assumeIsolated { self?.feed(e) } }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handler) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { e in handler(e); return e }) { monitors.append(l) }
    }

    private func feed(_ e: NSEvent) {
        guard doubleTapEnabled else { return }
        let input: DoubleTapDetector.Input
        if e.type == .keyDown {
            input = .key
        } else {
            let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let others: NSEvent.ModifierFlags = [.shift, .option, .control, .function]
            if !f.intersection(others).isEmpty { input = .otherModifier }
            else if e.keyCode == UInt16(kVK_Command) || e.keyCode == UInt16(kVK_RightCommand) { input = f.contains(.command) ? .commandDown : .commandUp }
            else { return }
        }
        if detector.feed(input, at: e.timestamp) { DispatchQueue.main.async { self.toggle() } }
    }

    private func installHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
            guard let ctx else { return noErr }
            let me = Unmanaged<QuickBar>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { me.toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x47524D51), id: 1)   // "GRMQ"
        RegisterEventHotKey(UInt32(kVK_ANSI_G), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func toggle() { panel?.isVisible == true ? hide() : show() }

    /// Opens the bar. `project` puts one project's Claude session first (a working Gremlet was double-clicked);
    /// `review` opens the review inbox on a task.
    func show(project: String? = nil, text: String? = nil, review: String? = nil) {
        model.prepare(project: project, text: text, review: review)
        let p = panel ?? makePanel()
        panel = p
        place(p)
        p.orderFrontRegardless()
        p.makeKey()
        refresh?.invalidate()
        refresh = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.model.reloadHub() }
        // Read the screen now, while the app you were in is still in front.
        if review == nil { ScreenReader.context(withScreen: true) { [weak self] ctx, pid in self?.model.took(ctx, pid: pid) } }
    }

    func hide() {
        refresh?.invalidate(); refresh = nil
        panel?.orderOut(nil)
        model.closed()
    }

    private func makePanel() -> QuickPanel {
        let p = QuickPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 120),
                           styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable], backing: .buffered, defer: true)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
        let host = NSHostingView(rootView: QuickBarView().environmentObject(model))
        host.sizingOptions = [.preferredContentSize]
        p.contentView = host
        p.onCancel = { [weak self] in self?.model.escape() }
        p.onResign = { [weak self] in
            // Clicking somewhere else closes it, unless something's still working or waiting to be pasted.
            guard let self, !self.model.busy else { return }
            self.hide()
        }
        return p
    }

    /// Just under the cursor, kept on its screen.
    private func place(_ p: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let vis = screen?.visibleFrame else { return }
        let w: CGFloat = 640
        var x = mouse.x - 60
        x = min(max(x, vis.minX + 12), vis.maxX - w - 12)
        let top = min(mouse.y - 16, vis.maxY - 12)
        p.setFrameTopLeftPoint(NSPoint(x: x, y: max(top, vis.minY + 560)))
    }

}

/// A panel that takes typing without pulling your app out of the front (so Paste goes back to it).
final class QuickPanel: NSPanel {
    var onCancel: () -> Void = {}
    var onResign: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.isKeyWindow else { return }
            self.onResign()
        }
    }
}


// MARK: - The model

final class QuickBarModel: ObservableObject {
    enum Phase: Equatable {
        case hub
        /// The review inbox, on a task.
        case review(String)
        case done(String, undo: String?)
        case failed(String)
    }

    let hooks: QuickBar.Hooks
    var close: () -> Void = {}
    var desk: HandOffDesk { hooks.desk }

    @Published var text = ""
    @Published var phase: Phase = .hub
    @Published private(set) var context: ScreenContext?
    @Published var useScreen = true
    @Published private(set) var hub = DeskNote(at: 0)
    @Published var project: String?
    /// The project a hand-off goes to: worked out from the screen, or picked.
    @Published var pick: ProjectFinder.Pick?
    @Published var picked = false
    @Published var replying: String?
    @Published var reply = ""
    @Published var more = ""
    @Published var focusTick = 0
    @Published var moreTick = 0
    @Published var showDiff = false
    @Published private(set) var gremlet: (name: String, frames: [CGImage], idle: SpeciesInfo.Animation)?
    @Published private(set) var tick = 0
    let dictation = Dictation()
    private(set) var frontPID: pid_t?

    init(hooks: QuickBar.Hooks) {
        self.hooks = hooks
        dictation.onText = { [weak self] t in self?.text = t }
    }

    var busy: Bool { dictation.listening }
    var name: String { gremlet?.name ?? "Your Gremlet" }

    func prepare(project: String?, text: String?, review: String?) {
        self.project = project
        self.text = text ?? ""
        replying = nil; reply = ""; more = ""; showDiff = false
        context = nil; frontPID = nil
        picked = false
        gremlet = hooks.gremlet()
        reloadHub()
        if let review { phase = .review(review) } else { phase = .hub }
        pick = hooks.findProject(nil, self.text)
        focusTick += 1
    }

    func took(_ ctx: ScreenContext?, pid: pid_t?) {
        context = ctx; frontPID = pid
        if !picked { pick = hooks.findProject(ctx, text) }
    }

    func typed() { if !picked { pick = hooks.findProject(context, text) } }

    func reloadHub() { hub = hooks.hub(); tick += 1 }
    func closed() { dictation.stop(); if case .done = phase { phase = .hub }; text = "" }

    func escape() {
        if dictation.listening { dictation.stop(); return }
        if phase != .hub { phase = .hub; return }
        close()
    }

    func toast(_ s: String) { hooks.say(s) }

    // MARK: Hand it off

    var handOffContext: HandOffContext? {
        guard let c = context else { return nil }
        return HandOffContext(app: c.app, window: c.window, url: c.url, selection: c.selection ?? c.field,
                              screenText: useScreen ? c.screen : nil, image: useScreen ? c.image : nil)
    }

    func handOff(race: Bool = false, when: HandOffRequest.When = .now) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { if let first = desk.ready.first { openReview(first.id) }; return }
        let low = t.lowercased()
        if low.hasPrefix("do it:") || low.hasPrefix("sidekick:") {
            hooks.sidekick(String(t[t.index(after: t.firstIndex(of: ":")!)...]).trimmingCharacters(in: .whitespaces))
            close(); return
        }
        guard let p = pick?.project else {
            phase = .failed("Which project is this for? Pick one with the button under the box (Gremlets learns your projects as you use Claude Code in them).")
            return
        }
        if race && !low.hasPrefix("race:") { t = "race: " + t }
        switch when {
        case .now: break
        case .tonight: t = "tonight: " + t
        case .whenFree: t = "when you're free: " + t
        }
        let made = desk.handOff(t, project: p, context: handOffContext)
        text = ""
        dictation.stop()
        let first = made.first
        let line: String
        if made.count == 2 { line = "Two Gremlets are racing on it in \(p.name). Pick the winner when they're back." }
        else if first?.notBefore != nil { line = "Queued for tonight in \(p.name). It'll be ready in the morning." }
        else if first?.whenFree == true { line = "Queued for when your Gremlets are free." }
        else if first?.state == .queued { line = "Queued in \(p.name): two Gremlets are already busy." }
        else { line = "A Gremlet took it: \(first?.title ?? "your task") in \(p.name). It'll come back with proof." }
        phase = .done(line, undo: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, case .done = self.phase else { return }
            self.close()
        }
    }

    func choose(_ k: KnownProject) { pick = ProjectFinder.Pick(project: k, because: "you picked it"); picked = true }

    // MARK: Review

    func openReview(_ id: String) { phase = .review(id); more = ""; showDiff = false; reloadHub() }

    /// The inbox, in order: tasks that came back (races once both sides are back).
    var inbox: [HandOffTask] {
        var seen = Set<String>(), out: [HandOffTask] = []
        for t in desk.ready {
            if let r = t.race {
                guard !seen.contains(r) else { continue }
                seen.insert(r)
                if desk.raceMates(t).contains(where: { $0.state.isActive || $0.state == .queued }) { continue }
            }
            out.append(t)
        }
        return out
    }

    func step(_ by: Int) {
        guard case .review(let id) = phase else { return }
        let list = inbox
        guard !list.isEmpty else { phase = .hub; return }
        let i = list.firstIndex { $0.id == id || ($0.race != nil && $0.race == desk.task(id)?.race) } ?? 0
        openReview(list[(i + by + list.count) % list.count].id)
    }

    private func next(after id: String) {
        if let n = inbox.first(where: { $0.id != id && $0.race == nil || ($0.race != nil && $0.race != desk.task(id)?.race) }) { openReview(n.id) }
        else { phase = .hub }
    }

    func ship(_ id: String) {
        desk.ship(id) { [weak self] msg in
            guard let self else { return }
            let ok = self.desk.task(id)?.state == .shipped
            if ok, !self.inbox.isEmpty { self.toast(msg); self.next(after: id) } else { self.phase = ok ? .done(msg, undo: id) : .failed(msg) }
        }
    }
    func undo(_ id: String) { desk.undo(id) { [weak self] msg in self?.phase = .done(msg, undo: nil) } }
    func pr(_ id: String) {
        desk.openPR(id) { [weak self] msg in
            self?.phase = self?.desk.task(id)?.prURL != nil ? .done(msg, undo: nil) : .failed(msg)
        }
    }
    func again(_ id: String) { desk.tryAgain(id); toast("Trying again on \(desk.task(id)?.title ?? "it")."); next(after: id) }
    func tellMore(_ id: String) {
        let t = more.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { moreTick += 1; return }
        desk.tellMore(id, t); more = ""
        toast("Back to work on \(desk.task(id)?.title ?? "it").")
        next(after: id)
    }
    func discard(_ id: String) { desk.discard(id); next(after: id) }
    func pickWinner(_ id: String) { ship(id) }
    func answer(_ t: HandOffTask, _ option: String) { desk.answer(t.id, option); reloadHub() }

    // MARK: Claude's own asks (sessions you started yourself)

    func answer(_ a: DeskAsk, _ action: String, text: String? = nil) {
        hooks.act(PhoneNote(at: Date().timeIntervalSince1970, action: action, session: a.session, ask: a.id, text: text))
        replying = nil; reply = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.reloadHub() }
    }

    func queue(_ chat: DeskChat, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        hooks.act(PhoneNote(at: Date().timeIntervalSince1970, action: "queue", session: chat.session, text: t))
        replying = nil; reply = ""
        phase = .done("Sent to Claude in \(chat.project). It goes in as soon as Claude is free.", undo: nil)
    }
}

// MARK: - Talking instead of typing

import Speech
import AVFoundation

/// The mic button: on-device speech to text, straight into the box.
final class Dictation: ObservableObject {
    @Published private(set) var listening = false
    var onText: (String) -> Void = { _ in }
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer()

    func toggle() { listening ? stop() : start() }

    func start() {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else { self.onText("(Turn on Speech Recognition for Gremlets in System Settings → Privacy & Security.)"); return }
                self.begin()
            }
        }
    }

    private func begin() {
        guard let recognizer, recognizer.isAvailable, !listening else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in req.append(buf) }
        engine.prepare()
        do { try engine.start() } catch { return }
        listening = true
        task = recognizer.recognitionTask(with: req) { [weak self] r, err in
            DispatchQueue.main.async {
                if let r { self?.onText(r.bestTranscription.formattedString) }
                if err != nil || r?.isFinal == true { self?.stop() }
            }
        }
    }

    func stop() {
        guard listening else { return }
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        request?.endAudio(); task?.cancel()
        request = nil; task = nil
        listening = false
    }
}

// MARK: - The view

struct QuickBarView: View {
    @EnvironmentObject private var m: QuickBarModel
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .review(let id) = m.phase {
                ReviewInbox(id: id)
            } else {
                top
                if !m.text.isEmpty { handOffBar }
                Divider().opacity(0.4)
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 640)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .onReceive(m.$focusTick) { _ in typing = true }
        .onAppear { typing = true }
    }

    private var top: some View {
        HStack(spacing: 12) {
            GremletFace(gremlet: m.gremlet, busy: m.dictation.listening).frame(width: 40, height: 40)
            TextField(m.dictation.listening ? "Listening…" : "Hand something to \(m.name)…", text: $m.text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .lineLimit(1...4)
                .focused($typing)
                .onSubmit { m.handOff() }
                .onChange(of: m.text) { _ in m.typed() }
            Button { m.dictation.toggle() } label: {
                Image(systemName: m.dictation.listening ? "mic.fill" : "mic")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(m.dictation.listening ? .red : .secondary)
                    .symbolEffectPulse(m.dictation.listening)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("d", modifiers: .command)
            .help("Talk instead of typing (⌘D)")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    /// Where it's going, what goes along, and how.
    private var handOffBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(m.hooks.known(), id: \.path) { k in Button(k.name) { m.choose(k) } }
                } label: {
                    Label(m.pick.map { $0.project.name } ?? "Pick a project", systemImage: "folder.fill")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help(m.pick.map { "\($0.project.path) (\($0.because))" } ?? "Which project this is for")
                if let p = m.pick { Text(p.because).font(.caption).foregroundStyle(.tertiary) }
                Spacer()
                if let c = m.context {
                    Toggle(isOn: $m.useScreen) {
                        Label(c.selection != nil ? "Selection + \(c.app)" : (c.image != nil ? "\(c.app) window" : c.app),
                              systemImage: c.selection != nil ? "text.cursor" : "macwindow")
                            .lineLimit(1)
                    }
                    .toggleStyle(.button).buttonStyle(.borderless).controlSize(.small)
                    .foregroundStyle(m.useScreen ? Color.accentColor : .secondary)
                    .help(m.useScreen ? "The window's text and a picture of it go along. Click to leave them out." : "Leaving the screen out.")
                }
            }
            HStack(spacing: 8) {
                Button { m.handOff() } label: { Label("Hand It Off", systemImage: "arrow.up.forward.circle.fill") }
                    .buttonStyle(.borderedProminent)
                    .help("Return")
                Button { m.handOff(race: true) } label: { Label("Race", systemImage: "flag.checkered.2.crossed") }
                    .keyboardShortcut(.return, modifiers: .option)
                    .help("Two Gremlets try it two ways; you pick the winner (⌥↩)")
                Button { m.handOff(when: .tonight) } label: { Label("Tonight", systemImage: "moon.stars.fill") }
                    .help("Starts at 11 pm; it's ready in the morning")
                Button { m.handOff(when: .whenFree) } label: { Label("When Free", systemImage: "hourglass") }
                    .help("Waits until no other Gremlet is working")
                Spacer()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    @ViewBuilder private var content: some View {
        switch m.phase {
        case .hub, .review:
            HubView()
        case .done(let s, let undo):
            HStack {
                Label(s, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
                if let undo { Button("Undo") { m.undo(undo) }.controlSize(.small) }
            }
            .padding(16)
        case .failed(let s):
            VStack(alignment: .leading, spacing: 8) {
                Label(s, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button("OK") { m.phase = .hub }.controlSize(.small)
            }
            .padding(16)
        }
    }
}

private extension View {
    @ViewBuilder func symbolEffectPulse(_ on: Bool) -> some View {
        if #available(macOS 14, *) { self.symbolEffect(.pulse, isActive: on) } else { self }
    }
}

/// The Gremlet beside the box, gently bobbing (and bouncing while it thinks).
struct GremletFace: View {
    var gremlet: (name: String, frames: [CGImage], idle: SpeciesInfo.Animation)?
    var busy: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 12)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            if let g = gremlet, !g.frames.isEmpty {
                let i = frameIndex(g.idle, t: t * (busy ? 1.8 : 1))
                Image(decorative: g.frames[min(i, g.frames.count - 1)], scale: 1)
                    .resizable().interpolation(.none).aspectRatio(contentMode: .fit)
                    .offset(y: busy ? -abs(sin(t * 6)) * 4 : 0)
            } else {
                Image(systemName: "leaf.fill").font(.title2).foregroundStyle(.green)
            }
        }
    }

    private func frameIndex(_ a: SpeciesInfo.Animation, t: Double) -> Int {
        guard a.frames.count > 1 else { return a.frames.first ?? 0 }
        var local = t.truncatingRemainder(dividingBy: a.totalDuration)
        for (i, d) in a.durations.enumerated() {
            if local < d { return a.frames[i] }
            local -= d
        }
        return a.frames.last ?? 0
    }
}

/// A Gremlet's rarity orb: a glowing marble in its tier's colour.
struct OrbView: View {
    var rarity: OrbRarity
    var size: CGFloat = 12

    var body: some View {
        let (r, g, b) = rarity.rgb
        let c = Color(red: r, green: g, blue: b)
        Circle()
            .fill(RadialGradient(colors: [.white.opacity(0.95), c, c.opacity(0.75)], center: UnitPoint(x: 0.35, y: 0.3),
                                 startRadius: 0, endRadius: size * 0.7))
            .frame(width: size, height: size)
            .shadow(color: c.opacity(rarity >= .rare ? 0.9 : 0.4), radius: rarity >= .epic ? 5 : 2)
            .help("\(rarity.name) orb")
    }
}

/// The Gremlet on a task, with its orb.
private struct TaskGremlet: View {
    @EnvironmentObject private var m: QuickBarModel
    var task: HandOffTask
    var size: CGFloat = 34

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GremletFace(gremlet: task.gremlet.flatMap { m.hooks.frames($0) }, busy: task.state.isActive)
                .frame(width: size, height: size)
            OrbView(rarity: m.desk.rarity(task.gremlet), size: size * 0.32).offset(x: 3, y: -2)
            if task.night && task.state.isActive {
                Text("🔦").font(.system(size: size * 0.3)).offset(x: -size * 0.55, y: -2)
            }
        }
    }
}

// MARK: - The hub (nothing typed yet)

private struct HubView: View {
    @EnvironmentObject private var m: QuickBarModel

    private var now: Double { Date().timeIntervalSince1970 }
    private var asks: [DeskAsk] {
        let all = m.hub.asks.filter(\.needsYou)
        guard let p = m.project else { return all }
        return all.filter { $0.project == p } + all.filter { $0.project != p }
    }
    private var chats: [DeskChat] {
        let recent = (m.hub.recent ?? []).filter { now - $0.at < 24 * 3600 && $0.session != "mac" }.sorted { $0.at > $1.at }
        guard let p = m.project else { return Array(recent.prefix(2)) }
        return Array((recent.filter { $0.project == p } + recent.filter { $0.project != p }).prefix(2))
    }

    var body: some View {
        let _ = m.tick
        let d = m.desk
        let inbox = m.inbox, needs = d.needsYou, working = d.working, queued = d.queued, shipped = d.recentlyShipped.prefix(3)
        if inbox.isEmpty && needs.isEmpty && working.isEmpty && queued.isEmpty && asks.isEmpty && chats.isEmpty && shipped.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Nothing's going on. Look at something that needs doing and tell \(m.name):")
                    .font(.callout).foregroundStyle(.secondary)
                Text("“fix this error” · “make the button blue” · “race: redesign the header” · “tonight: add dark mode”")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !inbox.isEmpty {
                        Button { m.openReview(inbox[0].id) } label: {
                            HStack {
                                Image(systemName: "tray.full.fill")
                                Text("\(inbox.count) ready to review").font(.headline)
                                Spacer()
                                Text("Return").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.return, modifiers: .command)
                    }
                    if !needs.isEmpty {
                        section("Needs you", "hand.raised.fill") { ForEach(needs) { TaskAskRow(task: $0) } }
                    }
                    if !asks.isEmpty {
                        section("Claude is waiting", "hand.raised") { ForEach(asks, id: \.id) { AskRow(ask: $0) } }
                    }
                    if !working.isEmpty {
                        section("Working", "hammer.fill") { ForEach(working) { WorkingRow(task: $0) } }
                    }
                    if !queued.isEmpty {
                        section("Queued", "clock") {
                            ForEach(queued) { t in
                                HStack {
                                    Image(systemName: t.notBefore != nil ? "moon.stars" : "hourglass").foregroundStyle(.secondary)
                                    Text(t.title).font(.callout)
                                    Text(t.project).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Cancel") { m.desk.discard(t.id); m.reloadHub() }.buttonStyle(.borderless).controlSize(.small)
                                }
                            }
                        }
                    }
                    if !shipped.isEmpty {
                        section("Shipped today", "checkmark.seal.fill") {
                            ForEach(Array(shipped)) { t in
                                HStack {
                                    TaskGremlet(task: t, size: 22)
                                    Text(t.title).font(.callout)
                                    Text(t.project).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    if let u = t.prURL, let url = URL(string: u) { Link("PR", destination: url).controlSize(.small) }
                                    else { Button("Undo") { m.undo(t.id) }.buttonStyle(.borderless).controlSize(.small) }
                                }
                            }
                            let s = m.desk.ships
                            if s.streak > 1 { Text("🔥 \(s.streak)-day shipping streak").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    if !chats.isEmpty {
                        section("Claude said", "bubble.left") { ForEach(chats, id: \.session) { ChatRow(chat: $0) } }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .frame(maxHeight: 440)
        }
    }

    private func section<C: View>(_ title: String, _ icon: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            c()
        }
    }
}

private struct WorkingRow: View {
    @EnvironmentObject private var m: QuickBarModel
    var task: HandOffTask

    var body: some View {
        HStack(spacing: 10) {
            TaskGremlet(task: task, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(task.title).font(.callout.weight(.semibold))
                    Text(task.project).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(task.state.label) · \(task.stage ?? "")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let s = task.started { Text(PorchArt.ago(Date().timeIntervalSince1970 - s)).font(.caption.monospacedDigit()).foregroundStyle(.tertiary) }
            Button("Stop") { m.desk.stop(task.id) }.buttonStyle(.borderless).controlSize(.small)
                .help("Stops it; it comes back with whatever it changed so far")
        }
    }
}

/// A plan to OK, or a command to allow.
private struct TaskAskRow: View {
    @EnvironmentObject private var m: QuickBarModel
    var task: HandOffTask

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TaskGremlet(task: task, size: 24)
                Text(task.title).font(.callout.weight(.semibold))
                Spacer()
                Text(task.project).font(.caption).foregroundStyle(.secondary)
            }
            if let plan = task.plan, task.ask?.kind == .plan {
                ForEach(Array(plan.enumerated()), id: \.offset) { i, s in Text("\(i + 1). \(s)").font(.callout) }
            }
            if let a = task.ask {
                Text(a.text).font(.system(size: 13, design: a.kind == .permission ? .monospaced : .default)).textSelection(.enabled)
                HStack(spacing: 6) {
                    ForEach(Array(a.options.enumerated()), id: \.offset) { i, o in
                        if i == 0 { Button(o) { m.answer(task, o) }.buttonStyle(.borderedProminent) }
                        else { Button(o, role: o == "Deny" ? .destructive : nil) { m.answer(task, o) } }
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - The review inbox

private struct ReviewInbox: View {
    @EnvironmentObject private var m: QuickBarModel
    var id: String
    @FocusState private var moreFocus: Bool

    var body: some View {
        let _ = m.tick
        let list = m.inbox
        if let t = m.desk.task(id) {
            let mates = m.desk.raceMates(t)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button { m.phase = .hub } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                    Text(t.race != nil ? "Race: pick the winner" : "Review").font(.headline)
                    Spacer()
                    if list.count > 1 {
                        let i = (list.firstIndex { $0.id == t.id || ($0.race != nil && $0.race == t.race) } ?? 0) + 1
                        Text("\(i) of \(list.count)").font(.caption).foregroundStyle(.secondary)
                        Button { m.step(-1) } label: { Image(systemName: "chevron.up") }.keyboardShortcut(.leftArrow, modifiers: []).buttonStyle(.borderless)
                        Button { m.step(1) } label: { Image(systemName: "chevron.down") }.keyboardShortcut(.rightArrow, modifiers: []).buttonStyle(.borderless)
                    }
                }
                if t.race != nil && mates.count == 2 {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(mates.enumerated()), id: \.element.id) { i, side in
                            VStack(alignment: .leading, spacing: 8) {
                                TaskCard(task: side, compact: true)
                                Button { m.pickWinner(side.id) } label: { Label("Pick \(i == 0 ? "A" : "B")", systemImage: "trophy.fill").frame(maxWidth: .infinity) }
                                    .buttonStyle(.borderedProminent)
                                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
                                    .disabled(side.state != .ready)
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                    HStack {
                        Button("Try Both Again") { mates.forEach { m.desk.tryAgain($0.id) }; m.phase = .hub }
                        Button("Discard Both", role: .destructive) { mates.forEach { m.desk.discard($0.id) }; m.phase = .hub }
                        Spacer()
                        Text("Press 1 or 2").font(.caption).foregroundStyle(.tertiary)
                    }
                    .controlSize(.small)
                } else {
                    TaskCard(task: t, compact: false)
                    if let a = t.ask, a.kind == .remember {
                        HStack {
                            Text(a.text).font(.callout)
                            Spacer()
                            ForEach(a.options, id: \.self) { o in Button(o) { m.answer(t, o) } }
                        }
                        .controlSize(.small)
                        .padding(8).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    }
                    HStack(spacing: 8) {
                        TextField("Tell it more… (what to change)", text: $m.more)
                            .textFieldStyle(.roundedBorder)
                            .focused($moreFocus)
                            .onSubmit { m.tellMore(t.id) }
                        Button("Send Back") { m.tellMore(t.id) }.disabled(m.more.isEmpty)
                    }
                    .controlSize(.small)
                    HStack(spacing: 8) {
                        Button { m.ship(t.id) } label: { Label("Ship It", systemImage: "shippingbox.fill") }
                            .buttonStyle(.borderedProminent).tint(.green)
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(t.result?.files ?? 0 == 0)
                            .help("Puts the change into \(t.project) (⌘↩). Undo is there afterwards.")
                        if m.desk.canPR(t) {
                            Button { m.pr(t.id) } label: { Label("Open PR", systemImage: "arrow.triangle.pull") }
                                .help("Pushes its branch and opens a pull request instead")
                        }
                        Button { m.again(t.id) } label: { Label("Try Again", systemImage: "arrow.clockwise") }
                            .keyboardShortcut("r", modifiers: .command)
                        Spacer()
                        Button(role: .destructive) { m.discard(t.id) } label: { Label("Discard", systemImage: "trash") }
                            .keyboardShortcut(.delete, modifiers: .command)
                        // ⌫ on its own jumps to "Tell it more".
                        Button("") { moreFocus = true }.keyboardShortcut(.delete, modifiers: []).hidden().frame(width: 0)
                    }
                    .controlSize(.regular)
                }
            }
            .padding(16)
            .onReceive(m.$moreTick.dropFirst()) { _ in moreFocus = true }
        } else {
            Text("That one's gone.").padding(16).onAppear { m.phase = .hub }
        }
    }
}

/// One task's result with its proof.
private struct TaskCard: View {
    @EnvironmentObject private var m: QuickBarModel
    var task: HandOffTask
    var compact: Bool

    var body: some View {
        let r = task.result
        let shots = m.desk.shotPaths(task)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TaskGremlet(task: task, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title).font(.headline).lineLimit(2)
                    HStack(spacing: 6) {
                        Text(task.project)
                        if task.rounds > 0 { Text("· round \(task.rounds + 1)") }
                        if task.night { Text("· overnight 🌙") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                state
            }
            if let r {
                Text(r.summary).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .lineLimit(compact ? 5 : nil)
                HStack(spacing: 6) {
                    Text(r.line).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if let tests = r.tests {
                        Label("Tests \(tests)", systemImage: tests == "passed" ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(tests == "passed" ? .green : .red)
                    }
                }
                if !r.risks.isEmpty {
                    FlowRow(items: r.risks)
                }
                if let tried = r.tried, task.state != .ready {
                    Text(tried).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(compact ? 4 : 10)
                }
            }
            if shots.before != nil || shots.after != nil {
                HStack(spacing: 8) {
                    if let b = shots.before { shot(b, "Before") }
                    if let a = shots.after { shot(a, "After") }
                }
            }
            if !compact, let review = m.desk.review(task.id) {
                DisclosureGroup(isExpanded: $m.showDiff) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(review.diff.split(separator: "\n", omittingEmptySubsequences: false).prefix(1500).enumerated()), id: \.offset) { _, l in
                                Text(String(l)).font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(l.hasPrefix("+") && !l.hasPrefix("+++") ? .green : l.hasPrefix("-") && !l.hasPrefix("---") ? .red : l.hasPrefix("@@") ? .blue : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .textSelection(.enabled)
                    }
                    .frame(maxHeight: 240)
                } label: {
                    Text(review.files.prefix(4).map { ($0.path as NSString).lastPathComponent }.joined(separator: ", ")
                         + (review.fileCount > 4 ? " +\(review.fileCount - 4) more" : ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private var state: some View {
        let s = task.state
        Text(s.label).font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background((s == .ready ? Color.green : s == .stuck || s == .failed ? Color.orange : Color.secondary).opacity(0.2), in: Capsule())
    }

    private func shot(_ path: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxHeight: compact ? 120 : 170)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Risk pills.
private struct FlowRow: View {
    var items: [String]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { r in
                Label(r, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(.orange)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                    .lineLimit(1)
            }
        }
    }
}

private struct AskRow: View {
    @EnvironmentObject private var m: QuickBarModel
    var ask: DeskAsk

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ask.title).font(.callout.weight(.semibold))
                Spacer()
                Text(ask.project).font(.caption).foregroundStyle(.secondary)
            }
            if let d = ask.detail, !d.isEmpty {
                Text(d).font(.system(size: 12, design: ask.kind == .permission ? .monospaced : .default))
                    .foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
            }
            HStack(spacing: 6) {
                switch ask.kind {
                case .permission:
                    Button("Allow") { m.answer(ask, "allow") }.buttonStyle(.borderedProminent)
                    if ask.canAlways == true { Button("Always Allow") { m.answer(ask, "always") } }
                    Button("Deny", role: .destructive) { m.answer(ask, "deny") }
                case .choice:
                    ForEach(Array((ask.options ?? []).enumerated()), id: \.offset) { i, o in
                        Button(o) { m.answer(ask, "reply", text: "\(i + 1)") }
                    }
                case .stuck:
                    Button("Stop It", role: .destructive) { m.answer(ask, "stop") }
                    Button("Keep Going") { m.answer(ask, "keep") }
                case .review:
                    Button("Commit") { m.answer(ask, "commit") }.buttonStyle(.borderedProminent)
                    Button("Discard", role: .destructive) { m.answer(ask, "discard") }
                case .question:
                    EmptyView()
                }
                Button(m.replying == ask.id ? "Cancel" : "Reply…") { m.replying = m.replying == ask.id ? nil : ask.id; m.reply = "" }
            }
            .controlSize(.small)
            if m.replying == ask.id {
                TextField("Tell Claude…", text: $m.reply).textFieldStyle(.roundedBorder)
                    .onSubmit { m.answer(ask, "reply", text: m.reply) }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct ChatRow: View {
    @EnvironmentObject private var m: QuickBarModel
    var chat: DeskChat
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(chat.project.isEmpty ? "Home" : chat.project).font(.callout.weight(.semibold))
                Spacer()
                Text(PorchArt.ago(Date().timeIntervalSince1970 - chat.at)).font(.caption).foregroundStyle(.secondary)
            }
            Text(chat.text).font(.callout).foregroundStyle(.secondary).lineLimit(open ? nil : 3).textSelection(.enabled)
                .onTapGesture { open.toggle() }
            HStack {
                Button(m.replying == chat.session ? "Cancel" : "Reply…") { m.replying = m.replying == chat.session ? nil : chat.session; m.reply = "" }
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(chat.text, forType: .string) }
            }
            .buttonStyle(.borderless).controlSize(.small)
            if m.replying == chat.session {
                TextField("Next step for Claude…", text: $m.reply).textFieldStyle(.roundedBorder)
                    .onSubmit { m.queue(chat, text: m.reply) }
            }
        }
    }
}
