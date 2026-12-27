import Testing
import Foundation
@testable import GremletsCore

struct RemoteDeskTests {
    @Test func permissionPromptsReadPlainly() {
        let bash = DeskText.permission(tool: "Bash", input: ["command": "git push origin main"])
        #expect(bash.title == "Run a command")
        #expect(bash.detail == "git push origin main")
        #expect(DeskText.permission(tool: "Edit", input: ["file_path": "/a/b/App.swift"]).title == "Edit App.swift")
        #expect(DeskText.permission(tool: "mcp__github__create_pr", input: [:]).title.contains("create_pr"))
    }

    @Test func theQuestionIsTheParagraphWithTheQuestionMark() {
        let msg = "I refactored the loader.\n\nShould I also update the **tests**, or leave them?\n\nNotes: none."
        #expect(DeskText.lastQuestion(msg) == "Should I also update the tests, or leave them?")
        #expect(DeskText.lastQuestion("All done.") == "All done.")
    }

    @Test func aPlainDoneNoteDoesNotNeedYou() {
        func ask(_ kind: DeskAsk.Kind, _ title: String) -> DeskAsk {
            DeskAsk(id: "a", session: "s", project: "P", kind: kind, title: title, at: 1)
        }
        #expect(!ask(.question, "Claude is done").needsYou)
        #expect(ask(.question, "Claude asks").needsYou)
        #expect(ask(.permission, "Run a command").needsYou)
        #expect(ask(.review, "Review changes").needsYou)
    }

    @Test func doneNotesNeverCrowdOutWhatNeedsYou() {
        var n = DeskNote(at: 1)
        n.asks = [DeskAsk(id: "q", session: "s1", project: "P", kind: .question, title: "Claude asks", at: 1)]
        for i in 0..<5 {
            n.asks.append(DeskAsk(id: "d\(i)", session: "s2", project: "P", kind: .question, title: "Claude is done", at: Double(2 + i)))
        }
        #expect(n.fitted().asks.map(\.id) == ["q", "d2", "d3", "d4"])
    }

    @Test func numberedRepliesPickOptions() {
        #expect(DeskText.choose("2", from: ["React", "Vue"]) == "Vue")
        #expect(DeskText.choose("react", from: ["React", "Vue"]) == "React")
        #expect(DeskText.choose("Svelte please", from: ["React", "Vue"]) == "Svelte please")
        #expect(DeskText.choose("7", from: ["React", "Vue"]) == "7")
    }

    @Test func percentagesComeFromTheLastOneOnTheLine() {
        #expect(DeskText.percent(in: "Uploading 42%") == 42)
        #expect(DeskText.percent(in: "[=====>   ] 12% then 63.5 %") == 63)
        #expect(DeskText.percent(in: "no progress here") == nil)
        #expect(DeskText.percent(in: "250%") == nil)
    }

    @Test func answersComeFromPhoneActions() {
        #expect(DeskAnswer(action: "allow", text: nil) == .allow)
        #expect(DeskAnswer(action: "reply", text: "  run the tests ") == .reply("run the tests"))
        #expect(DeskAnswer(action: "reply", text: "   ") == nil)
        #expect(DeskAnswer(action: "launch-missiles", text: nil) == nil)
        #expect(DeskAnswer.keepGoing.wire["state"] == "pass")
    }

    @Test func aLoopIsManyFailuresWithFewSuccesses() {
        var g = LoopGuard()
        var t = 1000.0
        // Healthy: failures mixed with plenty of successes.
        for i in 0..<20 { t += 10; #expect(g.record(session: "a", failed: i % 4 == 0, at: t) == nil) }
        // Stuck: six failures in a row.
        var warned: Int?
        for _ in 0..<6 { t += 20; warned = g.record(session: "b", failed: true, at: t) ?? warned }
        #expect(warned == 6)
        // Then quiet for a while about the same session.
        t += 20
        #expect(g.record(session: "b", failed: true, at: t) == nil)
    }

    @Test func usageWarnsOnceWhenItWillRunOutBeforeTheReset() {
        var g = UsageGuard()
        let start = 10_000.0, resets = start + 3 * 3600
        #expect(g.read(pct: 50, resets: resets, at: start).warn == false)
        // 15 points in 10 minutes: 100% in ~23 more minutes, long before the reset.
        let r = g.read(pct: 65, resets: resets, at: start + 600)
        #expect(r.warn)
        #expect(r.runsOutAt != nil && r.runsOutAt! < resets)
        #expect(g.read(pct: 70, resets: resets, at: start + 800).warn == false)
        // A slow pace never warns.
        var slow = UsageGuard()
        _ = slow.read(pct: 60, resets: resets, at: start)
        #expect(slow.read(pct: 61, resets: resets, at: start + 1200).warn == false)
    }

    @Test func theMorningReportCoversTheNightOnly() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 7, minute: 5))!.timeIntervalSince1970
        let yesterdayNoon = morning - 19 * 3600
        let events = [
            DeskEvent(kind: .task, project: "Old", at: yesterdayNoon),
            DeskEvent(kind: .task, project: "Hearthside", text: "Fixed the build", at: morning - 6 * 3600),
            DeskEvent(kind: .task, project: "Gremlets", at: morning - 3 * 3600),
            DeskEvent(kind: .task, project: "Hearthside", at: morning - 2 * 3600),
            DeskEvent(kind: .jobFailed, project: "npm test", text: "exit 1", at: morning - 3600),
        ]
        let r = MorningReport.make(events: events, openAsks: 1, now: morning, calendar: cal)!
        #expect(r.tasks == 3)
        #expect(r.projects == ["Hearthside", "Gremlets"])
        #expect(r.jobsFailed == 1)
        #expect(r.headline == "3 tasks done in Hearthside and Gremlets · 1 failed")
        #expect(r.lines.last == "1 still waiting on you")
        #expect(MorningReport.make(events: [events[0]], openAsks: 0, now: morning, calendar: cal) == nil)
    }

    @Test func longMessagesKeepTheirTextAndLinesThroughCloudKit() {
        let long = "First I looked at the forecast code.  \n\n\n\nThen:\n- rounded the high\n- fixed the empty case\n\n" + String(repeating: "word ", count: 200) + "\n\nShould I also update the README?"
        var n = DeskNote(at: 1)
        n.asks = [DeskAsk(id: "a", session: "s", project: "P", kind: .question, title: "Claude asks", detail: DeskText.message(long), at: 1)]
        let full = n.fitted(compact: false).asks[0].detail!
        #expect(full.hasSuffix("Should I also update the README?"))
        #expect(full.contains("Then:\n- rounded the high\n- fixed the empty case"))
        #expect(!full.contains("\n\n\n"))
        #expect(full.count > 1000)
        #expect(n.fitted().asks[0].detail!.count <= 220)   // ntfy still gets the short form
        #expect(DeskText.excerpt(String(repeating: "x", count: 5000), DeskText.fullDetail).count == DeskText.fullDetail)
    }

    @Test func recentChatsKeepEachSessionsLatestReply() throws {
        var chats: [DeskChat] = []
        chats = DeskChat.record(DeskChat.from(stop: "Fixed the build.", session: "a", project: "P", at: 100)!, in: chats)
        chats = DeskChat.record(DeskChat.from(stop: "Done.\n\nShould I push it?", session: "b", project: "Q", at: 200)!, in: chats)
        chats = DeskChat.record(DeskChat.from(stop: "Pushed it.", session: "a", project: "P", at: 300)!, in: chats)
        #expect(chats.map(\.session) == ["a", "b"])
        #expect(chats[0].text == "Pushed it.")
        #expect(chats[1].asking == true && chats[1].text == "Done.\n\nShould I push it?")
        #expect(DeskChat.from(stop: "   ", session: "a", project: "P", at: 1) == nil)
        // Older than three days drops off; never more than `keep`.
        chats = DeskChat.record(DeskChat(session: "c", project: "R", text: "hi", at: 300 + 13 * 3600), in: chats)
        #expect(chats.map(\.session) == ["c", "a", "b"])
        chats = DeskChat.record(DeskChat(session: "d", project: "R", text: "hi", at: 300 + DeskChat.window + 1), in: chats)
        #expect(chats.map(\.session) == ["d", "c"])
        for i in 0..<(DeskChat.keep + 5) { chats = DeskChat.record(DeskChat(session: "x\(i)", project: "R", text: "hi", at: 50000 + Double(i)), in: chats) }
        #expect(chats.count == DeskChat.keep)
        // A note without `recent` (an older Mac or PC) still decodes.
        let old = try JSONDecoder().decode(DeskNote.self, from: Data(#"{"type":"desk","at":1,"asks":[],"queue":[],"jobs":[],"sessions":{},"listening":[]}"#.utf8))
        #expect(old.recent == nil)
    }

    @Test func deskNotesSealAndFitUnderTheRelayLimit() throws {
        let p = WidgetPairing.new()
        var n = DeskNote(at: 50)
        for i in 0..<8 {
            n.asks.append(DeskAsk(id: "a\(i)", session: "s1", project: "Hearthside", kind: .permission, title: "Run a command",
                                  detail: String(repeating: "x", count: 600), at: Double(i)))
        }
        n.jobs = (0..<8).map { DeskJob(id: "j\($0)", name: "build", state: .failed, started: 1) }
        n.recent = (0..<6).map { DeskChat(session: "s\($0)", project: "Hearthside", text: String(repeating: "y", count: 1500), at: Double($0)) }
        let fitted = n.fitted()
        #expect(fitted.asks.count == 4)
        #expect(fitted.recent?.map(\.session) == ["s5", "s4"])
        #expect(fitted.recent!.allSatisfy { $0.text.count <= 160 })
        #expect(fitted.asks.allSatisfy { ($0.detail?.count ?? 0) <= 220 })
        #expect(try p.seal(fitted).utf8.count < 3900)
        let msg: [String: Any] = ["event": "message", "id": "m1", "message": try p.seal(fitted)]
        let line = String(data: try JSONSerialization.data(withJSONObject: msg), encoding: .utf8)!
        #expect(p.latestDesk(inPoll: Data(line.utf8)) == fitted)
        // A desk note is not a widget snapshot (and the reverse).
        #expect(p.latest(inPoll: Data(line.utf8)) == nil)
    }

    @Test func phoneNotesCarryAnswers() throws {
        let n = PhoneNote(at: 5, action: "reply", session: "s2", ask: "abc", text: "yes, ship it")
        let back = PhoneNote.decode(try JSONEncoder().encode(n))
        #expect(back == n)
        let live = LiveClaude(sessions: [.init(id: "j1", project: "build 40%", state: .thinking, since: 3, kind: "job")], doneToday: 0, lead: "kindlet")
        let decoded = try JSONDecoder().decode(LiveClaude.self, from: try JSONSerialization.data(withJSONObject: live.json()))
        #expect(decoded == live)
        #expect(decoded.sessions[0].isJob)
    }

    @Test func pinsTakeLinksAndFitTheRelay() throws {
        #expect(DeskPin.link("  https://claude.ai/artifact/abc123 \n")?.absoluteString == "https://claude.ai/artifact/abc123")
        #expect(DeskPin.link("http://example.com") == nil)
        #expect(DeskPin.link("not a link") == nil)
        #expect(DeskPin.link("javascript:alert(1)") == nil)
        #expect(DeskPin.title(for: URL(string: "https://claude.ai/artifact/abc")!) == "Artifact")
        #expect(DeskPin.title(for: URL(string: "https://www.example.com/x")!) == "example.com")
        // Ids are stable between launches, and differ by kind.
        #expect(DeskPin.id(link: "https://a.b") == DeskPin.id(link: "https://a.b"))
        #expect(DeskPin.id(folder: "/Users/x/Proj").hasPrefix("p-") && DeskPin.id(link: "https://a.b").hasPrefix("a-"))
        var n = DeskNote(at: 1)
        n.pins = (0..<30).map { DeskPin(id: "a\($0)", kind: .artifact, title: String(repeating: "t", count: 200), url: "https://claude.ai/artifact/\($0)", at: Double($0)) }
        n.projects = (0..<12).map { DeskPin(id: "p\($0)", kind: .project, title: "Proj \($0)", at: Double($0)) }
        let compact = n.fitted()
        #expect(compact.pins?.count == 6 && compact.projects?.count == 3)
        #expect(compact.pins!.allSatisfy { $0.title.count <= 40 })
        let cloud = n.fitted(compact: false)
        #expect(cloud.pins?.count == DeskPin.keep && cloud.projects?.count == DeskPin.offer)
        #expect(!n.sameDesk(as: { var m = n; m.pins = []; return m }()))
        // Older notes without pins still decode.
        let old = try JSONDecoder().decode(DeskNote.self, from: Data(#"{"type":"desk","at":1,"asks":[],"queue":[],"jobs":[],"sessions":{},"listening":[]}"#.utf8))
        #expect(old.pins == nil && old.projects == nil)
    }
}
