import Foundation
import Testing
@testable import GremletsCore

@Suite struct UpcomingTests {
    private func world() -> World {
        let w = World(seed: 3)
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [])
        w.loadGrove(Grove())
        w.loadBonsai(BonsaiBook())
        return w
    }

    /// The count is the real one: after that many tasks it has grown, and not a task before.
    @Test func whatGrowsNextIsTrue() throws {
        let w = world()
        for _ in 0..<12 {
            let line = try #require(w.comingUp().first), n = try #require(line.split(separator: " ").compactMap { Int($0) }.first)
            #expect(line.hasSuffix(n == 1 ? "1 more task to grow" : "\(n) more tasks to grow"), "\(line)")
            for k in 1...n { #expect(w.feedGrove().isEmpty == (k < n), "\(line), after \(k)") }
        }
    }

    @Test func aFinishedGardenPointsAtTheHouseInstead() {
        let w = world()
        for _ in 0..<60 { w.feedGrove() }
        #expect(w.comingUp().first == "The house: 5 more AI sessions until it gets a balcony")
        w.homeCare = 12
        #expect(w.comingUp().first == "The house: 1 more AI session until it gets a balcony")
        w.homeCare = 15
        #expect(w.houseStage == 1 && w.comingUp().first?.hasSuffix("a loft") == true)
        w.homeCare = 240
        #expect(w.houseStage == 4 && w.comingUp().isEmpty)
    }

    @Test func theDaysFlowerIsToldOnce() {
        let w = world()
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [WindowInfo(id: 1, frame: Rect(x: 300, y: 100, w: 700, h: 400))])
        w.mossMinutes = 200; w.wallClock = 1e9
        for _ in 0..<30 { w.step(1.0 / 60) }
        #expect(w.sproutNow(.dayFlower, ripe: false))
        #expect(w.dayFlowerLine.contains("opens in about"), "\(w.dayFlowerLine)")
        #expect(w.sproutNow(.dayFlower))
        #expect(w.dayFlowerLine.hasSuffix("open in the moss now"))
        #expect(!w.comingUp(limit: 9).contains { $0.contains("today's flower") })
    }

    @Test func aTreeKnowsWhoLooksAfterIt() throws {
        let w = world()
        func sp(_ id: String) -> SpeciesInfo { SpeciesInfo(id: id, name: id, element: "", frameWidth: 4, frameHeight: 4, scale: 10, animations: ["idle": .init(frames: [0], durations: [1])], masks: [Array(repeating: true, count: 16)]) }
        let a = w.spawn(sp("loglet"), at: .zero), b = w.spawn(sp("kindlet"), at: .zero)
        #expect(w.carer(of: "Big") == nil)
        for day in 0..<3 { w.wallClock = Double(day) * 86_400 + 1e9; w.lookedAfter("Big", by: a); w.lookedAfter("Big", by: a) }
        for _ in 0..<9 { w.lookedAfter("Big", by: b) }
        w.lookedAfter("My|Big", by: b); w.lookedAfter("My|Big", by: b)
        #expect(w.carer(of: "Big")?.species == "loglet" && w.carer(of: "Big")?.days == 3)
        #expect(w.carer(of: "My|Big")?.species == "kindlet")
        let saved = try JSONDecoder().decode([String: TreeCare].self, from: JSONEncoder().encode(w.treeCare))
        let again = world(); again.loadTreeCare(saved)
        #expect(again.carer(of: "Big")?.days == 3)
        again.loadTreeCare(["loglet|Big": TreeCare(times: 1, days: 9, lastDay: 0), "junk": TreeCare(times: 3, days: 1, lastDay: 0)])
        #expect(again.treeCare.isEmpty)
    }
}
