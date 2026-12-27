import Foundation
import Testing
@testable import GremletsCore

/// The Gremlets' day follows Claude: gardening while it works, busy with their own things once it's quiet, and winding down after dark.
@Suite struct RhythmTests {
    let scr = Rect(x: 0, y: 0, w: 1440, h: 860)

    func counts(working: Bool, night: Bool = false, seed: UInt64) -> (garden: Int, lively: Int, restful: Int) {
        let w = World(seed: seed)
        w.dayFollowsClaude = true
        w.isNight = night
        w.setEnvironment(screens: [scr], windowsFrontToBack: [WindowInfo(id: 1, frame: Rect(x: 300, y: 0, w: 700, h: 420))])
        w.loadGrove(Grove())
        let cs = (0..<4).map { w.spawn(testSpecies(scale: 10), at: Vec2(380 + Double($0) * 120, 500)) }
        for _ in 0..<60 { w.step(1.0 / 60) }
        var g = 0, l = 0, r = 0
        for _ in 0..<(60 * 180) {
            if working { w.lastClaudeWorkAt = w.clock }
            w.step(1.0 / 60)
            for c in cs {
                if c.mossTask != nil { g += 1 }
                if [.walk, .run, .dance, .fly, .airborne].contains(c.activity) && c.mossTask == nil { l += 1 }
                if [.idle, .sleep].contains(c.activity) || c.homeUntil != nil { r += 1 }
            }
        }
        return (g, l, r)
    }

    @Test func gremletsGardenWhileClaudeWorksAndRestOnAQuietEvening() {
        func sum(_ working: Bool) -> (garden: Int, lively: Int, restful: Int) {
            sideBySide(71...76) { counts(working: working, night: !working, seed: $0) }.reduce((0, 0, 0)) { ($0.0 + $1.garden, $0.1 + $1.lively, $0.2 + $1.restful) }
        }
        let busy = sum(true), quiet = sum(false)
        #expect(Double(busy.garden) > Double(quiet.garden) * 1.5, "busy \(busy) quiet \(quiet)")
        #expect(quiet.restful > busy.restful, "busy \(busy) quiet \(quiet)")
        #expect(quiet.lively < busy.lively, "busy \(busy) quiet \(quiet)")
    }
}

/// The same thing for several seeds at once: each is a world of its own.
func sideBySide<T>(_ seeds: ClosedRange<UInt64>, _ each: (UInt64) -> T) -> [T] {
    let all = Array(seeds), lock = NSLock()
    var out = [Int: T]()
    DispatchQueue.concurrentPerform(iterations: all.count) { i in let r = each(all[i]); lock.withLock { out[i] = r } }
    return all.indices.map { out[$0]! }
}
