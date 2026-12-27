import Foundation
import Testing
@testable import GremletsCore

/// The show on the text box: strolling, the meadow, the finish; and what they say when clicked.
@Suite struct PerformanceTests {
    let scr = Rect(x: 0, y: 0, w: 1440, h: 860)
    let chat = WindowInfo(id: 5, frame: Rect(x: 100, y: 40, w: 1000, h: 700))

    func world(_ seed: UInt64, gremlets: Int = 1) -> (World, [Creature]) {
        let w = World(seed: seed)
        w.gardenInMoss = true
        w.setEnvironment(screens: [scr], windowsFrontToBack: [chat])
        let cs = (0..<gremlets).map { w.spawn(testSpecies(scale: 10), at: Vec2(300 + Double($0) * 90, 10)) }
        settle(w, 1)
        w.textBoxes = [5: TextBox(minX: 300, maxX: 800, up: 90)]
        for c in cs { w.startJob(windowID: 5, craft: .garden, prefer: c.id) }
        settle(w, 25)
        return (w, cs)
    }

    @Test func strollsAlongTheBoxButItsPlanterStaysPut() {
        for seed in 1...6 {
            let (w, cs) = world(UInt64(seed)); let c = cs[0], j = c.job!
            #expect(w.isOnTextBox(c))
            let spot = j.spot!.x
            var lo = c.pos.x, hi = c.pos.x
            for _ in 0..<(60 * 90) {
                w.step(1.0 / 60); lo = min(lo, c.pos.x); hi = max(hi, c.pos.x)
                #expect(w.isOnTextBox(c) && c.pos.x > 400 && c.pos.x < 900)
                #expect(abs(j.spot!.x - spot) < 1, "the planter went along")
            }
            #expect(hi - lo > 80, "seed \(seed) never went anywhere")
        }
    }

    @Test func twoOnABoxNeverStandInEachOther() {
        for seed in 1...5 {
            let (w, cs) = world(UInt64(seed), gremlets: 2)
            #expect(cs.allSatisfy { w.isOnTextBox($0) })
            for _ in 0..<(60 * 90) { w.step(1.0 / 60); #expect(abs(cs[0].pos.x - cs[1].pos.x) > 75, "seed \(seed)") }
        }
    }

    @Test func theMeadowGrowsBloomsAndGoesAway() {
        let (w, cs) = world(4); let c = cs[0]
        for _ in 0..<12 { w.claudeTool(workerID: c.id, .build, name: "Edit"); settle(w, 5) }
        let growing = w.meadowPlaces(5)
        #expect(growing.count >= 3 && growing.allSatisfy { $0.sprig.stage < 4 }, "flowers wait for the finish")
        #expect(growing.allSatisfy { $0.at.x > 400 && $0.at.x < 900 && $0.at.y == 130 })
        w.finishJob(c.id)
        settle(w, 8)
        #expect(w.meadowPlaces(5).allSatisfy { $0.sprig.stage == 4 })
        w.endJob(c.id); settle(w, 100)
        #expect(w.meadows[5] == nil)
    }

    @Test func cheersBowsAndClapsFromItsSpotWhenDone() {
        for seed in 1...8 {
            let (w, cs) = world(UInt64(seed)); let c = cs[0]
            settle(w, Double(seed) * 3)
            w.finishJob(c.id)
            var seen: [String] = [], from: Double?
            for _ in 0..<(60 * 12) {
                w.step(1.0 / 60)
                if seen.last != c.idleVariant, c.activity == .idle { seen.append(c.idleVariant); if c.idleVariant == "cheer", from == nil { from = c.pos.x } }
            }
            let show = seen.filter { ["cheer", "bow", "clap"].contains($0) }
            #expect(Array(show.prefix(3)) == ["cheer", "bow", "clap"], "seed \(seed): \(seen)")
            #expect((from ?? 0) > 840, "seed \(seed) cheered at \(from ?? 0)")
        }
    }

    @Test func aBusyOneIsLeftToItsWork() {
        let (w, cs) = world(3)
        let other = w.spawn(testSpecies(scale: 10), at: Vec2(200, 10)); settle(w, 2)
        w.cursor = cs[0].pos
        #expect(w.say() == other.id)
    }
}

@Suite struct VoiceTests {
    @Test func everyKindHasItsOwnLines() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Species")
        let ids = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("species.json").path) }.map(\.lastPathComponent)
        #expect(ids.count >= 59)
        for id in ids { #expect((Voice.own[id]?.count ?? 0) >= 4, "\(id) has nothing to say") }
        let all = Voice.own.values.flatMap { $0 }
        #expect(Set(all).count == all.count, "two of them say the same thing")
        for l in all { #expect(l.count <= 70 && !l.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "\(l)") }
    }

    @Test func neverTheSameLineTwiceRunning() {
        var v = Voice()
        for m in [Voice.Moment.idle(hour: 9, days: 3), .woken, .pestered(4), .working(.build, ai: "Claude"), .working(nil, ai: "Codex"), .failed, .done, .needsYou(ai: "Claude")] {
            var last = ""
            for _ in 0..<40 { let l = v.line("kindlet", m); #expect(l != last && !l.isEmpty); last = l }
        }
    }

    @Test func clickingAgainAndAgainAddsUp() {
        var v = Voice()
        #expect(v.click(1, now: 10) == 1 && v.click(1, now: 11) == 2 && v.click(2, now: 11) == 1 && v.click(1, now: 12) == 3)
        #expect(v.click(1, now: 30) == 1)
    }
}
