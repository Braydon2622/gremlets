import Foundation
import Testing
@testable import GremletsCore

@Suite struct AIStatsRelayTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    func t(_ s: String) -> Date { AIUsageReaders.iso.date(from: s)! }

    func note(id: String, now: Date, tokens: Int, days: Int = 3, tools: [AISource] = [.claudeCode]) -> AIStatsNote {
        var book = AIUsageBook()
        for back in 0..<days {
            let d = cal.date(byAdding: .day, value: -back, to: now)!
            for (i, s) in tools.enumerated() {
                book.add([.init(source: s, at: d, session: "\(id)-\(back)-\(i)", kind: .prompt(words: 12)),
                          .init(source: s, at: d.addingTimeInterval(90), session: "\(id)-\(back)-\(i)",
                                kind: .reply(input: tokens / 2, output: tokens / 2, cached: 0, words: 40, model: "model-\(s.rawValue)"))], calendar: cal)
            }
        }
        let pc = ComputerStat(id: id, name: id, model: "Mac15,1", thermal: 1, batteryC: 31, cpu: 0.3, memory: 0.6,
                              batteryPercent: 80, charging: false, uptimeHours: 30, aiTokensToday: tokens * tools.count,
                              aiWorkingMinutesToday: 2, at: now)
        return AIStatsNote.make(book: book, computer: pc, now: now, calendar: cal)
    }

    @Test func sealsOpensAndFitsTheRelay() throws {
        let now = t("2026-12-15T12:00:00Z")
        let p = WidgetPairing.new()
        let n = note(id: "mac", now: now, tokens: 1000, tools: AISource.allCases)
        let sealed = try p.seal(n)
        #expect(sealed.utf8.count < 4096, "ntfy's limit")
        let opened = try #require(p.openAIStats(Data(sealed.utf8)))
        #expect(opened.computer.id == "mac")
        #expect(opened.lifetimeAll.tokens == n.lifetimeAll.tokens)
        #expect(WidgetSnapshot.decode(try n.relayData()) == nil, "the widget's reader skips it")
        #expect(WidgetPairing.new().openAIStats(Data(sealed.utf8)) == nil, "another pairing can't open it")
    }

    @Test func aBigNoteIsTrimmedToFit() throws {
        var n = note(id: "mac", now: t("2026-12-15T12:00:00Z"), tokens: 1000, tools: AISource.allCases)
        for i in n.tools.indices {
            for k in 0..<40 { n.tools[i].lifetime.models["a-rather-long-model-name-\(k)"] = k; n.tools[i].today.models["m\(k)"] = k }
        }
        let d = try n.relayData()
        #expect(d.count <= AIStatsNote.maxRelayBytes)
        #expect(AIStatsNote.decodeRelay(d) != nil)
    }

    @Test func pollKeepsTheNewestNotePerComputer() throws {
        let now = t("2026-12-15T12:00:00Z")
        let p = WidgetPairing.new()
        let old = note(id: "mac", now: now.addingTimeInterval(-600), tokens: 10)
        let new = note(id: "mac", now: now, tokens: 20)
        let pc = note(id: "pc", now: now, tokens: 5)
        let lines = try [old, new, pc].map { n -> String in
            let m: [String: Any] = ["event": "message", "message": try p.seal(n)]
            return String(data: try JSONSerialization.data(withJSONObject: m), encoding: .utf8)!
        } + [#"{"event":"open"}"#]
        let got = p.latestAIStats(inPoll: Data(lines.joined(separator: "\n").utf8))
        #expect(got.count == 2)
        #expect(got.first { $0.computer.id == "mac" }?.todayAll.tokens == 20)
    }

    @Test func computersAddUpAndOldNotesLineUpWithToday() {
        let now = t("2026-12-15T12:00:00Z")
        let mac = note(id: "mac", now: now, tokens: 100, tools: [.claudeCode, .codex])
        // The PC last posted yesterday: its "today" is yesterday, and its week is one day behind.
        let pc = note(id: "pc", now: now.addingTimeInterval(-86400), tokens: 1000)
        let s = AISummary.combine([mac, pc], now: now, calendar: cal)
        #expect(s.today.tokens == 200, "only the Mac's today counts")
        #expect(s.lifetime.tokens == 600 + 3000)
        #expect(s.weekTokens[6] == 200)
        #expect(s.weekTokens[5] == 200 + 1000, "yesterday: both computers")
        #expect(s.weekTokens[3] == 1000, "the PC's first day")
        #expect(s.streak == 3)
        #expect(s.tools.first?.source == .claudeCode, "busiest first")
        #expect(s.computers.count == 2 && s.computers.first?.id == "mac")
        #expect(s.computers.last?.aiTokensToday == 0, "yesterday's figure isn't today's")
        #expect(s.sharedTokensToday == 200)
        #expect(s.topModels.first?.name == "model-claudeCode")
        #expect(AISummary.combine([], now: now, calendar: cal).isEmpty)
    }
}
