import Foundation

/// Where an AI's text box sits in its window. The Gremlet helping that AI works up on the box's top edge for as long
/// as the AI does, and wanders off once it's done.
///
/// Measured from the window's bottom-left corner, because a chat's text box stays by the bottom of its window.
public struct TextBox: Equatable, Sendable {
    /// Points from the window's left edge.
    public var minX: Double, maxX: Double
    /// Height of the box's top edge above the window's bottom.
    public var up: Double
    /// Below this window width the chat apps fold their sidebar away and the text box runs from the left edge.
    public static let narrow = 900.0
    /// Read from the app itself, not guessed from its usual layout.
    public var known: Bool
    public init(minX: Double, maxX: Double, up: Double, known: Bool = false) { self.minX = minX; self.maxX = maxX; self.up = up; self.known = known }
}

/// You put a working Gremlet down somewhere in its AI's window: that's where it should sit.
public struct TaughtBox: Equatable, Sendable {
    public let window: Int
    public let box: TextBox
}

extension World {
    /// The perch on a text box holds only the Gremlet working there, so nobody else covers what you're typing at.
    static let textBoxOwnerBase = -498_000
    static func textBoxOwner(_ creatureID: Int) -> Int { textBoxOwnerBase - creatureID }
    public static func isTextBoxOwner(_ o: Int?) -> Bool { guard let o else { return false }; return o <= textBoxOwnerBase && o > shelfOwnerBase }
    /// Room for the window box beside each Gremlet, and how many fit on one text box.
    static let textBoxSpacing = 190.0
    static let textBoxWorkers = 2

    /// Whether this Gremlet is up on its AI's text box.
    public func isOnTextBox(_ c: Creature) -> Bool { c.groundOwner == World.textBoxOwner(c.id) }

    /// The box's top edge in global points, whatever is in front of it.
    func textBoxEdge(_ windowID: Int) -> (minX: Double, maxX: Double, y: Double)? {
        guard let w = windows[windowID], let b = easedBoxes[windowID] ?? textBoxes[windowID] else { return nil }
        return (w.minX + b.minX, min(w.maxX, w.minX + b.maxX), w.minY + b.up)
    }

    /// The perch for this job: the clear part of the text box's top edge. Nil when there's no box to sit on, it's
    /// covered by another window, it's full, or an app is full screen.
    func textBoxPerch(_ j: Job, workerID: Int) -> Surface? {
        guard j.kind == .claude, j.phase != .leaving, let id = j.windowID else { return nil }
        let place = textBoxPlace(id, workerID)
        guard place < World.textBoxWorkers, let (y, s) = textBoxTop(id) else { return nil }
        guard s.width - Double(place) * World.textBoxSpacing >= 180 else { return nil }
        return Surface(ownerID: World.textBoxOwner(workerID), kind: .windowLedge, y: y, minX: s.lo, maxX: s.hi)
    }

    /// The clear part of a text box's top edge, whoever is on it.
    func textBoxTop(_ id: Int) -> (y: Double, span: Span)? {
        guard !compact, let w = windows[id], let e = textBoxEdge(id),
              e.y > w.minY + 20, e.y + 70 < w.maxY,
              let scr = screens.first(where: { e.y >= $0.minY && e.y < $0.maxY && w.midX >= $0.minX && w.midX < $0.maxX }) else { return nil }
        var spans = [Span(max(e.minX, scr.minX + 4), min(e.maxX, scr.maxX - 4))]
        for front in windowOrder.prefix(while: { $0 != id }).compactMap({ windows[$0] }) where front.minY < e.y + 60 && front.maxY > e.y - 4 {
            spans = Span.subtract(spans, Span(front.minX, front.maxX))
        }
        return spans.max(by: { $0.width < $1.width }).map { (e.y, $0) }
    }

    /// First come sits at the right-hand end, the next one further along.
    func textBoxPlace(_ window: Int, _ workerID: Int) -> Int {
        creatures.filter { $0.job?.kind == .claude && $0.job?.windowID == window && $0.job?.phase != .leaving }
            .sorted { ($0.job!.started, $0.id) < ($1.job!.started, $1.id) }.firstIndex { $0.id == workerID } ?? 0
    }

    /// The stretch of text box this Gremlet is on, if it is.
    public func textBoxPerch(for c: Creature) -> Surface? {
        guard isOnTextBox(c), let j = c.job else { return nil }
        return textBoxPerch(j, workerID: c.id)
    }

    /// Where it stands: near the right-hand end, its window box on the left of it.
    func textBoxStand(_ j: Job, workerID: Int) -> Vec2? {
        guard j.windowID == nil || j.windowID != typingWindow, let p = textBoxPerch(j, workerID: workerID), let id = j.windowID else { return nil }
        return Vec2(p.maxX - Double(textBoxPlace(id, workerID)) * World.textBoxSpacing - 42, p.y)
    }

    // MARK: While you type

    /// Where your words are going, while you're writing them: everything over it goes see-through.
    public var typingZone: Rect? { typingStage == .paused ? nil : typingArea }

    /// Just the chat box itself, while you're typing in it: the moss opens up here and stays everywhere else.
    public var chatBoxZone: Rect? {
        guard let z = typingZone, let id = typingWindow, let w = windows[id], let b = textBoxes[id] else { return nil }
        if b.known { return Rect(x: w.minX + b.minX - 10, y: w.minY - 22, w: b.maxX - b.minX + 20, h: b.up + 48) }   // (from just under the window: moss roots there)
        // (Only a guess: as wide as the text could be, and up with every line you write.)
        let lines = (Double(typedKeys) * 7.5 / max(200, b.maxX - b.minX)).rounded(.down)
        return Rect(x: z.minX, y: w.minY - 22, w: z.w, h: min(z.h, b.up + 26 + lines * 21) + 22)
    }

    /// The text box your message is in, with room for it to grow upwards.
    var typingArea: Rect? {
        guard !compact, let id = typingWindow, let w = windows[id], let b = textBoxes[id] else { return nil }
        var lo = b.minX - 30, hi = b.maxX + 30, room = 90.0
        if !b.known {
            // Only a guess: wider than the stretch a Gremlet sits on. A small window has no sidebar, so the text can
            // start at its very edge.
            lo = w.w < TextBox.narrow ? 0 : min(lo, w.w * 0.22)
            hi = max(hi, w.w * (w.w < TextBox.narrow ? 1 : 0.88))
            // A long message pushes the top of the box up a line at a time.
            room = max(240, Double(typedKeys) * 7.5 / max(200, b.maxX - b.minX) * 21 + 80)
        }
        let x0 = max(w.minX, w.minX + lo), x1 = min(w.maxX, w.minX + hi)
        return Rect(x: x0, y: w.minY, w: x1 - x0, h: min(w.h * (b.known ? 1 : 0.85), b.up + room))
    }

    /// Whether this Gremlet is in front of what you're typing.
    public func isOverTyping(_ c: Creature) -> Bool { typingZone.map { over(c, $0) } ?? false }

    private func over(_ c: Creature, _ z: Rect) -> Bool {
         c.pos.x + c.size.x * 0.4 > z.minX && c.pos.x - c.size.x * 0.4 < z.maxX && c.pos.y + c.size.y > z.minY && c.pos.y < z.maxY
    }

    /// Where a helper waits while you type: on the floor just past the end of the text, on the roomier side. Nil when
    /// there's no room on either (it goes see-through instead).
    func typingAside(_ c: Creature) -> Vec2? {
        guard let z = typingArea, let floor = floorBelow(c.pos.x) else { return nil }
        let left = z.minX - floor.minX, right = floor.maxX - z.maxX, need = c.size.x * 0.8
        guard max(left, right) >= need else { return nil }
        let first = left >= right ? -1.0 : 1.0
        // A second helper waits next to the first.
        let place = Double(creatures.filter { $0.job?.kind == .claude && $0.job?.windowID == typingWindow && $0.id < c.id }.count)
        let step = min(place * 80, max(0, max(left, right) - need))
        return Vec2(first < 0 ? z.minX - c.size.x * 0.5 - step : z.maxX + c.size.x * 0.5 + step, floor.y)
    }

    /// You started typing where this helper is: it hops aside and watches until you're done. True while it does.
    func stepAsideForTyping(_ c: Creature, _ j: Job) -> Bool {
        guard j.kind == .claude, let id = j.windowID, id == typingWindow, typingStage != .glance, let z = typingArea else { return false }
        let inTheWay = over(c, z) || isOnTextBox(c)
        if j.phase == .finished {
            guard isOnTextBox(c) else { return false }
            endJob(c.id); return true
        }
        guard j.phase == .working || j.phase == .travel else { return false }
        if j.phase == .working, !inTheWay { return false }
        if j.phase == .working { j.phase = .travel; j.spot = nil; j.spotWindow = nil; j.shelfSide = nil }
        j.started = clock
        guard let to = typingAside(c) else { return !isOnTextBox(c) ? wait(c) : false }
        if inTheWay {
            startFloat(c, to: to, ride: .dandelion)
            return true
        }
        return wait(c)
    }

    private func wait(_ c: Creature) -> Bool {
        if c.activity != .idle || c.timer <= 0 {
            if let z = typingArea { c.facing = z.midX > c.pos.x ? 1 : -1 }
            c.idleVariant = rng.chance(0.5) ? "sit" : rng.chance(0.6) ? "look" : "idle"
            c.set(.idle, duration: rng.range(2, 4))
        }
        return true
    }

    /// Anyone else pottering about in front of your text strolls on out of it. Nil when it isn't in the way.
    func wayOutOfTyping(_ c: Creature) -> Double? {
        guard typingStage == .writing, c.job == nil, let z = typingZone, over(c, z), let s = supportingSurface(for: c) else { return nil }
        let half = c.size.x * 0.5 + 10
        let outs = [z.minX - half, z.maxX + half].filter { $0 > s.minX + 8 && $0 < s.maxX - 8 }
        return outs.min { abs($0 - c.pos.x) < abs($1 - c.pos.x) }
    }

    /// The box grows as you type and moves with its window: whoever sits on it goes along, smoothly.
    func carryOnTextBoxes(_ dt: Double) {
        easedBoxes = easedBoxes.filter { textBoxes[$0.key] != nil && windows[$0.key] != nil }
        for (id, want) in textBoxes where windows[id] != nil {
            guard var b = easedBoxes[id], abs(b.up - want.up) < 200 else { easedBoxes[id] = want; continue }
            let k = min(1, dt * 9)
            b.up += abs(want.up - b.up) < 0.5 ? want.up - b.up : (want.up - b.up) * k
            b.minX = want.minX
            b.maxX += abs(want.maxX - b.maxX) < 0.5 ? want.maxX - b.maxX : (want.maxX - b.maxX) * k
            easedBoxes[id] = b
        }
        for c in creatures {
            guard let j = c.job else { continue }
            // Along with the box itself; if its place on the box changed, it walks over.
            let p = j.windowID.flatMap { textBoxEdge($0) }.map { Vec2($0.maxX, $0.y) }
            if let p, let last = j.lastTextBox, isOnTextBox(c) {
                let d = p - last
                c.pos += d
                for r in creatures where r.groundOwner == c.carrierOwnerID { r.pos += d }
            }
            j.lastTextBox = p
            if p != nil, isOnTextBox(c), j.phase != .travel {
                // (Its planter stays at its usual spot while it strolls.)
                j.spot = Vec2((textBoxStand(j, workerID: c.id)?.x ?? c.pos.x) + j.propSide * c.size.x * 0.85, c.pos.y)
            }
        }
    }

    /// The AI is done: off the text box and away, to another window's top or somewhere else along the floor.
    func leaveTextBox(_ c: Creature, _ j: Job) {
        j.phase = .leaving
        summarySigns[c.id] = nil   // (it would hang across the leaf it floats off under)
        if j.finishedAt == nil { j.finishedAt = clock }
        let tops = surfaces.filter { $0.kind == .windowTop && $0.ownerID != j.windowID && $0.width >= 140 && !widgetIDs.contains($0.ownerID) }
        var target: Vec2?
        if !tops.isEmpty, rng.chance(0.65) {
            let s = tops[Int(rng.next() % UInt64(tops.count))]
            target = Vec2(rng.range(s.minX + 40, s.maxX - 40), s.y)
        }
        if target == nil, let floor = floorBelow(c.pos.x) {
            let away: Double = c.pos.x - floor.minX > floor.maxX - c.pos.x ? -1 : 1
            target = Vec2((c.pos.x + away * rng.range(260, 620)).clamped(floor.minX + 40, max(floor.minX + 41, floor.maxX - 40)), floor.y)
        }
        startFloat(c, to: target ?? c.pos, ride: Ride.down[Int(rng.next() % UInt64(Ride.down.count))])
    }

    /// You set it down gently inside its AI's window: remember the height as the place to sit.
    func learnTextBox(_ c: Creature) {
        guard !compact, let j = c.job, j.kind == .claude, let id = j.windowID, let w = windows[id], c.vel.length < 260,
              c.pos.x > w.minX + 30, c.pos.x < w.maxX - 30 else { return }
        let up = c.pos.y - w.minY
        guard up > 24, up < w.h * 0.6 else { return }
        if let e = textBoxEdge(id), abs(e.y - c.pos.y) < 10, c.pos.x > e.minX, c.pos.x < e.maxX { return }   // back where it was
        // Always wide enough to sit on with its window box, even right by the window's left edge.
        let x = c.pos.x - w.minX, lo = max(8, x - 260)
        taughtBoxes.append(TaughtBox(window: id, box: TextBox(minX: lo, maxX: min(w.w - 8, max(x + 42, lo + 180)), up: up)))
    }

    public func drainTaughtBoxes() -> [TaughtBox] {
        defer { taughtBoxes.removeAll() }
        return taughtBoxes
    }
}
