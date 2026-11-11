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
        o.rooms = [.workshop]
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
        #expect(Office.demoEvent(2 + Office.demoCount, now: now).title == Office.demoEvent(2, now: now).title)
    }

    @Test func eachRoomKeepsItsOwnPicture() throws {
        let o = Office()
        func ev(_ src: String, _ kind: String, _ title: String, amount: Double? = nil, detail: String? = nil, sev: OfficeEvent.Severity = .info) -> OfficeEvent {
            OfficeEvent(source: src, kind: kind, title: title, detail: detail, amount: amount, severity: sev, at: now)
        }
        // The Railroad: a car rolls in for a sale, out for a return; a listing problem sets the signal red until the next sale.
        o.receive(ev("amazon", "sale", "Mug", amount: 12), now: now)
        o.receive(ev("amazon", "return", "Mug", amount: 12), now: now)
        o.receive(ev("amazon", "problem", "Listing suppressed", sev: .warn), now: now)
        #expect(o.nextTrain() == 1 && o.nextTrain() == -1 && o.nextTrain() == nil)
        #expect(o.signalOn(now: now) && !o.signalOn(now: now + 3 * 3600))
        o.receive(ev("amazon", "sale", "Pin", amount: 5), now: now)
        #expect(!o.signalOn(now: now))
        // The Aquarium: one fish per bot, sized and coloured, sleepy when paused, murky on an error, gone when closed.
        o.receive(ev("crypto", "position", "Trend bot", amount: 4.2, detail: "size 1.5"), now: now)
        o.receive(ev("crypto", "position", "Grid bot", amount: -20), now: now)
        o.receive(ev("crypto", "paused", "Grid bot"), now: now)
        o.receive(ev("crypto", "error", "Trend bot", sev: .warn), now: now)
        #expect(o.fish["Trend bot"]?.size == 1.5 && o.fish["Trend bot"]?.error == true)
        #expect(o.fish["Grid bot"]?.paused == true && o.fish["Grid bot"]?.pnl == -20 && o.fish["Grid bot"]?.size == 2.5)
        o.receive(ev("crypto", "closed", "Grid bot"), now: now)
        #expect(o.fish.count == 1)
        // The Post Office: letters (sender and the first line only), read by looking.
        o.receive(ev("discord", "mention", "Sam in #general", detail: "first line\nsecond line"), now: now)
        #expect(o.unreadLetters == 1 && o.letters[0].line == "first line")
        o.readLetters()
        #expect(o.unreadLetters == 0)
        // The Factory: a crate per run, stamped or smoking.
        o.receive(ev("n8n", "run", "Sync", sev: .good), now: now)
        o.receive(ev("n8n", "run", "Import", sev: .urgent), now: now)
        #expect(o.nextCrate() == true && o.nextCrate() == false)
        let r = o.report(now: now)
        #expect(r.sales == 2 && r.returns == 1 && r.salesTotal == 5 && r.messages == 1 && r.runs == 2 && r.runsFailed == 1 && r.bots == 1)
        // A relaunch rebuilds the rooms from the saved week.
        let back = Office()
        back.loadLog(o.encodedLog(), now: now)
        #expect(back.fish.count == 1 && back.letters.count == 1 && back.nextTrain() == nil)
        // Letters go after a day with the rest of the message text.
        o.prune(now: now + Office.textSeconds + 1)
        #expect(o.letters.isEmpty)
    }
}
