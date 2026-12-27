import Foundation
import GremletsCore

/// Sample data for the demo: the app with a made-up Mac and PC, so anyone can see what Gremlets does before pairing
/// (App Review has no Mac running Claude Code). Nothing in the demo touches the network.
enum Demo {
    static func snapshot(now: Double = Date().timeIntervalSince1970) -> WidgetSnapshot {
        var s = WidgetSnapshot(at: now,
                               gremlets: [.init(species: "kindlet", name: "Kindlet", doing: .working),
                                          .init(species: "mossfawn", name: "Mossfawn", doing: .playing),
                                          .init(species: "capyzen", name: "Capyzen", doing: .sleeping),
                                          .init(species: "sakurin", name: "Sakurin", doing: .wandering)],
                               sessions: [.init(project: "Weather App", state: .waiting, id: "demo-s1", since: now - 95),
                                          .init(project: "Website", state: .thinking, id: "demo-s2", since: now - 754)],
                               doneToday: 3)
        return s
    }

    static func desk(now: Double = Date().timeIntervalSince1970) -> DeskNote {
        var d = DeskNote(at: now)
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
                     """, at: now - 45, asking: true).about("Make notes sync between my phone and laptop", 1_840_000),
            DeskChat(session: "demo-s2", project: "Website", text: "I moved the contact form to its own page and added a thank-you message after sending.",
                     at: now - 900).about("Move the contact form to its own page", 212_000),
        ] + extraChats(now: now)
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
        let lines: [(String, String, String)] = [
            ("Recipes", "Shopping list by aisle", "Added a shopping list that groups ingredients by aisle."),
            ("Weather App", "Scrollable hourly chart", "The hourly chart now scrolls sideways and keeps the current hour in view."),
            ("Website", "Speed up the blog", "Images on the blog load as you scroll, so the first page opens about twice as fast."),
            ("Notes", "Search inside attachments", "Search now finds words inside attachments too."),
            ("Recipes", "Timer stops when the screen locks", "Fixed the timer that stopped when the screen locked."),
            ("Weather App", "Rain alerts for saved places", "Rain alerts now use your saved places, not just where you are."),
            ("Website", "Keyboard and screen reader menu", "The menu works with the keyboard and a screen reader."),
            ("Notes", "Keep pinned notes on top", "Pinned notes stay at the top of every folder."),
            ("Recipes", "Scale recipes by servings", "Recipes can be scaled for 1 to 12 people."),
            ("Weather App", "Sunrise and sunset strip", "Added a sunrise and sunset strip under today's forecast."),
        ]
        return lines.enumerated().map { i, l in
            DeskChat(session: "demo-old\(i)", project: l.0, text: l.2, at: now - 3600 * Double(i + 2)).about(l.1, [96_000, 3_400_000, 640_000, 158_000, 47_000, 1_150_000, 310_000, 22_000, 405_000, 780_000][i])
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

private extension DeskChat {
    /// The demo's stand-in for the topic the hooks send.
    func about(_ topic: String, _ tokens: Int) -> DeskChat { var c = self; c.topic = topic; c.tokens = tokens; return c }
}
