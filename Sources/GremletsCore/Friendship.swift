/// Friendships between the Gremlets themselves: what two of them do together (games, naps, tending side by side) adds
/// up, slowly, over days. Close friends pick each other for games and naps and go to help each other in the garden.
extension World {
    static let friendTop = 20.0
    /// From here on two are close friends.
    public static let friendClose = 6.0
    /// The same two doing the same sort of thing over and over counts once in this many seconds.
    static let friendEvery = 600.0

    static func pair(_ a: String, _ b: String) -> String { a < b ? "\(a)+\(b)" : "\(b)+\(a)" }

    public func friendship(_ a: Creature, _ b: Creature) -> Double { friendships[World.pair(a.species.id, b.species.id)] ?? 0 }

    /// Two Gremlets did something nice together.
    func befriend(_ a: Creature?, _ b: Creature?) {
        guard let a, let b, a.species.id != b.species.id else { return }
        let k = World.pair(a.species.id, b.species.id)
        guard clock - (friendedAt[k] ?? -1e9) >= World.friendEvery else { return }
        friendedAt[k] = clock
        friendships[k] = min(World.friendTop, (friendships[k] ?? 0) + 1)
    }

    /// One of these to play with: a close friend is four times as likely as anyone else.
    func pickFriend(of c: Creature, _ from: [Creature]) -> Creature {
        let close = from.map { friendship(c, $0) >= World.friendClose }
        guard close.contains(true) else { return from[Int.random(in: 0..<from.count, using: &rng)] }
        var roll = rng.range(0, close.reduce(0) { $0 + ($1 ? 4 : 1) })
        for (f, near) in zip(from, close) { roll -= near ? 4 : 1; if roll <= 0 { return f } }
        return from[from.count - 1]
    }

    /// Finished a bit of gardening with someone else gardening right by it.
    func tendedTogether(_ c: Creature) {
        befriend(c, creatures.first { $0 !== c && $0.mossTask != nil && $0.groundOwner == c.groundOwner && abs($0.pos.x - c.pos.x) < 200 })
    }

    /// The two closest of everyone who's out, if any are close.
    public var bestFriends: (Creature, Creature)? {
        var best: (Creature, Creature)?, top = World.friendClose - 0.01
        for (i, a) in creatures.enumerated() { for b in creatures[(i + 1)...] where a.species.id != b.species.id {
            let f = friendship(a, b)
            if f > top { top = f; best = (a, b) }
        }}
        return best
    }

    /// What was saved: only sensible numbers.
    public func loadFriendships(_ m: [String: Double]) {
        friendships = m.filter { $0.value.isFinite && $0.value > 0 }.mapValues { min($0, World.friendTop) }
    }
}
