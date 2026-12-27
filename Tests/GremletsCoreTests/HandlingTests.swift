import Foundation
import Testing
@testable import GremletsCore

@Suite struct HandlingTests {
    private func one(seed: UInt64 = 5) -> (World, Creature) {
        let w = World(seed: seed)
        w.maxHobbies = 0
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [])
        let c = w.spawn(testSpecies(scale: 24), at: Vec2(700, 0))
        for _ in 0..<60 { w.step(1.0 / 60) }
        c.pos.x = 700; c.facing = 1; c.set(.idle, duration: 600)
        return (w, c)
    }
    /// Carries it along at `v` points a second for `n` frames.
    private func carry(_ w: World, _ c: Creature, from p: Vec2, _ v: Vec2, _ n: Int, t0: Double = 0, begin: Bool = true) -> (Vec2, Double) {
        var p = p, t = t0
        if begin { w.beginDrag(c, at: p, time: t) }
        for _ in 0..<n {
            t += 1.0 / 60; p += v * (1.0 / 60)
            w.drag(c, to: p, time: t); w.step(1.0 / 60)
        }
        return (p, t)
    }

    @Test func swingsBehindYourHandAndNeverLeavesIt() {
        let (w, c) = one()
        let hold = c.pos + Vec2(4, 60)
        let (p, t) = carry(w, c, from: hold, Vec2(800, 0), 20)
        #expect(c.tilt < -0.12, "feet trail to the left when carried right: \(c.tilt)")
        #expect(abs(c.tilt) < 0.3)
        #expect((c.pos - p - Vec2(-4, -60)).length < 1e-6)
        // Held still: back upright in about a third of a second.
        _ = carry(w, c, from: p, .zero, 30, t0: t, begin: false)
        #expect(abs(c.tilt) < 0.03, "\(c.tilt)")
    }

    @Test func anUnsteadyHandDoesntTurnIt() {
        let (w, c) = one()
        var p = c.pos + Vec2(0, 60)
        w.beginDrag(c, at: p, time: 0)
        for i in 0..<30 { p.x += i % 2 == 0 ? 2 : -2; w.drag(c, to: p, time: Double(i) / 60); #expect(c.facing == 1) }
        p.x -= 30; w.drag(c, to: p, time: 1)
        #expect(c.facing == -1)
    }

    @Test func aHardThrowSomersaultsOntoItsFeet() {
        for v in [Vec2(700, 700), Vec2(-1600, 900), Vec2(100, 1800), Vec2(2300, 200)] {
            let (w, c) = one()
            let (_, t) = carry(w, c, from: c.pos + Vec2(0, 60), v, 12)
            w.endDrag(c, time: t)
            #expect(c.isTumbling, "\(v)")
            #expect((c.tumble?.turn ?? 0) * v.x < 0, "rolls the way it's going")
            var most = 0.0, frames = 0
            while c.activity == .airborne, frames < 400 { w.step(1.0 / 60); frames += 1; most = max(most, abs(c.lean)) }
            #expect(most > 5)
            #expect(abs(c.lean) < 0.06, "down on its feet: \(c.lean) for \(v)")
        }
    }

    @Test func aGentleDropDoesntTumbleAndReduceMotionStaysUpright() {
        let (w, c) = one()
        let (_, t) = carry(w, c, from: c.pos + Vec2(0, 60), Vec2(200, 200), 12)
        w.endDrag(c, time: t)
        #expect(!c.isTumbling)
        let (g, d) = one()
        g.gentle = true
        let (_, u) = carry(g, d, from: d.pos + Vec2(0, 60), Vec2(1500, 900), 12)
        #expect(d.lean == 0)
        g.endDrag(d, time: u)
        for _ in 0..<60 { g.step(1.0 / 60); #expect(d.lean == 0) }
    }

    @Test func noticesThePointerButNotWhileYouType() {
        let (w, c) = one()
        w.cursor = c.pos + Vec2(0, 40)
        for _ in 0..<6 { w.step(1.0 / 60) }
        #expect(c.perkAge == nil, "just passing")
        for _ in 0..<6 { w.step(1.0 / 60) }
        #expect(c.perkAge != nil)
        let (q, d) = one()
        q.youAreTyping = true
        q.cursor = d.pos + Vec2(0, 40)
        for _ in 0..<60 { q.step(1.0 / 60); q.pet(d, distance: 10) }
        #expect(d.perkAge == nil && d.petAmount == 0)
    }

    @Test func pettingBuildsUp() {
        let (w, c) = one()
        w.cursor = c.pos + Vec2(10, 40)
        w.pet(c, distance: 100)
        for _ in 0..<20 { w.step(1.0 / 60) }
        #expect(c.tilt < -0.05 && c.animationName != "pet", "leans in towards the hand")
        w.pet(c, distance: 60)
        #expect(c.animationName == "pet")
        // Stop, and it wears off.
        for _ in 0..<150 { w.step(1.0 / 60) }
        #expect(c.petAmount == 0 && c.animationName != "pet")
        _ = w.drainEvents()
        w.pet(c, distance: 230)
        #expect(w.drainEvents().contains(.petted(c.id)))
    }

    @Test func aSleeperIsSoothedNotWoken() {
        let (w, c) = one()
        c.set(.sleep, duration: 600); c.energy = 0.2
        _ = w.drainEvents()
        for _ in 0..<60 { w.pet(c, distance: 10); w.step(1.0 / 60) }
        #expect(c.activity == .sleep)
        #expect(w.drainEvents().filter { $0 == .soothed(c.id) }.count == 1)
    }

    @Test func turnsToThePointerAfterAMoment() {
        let (w, c) = one()
        w.cursor = c.pos + Vec2(-100, 40)
        for _ in 0..<12 { w.step(1.0 / 60) }
        #expect(c.facing == 1, "not at once")
        for _ in 0..<6 { w.step(1.0 / 60) }
        #expect(c.facing == -1)
        // Whipping to and fro: no more than a turn every 0.8 s, and none at all when it never stays.
        var turns = 0, was = c.facing
        for i in 0..<240 {
            w.cursor = c.pos + Vec2(i / 10 % 2 == 0 ? 100 : -100, 40); w.step(1.0 / 60)
            if c.facing != was { turns += 1; was = c.facing }
        }
        #expect(turns == 0)
        for i in 0..<240 {
            w.cursor = c.pos + Vec2(i / 20 % 2 == 0 ? 100 : -100, 40); w.step(1.0 / 60)
            if c.facing != was { turns += 1; was = c.facing }
        }
        #expect(turns <= 5, "\(turns)")
        was = c.facing; c.startleCooldown = 100
        w.cursor = c.pos + Vec2(-20 * c.facing, 40)
        for _ in 0..<60 { w.step(1.0 / 60) }
        #expect(c.facing == was, "right over it: no need")
    }

    @Test func crouchesBeforeTakingOffUnlessStartled() {
        let (w, c) = one()
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [WindowInfo(id: 1, frame: Rect(x: 500, y: 100, w: 500, h: 300))])
        w.startFlight(c)
        #expect(c.activity == .crouch)
        for _ in 0..<12 { w.step(1.0 / 60) }
        #expect(c.activity == .fly)
        c.pos = Vec2(700, 0); c.groundOwner = -1; c.set(.idle, duration: 5)
        w.startFlight(c, awayFrom: Vec2(690, 20))
        #expect(c.activity != .idle && c.flyTarget == nil || c.activity == .fly, "startled: straight up")
        // A jump after a flight that never left the ground is just a jump.
        c.pos = Vec2(700, 0); c.groundOwner = -1; c.set(.idle, duration: 5)
        w.startFlight(c)
        w.launch(c, velocity: Vec2(0, 500))
        for _ in 0..<14 { w.step(1.0 / 60) }
        #expect(c.activity == .airborne)
    }
}
