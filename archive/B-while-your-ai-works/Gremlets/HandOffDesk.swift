import AppKit
import GremletsCore

/// Hand-offs, Mac side (GremletsCore/HandOff.swift has the logic): each task runs Claude Code headless in its own git
/// worktree, talks back through a small MCP server (plan, permissions, progress, stuck, done), and comes back as a
/// card with proof. Ship it applies the change to your project (and commits it, when nothing else was in progress);
/// Undo takes it back out.
final class HandOffDesk {
    struct Hooks {
        /// Plays a Claude event on the desktop (start, tool, attention, done, end) for the task's Gremlet.
        var buddy: (_ query: [String: String]) -> Void = { _ in }
        /// The Gremlet (creature id, species id) on a task's session.
        var gremletOf: (_ session: String) -> (id: Int, species: String)? = { _ in nil }
        var say: (_ text: String, _ creature: Int?) -> Void = { _, _ in }
        var celebrate: (_ creature: Int?) -> Void = { _ in }
        /// Tells the phone (alert title, body, category, task id).
        var alert: (_ title: String, _ body: String, _ category: String, _ task: String) -> Void = { _, _, _, _ in }
        /// Projects the Mac knows about.
        var known: () -> [KnownProject] = { [] }
    }
    var hooks = Hooks()
    /// Anything changed (the quick bar and the phone redraw).
    var onChange: () -> Void = {}

    static let maxRunning = 2
    static let timeLimit: Double = 2 * 3600

    private(set) var tasks: [HandOffTask] = []
    private(set) var book = ShipBook()
    /// Folder → standing rules ("Tell it more" you asked it to remember).
    private var rules: [String: [String]] = [:]
    /// Folder → command beginnings that are always allowed there.
    private var allowed: [String: [String]] = [:]
    private var runners: [String: ClaudeRunner] = [:]
    /// Each task's answers from the MCP tools: done info and stuck info.
    private var finishing: [String: (summary: String, tests: String?, command: String?, risks: [String])] = [:]
    private var stuck: [String: String] = [:]
    /// Tool calls waiting on you: ask id → reply.
    private var waiting: [String: ([String: Any]) -> Void] = [:]
    private var bridge: SidekickBridge?
    private var port: UInt16 = 0
    private let token = UUID().uuidString
    private let gitQueue = DispatchQueue(label: "gremlets.handoff.git", qos: .userInitiated)
    private var timer: Timer?

    static var home: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gremlets/Tasks", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func folder(_ id: String) -> URL {
        let u = home.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func shots(_ id: String) -> URL {
        let u = folder(id).appendingPathComponent("shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    init() {
        let d = UserDefaults.standard
        if let data = try? Data(contentsOf: Self.home.appendingPathComponent("tasks.json")),
           let t = try? JSONDecoder().decode([HandOffTask].self, from: data) { tasks = t }
        if let data = d.data(forKey: "handoff.book"), let b = try? JSONDecoder().decode(ShipBook.self, from: data) { book = b }
        rules = d.dictionary(forKey: "handoff.rules") as? [String: [String]] ?? [:]
        allowed = d.dictionary(forKey: "handoff.allowed") as? [String: [String]] ?? [:]
        // Runs cut short by a quit come back as stuck, with whatever they changed.
        for i in tasks.indices where tasks[i].state.isActive {
            tasks[i].state = .stuck
            tasks[i].result = tasks[i].result ?? HandOffResult(summary: "Gremlets was closed while this was running.", tried: "It stopped part way. Try again, or Tell it more to carry on.")
            tasks[i].ask = nil
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.pump() }
    }

    // MARK: Lists

    var open: [HandOffTask] { tasks.filter { $0.state.isOpen }.sorted { $0.created > $1.created } }
    var ready: [HandOffTask] { tasks.filter { $0.state == .ready || $0.state == .stuck || $0.state == .failed }.sorted { $0.updated < $1.updated } }
    var needsYou: [HandOffTask] { tasks.filter { $0.state == .asking } }
    var working: [HandOffTask] { tasks.filter { $0.state.isActive && $0.state != .asking } }
    var queued: [HandOffTask] { tasks.filter { $0.state == .queued } }
    var recentlyShipped: [HandOffTask] {
        let day = Date().timeIntervalSince1970 - 86_400
        return tasks.filter { $0.state == .shipped && ($0.shippedAt ?? 0) > day }.sorted { ($0.shippedAt ?? 0) > ($1.shippedAt ?? 0) }
    }
    func task(_ id: String) -> HandOffTask? { tasks.first { $0.id == id } }
    var inboxCount: Int { Set(ready.map { $0.race ?? $0.id }).count }
    func rarity(_ gremlet: String?) -> OrbRarity { gremlet.map { book.rarity($0) } ?? .common }
    var ships: DeskShips { DeskShips(book, now: Date()) }
    /// The two sides of a race, if this task is in one.
    func raceMates(_ t: HandOffTask) -> [HandOffTask] { t.race.map { r in tasks.filter { $0.race == r }.sorted { ($0.variant ?? 0) < ($1.variant ?? 0) } } ?? [t] }
    func night(_ creature: Int) -> Bool { tasks.contains { $0.night && $0.state.isActive && hooks.gremletOf(Self.session($0.id))?.id == creature } }

    func canPR(_ t: HandOffTask) -> Bool { t.prURL == nil && Self.gh != nil && (remotes(t.folder).contains { $0.contains("github.com") }) }
    func shotPaths(_ t: HandOffTask) -> (before: String?, after: String?) {
        let dir = Self.shots(t.id).path, fm = FileManager.default
        let before = ["\(dir)/before.png", t.context?.image].compactMap { $0 }.first { fm.fileExists(atPath: $0) }
        let after = "\(dir)/after.png"
        return (before, fm.fileExists(atPath: after) ? after : nil)
    }

    // MARK: Hand it off

    /// Starts (or queues) a task. Returns the tasks made (two for a race).
    @discardableResult
    func handOff(_ raw: String, project: KnownProject, context: HandOffContext?, from: String = "mac") -> [HandOffTask] {
        let r = HandOffRequest.parse(raw)
        guard !r.text.isEmpty else { return [] }
        let now = Date()
        var made: [HandOffTask] = []
        let race = r.race ? HandOffTask.newID() : nil
        for v in 0..<(r.race ? 2 : 1) {
            var t = HandOffTask(prompt: r.text, project: project.name, folder: project.path, context: context, at: now.timeIntervalSince1970)
            t.from = from
            t.race = race; t.variant = race == nil ? nil : v
            if r.race { t.title = DeskText.clip(t.title, 40) + (v == 0 ? " (A)" : " (B)") }
            switch r.when {
            case .now: break
            case .whenFree: t.whenFree = true
            case .tonight: t.notBefore = HandOffRequest.tonight(from: now).timeIntervalSince1970; t.night = true
            }
            // Keep the window's picture with the task (it's the "before" shot).
            if let img = context?.image, FileManager.default.fileExists(atPath: img) {
                let dest = Self.folder(t.id).appendingPathComponent("screen" + (img.hasSuffix(".png") ? ".png" : ".jpg"))
                try? FileManager.default.copyItem(at: URL(fileURLWithPath: img), to: dest)
                t.context?.image = dest.path
            }
            tasks.append(t); made.append(t)
        }
        trim(); save(); onChange()
        pump()
        return made
    }

    private func trim() {
        // Keep open tasks, and the last 30 closed ones.
        let closed = tasks.filter { !$0.state.isOpen }.sorted { $0.updated > $1.updated }
        guard closed.count > 30 else { return }
        let drop = Set(closed.dropFirst(30).map(\.id))
        for id in drop { try? FileManager.default.removeItem(at: Self.home.appendingPathComponent(id)) }
        tasks.removeAll { drop.contains($0.id) }
    }

    /// Starts what can start: at most two at once; "when you're free" only when nothing else runs; tonight's at 11 pm.
    func pump() {
        let now = Date().timeIntervalSince1970
        var running = tasks.filter { $0.state.isActive }.count
        for t in tasks.filter({ $0.state == .queued }).sorted(by: { $0.created < $1.created }) {
            guard running < Self.maxRunning else { break }
            if let nb = t.notBefore, nb > now { continue }
            if t.whenFree && running > 0 { continue }
            running += 1
            start(t.id)
        }
    }

    private func update(_ id: String, _ change: (inout HandOffTask) -> Void) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        change(&tasks[i])
        tasks[i].updated = Date().timeIntervalSince1970
        save(); onChange()
    }

    static func session(_ id: String) -> String { "task-\(id)" }

    private func play(_ t: HandOffTask, _ event: String, _ extra: [String: String] = [:]) {
        var q = ["event": event, "session": Self.session(t.id), "project": DeskText.clip(t.title, 32), "pid": "0"]
        for (k, v) in extra { q[k] = v }
        hooks.buddy(q)
    }

    // MARK: Running

    private func start(_ id: String) {
        guard let t = task(id) else { return }
        update(id) {
            $0.state = .planning; $0.stage = "Getting a copy of \(t.project) ready"; $0.started = Date().timeIntervalSince1970
            if HandOffNight.isNight(Date()) { $0.night = true }
        }
        play(t, "start")
        if let g = hooks.gremletOf(Self.session(id)) { update(id) { $0.gremlet = g.species } }
        gitQueue.async { [weak self] in
            guard let self else { return }
            let prepared = self.prepare(t)
            DispatchQueue.main.async {
                switch prepared {
                case .failure(let e):
                    self.update(id) { $0.state = .failed; $0.result = HandOffResult(summary: e.description); $0.ended = Date().timeIntervalSince1970 }
                    self.play(t, "end")
                    self.pump()
                case .success(let (wt, base)):
                    self.update(id) { $0.worktree = wt; $0.base = base; $0.branch = $0.branchName }
                    self.run(id, message: HandOffPrompt.message(task: t), resume: nil)
                }
            }
        }
    }

    private struct Oops: Error, CustomStringConvertible { let description: String }

    /// The task's own worktree, from your project as it is right now (uncommitted edits included).
    private func prepare(_ t: HandOffTask) -> Result<(String, String), Oops> {
        guard let root = Self.git(t.folder, ["rev-parse", "--show-toplevel"])?.trimmed, !root.isEmpty else {
            return .failure(Oops(description: "\(t.project) isn't a git repo, so there's no safe copy to work in. Run `git init` there and commit once, then hand it off again."))
        }
        guard let head = Self.git(root, ["rev-parse", "HEAD"])?.trimmed, !head.isEmpty else {
            return .failure(Oops(description: "\(t.project) has no commits yet. Commit once, then hand it off again."))
        }
        // `git stash create` makes a commit of your uncommitted changes without touching your files.
        let stash = Self.git(root, ["stash", "create", "Gremlets hand-off base"])?.trimmed ?? ""
        let base = stash.isEmpty ? head : stash
        let dir = Self.folder(t.id).appendingPathComponent(t.project.isEmpty ? "work" : t.project.replacingOccurrences(of: "/", with: "-")).path
        if !FileManager.default.fileExists(atPath: dir) {
            guard Self.git(root, ["worktree", "add", "-b", t.branchName, dir, base]) != nil else {
                return .failure(Oops(description: "Couldn't make a working copy of \(t.project) (git worktree add failed)."))
            }
        }
        return .success((dir, base))
    }

    private func mcpConfig(_ id: String) -> String? {
        let script = Self.home.appendingPathComponent("task-mcp.py")
        try? Self.script.write(to: script, atomically: true, encoding: .utf8)
        if bridge == nil {
            let b = SidekickBridge(token: token) { [weak self] tool, args, reply in self?.tool(tool, args, reply) }
            guard let p = b.start() else { return nil }
            bridge = b; port = p
        }
        let cfg: [String: Any] = ["mcpServers": ["gremlets_task": ["command": "/usr/bin/python3", "args": [script.path],
                                                                  "env": ["TASK_PORT": String(port), "TASK_TOKEN": token, "TASK_ID": id]]]]
        let file = Self.folder(id).appendingPathComponent("mcp.json")
        guard let data = try? JSONSerialization.data(withJSONObject: cfg) else { return nil }
        FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
        return file.path
    }

    private func run(_ id: String, message: String, resume: String?) {
        guard let t = task(id), let wt = t.worktree, let cfg = mcpConfig(id) else {
            update(id) { $0.state = .failed; $0.result = HandOffResult(summary: "Couldn't start the task's tools.") }
            return
        }
        let shots = Self.shots(id).path
        let big = resume == nil && HandOffSize.plansFirst(t.prompt, hasErrorOnScreen: t.context?.selection?.lowercased().contains("error") == true)
        let raceHint = t.variant.map { HandOffPrompt.raceHints[$0 % 2] }
        let system = HandOffPrompt.system(task: t, plansFirst: big, rules: rules[t.folder] ?? [], shots: shots, raceHint: raceHint)
        var args = ["-p", "--permission-mode", "acceptEdits", "--permission-prompt-tool", "mcp__gremlets_task__approve",
                    "--mcp-config", cfg, "--allowedTools", "mcp__gremlets_task", "--append-system-prompt", system]
        if let resume { args += ["--resume", resume] }
        finishing[id] = nil; stuck[id] = nil
        update(id) { $0.state = big ? .planning : .working; $0.stage = big ? "Reading the code to make a plan" : "On it"; $0.ask = nil }
        let runner = runners[id] ?? ClaudeRunner()
        runners[id] = runner
        runner.stream(args, stdin: message, env: ["GREMLETS_TASK": id], timeout: Self.timeLimit, cwd: URL(fileURLWithPath: wt), event: { [weak self] e in
            self?.event(id, e)
        }, done: { [weak self] _, failure in
            self?.finished(id, failure: failure)
        })
    }

    private func event(_ id: String, _ e: [String: Any]) {
        if e["type"] as? String == "system", let s = e["session_id"] as? String, task(id)?.session != s { update(id) { $0.session = s } }
        guard e["type"] as? String == "assistant", let t = task(id),
              let content = (e["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }
        for c in content where c["type"] as? String == "tool_use" {
            let name = c["name"] as? String ?? ""
            if name.hasPrefix("mcp__gremlets_task") { continue }
            let cmd = ((c["input"] as? [String: Any])?["command"] as? String) ?? ""
            let test = cmd.range(of: #"\b(test|tests|pytest|jest|vitest|swift test|cargo test|go test|xcodebuild)\b"#, options: .regularExpression) != nil
            play(t, "tool", ["tool": name, "kind": test ? "test" : ""])
            if test, t.state == .working { update(id) { $0.state = .testing; $0.stage = "Running the tests" } }
            else if ["Edit", "Write", "MultiEdit"].contains(name), t.state == .planning { update(id) { $0.state = .working; $0.stage = "Making the change" } }
        }
    }

    /// The MCP tools, from the task's Claude.
    private func tool(_ tool: String, _ args: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        guard let id = args["task"] as? String, let t = task(id) else { reply(["error": "No such task. Stop now."]); return }
        switch tool {
        case "stage":
            let stage = (args["stage"] as? String ?? "").lowercased()
            let text = DeskText.clip(args["text"] as? String ?? "", 80)
            update(id) {
                if $0.state != .asking { $0.state = stage == "testing" ? .testing : stage == "planning" ? .planning : .working }
                if !text.isEmpty { $0.stage = text }
            }
            reply(["text": "ok"])
        case "plan":
            let steps = (args["steps"] as? [String] ?? []).prefix(5).map { DeskText.clip($0, 120) }
            let question = (args["question"] as? String).map { DeskText.clip($0, 300) }
            var options = (args["options"] as? [String] ?? []).prefix(3).map { DeskText.clip($0, 40) }
            if question == nil || options.isEmpty { options = ["Go ahead"] + (question == nil ? [] : []) }
            let ask = HandOffAsk(id: DeskAsk.newID(), kind: .plan, text: question ?? "Here's the plan. Go ahead?", options: Array(options))
            update(id) { $0.plan = Array(steps); $0.ask = ask; $0.state = .asking; $0.stage = "Waiting for you to OK the plan" }
            waiting[ask.id] = reply
            play(t, "attention")
            hooks.alert("\(t.project): \(t.title)", question ?? "Here's the plan. Tap to OK it.", "TASK_ASK", id)
        case "approve":
            let name = args["tool_name"] as? String ?? ""
            let input = args["input"] as? [String: Any] ?? [:]
            let decision = HandOffPermit.decide(tool: name, input: input, remembered: allowed[t.folder] ?? [])
            if decision == .allow { reply(["decision": ["behavior": "allow", "updatedInput": input]]); return }
            let cmd = (input["command"] as? String).map { DeskText.clip($0, 300) }
            let what = cmd.map { "Run `\($0)`?" } ?? "Use \(name.replacingOccurrences(of: "mcp__", with: "").replacingOccurrences(of: "__", with: " "))?"
            let ask = HandOffAsk(id: DeskAsk.newID(), kind: .permission, text: what,
                                 options: cmd == nil ? ["Allow", "Deny"] : ["Allow", "Always for \(t.project)", "Deny"], command: cmd)
            let before = t.state
            update(id) { $0.ask = ask; $0.state = .asking }
            waiting[ask.id] = { [weak self] answer in
                self?.update(id) { $0.state = before == .asking ? .working : before; $0.ask = nil }
                let choice = answer["text"] as? String ?? "Deny"
                if choice.hasPrefix("Always"), let cmd {
                    self?.allowed[t.folder, default: []].append(HandOffPermit.rememberKey(cmd))
                    UserDefaults.standard.set(self?.allowed, forKey: "handoff.allowed")
                }
                reply(choice == "Deny" ? ["decision": ["behavior": "deny", "message": "The user said no. Find another way, or call gremlets_stuck."]]
                                       : ["decision": ["behavior": "allow", "updatedInput": input]])
            }
            play(t, "attention", ["kind": "permission"])
            hooks.alert("\(t.project): \(t.title)", what, "TASK_ASK", id)
            // Unanswered for 30 minutes: no.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1800) { [weak self] in
                guard let self, let r = self.waiting.removeValue(forKey: ask.id) else { return }
                r(["text": "Deny"])
            }
        case "stuck":
            stuck[id] = [args["tried"] as? String, (args["guess"] as? String).map { "Best guess: \($0)" }].compactMap { $0 }.joined(separator: "\n")
            reply(["text": "Thanks. Stop now; the user will see what you tried."])
        case "done":
            finishing[id] = (DeskText.clip(args["summary"] as? String ?? "", 600), (args["tests"] as? String).flatMap { ["passed", "failed"].contains($0) ? $0 : nil },
                             (args["test_command"] as? String).map { DeskText.clip($0, 120) }, (args["risks"] as? [String] ?? []).prefix(3).map { DeskText.clip($0, 80) })
            reply(["text": "Thanks. Stop now."])
        default:
            reply(["error": "Unknown tool."])
        }
    }

    /// You answered a plan question or a permission (from the quick bar, or the phone).
    func answer(_ id: String, _ text: String) {
        guard let t = task(id), let ask = t.ask else { return }
        if ask.kind == .remember {
            if text.lowercased().hasPrefix("remember"), let rule = ask.command { rules[t.folder, default: []].append(rule); UserDefaults.standard.set(rules, forKey: "handoff.rules") }
            update(id) { $0.ask = nil }
            return
        }
        guard let reply = waiting.removeValue(forKey: ask.id) else { return }
        if ask.kind == .plan {
            update(id) { $0.ask = nil; $0.state = .working; $0.stage = "Building it" }
            play(t, "start")
            reply(["text": text == "Go ahead" ? "The user says: go ahead with the plan." : "The user answered: \(text). Go ahead."])
        } else {
            reply(["text": text])
        }
    }

    private func finished(_ id: String, failure: ClaudeRunner.Failure?) {
        guard let t = task(id) else { return }
        // Anything still waiting on you can't be answered now.
        if let a = t.ask, a.kind != .remember { waiting[a.id] = nil }
        if t.state == .discarded { return }
        let done = finishing.removeValue(forKey: id)
        let stuckText = stuck.removeValue(forKey: id)
        update(id) { $0.stage = "Checking the change"; $0.ask = nil }
        gitQueue.async { [weak self] in
            guard let self, let wt = t.worktree, let base = t.base else { return }
            let review = self.collect(wt: wt, base: base, task: t)
            DispatchQueue.main.async {
                var result = HandOffResult(summary: done?.summary.isEmpty == false ? done!.summary
                                            : (failure?.description ?? (stuckText == nil ? "Done." : "It got stuck.")),
                                           tests: done?.tests ?? review?.tests, testCommand: done?.command,
                                           files: review?.fileCount ?? 0, added: review?.added ?? 0, removed: review?.removed ?? 0)
                let files = review?.files.map { HandOffRisks.File(path: $0.path, status: $0.status, added: $0.added, removed: $0.removed) } ?? []
                var risks = HandOffRisks.scan(files, tests: result.tests)
                for r in done?.risks ?? [] where !risks.contains(r) { risks.append(r) }
                result.risks = Array(risks.prefix(5))
                if let stuckText { result.tried = stuckText }
                else if failure != nil { result.tried = failure?.description }
                let state: HandOffState = stuckText != nil || (failure != nil && result.files == 0) ? .stuck
                    : (result.files == 0 && done == nil ? .failed : .ready)
                self.update(id) { $0.result = result; $0.state = state; $0.stage = nil; $0.ended = Date().timeIntervalSince1970 }
                self.proofs[id] = review
                self.play(t, "done", ["summary": result.summary])
                let g = self.hooks.gremletOf(Self.session(id))?.id
                switch state {
                case .ready:
                    self.hooks.say("Ready: \(t.title)", g)
                    if let race = t.race, self.tasks.filter({ $0.race == race }).allSatisfy({ !$0.state.isActive && $0.state != .queued }) {
                        self.hooks.alert("Race finished: \(t.project)", "Both Gremlets are back. Pick the winner.", "TASK_RACE", id)
                    } else if t.race == nil {
                        self.hooks.alert("Ready: \(t.title)", "\(result.line). \(DeskText.clip(result.summary, 140))", "TASK_READY", id)
                    }
                case .stuck:
                    self.hooks.say("I got stuck on \(t.title)", g)
                    self.hooks.alert("Stuck: \(t.title)", DeskText.clip(result.tried ?? result.summary, 160), "TASK_STUCK", id)
                default:
                    self.hooks.alert("Didn't finish: \(t.title)", DeskText.clip(result.summary, 160), "TASK_STUCK", id)
                }
                self.pump()
            }
        }
    }

    /// The change as a review (and a patch file kept with the task). Commits it on the task's branch first.
    private var proofs: [String: DeskReview] = [:]
    func review(_ id: String) -> DeskReview? {
        if let r = proofs[id] { return r }
        guard let t = task(id), let wt = t.worktree, let base = t.base, FileManager.default.fileExists(atPath: wt) else { return nil }
        let r = collect(wt: wt, base: base, task: t)
        proofs[id] = r
        return r
    }

    private func collect(wt: String, base: String, task t: HandOffTask) -> DeskReview? {
        _ = Self.git(wt, ["add", "-A"])
        if !(Self.git(wt, ["diff", "--cached", "--quiet"]) != nil) {
            _ = Self.git(wt, ["-c", "user.name=Gremlets", "-c", "user.email=gremlets@localhost", "commit", "-q", "--no-verify", "-m", "Gremlets: \(t.title)"])
        }
        let patch = Self.git(wt, ["diff", "--binary", "-M", base, "HEAD"], limit: 50_000_000) ?? ""
        try? patch.write(to: Self.folder(t.id).appendingPathComponent("change.patch"), atomically: true, encoding: .utf8)
        var files: [DeskReview.File] = []
        let status = Dictionary((Self.git(wt, ["diff", "--name-status", "-M", base, "HEAD"]) ?? "").split(separator: "\n").compactMap { l -> (String, String)? in
            let p = l.split(separator: "\t"); guard p.count >= 2 else { return nil }
            return (String(p.last!), String(p[0].prefix(1)))
        }, uniquingKeysWith: { a, _ in a })
        for l in (Self.git(wt, ["diff", "--numstat", "-M", base, "HEAD"]) ?? "").split(separator: "\n") {
            let p = l.split(separator: "\t"); guard p.count >= 3 else { continue }
            var path = String(p[2])
            if path.contains(" => "), let last = path.split(separator: "}").last, path.contains("{") {
                path = path.replacingOccurrences(of: #"\{[^}]* => ([^}]*)\}"#, with: "$1", options: .regularExpression); _ = last
            } else if path.contains(" => ") { path = String(path.split(separator: " ").last ?? "") }
            files.append(DeskReview.File(path: path, status: status[path] ?? "M", added: Int(p[0]) ?? 0, removed: Int(p[1]) ?? 0))
        }
        guard !files.isEmpty else { return nil }
        let text = Self.git(wt, ["diff", "-M", base, "HEAD"], limit: 200_000) ?? ""
        return DeskReview(id: t.id, project: t.project, branch: t.branchName, files: files, diff: text, tests: nil, testCommand: nil,
                          summary: nil, at: Date().timeIntervalSince1970)
    }

    // MARK: Your decision

    /// Ship it: the change goes into your project. Committed when nothing else was in progress; otherwise added to
    /// your files for you to commit with the rest.
    func ship(_ id: String, done: @escaping (String) -> Void = { _ in }) {
        guard let t = task(id), t.state == .ready || t.state == .stuck else { return }
        let patch = Self.folder(id).appendingPathComponent("change.patch")
        update(id) { $0.stage = "Shipping" }
        gitQueue.async { [weak self] in
            guard let self else { return }
            let root = Self.git(t.folder, ["rev-parse", "--show-toplevel"])?.trimmed ?? t.folder
            let size = (try? FileManager.default.attributesOfItem(atPath: patch.path)[.size] as? Int) ?? 0
            guard size > 0 else { DispatchQueue.main.async { self.update(id) { $0.stage = nil }; done("There's no change to ship.") }; return }
            let clean = (Self.git(root, ["status", "--porcelain"]) ?? "x").trimmed.isEmpty
            guard Self.git(root, ["apply", "--3way", "--whitespace=nowarn", patch.path]) != nil
                    || Self.git(root, ["apply", "--whitespace=nowarn", patch.path]) != nil else {
                DispatchQueue.main.async {
                    self.update(id) { $0.stage = nil }
                    done("Couldn't ship it cleanly: your files changed in the same places. It's on branch \(t.branchName) if you want to merge it by hand.")
                }
                return
            }
            var commit: String?
            if clean {
                _ = Self.git(root, ["add", "-A"])
                if Self.git(root, ["commit", "-q", "-m", "\(t.title)\n\nHanded off to a Gremlet and shipped from Gremlets."]) != nil {
                    commit = Self.git(root, ["rev-parse", "HEAD"])?.trimmed
                }
            }
            self.cleanUp(t, root: root, keepBranch: false)
            DispatchQueue.main.async {
                self.shipped(id, commit: commit, patch: patch.path)
                done(commit != nil ? "Shipped and committed in \(t.project)." : "Shipped into \(t.project)'s files (not committed, since you had other changes in progress).")
            }
        }
    }

    private func shipped(_ id: String, commit: String?, patch: String) {
        guard let t = task(id) else { return }
        update(id) { $0.state = .shipped; $0.shipCommit = commit; $0.shipPatch = patch; $0.shippedAt = Date().timeIntervalSince1970; $0.stage = nil; $0.ask = nil }
        let g = hooks.gremletOf(Self.session(id))
        let species = t.gremlet ?? g?.species ?? "gremlet"
        let up = book.ship(gremlet: species, at: Date(), race: t.race != nil, night: t.night)
        saveBook()
        hooks.celebrate(g?.id)
        if let up { hooks.say("My orb turned \(up.name)! ✨", g?.id) }
        play(t, "end")
        // The other side of a race cheers and goes home.
        if let race = t.race {
            for other in tasks where other.race == race && other.id != id && other.state.isOpen {
                discard(other.id, quietly: true)
                if let og = hooks.gremletOf(Self.session(other.id))?.id { hooks.say("Yay, \(t.title.hasSuffix("(A)") ? "A" : "B") wins! 🎉", og) }
            }
        }
        onChange()
    }

    /// Undo a ship: reverts its commit, or takes its change back out of your files.
    func undo(_ id: String, done: @escaping (String) -> Void = { _ in }) {
        guard let t = task(id), t.state == .shipped else { return }
        gitQueue.async { [weak self] in
            guard let self else { return }
            let root = Self.git(t.folder, ["rev-parse", "--show-toplevel"])?.trimmed ?? t.folder
            var ok = false
            if let c = t.shipCommit { ok = Self.git(root, ["revert", "--no-edit", c]) != nil }
            else if let p = t.shipPatch { ok = Self.git(root, ["apply", "-R", "--whitespace=nowarn", p]) != nil }
            DispatchQueue.main.async {
                if ok {
                    self.update(id) { $0.state = .discarded; $0.stage = "Undone" }
                    self.book.unship(gremlet: t.gremlet ?? "gremlet"); self.saveBook()
                }
                done(ok ? "Undone. \(t.project) is back how it was." : "Couldn't undo it automatically: those lines changed since. Check git log in \(t.project).")
            }
        }
    }

    /// Opens a pull request from the task's branch instead of shipping locally.
    func openPR(_ id: String, done: @escaping (String) -> Void = { _ in }) {
        guard let t = task(id), let wt = t.worktree, let gh = Self.gh else { return }
        update(id) { $0.stage = "Opening a pull request" }
        gitQueue.async { [weak self] in
            guard let self else { return }
            let pushed = Self.git(wt, ["push", "-u", "origin", t.branchName]) != nil
            let url = pushed ? Self.shell(gh, ["pr", "create", "--fill", "--head", t.branchName], cwd: wt)?.trimmed : nil
            DispatchQueue.main.async {
                guard let url, url.hasPrefix("http") else {
                    self.update(id) { $0.stage = nil }
                    done(pushed ? "Pushed the branch, but gh couldn't open the pull request." : "Couldn't push the branch to GitHub.")
                    return
                }
                self.update(id) { $0.prURL = url }
                self.shipped(id, commit: nil, patch: "")
                self.gitQueue.async { self.cleanUp(t, root: t.folder, keepBranch: true) }
                done("Opened a pull request: \(url)")
            }
        }
    }

    /// Try again from scratch (same task, fresh start).
    func tryAgain(_ id: String) {
        guard let t = task(id), let wt = t.worktree, let base = t.base else { return }
        proofs[id] = nil
        try? FileManager.default.removeItem(at: Self.shots(id).appendingPathComponent("after.png"))
        gitQueue.async { [weak self] in
            _ = Self.git(wt, ["reset", "-q", "--hard", base]); _ = Self.git(wt, ["clean", "-qfd"])
            DispatchQueue.main.async {
                self?.update(id) { $0.result = nil; $0.session = nil; $0.plan = nil; $0.rounds += 1 }
                self?.play(t, "start")
                self?.run(id, message: HandOffPrompt.message(task: t) + "\n\n(A first try didn't work out; take a fresh approach.)", resume: nil)
            }
        }
    }

    /// Tell it more: carries on from where it was, then offers to remember what you said.
    func tellMore(_ id: String, _ text: String) {
        guard let t = task(id), t.worktree != nil else { return }
        let text = String(text.prefix(2000))
        proofs[id] = nil
        update(id) { $0.rounds += 1; $0.result = nil }
        play(t, "start")
        run(id, message: "The user looked at your change and says: \(text)\n\nUpdate the change, check it again, and call gremlets_done.", resume: t.session)
        // Once it's back, ask whether to remember it.
        pendingRemember[id] = text
    }
    private var pendingRemember: [String: String] = [:]

    func discard(_ id: String, quietly: Bool = false) {
        guard let t = task(id) else { return }
        runners[id]?.stop()
        if let a = t.ask { waiting.removeValue(forKey: a.id)?(["text": "Deny"]) }
        update(id) { $0.state = .discarded; $0.ask = nil; $0.stage = nil }
        play(t, "end")
        gitQueue.async { [weak self] in self?.cleanUp(t, root: t.folder, keepBranch: false) }
        pump()
    }

    func stop(_ id: String) { runners[id]?.stop() }

    private func cleanUp(_ t: HandOffTask, root: String, keepBranch: Bool) {
        let root = Self.git(root, ["rev-parse", "--show-toplevel"])?.trimmed ?? root
        if let wt = t.worktree { _ = Self.git(root, ["worktree", "remove", "--force", wt]) }
        if !keepBranch { _ = Self.git(root, ["branch", "-D", t.branchName]) }
        _ = Self.git(root, ["worktree", "prune"])
    }

    /// Called when a task comes back from "Tell it more": the "Remember this?" question.
    func offerRemember(_ id: String) {
        guard let text = pendingRemember.removeValue(forKey: id), let t = task(id), t.state == .ready else { return }
        update(id) { $0.ask = HandOffAsk(id: DeskAsk.newID(), kind: .remember, text: "Remember for \(t.project): “\(DeskText.clip(text, 120))”?",
                                         options: ["Remember", "Just this once"], command: text) }
    }

    func rules(for folder: String) -> [String] { rules[folder] ?? [] }
    func forgetRule(_ folder: String, _ rule: String) { rules[folder]?.removeAll { $0 == rule }; UserDefaults.standard.set(rules, forKey: "handoff.rules"); onChange() }

    // MARK: Saving

    private func save() {
        if let data = try? JSONEncoder().encode(tasks) { try? data.write(to: Self.home.appendingPathComponent("tasks.json"), options: .atomic) }
        for (id, _) in pendingRemember where task(id)?.state == .ready { offerRemember(id) }
    }
    private func saveBook() { if let data = try? JSONEncoder().encode(book) { UserDefaults.standard.set(data, forKey: "handoff.book") } }

    // MARK: Git

    static var gh: String? { ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) } }

    private func remotes(_ folder: String) -> [String] {
        (Self.git(folder, ["remote", "-v"]) ?? "").lowercased().split(separator: "\n").map(String.init)
    }

    /// Runs git; nil when it fails.
    static func git(_ dir: String, _ args: [String], limit: Int = 2_000_000) -> String? {
        shell("/usr/bin/git", ["-C", dir] + args, cwd: dir, limit: limit)
    }

    static func shell(_ bin: String, _ args: [String], cwd: String, limit: Int = 2_000_000) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["GIT_TERMINAL_PROMPT"] = "0"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return nil }
        var data = Data()
        let reader = DispatchQueue(label: "gremlets.shell")
        let group = DispatchGroup(); group.enter()
        reader.async { data = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        _ = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); group.wait()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data.prefix(limit), as: UTF8.self)
    }

    // MARK: The task's tools (Python, standard library, stdio MCP)

    static let script = #"""
#!/usr/bin/env python3
"""Gremlets hand-off tools for one task. Talks only to the Gremlets app on 127.0.0.1 with the run's token."""
import json, os, sys, urllib.request

PORT = os.environ.get("TASK_PORT", "0")
TOKEN = os.environ.get("TASK_TOKEN", "")
TASK = os.environ.get("TASK_ID", "")

def obj(props, req=()):
    return {"type": "object", "properties": props, "required": list(req)}

STR = {"type": "string"}
TOOLS = [
    {"name": "gremlets_stage", "description": "Tell the user what you're doing now: stage is planning, building or testing; text is a few plain words.", "inputSchema": obj({"stage": {"type": "string", "enum": ["planning", "building", "testing"]}, "text": {"type": "string", "maxLength": 80}}, ["stage"])},
    {"name": "gremlets_plan", "description": "For bigger tasks, before changing anything: 2 to 4 short plan steps and at most one question with 2 to 3 short options. Waits for the user's answer and returns it.", "inputSchema": obj({"steps": {"type": "array", "items": STR, "maxItems": 5}, "question": {"type": "string", "maxLength": 300}, "options": {"type": "array", "items": STR, "maxItems": 3}}, ["steps"])},
    {"name": "gremlets_stuck", "description": "You've tried three approaches and it still doesn't work, or something outside the code blocks you. Say what you tried and your best guess, then stop.", "inputSchema": obj({"tried": {"type": "string", "maxLength": 800}, "guess": {"type": "string", "maxLength": 400}}, ["tried"])},
    {"name": "gremlets_done", "description": "Call last: a plain-words summary (1 to 3 sentences: what changed and how to see it), whether tests passed, the test command, and risks worth a look.", "inputSchema": obj({"summary": {"type": "string", "maxLength": 600}, "tests": {"type": "string", "enum": ["passed", "failed", "none"]}, "test_command": STR, "risks": {"type": "array", "items": STR, "maxItems": 3}}, ["summary", "tests"])},
    {"name": "approve", "description": "Permission check for Gremlets (used by Claude Code, not by you).", "inputSchema": obj({"tool_name": STR, "input": {"type": "object"}, "tool_use_id": STR}, ["tool_name", "input"])},
]
NAMES = {t["name"] for t in TOOLS}

def call(tool, args):
    args = dict(args); args["task"] = TASK
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/tool", data=json.dumps({"tool": tool, "args": args}).encode(),
                                 headers={"Content-Type": "application/json", "X-Sidekick-Token": TOKEN}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=10800) as r:
            return json.loads(r.read().decode() or "{}")
    except Exception as e:
        return {"error": f"Gremlets didn't answer ({e.__class__.__name__}). Call gremlets_done with what you have."}

def handle(msg):
    method, mid = msg.get("method"), msg.get("id")
    if method == "initialize":
        return {"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": msg.get("params", {}).get("protocolVersion", "2024-11-05"),
                "capabilities": {"tools": {}}, "serverInfo": {"name": "gremlets_task", "version": "1.0"}}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": mid, "result": {"tools": TOOLS}}
    if method == "tools/call":
        p = msg.get("params", {})
        name = p.get("name")
        if name not in NAMES:
            return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32602, "message": f"unknown tool {name}"}}
        short = name.replace("gremlets_", "")
        r = call(short, p.get("arguments") or {})
        if name == "approve":
            d = r.get("decision") or {"behavior": "deny", "message": r.get("error") or "Gremlets didn't answer."}
            return {"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": json.dumps(d)}]}}
        return {"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": r.get("error") or r.get("text") or "ok"}], "isError": bool(r.get("error"))}}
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
    except Exception:
        out = None
    if out is not None:
        sys.stdout.write(json.dumps(out) + "\n")
        sys.stdout.flush()
"""#
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
