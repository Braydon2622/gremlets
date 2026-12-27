import Testing
@testable import GremletsCore

/// The Gremlets' jobs when no AI is working: tending comes first, tools land on the plant, and errands are left alone.
@Suite struct JobPolishTests {
    let scr = Rect(x: 0, y: 0, w: 1440, h: 860)

    func world(_ seed: UInt64, at xs: [Double] = [420, 560, 760, 900]) -> (World, [Creature]) {
        let w = World(seed: seed)
        w.dayFollowsClaude = true; w.villageOn = false; w.railsOn = false; w.edgeVines = false
        w.mossMinutes = 90
        w.setEnvironment(screens: [scr], windowsFrontToBack: [WindowInfo(id: 1, frame: Rect(x: 300, y: 0, w: 700, h: 420))])
        w.loadGrove(Grove())
        let cs = xs.map { w.spawn(testSpecies(scale: 20), at: Vec2($0, 440)) }
        for _ in 0..<60 { w.step(1.0 / 60) }
        return (w, cs)
    }

    @Test func aQuietDayIsForTheGarden() {
        var garden = 0, standing = 0
        for seed in 1...4 as ClosedRange<UInt64> {
            let (w, cs) = world(seed)
            for i in 0..<(30 * 600) {
                w.step(1.0 / 30)
                guard i > 30 * 130, w.claudeResting else { continue }
                for c in cs {
                    if c.mossTask != nil || c.job != nil || c.tendX != nil { garden += 1 } else if c.activity == .idle { standing += 1 }
                }
            }
        }
        #expect(garden > standing, "garden \(garden) standing \(standing)")
    }

    @Test func theToolIsOverThePlant() {
        for (seed, from) in [(5, 500.0), (6, 800.0)] as [(UInt64, Double)] {
            let (w, cs) = world(seed, at: [from])
            let c = cs[0], target = 650.0
            for kind in [MossTask.Kind.water(window: 1, offset: 350), .trim(window: 1, offset: 350), .plant(window: 1, offset: 350)] {
                c.pos.x = from
                w.startMossTask(c, kind, walkTo: target)
                var pose: String?
                for _ in 0..<(60 * 12) where pose == nil { w.step(1.0 / 60); pose = c.workingPose }
                #expect(pose == ["water": "water", "trim": "snip", "plant": "dig"][String("\(kind)".prefix { $0 != "(" })])
                #expect(abs(c.pos.x + c.facing * c.reach - target) < 8, "\(kind) from \(from): at \(c.pos.x) facing \(c.facing)")
                for _ in 0..<(60 * 5) where c.mossTask != nil { w.step(1.0 / 60) }
                #expect(c.mossTask == nil && c.carrying == nil, "done, hands empty")
            }
        }
    }

    @Test func aClapDoesNotTurnUpAgainLater() {
        let (w, cs) = world(7, at: [500])
        let c = cs[0]
        c.idleVariant = "clap"; c.set(.idle, duration: 1)
        #expect(c.animationName == "clap")
        c.set(.walk, duration: 1); c.set(.idle, duration: 0.3)
        #expect(c.animationName == "idle")
        c.idleVariant = "sit"; c.set(.idle, duration: 1); c.set(.idle, duration: 0.3)
        #expect(c.animationName == "idle")
        _ = w
    }

    @Test func bloomingUnderTheCanGetsACheerAndAClap() {
        let (w, cs) = world(8, at: [500, 740])
        let c = cs[0], friend = cs[1]
        w.sprouts = [MossSprout(id: 1, kind: .daisy, windowID: 1, offset: 260, growth: 0.9)]
        for (g, x) in [(c, 525.0), (friend, 740)] { g.pos = Vec2(x, 420); g.groundOwner = 1; g.clearAll(); g.set(.idle, duration: 9) }
        w.startMossTask(c, .sprout(1), walkTo: 525)
        let top = w.surfaces.first { $0.ownerID == 1 && $0.kind == .windowTop }!
        for _ in 0..<2 { var t = c.mossTask!; w.sproutDecide(c, &t, id: 1, on: top) }   // gets to work, then it's done
        #expect(c.animationName == "cheer")
        #expect(friend.animationName == "clap" && friend.facing == -1)
    }

    @Test func nobodyIsCalledAwayFromAnErrandToPlay() {
        let (w, cs) = world(9, at: [500, 600])
        w.startMossTask(cs[1], .water(window: 1, offset: 600), walkTo: 900)
        for _ in 0..<40 { w.startDance(cs[0]) ; #expect(cs[1].activity != .dance) }
    }

    @Test func neverTwoOnTheSameMowing() {
        for seed in 20...23 as ClosedRange<UInt64> {
            let (w, cs) = world(seed)
            w.pace = .busy
            for _ in 0..<(30 * 300) {
                w.step(1.0 / 30)
                let mowing = cs.compactMap { c -> Int? in if case .mow(let id, _)? = c.mossTask?.kind { return id }; return nil }
                #expect(Set(mowing).count == mowing.count)
                #expect(cs.allSatisfy { !$0.mowing || $0.mossTask != nil })
            }
        }
    }
}

private extension Creature {
    func clearAll() { mossTask = nil; groveTask = nil; carrying = nil; play = nil; expedition = nil; climb = nil; job = nil }
}
