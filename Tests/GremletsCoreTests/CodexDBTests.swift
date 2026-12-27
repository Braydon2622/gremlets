import Foundation
import Testing
@testable import GremletsCore

@Suite struct CodexDBTests {
    let t0 = Date(timeIntervalSince1970: 1_791_000_000)

    @Test func aThreadsTokensAndTimeCountFromItsTurnsOnce() {
        let threads = [CodexDB.Thread(id: "a", model: "gpt", tokens: 1000, subagent: false),
                       CodexDB.Thread(id: "b", model: "gpt", tokens: 300, subagent: true)]
        var turns = [CodexDB.Turn(thread: "a", started: t0, completed: t0 + 60, seconds: 60),
                     CodexDB.Turn(thread: "a", started: t0 + 600, completed: t0 + 780, seconds: 180),
                     CodexDB.Turn(thread: "b", started: t0 + 100, completed: t0 + 130, seconds: 30)]
        var counted: [String: UInt64] = [:]
        var book = AIUsageBook()
        book.add(CodexDB.events(threads: threads, turns: turns, counted: &counted))
        let day = book.days.values.first?[.codex]
        #expect(day?.inputTokens == 1300)
        #expect(day?.prompts == 2)                 // the subagent's turn isn't a prompt you wrote
        #expect(day?.workingSeconds == 270)
        // Read again: nothing new.
        #expect(CodexDB.events(threads: threads, turns: turns, counted: &counted).isEmpty)
        // A new turn brings only the new tokens.
        turns.append(CodexDB.Turn(thread: "a", started: t0 + 900, completed: t0 + 960, seconds: 60))
        var more = threads; more[0].tokens = 1500
        book.add(CodexDB.events(threads: more, turns: turns, counted: &counted))
        #expect(book.days.values.first?[.codex]?.inputTokens == 1800)
    }

    @Test func aTurnStillRunningWaits() {
        let threads = [CodexDB.Thread(id: "a", model: nil, tokens: 500, subagent: false)]
        let turns = [CodexDB.Turn(thread: "a", started: t0, completed: nil, seconds: 0)]
        var counted: [String: UInt64] = [:]
        #expect(CodexDB.events(threads: threads, turns: turns, counted: &counted).isEmpty)
        #expect(counted.isEmpty)
    }
}

@Suite struct PhoneMadeCodeTests {
    @Test func aPhonesFirstComputerLinkReadsAsTheSamePairing() {
        let p = WidgetPairing.new()
        #expect(WidgetPairing(link: p.mainLink) == p)
        #expect(WidgetPairing.isMain(p.mainLink))
        #expect(!WidgetPairing.isMain(p.code))
        #expect(!WidgetPairing.isMain("Gremlets code: \(p.code)"))
    }
}
