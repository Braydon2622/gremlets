import Testing
@testable import GremletsCore

@Suite struct StepAsideTests {
    private func pile(_ n: Int, seed: UInt64) -> (World, [Creature]) {
        let w = World(seed: seed)
        w.maxHobbies = 0
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [])
        let cs = (0..<n).map { _ in w.spawn(testSpecies(scale: 3), at: Vec2(700, 0)) }
        for _ in 0..<30 { w.step(1.0 / 60) }
        for c in cs { c.pos.x = 700; c.steppedAsideAt = -10; c.social = .none; c.friendID = nil; c.set(.idle, duration: 60) }
        return (w, cs)
    }

    @Test func aPileOfIdlersSpreadsOut() {
        let (w, cs) = pile(4, seed: 3)
        for _ in 0..<(60 * 4) {
            w.step(1.0 / 60)
            // (Kept idling, so only the stepping aside moves them.)
            for c in cs where !(c.activity == .walk && w.clock - c.steppedAsideAt < 3 && c.asideX.map { abs($0 - c.pos.x) > 8 } ?? false) && c.activity != .idle { c.set(.idle, duration: 60) }
        }
        let xs = cs.map(\.pos.x).sorted()
        for (a, b) in zip(xs, xs.dropFirst()) { #expect(b - a >= 20, "\(xs)") }
    }

    @Test func oneStaysAndNobodyShuffles() {
        let (w, cs) = pile(2, seed: 4)
        var starts = 0, was = false
        let first = cs[0].pos.x
        for _ in 0..<90 {
            w.step(1.0 / 60)
            for c in cs where c.activity != .walk && c.activity != .idle { c.set(.idle, duration: 60) }
            let walking = cs[1].activity == .walk
            if walking && !was { starts += 1 }
            was = walking
            #expect(cs[0].pos.x == first)
        }
        #expect(starts == 1)
        #expect(abs(cs[1].pos.x - cs[0].pos.x) >= 34)
    }

    /// Holding a kite string, or with your pointer on it, it stays where it is; whoever's beside it makes the room.
    @Test func kiteFlyersAndTheOneYouAreHoveringStay() {
        for hovering in [false, true] {
            let (w, cs) = pile(2, seed: 4)
            let c = cs[1]
            if hovering { c.hoverTime = 1 } else { #expect(w.startKite(for: c.id)) }
            let x = c.pos.x
            var gap = 0.0
            for _ in 0..<120 {
                if hovering { c.hoverTime = 1 }
                w.step(1.0 / 60)
                gap = max(gap, abs(cs[0].pos.x - x))
                #expect(c.pos.x == x && c.activity != .walk)
            }
            #expect(gap >= World.crowded, "the other one moves over")
        }
    }

    /// Somewhere with no room for another: off it goes, rather than standing on top of its friend.
    @Test func aFullPerchIsLeft() {
        let w = World(seed: 5)
        w.maxHobbies = 0
        w.iconSurfaces = []
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [WindowInfo(id: 1, frame: Rect(x: 600, y: 100, w: 60, h: 200))])
        let cs = (0..<2).map { _ in w.spawn(testSpecies(scale: 10), at: Vec2(630, 301)) }
        for _ in 0..<60 { w.step(1.0 / 60) }
        for c in cs { c.pos = Vec2(630, 300); c.groundOwner = 1; c.steppedAsideAt = -10; c.social = .none; c.friendID = nil; c.play = nil; c.set(.idle, duration: 60) }
        for _ in 0..<60 { w.step(1.0 / 60) }
        #expect(cs[0].groundOwner == 1 && cs[1].groundOwner != 1)
    }
}
