import Foundation
import Testing
@testable import GremletsCore

@Suite struct ChatDeliveryTests {
    @Test func everyWordIsTypedAndNewLinesNeverSend() {
        let t = "Build The Long Peace, stage A.\n\n- \"Keep\" the changes 👩‍👩‍👧‍👦 café\r\n\tthen stop."
        let p = ChatDelivery.pieces(t)
        #expect(p.allSatisfy { if case .words(let w) = $0 { return w.utf16.count <= 18 && !w.contains { $0.isNewline } }; return true })
        #expect(p.map { if case .words(let w) = $0 { return w }; return "\n" }.joined() == t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\t", with: "    "))
        #expect(p.filter { $0 == .newLine }.count == 3 && ChatDelivery.pieces("").isEmpty)
        let long = String(repeating: "Plan it well. ", count: 2000)
        #expect(ChatDelivery.pieces(long).reduce(0) { if case .words(let w) = $1 { return $0 + w.count }; return $0 } == long.count)
    }
    @Test func onlySendsWhatYouWrote() {
        #expect(ChatDelivery.same("- one\n- \"two\"", "• one\n• “two” "))
        #expect(!ChatDelivery.same("Stop the copy", "Stop the") && !ChatDelivery.same("Stop the copy", "Stop the copyx"))
        #expect(ChatDelivery.same("42?", "42? ") && !ChatDelivery.same("42?", "43?") && !ChatDelivery.same("go", ""))
    }
    @Test func findsItInTheRealChat() {
        let l = [DeskTranscript.Entry(role: .you, text: "carry on", at: 50), .init(role: .claude, text: "carry on", at: 120), .init(role: .you, text: "carry on ", at: 130), .init(role: .claude, text: "Done.", at: 140)]
        #expect(ChatDelivery.landed("carry on", in: l, since: 100) && !ChatDelivery.landed("carry on", in: Array(l.prefix(2)), since: 100))
        #expect(ChatDelivery.reading(nil, in: l, since: 130) == .answer("Done.") && ChatDelivery.reading(nil, in: l, since: 150) == .nothing)
    }
    func you(_ t: String, _ at: Double) -> DeskTranscript.Entry { .init(role: .you, text: t, at: at) }
    func claude(_ t: String, _ at: Double, _ end: String? = "end_turn") -> DeskTranscript.Entry { .init(role: .claude, text: t, at: at, end: end) }
    func tool(_ at: Double) -> DeskTranscript.Entry { .init(role: .tool, text: "ls", tool: "Bash", at: at, end: "tool_use") }
    @Test func sayingSomethingBeforeAStepIsNotTheAnswer() {
        let l = [you("fix it", 10), claude("I'll look first.", 11, "tool_use"), tool(12)]
        #expect(ChatDelivery.reading("fix it", in: l, since: 9) == .partway)
        #expect(ChatDelivery.reading("fix it", in: l + [claude("Fixed.", 20)], since: 9) == .answer("Fixed."))
        #expect(ChatDelivery.reading("fix it", in: [you("fix it", 10), claude("You've hit your limit", 11, "error:rate_limit")], since: 9) == .trouble(kind: "rate_limit", "You've hit your limit"))
    }
    @Test func eachMessageGetsItsOwnAnswer() {
        let l = [you("one", 10), claude("First.", 12), you("two", 20), claude("Second.", 22)]
        #expect(ChatDelivery.reading("one", in: l, since: 9) == .answer("First.") && ChatDelivery.reading("two", in: l, since: 9) == .answer("Second."))
        // The second came in the middle of the first: one answer covers both.
        let m = [you("one", 10), claude("Looking.", 11, "tool_use"), tool(12), you("two", 13), claude("Both done.", 22)]
        #expect(ChatDelivery.reading("one", in: m, since: 9) == .answer("Both done.") && ChatDelivery.reading("two", in: m, since: 9) == .answer("Both done."))
        #expect(ChatDelivery.reading("three", in: l, since: 30) == .nothing && ChatDelivery.saidSince(15, in: l)?.text == "two" && ChatDelivery.saidSince(25, in: l) == nil)
    }
    @Test func sentOnlyCountsOnceTheChatHasIt() {
        var o = Outgoing(chat: "local_1", text: "go", at: 0)
        #expect(o.ready(1)); o.missed("No box", now: 1); #expect(!o.ready(2) && o.ready(20) && o.held == nil)
        for i in 0..<4 { o.missed("No box", now: Double(i) * 1000) }; #expect(o.held == "No box" && !o.ready(9_999_999))
        var p = Outgoing(chat: "local_1", text: "go", at: 0); p.sent = 10
        #expect(!p.ready(50) && !p.lost(chatBusy: false, now: 60) && p.lost(chatBusy: false, now: 120) && !p.lost(chatBusy: true, now: 120))
    }
    @Test func readsHowATurnEndedAndWhatYouSaidMeanwhile() {
        let l = [#"{"type":"assistant","timestamp":"2026-12-01T10:00:00.000Z","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"text","text":"Looking."}]}}"#,
                 #"{"type":"attachment","timestamp":"2026-12-01T10:00:01.000Z","attachment":{"type":"queued_command","origin":{"kind":"human"},"prompt":"and the footer"}}"#,
                 #"{"type":"attachment","timestamp":"2026-12-01T10:00:01.000Z","attachment":{"type":"queued_command","origin":{"kind":"task-notification"},"prompt":"a helper is back"}}"#,
                 #"{"type":"user","origin":{"kind":"peer"},"message":{"role":"user","content":"from another agent"}}"#,
                 #"{"type":"assistant","isApiErrorMessage":true,"error":"server_error","message":{"role":"assistant","stop_reason":"stop_sequence","content":[{"type":"text","text":"API Error"}]}}"#]
        let e = DeskTranscript.parse(Data((l.joined(separator: "\n") + "\n").utf8), session: "s", project: "", now: 0).transcript.entries
        #expect(e.map(\.text) == ["Looking.", "and the footer", "API Error"] && e.map(\.end) == ["tool_use", nil, "error:server_error"])
        #expect(AgentTranscript.midTool(Data(#"{"message":{"content":[{"type":"tool_use","id":"a"}]}}"#.utf8)))
        #expect(!AgentTranscript.midTool(Data((#"{"message":{"content":[{"type":"tool_use","id":"a"}]}}"# + "\n" + #"{"message":{"content":[{"type":"tool_result","tool_use_id":"a"}]}}"#).utf8)))
    }
    @Test func onlyAQuestionAtTheEndIsAQuestion() {
        for t in ["All good.\n\nShould I push it?", "Which one?\n\n1. Red\n2. Blue", "Done.\n\n**Want me to go on?**", "Should I merge it? Tests pass.", "Red or blue?\n\nEither is fine by me."] { #expect(DeskText.question(t) != nil, "\(t)") }
        for t in ["Fixed. See https://x.com/?q=1 for more.", "Why did it fail? The cache was old. I cleared it.\n\nIt's fast now.\n\nAll tests pass.", "Use `a ? b : c` there.", "```\nready?\n```\nDone.", "All done."] { #expect(DeskText.question(t) == nil, "\(t)") }
    }
    @Test func claudesOwnSummaryIsNotYourMessage() {
        let l = #"{"type":"user","message":{"role":"user","content":"carry on"}}"# + "\n" + #"{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"This session is being continued"}}"# + "\n"
        #expect(DeskTranscript.parse(Data(l.utf8), session: "s", project: "", now: 0).transcript.entries.map(\.text) == ["carry on"])
    }
    @Test func oldCopiesStepAsideForTheRealChats() {
        var t = Team(), x = Teammate(id: "x", name: "Fix the cart", folder: "/Users/x/shop", at: 0)
        x.from = "local_1"; x.busy = true; x.conversation = "copy"
        t.mates = [x, Teammate(id: "y", name: "Moss", folder: "/Users/x/shop", at: 0)]
        t.rooms = [Room(id: "r", name: "r", members: ["x", "y"])]
        #expect(t.retireCopies() == ["local_1"] && t.mates.map(\.id) == ["y"] && t.old?.first?.conversation == "copy" && t.old?.first?.busy == false && t.rooms[0].members == ["y"])
        #expect(t.retireCopies().isEmpty && t.old?.count == 1)
        let d = try? JSONDecoder().decode(Team.self, from: JSONEncoder().encode(t))
        #expect(d == t)
    }
    @Test func aTeamSavedBeforeThisStillOpens() throws {
        var t = Team(); t.mates = [Teammate(id: "x", name: "Moss", folder: "/x", at: 0)]
        var j = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Any]), m = try #require(j["mates"] as? [[String: Any]])
        m[0]["branchOff"] = true; j["mates"] = m
        #expect(try JSONDecoder().decode(Team.self, from: JSONSerialization.data(withJSONObject: j)) == t)
    }
    @Test func aJobSentAgainLaterIsTimedFromThen() {
        var o = Outgoing(chat: "local_1", text: "go", at: 1000)
        #expect(o.begun == 1000 && o.where(now: 1000).contains("stop typing"))
        o.missed("No box", now: 1000); #expect(o.where(now: 1005) == "Claude was still opening the chat. Tries again in 10 s.")
        o.sent = 9000; #expect(o.begun == 8990 && o.where(now: 9001).contains("It's in Claude"))
        o.sent = 1002; #expect(o.begun == 1000)
    }
    @Test func aMovedProjectsChatIsReadFromItsNewestFile() {
        let old = AgentTranscript.Log(id: "a", path: "/old/a.jsonl", size: 100, changed: 10), new = AgentTranscript.Log(id: "a", path: "/new/a.jsonl", size: 120, changed: 20)
        let other = AgentTranscript.Log(id: "b", path: "/old/b.jsonl", size: 5, changed: 1)
        #expect(AgentTranscript.current([old, other, new]) == [other, new] && AgentTranscript.current([new, old]) == [new])
    }
    @Test func aCopiedChatIsNotCountedTwice() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gremlets-copy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        func put(_ dir: String, _ n: Int) throws {
            let d = home.appendingPathComponent(".claude/projects/\(dir)"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            let l = (0..<n).map { #"{"type":"assistant","timestamp":"2026-01-0\#($0 + 1)T10:00:00.000Z","message":{"id":"m\#($0)","role":"assistant","model":"claude-opus-5-6","usage":{"input_tokens":10,"output_tokens":100}}}"# }
            try (l.joined(separator: "\n") + "\n").write(to: d.appendingPathComponent("chat-1.jsonl"), atomically: true, encoding: .utf8)
        }
        func total(_ s: AIUsageScanner) throws -> String { String(decoding: try { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return try e.encode(s.book.days) }(), as: UTF8.self) }
        try put("old", 4)
        let moved = AIUsageScanner(home: home, stateURL: nil); moved.scan()
        try put("new", 5); moved.scan(); moved.scan()
        try FileManager.default.removeItem(at: home.appendingPathComponent(".claude/projects/old"))
        let fresh = AIUsageScanner(home: home, stateURL: nil); fresh.scan()
        let a = try total(moved), b = try total(fresh); #expect(moved.book.total().outputTokens == 500); #expect(a == b); #expect(fresh.book.total().outputTokens == 500)
    }
    @Test func onlyTheVerySameMessageCountsAsLeftOver() {
        let t = "Fix the 5 tests.\nDon't push."
        #expect(ChatDelivery.leftover(t, "Fix the 5 tests.\n\nDon\u{2019}t push. "))
        #expect(!ChatDelivery.leftover(t, "Fix the 50 tests.\nDon't push."))
        #expect(!ChatDelivery.leftover(t, "Fix the 5 tests."))
        #expect(!ChatDelivery.leftover(t, t + " Thanks"))
        // Handed on by the main chat before, told directly now, or the other way round: one job.
        #expect(ChatDelivery.leftover(t, ChatDelivery.note + t) && ChatDelivery.leftover(ChatDelivery.note + t, t))
        #expect(ChatDelivery.same(t, ChatDelivery.note + t) && !ChatDelivery.same(t, ChatDelivery.note + "Something else"))
        #expect(!ChatDelivery.leftover(t, ChatDelivery.note + t + " And this.") && !ChatDelivery.leftover("", ChatDelivery.note))
        #expect(ChatDelivery.landed(t, in: [.init(role: .you, text: ChatDelivery.note + t, at: 100)], since: 100))
        #expect(ChatDelivery.inTheWay("Try the\n\nblue one \u{200B}").contains("\u{201C}Try the blue one\u{201D}"))
        #expect(ChatDelivery.inTheWay(String(repeating: "long words ", count: 40)).count < 170)
        #expect(!ChatDelivery.leftover("", "") && !ChatDelivery.leftover(" ", "\u{200B}"))
    }
    @Test func aBackgroundTasksNoticeIsNotYourWords() {
        let l = #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Building."}]}}"# + "\n" + #"{"type":"user","message":{"role":"user","content":"<task-notification>\n<task-id>b1</task-id>"}}"# + "\n"
        var f = AgentFileFacts(); _ = AgentTranscript.read(Data(l.utf8), into: &f)
        #expect(f.last?.text == "Building." && f.turns == 0)
    }
}
