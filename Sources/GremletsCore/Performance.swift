import Foundation

/// The show on the AI's text box. The Gremlet helping there acts out each step (reads a leaf book, searches with a
/// dewdrop magnifier, digs, hammers...), and between steps strolls along the box sowing a meadow, which fills in as the
/// AI works and bursts into flower, outwards from the Gremlet, once it's done.
public struct ChatMeadow: Equatable, Sendable {
    /// One plant: how far along the box (from the window's left edge), and what it'll be.
    public struct Sprig: Equatable, Sendable {
        public let dx: Double
        public let kind: Int
        /// 0...1; in flower only when the AI is done.
        public internal(set) var growth: Double
        var bloomAt: Double?
        /// 0 just a shoot, 1 leaves, 2 tall, 3 in bud, 4 in flower.
        public var stage: Int { growth >= 1 ? 4 : growth >= 0.72 ? 3 : growth >= 0.42 ? 2 : growth >= 0.16 ? 1 : 0 }
    }
    public internal(set) var sprigs: [Sprig] = []
    var doneAt: Double?
    var tendedAt = 0.0
    /// Going back to seed: it's been a while since anyone worked here.
    public internal(set) var fading = false
    public static let kinds = 7
    static let spacing = 15.0
}

extension World {
    // MARK: Strolling and acting

    /// How far along the box this one may stroll: up to its usual spot, short of the next one's window box.
    func strollRange(_ c: Creature, _ j: Job) -> ClosedRange<Double>? {
        guard let home = textBoxStand(j, workerID: c.id), let p = textBoxPerch(j, workerID: c.id), let id = j.windowID else { return nil }
        let neighbour = textBoxPlace(id, c.id) == 0 && creatures.contains { $0.id != c.id && $0.job?.windowID == id && $0.job?.kind == .claude && isOnTextBox($0) }
        let lo = neighbour ? home.x - World.textBoxSpacing + 88 : p.minX + 34
        return min(lo, home.x)...home.x
    }

    /// Walks to where it was going, sowing as it goes. True while it's on its way.
    func stroll(_ c: Creature, _ j: Job, _ dt: Double, on support: Surface) -> Bool {
        guard let to = j.strollTo else { return false }
        guard isOnTextBox(c), let r = strollRange(c, j), !j.needsYou, claudePose(j) == nil else { j.strollTo = nil; j.poseTimer = 0; return false }
        let x = to.clamped(r.lowerBound, r.upperBound)
        if abs(x - c.pos.x) < 5 { j.strollTo = nil; j.poseTimer = 0; return false }
        c.facing = x > c.pos.x ? 1 : -1
        let sowing = abs(x - r.upperBound) > 6
        c.workPose = sowing ? "sow" : "walk"
        if c.activity != .work { c.set(.work, duration: 9999) }
        if !move(c, dt, speed: c.species.walkSpeed * (sowing ? 0.8 : 1.1), on: support, ledgeTurnChance: 1) { j.strollTo = nil; j.poseTimer = 0 }
        if sowing { sow(j, at: c.pos.x + c.facing * 20) }
        return true
    }

    /// The AI's thinking (or writing): off for a stroll, a lie down with its chin in its hands, a look at how the
    /// meadow's doing. True if it found something; otherwise it carries on with the garden at its spot.
    func betweenSteps(_ c: Creature, _ j: Job) -> Bool {
        guard isOnTextBox(c), !j.needsYou, let r = strollRange(c, j) else { return false }
        j.poseSince = clock
        let away = c.pos.x < r.upperBound - 12, room = r.upperBound - r.lowerBound
        let roll = rng.range(0, 1)
        if roll < (away ? 0.2 : 0.38), room > 70 {
            var x = rng.range(r.lowerBound, r.upperBound - 20)
            if abs(x - c.pos.x) < 50 { x = c.pos.x - r.lowerBound > 60 ? c.pos.x - 60 : c.pos.x + 60 }
            j.strollTo = min(x, r.upperBound - 14).clamped(r.lowerBound, r.upperBound)
            return true
        }
        if away, roll < 0.6 { j.strollTo = r.upperBound; return true }
        if roll < 0.8 {
            c.workPose = rng.chance(0.5) ? "lounge" : rng.chance(0.6) ? "think" : "sit"
            j.poseTimer = rng.range(2.6, 4.6)
            return true
        }
        guard away else { return false }          // home: a chore in the window box
        c.workPose = rng.chance(0.6) ? "dig" : "water"
        sow(j, at: c.pos.x + c.facing * 24, by: 0.2)
        j.poseTimer = rng.range(1.6, 2.4)
        return true
    }

    /// A step of the AI's: act it out right away, but give the last one a moment first, or a run of quick steps is a blur.
    func actOut(_ c: Creature, _ j: Job, _ pose: String) {
        let since = clock - j.poseSince
        if pose != c.workPose, since < 0.9, j.strollTo == nil { j.poseTimer = min(max(j.poseTimer, 0), 0.9 - since); return }
        j.strollTo = nil
        if pose != c.workPose { j.poseSince = clock }
        c.workPose = pose
        j.poseTimer = 1.8
    }

    /// Just arrived: a stretch before it starts.
    func limberUp(_ c: Creature, _ j: Job) {
        guard claudePose(j) == nil else { return }
        c.workPose = "stretch"; c.animTime = 0
        j.poseSince = clock; j.poseTimer = 1.05
    }

    /// Done while it was off strolling: a quick trot back to its spot for the finish.
    func walkHome(_ c: Creature, _ j: Job, _ dt: Double, on support: Surface) -> Bool {
        guard j.kind == .claude, j.finale == 0, isOnTextBox(c), let r = strollRange(c, j), r.upperBound - c.pos.x > 8,
              clock - (j.finishedAt ?? clock) < 5 else { return false }
        c.facing = 1
        if c.activity != .idle || c.idleVariant != "run" { c.idleVariant = "run"; c.set(.idle, duration: 9) }
        if !move(c, dt, speed: c.species.walkSpeed * 2.2, on: support, ledgeTurnChance: 1) { return false }
        if r.upperBound - c.pos.x <= 8 { c.timer = 0 }
        return true
    }

    /// Done, up on the text box: a cheer, a bow to you, then it claps for the flowers.
    func takeABow(_ c: Creature, _ j: Job) -> Bool {
        guard j.kind == .claude, isOnTextBox(c), j.finale < 3 else { return false }
        let name = ["cheer", "bow", "clap"][j.finale]
        j.finale += 1
        if name == "bow", let cur = cursor { c.facing = cur.x > c.pos.x ? 1 : -1 } else { c.facing = j.propSide }
        c.idleVariant = name
        c.set(.idle, duration: c.species.animation(name).totalDuration * (name == "clap" ? 2 : 1))
        c.animTime = 0
        return true
    }

    // MARK: The meadow

    /// Seeds land here: a shoot comes up if there's a gap, or what's there gets a little further along.
    func sow(_ j: Job, at x: Double, by more: Double = 0.012) {
        guard let id = j.windowID, let w = windows[id], let (_, span) = textBoxTop(id), x > span.lo + 14, x < span.hi - 14 else { return }
        // (Not behind anyone's window box, where it wouldn't show.)
        if creatures.contains(where: { o in
            guard let k = o.job, k.windowID == id, k.kind == .claude, let home = textBoxStand(k, workerID: o.id) else { return false }
            return x > home.x - 136 && x < home.x - 22
        }) { return }
        var m = meadows[id] ?? ChatMeadow()
        let slot = ((x - w.minX) / ChatMeadow.spacing).rounded()
        let dx = slot * ChatMeadow.spacing
        m.tendedAt = clock; m.doneAt = nil; m.fading = false
        if let i = m.sprigs.firstIndex(where: { abs($0.dx - dx) < 1 }) {
            if m.sprigs[i].growth < 0.95 { m.sprigs[i].growth = min(0.95, m.sprigs[i].growth + more) }
        } else {
            // (The same gaps each time, so it looks scattered rather than planted out in a row.)
            let h = (UInt64(bitPattern: Int64(id)) &* 31 &+ UInt64(max(0, slot))) &* 0x9E37_79B9_7F4A_7C15
            if (h >> 40) % 100 >= 24 { m.sprigs.append(.init(dx: dx, kind: Int((h >> 20) % UInt64(ChatMeadow.kinds)), growth: 0)) }
        }
        meadows[id] = m
    }

    /// The AI changed a file: everything shoots up a little, and a new plant comes up right by its Gremlet.
    func feedMeadow(_ c: Creature, _ j: Job) {
        guard isOnTextBox(c), let id = j.windowID else { return }
        sow(j, at: c.pos.x - j.propSide * 24, by: 0.3)
        scatter(j, 3)
        guard var m = meadows[id] else { return }
        for i in m.sprigs.indices where m.sprigs[i].growth < 0.95 { m.sprigs[i].growth = min(0.95, m.sprigs[i].growth + 0.05) }
        meadows[id] = m
    }

    /// Seeds on the wind: a few come up anywhere along the box.
    func scatter(_ j: Job, _ n: Int) {
        guard let id = j.windowID, let (_, span) = textBoxTop(id) else { return }
        for _ in 0..<n { sow(j, at: rng.range(span.lo + 16, span.hi - 16), by: 0.12) }
    }

    /// Done: in flower, one after another, outwards from the Gremlet.
    func bloomMeadow(_ id: Int, from x: Double) {
        guard var m = meadows[id], let w = windows[id] else { return }
        m.doneAt = clock
        for i in m.sprigs.indices { m.sprigs[i].bloomAt = clock + 0.5 + abs(w.minX + m.sprigs[i].dx - x) / 260 }
        meadows[id] = m
    }

    func updateMeadows(_ dt: Double) {
        for (id, var m) in meadows {
            guard windows[id] != nil, textBoxes[id] != nil else { meadows[id] = nil; continue }
            for i in m.sprigs.indices {
                if let at = m.sprigs[i].bloomAt { if clock >= at { m.sprigs[i].growth = 1; m.sprigs[i].bloomAt = nil } }
                else if m.sprigs[i].growth < 0.95 { m.sprigs[i].growth += dt / 75 }
            }
            let busy = creatures.contains { $0.job?.windowID == id && $0.job?.kind == .claude && [.working, .travel].contains($0.job!.phase) }
            if busy { m.tendedAt = clock }
            if clock - m.tendedAt > 92 { meadows[id] = nil; continue }
            m.fading = clock - m.tendedAt > 90
            meadows[id] = m
        }
    }

    /// Where a meadow's plants stand right now: only along the part of the box that shows.
    public func meadowPlaces(_ id: Int) -> [(sprig: ChatMeadow.Sprig, at: Vec2)] {
        guard let m = meadows[id], !m.fading, let w = windows[id], let (y, span) = textBoxTop(id) else { return [] }
        return m.sprigs.compactMap { s in
            let x = w.minX + s.dx
            return x > span.lo + 12 && x < span.hi - 12 ? (s, Vec2(x, y)) : nil
        }
    }
}
