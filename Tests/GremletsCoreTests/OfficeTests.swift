import Foundation
import Testing
@testable import GremletsCore

/// The Back Office's event handling (Office.swift).
@Suite struct OfficeTests {
    let now = 1_800_000_000.0

    @Test func eventsAreCheckedAndTrimmed() throws {
        let e = try OfficeEvent.parse(Data(#"{"source":"Amazon","kind":"sale","title":"Sold a mug","amount":12.5,"severity":"good","link":"https://example.com/o/1"}"#.utf8), now: now)
        #expect(e.source == "amazon" && e.kind == "sale" && e.amount == 12.5 && e.severity == .good && e.at == now && e.link != nil)
        let long = try OfficeEvent.parse(Data(#"{"source":"x","title":"\#(String(repeating: "a", count: 300))","link":"javascript:alert(1)","at":5}"#.utf8), now: now)
        #expect(long.title.count == 80 && long.link == nil && long.severity == .info && long.kind == "event" && long.at == now, "bad link dropped, far-off time ignored")
        #expect(throws: OfficeEvent.ParseError.missing("source")) { try OfficeEvent.parse(Data(#"{"title":"hi"}"#.utf8), now: now) }
        #expect(throws: OfficeEvent.ParseError.missing("title")) { try OfficeEvent.parse(Data(#"{"source":"n8n"}"#.utf8), now: now) }
        #expect(throws: OfficeEvent.ParseError.bad("severity")) { try OfficeEvent.parse(Data(#"{"source":"n8n","title":"t","severity":"panic"}"#.utf8), now: now) }
        #expect(throws: OfficeEvent.ParseError.bad("source")) { try OfficeEvent.parse(Data(#"{"source":"../etc","title":"t"}"#.utf8), now: now) }
        #expect(throws: OfficeEvent.ParseError.notJSON) { try OfficeEvent.parse(Data("nope".utf8), now: now) }
    }

    @Test func severityDecidesHowYouHearAboutIt() throws {
        let o = Office()
        func ev(_ s: OfficeEvent.Severity, _ src: String = "claude") -> OfficeEvent { OfficeEvent(source: src, kind: "k", title: "t", severity: s, at: now) }
        #expect(o.receive(ev(.info), now: now) == .animate(.workshop, ev(.info)))
        #expect(o.receive(ev(.good), now: now) == .sparkle(.workshop, ev(.good)))
        #expect(!o.lanternOn(.workshop, now: now))
        #expect(o.receive(ev(.warn), now: now) == .lantern(.workshop, ev(.warn)))
        #expect(o.lanternOn(.workshop, now: now) && !o.lanternOn(.workshop, now: now + Office.lanternSeconds + 1))
        #expect(o.receive(ev(.urgent), now: now) == .urgent(.workshop, ev(.urgent)))
        o.douse(.workshop)
        #expect(!o.lanternOn(.workshop, now: now))
        // Rooms that are switched off (or not built yet) ignore their events; unknown sources still get logged.
        #expect(o.receive(ev(.good, "amazon"), now: now) == nil)
        #expect(o.receive(ev(.info, "myscript"), now: now) == .animate(nil, ev(.info, "myscript")))
        #expect(o.log.count == 5)
    }

    @Test func theWorkshopFollowsClaude() {
        let o = Office()
        #expect(o.claudeState(session: "a", project: "Gremlets", state: .thinking, now: now) == nil)
        o.claudeState(session: "b", project: "PhotoToPart", state: .thinking, now: now)
        #expect(o.workersAtDesks == 2 && !o.lanternOn(.workshop, now: now))
        if case .lantern(.workshop, let e)? = o.claudeState(session: "b", project: "PhotoToPart", state: .waiting, now: now) { #expect(e.title.contains("needs you")) } else { Issue.record("expected the lantern") }
        #expect(o.lanternOn(.workshop, now: now) && o.workersAtDesks == 1)
        #expect(o.claudeState(session: "b", project: "PhotoToPart", state: .waiting, now: now + 1) == nil, "no repeats")
        if case .sparkle(.workshop, _)? = o.claudeState(session: "a", project: "Gremlets", state: .done, now: now + 5) {} else { Issue.record("expected a sparkle") }
        #expect(o.flagUp(now: now + 60) && !o.flagUp(now: now + Office.flagSeconds + 10))
        o.claudeState(session: "b", project: "PhotoToPart", state: nil, now: now + 6)
        #expect(o.workersAtDesks == 0)
        o.rooms = []
        #expect(o.claudeState(session: "c", project: "X", state: .done, now: now) == nil)
    }

    @Test func theLogKeepsAWeekAndMessageTextADay() {
        let o = Office()
        o.rooms = Set(OfficeRoom.allCases)
        o.receive(OfficeEvent(source: "n8n", kind: "run", title: "old", at: now - 8 * 86_400), now: now - 8 * 86_400)
        o.receive(OfficeEvent(source: "discord", kind: "mention", title: "Sam", detail: "hey are you around", at: now - 2 * 86_400), now: now - 2 * 86_400)
        o.receive(OfficeEvent(source: "discord", kind: "mention", title: "Ana", detail: "lunch?", at: now - 60), now: now - 60)
        o.prune(now: now)
        #expect(o.log.map(\.title) == ["Sam", "Ana"])
        #expect(o.log[0].detail == nil && o.log[1].detail == "lunch?")
        let back = Office()
        back.loadLog(o.encodedLog(), now: now)
        #expect(back.log == o.log)
        #expect(Office.demoEvent(7, now: now).title == Office.demoEvent(2, now: now).title)
    }
}
