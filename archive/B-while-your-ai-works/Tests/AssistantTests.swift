import Testing
import Foundation
@testable import GremletsCore

/// Lock Screen answers, whole conversations, schedules and shared pictures.
struct AssistantTests {
    let p = WidgetPairing(room: "testroom1234", secret: "abcdefghijkmnpqrstuvwxyz23")

    @Test func liveAsksTravelInThePush() throws {
        let ask = DeskAsk(id: "a1", session: "s3", project: "Weather", kind: .choice, title: "Claude asks",
                          detail: "Which database should I use for the cache and the offline store?",
                          options: ["SQLite with a very long explanation here", "Core Data", "Files", "Something else"], at: 10)
        let a = LiveClaude.Ask(ask)
        #expect(a.title.count <= 60)
        #expect(a.options?.count == 3 && a.options?.allSatisfy { $0.count <= 24 } == true)
        let live = LiveClaude(sessions: [.init(id: "s3", project: "Weather", state: .waiting, since: 5, ask: a)], doneToday: 1, lead: "kindlet")
        // The Mac writes the push by hand (json()); the phone decodes it with Codable: they must agree.
        let data = try JSONSerialization.data(withJSONObject: live.json())
        let back = try JSONDecoder().decode(LiveClaude.self, from: data)
        #expect(back.sessions.first?.ask == a)
        // Older pushes (no ask) still decode.
        let old = try JSONDecoder().decode(LiveClaude.self, from: Data(#"{"sessions":[{"id":"s1","project":"P","state":"thinking","since":1}],"doneToday":0,"lead":"x"}"#.utf8))
        #expect(old.sessions.first?.ask == nil)
        let perm = LiveClaude.Ask(DeskAsk(id: "a2", session: "s1", project: "P", kind: .permission, title: "Run a command", detail: "npm test", canAlways: true, at: 1))
        #expect(perm.always == true && perm.options == nil && perm.title == "Run a command: npm test")
    }

    @Test func transcriptsReadClaudeCodeJSONL() throws {
        let lines = [
            #"{"type":"user","cwd":"/Users/me/Weather","timestamp":"2026-12-07T10:00:00.000Z","message":{"role":"user","content":"Fix the forecast refresh"}}"#,
            #"{"type":"user","isMeta":true,"message":{"role":"user","content":"<system-reminder>hidden</system-reminder>"}}"#,
            #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"thinking","thinking":"secret"},{"type":"text","text":"Looking now."},{"type":"tool_use","name":"Bash","input":{"command":"swift test"}}]}}"#,
            #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"#,
            #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/Users/me/Weather/Sources/Store.swift"}}]}}"#,
            #"{"type":"user","message":{"role":"user","content":"<command-name>/review</command-name><command-args></command-args>"}}"#,
            "not json",
            #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done."}]}}"#,
        ].joined(separator: "\n")
        let (t, cwd) = DeskTranscript.parse(Data(lines.utf8), session: "s3", project: "", now: 99)
        #expect(cwd == "/Users/me/Weather")
        #expect(t.entries.map(\.role) == [.you, .claude, .tool, .tool, .you, .claude])
        #expect(t.entries[0].text == "Fix the forecast refresh" && t.entries[0].at != nil)
        #expect(t.entries[2].tool == "Bash" && t.entries[2].text == "swift test")
        #expect(t.entries[4].text == "/review")
        #expect(t.files == ["Sources/Store.swift"])
        #expect(!t.entries.contains { $0.text.contains("secret") || $0.text.contains("hidden") })
        // Sealed and opened with the pairing.
        var full = t; full.diff = "diff --git a/x b/x\n+hi"
        #expect(p.openTranscript(Data(try p.seal(full).utf8)) == full)
        #expect(DeskReview.split(full.diff!).first?.path == "x")
    }

    @Test func schedulesFindTheirNextRun() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        // Monday 7 Dec 2026, 09:00 UTC.
        let monday9 = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9))!.timeIntervalSince1970
        let weekdays8 = DeskSchedule(id: "s", pin: "p", title: "W", message: "Run the tests", hour: 8, minute: 0, days: [2, 3, 4, 5, 6], created: monday9)
        #expect(weekdays8.due(calendar: cal) == monday9 + 23 * 3600)          // Tuesday 08:00
        let friday = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9))!.timeIntervalSince1970
        #expect(weekdays8.next(after: friday, calendar: cal) == friday + 3 * 86400 - 3600)   // Monday 08:00, not the weekend
        var once = DeskSchedule(id: "o", pin: "p", title: "W", message: "x", hour: 21, minute: 30, days: [], created: monday9)
        #expect(once.due(calendar: cal) == monday9 + 12.5 * 3600)
        once.last = monday9 + 12.5 * 3600
        #expect(once.due(calendar: cal) == nil)
        #expect(weekdays8.when(calendar: cal) == "Weekdays at 8:00")
        #expect(DeskSchedule(id: "e", pin: "p", title: "W", message: "x", hour: 7, minute: 5, days: Array(1...7), created: 0).when() == "Every day at 7:05")
        // The phone's "when" string, both ways, and junk refused.
        #expect(DeskSchedule.format(hour: 8, minute: 0, days: [6, 2]) == "08:00 26")
        #expect(DeskSchedule.parse(when: "08:00 26")! == (8, 0, [2, 6]))
        #expect(DeskSchedule.parse(when: "21:30")! == (21, 30, []))
        #expect(DeskSchedule.parse(when: "25:00") == nil && DeskSchedule.parse(when: "soon") == nil)
        // The desk note carries them, trimmed for ntfy.
        var n = DeskNote(at: 1)
        n.schedules = (0..<10).map { DeskSchedule(id: "\($0)", pin: "p", title: "T", message: String(repeating: "m", count: 500), hour: 8, minute: 0, days: [], created: 0) }
        let small = n.fitted(compact: true)
        #expect(small.schedules?.count == 4 && small.schedules?.allSatisfy { $0.message.count <= 61 } == true)
        #expect(!n.sameDesk(as: DeskNote(at: 1)))
    }

    @Test func sharedPicturesAreSealed() throws {
        let img = SharedImage(id: "abc", jpeg: Data(repeating: 7, count: 1000))
        let sealed = try p.seal(img)
        #expect(!sealed.contains("abc"))
        #expect(p.openImage(Data(sealed.utf8)) == img)
        #expect(WidgetPairing(room: "otherroom123", secret: "abcdefghijkmnpqrstuvwxyz23").openImage(Data(sealed.utf8)) == nil)
    }
}

@Suite struct BriefAndNudgeTests {
    private func eq<T: Equatable>(_ a: T, _ b: T) -> Bool { a == b }
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    // 2026-12-07 10:00 UTC (a Monday)
    private let now: Double = 1_796_637_600

    @Test func testBriefItemsAndLimits() {
        #expect(eq(DeskBrief.items("1. Ship it\n2) Reply to Sam\n- Lunch\n\n• Gym"), ["Ship it", "Reply to Sam", "Lunch", "Gym"]))
        #expect(eq(DeskBrief.items("A | B | C"), ["A", "B", "C"]))
        let b = DeskBrief(at: now, headline: "Big day", top: ["a", "b", "c", "d"], prep: [], skip: ["x"])
        #expect(eq(b.top.count, 3))
        #expect(eq(b.alertBody, "1. a\n2. b\n3. c"))
        #expect(b.isToday(now: now + 3600, calendar: cal))
        #expect(!(b.isToday(now: now + 86400, calendar: cal)))
        var n = DeskNote(at: now); n.brief = b
        let back = try! JSONDecoder().decode(DeskNote.self, from: JSONEncoder().encode(n.fitted(compact: true)))
        #expect(eq(back.brief?.headline, "Big day"))
    }

    @Test func testNudgeTimes() {
        #expect(eq(DeskNudge.time("17:30", now: now, calendar: cal), now + 7.5 * 3600))
        #expect(eq(DeskNudge.time("9:00", now: now, calendar: cal), now + 23 * 3600))        // already past today: tomorrow
        #expect(eq(DeskNudge.time("tomorrow 11:00", now: now, calendar: cal), now + 25 * 3600))
        #expect(eq(DeskNudge.time("5:30pm", now: now, calendar: cal), now + 7.5 * 3600))
        #expect(eq(DeskNudge.time("2026-12-08T09:15", now: now, calendar: cal), now + 23.25 * 3600))
        #expect(eq(DeskNudge.time("2026-12-08T09:15:00Z", now: now, calendar: cal), now + 23.25 * 3600))
        #expect((DeskNudge.time("soon", now: now, calendar: cal)) == nil)
        #expect((DeskNudge.time("25:00", now: now, calendar: cal)) == nil)
    }

    @Test func testMakingNudges() {
        let shop = DeskNudge.make(id: "n1", text: "Buy eggs", detail: "eggs\nmilk", when: nil, place: "a grocery store", leaving: false, now: now)
        #expect(eq(shop?.trigger, .arrive))
        #expect(eq(shop?.line(now: now, calendar: cal), "When you get to a grocery store"))
        let call = DeskNudge.make(id: "n2", text: "Call Mom", detail: nil, when: nil, place: "work", leaving: true, now: now)
        #expect(eq(call?.line(now: now, calendar: cal), "When you leave work"))
        let later = DeskNudge.make(id: "n3", text: "Stretch", detail: nil, when: "17:30", place: nil, leaving: false, now: now, calendar: cal)
        #expect(eq(later?.line(now: now, calendar: cal), "Today at 17:30"))
        #expect((DeskNudge.make(id: "n4", text: "Past", detail: nil, when: "2026-12-01T09:00", place: nil, leaving: false, now: now, calendar: cal)) == nil)
        #expect((DeskNudge.make(id: "n5", text: "", detail: nil, when: "17:30", place: nil, leaving: false, now: now)) == nil)
        #expect((DeskNudge.make(id: "n6", text: "No when", detail: nil, when: nil, place: nil, leaving: false, now: now)) == nil)
        #expect(later!.stale(now: now + 2 * 86400))
        #expect(!(shop!.stale(now: now + 30 * 86400)))
    }

    @Test func testChatOriginRoundTrips() {
        var c = DeskChat(session: "s1", project: "Home", text: "Done", at: now)
        c.origin = "siri-abc"
        var n = DeskNote(at: now); n.recent = [c]
        let back = try! JSONDecoder().decode(DeskNote.self, from: JSONEncoder().encode(n.fitted(compact: false)))
        #expect(eq(back.recent?.first?.origin, "siri-abc"))
    }
}

@Suite struct VoiceAndGoalTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.firstWeekday = 2; return c }
    /// Wednesday 2026-12-09 12:00 UTC (weeks start Monday the 7th).
    let wed: Double = 1_796_817_600

    @Test func testSpokenStripsMarkdownAndCuts() {
        let s = Spoken.make("## Done\n- Fixed the **login** bug\n```\ncode\n```\nSee [the PR](https://x.y/1) or https://a.b/c")
        #expect(s == "Done. Fixed the login bug. See the PR or a link.")
        let long = Spoken.make(String(repeating: "This is a sentence. ", count: 20), limit: 100, more: " More.")
        #expect(long.hasSuffix("sentence. More."))
        #expect(long.count < 120)
    }

    @Test func testSpokenAsks() {
        let p = DeskAsk(id: "a", session: "s1", project: "Weather App", kind: .permission, title: "Run a command", detail: "npm test", at: 0)
        #expect(Spoken.ask(p, pc: false) == "In Weather App, Claude wants to run a command: npm test. Allow it?")
        let c = DeskAsk(id: "b", session: "s1", project: "Site", kind: .choice, title: "Pick", detail: "Which color?", options: ["Red", "Blue"], at: 0)
        #expect(Spoken.ask(c, pc: true).contains("Site on your PC"))
        #expect(Spoken.ask(c, pc: true).contains("1, Red. 2, Blue"))
    }

    @Test func testSpokenChoiceMatching() {
        let o = ["Red", "Blue", "Use option 3 later"]
        #expect(Spoken.choice("two", options: o) == 1)
        #expect(Spoken.choice("The second one", options: o) == 1)
        #expect(Spoken.choice("blue", options: o) == 1)
        #expect(Spoken.choice("Use option 3 later", options: o) == 2)
        #expect(Spoken.choice("purple", options: o) == nil)
        #expect(Spoken.isSkip("Skip."))
        #expect(!Spoken.isSkip("skip the tests and ship"))
    }

    @Test func testCatchUp() {
        let b = DeskBrief(at: 100, headline: "Busy day", top: ["Ship it", "Call Sam"])
        let chats = [DeskChat(session: "s1", project: "Site", text: "Fixed the form.", at: 200),
                     DeskChat(session: "s2", project: "Old", text: "Old news.", at: 50)]
        let s = Spoken.catchUp(brief: b, chats: chats, working: 2, waiting: 1, since: 60, now: 300)
        #expect(s.hasPrefix("Busy day. First, Ship it. Then, Call Sam."))
        #expect(s.contains("Claude finished one thing. In Site: Fixed the form."))
        #expect(!s.contains("Old news"))
        #expect(s.hasSuffix("2 sessions are still working. One thing is waiting on you."))
        // Heard already: no briefing again.
        #expect(!Spoken.catchUp(brief: b, chats: [], working: 0, waiting: 0, since: 150, now: 300).contains("Busy day"))
    }

    @Test func testGoalWeeksAndHealth() {
        let mon = DeskWeekMath.week(of: wed, calendar: cal).start
        #expect(mon == wed - 2 * 86400 - 12 * 3600)
        var g = DeskGoal(id: "g1", title: "Gym", per: 3, created: mon - 30 * 86400)
        g.mark(at: mon - 3600, calendar: cal)          // last week
        g.mark(at: mon + 3600, calendar: cal)
        g.mark(2, at: wed - 60, calendar: cal)
        #expect(g.count(now: wed, calendar: cal) == 3)
        #expect(g.progress(now: wed, calendar: cal) == 1)
        #expect(g.line(now: wed, calendar: cal) == "3 of 3 this week")
        g.unmark(now: wed, calendar: cal)
        #expect(g.count(now: wed, calendar: cal) == 2)
        // Ticks older than the weeks kept go.
        g.mark(at: mon - 40 * 86400, calendar: cal)
        g.mark(at: wed, calendar: cal)
        #expect(!g.marks.contains { $0 < mon - 30 * 86400 })

        let behind = DeskGoal(id: "g2", title: "Write", per: 5, created: 0)
        let sunday = mon + 6.5 * 86400
        #expect(DeskWeekMath.health([behind], now: mon + 3600, calendar: cal) == .growing)   // too early to wilt
        #expect(DeskWeekMath.health([behind], now: sunday, calendar: cal) == .wilting)
        #expect(DeskWeekMath.health([], now: sunday, calendar: cal) == .resting)
        var done = behind
        done.mark(5, at: mon + 86400, calendar: cal)
        #expect(DeskWeekMath.health([done], now: sunday, calendar: cal) == .thriving)
        #expect(DeskWeekMath.score([done, behind], now: sunday, calendar: cal) == 0.5)
        #expect(DeskWeekMath.history([g], now: wed, weeks: 2, calendar: cal).last == 1.0 / 3)
    }

    @Test func testGoalLookupListingAndLimits() {
        let gs = [DeskGoal(id: "g-a", title: "Gym", per: 3, how: "calendar", created: 0),
                  DeskGoal(id: "g-b", title: "Write 30 minutes", per: 40, created: 0)]
        #expect(gs[1].per == 21)
        #expect(DeskWeekMath.find("gym", in: gs)?.id == "g-a")
        #expect(DeskWeekMath.find("write", in: gs)?.id == "g-b")
        #expect(DeskWeekMath.find("G-B", in: gs)?.id == "g-b")
        #expect(DeskWeekMath.find("swim", in: gs) == nil)
        let l = DeskWeekMath.listing(gs, now: 0)
        #expect(l.contains("- Gym [id g-a]: 0 of 3 this week. How to tell: calendar"))
        let w = DeskWeekReview(at: 0, mood: .great, headline: "Good", wins: ["a", "b", "c", "d", "e"], next: ["x"])
        #expect(w.wins.count == 4)
        #expect(w.alertBody == "✓ a\n✓ b\n✓ c\n✓ d\n→ x")
    }

    @Test func testGoalsRideInTheDeskNote() throws {
        var n = DeskNote(at: wed)
        var g = DeskGoal(id: "g1", title: "Gym", per: 3, created: 0)
        g.mark(at: wed - 30 * 86400); g.mark(at: wed - 60)
        n.goals = [g]
        n.week = DeskWeekReview(at: wed, mood: .okay, headline: "Fine week")
        let back = try #require(DeskNote.decode(try JSONEncoder().encode(n.fitted(compact: false))))
        #expect(back.goals == [g])
        #expect(back.week?.mood == .okay)
        #expect(n.fitted(compact: true).goals?.first?.marks.count == 1)
        #expect(!n.sameDesk(as: DeskNote(at: wed)))
    }
}
