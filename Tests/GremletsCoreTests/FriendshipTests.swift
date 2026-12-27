import Foundation
import Testing
@testable import GremletsCore

@Suite struct FriendshipTests {
    private func named(_ id: String) -> SpeciesInfo { var s = testSpecies(scale: 3); s.id = id; return s }
    private func three() -> (World, [Creature]) {
        let w = World(seed: 8)
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [])
        return (w, ["b", "a", "c"].map { w.spawn(named($0), at: Vec2(700, 0)) })
    }

    @Test func growsSlowlyWithWhatTheyDoTogether() {
        let (w, c) = three()
        w.befriend(c[0], c[1]); w.befriend(c[1], c[0])
        #expect(w.friendships == ["a+b": 1], "a run of games counts once")
        for _ in 0..<40 { w.clock += World.friendEvery + 1; w.befriend(c[1], c[0]) }
        #expect(w.friendship(c[0], c[1]) == 20)
        #expect(w.bestFriends.map { Set([$0.0.species.id, $0.1.species.id]) } == ["a", "b"])
        w.remove(c[1].id)
        #expect(w.bestFriends == nil)
    }

    @Test func closeFriendsPickEachOther() {
        let (w, c) = three()
        func share() -> Double { Double((0..<4000).filter { _ in w.pickFriend(of: c[0], [c[1], c[2]]) === c[1] }.count) / 4000 }
        #expect(abs(share() - 0.5) < 0.04)
        w.friendships["a+b"] = 6
        #expect(abs(share() - 0.8) < 0.04)
    }

    @Test func aHighFiveMakesFriends() {
        let (w, c) = three()
        settle(w, 1)
        for x in c { x.set(.idle, duration: 60) }
        c[0].pos.x = 500; c[1].pos.x = 700; c[2].pos.x = 1300
        w.startPlay(.highFive, c[0], c[1])
        settle(w, 6)
        #expect(w.friendship(c[0], c[1]) == 1)
    }

    @Test func savedOnesLoadAndBadOnesDont() {
        let w = World(seed: 1)
        w.loadFriendships(["a+b": 7, "a+c": -3, "b+c": 900, "x+y": .nan])
        #expect(w.friendships == ["a+b": 7, "b+c": 20])
    }
}

@Suite struct MemoryTests {
    /// How often it does the same thing twice running, and how much of it is gardening.
    private func run(_ remembers: Bool) -> (again: Double, garden: Double) {
        var again = 0.0, garden = 0.0, n = 0.0
        for seed in 1...6 {
            let w = World(seed: UInt64(seed))
            w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [WindowInfo(id: 1, frame: Rect(x: 300, y: 100, w: 700, h: 400))])
            w.mossMinutes = 200; w.pace = .busy
            let c = w.spawn(testSpecies(scale: 3), at: Vec2(600, 505))
            for _ in 0..<30 { w.step(1.0 / 60) }
            c.pos = Vec2(600, 500); c.groundOwner = 1; c.set(.idle, duration: 60)
            #expect(w.supportingSurface(for: c)?.ownerID == 1)
            var last = ""
            for _ in 0..<800 {
                c.mossTask = nil; w.nextMossTaskAt = 0
                let all = Brain.reweighted(Brain.general(c, w), w).map { Brain.Choice(name: $0.name, weight: $0.weight, start: {}) }
                let did = Brain.pickAndStart(remembers ? Brain.fresher(all, c) : all, w) ?? ""
                c.lately = Array(([did] + c.lately).prefix(3))
                again += did == last ? 1 : 0; garden += Brain.gardening.contains(did) ? 1 : 0; n += 1
                last = did
            }
        }
        return (again / n, garden / n)
    }

    @Test func repeatsLessButStillGardensMost() {
        let old = run(false), new = run(true)
        #expect(new.again < old.again * 0.8, "\(old) \(new)")
        #expect(new.garden > 0.5 && new.garden > old.garden * 0.9, "\(old) \(new)")
    }
}
