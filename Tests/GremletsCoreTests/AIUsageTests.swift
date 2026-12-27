import Foundation
import Testing
@testable import GremletsCore

@Suite struct AIUsageTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    func t(_ s: String) -> Date { AIUsageReaders.iso.date(from: s)! }

    @Test func claudeCodeCountsPromptsTokensOncePerMessageAndWords() {
        let lines: [Substring] = [
            #"{"type":"user","timestamp":"2026-12-15T10:00:00Z","sessionId":"s","message":{"role":"user","content":"fix the login bug please"}}"#,
            #"{"type":"assistant","timestamp":"2026-12-15T10:00:20Z","message":{"id":"m1","model":"claude-opus-5-5","content":[{"type":"text","text":"On it now"}],"usage":{"input_tokens":10,"cache_creation_input_tokens":90,"cache_read_input_tokens":500,"output_tokens":40}}}"#,
            #"{"type":"assistant","timestamp":"2026-12-15T10:00:21Z","message":{"id":"m1","model":"claude-opus-5-5","content":[{"type":"tool_use","name":"Read"}],"usage":{"input_tokens":10,"cache_creation_input_tokens":90,"cache_read_input_tokens":500,"output_tokens":40}}}"#,
            #"{"type":"user","timestamp":"2026-12-15T10:00:22Z","message":{"role":"user","content":[{"type":"tool_result","content":"..."}]}}"#,
            #"{"type":"assistant","timestamp":"2026-12-15T10:03:00Z","message":{"id":"m2","model":"claude-opus-5-5","content":[{"type":"text","text":"Fixed it."}],"usage":{"input_tokens":5,"output_tokens":20,"cache_read_input_tokens":700}}}"#,
            #"{"type":"user","isMeta":true,"timestamp":"2026-12-15T10:04:00Z","message":{"content":"<command-name>/clear</command-name>"}}"#,
        ]
        var last: String?
        let evs = AIUsageReaders.claudeCode(lines: lines, session: "s", lastID: &last)
        var book = AIUsageBook()
        book.add(evs, calendar: cal)
        let d = book.days["2026-12-15"]![.claudeCode]!
        #expect(d.prompts == 1)
        #expect(d.wordsWritten == 5)
        #expect(d.inputTokens == 105)
        #expect(d.outputTokens == 60)
        #expect(d.cachedTokens == 1200)
        #expect(d.wordsBack == 5)
        #expect(d.replies == 2)
        #expect(d.models["claude-opus-5-5"] == 165)
        #expect(d.sessions == 1)
        // Working: prompt at 10:00:00 to last reply at 10:03:00.
        #expect(d.workingSeconds == 180)
        // On it: 10:00:00 → 10:03:00 plus the opening minute.
        #expect(d.activeSeconds == 240)
        #expect(last == "m2")
    }

    @Test func readingInTwoPiecesAddsUpTheSame() {
        let a: [AIEvent] = [
            .init(source: .codex, at: t("2026-12-15T09:00:00Z"), session: "x", kind: .prompt(words: 3)),
            .init(source: .codex, at: t("2026-12-15T09:02:00Z"), session: "x", kind: .reply(input: 1, output: 2, cached: 0, words: 4, model: "gpt-5")),
        ]
        let b: [AIEvent] = [
            .init(source: .codex, at: t("2026-12-15T09:04:00Z"), session: "x", kind: .reply(input: 1, output: 2, cached: 0, words: 4, model: "gpt-5")),
        ]
        var whole = AIUsageBook(); whole.add(a + b, calendar: cal)
        var split = AIUsageBook(); split.add(a, calendar: cal); split.add(b, calendar: cal)
        #expect(whole.days == split.days)
        #expect(whole.day("2026-12-15").workingSeconds == 240)
        #expect(whole.day("2026-12-15").sessions == 1)
        // Replaying older events (a log read again from the start) changes nothing.
        split.add(a, calendar: cal)
        #expect(split.days == whole.days)
    }

    @Test func longGapsStartANewStretchAndArentWork() {
        let evs: [AIEvent] = [
            .init(source: .claudeCode, at: t("2026-12-15T08:00:00Z"), session: "s", kind: .prompt(words: 1)),
            .init(source: .claudeCode, at: t("2026-12-15T10:00:00Z"), session: "s", kind: .reply(input: 0, output: 1, cached: 0, words: 1, model: nil)),
        ]
        var book = AIUsageBook(); book.add(evs, calendar: cal)
        let d = book.day("2026-12-15")
        #expect(d.workingSeconds == 0)
        #expect(d.activeSeconds == 120)   // two lone minutes
    }

    @Test func aLongTurnCountsInFull() {
        // One prompt, then Claude works for two hours: a step every 10 minutes (replies and tool results).
        var evs: [AIEvent] = [.init(source: .claudeCode, at: t("2026-12-15T08:00:00Z"), session: "s", kind: .prompt(words: 1))]
        for i in 1...12 {
            evs.append(.init(source: .claudeCode, at: t("2026-12-15T08:00:00Z").addingTimeInterval(Double(i) * 600), session: "s",
                             kind: .reply(input: 0, output: 0, cached: 0, words: 0, model: nil)))
        }
        var book = AIUsageBook(); book.add(evs, calendar: cal)
        #expect(book.day("2026-12-15").workingSeconds == 7200)
    }

    @Test func toolResultsAreStepsNotReplies() {
        let lines: [Substring] = [
            #"{"type":"user","timestamp":"2026-12-15T09:00:00Z","message":{"content":"build it"}}"#,
            #"{"type":"assistant","timestamp":"2026-12-15T09:01:00Z","message":{"id":"m1","content":[{"type":"tool_use"}],"usage":{"input_tokens":10,"output_tokens":5}}}"#,
            #"{"type":"user","timestamp":"2026-12-15T09:13:00Z","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#,
            #"{"type":"assistant","timestamp":"2026-12-15T09:14:00Z","message":{"id":"m2","content":[{"type":"text","text":"Built."}],"usage":{"input_tokens":10,"output_tokens":5}}}"#,
        ]
        var last: String?
        let evs = AIUsageReaders.claudeCode(lines: lines, session: "s", lastID: &last)
        var book = AIUsageBook(); book.add(evs, calendar: cal)
        let d = book.day("2026-12-15")
        #expect(d.workingSeconds == 14 * 60)
        #expect(d.replies == 1)
        #expect(d.prompts == 1)
    }

    @Test func codexReadsPromptsRepliesAndTokens() {
        let lines: [Substring] = [
            #"{"timestamp":"2026-12-15T11:00:00Z","type":"turn_context","payload":{"model":"gpt-5-codex"}}"#,
            #"{"timestamp":"2026-12-15T11:00:01Z","type":"event_msg","payload":{"type":"user_message","message":"add a dark mode toggle"}}"#,
            #"{"timestamp":"2026-12-15T11:00:30Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":1000,"cached_input_tokens":800,"output_tokens":50,"reasoning_output_tokens":25}}}}"#,
            #"{"timestamp":"2026-12-15T11:00:31Z","type":"event_msg","payload":{"type":"agent_message","message":"Done, added the toggle."}}"#,
        ]
        var model: String?
        var book = AIUsageBook()
        book.add(AIUsageReaders.codex(lines: lines, session: "r", model: &model), calendar: cal)
        let d = book.days["2026-12-15"]![.codex]!
        #expect(d.prompts == 1 && d.wordsWritten == 5)
        #expect(d.inputTokens == 200 && d.cachedTokens == 800 && d.outputTokens == 75)
        #expect(d.replies == 1 && d.wordsBack == 4)
        #expect(d.models["gpt-5-codex"] == 275)
        #expect(d.workingSeconds == 30)
    }

    @Test func chatExportsAreRecognisedAndEstimated() throws {
        let gpt = #"""
        [{"id":"c1","mapping":{
          "a":{"message":{"author":{"role":"user"},"create_time":1797000000,"content":{"parts":["what is a monad"]}}},
          "b":{"message":{"author":{"role":"assistant"},"create_time":1797000010,"content":{"parts":["A monad is a pattern."]},"metadata":{"model_slug":"gpt-5"}}},
          "c":{"message":null}}}]
        """#
        let claude = #"""
        [{"uuid":"k","chat_messages":[
          {"sender":"human","created_at":"2026-12-10T10:00:00Z","text":"hello there"},
          {"sender":"assistant","created_at":"2026-12-10T10:00:05Z","text":"Hi! How can I help?"}]}]
        """#
        let g = AIUsageReaders.chatGPTExport(Data(gpt.utf8))
        #expect(g.count == 2)
        if case .reply(let i, let o, _, let w, let m) = g[1].kind {
            #expect(i == 5 && o == 21 / 4 && w == 5 && m == "gpt-5")
        } else { Issue.record("second event should be the reply") }
        let c = AIUsageReaders.claudeExport(Data(claude.utf8))
        #expect(c.map(\.source) == [.claudeChat, .claudeChat])

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aiusage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("conversations.json")
        try Data(claude.utf8).write(to: f)
        let s = AIUsageScanner(home: dir, stateURL: nil)
        let r = try s.importExport(f)
        #expect(r.source == .claudeChat && r.conversations == 1 && r.prompts == 1)
        // Importing again replaces, it doesn't double.
        try s.importExport(f)
        #expect(s.book.total(.claudeChat).prompts == 1)
    }

    @Test func ollamaLogLines() {
        let lines: [Substring] = [
            #"[GIN] 2026/12/15 - 10:22:33 | 200 |  2.5s |       127.0.0.1 | POST     "/api/chat""#,
            #"[GIN] 2026/12/15 - 10:22:40 | 200 |  812.5ms |       127.0.0.1 | POST     "/api/generate""#,
            #"[GIN] 2026/12/15 - 10:22:41 | 200 |  40µs |       127.0.0.1 | GET      "/api/tags""#,
            #"[GIN] 2026/12/15 - 10:22:50 | 500 |  1m2s |       127.0.0.1 | POST     "/api/chat""#,
        ]
        var book = AIUsageBook()
        book.add(AIUsageReaders.ollama(lines: lines, calendar: cal), calendar: cal)
        let d = book.days["2026-12-15"]![.ollama]!
        #expect(d.prompts == 2)
        #expect(abs(d.workingSeconds - 3.3125) < 0.0001)
        #expect(AIUsageReaders.goDuration("1h0m3s") == 3603)
    }

    @Test func scannerReadsOnlyNewLines() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("aiusage-\(UUID().uuidString)")
        let proj = home.appendingPathComponent(".claude/projects/p")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let f = proj.appendingPathComponent("sess.jsonl")
        try (#"{"type":"user","timestamp":"2026-12-15T10:00:00Z","message":{"content":"one two"}}"# + "\n").write(to: f, atomically: true, encoding: .utf8)
        let s = AIUsageScanner(home: home, stateURL: nil)
        #expect(s.scan())
        #expect(s.book.total().prompts == 1)
        #expect(!s.scan())
        let h = try FileHandle(forWritingTo: f); try h.seekToEnd()
        h.write(Data((#"{"type":"user","timestamp":"2026-12-15T10:01:00Z","message":{"content":"three"}}"# + "\n" + #"{"type":"user","timestamp":"2026-12-15T10:02"#).utf8))
        try h.close()
        #expect(s.scan())
        #expect(s.book.total().prompts == 2)
        #expect(s.book.total().wordsWritten == 3)
    }

    @Test func noteIsSmallAndStreaksCount() throws {
        var book = AIUsageBook()
        let now = t("2026-12-15T12:00:00Z")
        for back in 0..<3 {
            let d = cal.date(byAdding: .day, value: -back, to: now)!
            book.add([.init(source: .claudeCode, at: d, session: "s\(back)", kind: .reply(input: 1000, output: 500, cached: 0, words: 10, model: "claude-opus-5-5"))], calendar: cal)
        }
        #expect(book.streak(today: now, calendar: cal) == 3)
        let pc = ComputerStat(id: "mac", name: "Studio", model: "Mac15,1", thermal: 0, batteryC: nil, cpu: 0.2, memory: 0.5,
                              batteryPercent: nil, charging: nil, uptimeHours: 12, aiTokensToday: 1500, aiWorkingMinutesToday: 3, at: now)
        let note = AIStatsNote.make(book: book, computer: pc, now: now, calendar: cal)
        #expect(note.weekTokens.suffix(3) == [1500, 1500, 1500])
        #expect(note.lifetimeAll.tokens == 4500)
        #expect(try JSONEncoder().encode(note).count < 2500)
        #expect(flexNumber(1_234_567) == "1.2M" && flexNumber(45_600) == "46K" && flexNumber(812) == "812")
    }
}

@Test func aChatsTokensIncludeItsSubagentsAndCountEachMessageOnce() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chat-tokens-\(UUID().uuidString)")
    let sub = dir.appendingPathComponent("abc/subagents")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    func reply(_ id: String, _ i: Int, _ o: Int) -> String {
        #"{"type":"assistant","timestamp":"2026-12-18T10:00:00Z","message":{"id":"\#(id)","model":"m","usage":{"input_tokens":\#(i),"cache_creation_input_tokens":5,"output_tokens":\#(o),"cache_read_input_tokens":9999},"content":[{"type":"text","text":"hi"}]}}"#
    }
    // The same message split over two lines counts once; cached reads aren't counted.
    try ([reply("m1", 10, 20), reply("m1", 10, 20), reply("m2", 1, 2)].joined(separator: "\n") + "\n")
        .write(to: dir.appendingPathComponent("abc.jsonl"), atomically: true, encoding: .utf8)
    try (reply("s1", 100, 200) + "\n").write(to: sub.appendingPathComponent("agent-1.jsonl"), atomically: true, encoding: .utf8)
    #expect(AIUsageReaders.claudeCodeTokens(transcript: dir.appendingPathComponent("abc.jsonl").path) == (35 + 8) + 305)
    #expect(AIUsageReaders.claudeCodeTokens(transcript: dir.appendingPathComponent("missing.jsonl").path) == 0)
}

@Test func chatTokensReadOnlyNewLinesAndWaitForAHalfWrittenOne() throws {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString).jsonl")
    func reply(_ id: String, _ o: Int) -> String {
        #"{"type":"assistant","timestamp":"2026-12-18T10:00:00Z","message":{"id":"\#(id)","model":"m","usage":{"input_tokens":0,"output_tokens":\#(o)},"content":[]}}"#
    }
    try (reply("a", 10) + "\n" + reply("b", 5)).write(to: f, atomically: true, encoding: .utf8)   // "b" has no newline yet
    var t = ChatTokens()
    #expect(t.count(transcript: f.path) == 10)
    let h = try FileHandle(forWritingTo: f); try h.seekToEnd()
    try h.write(contentsOf: Data(("\n" + reply("b", 5) + "\n" + reply("c", 1) + "\n").utf8)); try h.close()
    // "b" was split over two lines (the half one, then whole): counted once.
    #expect(t.count(transcript: f.path) == 16)
    #expect(t.count(transcript: f.path) == 16)
}
