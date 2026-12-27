import Foundation

// Hand-offs: see something on screen, hand it to a Gremlet, it comes back done, you ship it.
//
// The Mac runs each task as Claude Code in its own git worktree (Sources/Gremlets/HandOffDesk.swift); this file has
// the parts that don't touch the system: the task itself, which project a screen belongs to, whether a task should
// plan first, which commands a task may run without asking, the risks in a change, the prompt, and the Gremlets'
// rarity orbs. The phone sees tasks as `DeskTask` (in the desk note) and their proof as `DeskTaskProofs`.

// MARK: The task

public enum HandOffState: String, Codable, Sendable, CaseIterable {
    /// Waiting its turn (or for tonight, or for a free moment).
    case queued
    /// Reading the code and writing a short plan.
    case planning
    /// Waiting on you: a plan question, a permission, or it got stuck.
    case asking
    case working
    case testing
    /// Done, with proof: waiting for Ship it / Try again / Tell it more.
    case ready
    case shipped
    /// Thrown away (Discard, or the losing side of a race).
    case discarded
    case stuck
    case failed

    public var isActive: Bool { [.planning, .asking, .working, .testing].contains(self) }
    public var isOpen: Bool { ![.shipped, .discarded].contains(self) }
    /// Plain words for the card.
    public var label: String {
        switch self {
        case .queued: "Queued"
        case .planning: "Planning"
        case .asking: "Needs you"
        case .working: "Building"
        case .testing: "Testing"
        case .ready: "Ready to review"
        case .shipped: "Shipped"
        case .discarded: "Discarded"
        case .stuck: "Stuck"
        case .failed: "Didn't finish"
        }
    }
}

/// What a task is waiting on you for.
public struct HandOffAsk: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Big task: the plan, and at most one question (with one-tap options).
        case plan
        /// It wants to run something that isn't on the safe list.
        case permission
        /// After "Tell it more": remember that for this project?
        case remember
    }
    public var id: String
    public var kind: Kind
    public var text: String
    public var options: [String]
    /// For a permission: the command, so "Always for this project" can remember its first word(s).
    public var command: String?
    public init(id: String, kind: Kind, text: String, options: [String] = [], command: String? = nil) {
        self.id = id; self.kind = kind; self.text = text; self.options = options; self.command = command
    }
}

/// What came back, with proof.
public struct HandOffResult: Codable, Equatable, Sendable {
    public var summary: String
    /// "passed", "failed" or nil (no tests in this project / none run).
    public var tests: String?
    public var testCommand: String?
    public var files: Int
    public var added: Int
    public var removed: Int
    /// Things worth a look before shipping, most important first.
    public var risks: [String]
    /// For a stuck task: what it tried, and its best guess.
    public var tried: String?
    public init(summary: String, tests: String? = nil, testCommand: String? = nil, files: Int = 0, added: Int = 0,
                removed: Int = 0, risks: [String] = [], tried: String? = nil) {
        self.summary = summary; self.tests = tests; self.testCommand = testCommand; self.files = files
        self.added = added; self.removed = removed; self.risks = risks; self.tried = tried
    }
    /// "3 files · +120 −14 · tests passed"
    public var line: String {
        var parts = ["\(files) file\(files == 1 ? "" : "s")", "+\(added) −\(removed)"]
        if let tests { parts.append("tests \(tests)") }
        return parts.joined(separator: " · ")
    }
}

/// What was on screen when you handed it off.
public struct HandOffContext: Codable, Equatable, Sendable {
    public var app: String?
    public var window: String?
    public var url: String?
    public var selection: String?
    public var screenText: String?
    /// A picture of the window (Mac: a file path; it becomes the "before" shot).
    public var image: String?
    public init(app: String? = nil, window: String? = nil, url: String? = nil, selection: String? = nil,
                screenText: String? = nil, image: String? = nil) {
        self.app = app; self.window = window; self.url = url; self.selection = selection; self.screenText = screenText; self.image = image
    }
}

public struct HandOffTask: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// Short title for cards ("Fix the login error").
    public var title: String
    /// What you asked, word for word.
    public var prompt: String
    public var project: String
    /// The project's folder (the git root).
    public var folder: String
    public var context: HandOffContext?
    public var state: HandOffState = .queued
    /// What it's doing right now, in a few words.
    public var stage: String?
    public var plan: [String]?
    public var ask: HandOffAsk?
    public var result: HandOffResult?
    public var created: Double
    public var updated: Double
    public var started: Double?
    public var ended: Double?
    /// Not before this time (tonight's tasks wait until 11 pm).
    public var notBefore: Double?
    /// "When you're free": runs only when nothing else is.
    public var whenFree = false
    /// Started at night (the Gremlet works in a headlamp; the morning briefing counts it).
    public var night = false
    /// A race: both sides share this id; `variant` is 0 or 1.
    public var race: String?
    public var variant: Int?
    /// "Tell it more" rounds so far.
    public var rounds = 0
    /// The Gremlet (species id) doing it.
    public var gremlet: String?
    /// Where it was handed off from: "mac" or "phone".
    public var from: String = "mac"
    // Git and Claude bookkeeping (Mac only).
    public var worktree: String?
    public var branch: String?
    public var base: String?
    public var session: String?
    /// Ship: the commit it made (nil when it was applied without a commit), the patch, when.
    public var shipCommit: String?
    public var shipPatch: String?
    public var shippedAt: Double?
    public var prURL: String?

    public init(id: String = HandOffTask.newID(), prompt: String, project: String, folder: String, context: HandOffContext? = nil,
                at: Double = Date().timeIntervalSince1970) {
        self.id = id; self.prompt = prompt; self.project = project; self.folder = folder; self.context = context
        self.title = HandOffTask.title(for: prompt); self.created = at; self.updated = at
    }

    public static func newID() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<8).map { _ in chars[Int(rng.next() % UInt64(chars.count))] })
    }

    /// A card title from what you typed: the first sentence, capitalised, at most 48 characters.
    public static func title(for prompt: String) -> String {
        var t = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["when you're free:", "when youre free:", "when free:", "tonight:", "race:", "do it:"] where t.lowercased().hasPrefix(prefix) {
            t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if let end = t.firstIndex(where: { ".!?\n".contains($0) }) { t = String(t[..<end]) }
        t = DeskText.clip(t, 48)
        return t.isEmpty ? "A task" : t.prefix(1).uppercased() + t.dropFirst()
    }

    /// The branch name for its worktree: gremlets/fix-the-login-error-ab12.
    public var branchName: String {
        let mapped = String(title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
        let slug = mapped.split(separator: "-").prefix(6).joined(separator: "-")
        return "gremlets/\(slug.isEmpty ? "task" : String(slug.prefix(40)))-\(id.prefix(4))"
    }
}

// MARK: Typed shortcuts

/// "tonight: …", "when you're free: …", "race: …" at the start of what you typed.
public struct HandOffRequest: Equatable, Sendable {
    public enum When: Equatable, Sendable { case now, whenFree, tonight }
    public var text: String
    public var when: When = .now
    public var race = false

    public static func parse(_ raw: String) -> HandOffRequest {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var r = HandOffRequest(text: t)
        let prefixes: [(String, When?, Bool)] = [("tonight:", .tonight, false), ("when you're free:", .whenFree, false),
                                                  ("when youre free:", .whenFree, false), ("when free:", .whenFree, false),
                                                  ("race:", nil, true)]
        var changed = true
        while changed {
            changed = false
            for (p, when, race) in prefixes where t.lowercased().hasPrefix(p) {
                if let when { r.when = when }
                if race { r.race = true }
                t = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        r.text = t
        return r
    }

    /// Tonight means 11 pm today (or now, if it's already night).
    public static func tonight(from now: Date, calendar: Calendar = .current) -> Date {
        if HandOffNight.isNight(now, calendar: calendar) { return now }
        return calendar.date(bySettingHour: 23, minute: 0, second: 0, of: now) ?? now
    }
}

public enum HandOffNight {
    /// 10 pm to 6 am.
    public static func isNight(_ d: Date, calendar: Calendar = .current) -> Bool {
        let h = calendar.component(.hour, from: d)
        return h >= 22 || h < 6
    }
}

// MARK: Which project

/// A project the Mac knows about (pins, past Claude sessions).
public struct KnownProject: Equatable, Sendable {
    public var name: String
    public var path: String
    /// Remote URLs (git remote -v), lowercased, for matching a GitHub page.
    public var remotes: [String]
    public init(name: String, path: String, remotes: [String] = []) { self.name = name; self.path = path; self.remotes = remotes }
}

/// Clues about the project from the front window.
public struct ProjectClues: Equatable, Sendable {
    public var app: String?
    public var window: String?
    /// The file or folder the window shows (AXDocument), or a Terminal's working folder, or the folder of the process
    /// serving a localhost page.
    public var path: String?
    public var url: String?
    /// What you typed ("… in Weather App").
    public var typed: String?
    public init(app: String? = nil, window: String? = nil, path: String? = nil, url: String? = nil, typed: String? = nil) {
        self.app = app; self.window = window; self.path = path; self.url = url; self.typed = typed
    }
}

public enum ProjectFinder {
    public struct Pick: Equatable, Sendable {
        public var project: KnownProject
        /// Why, in a few words ("from the Terminal window").
        public var because: String
        public init(project: KnownProject, because: String) { self.project = project; self.because = because }
    }

    /// The localhost port in a URL ("http://localhost:3000/…" → 3000).
    public static func localPort(_ url: String?) -> Int? {
        guard let url, let u = URL(string: url), let host = u.host?.lowercased(),
              ["localhost", "127.0.0.1", "0.0.0.0", "[::1]", "::1"].contains(host) || host.hasSuffix(".localhost") else { return nil }
        return u.port ?? (u.scheme == "https" ? 443 : 80)
    }

    /// "github.com/owner/repo" from a GitHub page or a remote URL, lowercased.
    public static func githubRepo(_ s: String?) -> String? {
        guard var s = s?.lowercased() else { return nil }
        if let r = s.range(of: "github.com") { s = String(s[r.upperBound...]) } else { return nil }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: ":/"))
        let parts = s.split(separator: "/").prefix(2).map { $0.hasSuffix(".git") ? String($0.dropLast(4)) : String($0) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return "github.com/\(parts[0])/\(parts[1])"
    }

    public static func find(_ c: ProjectClues, known: [KnownProject], last: KnownProject? = nil) -> Pick? {
        // 1. A name you typed ("in Weather App").
        if let typed = c.typed?.lowercased(), let p = longestNamed(in: typed, known) {
            return Pick(project: p, because: "you named it")
        }
        // 2. The folder the window shows (or a Terminal's, or the localhost server's).
        if let path = c.path.map(standard), !path.isEmpty {
            if let p = known.filter({ path == standard($0.path) || path.hasPrefix(standard($0.path) + "/") })
                .max(by: { $0.path.count < $1.path.count }) {
                return Pick(project: p, because: "from the \(c.app ?? "front") window")
            }
        }
        // 3. A GitHub page of a repo you have here.
        if let repo = githubRepo(c.url), let p = known.first(where: { $0.remotes.contains { githubRepo($0) == repo } }) {
            return Pick(project: p, because: "from the GitHub page")
        }
        // 4. A project's name in the window title (VS Code, Xcode and browsers put it there).
        if let w = c.window?.lowercased(), let p = longestNamed(in: w, known) {
            return Pick(project: p, because: "from the window title")
        }
        if let last { return Pick(project: last, because: "the last one you used") }
        return nil
    }

    private static func standard(_ p: String) -> String { p.hasSuffix("/") && p.count > 1 ? String(p.dropLast()) : p }

    private static func longestNamed(in text: String, _ known: [KnownProject]) -> KnownProject? {
        known.filter { $0.name.count >= 3 && containsWord(text, $0.name.lowercased()) }.max { $0.name.count < $1.name.count }
    }

    private static func containsWord(_ text: String, _ word: String) -> Bool {
        var from = text.startIndex
        while let r = text.range(of: word, range: from..<text.endIndex) {
            let before = r.lowerBound == text.startIndex ? nil : text[text.index(before: r.lowerBound)]
            let after = r.upperBound == text.endIndex ? nil : text[r.upperBound]
            if !(before?.isLetter ?? false) && !(before?.isNumber ?? false) && !(after?.isLetter ?? false) && !(after?.isNumber ?? false) { return true }
            from = r.upperBound
        }
        return false
    }
}

// MARK: Plan first?

public enum HandOffSize {
    /// Big or vague tasks plan first (a plan and at most one question); small fixes just start.
    public static func plansFirst(_ prompt: String, hasErrorOnScreen: Bool = false) -> Bool {
        let t = " " + prompt.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.map(String.init).joined() + " "
        let small = [" fix ", " typo", " rename ", " bump ", " crash", " error", " bug ", " broken ", " failing ", " warning",
                     " color ", " colour ", " blue ", " red ", " green ", " bigger ", " smaller ", " padding", " margin", " font "]
        let big = [" add ", " build ", " create ", " implement ", " redesign ", " refactor ", " migrate ", " set up ", " setup ",
                   " integrate ", " support for ", " new feature", " rewrite ", " dark mode", " page for ", " screen for "]
        let words = t.split(separator: " ").count
        if small.contains(where: t.contains) && !big.contains(where: t.contains) { return false }
        if big.contains(where: t.contains) { return true }
        if hasErrorOnScreen { return false }
        return words > 30
    }
}

// MARK: What a task may run without asking

public enum HandOffPermit {
    public enum Decision: Equatable, Sendable { case allow, ask }

    /// Commands that only read, build or test.
    static let safe = ["ls", "cat", "head", "tail", "wc", "grep", "rg", "find", "fd", "pwd", "echo", "which", "file", "tree", "sed -n",
                       "git status", "git diff", "git log", "git show", "git branch", "git ls-files", "git grep", "git blame",
                       "npm test", "npm run", "npm ci", "npm install", "node --test", "python3 test", "python test", "python3 -m", "python -m",
                       "npx tsc", "npx vitest", "npx jest", "npx eslint", "npx prettier",
                       "pnpm test", "pnpm build", "pnpm run", "pnpm install", "pnpm lint", "yarn test", "yarn build", "yarn lint", "yarn install",
                       "bun test", "bun run", "bun install", "node --check",
                       "swift build", "swift test", "xcodebuild", "xcrun simctl list", "make", "cmake",
                       "pytest", "python -m pytest", "python3 -m pytest", "python -m unittest", "python3 -m unittest", "ruff", "mypy",
                       "cargo build", "cargo test", "cargo check", "cargo clippy", "go build", "go test", "go vet",
                       "tsc", "eslint", "jest", "vitest", "screencapture", "mkdir", "touch"]
    /// Anything with these always asks.
    static let risky = ["sudo ", "rm -rf /", "rm -rf ~", "git push", "git reset --hard", "git clean", "curl ", "wget ", "| sh", "|sh",
                        "| bash", "|bash", "ssh ", "scp ", "npm publish", "launchctl", "defaults write", "security ", "osascript",
                        "> /", "chmod 777", "kill ", "pkill", "killall", "open ", "brew "]

    /// `remembered`: command beginnings you said "Always for this project" to.
    public static func decide(tool: String, input: [String: Any], remembered: [String] = []) -> Decision {
        switch tool {
        case "Read", "Glob", "Grep", "LS", "Edit", "MultiEdit", "Write", "NotebookEdit", "TodoWrite", "WebSearch", "WebFetch", "Task", "Agent":
            return .allow
        case "Bash":
            let cmd = (input["command"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            return decide(command: cmd, remembered: remembered)
        default:
            return tool.hasPrefix("mcp__gremlets_task__") ? .allow : .ask
        }
    }

    public static func decide(command cmd: String, remembered: [String] = []) -> Decision {
        let low = cmd.lowercased()
        if risky.contains(where: { low.contains($0) }) { return .ask }
        // Each part of a chain must be safe: "cd x && npm test", "swift build 2>&1 | tail -20".
        let parts = low.replacingOccurrences(of: "&&", with: "\n").replacingOccurrences(of: "||", with: "\n")
            .replacingOccurrences(of: ";", with: "\n").replacingOccurrences(of: "|", with: "\n")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return .ask }
        for p in parts {
            if p.hasPrefix("cd ") || p == "cd" || p.hasPrefix("export ") || p.hasPrefix("2>") { continue }
            let ok = (safe + remembered.map { $0.lowercased() }).contains { p == $0 || p.hasPrefix($0 + " ") }
            if !ok { return .ask }
        }
        return .allow
    }

    /// What "Always for this project" remembers for a command: its first two words ("npm run", "docker compose").
    public static func rememberKey(_ cmd: String) -> String {
        let words = cmd.trimmingCharacters(in: .whitespaces).split(separator: " ").prefix(2)
        return words.joined(separator: " ")
    }
}

// MARK: Risks in a change

public enum HandOffRisks {
    public struct File: Equatable, Sendable {
        public var path: String
        public var status: String
        public var added: Int
        public var removed: Int
        public init(path: String, status: String = "M", added: Int = 0, removed: Int = 0) {
            self.path = path; self.status = status; self.added = added; self.removed = removed
        }
    }

    /// Things to look at before shipping, most important first (at most 4).
    public static func scan(_ files: [File], tests: String?) -> [String] {
        var out: [String] = []
        func has(_ words: [String]) -> [File] { files.filter { f in words.contains { f.path.lowercased().contains($0) } } }
        if tests == "failed" { out.append("Tests failed") }
        let secrets = has([".env", "secret", "credential", "token", "key.pem", ".p8"])
        if !secrets.isEmpty { out.append("Touched \(secrets[0].path.split(separator: "/").last ?? "") (secrets)") }
        if !has(["auth", "login", "password", "session", "oauth", "permission"]).isEmpty { out.append("Changed login or permission code") }
        if !has(["payment", "billing", "checkout", "stripe", "invoice", "price"]).isEmpty { out.append("Changed payment code") }
        if !has(["migration", "schema", ".sql", "prisma"]).isEmpty { out.append("Changed the database") }
        let deps = has(["package.json", "package-lock", "yarn.lock", "pnpm-lock", "podfile", "cargo.toml", "go.mod", "requirements",
                        "pyproject", "gemfile", "package.swift"])
        if !deps.isEmpty { out.append("Changed dependencies (\(deps[0].path.split(separator: "/").last ?? ""))") }
        let deleted = files.filter { $0.status == "D" }
        if !deleted.isEmpty { out.append("Deleted \(deleted.count) file\(deleted.count == 1 ? "" : "s")") }
        let removed = files.reduce(0) { $0 + $1.removed }
        if removed >= 40, removed > files.reduce(0) { $0 + $1.added } { out.append("Removed \(removed) lines") }
        if !has([".github/workflows", ".gitlab-ci", "dockerfile", "fastlane"]).isEmpty { out.append("Changed CI or deploy setup") }
        return Array(out.prefix(4))
    }
}

// MARK: The prompt

public enum HandOffPrompt {
    /// The rules added to Claude Code's system prompt for a task.
    public static func system(task: HandOffTask, plansFirst: Bool, rules: [String], shots: String, raceHint: String? = nil) -> String {
        var s = """
        You are a Gremlet, a small helper on the user's Mac, doing one task they handed you from their screen. You work in \
        your own copy of the project (a git worktree on branch \(task.branchName)), so their files are safe; don't commit, \
        push or switch branches: the user reviews your change and ships it with one click.

        How to work:
        - Call gremlets_stage when you move on (planning, building, testing), with a few plain words on what you're doing.
        """
        if plansFirst {
            s += """

            - This is a bigger task. FIRST, before changing anything, read enough code to plan, then call gremlets_plan with \
            2 to 4 short steps and at most ONE question that really matters (with 2 to 3 short options). It waits for the \
            user's answer; follow it.
            """
        } else {
            s += "\n- This is a small task: don't ask for a plan, just do it."
        }
        s += """

        - Keep the change as small as does the job. Match the project's style. No new libraries unless the task needs one.
        - Check your work: run the project's tests or build if it has them. If it's something visual and you can run it, \
        save a screenshot of the result as \(shots)/after.png (and, if you can, one from before your change as \
        \(shots)/before.png). For a web page you can use a headless browser if one is installed; for a Mac app, \
        `screencapture -x -o -l <window id>` or `screencapture -x <file>`.
        - If you've tried three different approaches and it still doesn't work, or something outside the code blocks you, \
        call gremlets_stuck with what you tried and your best guess, then stop. Don't spin.
        - When you're done, call gremlets_done with: a summary in plain words (1 to 3 sentences, what changed and how to \
        see it, no jargon), whether tests passed ("passed", "failed" or "none") and the command, and any risks the user \
        should look at. Then stop.
        """
        if let raceHint { s += "\n\nThis is one side of a race (two Gremlets try the same task two ways; the user picks one). Your way: \(raceHint)" }
        if !rules.isEmpty {
            s += "\n\nThe user's standing rules for \(task.project):\n" + rules.map { "- \($0)" }.joined(separator: "\n")
        }
        return s
    }

    /// The first message: the task and what was on screen.
    public static func message(task: HandOffTask) -> String {
        var m = "The task: \(task.prompt)"
        guard let c = task.context else { return m }
        var lines: [String] = []
        if let a = c.app { lines.append("App: \(a)") }
        if let w = c.window, !w.isEmpty { lines.append("Window: \(w)") }
        if let u = c.url { lines.append("Page: \(u)") }
        if !lines.isEmpty { m += "\n\nWhat the user was looking at when they handed this to you:\n" + lines.joined(separator: "\n") }
        if let sel = c.selection, !sel.isEmpty { m += "\n\n<selected_text>\n\(DeskText.clipLines(sel, 6000))\n</selected_text>" }
        if let t = c.screenText, !t.isEmpty { m += "\n\n<screen_text>\n\(DeskText.clipLines(t, 8000))\n</screen_text>" }
        if let img = c.image { m += "\n\nA screenshot of that window is at \(img). Read it to see what they saw." }
        return m
    }

    /// The two ways a race tries.
    public static let raceHints = [
        "the simplest, most conventional version that fits the existing design.",
        "a bolder take: still sensible and in the project's style, but try a noticeably different layout or approach.",
    ]
}

extension DeskText {
    /// Clips keeping line breaks (for code and screen text).
    public static func clipLines(_ s: String, _ n: Int) -> String {
        s.count <= n ? s : String(s.prefix(n - 1)) + "…"
    }
}

// MARK: Rarity orbs

/// Every shipped task gives the Gremlet that did it experience; its orb changes colour as it climbs.
public enum OrbRarity: Int, Codable, Sendable, CaseIterable, Comparable {
    case common, uncommon, rare, epic, legendary, mythic

    public static func < (a: OrbRarity, b: OrbRarity) -> Bool { a.rawValue < b.rawValue }

    /// Ships needed for each tier.
    public var threshold: Int { [0, 3, 10, 25, 50, 100][rawValue] }
    public var name: String { ["Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic"][rawValue] }
    /// The orb's colour, as RGB 0...1 (gray, green, blue, purple, orange, pink-red).
    public var rgb: (Double, Double, Double) {
        [(0.62, 0.64, 0.68), (0.30, 0.78, 0.36), (0.25, 0.55, 0.98), (0.66, 0.36, 0.95), (1.0, 0.62, 0.12), (1.0, 0.25, 0.45)][rawValue]
    }
    public var hex: String {
        let (r, g, b) = rgb
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }

    public static func of(ships: Int) -> OrbRarity { allCases.last { ships >= $0.threshold } ?? .common }
    public var next: OrbRarity? { OrbRarity(rawValue: rawValue + 1) }
}

/// Ships per Gremlet, the daily streak, and the week's numbers.
public struct ShipBook: Codable, Equatable, Sendable {
    /// Species id → shipped tasks.
    public var ships: [String: Int] = [:]
    /// Days (yyyy-MM-dd) with at least one ship.
    public var days: [String] = []
    /// Every ship: (time, race win, night).
    public struct Entry: Codable, Equatable, Sendable { public var at: Double; public var race: Bool; public var night: Bool; public var gremlet: String }
    public var log: [Entry] = []
    public init() {}

    public static func day(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public func rarity(_ gremlet: String) -> OrbRarity { .of(ships: ships[gremlet] ?? 0) }

    /// Records a ship. Returns the new rarity if the Gremlet just climbed a tier.
    @discardableResult
    public mutating func ship(gremlet: String, at: Date, race: Bool, night: Bool, calendar: Calendar = .current) -> OrbRarity? {
        let before = rarity(gremlet)
        ships[gremlet, default: 0] += 1
        let d = Self.day(at, calendar: calendar)
        if days.last != d { days.append(d); if days.count > 400 { days.removeFirst(days.count - 400) } }
        log.append(Entry(at: at.timeIntervalSince1970, race: race, night: night, gremlet: gremlet))
        if log.count > 500 { log.removeFirst(log.count - 500) }
        let after = rarity(gremlet)
        return after > before ? after : nil
    }

    /// Undo takes a ship back (the orb never drops a tier it showed off, but the count does).
    public mutating func unship(gremlet: String) { ships[gremlet] = max(0, (ships[gremlet] ?? 0) - 1); if !log.isEmpty { log.removeLast() } }

    /// Days in a row with a ship, ending today (or yesterday, if today has none yet).
    public func streak(today: Date, calendar: Calendar = .current) -> Int {
        let set = Set(days)
        var d = today
        if !set.contains(Self.day(d, calendar: calendar)) { d = calendar.date(byAdding: .day, value: -1, to: d) ?? d }
        var n = 0
        while set.contains(Self.day(d, calendar: calendar)) {
            n += 1
            d = calendar.date(byAdding: .day, value: -1, to: d) ?? d
        }
        return n
    }

    /// The longest run of days in `days` within the last week, for the recap.
    public func longestStreak(in range: ClosedRange<Date>, calendar: Calendar = .current) -> Int {
        var best = 0, run = 0
        var d = calendar.startOfDay(for: range.lowerBound)
        let set = Set(days)
        while d <= range.upperBound {
            if set.contains(Self.day(d, calendar: calendar)) { run += 1; best = max(best, run) } else { run = 0 }
            d = calendar.date(byAdding: .day, value: 1, to: d) ?? range.upperBound.addingTimeInterval(1)
        }
        return best
    }

    /// The week's recap card: "This week: 23 changes shipped · 2 races · longest streak 9 days".
    public func recap(endingOn end: Date, calendar: Calendar = .current) -> ShipRecap {
        let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: end)) ?? end
        let week = log.filter { $0.at >= start.timeIntervalSince1970 && $0.at <= end.timeIntervalSince1970 }
        var by: [String: Int] = [:]
        for e in week { by[e.gremlet, default: 0] += 1 }
        let top = by.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }
        return ShipRecap(shipped: week.count, races: week.filter(\.race).count, night: week.filter(\.night).count,
                         longestStreak: longestStreak(in: start...end, calendar: calendar), star: top?.key, starShips: top?.value ?? 0)
    }
}

public struct ShipRecap: Codable, Equatable, Sendable {
    public var shipped: Int
    public var races: Int
    public var night: Int
    public var longestStreak: Int
    /// The Gremlet that shipped most this week (species id).
    public var star: String?
    public var starShips: Int
    public init(shipped: Int, races: Int, night: Int, longestStreak: Int, star: String?, starShips: Int) {
        self.shipped = shipped; self.races = races; self.night = night; self.longestStreak = longestStreak; self.star = star; self.starShips = starShips
    }
    public var line: String {
        var parts = ["\(shipped) change\(shipped == 1 ? "" : "s") shipped"]
        if races > 0 { parts.append("\(races) race\(races == 1 ? "" : "s")") }
        if night > 0 { parts.append("\(night) overnight") }
        if longestStreak > 1 { parts.append("longest streak \(longestStreak) days") }
        return "This week: " + parts.joined(separator: " · ")
    }
}

// MARK: For the phone

/// A task as the phone sees it (inside the desk note; proof travels separately in `DeskTaskProofs`).
public struct DeskTask: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var project: String
    public var state: HandOffState
    public var stage: String?
    public var plan: [String]?
    public var ask: HandOffAsk?
    public var summary: String?
    public var line: String?
    public var tests: String?
    public var risks: [String]?
    public var race: String?
    public var variant: Int?
    public var night: Bool?
    public var gremlet: String?
    /// The Gremlet's orb (OrbRarity raw value).
    public var orb: Int?
    public var created: Double
    public var updated: Double
    public var shippedAt: Double?
    public var hasShots: Bool?
    public var canPR: Bool?

    public init(_ t: HandOffTask, orb: OrbRarity?, hasShots: Bool, canPR: Bool) {
        id = t.id; title = t.title; project = t.project; state = t.state; stage = t.stage; plan = t.plan; ask = t.ask
        summary = t.result.map { DeskText.clip($0.summary, 500) }; line = t.result?.line; tests = t.result?.tests
        risks = t.result?.risks.isEmpty == false ? t.result?.risks : nil
        race = t.race; variant = t.variant; night = t.night ? true : nil; gremlet = t.gremlet; self.orb = orb?.rawValue
        created = t.created; updated = t.updated; shippedAt = t.shippedAt
        self.hasShots = hasShots ? true : nil; self.canPR = canPR ? true : nil
    }

    public var rarity: OrbRarity { orb.flatMap(OrbRarity.init(rawValue:)) ?? .common }
}

/// The proof for the tasks waiting for review: their diffs and before/after pictures (small JPEGs, base64).
public struct DeskTaskProofs: Codable, Equatable, Sendable {
    public struct Proof: Codable, Equatable, Sendable {
        public var id: String
        public var review: DeskReview?
        public var before: String?
        public var after: String?
        public init(id: String, review: DeskReview?, before: String?, after: String?) {
            self.id = id; self.review = review; self.before = before; self.after = after
        }
    }
    public var type = "taskproofs"
    public var items: [Proof] = []
    public init() {}
    public static let keep = 6

    public mutating func put(_ p: Proof) {
        items.removeAll { $0.id == p.id }
        items.append(p)
        if items.count > Self.keep { items.removeFirst(items.count - Self.keep) }
    }
    public func proof(_ id: String) -> Proof? { items.first { $0.id == id } }

    public static func decode(_ data: Data) -> DeskTaskProofs? {
        guard let r = try? JSONDecoder().decode(DeskTaskProofs.self, from: data), r.type == "taskproofs" else { return nil }
        return r
    }
}

extension WidgetPairing {
    public func seal(_ p: DeskTaskProofs) throws -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try NoteSeal.seal(try e.encode(p), key: key, room: room)
    }

    public func openTaskProofs(_ data: Data?) -> DeskTaskProofs? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return DeskTaskProofs.decode(plain)
    }
}

/// The shipping numbers the phone shows: streak, the week's recap, and each Gremlet's ships (species id → count).
public struct DeskShips: Codable, Equatable, Sendable {
    public var streak: Int
    public var today: Int
    public var recap: ShipRecap
    public var gremlets: [String: Int]
    public init(streak: Int, today: Int, recap: ShipRecap, gremlets: [String: Int]) {
        self.streak = streak; self.today = today; self.recap = recap; self.gremlets = gremlets
    }
    public init(_ b: ShipBook, now: Date, calendar: Calendar = .current) {
        let d = ShipBook.day(now, calendar: calendar)
        self.init(streak: b.streak(today: now, calendar: calendar),
                  today: b.log.filter { ShipBook.day(Date(timeIntervalSince1970: $0.at), calendar: calendar) == d }.count,
                  recap: b.recap(endingOn: now, calendar: calendar), gremlets: b.ships)
    }
}
