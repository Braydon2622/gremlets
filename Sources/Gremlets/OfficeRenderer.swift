// Back Office only: left out of public builds (scripts/bundle.sh --public).
#if !PUBLIC_BUILD
import AppKit
import GremletsCore

/// The Back Office building (BACK-OFFICE.md), standing on the floor in the bottom-right corner of the main screen:
/// two floors and a mossy roof, one room per source (OfficeArt draws it). Events come alive in their own room: a
/// train car rolls into the station with each sale (and back out for a return), the fish swim (sleepy when a bot's
/// paused, murky water on an error), a pigeon flies in with each letter and the mailbox flag goes up, crates ride the
/// factory's belt to the stamp (or a puff of smoke), and the Workshop's workers sit at their desks while Claude thinks.
/// A small card shows each event over the roof; resting the pointer on the building shows today at a glance. Hidden
/// in full screen.
final class OfficeRenderer {
    unowned let overlay: OverlayController
    let world: World
    let office: Office
    var visible: () -> Bool = { true }
    /// 1.62 = 10% smaller again (Braydon, Nov 11). Hovering grows it a little (`zoom`), to see inside.
    static let baseK = 1.62, zoomK = 1.32
    private var zoomU = 0.0, zoomTarget = 0.0, zoomLast = CACurrentMediaTime()
    var k: Double { Self.baseK * (1 + (Self.zoomK - 1) * (zoomU * zoomU * (3 - 2 * zoomU))) }
    /// True while the hover zoom is moving (the app ticks faster for it).
    var animating: Bool { zoomU != zoomTarget }
    private var layer: CALayer?
    private var glows: [CAGradientLayer] = []
    private var card: CALayer?
    private var cardUntil = 0.0
    private var summary: CALayer?
    private var summaryKey = ""
    private var hoverSince: Double?
    private var key = ""
    // Animations (CACurrentMediaTime-based).
    private var car: (returning: Bool, t0: Double)?
    private var pigeon: Double?
    private var crates: [(ok: Bool, t0: Double)] = []
    private var factoryFailAt = -1e9
    private var nextSmoke = 0.0
    private var lap: (pnl: Double, t0: Double)?
    private var cloud: CALayer?
    private var cloudKey = -1
    private var nextDrop = 0.0
    private var paradeUntil = 0.0
    /// `gremlet office rain`: the red-day cloud for 20 seconds.
    var previewRainUntil = 0.0
    static let lapSeconds = 3.0, laps = 2.0

    init(overlay: OverlayController, world: World, office: Office) { self.overlay = overlay; self.world = world; self.office = office }

    /// Where it stands (global): the bottom-left of the building.
    var spot: Vec2? {
        guard let s = world.screens.first, !world.compact else { return nil }
        return Vec2(s.maxX - Double(OfficeArt.width) * k - 14, s.minY)
    }
    /// The office's growth stage (0...5), from the app.
    var level: () -> Int = { 0 }
    var rect: Rect? { spot.map { Rect(x: $0.x, y: $0.y, w: Double(OfficeArt.width) * k, h: Double(OfficeArt.height) * k) } }

    private func local(_ p: Vec2) -> (Int, CGPoint)? {
        let refs = overlay.screenRefs
        guard !refs.isEmpty else { return nil }
        let si = overlay.screenIndexFor(p)
        let o = refs[si].frame.origin
        return (si, CGPoint(x: p.x - o.x, y: p.y - o.y))
    }

    private func attach(_ l: CALayer, _ si: Int) {
        let refs = overlay.screenRefs
        guard si < refs.count else { return }
        if l.superlayer !== refs[si].root { l.removeFromSuperlayer(); refs[si].root.addSublayer(l) }
        l.contentsScale = refs[si].scale
    }

    private var roofs: [Surface] = []
    /// The roofs the Gremlets can stand on (global): the main roof and the notice board's.
    private func updateRoofs(_ p: Vec2?) {
        var r: [Surface] = []
        if let p {
            let y0 = p.y - 2
            r.append(Surface(ownerID: World.officeRoofOwner, kind: .plant, y: y0 + 68 * k, minX: p.x + 9 * k, maxX: p.x + 110 * k))
            if office.liveRooms.contains(.board) { r.append(Surface(ownerID: World.officeBoardOwner, kind: .plant, y: y0 + 41 * k, minX: p.x + 121 * k, maxX: p.x + 136 * k)) }
        }
        if r != roofs { roofs = r; world.setOfficeRoofs(r) }
    }

    private func hide() {
        updateRoofs(nil)
        layer?.removeFromSuperlayer(); layer = nil
        cloud?.removeFromSuperlayer(); cloud = nil
        for g in glows { g.removeFromSuperlayer() }
        glows = []
        card?.removeFromSuperlayer(); card = nil
        summary?.removeFromSuperlayer(); summary = nil
    }

    /// The scene right now (also used by the big Back Office window).
    func scene(now: Double = Date().timeIntervalSince1970, t: Double = CACurrentMediaTime()) -> OfficeScene {
        var s = OfficeScene(rooms: office.liveRooms, t: t, night: world.isNight)
        s.dormant = office.rooms.subtracting(office.liveRooms)
        s.workers = min(3, office.workersAtDesks)
        s.lantern = office.lanternOn(.workshop, now: now)
        s.flag = office.flagUp(now: now)
        let r = office.report(now: now)
        s.cargo = max(0, r.sales - r.returns)
        s.signalRed = office.signalOn(now: now)
        if let c = car {
            let u = min(1, (t - c.t0) / 3)
            s.car = c.returning ? (x: 40 - 52 * u, returning: true) : (x: -12 + 52 * u, returning: false)   // in from the left, through the tunnel
            if t - c.t0 > (c.returning ? 3 : 5) { car = nil }
        }
        s.fish = office.fish.values.sorted { $0.name < $1.name }
        s.letters = office.letters.count; s.unread = office.unreadLetters
        if let p = pigeon { let u = (t - p) / 2.5; if u >= 1 { pigeon = nil } else { s.pigeon = u } }
        s.crates = crates.map { (x: 76 + 32 * min(1, (t - $0.t0) / 5), ok: $0.ok) }
        crates.removeAll { t - $0.t0 > 7 }
        s.factoryLantern = office.lanternOn(.factory, now: now) || t - factoryFailAt < 60
        s.notes = office.notes.map(\.reminder)
        if let l = lap {
            let u = (t - l.t0) / Self.lapSeconds
            if u >= Self.laps { lap = office.nextLap().map { ($0, t) } } else { s.racer = (u.truncatingRemainder(dividingBy: 1), l.pnl >= 0) }
        }
        s.farmGreen = r.farmTrades > 0 && r.farmPnl > 0
        s.farmHealthy = office.farmHealthy
        s.rain = office.badDay(now: now) || t < previewRainUntil
        s.level = level()
        return s
    }

    func render() {
        // The hover zoom eases in and out (about a fifth of a second).
        let tz = CACurrentMediaTime()
        zoomTarget = hoverSince != nil ? 1 : 0
        let step = min(0.1, tz - zoomLast) * 5; zoomLast = tz
        zoomU = zoomTarget > zoomU ? min(zoomTarget, zoomU + step) : max(zoomTarget, zoomU - step)
        guard visible(), let p = spot, let (si, pt) = local(p) else { hide(); return }
        updateRoofs(p)
        let t = CACurrentMediaTime(), now = Date().timeIntervalSince1970
        let l = layer ?? {
            let l = CALayer(); l.magnificationFilter = .nearest; l.anchorPoint = .zero; l.zPosition = 1.31   // in front of the floor moss
            l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
            return l
        }()
        attach(l, si)
        // Redrawn a few times a second while anything moves (the fish always do), otherwise only on a change.
        let s = scene(now: now, t: t)
        // Busy rooms redraw 8 times a second; just the fish (or rain) 4 (CPU).
        let busy = s.racer != nil || s.car != nil || s.pigeon != nil || !s.crates.isEmpty || hoverSince != nil
        let moving = busy || !s.fish.isEmpty || s.rain || s.workers > 0
        let key = moving ? "m\(Int(t * (busy ? 8 : 4)))" : "\(s.workers)\(s.lantern)\(s.flag)\(s.cargo)\(s.signalRed)\(s.letters)\(s.unread)\(s.night)\(s.rooms.count)\(s.factoryLantern)\(s.farmGreen)\(s.farmHealthy)\(s.level)"
        if key != self.key {
            l.contents = OfficeArt.building(s)
            self.key = key
        }
        l.bounds = CGRect(x: 0, y: 0, width: Double(OfficeArt.width) * k, height: Double(OfficeArt.height) * k)
        l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 2)
        layer = l
        // The lanterns' glow: the Workshop's, and the Factory's after a failed run.
        let spots: [(Bool, Double, Double)] = [(s.lantern && s.rooms.contains(.workshop), 37, 42), (s.factoryLantern && s.rooms.contains(.factory), 75, 17)]
        while glows.count < spots.count {
            let g = CAGradientLayer(); g.type = .radial; g.zPosition = 1.305
            g.colors = [NSColor(red: 1, green: 0.82, blue: 0.42, alpha: 0.5).cgColor, NSColor(red: 1, green: 0.75, blue: 0.3, alpha: 0).cgColor]
            g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
            g.bounds = CGRect(x: 0, y: 0, width: 56, height: 56)
            g.actions = ["position": NSNull(), "opacity": NSNull(), "hidden": NSNull()]
            glows.append(g)
        }
        for (i, (on, ax, ay)) in spots.enumerated() {
            let g = glows[i]; attach(g, si)
            g.isHidden = !on
            g.position = CGPoint(x: pt.x + ax * k, y: pt.y + ay * k)
            g.opacity = Float(0.8 + 0.2 * sin(t * 5 + Double(i)))
        }
        // A red day: a storm cloud over the roof, raining on it.
        if s.rain {
            let c = cloud ?? {
                let c = CALayer(); c.magnificationFilter = .nearest; c.anchorPoint = CGPoint(x: 0.5, y: 0); c.zPosition = 1.32
                c.actions = ["position": NSNull(), "contents": NSNull(), "bounds": NSNull()]
                return c
            }()
            attach(c, si)
            let ck = Int(t * 4)
            if ck != cloudKey { let img = OfficeArt.cloud(t); c.contents = img; c.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * k * 1.4, height: Double(img.height) * k * 1.4); cloudKey = ck }
            c.position = CGPoint(x: pt.x + 60 * k, y: pt.y + 84 * k)
            cloud = c
            if t >= nextDrop {
                nextDrop = t + 0.18
                let x = pt.x + Double.random(in: 22...100) * k
                overlay.burst([Effects.rain], si: si, at: CGPoint(x: x, y: pt.y + 86 * k), count: 1, dx: -3...0, dy: (-20 * k)...(-16 * k), duration: 0.55)
            }
        } else if let c = cloud { c.removeFromSuperlayer(); cloud = nil }
        // Chimney smoke now and then while the factory's on.
        if s.rooms.contains(.factory), t >= nextSmoke {
            nextSmoke = t + (s.crates.isEmpty ? 4 : 1.2)
            overlay.burst([Effects.dust], si: si, at: CGPoint(x: pt.x + 110 * k, y: pt.y + 72 * k), count: 1, dx: -4...10, dy: 14...30, duration: 2.0)
        }
        // A crate reaching the stamp: a sparkle, or a puff of smoke for a failed run.
        for c in crates where t - c.t0 >= 5 && t - c.t0 < 5 + 1.0 / 30 + 0.02 {
            overlay.burst(c.ok ? [Effects.sparkle] : [Effects.dust], si: si, at: CGPoint(x: pt.x + 110 * k, y: pt.y + 16 * k), count: c.ok ? 2 : 4, dx: -8...8, dy: 4...20, duration: 0.9)
        }
        // The event card over the roof, kept on the screen.
        if let c = card {
            attach(c, si)
            let half = c.bounds.width / 2, sw = overlay.screenRefs[si].frame.width
            c.position = CGPoint(x: min(max(pt.x + 60 * k, half + 6), sw - half - 6), y: pt.y + 80 * k)
            if t > cardUntil { c.removeFromSuperlayer(); card = nil; paradeUntil = 0 }
        }
        hover(si: si, pt: pt, now: now, t: t)
    }

    /// Resting the pointer on the building: today at a glance (the letters count as read once seen).
    private func hover(si: Int, pt: CGPoint, now: Double, t: Double) {
        guard let cur = world.cursor, let r = rect, r.contains(cur) else {
            hoverSince = nil
            if let s = summary { s.removeFromSuperlayer(); summary = nil; summaryKey = "" }
            return
        }
        if hoverSince == nil { hoverSince = t }
        guard t - (hoverSince ?? t) > 0.35 else { return }
        let rep = office.report(now: now)
        let sk = "\(rep)\(office.letters.count)\(office.unreadLetters)\(office.notes.count)"
        let scale = overlay.screenRefs[si].scale
        if summary == nil || sk != summaryKey, let img = OfficeArt.summary(rep, letters: office.letters, board: office.notes, rooms: office.liveRooms, scale: scale) {
            let c = summary ?? CALayer()
            c.zPosition = 1.61; c.anchorPoint = CGPoint(x: 1, y: 0); c.actions = ["position": NSNull(), "contents": NSNull(), "bounds": NSNull()]
            c.contents = img
            c.bounds = CGRect(x: 0, y: 0, width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
            summary = c; summaryKey = sk
        }
        if let c = summary { attach(c, si); c.position = CGPoint(x: pt.x + Double(OfficeArt.width) * k, y: pt.y + Double(OfficeArt.height) * k + 6) }
        card?.removeFromSuperlayer(); card = nil
        if t - (hoverSince ?? t) > 2, office.unreadLetters > 0 { office.readLetters() }
    }

    /// Acts out what the office decided about an event, in its room.
    func show(_ r: OfficeReaction) {
        let t = CACurrentMediaTime()
        let e = r.event
        let room: OfficeRoom?
        switch r { case .animate(let x, _), .sparkle(let x, _), .lantern(let x, _), .urgent(let x, _): room = x }
        switch room {
        case .railroad: if let dir = office.nextTrain() { car = (dir < 0, t) }
        case .postOffice: pigeon = t
        case .farm: if lap == nil, let p = office.nextLap() { lap = (p, t) }
        case .factory:
            if let ok = office.nextCrate() { crates.append((ok, t)); if !ok { factoryFailAt = t + 5 } }
        default: break
        }
        guard visible(), let p = spot, let (si, pt) = local(p) else { return }
        switch r {
        case .animate: break
        case .sparkle:
            let at: CGPoint
            switch room {
            case .railroad: at = CGPoint(x: pt.x + 38 * k, y: pt.y + 16 * k)
            case .aquarium: at = CGPoint(x: pt.x + 60 * k, y: pt.y + 50 * k)
            case .factory: at = CGPoint(x: pt.x + 96 * k, y: pt.y + 16 * k)
            case .postOffice: at = CGPoint(x: pt.x + 100 * k, y: pt.y + 50 * k)
            case .board: at = CGPoint(x: pt.x + 129 * k, y: pt.y + 30 * k)
            case .farm: at = CGPoint(x: pt.x + 51 * k, y: pt.y + 74 * k)
            default: at = CGPoint(x: pt.x + 20 * k, y: pt.y + 50 * k)
            }
            overlay.burst([Effects.sparkle, Effects.smallStar], si: si, at: at, count: 6, dx: -30...30, dy: 4...30, duration: 1.0, stagger: 0.08)
        case .lantern, .urgent: break
        }
        if room == .aquarium { overlay.burst([Effects.dust], si: si, at: CGPoint(x: pt.x + 60 * k, y: pt.y + 40 * k), count: 3, dx: -10...10, dy: 6...24, duration: 1.0, stagger: 0.15) }
        showCard(e, si: si)
    }

    /// Which part of the building is at a point (global): the post office, the notice board, or the rest.
    enum Spot { case postOffice, board, building }
    func spot(at p: Vec2) -> Spot? {
        guard visible(), let r = rect, r.contains(p) else { return nil }
        let ax = (p.x - r.x) / k, ay = (p.y - r.y) / k
        if ax >= 120 { return office.liveRooms.contains(.board) ? .board : .building }
        if ax >= 80, ay >= 32, ay < 60, office.liveRooms.contains(.postOffice) { return .postOffice }
        return .building
    }

    /// "While you were busy": a big card over the building for a while (the quiet-hours parade).
    func showParade(_ lines: [(String, String?)], dots: [OfficeEvent.Severity]) {
        guard visible(), let p = spot, let (si, _) = local(p) else { return }
        let scale = overlay.screenRefs[si].scale
        guard let img = OfficeArt.paper(lines: lines, dots: dots, header: "While you were busy", scale: scale, maxWidth: 320) else { return }
        card?.removeFromSuperlayer()
        let c = CALayer(); c.zPosition = 1.6; c.anchorPoint = CGPoint(x: 0.5, y: 0)
        c.contents = img
        c.bounds = CGRect(x: 0, y: 0, width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        c.actions = ["position": NSNull()]
        let a = CABasicAnimation(keyPath: "transform.scale"); a.fromValue = 0.6; a.toValue = 1; a.duration = 0.35; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        c.add(a, forKey: "in")
        card = c
        cardUntil = CACurrentMediaTime() + 14
        paradeUntil = cardUntil
    }

    /// `gremlet office lap [pnl]`: a car round the track (nothing logged).
    func runLap(_ pnl: Double) { lap = (pnl, CACurrentMediaTime()) }

    /// A letter collected from the post office: a little puff of paper.
    func burstAtPostOffice() {
        guard visible(), let p = spot, let (si, pt) = local(p) else { return }
        overlay.burst([Effects.sparkle, Effects.smallStar], si: si, at: CGPoint(x: pt.x + 100 * k, y: pt.y + 40 * k), count: 5, dx: -20...20, dy: 4...24, duration: 0.8, stagger: 0.05)
    }

    /// Fireworks over the building (a milestone: the store's $25 day, a green day on the farm): rockets up from the
    /// roof, then bursts of stars, a few seconds in all.
    func fireworks() {
        guard visible(), let p = spot, let (si, pt) = local(p) else { return }
        for i in 0..<5 {
            let x = pt.x + Double([22, 60, 98, 40, 80][i]) * k
            let top = pt.y + Double(OfficeArt.height) * k + Double([70, 95, 80, 110, 88][i])
            let d = Double(i) * 0.55
            overlay.burst([Effects.sparkle], si: si, at: CGPoint(x: x, y: pt.y + 66 * k), count: 1, dx: -2...2, dy: (top - pt.y - 66 * k)...(top - pt.y - 66 * k + 4), duration: 0.6, delay: d)
            overlay.burst([Effects.star, Effects.smallStar, Effects.sparkle], si: si, at: CGPoint(x: x, y: top), count: 12, dx: -38...38, dy: -34...30, duration: 1.3, delay: d + 0.6)
        }
    }

    private func showCard(_ e: OfficeEvent, si: Int) {
        guard CACurrentMediaTime() > paradeUntil else { return }   // the parade card stays up
        card?.removeFromSuperlayer()
        guard summary == nil else { return }
        let scale = overlay.screenRefs[si].scale
        guard let img = OfficeArt.card(e, scale: scale) else { return }
        let c = CALayer(); c.zPosition = 1.6; c.anchorPoint = CGPoint(x: 0.5, y: 0)
        c.contents = img
        c.bounds = CGRect(x: 0, y: 0, width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        c.actions = ["position": NSNull()]
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.25
        c.add(a, forKey: "in")
        card = c
        cardUntil = CACurrentMediaTime() + (e.severity == .info ? 4 : 7)
    }
}
#endif
