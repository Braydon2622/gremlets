import Testing
import Foundation
@testable import GremletsCore

struct ClaudeStatsTests {
    /// Noon today, as Unix seconds.
    var noon: Double { Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!.timeIntervalSince1970 }

    @Test func countsWorkTasksSessionsAndNeeds() {
        let b = StatsBook()
        b.state(session: "a", project: "Hearth", state: .thinking, at: noon)
        b.state(session: "a", project: "Hearth", state: .waiting, at: noon + 600)      // 10 min of work
        b.state(session: "a", project: "Hearth", state: .thinking, at: noon + 700)
        b.state(session: "a", project: "Hearth", state: .done, at: noon + 1000)        // 5 more
        b.state(session: "b", project: "Reef", state: .thinking, at: noon + 100)
        b.state(session: "b", project: "Reef", state: .done, at: noon + 220)           // 2 min
        b.tool(edit: true, testPassed: false, at: noon)
        b.tool(edit: false, testPassed: true, at: noon)
        let s = b.summary(now: noon + 2000) { $0 }
        #expect(s.tasks == 2)
        #expect(s.sessions == 2)
        #expect(s.needs == 1)
        #expect(s.workMinutes == 17)
        #expect(s.edits == 1 && s.tests == 1)
        #expect(s.topProject == "Hearth" && s.topProjectMinutes == 15)
        #expect(s.projects == 2)
        #expect(s.hours[12] == 17)
        #expect(s.week.last == 2)
        #expect(s.streak == 1)
        #expect(s.lifeTasks == 2)
    }

    @Test func runningWorkCountsUpToNowWithoutBeingClosed() {
        let b = StatsBook()
        b.state(session: "a", project: "P", state: .thinking, at: noon)
        #expect(b.summary(now: noon + 300) { $0 }.workMinutes == 5)
        #expect(b.days[StatsBook.dayKey(noon)]?.workSeconds == 0)
    }

    @Test func aHangingSessionCountsAtMostTwoHours() {
        let b = StatsBook()
        b.state(session: "a", project: "P", state: .thinking, at: noon - 6 * 3600)
        b.state(session: "a", project: "P", state: .done, at: noon)
        #expect(b.summary(now: noon) { $0 }.workMinutes == 120)
    }

    @Test func streaksCountDaysInARow() {
        let cal = Calendar.current
        func key(_ back: Int) -> String { StatsBook.dayKey(cal.date(byAdding: .day, value: -back, to: Date(timeIntervalSince1970: noon))!.timeIntervalSince1970) }
        var days: [String: DayStats] = [:]
        for back in [1, 2, 3, 6, 7] { var d = DayStats(); d.tasks = back; days[key(back)] = d }
        let s = StatsBook(days: days).summary(now: noon) { $0 }
        #expect(s.streak == 3)          // yesterday back three days (today hasn't started)
        #expect(s.bestStreak == 3)
        #expect(s.activeDays == 5)
        #expect(s.bestDayTasks == 7)
        #expect(s.week.count == 7 && s.week[5] == 1 && s.week[6] == 0)
    }

    @Test func projectNamesGoThroughTheNamer() {
        let b = StatsBook()
        b.state(session: "a", project: "Secret", state: .thinking, at: noon)
        b.state(session: "a", project: "Secret", state: .done, at: noon + 600)
        #expect(b.summary(now: noon + 700) { _ in "Project 1" }.topProject == "Project 1")
    }

    @Test func statsRideInTheSnapshotAndItStaysSmall() throws {
        let b = StatsBook()
        b.state(session: "a", project: "A long project name here", state: .thinking, at: noon)
        var snap = WidgetSnapshot(at: noon, gremlets: (0..<4).map { .init(species: "kindlet\($0)", name: "Kindlet the Brave", doing: .working) },
                                  sessions: (0..<6).map { .init(project: "Project number \($0)", state: .thinking, id: "s\($0)", since: noon) },
                                  doneToday: 12)
        snap.stats = b.summary(now: noon + 3600) { $0 }
        snap.weather = "rain"; snap.tempC = 4.5; snap.pushReady = true
        let p = WidgetPairing.new()
        let sealed = try p.seal(snap)
        #expect(sealed.utf8.count < 4000)   // ntfy's message limit is 4 KB
        #expect(WidgetSnapshot.decode(try snap.encoded())?.stats == snap.stats)
    }
}
