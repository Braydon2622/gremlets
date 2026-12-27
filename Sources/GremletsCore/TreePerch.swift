import Foundation

/// Up in the trees. Trees aren't for planting: nothing is ever sown, set down or grown where one stands, on it or under
/// it. They're for playing in. On a project's tree a Gremlet climbs the trunk to lounge on a limb, dangle from one, keep
/// watch from the crown with a spyglass, or hide in the leaves and peep out. The trees at the sides of the screen, with
/// a branch or a treehouse porch, are for the same.
struct TreePerch: Sendable {
    enum Place: Equatable, Sendable { case project(String), side }
    enum Stage: Sendable { case up, there, down }
    var place: Place
    var kind: TreeChore
    var stage = Stage.up
    /// How far along the way up it is (points), and until when it stays.
    var along = 0.0
    var until = 0.0
    var since = 0.0
}

extension TreeChore {
    /// Done up in the tree rather than from the ground.
    public var isUp: Bool { [.lounge, .dangle, .lookout, .hide].contains(self) }
}

extension Creature {
    /// What it's up to in a tree, once it's up there (nil on the way).
    public var perchedAs: TreeChore? { activity == .float && treePerch?.stage == .there ? treePerch?.kind : nil }
    public var isPerched: Bool { treePerch != nil && activity == .float }
    /// In among the leaves: drawn behind them.
    public var isHiding: Bool { perchedAs == .hide }
    /// The picture for what it's doing up there.
    var perchPose: String {
        guard let p = treePerch else { return "hang" }
        guard p.stage == .there else { return p.place == .side ? "walk" : "hang" }
        switch p.kind {
        case .lounge: return id % 2 == 0 ? "lounge" : "sit"
        case .lookout: return "scope"
        case .hide: return "look"
        default: return "hang"
        }
    }
}

extension Job {
    /// Up on the branch or porch of a tree at the side of the screen: a while of tree play, and no gardening.
    public var isTreetop: Bool { isHobby && shelfSide != nil && [.branch, .treehouse].contains(shelfStyle) }
}

// MARK: Nothing is planted at a tree

extension World {
    /// Where trees are, all of each one from the ground to its top.
    public var treeZones: [Rect] {
        var out: [Rect] = []
        for p in bonsaiPlacements where p.slot < 0 {
            let b = p.layout.bounds
            out.append(Rect(x: p.base.x + b.minX * p.scale, y: p.base.y - 4, w: b.w * p.scale, h: max(1, b.maxY) * p.scale + 4))
        }
        if let f = groveFloor {
            for k in [GroveKind.wishwillow, .skyvine] {
                guard let i = shownPlant(k) else { continue }
                let b = grove.base(i, floor: f), s = grove.size(i)
                out.append(Rect(x: b.x - s.x / 2, y: b.y - 4, w: s.x, h: s.y + 4))
            }
        }
        for c in creatures {
            guard let j = c.job, [.branch, .treehouse].contains(j.shelfStyle), let side = j.shelfSide, let s = jobShelf(j, workerID: c.id) else { continue }
            // The trunk down to the floor, and the crown round the branch.
            let floor = floorBelow(s.minX + s.width / 2)?.y ?? s.y - 200
            let trunk = side > 0 ? s.minX : s.maxX - 104
            out.append(Rect(x: trunk, y: floor - 4, w: 104, h: max(1, s.y - floor) + 4))
            out.append(Rect(x: s.minX, y: s.y - 70, w: s.width + 20, h: 140))
        }
        return out
    }

    func atTree(_ p: Vec2, room: Double = 14) -> Bool {
        treeZones.contains { p.x > $0.minX - room && p.x < $0.maxX + room && p.y >= $0.minY && p.y <= $0.maxY }
    }

    /// The nearest place to `x` along `s` where something can be planted: clear of every tree. Nil if there is none.
    func plantingPlace(near x: Double, on s: Surface, room: Double = 14) -> Double? {
        let zones: [(Double, Double)] = treeZones.filter { s.y >= $0.minY && s.y <= $0.maxY }.map { z in (z.minX - room, z.maxX + room) }
        func free(_ x: Double) -> Bool { !zones.contains { x > $0.0 && x < $0.1 } }
        if free(x) { return x }
        let edges: [Double] = zones.flatMap { z -> [Double] in [z.0 - 1, z.1 + 1] }
        let clear: [Double] = edges.filter { e in e >= s.minX + 20 && e <= s.maxX - 20 && free(e) }
        return clear.min { a, b in abs(a - x) < abs(b - x) }
    }

    /// A tree has come up (or grown) where something was already growing: it moves along to a clear bit of the same
    /// moss, or goes if there's none.
    func clearTrees() {
        guard clock - lastTreeClear > 1 else { return }
        lastTreeClear = clock
        guard !treeZones.isEmpty else { return }
        for (i, p) in mossPatches.enumerated().reversed() {
            guard let b = bed(p.windowID), atTree(Vec2(b.minX + p.offset, b.y), room: World.patchRoom) else { continue }
            let to = clearOffset(p.windowID, p.offset, room: World.patchRoom)
            let crowded = mossPatches.contains { $0.id != p.id && $0.windowID == p.windowID && abs($0.offset - (to ?? 0)) < 60 }
            if let to, !crowded { mossPatches[i].offset = to } else { mossPatches.remove(at: i) }
        }
        for (i, sp) in sprouts.enumerated().reversed() {
            guard let b = bed(sp.windowID), atTree(Vec2(b.minX + sp.offset, b.y)) else { continue }
            let to = clearOffset(sp.windowID, sp.offset, room: 14)
            let crowded = sprouts.contains { $0.id != sp.id && $0.windowID == sp.windowID && abs($0.offset - (to ?? 0)) < 24 }
            guard let to, !crowded else { sprouts.remove(at: i); continue }
            sprouts[i].offset = to
            sproutEvents.append(.sprouted(Vec2(b.minX + to, b.y)))
        }
        mossLanterns.removeAll { l in lanternSpot(l).map { atTree($0.pos, room: 8) } ?? false }
    }

    /// The nearest clear place on the same bed (nil: none, or that bit of it is covered).
    private func clearOffset(_ id: Int, _ offset: Double, room: Double) -> Double? {
        guard let b = bed(id), let s = bedSurface(id, at: b.minX + offset) else { return nil }
        return plantingPlace(near: b.minX + offset, on: s, room: room).map { $0 - b.minX }
    }

    /// Half a tuft of moss, and a bit.
    static let patchRoom = 34.0
}

// MARK: Up in the tree

extension BonsaiPlacement {
    func point(_ p: Vec2) -> Vec2 { base + p * scale }

    /// The way from the foot of the trunk to where a Gremlet ends up for this, or nil if the tree's too small for it.
    func climb(_ k: TreeChore, for c: Creature) -> [Vec2]? {
        guard slot < 0 else { return nil }
        let head = c.species.headTop, tall = layout.bounds.maxY * scale
        guard tall > head * 1.5, layout.trunk.count > 2 else { return nil }
        let trunk = layout.trunk.map(point)
        func upTo(_ y: Double) -> [Vec2] { trunk.filter { $0.y < y } }
        /// Out along a limb: its points as far as `f` of the way.
        func out(_ l: (points: [Vec2], thickness: Double), _ f: Double) -> [Vec2] {
            let p = l.points.map(point)
            guard p.count == 3 else { return p }
            return f <= 0.5 ? [p[0], p[0] + (p[1] - p[0]) * (f * 2)] : [p[0], p[1], p[1] + (p[2] - p[1]) * (f * 2 - 1)]
        }
        // (The first limb has the swing on it.)
        let limbs = swing == nil ? layout.limbs[...] : layout.limbs.dropFirst()
        switch k {
        case .lounge:
            guard let l = limbs.max(by: { $0.thickness < $1.thickness }) else { return nil }
            let way = out(l, 0.55)
            return upTo(way[0].y) + way.dropLast() + [way.last! + Vec2(0, l.thickness * scale * 0.35)]
        case .dangle:
            for l in limbs.reversed() {
                let way = out(l, 0.7)
                guard way.last!.y - base.y > c.species.handTop + 8 else { continue }
                return upTo(way[0].y) + way + [way.last! - Vec2(0, c.species.handTop)]
            }
            return nil
        case .lookout:
            guard let crown = layout.pads.last else { return nil }
            return trunk + [point(crown.center) + Vec2(0, crown.ry * scale * 0.3)]
        case .hide:
            // In the thickest of the leaves.
            guard let pad = layout.pads.max(by: { $0.rx * $0.ry < $1.rx * $1.ry }), pad.rx * scale > c.size.x * 0.22 else { return nil }
            let at = point(pad.center)
            return upTo(at.y - head * 0.5) + [Vec2(at.x, max(base.y, at.y - head * 0.55))]
        default: return nil
        }
    }

    /// How far a hidden Gremlet comes up to see over the leaves.
    func peep(for c: Creature) -> Double {
        guard let pad = layout.pads.max(by: { $0.rx * $0.ry < $1.rx * $1.ry }) else { return 0 }
        return max(12, pad.ry * scale + c.species.headTop * 0.2)
    }
}

extension World {
    func startPerch(_ c: Creature, _ k: TreeChore, _ place: TreePerch.Place) {
        c.mossTask = nil; c.targetX = nil; c.carrying = nil
        endSocial(c)
        c.treePerch = TreePerch(place: place, kind: k, since: clock)
        c.groundOwner = nil; c.vel = .zero
        c.set(.float, duration: 120)
        c.animTime = 0
    }

    /// The way there, from the ground up, and how far it leans out to see (sideways, up). Nil once the tree's gone.
    private func perchWay(_ c: Creature, _ p: TreePerch) -> (points: [Vec2], peep: Vec2)? {
        switch p.place {
        case .project(let name):
            guard let t = bonsaiPlacements.first(where: { $0.project == name }), let way = t.climb(p.kind, for: c), way.count > 1 else { return nil }
            return (way, Vec2(0, t.peep(for: c)))
        case .side:
            guard let j = c.job, j.isTreetop, let side = j.shelfSide, let s = jobShelf(j, workerID: c.id), let stand = standPoint(j, workerID: c.id) else { return nil }
            let edge = side > 0 ? s.minX : s.maxX
            if p.kind == .hide { return ([stand, Vec2(edge + side * 46, s.y)], Vec2(side * 24, c.species.headTop * 0.55)) }
            // Over the end of the branch, to hang from it by both hands.
            let tip = edge + side * (World.shelfWidth - 12)
            return ([stand, Vec2(tip, s.y), Vec2(tip, s.y - 9 - c.species.handTop)], .zero)
        }
    }

    func updatePerch(_ c: Creature, _ dt: Double) {
        guard var p = c.treePerch, let (way, peep) = perchWay(c, p), clock - p.since < 90 else {
            c.treePerch = nil; c.set(.airborne); return
        }
        let total = zip(way, way.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
        func at(_ d: Double) -> Vec2 {
            var left = d
            for (a, b) in zip(way, way.dropFirst()) {
                let l = (b - a).length
                if left <= l { return l > 0 ? a + (b - a) * (left / l) : a }
                left -= l
            }
            return way.last!
        }
        c.vel = .zero
        if p.place == .side { c.job?.workSeconds += dt }
        var goal = at(p.along)
        switch p.stage {
        case .up:
            p.along = min(total, p.along + 74 * dt)
            goal = at(p.along)
            if abs(goal.x - c.pos.x) > 0.3 { c.facing = goal.x > c.pos.x ? 1 : -1 }
            if p.along >= total {
                p.stage = .there; p.until = clock + (p.kind == .hide ? rng.range(9, 15) : p.kind == .dangle ? rng.range(6, 10) : rng.range(10, 18))
                c.animTime = 0
                if case .project(let name) = p.place { mossEvents.append(.tree(p.kind, project: name, by: c.id)) }
                else { mossEvents.append(.tree(p.kind, project: "", by: c.id)) }
            }
        case .there:
            goal = way.last!
            if p.kind == .hide { goal += peep * World.peeping(p.until - clock) }
            if p.kind == .lookout { watch(c) }
            if clock >= p.until {
                // From a limb it just lets go, or hops off; from up top or out of the leaves it climbs down.
                if p.place != .side, p.kind == .dangle || p.kind == .lounge {
                    let out: Double = way.last!.x >= way[0].x ? 1 : -1
                    c.treePerch = nil
                    c.vel = p.kind == .lounge ? Vec2(out * 50, 170) : .zero
                    c.set(.airborne); return
                }
                p.stage = .down; c.animTime = 0
            }
        case .down:
            p.along = max(0, p.along - 110 * dt)
            goal = at(p.along)
            if abs(goal.x - c.pos.x) > 0.3 { c.facing = goal.x > c.pos.x ? 1 : -1 }
            if p.along <= 0 {
                let owner = p.place == .side ? World.shelfOwner(c.id) : surfaces.first { abs($0.y - way[0].y) < 3 && $0.kind != .creature && $0.supports(x: way[0].x) }?.ownerID
                c.treePerch = nil
                guard let owner, (goal - c.pos).length < 6 else { c.set(.airborne); return }
                c.pos = goal; c.groundOwner = owner
                c.set(.idle, duration: 0.4); return
            }
        }
        c.treePerch = p
        // Onto the trunk, not a jump to it.
        c.pos += (goal - c.pos) * min(1, 12 * dt + (p.stage != .there && c.animTime > 0.5 ? 1 : 0))
    }

    /// Hiding: mostly out of sight, up for a look every few seconds (0 hidden ... 1 right out). `left`: seconds to go.
    static func peeping(_ left: Double) -> Double {
        let t = left.truncatingRemainder(dividingBy: 4.2)
        return left < 0.3 || t > 1.9 ? 0 : min(1, t / 0.25, (1.9 - t) / 0.25)
    }

    /// Looks out over the screen, after your pointer when that's not right on top of it.
    func watch(_ c: Creature) {
        if let cur = cursor, abs(cur.x - c.pos.x) > 60 { c.facing = cur.x > c.pos.x ? 1 : -1 }
        else if Int(clock / 3.5) % 2 == 0 { c.facing = 1 } else { c.facing = -1 }
    }

    /// Hanging by its hands from a branch: a slow swing to and fro, in radians.
    public func dangleAngle(_ c: Creature) -> Double {
        guard c.perchedAs == .dangle, let p = c.treePerch else { return 0 }
        return sin(c.animTime * 3.1) * 0.3 * min(1, c.animTime / 1.5) * min(1, max(0, p.until - clock) / 1.2)
    }

    // MARK: The trees at the sides of the screen

    /// What it does up on the branch: look about with the spyglass, laze, wave, dangle off the end, hide by the trunk.
    func treetopPlay(_ c: Creature, _ j: Job, _ dt: Double) {
        let resting = !userActive
        if !resting, j.workSeconds > 75 + Double(j.seed % 60) { endJob(c.id); return }
        if c.activity == .work, c.workPose == "scope" { watch(c) }
        j.poseTimer -= dt
        guard c.activity != .work || j.poseTimer <= 0 || resting != (c.workPose == "sleep") else { return }
        if resting { c.workPose = "sleep"; j.poseTimer = 5; c.set(.work, duration: 9999); return }
        let all: [TreeChore] = [.lookout, .lounge, .dangle, .hide]
        let next = j.treeTurn.map { all[($0 + 1 + Int(rng.next() % 3)) % 4] } ?? .lookout      // never the same twice running
        j.treeTurn = all.firstIndex(of: next)
        playInSideTree(c, j, next)
    }

    func playInSideTree(_ c: Creature, _ j: Job, _ k: TreeChore) {
        switch k {
        case .dangle, .hide: startPerch(c, k, .side)
        default:
            c.workPose = k == .lookout ? "scope" : rng.chance(0.5) ? "lounge" : "sit"
            j.poseTimer = rng.range(7, 13)
            c.facing = j.shelfSide ?? 1
            c.set(.work, duration: 9999)
            mossEvents.append(.tree(k, project: "", by: c.id))
        }
    }
}
