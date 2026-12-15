import Foundation
import Testing
@testable import GremletsCore

/// Bees and the hive, seasons on the porch, the firefly jar and the seed swap (Seasons.swift).
@Suite struct SeasonsTests {
    let scr = Rect(x: 0, y: 0, w: 1440, h: 860)
    func world(seed: UInt64, hour: Int = 11) -> World {
        let w = World(seed: seed)
        w.maxHobbies = 0
        w.topCornerPerches = true
        w.setEnvironment(screens: [scr], windowsFrontToBack: [WindowInfo(id: 1, frame: Rect(x: 0, y: 0, w: 600, h: 520))])
        let tz = Double(TimeZone.current.secondsFromGMT())
        w.wallClock = 1_728_000_000.0 - 1_728_000_000.0.truncatingRemainder(dividingBy: 86_400) + Double(hour) * 3600 - tz
        w.liveWeather = LocalWeather(sky: .clear)
        return w
    }
    func steps(_ w: World, _ seconds: Double) { for _ in 0..<Int(seconds * 60) { w.step(1.0 / 60) } }
    func ready(_ w: World, _ c: Creature) {
        for _ in 0..<(60 * 60) where !(c.isGrounded && c.groundOwner == 1 && c.mossTask == nil && c.job == nil) { w.step(1.0 / 60) }
    }

    @Test func theHiveComesWithTheHouseAndItsBeesSpeedThePatch() {
        let plain = world(seed: 801), hived = world(seed: 801)
        hived.homeCare = 60
        #expect(!plain.hasHive && hived.hasHive && hived.beesOut && hived.hiveSpot != nil)
        for w in [plain, hived] { w.nextPatchAt = .infinity; w.patchSaved = "carrot:0.1:1,-,-" }
        steps(plain, 60); steps(hived, 60)
        let a = plain.vegPatch[0].growth - 0.1, b = hived.vegPatch[0].growth - 0.1
        #expect(b > a * 1.25, "the bees help it along")
        hived.liveWeather = LocalWeather(sky: .rain)
        #expect(!hived.beesOut, "in out of the rain")
    }

    @Test func beesGoOutNowAndThenToAFlowerForPollen() throws {
        let w = world(seed: 806)
        w.homeCare = 60
        w.nextPatchAt = .infinity
        #expect(w.sproutNow(.daisy, ripe: false))
        let id = try #require(w.sprouts.last?.id)
        w.sprouts[w.sprouts.count - 1].growth = 0.3
        // Not out all day: a trip now and then.
        var outFrames = 0, frames = 0, sawPollen = false, before = 0.0
        for _ in 0..<(60 * 600) {
            if let t = w.beeTrip, !sawPollen, t.sproutID == id { before = w.sprouts.first { $0.id == id }?.growth ?? 0 }
            w.step(1.0 / 60)
            frames += 1
            if w.beeTrip != nil { outFrames += 1 }
            if !sawPollen, w.drainHomeEvents().contains(where: { if case .pollinated = $0 { return true }; return false }) {
                sawPollen = true
                let after = w.sprouts.first { $0.id == id }?.growth ?? 0
                #expect(after - before >= 0.1, "the visit helps the flower grow")
            }
        }
        #expect(sawPollen, "a bee visited the daisy")
        let share = Double(outFrames) / Double(frames)
        #expect(share > 0.03 && share < 0.35, "out now and then, not all day (\(share))")
    }

    @Test func autumnLeavesPileUpAndSomeoneSweepsThemOff() throws {
        let w = world(seed: 802)
        w.month = 10
        w.nextPatchAt = .infinity
        steps(w, 60)
        #expect(w.porchLeaves > 0.03 && w.roofSnow == 0)
        w.porchLeaves = 0.9
        #expect(w.leafLevel == 3)
        let c = w.spawn(testSpecies(scale: 10), at: Vec2(300, 522))
        ready(w, c)
        #expect(w.ideas(for: c).contains(.sweep))
        #expect(w.ask(c, .sweep))
        var swept = false
        for _ in 0..<(60 * 40) where !swept { w.step(1.0 / 60); swept = w.drainHomeEvents().contains { if case .swept(_, _, false) = $0 { return true }; return false } }
        #expect(swept && w.porchLeaves < 0.05)
    }

    @Test func winterSnowSettlesAndMeltsInSpring() {
        let w = world(seed: 803)
        w.month = 1
        w.liveWeather = LocalWeather(sky: .snow)
        steps(w, 120)
        #expect(w.roofSnow > 0.2)
        let c = w.spawn(testSpecies(scale: 10), at: Vec2(300, 522))
        ready(w, c)
        w.roofSnow = 0.9
        #expect(!w.ideas(for: c).contains(.sweep), "not while it's still snowing")
        w.month = 4
        w.liveWeather = LocalWeather(sky: .clear)
        w.nextSweepAt = .infinity
        let before = w.roofSnow
        steps(w, 60)
        #expect(w.roofSnow < before, "melting")
    }

    @Test func firefliesGoInTheJarAtNightAndAreLetGoAtDawn() throws {
        let w = world(seed: 804, hour: 22)
        w.isNight = true
        steps(w, 0.5)
        let j = try #require(w.jarSpot)
        for _ in 0..<7 { _ = w.jarFirefly(from: j) }
        #expect(w.fireflyJar == World.jarMax)
        w.isNight = false
        let tz = Double(TimeZone.current.secondsFromGMT())
        w.wallClock = 1_728_000_000.0 - 1_728_000_000.0.truncatingRemainder(dividingBy: 86_400) + 6 * 3600 - tz
        _ = w.drainHomeEvents()
        steps(w, 0.2)
        #expect(w.fireflyJar == 0)
        #expect(w.drainHomeEvents().contains { if case .jarReleased(_, 5) = $0 { return true }; return false })
        #expect(!w.jarFirefly(from: j), "only at night")
    }

    @Test func seedsFromAFriendJoinThePatch() {
        let w = world(seed: 805)
        #expect(w.seedTin == PatchPlot.Crop.home)
        #expect(World.friendCrop(for: "abc") == World.friendCrop(for: "abc"))
        #expect(PatchPlot.Crop.friends.contains(World.friendCrop(for: "someone")))
        let crop = World.friendCrop(for: "friend-1")
        #expect(w.receiveSeeds(crop, by: nil))
        #expect(!w.receiveSeeds(crop, by: nil), "already have those")
        #expect(w.seedTin.contains(crop) && w.newFriendCrop != crop)
        let again = world(seed: 806)
        again.seedTinSaved = w.seedTinSaved
        #expect(again.seedTin == w.seedTin)
        again.patchSaved = "pumpkin:1:0,-,-"
        #expect(again.vegPatch[0].ripe && again.vegPatch[0].crop == .pumpkin)
        // Sowing picks from the tin.
        again.seedTinSaved = "strawberry,pumpkin,tomato"
        var seen = Set<PatchPlot.Crop>()
        for _ in 0..<20 { again.patchSaved = "-,-,-"; again.sowPatchNow(ripe: false); for p in again.vegPatch { if let c = p.crop { seen.insert(c) } } }
        #expect(!seen.isDisjoint(with: PatchPlot.Crop.friends))
    }

    @Test func clearNightsForStargazingAndRainyDaysIndoors() throws {
        let w = world(seed: 807, hour: 23)
        w.isNight = true
        let porch = try #require(w.nestPorch)
        let c = w.spawn(testSpecies(scale: 10), at: Vec2(porch.minX + 40, porch.y + 2))
        for _ in 0..<(60 * 30) where !(c.isGrounded && c.groundOwner == porch.ownerID && c.mossTask == nil) { w.step(1.0 / 60) }
        var names: [String] = []
        w.skyChoices(for: c) { n, _, _ in names.append(n) }
        #expect(names.contains("stargaze") && w.stargazing)
        w.liveWeather = LocalWeather(sky: .rain)
        #expect(!w.stargazing)
        let d = w.spawn(testSpecies(scale: 10), at: Vec2(300, 522))
        for _ in 0..<(60 * 30) where !(d.isGrounded && d.groundOwner == 1 && d.mossTask == nil) { w.step(1.0 / 60) }
        names = []
        w.skyChoices(for: d) { n, _, _ in names.append(n) }
        #expect(names.contains("shelter"), "in out of the rain")
    }
}
