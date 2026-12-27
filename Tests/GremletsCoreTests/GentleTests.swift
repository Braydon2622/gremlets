import Testing
@testable import GremletsCore

@Suite struct GentleTests {
    @Test func reduceMotionLeavesOutTheWildThings() {
        let w = World(seed: 5)
        w.gentle = true
        var picked = Set<String>()
        let choices = ["zip", "toss", "walk", "idle"].map { n in Brain.Choice(name: n, weight: 1) { picked.insert(n) } }
        for _ in 0..<200 { Brain.pickAndStart(choices, w) }
        #expect(picked == ["walk", "idle"])
        // Off again: everything's back.
        w.gentle = false
        for _ in 0..<200 { Brain.pickAndStart(choices, w) }
        #expect(picked.count == 4)
    }

    @Test func retiredShelvesStayRetired() {
        #expect(Set(ShelfStyle.allCases.filter(\.retired)) == [.basket, .carpet, .cloud, .swing])
    }
}
