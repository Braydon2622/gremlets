import AppKit
import GremletsCore

/// How the hanging homes move: plain functions of time, so nothing has to run to keep them going, and anything that
/// stands on or hangs from them can ask for the same answer.
///
/// The porch only ever moves sideways, never up or down: the Gremlets on it stand on a surface that stays put
/// (Notch.swift), so its height is always exactly theirs.
enum HouseMotion {
    /// How long a nudge takes to die away.
    static let nudgeLasts = 5.0

    /// The breeze, 0.25...1: it swells and drops over half a minute or so, so the swaying eases in and out.
    static func breeze(_ t: Double) -> Double {
        let s = 0.5 + 0.25 * sin(t * 0.31) + 0.25 * sin(t * 0.13 + 1.7)
        return 0.25 + 0.75 * s * s * (3 - 2 * s)
    }

    /// The house on its ropes, in points sideways. `steady`: 0 when its porch is empty, 1 with somebody standing on it
    /// (their weight settles it, so the planks don't slide about under their feet).
    static func sway(_ t: Double, nudge age: Double, steady: Double = 0) -> Double {
        var x = 1.4 * breeze(t) * sin(t * 1.15) * (1 - 0.7 * steady)
        if age >= 0, age < nudgeLasts { x += 4.6 * (1 - exp(-7 * age)) * exp(-age) * sin(age * 6.2) * (1 - 0.5 * steady) }
        return x
    }

    /// Something hanging from it, as sideways travel per length of its string. It trails behind the house by `lag`
    /// (radians), swings wider, and takes longer to settle.
    static func swing(_ t: Double, nudge age: Double, lag: Double) -> Double {
        var a = breeze(t) * (0.13 * sin(t * 1.15 - lag) + 0.05 * sin(t * 2.7 + lag * 3))
        if age >= 0, age < nudgeLasts { a += 0.45 * (1 - exp(-4 * age)) * exp(-0.75 * age) * sin(age * 6.2 - lag) * min(1, nudgeLasts - age) }
        return a
    }

    /// Which way the leaves lean: 0, 1 or 2 (left, still, right).
    static func lean(_ t: Double, nudge age: Double) -> Int {
        var v = breeze(t) * (sin(t * 0.9 + 0.6) + 0.35 * sin(t * 2.3))
        if age >= 0, age < 3 { v += 1.6 * exp(-age) * sin(age * 6.2 - 0.6) }
        return v < -0.5 ? 0 : v > 0.5 ? 2 : 1
    }

    /// Lamplight, 0.86...1: mostly steady, with a small dip now and then.
    static func flicker(_ t: Double) -> Double {
        let a = sin(t * 2.1) + sin(t * 3.7 + 1.3) + sin(t * 5.9 + 0.4)
        return 1 - 0.07 * max(0, a / 3 + 0.2) - (a > 2.2 ? 0.05 : 0)
    }
}

/// A hanging home on screen: the still picture, with its lights, leaves, smoke and hanging things as layers inside it, so
/// they all go wherever the house goes. `tick` is cheap to call every frame: it looks seven times a second (every frame
/// only just after a nudge), on the same beat for every house, and only writes what changed.
final class HouseLayer: CALayer {
    private let lights = CALayer(), leaves = CALayer(), smoke = CALayer(), glow = CAGradientLayer()
    private var hangers: [CALayer] = []
    private var picture: HousePicture?
    private var level: Double?            // how far the lights have come up, 0...1
    private var last: CFTimeInterval = 0
    private var shownLean = -1, shownPuff = -1, shownLit: Bool?, shownGlow: Float = -1, shownLight: Float = -1
    private var shownSwing: [Double] = []
    private(set) var steady = 0.0
    /// Where the house last was, for its ropes (redrawn only when this changes).
    var ropeKey: [CGFloat] = []
    var place: [CGFloat] = []

    override init() {
        super.init()
        anchorPoint = .zero
        for l in [self, lights, leaves, smoke] { l.magnificationFilter = .nearest }
        for l in [lights, leaves, smoke] { l.anchorPoint = .zero }
        glow.type = .radial
        glow.colors = [NSColor(red: 1, green: 0.80, blue: 0.42, alpha: 0.42).cgColor, NSColor(red: 1, green: 0.74, blue: 0.32, alpha: 0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5); glow.endPoint = CGPoint(x: 1, y: 1)
        glow.bounds = CGRect(x: 0, y: 0, width: 84, height: 84)
        lights.opacity = 0; glow.opacity = 0; smoke.isHidden = true
        for l in [smoke, lights, leaves, glow] { addSublayer(l) }
    }
    /// (Core Animation copies layers this way while they animate.)
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    /// Everyone's out: dark windows, no smoke.
    func lightsOut() {
        lights.opacity = 0; glow.opacity = 0; smoke.isHidden = true
        level = 0; shownLight = -1; shownGlow = -1; shownPuff = -1
    }

    /// Whether the house itself (not the air around it) is at a point in its own picture. A pixel's grace all round.
    func covers(_ at: CGPoint) -> Bool {
        guard let body = picture?.body else { return false }
        if solid == nil || solid!.of !== body {
            var a = [UInt8](repeating: 0, count: body.width * body.height)
            a.withUnsafeMutableBytes { b in
                CGContext(data: b.baseAddress, width: body.width, height: body.height, bitsPerComponent: 8, bytesPerRow: body.width, space: CGColorSpaceCreateDeviceGray(),
                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)?.draw(body, in: CGRect(x: 0, y: 0, width: body.width, height: body.height))
            }
            solid = (body, a)
        }
        let k = CGFloat(artScale), x = Int(at.x / k), y = body.height - 1 - Int(at.y / k)
        for dy in -1...1 { for dx in -1...1 where x + dx >= 0 && x + dx < body.width && y + dy >= 0 && y + dy < body.height {
            if solid!.alpha[(y + dy) * body.width + x + dx] > 60 { return true }
        } }
        return false
    }
    private var solid: (of: CGImage, alpha: [UInt8])?

    func show(_ p: HousePicture) {
        picture = p
        let k = CGFloat(artScale)
        let size = CGRect(x: 0, y: 0, width: CGFloat(p.body.width) * k, height: CGFloat(p.body.height) * k)
        contents = p.body; bounds = size
        lights.contents = p.lights; lights.bounds = size
        leaves.bounds = size
        glow.position = CGPoint(x: p.window.x * k, y: p.window.y * k)
        smoke.bounds = CGRect(x: 0, y: 0, width: 8 * k, height: 12 * k)
        smoke.position = CGPoint(x: (p.chimney.x - 0.5) * k, y: p.chimney.y * k)
        hangers.forEach { $0.removeFromSuperlayer() }
        hangers = p.hangers.map { h in
            let l = CALayer(); l.magnificationFilter = .nearest
            l.anchorPoint = CGPoint(x: 0.5, y: 1)
            l.bounds = CGRect(x: 0, y: 0, width: CGFloat(h.unlit.width) * k, height: CGFloat(h.unlit.height) * k)
            l.position = CGPoint(x: h.x * k, y: h.top * k)
            addSublayer(l)
            return l
        }
        shownLean = -1; shownLit = nil; shownSwing = p.hangers.map { _ in .infinity }
        last = 0
    }

    /// `still`: full screen, where nothing should move (it shows the house as it is and stops there).
    /// Returns whether it was time to look: the house itself is only moved then, so it all lands in the same redraw.
    func tick(_ t: CFTimeInterval, nudge age: Double, lit: Bool, night: Bool, smoking: Bool, occupied: Bool, still: Bool) -> Bool {
        guard let p = picture else { return false }
        let first = last == 0
        guard first || still || age < HouseMotion.nudgeLasts || Int(t * 7) != Int(last * 7) else { return false }
        let dt = first ? 0 : min(0.5, t - last)
        last = t
        steady += ((occupied ? 1 : 0) - steady) * min(1, dt * 1.5)

        // The lights warm up slowly at dusk (and quicker when work starts by day), and go down gently.
        let goal = lit ? 1.0 : 0.0
        var now = level ?? goal
        let step = dt / (night ? 5 : 1.8)
        now = still ? goal : now < goal ? min(goal, now + step) : max(goal, now - step)
        level = now
        let eased = now * now * (3 - 2 * now)
        let light = Float((eased * (still ? 1 : HouseMotion.flicker((t * 3).rounded(.down) / 3)) * 25).rounded() / 25)
        if light != shownLight { shownLight = light; lights.opacity = light }
        let halo = night ? light * 0.8 : 0
        if halo != shownGlow { shownGlow = halo; glow.opacity = halo }
        if shownLit != (now > 0.4) {
            shownLit = now > 0.4
            for (l, h) in zip(hangers, p.hangers) { l.contents = now > 0.4 ? h.lit : h.unlit }
        }

        let lean = still ? 1 : HouseMotion.lean(t, nudge: age)
        if lean != shownLean { shownLean = lean; leaves.contents = p.foliage[lean] }

        // What hangs from it leans row by row (a shear, not a turn), so its pixels stay square and upright.
        for (i, h) in p.hangers.enumerated() {
            let s = still ? 0 : (HouseMotion.swing(t, nudge: age, lag: h.lag) * 40).rounded() / 40
            if s != shownSwing[i] { shownSwing[i] = s; hangers[i].setAffineTransform(CGAffineTransform(a: 1, b: 0, c: -s, d: 1, tx: 0, ty: 0)) }
        }

        // A few steps a second is all the smoke needs. (It finishes its loop before it stops.)
        let puff = Int(t * 3.5) % HousePaint.smoke.count
        if still || !(smoking || (shownPuff > 0 && puff != 0)) {
            if shownPuff >= 0 || first { shownPuff = -1; smoke.isHidden = true }
        } else if puff != shownPuff {
            if shownPuff < 0 { smoke.isHidden = false }
            shownPuff = puff
            smoke.contents = HousePaint.smoke[puff]
        }
        return true
    }
}
