import Foundation
import Testing
@testable import GremletsCore

/// Ordinary life with nine out: how often two of them settle on one spot, so you can't make either out.
@Suite struct PileTests {
    /// Settled where it stands (not passing by).
    static func settled(_ c: Creature) -> Bool {
        c.isGrounded && c.homeUntil == nil && ![.walk, .run, .chase, .follow, .peek, .crouch, .land].contains(c.activity)
    }
    /// Close on purpose: a game, a greeting, a nap together, helping each other.
    static func meant(_ a: Creature, _ b: Creature) -> Bool {
        a.friendID == b.id || b.friendID == a.id || a.play?.partner == b.id || b.play?.partner == a.id
            || a.helping == b.id || b.helping == a.id || a.visitingID == b.id || b.visitingID == a.id
    }

    static func desk(seed: UInt64) -> World {
        let w = World(seed: seed)
        w.gardenInMoss = true; w.topCornerPerches = true; w.dayFollowsClaude = true; w.crittersOn = true
        w.villageOn = false; w.railsOn = false; w.edgeVines = false; w.rotateGrove = true
        w.claudeAround = true; w.userActive = true; w.month = 7
        w.mossMinutes = 120
        w.notchHome = NotchHome(minX: 760, maxX: 950, menuBottom: 1075)
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1710, h: 1075)], windowsFrontToBack: [
            WindowInfo(id: 1, frame: Rect(x: 120, y: 160, w: 700, h: 520)),
            WindowInfo(id: 2, frame: Rect(x: 900, y: 90, w: 640, h: 620)),
            WindowInfo(id: 3, frame: Rect(x: 520, y: 260, w: 560, h: 560))])
        var mask = Array(repeating: false, count: 28 * 28)
        for y in 6..<28 { for x in 6..<22 { mask[y * 28 + x] = true } }
        for i in 0..<9 {
            let s = SpeciesInfo(id: "p\(i)", name: "P\(i)", element: "", frameWidth: 28, frameHeight: 28, scale: 2.4,
                                animations: ["idle": .init(frames: [0], durations: [1])], masks: [mask], flies: i % 3 == 0)
            w.spawn(s, at: Vec2(150 + Double(i) * 170, 900))
        }
        return w
    }

    /// Over `seeds` lives of `minutes`: the share of moments with two settled ones on one spot (and not meant to be),
    /// how many steps aside that took, and how many of those came within 12 s of the last.
    static func measure(seeds: ClosedRange<UInt64>, minutes: Int) -> (share: Double, worst: Double, asides: Int, again: Int) {
        let all = Array(seeds), lock = NSLock()
        var hits = 0, samples = 0, asides = 0, again = 0, worst = 0.0
        // (Each life is a world of its own, so they're lived side by side.)
        DispatchQueue.concurrentPerform(iterations: all.count) { k in
            let r = life(all[k], minutes)
            lock.withLock { hits += r.hits; samples += r.samples; asides += r.asides; again += r.again; worst = max(worst, Double(r.hits) / Double(r.samples)) }
        }
        return (Double(hits) / Double(samples), worst, asides, again)
    }

    private static func life(_ seed: UInt64, _ minutes: Int) -> (hits: Int, samples: Int, asides: Int, again: Int) {
        var asides = 0, again = 0
        do {
            let w = desk(seed: seed)
            var h = 0, n = 0, together: [Int: Double] = [:], last = [Int: Double]()
            for c in w.creatures { last[c.id] = c.steppedAsideAt }
            for f in 0..<(60 * 60 * minutes) {
                w.step(1.0 / 60)
                for c in w.creatures where last[c.id] != c.steppedAsideAt {
                    asides += 1
                    if c.steppedAsideAt - (last[c.id] ?? -99) < 12 { again += 1 }
                    last[c.id] = c.steppedAsideAt
                }
                // (Just finished a game or a greeting: still close on purpose for a moment.)
                if f % 6 == 0 { for a in w.creatures { for b in w.creatures where a.id < b.id && meant(a, b) { together[a.id * 1000 + b.id] = w.clock } } }
                guard f % 30 == 0, f > 1200 else { continue }
                _ = w.drainEvents()
                n += 1
                let s = w.creatures.filter(settled).sorted { $0.id < $1.id }
                if s.enumerated().contains(where: { i, a in s[(i + 1)...].contains { b in
                    a.groundOwner == b.groundOwner && abs(a.pos.x - b.pos.x) < 34 && abs(a.pos.y - b.pos.y) < 3
                        && w.clock - (together[a.id * 1000 + b.id] ?? -9) > 3
                } }) { h += 1 }
            }
            return (h, n, asides, again)
        }
    }

    @Test func ordinaryLifeSeldomPilesUp() {
        let m = Self.measure(seeds: 21...26, minutes: 3)
        print("PILE", m)
        #expect(m.share < 0.10, "\(m)")
    }
}
