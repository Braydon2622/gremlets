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
                     """, at: now - 45, asking: true),
            DeskChat(session: "demo-s2", project: "Website", text: "I moved the contact form to its own page and added a thank-you message after sending.",
                     at: now - 900),
        ]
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
