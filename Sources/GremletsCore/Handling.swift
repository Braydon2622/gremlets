import Foundation

/// How a Gremlet feels in your hand: it swings behind the pointer when you carry it, somersaults when you throw it,
/// perks up when you hover over it, and leans into being petted. Only how it looks: where it is stays with the pointer
/// while you hold it, and with the physics after that.

/// A somersault after a good throw: whole turns, done just before it lands, so it comes down on its feet.
struct Tumble {
    var turn: Double, length: Double, t = 0.0
    var angle: Double { turn * (1 - pow(1 - min(1, t / length), 1.5)) }
}

extension World {
    static let maxTilt = 14.0 * .pi / 180
    /// Thrown faster than this (points a second), it tumbles.
    static let tumbleSpeed = 700.0
    /// Rubbing distances: it leans in, its eyes close, and that's a pet.
    static let petLean = 80.0, petBliss = 150.0, petFull = 220.0

    /// The spring in its body: trailing behind the pointer, leaning in to a rub, and back upright.
    func updateSway(_ c: Creature, _ dt: Double) {
        guard !gentle else { c.tilt = 0; c.tiltSpeed = 0; c.tumble = nil; return }
        if var t = c.tumble {
            t.t += dt
            c.tumble = c.activity == .airborne && t.t < t.length ? t : nil
            // Came down (or was caught) before it was all the way round: the spring takes it the short way up.
            if c.activity != .airborne { c.tilt += t.angle.remainder(dividingBy: 2 * .pi) }
        }
        var target = 0.0
        if c.activity == .dragged {
            if dt > 0 { c.heldSpeed += ((c.pos.x - c.heldX) / dt - c.heldSpeed) * min(1, dt * 14) }
            c.heldX = c.pos.x
            target = -(c.heldSpeed / 700).clamped(-1, 1) * World.maxTilt
        } else if c.activity == .idle, c.petAmount > World.petLean, let cur = cursor {
            target = cur.x > c.pos.x ? -0.09 : 0.09
        }
        if abs(c.tilt - target) < 0.004, abs(c.tiltSpeed) < 0.04 { c.tilt = target; c.tiltSpeed = 0; return }
        let steps = max(1, Int((dt * 120).rounded(.up))), h = dt / Double(steps)
        for _ in 0..<steps {
            c.tiltSpeed += ((target - c.tilt) * 324 - c.tiltSpeed * 21.6) * h   // back upright in about 0.35 s
            c.tilt += c.tiltSpeed * h
        }
    }

    /// Sends it somersaulting if it was thrown hard enough and has the time to come all the way round.
    func startTumble(_ c: Creature) {
        guard !gentle, c.vel.length > World.tumbleSpeed else { return }
        let air = flightTime(c)
        guard air >= 0.3 else { return }
        let way = abs(c.vel.x) > 30 ? c.vel.x : c.facing
        c.tumble = Tumble(turn: (way > 0 ? -2 : 2) * .pi * (air / 0.65).rounded().clamped(1, 3), length: air * 0.95)
    }

    /// How long until something thrown from here, at the speed it has, lands.
    func flightTime(_ c: Creature) -> Double {
        let tops = allSurfaces(excluding: c), (lo, hi) = wallsAhead(c, atY: c.pos.y), dt = 1.0 / 60
        let roof = screen(containingX: c.pos.x, y: c.pos.y).map { highest(c, $0) } ?? .infinity
        var p = c.pos, v = c.vel, t = 0.0
        while t < 4 {
            v.y = max(v.y - gravity * dt, -maxFallSpeed)
            var n = p + v * dt
            if n.x < lo || n.x > hi { n.x = n.x.clamped(lo, hi); v.x *= -0.45 }
            if n.y > roof { n.y = roof; v.y = min(v.y, 0) * 0.3 }
            t += dt
            if v.y <= 0, tops.contains(where: { p.y >= $0.y - 0.5 && n.y <= $0.y && $0.supports(x: n.x) }) { return t }
            p = n
        }
        return t
    }

    /// The pointer resting on one that's doing nothing: it notices. Never while you type.
    func updateHovers(_ dt: Double) {
        let on = compact || youAreTyping ? nil : cursor.flatMap { creature(at: $0) }
        for c in creatures {
            c.perk = max(0, c.perk - dt)
            if c.petAmount > 0, clock - c.rubbedAt > 0.8 { c.petAmount = max(0, c.petAmount - 160 * dt) }
            guard c === on else { if c.hoverTime > 0 { c.awayTime += dt; if c.awayTime > 0.25 { c.hoverTime = 0 } }; continue }
            let before = c.hoverTime
            c.hoverTime += dt; c.awayTime = 0
            guard c.activity == .idle, c.job == nil, isFree(c) else { continue }
            if before < 0.15, c.hoverTime >= 0.15, clock - c.perkedAt > 2.5 { c.perkedAt = clock; c.perk = Creature.perkTime }
            // It stays put for you a while.
            if c.hoverTime >= 0.15, c.hoverTime < 8 { c.timer = max(c.timer, 0.8) }
        }
    }

    /// Turns to look at the pointer, once it's clearly to one side and has stayed there a moment.
    func faceCursorIfNear(_ c: Creature, _ dt: Double) {
        guard let cur = cursor else { c.glance = 0; return }
        let dx = cur.x - c.pos.x, side = dx > 0 ? 1.0 : -1.0
        guard abs(dx) > 24, abs(dx) < 260, abs(cur.y - (c.pos.y + c.size.y / 2)) < 180, side != c.facing else { c.glance = 0; return }
        c.glance += dt
        guard c.glance >= 0.25, clock - c.glancedAt >= 0.8 else { return }
        c.glance = 0; c.glancedAt = clock
        c.facing = side
    }
}

#if DEBUG
extension World {
    /// Test builds only: one Gremlet set down on the floor with nothing to do (or asleep, or about to do `doing`).
    public func filmReady(_ c: Creature, asleep: Bool, doing: String) {
        endSocial(c); endPlay(c)
        c.homeUntil = nil; c.homeHouse = nil; c.expedition = nil; c.mossTask = nil; c.groveTask = nil; c.carrying = nil; c.targetX = nil; c.climb = nil; c.treePerch = nil; c.zip = nil; c.tumble = nil
        c.petAmount = 0; c.hoverTime = 0; c.perkedAt = -10; c.soothedAt = -10; c.startleCooldown = 60
        if doing != "water" || c.groundOwner != nil, let s = screens.first {
            let spot = doing == "water" ? surfaces.filter { $0.kind == .windowTop && $0.width > 200 }.max { $0.width < $1.width } : nil
            c.pos = spot.map { Vec2($0.minX + 90, $0.y) } ?? Vec2(s.minX + s.w * (doing == "turn" ? 0.62 : 0.42), s.minY)
            c.groundOwner = spot?.ownerID ?? -1
            c.vel = .zero
            if let spot, let b = bed(spot.ownerID) { startMossTask(c, .water(window: spot.ownerID, offset: spot.minX + 130 - b.minX), walkTo: spot.minX + 110); return }
        }
        c.set(asleep ? .sleep : .idle, duration: 60)
        if doing == "fly" { startFlight(c) }
    }
}
#endif
