import Foundation

/// Things to do at the project's tree: look after it from the ground, rest in its shade, ride the rope swing under its
/// first limb, and climb up to lounge, dangle, keep watch or hide (TreePerch.swift). Nothing is planted on it.
public enum TreeChore: String, CaseIterable, Sendable { case water, prune, shake, hug, read, nap, swing, lounge, dangle, lookout, hide }

/// Riding the rope swing.
struct TreeSwing: Sendable { var project: String; var phase = 0.0; var until: Double }

extension BonsaiPlacement {
    /// The rope swing: where it's tied to the first limb, and how long the ropes are (nil on a tree too small for one).
    public var swing: (top: Vec2, length: Double)? {
        guard slot < 0, let limb = layout.limbs.first, limb.points.count == 3 else { return nil }
        let at = limb.points[1] + (limb.points[2] - limb.points[1]) * 0.8
        let top = base + at * scale, seat = base.y + 17
        guard top.y - seat >= 26 else { return nil }
        return (top, top.y - seat)
    }
}

extension World {
    /// The tree rooted on the surface someone is standing on.
    func tree(on s: Surface) -> BonsaiPlacement? { bonsaiPlacements.first { $0.slot < 0 && abs($0.base.y - s.y) < 2 && s.supports(x: $0.base.x) } }

    func treeChoices(for c: Creature, on s: Surface, add: (String, Double, @escaping () -> Void) -> Void) {
        guard let tree = tree(on: s) else { return }
        let busy = creatures.compactMap { o -> TreeChore? in
            if o === c { return nil }
            if o.treeSwing != nil { return .swing }
            if let p = o.treePerch, p.place == .project(tree.project) { return p.kind }
            if case .tree(let k)? = o.mossTask?.kind { return k }; return nil
        }
        guard busy.count < 3 else { return }          // three at a time, and never the same thing
        let sleepy = isNight || c.energy < 0.5
        for (k, weight) in [(TreeChore.water, 0.4), (.prune, 0.25), (.shake, 0.4), (.hug, 0.4), (.read, 0.4), (.nap, sleepy ? 1.6 : 0),
                            (.swing, 1.2), (.lounge, 1.0), (.dangle, 0.9), (.lookout, 1.2), (.hide, 1.1)] {
            guard weight > 0, !busy.contains(k), canDo(c, k, tree) else { continue }
            add(k.name, weight) { self.startTreeChore(c, k, tree, on: s) }
        }
    }

    /// Whether the tree is big enough for it.
    func canDo(_ c: Creature, _ k: TreeChore, _ tree: BonsaiPlacement) -> Bool {
        k == .swing ? tree.swing != nil : !k.isUp || (tree.climb(k, for: c)?.count ?? 0) > 1
    }

    func startTreeChore(_ c: Creature, _ k: TreeChore, _ tree: BonsaiPlacement, on s: Surface) {
        startMossTask(c, .tree(k), walkTo: treeSpot(c, k, tree, on: s))
        c.carrying = k == .water ? "can" : nil
    }

    /// `gremlet tree <chore>`: whoever is on the tree's window and free does it now.
    @discardableResult
    public func startTreeChore(_ k: TreeChore) -> Bool {
        // Somebody up a tree at the side of the screen can do it there.
        if k.isUp, let c = creatures.first(where: { $0.job?.isTreetop == true && $0.job?.phase == .working && $0.activity == .work }), let j = c.job {
            playInSideTree(c, j, k); return true
        }
        for c in creatures where c.isGrounded {
            // (Asked for by name, so it can put down a little moss chore of its own.)
            let own = c.mossTask; c.mossTask = nil
            defer { if c.mossTask == nil { c.mossTask = own } }
            guard isFree(c), let s = supportingSurface(for: c), let t = tree(on: s), canDo(c, k, t) else { continue }
            startTreeChore(c, k, t, on: s); return true
        }
        return false
    }

    /// Where to stand for it: tools at arm's length, close up for a hug or to lean on the trunk, under the seat to swing.
    private func treeSpot(_ c: Creature, _ k: TreeChore, _ tree: BonsaiPlacement, on s: Surface) -> Double {
        switch k {
        case .water, .prune: return workSpot(c, tree.base.x, on: s)
        case .lounge, .dangle, .lookout, .hide: return tree.base.x.clamped(s.minX + 6, s.maxX - 6)
        case .swing: return (tree.swing?.top.x ?? tree.base.x).clamped(s.minX + 6, s.maxX - 6)
        default:
            let gap = tree.layout.thickness * tree.scale * 0.5 + c.size.x * 0.24
            let side: Double = c.pos.x <= tree.base.x ? -1 : 1
            return [tree.base.x + side * gap, tree.base.x - side * gap].first { s.supports(x: $0) } ?? tree.base.x
        }
    }

    func treeDecide(_ c: Creature, _ t: inout MossTask, _ k: TreeChore, on s: Surface) {
        guard let tree = tree(on: s) else { c.mossTask = nil; c.carrying = nil; c.set(.idle, duration: 0.3); return }
        if !t.acting {
            let x = treeSpot(c, k, tree, on: s)
            if abs(c.pos.x - x) > 6 {
                guard clock - t.started < 40 else { c.mossTask = nil; c.carrying = nil; c.set(.idle, duration: 0.3); return }
                c.targetX = x; c.facing = x > c.pos.x ? 1 : -1; c.set(.walk, duration: 20); return
            }
            t.acting = true; c.mossTask = t
            c.facing = tree.base.x >= c.pos.x ? 1 : -1
            func pose(_ p: String, _ secs: Double) { c.workPose = p; c.set(.work, duration: secs) }
            switch k {
            case .water: pose("water", 2.6)
            case .prune: pose("snip", 3.2)
            case .shake: pose("tap", 1.8)
            case .hug: c.set(.pet, duration: 2.6)
            case .read: c.facing *= -1; pose("read", rng.range(9, 16))           // back against the trunk
            case .nap:
                c.mossTask = nil; c.facing *= -1
                c.set(.sleep, duration: rng.range(40, 100)); emit(.fellAsleep(c.id))
            case .lounge, .dangle, .lookout, .hide:
                startPerch(c, k, .project(tree.project)); return   // (told once it's up there)
            case .swing:
                c.mossTask = nil
                endSocial(c)
                c.treeSwing = TreeSwing(project: tree.project, until: clock + rng.range(9, 15))
                c.groundOwner = nil; c.vel = .zero
                c.facing = tree.swing.map { $0.top.x >= tree.base.x ? 1 : -1 } ?? c.facing
                c.set(.float, duration: 60)
            }
            mossEvents.append(.tree(k, project: tree.project, by: c.id))
            if k == .water || k == .prune { lookedAfter(tree.project, by: c) }
            return
        }
        c.mossTask = nil
        c.carrying = nil
        switch k {
        case .shake: c.set(.react, duration: c.animationLength(for: .react))      // look what fell down!
        case .prune: c.idleVariant = "look"; c.set(.idle, duration: 1.6)           // stands back to admire it
        case .read: c.workPose = "stretch"; c.mossTask = nil; c.set(.work, duration: 1.4)
        default: c.set(.idle, duration: 0.8)
        }
    }

    /// Back and forth: builds up, swings, dies away, then hops off with a little leap.
    func updateTreeSwing(_ c: Creature, _ dt: Double) {
        guard var sw = c.treeSwing, let tree = bonsaiPlacements.first(where: { $0.project == sw.project }), let rope = tree.swing else {
            c.treeSwing = nil; c.set(.airborne); return
        }
        let before = c.pos
        let angle = treeSwingAngle(c)
        let seat = Vec2(rope.top.x + sin(angle) * rope.length, rope.top.y - cos(angle) * rope.length)
        c.pos += (seat - c.pos) * min(1, c.animTime / 0.35)                         // climbs on, no jump
        c.vel = .zero
        sw.phase += dt * min(4.6, (900 / rope.length).squareRoot())
        c.treeSwing = sw
        if clock >= sw.until, abs(angle) < 0.06 {
            let away: Double = rope.top.x >= tree.base.x ? 1 : -1
            c.treeSwing = nil
            c.vel = Vec2(away * 60 + (c.pos.x - before.x), 190)
            c.set(.airborne)
        }
    }

    /// The swing's angle for its rider, in radians (0 hanging straight down).
    public func treeSwingAngle(_ c: Creature) -> Double {
        guard let sw = c.treeSwing else { return 0 }
        let size = 0.42 * min(1, c.animTime / 2.5) * min(1, max(0.12, (sw.until - clock) / 2))
        return sin(sw.phase) * size
    }

    /// Who's on this tree's swing.
    public func swinger(on project: String) -> Creature? { creatures.first { $0.treeSwing?.project == project } }
}

extension TreeChore {
    /// The name the brain knows it by.
    var name: String {
        switch self {
        case .water: return "waterTree"
        case .prune: return "pruneTree"
        case .shake: return "shakeTree"
        case .hug: return "hugTree"
        case .read: return "readUnderTree"
        case .nap: return "napUnderTree"
        case .swing: return "treeSwing"
        case .lounge: return "loungeInTree"
        case .dangle: return "dangleFromTree"
        case .lookout: return "treeLookout"
        case .hide: return "hideInTree"
        }
    }
}
