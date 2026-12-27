import Foundation
import Testing
@testable import GremletsCore

private func tokens(_ evs: [AIEvent]) -> (input: Int, output: Int, cached: Int, prompts: Int) {
    var r = (input: 0, output: 0, cached: 0, prompts: 0)
    for e in evs {
        switch e.kind {
        case .prompt: r.prompts += 1
        case .reply(let i, let o, let c, _, _): r.input += i; r.output += o; r.cached += c
        case .compute: break
        }
    }
    return r
}

@Test func grokExportCountsPromptsAndReplies() {
    let json = #"""
    {"conversations":[{"conversation":{"id":"c1","title":"t"},"responses":[
      {"response":{"message":"what is a gremlet","sender":"human","create_time":{"$date":{"$numberLong":"1766000000000"}}}},
      {"response":{"message":"A small creature that lives on your desk.","sender":"ASSISTANT","create_time":{"$date":"2025-12-17T19:33:21.000Z"},"model":"grok-4"}}
    ]}]}
    """#
    let evs = AIUsageReaders.grokExport(Data(json.utf8))
    #expect(evs.count == 2)
    #expect(evs.allSatisfy { $0.source == .grok && $0.session == "c1" })
    let t = tokens(evs)
    #expect(t.prompts == 1)
    #expect(t.output == "A small creature that lives on your desk.".count / 4)
    #expect(t.input > 0)   // the prompt, estimated
}

@Test func geminiTakeoutCountsEachPromptAndItsAnswer() {
    let json = #"""
    [{"header":"Gemini Apps","title":"Prompted plan my week","time":"2026-12-18T15:22:33.123Z","products":["Gemini Apps"],
      "safeHtmlItem":[{"html":"<p>Here&#39;s a <b>plan</b>.</p>"}]},
     {"header":"Gemini Apps","title":"Used Gemini Apps","time":"2026-12-18T15:20:00Z"},
     {"header":"Search","title":"Prompted nothing","time":"2026-12-18T15:20:00Z"}]
    """#
    let evs = AIUsageReaders.geminiTakeout(Data(json.utf8))
    #expect(evs.count == 2)
    #expect(tokens(evs).prompts == 1)
    #expect(tokens(evs).output == "Here's a plan .".count / 4)
}

@Test func geminiCLICountsTokensAndOnlyNewMessages() {
    func file(_ n: Int) -> Data {
        let msgs = (0..<n).map { i in
            i % 2 == 0
                ? #"{"type":"user","timestamp":"2026-12-18T10:0\#(i):00Z","content":"fix the build"}"#
                : #"{"type":"gemini","timestamp":"2026-12-18T10:0\#(i):30Z","content":"Done.","model":"gemini-3-pro","tokens":{"input":1000,"output":50,"cached":600,"thoughts":20,"tool":0,"total":1070}}"#
        }
        return Data(#"{"sessionId":"g1","messages":[\#(msgs.joined(separator: ","))]}"#.utf8)
    }
    let first = AIUsageReaders.geminiCLI(file(2), session: "f", skip: 0)
    #expect(first.messages == 2)
    let t = tokens(first.events)
    #expect(t.prompts == 1 && t.input == 400 && t.output == 70 && t.cached == 600)
    let later = AIUsageReaders.geminiCLI(file(4), session: "f", skip: first.messages)
    #expect(later.events.count == 2 && later.messages == 4)
    #expect(later.events.allSatisfy { $0.session == "g1" && $0.source == .geminiCLI })
}

@Test func lmStudioFindsGenerationStatsWhereverTheyAre() {
    let json = #"""
    {"name":"chat","createdAt":1766000000000,"messages":[
      {"versions":[{"role":"user","content":[{"type":"text","text":"hi"}]}]},
      {"versions":[{"role":"assistant","steps":[{"genInfo":{"stats":{"promptTokensCount":120,"predictedTokensCount":45}, "modelIdentifier":"qwen3"}}]}]}
    ]}
    """#
    let r = AIUsageReaders.lmStudio(Data(json.utf8), session: "c", skip: 0, fallback: Date())
    #expect(r.found == 1)
    let t = tokens(r.events)
    #expect(t.input == 120 && t.output == 45 && t.prompts == 1)
    #expect(r.events.allSatisfy { $0.source == .ollama })
    #expect(AIUsageReaders.lmStudio(Data(json.utf8), session: "c", skip: 1, fallback: Date()).events.isEmpty)
}

@Test func importsGrokAndGeminiExportsAndKeepsThemOnRecount() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("imp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let grok = dir.appendingPathComponent("prod-grok-backend.json")
    try #"{"conversations":[{"conversation":{"id":"c1"},"responses":[{"response":{"message":"hello there","sender":"human","create_time":"2026-12-18T10:00:00Z"}},{"response":{"message":"Hi! How can I help?","sender":"assistant","create_time":"2026-12-18T10:00:05Z"}}]}]}"#
        .write(to: grok, atomically: true, encoding: .utf8)
    let s = AIUsageScanner(home: dir, stateURL: dir.appendingPathComponent("state.json"))
    let r = try s.importExport(grok)
    #expect(r.source == .grok && r.conversations == 1 && r.prompts == 1)
    let gem = dir.appendingPathComponent("MyActivity.json")
    try #"[{"header":"Gemini Apps","title":"Prompted hi","time":"2026-12-18T11:00:00Z","safeHtmlItem":[{"html":"Hello"}]}]"#
        .write(to: gem, atomically: true, encoding: .utf8)
    #expect(try s.importExport(gem).source == .gemini)
    #expect(s.book.total(.grok).prompts == 1 && s.book.total(.gemini).prompts == 1)
    #expect(AISource.grok.imported && AISource.gemini.imported && !AISource.geminiCLI.imported)
}

@Test func olderPhonesStillReadANoteWithNewTools() throws {
    let comp = ComputerStat(id: "mac", name: "Studio", model: "Mac15,1", thermal: 0, batteryC: nil, cpu: 0.2, memory: 0.5,
                            batteryPercent: nil, charging: nil, uptimeHours: 12, aiTokensToday: 1500, aiWorkingMinutesToday: 3, at: Date(timeIntervalSince1970: 1_766_000_000))
    var day = AIDay(); day.prompts = 3
    let note = AIStatsNote(computer: comp, tools: [.init(source: .claudeCode, today: day, lifetime: day), .init(source: .grok, today: day, lifetime: day)],
                           weekTokens: Array(repeating: 0, count: 7), weekWorkingMinutes: Array(repeating: 0, count: 7),
                           streak: 1, activeDays: 1, firstDay: nil, day: "2026-12-18")
    let data = try JSONEncoder().encode(note)
    let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    // "tools" holds only what iPhone 1.1 (21) knows; the rest rides in "moreTools", which it ignores.
    #expect((obj["tools"] as? [[String: Any]])?.compactMap { $0["source"] as? String } == ["claudeCode"])
    #expect((obj["moreTools"] as? [[Any]])?.count == 1)
    let round = try JSONDecoder().decode(AIStatsNote.self, from: data)
    #expect(round.tools.map(\.source) == [.claudeCode, .grok])
    #expect(round.tools[1].lifetime.prompts == 3 && round.tools[1].today.prompts == 3)
    // A tool this build doesn't know (from a newer computer) is skipped, not fatal.
    var future = obj
    future["moreTools"] = [["someFutureAI", [1, 2], [3]]]
    let back = try JSONDecoder().decode(AIStatsNote.self, from: JSONSerialization.data(withJSONObject: future))
    #expect(back.tools.map(\.source) == [.claudeCode])
}
