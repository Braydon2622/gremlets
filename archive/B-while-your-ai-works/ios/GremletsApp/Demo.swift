import Foundation
import GremletsCore

/// Sample data for the demo: the app with a made-up Mac and PC, so anyone can see what Gremlets does before pairing
/// (App Review has no Mac running Claude Code). Nothing in the demo touches the network.
enum Demo {
    static func snapshot(now: Double = Date().timeIntervalSince1970) -> WidgetSnapshot {
        var s = WidgetSnapshot(at: now,
                               gremlets: [.init(species: "antlerstrider2", name: "Antlerstrider", doing: .working),
                                          .init(species: "bonsaiback2", name: "Bonsaiback", doing: .playing),
                                          .init(species: "bouldergolem2", name: "Boulder Golem", doing: .sleeping),
                                          .init(species: "cairnling2", name: "Cairnling", doing: .wandering)],
                               sessions: [.init(project: "Weather App", state: .waiting, id: "demo-s1", since: now - 95),
                                          .init(project: "Website", state: .thinking, id: "demo-s2", since: now - 754)],
                               doneToday: 3)
        s.weather = "clear"; s.tempC = 18
        return s
    }

    static func demoTasks(now: Double) -> [DeskTask] {
        func t(_ id: String, _ title: String, _ project: String, _ state: HandOffState, _ g: String, orb: OrbRarity,
               stage: String? = nil, summary: String? = nil, line: String? = nil, tests: String? = nil, risks: [String]? = nil,
               ask: HandOffAsk? = nil, plan: [String]? = nil, ago: Double = 120, night: Bool = false) -> DeskTask {
            var task = HandOffTask(id: id, prompt: title, project: project, folder: "/demo", at: now - ago)
            task.state = state; task.stage = stage; task.gremlet = g; task.ask = ask; task.plan = plan; task.night = night
            task.updated = now - ago
            if let summary { task.result = HandOffResult(summary: summary, tests: tests, files: 2, added: 18, removed: 4, risks: risks ?? []) }
            var d = DeskTask(task, orb: orb, hasShots: false, canPR: false)
            d.line = line ?? d.line
            return d
        }
        return [
            t("demo-t1", "Fix the login error", "Weather App", .ready, "kindlet", orb: .rare,
              summary: "The login form sent the email with a trailing space, so the server said no. It's trimmed now, and there's a test for it.",
              tests: "passed", ago: 300),
            t("demo-t2", "Make the header blue", "Website", .ready, "mossbud", orb: .epic,
              summary: "The header is now the brand blue (#2563EB) with white text, in light and dark mode.", tests: "passed",
              risks: ["Changed dependencies (package.json)"], ago: 900, night: true),
            t("demo-t3", "Add dark mode to settings", "Weather App", .asking, "kindlet", orb: .rare,
              ask: HandOffAsk(id: "demo-q", kind: .plan, text: "Follow the system setting, or add a toggle?", options: ["Follow the system", "Add a toggle"]),
              plan: ["Add colour tokens for dark", "Swap the hard-coded colours", "Check every screen"], ago: 60),
            t("demo-t4", "Speed up the chart", "Weather App", .testing, "mossbud", orb: .epic, stage: "Running the tests", ago: 240),
        ]
    }

    static func desk(now: Double = Date().timeIntervalSince1970) -> DeskNote {
        var d = DeskNote(at: now)
        d.tasks = demoTasks(now: now)
        var book = ShipBook()
        for i in 0..<14 { book.ship(gremlet: i % 3 == 0 ? "kindlet" : "mossbud", at: Date(timeIntervalSince1970: now - Double(i) * 30_000), race: i == 4, night: i % 5 == 0) }
        d.ships = DeskShips(book, now: Date(timeIntervalSince1970: now))
        d.asks = [
            DeskAsk(id: "demo-a1", session: "demo-s1", project: "Weather App", kind: .permission, title: "Run a command?",
                    detail: "npm test -- --coverage", canAlways: true, at: now - 95),
            DeskAsk(id: "demo-a2", session: "demo-s2", project: "Website", kind: .choice, title: "Claude asks",
                    detail: "Which colour should the new Sign Up button be?", options: ["Green, like the logo", "Blue, like the other buttons"], at: now - 60),
            DeskAsk(id: "demo-a3", session: "demo-s1", project: "Weather App", kind: .review, title: "Review Claude's changes",
                    detail: "2 files · +9 −3 · tests passed", at: now - 30),
        ]
        d.sessions = ["demo-s1": "Weather App", "demo-s2": "Website", "demo-s3": "Notes"]
        d.listening = ["demo-s1", "demo-s3"]
        d.recent = [
            DeskChat(session: "demo-s3", project: "Notes", text: """
                     Done. Notes now sync between your devices:

                     - Edits made offline are kept and sent when you're back online.
                     - If the same note changed in two places, both versions are kept and the newer one is shown first.

                     I tested it with airplane mode on and off. Anything else you'd like me to add?
                     """, at: now - 45, asking: true),
            DeskChat(session: "demo-s2", project: "Website", text: "I moved the contact form to its own page and added a thank-you message after sending.",
                     at: now - 900),
        ] + extraChats(now: now)
        let topics = ["demo-s3": "Make notes sync between my devices", "demo-s2": "Move the contact form to its own page"]
        d.recent = d.recent?.map { var c = $0; c.topic = c.topic ?? topics[c.session]; return c }
        d.pins = [
            DeskPin(id: "demo-p-weather", kind: .project, title: "Weather App", at: now - 3600),
            DeskPin(id: "demo-a-plan", kind: .artifact, title: "Launch plan", url: "https://claude.ai", at: now - 7200),
            DeskPin(id: "demo-p-site", kind: .project, title: "Website", at: now - 86400),
        ]
        d.projects = [DeskPin(id: "demo-p-notes", kind: .project, title: "Notes", at: now - 45),
                      DeskPin(id: "demo-p-recipes", kind: .project, title: "Recipes", at: now - 2 * 86400)]
        var tests = DeskSchedule(id: "demo-s-tests", pin: "demo-p-weather", title: "Weather App",
                                 message: "Run the tests and tell me what broke, with a fix for each.",
                                 hour: 8, minute: 0, days: [2, 3, 4, 5, 6], created: now - 7 * 86400)
        tests.last = now - 5 * 3600; tests.lastOK = true
        d.schedules = [tests,
                       DeskSchedule(id: "demo-s-week", pin: "demo-p-site", title: "Website",
                                    message: "Write a short summary of what changed this week.", hour: 17, minute: 30, days: [6], created: now - 86400)]
        d.brief = DeskBrief(at: now - 2 * 3600, headline: "A busy morning, then a clear afternoon for the Weather App launch",
                            top: ["Ship the Weather App update before the 2 PM review", "Reply to Sam about the contract (due today)",
                                  "30 minutes on the website copy"],
                            prep: ["Read the review notes Priya sent last night", "Bring the laptop charger to the 10:00 offsite"],
                            skip: ["The optional 4 PM all-hands: the recording goes out tomorrow"])
        d.nudges = [DeskNudge(id: "demo-n-shop", text: "Pick up what's on the list", detail: "Eggs\nSpinach\nOat milk\nCoffee beans\nLemons",
                              trigger: .arrive, place: "a grocery store", created: now - 3600),
                    DeskNudge(id: "demo-n-mom", text: "Call Mom: you said you would this week", trigger: .leave, place: "work", created: now - 86400),
                    DeskNudge(id: "demo-n-pr", text: "Check the Weather App review comments", trigger: .time, at: now + 3 * 3600, created: now - 600)]
        // Goals: ticks spread over this week (only the ones already past) and the three before it.
        let ws = DeskWeekMath.week(of: now).start
        func ticks(_ offsets: [Double]) -> [Double] { offsets.map { ws + $0 * 3600 }.filter { $0 < now } }
        func past(_ weeks: [Int]) -> [Double] { weeks.enumerated().flatMap { w, n in (0..<n).map { ws - Double(w + 1) * 7 * 86400 + Double($0 + 1) * 30 * 3600 } } }
        d.goals = [DeskGoal(id: "demo-g-gym", title: "Gym", per: 3, how: "A Workout event on my calendar",
                            marks: past([3, 2, 3]) + ticks([8, 56]), note: "Tuesday's workout was on your calendar", created: now - 30 * 86400),
                   DeskGoal(id: "demo-g-write", title: "Write 30 minutes", per: 5, how: "Commits in ~/Writing",
                            marks: past([4, 2, 5]) + ticks([9, 33, 58]), created: now - 30 * 86400),
                   DeskGoal(id: "demo-g-call", title: "Call family", per: 1, marks: past([1, 0, 1]), created: now - 30 * 86400)]
        d.week = DeskWeekReview(at: now - 4 * 86400, mood: .great, headline: "Your best week this month: 8 of 9 goals",
                                wins: ["Three gym sessions, including the early Thursday one", "Shipped the Weather App beta",
                                       "Finally called Grandma back"],
                                next: ["Book Tuesday's gym slot tonight", "Block 30 minutes for writing before standup"])
        var job = DeskJob(id: "demo-j1", name: "npm run build", state: .running, started: now - 140)
        job.pct = 64; job.tail = "Compiling 48 of 75 files…"
        d.jobs = [job]
        var u = DeskUsage(at: now)
        u.fiveHour = 42; u.fiveHourResets = now + 2 * 3600; u.week = 18
        d.usage = u
        var o = DeskOvernight(day: "demo", from: now - 10 * 3600)
        o.tasks = 2; o.projects = ["Website"]; o.jobsDone = 1
        o.lines = ["Finished the contact form and its tests.", "The nightly build passed."]
        d.overnight = o
        d.machine = "mac"
        return d
    }

    /// Older replies, so the demo has more than a screenful (and a "Show more" button).
    private static func extraChats(now: Double) -> [DeskChat] {
        let lines = [
            ("Recipes", "Added a shopping list that groups ingredients by aisle."),
            ("Weather App", "The hourly chart now scrolls sideways and keeps the current hour in view."),
            ("Website", "Images on the blog load as you scroll, so the first page opens about twice as fast."),
            ("Notes", "Search now finds words inside attachments too."),
            ("Recipes", "Fixed the timer that stopped when the screen locked."),
            ("Weather App", "Rain alerts now use your saved places, not just where you are."),
            ("Website", "The menu works with the keyboard and a screen reader."),
            ("Notes", "Pinned notes stay at the top of every folder."),
            ("Recipes", "Recipes can be scaled for 1 to 12 people."),
            ("Weather App", "Added a sunrise and sunset strip under today's forecast."),
        ]
        let topics = ["Add a shopping list", "Make the hourly chart scroll", "Speed up the blog", "Search inside attachments",
                      "Fix the cooking timer", "Rain alerts for saved places", "Keyboard-friendly menu", "Keep pinned notes on top",
                      "Scale recipes by servings", "Sunrise and sunset strip"]
        return lines.enumerated().map { i, l in
            var c = DeskChat(session: "demo-old\(i)", project: l.0, text: l.1, at: now - 3600 * Double(i + 2))
            c.topic = topics[i]
            return c
        }
    }

    static func pcDesk(now: Double = Date().timeIntervalSince1970) -> DeskNote {
        var d = DeskNote(at: now)
        d.asks = [DeskAsk(id: "demo-p1", session: "demo-p", project: "Game", kind: .question, title: "Claude asks",
                          detail: """
                          I added saving to the game. Here's what changed:

                          - The game saves when you reach a checkpoint and when you quit.
                          - Each save keeps your level, coins, unlocked hats and settings.
                          - A broken save file is skipped, and the game starts from the last good one.
                          - Loading a save from an older version fills in anything new with the defaults.

                          All 34 tests pass, including 6 new ones for saving and loading.

                          One thing I need from you: where should the save file live? Documents is easy for players to find and back up, but it's easy to delete by mistake. AppData is hidden, which is where most PC games keep their saves.

                          Should the save file go in Documents or AppData?
                          """, at: now - 20)]
        d.sessions = ["demo-p": "Game"]
        d.machine = "pc"
        // Two scheduled tasks that run every hour: the same prompt in a new session each time.
        var runs: [DeskChat] = []
        for i in 0..<4 {
            var o = DeskChat(session: "demo-o\(i)", project: "Shop", text: i == 0
                             ? "One new order: a custom mug, ships by Friday. The tracking page is updated."
                             : "No new orders.", at: now - 720 - Double(i) * 3600)
            o.topic = "Check for new shop orders and update the tracking page"
            var b = DeskChat(session: "demo-b\(i)", project: "Trading", text: "Snapshot: equity $887.36, 0 open positions. Nothing changed since the last run.",
                             at: now - 1200 - Double(i) * 3600)
            b.topic = "Take a snapshot of the trading bot"
            runs += [o, b]
        }
        var g = DeskChat(session: "demo-p", project: "Game", text: "Saving works now. Where should the save file go?", at: now - 20, asking: true)
        g.topic = "Add saving to the game"
        d.recent = [g] + runs
        return d
    }

    /// A whole conversation, for "Whole chat".
    static func transcript(session: String) -> DeskTranscript {
        let now = Date().timeIntervalSince1970
        typealias E = DeskTranscript.Entry
        let entries: [E] = [
            E(role: .you, text: "The forecast screen shows yesterday's weather after the app wakes up. Can you fix it?", at: now - 1500),
            E(role: .claude, text: "I'll look at how the forecast refreshes when the app comes back to the foreground.", at: now - 1490),
            E(role: .tool, text: "Sources/Forecast/ForecastStore.swift", tool: "Read", at: now - 1480),
            E(role: .tool, text: "grep -rn \"scenePhase\" Sources", tool: "Bash", at: now - 1470),
            E(role: .claude, text: "Found it: the store caches the last forecast and only refreshes on launch, not when the scene becomes **active** again.", at: now - 1400),
            E(role: .tool, text: "Sources/Forecast/ForecastStore.swift", tool: "Edit", at: now - 1300),
            E(role: .tool, text: "Sources/App/WeatherApp.swift", tool: "Edit", at: now - 1250),
            E(role: .tool, text: "swift test", tool: "Bash", at: now - 1100),
            E(role: .claude, text: "Fixed. The forecast now refreshes whenever the app becomes active and the cached one is more than 15 minutes old. All 42 tests pass.\n\nWant me to add a pull-to-refresh too?", at: now - 1000),
        ]
        return DeskTranscript(session: session, project: "Weather App", at: now, entries: entries,
                              files: ["Sources/Forecast/ForecastStore.swift", "Sources/App/WeatherApp.swift"],
                              diff: review.diff)
    }

    static let review = DeskReview(
        id: "demo-a3", project: "Weather App", branch: "main",
        files: [.init(path: "src/forecast.ts", status: "M", added: 6, removed: 3), .init(path: "src/forecast.test.ts", status: "M", added: 3, removed: 0)],
        diff: """
        diff --git a/src/forecast.ts b/src/forecast.ts
        @@ -12,7 +12,10 @@ export function dailyHigh(days: Day[]) {
           if (days.length === 0) {
        -    return 0
        +    return null
           }
        -  return Math.max(...days.map(d => d.high))
        -  // TODO: round
        +  const high = Math.max(...days.map(d => d.high))
        +  return Math.round(high)
        +}
        +
        +export const unit = (c: boolean) => (c ? "°C" : "°F")
        diff --git a/src/forecast.test.ts b/src/forecast.test.ts
        @@ -30,3 +30,6 @@ describe("dailyHigh", () => {
        +  it("returns null with no days", () => {
        +    expect(dailyHigh([])).toBeNull()
        +  })
        """,
        tests: "passed", testCommand: "npm test", summary: "Rounded the daily high and stopped an empty forecast from showing 0°.",
        at: Date().timeIntervalSince1970 - 30)

    /// What the demo says when you answer, since nothing is sent.
    static func reply(to action: String) -> String {
        switch action {
        case "allow", "always": "Allowed. With a real Mac, Claude runs the command and carries on."
        case "deny": "Denied. With a real Mac, Claude stops and asks what to do instead."
        case "commit": "Committed. With a real Mac, Claude commits these changes in your project."
        case "discard": "Discarded. With a real Mac, the changes are put away with git stash."
        default: "Sent. With a real Mac or PC, Claude gets your answer and carries on."
        }
    }
}
