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

    @Test func theFarmRunsLapsAndCountsTrades() {
        let o = Office()
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        o.receive(OfficeEvent(source: "farm", kind: "trade", title: "Lucid 0001", amount: -120.5, at: now), now: now)
        o.receive(OfficeEvent(source: "lucid", kind: "trade", title: "Lucid 0001", amount: 200, severity: .good, at: now), now: now)
        o.receive(OfficeEvent(source: "farm", kind: "test", title: "Test lap", amount: 50, at: now), now: now)
        #expect(o.nextLap() == -120.5 && o.nextLap() == 200 && o.nextLap() == 50 && o.nextLap() == nil)
        let r = o.report(now: now, calendar: cal)
        #expect(r.farmTrades == 2 && r.farmPnl == 79.5, "test laps aren't counted")
        o.receive(OfficeEvent(source: "farm", kind: "health", title: "Farm check", severity: .warn, at: now), now: now)
        #expect(!o.farmHealthy)
        o.receive(OfficeEvent(source: "farm", kind: "health", title: "Farm check", severity: .good, at: now), now: now)
        #expect(o.farmHealthy)
    }

    @Test func fireworksOncePerMilestonePerDay() {
        let o = Office()
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        o.receive(OfficeEvent(source: "amazon", kind: "sale", title: "Mug", amount: 14, at: now), now: now)
        #expect(o.milestones(now: now, calendar: cal).isEmpty)
        o.receive(OfficeEvent(source: "amazon", kind: "sale", title: "Mug", amount: 12, at: now + 60), now: now + 60)
        #expect(o.milestones(now: now + 60, calendar: cal).count == 1, "$26 today")
        o.receive(OfficeEvent(source: "amazon", kind: "sale", title: "Mug", amount: 12, at: now + 120), now: now + 120)
        #expect(o.milestones(now: now + 120, calendar: cal).isEmpty, "once a day")
        o.receive(OfficeEvent(source: "farm", kind: "trade", title: "Lucid", amount: 40, at: now + 180), now: now + 180)
        #expect(o.milestones(now: now + 180, calendar: cal).count == 1, "a green farm day is its own milestone")
        // After a restart (the log reloaded), today's milestones don't go off again.
        let again = Office()
        again.loadLog(o.encodedLog(), now: now + 240)
        #expect(again.milestones(now: now + 240).isEmpty)
    }

    @Test func theStandupIsYesterdayInOneLine() {
        let o = Office()
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        #expect(o.standup(now: day + 9 * 3600, calendar: cal) == nil, "nothing yesterday, no card")
        o.receive(OfficeEvent(source: "amazon", kind: "sale", title: "Mug", amount: 12.5, at: day - 3600), now: day - 3600)
        o.receive(OfficeEvent(source: "farm", kind: "trade", title: "Lucid", amount: -54, at: day - 7200), now: day - 7200)
        o.receive(OfficeEvent(source: "claude", kind: "done", title: "Gremlets: Claude is done", at: day - 600), now: day - 600)
        o.receive(OfficeEvent(source: "amazon", kind: "sale", title: "Today's mug", amount: 99, at: day + 3600), now: day + 3600)
        let text = o.standup(now: day + 9 * 3600, calendar: cal) ?? ""
        #expect(text.contains("1 Claude task") && text.contains("1 sale +$12.50") && text.contains("farm -$54.00"))
        #expect(!text.contains("99"), "today's sale isn't yesterday's")
    }

    @Test func aRedDayBringsRain() {
        let o = Office()
        let t = Date().timeIntervalSince1970
        #expect(!o.badDay(now: t))
        // A first look (no bots known yet) starts the day where they are: no rain from nothing.
        o.receive(OfficeEvent(source: "crypto", kind: "position", title: "BTC", amount: -54, at: t), now: t)
        #expect(!o.badDay(now: t))
        o.receive(OfficeEvent(source: "crypto", kind: "position", title: "BTC", amount: -60, at: t + 1), now: t + 1)
        #expect(!o.badDay(now: t + 1), "a small slip is weather, not rain")
        o.receive(OfficeEvent(source: "crypto", kind: "position", title: "BTC", amount: -70, at: t + 2), now: t + 2)
        #expect(o.badDay(now: t + 2), "slipped more than $15 since the day began")
        let farm = Office()
        farm.receive(OfficeEvent(source: "farm", kind: "trade", title: "Lucid", amount: -54, at: t), now: t)
        #expect(farm.badDay(now: t))
    }

    @Test func lettersKeepTheirDiscordLink() {
        let o = Office()
        o.receive(OfficeEvent(source: "discord", kind: "mention", title: "Sam in #general", detail: "hi", link: "https://discord.com/channels/1/2/3", at: now), now: now)
        #expect(o.letters.last?.link == "https://discord.com/channels/1/2/3")
    }

    @Test func roomsOpenWhenTheyFirstHaveSomethingToShow() {
        let o = Office()
        #expect(o.liveRooms == [.workshop], "a fresh office: only the Workshop (Claude) is open")
        o.receive(OfficeEvent(source: "texts", kind: "mention", title: "Text from Sam", at: now), now: now)
        #expect(o.liveRooms.contains(.postOffice) && o.letters.last?.from == "Text from Sam")
        o.rooms.remove(.postOffice)
        #expect(!o.liveRooms.contains(.postOffice), "switched off still wins")
        let again = Office()
        again.loadLog(o.encodedLog(), now: now)
        #expect(again.everSeen.contains(.postOffice), "remembered from the log")
    }
}
