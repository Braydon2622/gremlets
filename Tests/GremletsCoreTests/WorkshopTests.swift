import Foundation
import Testing
@testable import GremletsCore

@Suite struct WorkshopTests {
    /// Runs `seconds` of steady work in an app, one sample a second.
    @discardableResult
    func work(_ w: inout Workshop, app: String?, seconds: Int, from t: Double = 0, day: String = "2026-12-15", idle: Double = 1, keys: Int = 3) -> [WorkshopEvent] {
        var all: [WorkshopEvent] = []
        for i in 0..<seconds { all += w.feed(WorkSample(day: day, now: t + Double(i), dt: 1, bundleID: app, idle: idle, keys: keys, clicks: 1)) }
        return all
    }

    @Test func everyKindOfWorkGoesIntoTheOneDream() {
        var w = Workshop()
        let ev = work(&w, app: "com.apple.iWork.Pages", seconds: 3 * 60)
        #expect(ev.first == .began(.writing))
        #expect(w.progress.stepsDone == 0)
        // Switching to drawing carries on the same dream.
        let ev2 = work(&w, app: "com.adobe.Photoshop", seconds: 3 * 60, from: 200)
        #expect(ev2.contains(.began(.drawing)))
        #expect(ev2.contains(.step(dream: "A little bridge", step: "the plans", number: 1)))
        let p = w.progress
        #expect(p.dream == "A little bridge" && p.stepsDone == 1 && p.step == "gathering materials")
        #expect(w.today.seconds["writing"]! > 150 && w.today.seconds["drawing"]! > 150)
    }

    @Test func appsThatArentYoursAreNotCounted() {
        var w = Workshop()
        #expect(work(&w, app: "com.apple.Safari", seconds: 600).isEmpty)
        #expect(work(&w, app: nil, seconds: 60).isEmpty)
        #expect(w.today.total == 0 && w.today.keys == 0 && w.today.clicks == 0)
        // You decide: Safari is where you study; Notes never counts.
        w.set(app: "com.apple.Safari", to: .studying)
        w.set(app: "com.apple.Notes", to: nil)
        #expect(work(&w, app: "com.apple.Safari", seconds: 30).first == .began(.studying))
        #expect(w.calling(for: "com.apple.Notes") == nil)
        w.off = true
        let before = w.today.total
        work(&w, app: "com.apple.Safari", seconds: 60)
        #expect(w.today.total == before)
    }

    @Test func sittingIdleInTheAppDoesNotCount() {
        var w = Workshop()
        work(&w, app: "com.microsoft.VSCode", seconds: 60)
        let t = w.today.total
        work(&w, app: "com.microsoft.VSCode", seconds: 300, from: 60, idle: 200)
        #expect(w.today.total == t)
        #expect(w.current == nil)   // and its Gremlet has put its tools down
        // Reading is allowed longer quiet spells than typing.
        var s = Workshop()
        work(&s, app: "com.apple.iBooksX", seconds: 120, idle: 100)
        #expect(s.today.total > 100)
    }

    @Test func nothingEverGoesDown() {
        var w = Workshop()
        work(&w, app: "com.apple.iWork.Pages", seconds: 20 * 60)
        let effort = w.effort, p = w.progress
        // A week away, then a different day.
        for d in 16...22 { _ = w.feed(WorkSample(day: "2026-12-\(d)", now: Double(d) * 86400, dt: 1, bundleID: nil, idle: 9999)) }
        #expect(w.effort == effort)
        #expect(w.progress == p)
        #expect(w.history.last?.day == "2026-12-15" && w.today.total == 0)
        #expect(w.daysWorked == 1)   // a count, not a streak: nothing was lost
        work(&w, app: "com.apple.iWork.Pages", seconds: 120, from: 2e6, day: "2026-12-23")
        #expect(w.daysWorked == 2)
    }

    @Test func aDreamFinishesAndTheNextBegins() {
        var w = Workshop()
        w.restEvery = 0
        let ev = work(&w, app: "com.adobe.Photoshop", seconds: Int(Workshop.dreamSeconds) + 60)
        #expect(ev.contains(.dreamFinished(title: "A little bridge")))
        #expect(w.finished == [FinishedDream(title: "A little bridge", day: "2026-12-15")])
        #expect(w.progress.dream == "A treehouse")
        #expect(ev.contains(.goalReached(minutes: 60)))
        #expect(ev.filter { if case .goalReached = $0 { return true }; return false }.count == 1)
    }

    @Test func restIsAskedForOnceAndABreakResetsIt() {
        var w = Workshop()
        let ev = work(&w, app: "com.apple.dt.Xcode", seconds: 52 * 60)
        #expect(ev.filter { if case .restSuggested = $0 { return true }; return false }.count == 1)
        w.startRest(now: 52 * 60)
        #expect(w.resting)
        let total = w.today.total
        #expect(work(&w, app: "com.apple.dt.Xcode", seconds: 299, from: 52 * 60).isEmpty)
        #expect(w.today.total == total)   // a rest is a rest
        #expect(work(&w, app: "com.apple.dt.Xcode", seconds: 2, from: 52 * 60 + 300).contains(.restOver))
        #expect(!w.resting && w.sinceRest < 5 && w.today.rests == 1)
        // Walking away for five minutes is a break too.
        var v = Workshop()
        work(&v, app: "com.apple.dt.Xcode", seconds: 30 * 60)
        _ = v.feed(WorkSample(day: "2026-12-15", now: 3000, dt: 1, bundleID: "com.apple.dt.Xcode", idle: 301))
        #expect(v.sinceRest == 0)
    }

    @Test func savesAndSaysWhatItKeeps() {
        var w = Workshop()
        work(&w, app: "com.apple.logic10", seconds: 120)
        let saved = try! JSONDecoder().decode(Workshop.self, from: JSONEncoder().encode(w))
        #expect(saved == w)
        #expect(w.ledger.contains { $0.contains("Never which keys") })
    }
}
