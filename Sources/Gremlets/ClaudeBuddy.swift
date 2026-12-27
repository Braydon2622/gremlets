import AppKit
import GremletsCore

/// Claude buddy, platform side. Claude Code's hooks (scripts/gremlet-claude-hook) report each session's events here:
/// start (you sent a prompt), done (Claude finished its turn), attention (Claude needs your OK or is waiting), end.
/// A Gremlet goes to that session's window and works on a little creation until Claude is done.
final class ClaudeBuddy {
    private struct Session { var creatureID: Int; var project: String; var lastEvent: Date; var finishedAt: Date?; var tty: String? = nil; var app: String? = nil; var transcript: String? = nil; var ai = "Claude"; var idleChecks = 0 }
    private var lastTabCheck = Date.distantPast
    private var tabLookup: Process?
    private var sessions: [String: Session] = [:]
    /// Claude's own first words when it finished each session's last task (for the phone's "done" alert).
    private(set) var summaries: [String: String] = [:]
    private let world: World
    private let overlay: OverlayController
    private var lastCraft: Craft?
    private var lastAICheck = Date.distantPast
    private var checkingAI = false
    /// How long it enjoys the moment on the text box once its AI is done, before it wanders off.
    static let lingerSeconds = 12.0
    let log = CreationLog()
    let sessionLog = SessionLog()
    var onChange: () -> Void = {}
    /// A session's state changed (thinking / waiting / done; nil when it ended), for the Terrarium:
    /// (session, project, state).
    var onState: (String, String, TerrariumStatus.State?) -> Void = { _, _, _ in }
    /// Claude used a tool: (it was an edit, it was a passing test run). For the stats.
    var onTool: (Bool, Bool) -> Void = { _, _ in }
    /// Every tool call, for the stuck-loop guard: (session, project, it failed).
    var onToolCall: (String, String, Bool) -> Void = { _, _, _ in }
    /// The status line's plan-limit reading (query: five, fiveResets, week, weekResets).
    var onUsage: ([String: String]) -> Void = { _ in }
    /// A new turn began in a session (you sent a prompt).
    var onStart: (String) -> Void = { _ in }
    /// A session closed with its record and the project's tree as it is now.
    var onSessionEnded: (SessionRecord, Bonsai?) -> Void = { _, _ in }

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "claudeBuddy.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "claudeBuddy.enabled"); if !newValue { endAll() } }
    }

    /// A session's project folder (from its start), for the phone's pins (PinShelf).
    var onFolder: (String) -> Void = { _ in }
    /// The Gremlet (species id) that looks after this conversation in the Agents window: the same one should come out for it.
    var keeper: (String) -> String? = { _ in nil }
    /// Conversation → species, for the sessions with a Gremlet beside them now.
    var keepers: [String: String] {
        var out: [String: String] = [:]
        for (key, s) in sessions where !key.hasPrefix("showcase-") { if let c = worker(s.creatureID), c.job?.kind == .claude { out[key] = c.species.id } }
        return out
    }
    /// Bring a Gremlet out for as long as there's work (App.swift): this species, or anyone who isn't out yet.
    var invite: (String?) -> Int? = { _ in nil }
    /// Who takes this session: who had it, its own keeper if it's free, its keeper brought out, or a newcomer when
    /// everybody already has an agent. Nobody looks after two at once.
    private func taker(_ key: String) -> Int? {
        if let id = own(key), let c = worker(id), keeper(key).map({ $0 == c.species.id }) ?? true { return id }
        if let id = keeperOut(key) { return id }
        if let k = keeper(key), !world.creatures.contains(where: { $0.species.id == k }), let id = invite(k) { return id }
        if let id = own(key), worker(id) != nil { return id }
        return world.creatures.contains { !isHeld($0.id) } ? nil : invite(nil)
    }
    private func keeperOut(_ key: String) -> Int? {
        keeper(key).flatMap { sp in world.creatures.first { $0.species.id == sp && ($0.job == nil || $0.job!.isHobby || $0.job!.phase == .finished) && !isHeld($0.id) }?.id }
    }
    func sessionKey(ofCreature id: Int) -> String? { sessions.first { $0.value.creatureID == id }?.key }

    /// Where a session keeps its conversation (session key, path), so the phone can read it (DeskLink.sendTranscript).
    var onTranscript: (String, String) -> Void = { _, _ in }

    init(world: World, overlay: OverlayController) { self.world = world; self.overlay = overlay }

    func handle(_ q: [String: String]) -> (Int, String) {
        guard enabled else { return (200, #"{"ok":true,"buddy":"off"}"#) }
        let session = String((q["session"] ?? "default").filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(64))
        let project = String((SpeechText.clean(q["project"]) ?? "Claude").prefix(40))
        let pid = q["pid"].flatMap { Int32($0) }
        if q["event"] == "start" { summaries[session] = nil; onStart(session) }
        if let cwd = q["cwd"], !cwd.isEmpty, !session.hasPrefix("showcase-") { onFolder(cwd) }
        if let t = q["transcript"], t.hasSuffix(".jsonl"), !session.hasPrefix("showcase-") { onTranscript(session, t) }
        if q["event"] == "usage" { onUsage(q); return (200, #"{"ok":true}"#) }
        if q["event"] == "tool" || q["event"] == "toolfail" { onToolCall(session, project, q["event"] == "toolfail") }
        if q["event"] == "done", let sum = SpeechText.clean(q["summary"]) { summaries[session] = String(sum.prefix(140)) }
        switch q["event"] ?? "" {
        case "start", "tool": onState(session, project, .thinking)
        case "done": onState(session, project, .done)
        case "attention": onState(session, project, .waiting)
        case "end": onState(session, project, nil)
        default: break
        }
        switch q["event"] ?? "" {
        case "start":
            // The window comes from the hook's process (or, for the demo, is named outright).
            let windowID = q["window"].flatMap { Int($0) } ?? pid.flatMap { ProcessTree.frontWindow(forDescendant: $0) }
            if windowID == nil || windowID == world.typingWindow { world.typingSent = true }   // sent: the text box is free again
            let prefer = taker(session)
            let craft = Craft.allCases.filter { $0 != lastCraft }.randomElement() ?? .garden
            guard let id = world.startJob(windowID: windowID, craft: craft, prefer: prefer) else {
                return (409, #"{"ok":false,"error":"no Gremlets are out"}"#)
            }
            overlay.clearBubble(on: id)
            if let c = world.creatures.first(where: { $0.id == id }), c.job?.craft == craft { lastCraft = craft }
            sessions[session] = Session(creatureID: id, project: project, lastEvent: Date(), finishedAt: nil,
                                        tty: pid.flatMap { ProcessTree.tty(forDescendant: $0) }, app: pid.flatMap { ProcessTree.terminalApp(forDescendant: $0) },
                                        transcript: q["transcript"])
            world.labelJob(workerID: id, project)
            // The scripted demo is not a session of yours: it stays out of the log, the journal and the recap cards.
            if !session.hasPrefix("showcase-") { sessionLog.begin(session, project: project, before: world.bonsaiBook[project]) }
            // The project's bonsai takes root on this window (a new session grows a new branch).
            world.bonsaiStart(project: project, session: session, windowID: windowID,
                              repoCommits: q["commits"].flatMap { Int($0) }, repoSince: q["since"].flatMap { Double($0) })
        case "done":
            // Every finished Claude task grows the grove, and puts a flower on the project's bonsai.
            world.feedGrove()
            world.bonsaiGrow(project: project, .bloom)
            sessionLog.task(session)
            let text = "All done. Come and have a look."
            if var s = sessions[session], let c = worker(s.creatureID), let j = c.job, j.phase != .finished {
                // Today's win: a flag in the moss; and the first words of Claude's summary, on its card.
                world.plantWinFlag(workerID: c.id)
                let sum = SpeechText.clean(q["summary"])
                world.finishJob(c.id)
                log.add(j.craft)
                s.finishedAt = Date(); s.lastEvent = Date(); sessions[session] = s
                overlay.showBubble(sum ?? text, on: c.id, seconds: 12, name: project, note: ["Done", PropArt.numbers(j)].compactMap { $0 }.joined(separator: " · "))
                onChange()
            } else if let id = world.say() {
                overlay.showBubble(text, on: id, seconds: 10, name: project)
            }
        case "attention":
            let permission = q["kind"] == "permission"
            sessionLog.attention(session)
            if let s = sessions[session], !permission, let f = s.finishedAt, Date().timeIntervalSince(f) < 120 {
                break   // "waiting for your input" right after "done" would be a double nag
            }
            let text = permission ? "Claude needs your OK" : "Claude is waiting for you"
            if let s = sessions[session], let c = worker(s.creatureID) {
                world.jobNeedsAttention(c.id)
                overlay.showBubble(text, on: c.id, seconds: 12, name: project)
            } else if let id = world.say() {
                overlay.showBubble(text, on: id, seconds: 12, name: project)
            }
        case "tool":
            // Claude used a tool: the Gremlet beside its window acts it out (an edit places a block, and so on).
            // Working again without a new prompt (a background job came back), or Gremlets only just opened: join in.
            if sessions[session].map({ $0.finishedAt != nil || worker($0.creatureID)?.job == nil }) ?? true {
                rejoin(session, project: project, windowID: q["window"].flatMap { Int($0) } ?? pid.flatMap { ProcessTree.frontWindow(forDescendant: $0) })
            }
            if var s = sessions[session], let c = worker(s.creatureID) {
                let tool = ClaudeTool.from(q["tool"] ?? "")
                world.claudeTool(workerID: c.id, tool, name: q["kind"] == "test" ? "Test" : (q["tool"] ?? ""))
                if q["kind"] == "test" { world.claudeTestsPassed(workerID: c.id) }
                if let t = q["todos"].flatMap(Int.init), let d = q["done"].flatMap(Int.init) { world.claudePlan(workerID: c.id, total: t, done: d) }
                sessionLog.tool(session, edit: tool == .build, failed: false, test: q["kind"] == "test")
                onTool(tool == .build, q["kind"] == "test")
                if let t = q["transcript"] { s.transcript = t }
                s.lastEvent = Date(); sessions[session] = s
            }
        case "context":
            if let s = sessions[session], let p = q["pct"].flatMap(Int.init) { world.claudeContext(workerID: s.creatureID, pct: p) }
        case "toolfail":
            if let s = sessions[session] { world.claudeToolFailed(workerID: s.creatureID, tests: q["kind"] == "test") }
            sessionLog.tool(session, edit: false, failed: true, test: q["kind"] == "test")
        case "helperdone":
            if let s = sessions[session] { world.claudeHelperDone(workerID: s.creatureID) }
            sessionLog.helper(session)
        case "compact":
            if let s = sessions[session] { world.claudeCompact(workerID: s.creatureID) }
        case "end":
            if let s = sessions.removeValue(forKey: session) {
                release(s.creatureID); world.bonsaiEnd(project: s.project)
                if !isHeld(s.creatureID) { world.claudeGoodbye(workerID: s.creatureID) }
            }
            close(session)
        default:
            return (400, #"{"ok":false,"error":"event must be start, done, attention, end, tool, toolfail, helperdone or compact"}"#)
        }
        return (200, #"{"ok":true}"#)
    }

    /// Once a second: finished Gremlets go back to normal life after a while (the creation lingers a minute more);
    /// sessions that went quiet for 45 minutes are dropped.
    func tick() {
        let now = Date()
        followTabs(now)
        checkAIs(now)
        for (key, s) in sessions {
            guard let c = worker(s.creatureID) else { world.bonsaiEnd(project: s.project); sessions[key] = nil; close(key); continue }
            if let f = s.finishedAt, now.timeIntervalSince(f) > Self.lingerSeconds, c.job?.phase == .finished { release(c.id) }
            // Nothing heard for a good while: it stops waiting about, and comes back at the next sign of life.
            if s.finishedAt == nil, now.timeIntervalSince(s.lastEvent) > 12 * 60, c.job != nil, c.job?.needsYou != true, !isHeld(c.id, besides: key) { world.endJob(c.id) }
            if now.timeIntervalSince(s.lastEvent) > 45 * 60 { if !isHeld(c.id, besides: key) { world.endJob(c.id) }; world.bonsaiEnd(project: s.project); sessions[key] = nil; close(key) }
        }
    }

    /// Whether a session that's still working has this Gremlet (it may have been hired again since another finished).
    private func isHeld(_ id: Int, besides key: String? = nil) -> Bool {
        sessions.contains { $0.key != key && $0.value.creatureID == id && $0.value.finishedAt == nil }
    }
    private func release(_ id: Int) { if !isHeld(id) { world.endJob(id) } }
    /// The Gremlet this session had before, unless it's busy with another one.
    private func own(_ key: String) -> Int? { sessions[key].flatMap { isHeld($0.creatureID, besides: key) ? nil : $0.creatureID } }

    /// Every few seconds, off the main thread: did you stop Claude partway (no hook says so), and are any other AIs busy?
    private func checkAIs(_ now: Date) {
        guard enabled, !checkingAI, now.timeIntervalSince(lastAICheck) > 3 else { return }
        lastAICheck = now
        checkingAI = true
        let quiet = sessions.compactMap { key, s -> (String, String)? in
            guard s.finishedAt == nil, let t = s.transcript, now.timeIntervalSince(s.lastEvent) > 6 else { return nil }
            return (key, t)
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let stopped = quiet.filter { AIActivity.endsInterrupted(Self.tail(of: $0.1)) }.map(\.0)
            let busy = AIActivity.busy(home: FileManager.default.homeDirectoryForCurrentUser)
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingAI = false
                guard self.enabled else { return }
                for key in stopped { self.interrupted(key) }
                if let busy { self.follow(busy) }
            }
        }
    }

    /// The last 64 KB of a conversation file.
    private static func tail(of path: String) -> String {
        guard let f = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? f.close() }
        let end = (try? f.seekToEnd()) ?? 0
        try? f.seek(toOffset: end > 65_536 ? end - 65_536 : 0)
        return String(decoding: (try? f.readToEnd()) ?? Data(), as: UTF8.self)
    }

    private func rejoin(_ key: String, project: String, windowID: Int?) {
        guard let id = world.startJob(windowID: windowID, craft: .garden, prefer: taker(key)) else { return }
        var s = sessions[key] ?? Session(creatureID: id, project: project, lastEvent: Date(), finishedAt: nil)
        s.creatureID = id; s.finishedAt = nil; s.lastEvent = Date()
        sessions[key] = s
        world.labelJob(workerID: id, project)
    }

    /// You pressed Esc: no harvest to celebrate, it just goes back to its own day.
    private func interrupted(_ key: String) {
        guard var s = sessions[key], s.finishedAt == nil, Date().timeIntervalSince(s.lastEvent) > 6 else { return }
        s.finishedAt = Date(); sessions[key] = s
        release(s.creatureID)
        onState(key, s.project, nil)   // not "done": nothing to count or announce
    }

    /// Codex and Gemini: a Gremlet joins each one while it's busy, and is let go once it's done.
    private func follow(_ busy: [AIActivity.Busy]) {
        let live = Dictionary(busy.map { ("ai-\($0.ai)-\($0.session)", $0) }, uniquingKeysWith: { a, _ in a })
        for (key, b) in live {
            if var s = sessions[key], s.finishedAt == nil, worker(s.creatureID)?.job?.kind == .claude { s.lastEvent = Date(); s.idleChecks = 0; sessions[key] = s; continue }
            guard let window = Self.window(of: b),
                  let id = world.startJob(windowID: window, craft: .garden, prefer: own(key)) else { continue }
            sessions[key] = Session(creatureID: id, project: b.ai, lastEvent: Date(), finishedAt: nil, ai: b.ai)
        }
        for (key, var s) in sessions where s.ai != "Claude" && s.finishedAt == nil && live[key] == nil {
            // Quiet for a few checks running, not just between two steps.
            s.idleChecks += 1; sessions[key] = s
            guard s.idleChecks >= (s.ai == "Gemini" ? 4 : 2) else { continue }
            s.finishedAt = Date(); sessions[key] = s
            guard let c = worker(s.creatureID), c.job != nil, !isHeld(c.id) else { continue }
            world.finishJob(c.id)
            overlay.showBubble("\(s.ai) is all done.", on: c.id, seconds: 8)
        }
    }

    /// The front-most window of the app this AI runs in: its own app, or the terminal its command is running in.
    private static func window(of b: AIActivity.Busy) -> Int? {
        if b.ai == "Codex", !b.inTerminal, let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").first,
           let w = ProcessTree.frontWindow(forDescendant: app.processIdentifier) { return w }
        // The command working in that folder first, if several are open.
        let pids = ProcessTree.pids(named: b.ai.lowercased())
        let there = pids.filter { b.folder != nil && ProcessTree.folder(of: $0) == b.folder }
        return (there + pids).lazy.compactMap { ProcessTree.frontWindow(forDescendant: $0) }.first
    }

    /// Which AI a Gremlet is helping ("Claude", "Codex", "Gemini").
    func ai(for id: Int) -> String { sessions.values.first { $0.creatureID == id }?.ai ?? "Claude" }

    private func worker(_ id: Int) -> Creature? { world.creatures.first { $0.id == id } }

    /// Every few seconds, asks Terminal (or iTerm) which window holds each Claude session's tab, by its tty, so the
    /// tree, ivy and ledges follow a tab dragged out into its own window. macOS asks once whether Gremlets may
    /// control Terminal; if you say no, everything stays where the session started.
    private func followTabs(_ now: Date) {
        guard now.timeIntervalSince(lastTabCheck) > 3, tabLookup == nil else { return }
        lastTabCheck = now
        let live = sessions.filter { $0.value.tty != nil && $0.value.finishedAt == nil && ["Terminal", "iTerm2"].contains($0.value.app ?? "") }
        guard !live.isEmpty, UserDefaults.standard.object(forKey: "followTabs") as? Bool ?? true else { return }
        var lines: [String] = []
        for (key, s) in live {
            guard let tty = s.tty else { continue }
            if s.app == "Terminal" {
                lines.append(#"tell application "Terminal""#)
                lines.append(#"repeat with w in windows"#)
                lines.append(#"repeat with t in tabs of w"#)
                lines.append(#"if tty of t is "/dev/\#(tty)" then set out to out & "\#(key)=" & (id of w) & linefeed"#)
                lines.append("end repeat")
                lines.append("end repeat")
                lines.append("end tell")
            } else {
                // iTerm's window ids aren't window-server ids: it can't be followed this way.
                continue
            }
        }
        guard !lines.isEmpty else { return }
        let script = (["set out to \"\""] + lines + ["return out"]).joined(separator: "\n")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async {
                guard let self else { return }
                self.tabLookup = nil
                if proc.terminationStatus != 0 { return }
                for line in out.split(separator: "\n") {
                    let parts = line.split(separator: "=")
                    guard parts.count == 2, let s = self.sessions[String(parts[0])], let wid = Int(parts[1].trimmingCharacters(in: .whitespaces)) else { continue }
                    if let c = self.worker(s.creatureID), c.job?.windowID != wid {
                        self.world.moveClaudeSession(workerID: s.creatureID, project: s.project, to: wid)
                    }
                }
            }
        }
        tabLookup = p
        do { try p.run() } catch { tabLookup = nil }
    }

    /// The Gremlet working on a session (to bring its window forward from the phone).
    func creatureID(session: String) -> Int? { sessions[session]?.creatureID }

    /// The project a Gremlet is working on (nil when it isn't on a Claude session).
    func project(ofCreature id: Int) -> String? {
        sessions.first { $0.value.creatureID == id && !$0.key.hasPrefix("showcase-") }?.value.project
    }

    /// Sessions open now (key → project), minus the scripted demo.
    var openSessions: [String: String] {
        sessions.filter { !$0.key.hasPrefix("showcase-") }.mapValues(\.project)
    }

    private func close(_ session: String) {
        if let r = sessionLog.end(session) { onSessionEnded(r, world.bonsaiBook[r.project]) }
    }

    private func endAll() {
        for (key, s) in sessions { world.endJob(s.creatureID); world.bonsaiEnd(project: s.project); close(key) }
        sessions.removeAll()
    }
}

/// How many things the Gremlets made while Claude worked, per day (UserDefaults).
final class CreationLog {
    private let key = "creations.v1"
    private var days: [String: [String: Int]] = [:]

    init() { days = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Int]] ?? [:] }

    func add(_ craft: Craft) {
        days[BondStore.dayKey(), default: [:]][craft.rawValue, default: 0] += 1
        UserDefaults.standard.set(days, forKey: key)
    }

    var total: Int { days.values.reduce(0) { $0 + $1.values.reduce(0, +) } }
    var todayCount: Int { (days[BondStore.dayKey()] ?? [:]).values.reduce(0, +) }

    /// e.g. "2 flowers · 1 painting", or nil if nothing yet today.
    var todaySummary: String? {
        let today = days[BondStore.dayKey()] ?? [:]
        let parts = Craft.allCases.compactMap { c -> String? in
            guard let n = today[c.rawValue], n > 0 else { return nil }
            return "\(n) \(c.noun)\(n == 1 ? "" : c.noun.hasSuffix("x") ? "es" : "s")"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Finds the window a Claude session runs in: walk up from the hook's process to its ancestors (shell → claude →
/// Terminal / VS Code / the Claude app...) and take the front-most window any of them owns. Uses only process ids and
/// window bounds, never window titles or contents.
enum ProcessTree {
    /// Running commands with this name.
    static func pids(named name: String) -> [Int32] {
        var all = [Int32](repeating: 0, count: 4096)
        let n = proc_listallpids(&all, Int32(all.count * MemoryLayout<Int32>.stride))
        guard n > 0 else { return [] }
        return all.prefix(Int(n)).filter { pid in
            var buf = [CChar](repeating: 0, count: 256)
            guard proc_name(pid, &buf, 256) > 0 else { return false }
            let own = String(cString: buf)
            // (Gemini's command is a script: the process is called node, and the name is what it runs.)
            return own == name || (own == "node" && arguments(of: pid).prefix(3).contains { ($0 as NSString).lastPathComponent == name })
        }
    }

    private static func arguments(of pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = buf.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // The count, the program's path, some padding, then its arguments one after another.
        return buf[4..<size].split(separator: 0).dropFirst().prefix(max(0, min(count, 8))).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The folder a command is working in.
    static func folder(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
    }

    static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let pp = info.kp_eproc.e_ppid
        return pp > 1 ? pp : nil
    }

    static func ancestors(of pid: Int32) -> [Int32] {
        var out: [Int32] = [pid]
        var cur = pid
        while out.count < 32, let p = parent(of: cur) { out.append(p); cur = p }
        return out
    }

    /// The controlling terminal (e.g. "ttys003") of the nearest ancestor that has one.
    static func tty(forDescendant pid: Int32) -> String? {
        for p in ancestors(of: pid) {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, p]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { continue }
            let dev = info.kp_eproc.e_tdev
            if dev != -1, let name = devname(dev, S_IFCHR) { return String(cString: name) }
        }
        return nil
    }

    /// The name of the app the session's window belongs to ("Terminal", "iTerm2", "Code"...).
    static func terminalApp(forDescendant pid: Int32) -> String? {
        let family = Set(ancestors(of: pid).map { pid_t($0) })
        return NSWorkspace.shared.runningApplications.first { family.contains($0.processIdentifier) }?.localizedName
    }

    static func frontWindow(forDescendant pid: Int32) -> Int? {
        let family = Set(ancestors(of: pid).map(Int.init))
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let owner = w[kCGWindowOwnerPID as String] as? Int, family.contains(owner),
                  let b = w[kCGWindowBounds as String] as? [String: Double], (b["Width"] ?? 0) >= 80, (b["Height"] ?? 0) >= 40
            else { continue }
            return w[kCGWindowNumber as String] as? Int
        }
        return nil
    }
}
