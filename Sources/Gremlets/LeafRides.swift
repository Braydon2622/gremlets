import AppKit
import GremletsCore

/// What a Gremlet comes down on. **Leaf ride**: it sits in a big curled leaf that rocks from side to side the way real
/// leaves fall. **Helicopter leaf**: it hangs on to the stem of a two-winged leaf that turns slowly overhead.
/// Both are drawn in the Gremlets' own pixel size.
enum LeafRides {
    /// Art pixels to points, the same as the Gremlets' own sprites.
    static let k: CGFloat = 3
    /// How far above its feet a Gremlet's raised hands are.
    static func handY(_ sp: SpeciesInfo) -> CGFloat { CGFloat(sp.handTop) }
    static func handY(_ c: Creature) -> CGFloat { handY(c.species) }

    // MARK: Leaf ride

    /// The rock of the falling leaf right now: how far it's tilted and where it has slid to. It settles as it lands.
    static func rock(_ c: Creature, _ now: Double = CACurrentMediaTime()) -> (angle: CGFloat, dx: CGFloat, dy: CGFloat) {
        let calm = c.floatTarget.map { min(1, max(0, ($0 - c.pos).length - 6) / 70) } ?? 1
        return rock(phase: now * 4.6 + Double(c.id) * 1.3, calm: calm)
    }
    static func rock(phase p: Double, calm: Double = 1) -> (angle: CGFloat, dx: CGFloat, dy: CGFloat) {
        (CGFloat(-sin(p) * 0.24 * calm), CGFloat(-cos(p) * 9 * calm), CGFloat((abs(sin(p)) * 5 + 6) * calm))
    }

    private static let bw = 42, bh = 22, seat = (x: 21.0, y: 7.0)
    private static var boats: [Bool: (back: CGImage, front: CGImage)] = [:]
    /// The curled leaf, and just its near edge (drawn over the rider so it sits *in* the leaf).
    static func boat(mirrored: Bool) -> (back: CGImage, front: CGImage) {
        if let b = boats[mirrored] { return b }
        let base: UInt32 = 0x5DB548, light: UInt32 = 0x93DB62, dark: UInt32 = 0x357F3A, vein: UInt32 = 0xC8F08F
        var cv = PixelCanvas(bw, bh)
        let L = 15.0
        // How far the leaf's middle line has curled up at u (-1 stem ... 1 tip).
        func curl(_ u: Double) -> Double { 4.5 * u * u + 6 * max(0, u - 0.55) }
        for py in 0..<bh { for px in 0..<bw {
            let x = (Double(px) + 0.5 - seat.x) * (mirrored ? -1 : 1), y = Double(py) + 0.5 - seat.y + 1.4
            guard abs(x) < L else { continue }
            let u = x / L, mid = curl(u)
            var half = 3.6 * pow(1 - pow(abs(u), 2.2), 0.75)
            if Int(x + 60) % 6 == 0, abs(u) < 0.85 { half -= 0.8 }   // a toothed edge
            guard y <= mid + half * 0.75, y >= mid - half else { continue }
            let v = (mid - y) / max(half, 0.1)                        // -0.75 far edge ... 1 near edge
            var c = v < -0.12 ? light : v < 0.45 ? base : dark
            if abs(v + 0.12) < 0.5 / max(half, 0.6) { c = vein }
            else if v > -0.12, abs(u) < 0.8, abs((-abs(x) + v * 4).truncatingRemainder(dividingBy: 8)) < 0.9 { c = v < 0.45 ? dark : base }
            cv.set(px, py, c)
        } }
        var out = cv
        for y in 0..<bh { for x in 0..<bw where cv.get(x, y) == nil {
            if [(1, 0), (-1, 0), (0, 1), (0, -1)].contains(where: { cv.get(x + $0.0, y + $0.1) != nil }) { out.set(x, y, 0x1F4A2A) }
        } }
        // The stem, sticking up at the back.
        let m = mirrored ? -1.0 : 1.0
        out.line(seat.x - m * (L - 1), seat.y + 3.2, seat.x - m * (L + 2), seat.y + 5, 0x6B4428)
        out.line(seat.x - m * (L + 2), seat.y + 5, seat.x - m * (L + 3), seat.y + 8, 0x6B4428)
        var near = PixelCanvas(bw, bh)
        for y in 0..<bh { for x in 0..<bw {
            let u = (Double(x) + 0.5 - seat.x) * m / L
            if abs(u) <= 1.02, Double(y) + 0.5 - seat.y + 1.4 < curl(u) - 0.8, let c = out.get(x, y) { near.set(x, y, c) }
        } }
        let made = (out.image, near.image)
        boats[mirrored] = made
        return made
    }

    /// The leaf behind the rider and its near edge in front, both anchored where it sits.
    static func boatLayers(id: Int, contentsScale: CGFloat) -> (back: CALayer, front: CALayer) {
        let art = boat(mirrored: id % 2 == 1)
        func layer(_ img: CGImage) -> CALayer {
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: CGFloat(bw) * k, height: CGFloat(bh) * k)
            l.anchorPoint = CGPoint(x: seat.x / Double(bw), y: seat.y / Double(bh))
            l.contents = img; l.magnificationFilter = .nearest; l.contentsScale = contentsScale
            l.actions = ["position": NSNull(), "transform": NSNull(), "zPosition": NSNull()]
            return l
        }
        return (layer(art.back), layer(art.front))
    }

    // MARK: Helicopter leaf

    private static let rw = 32, rh = 24, hub = (x: 16.0, y: 11.0)
    /// Half a turn (the two wings swap places), so the loop is seamless.
    static let turnFrames = 14
    private static var rotors: [CGImage] = []
    static func rotor(_ frame: Int) -> CGImage {
        if rotors.isEmpty { rotors = (0..<turnFrames).map { drawRotor(Double.pi * Double($0) / Double(turnFrames)) } }
        return rotors[((frame % turnFrames) + turnFrames) % turnFrames]
    }

    /// Two long leaf wings, tipped up a little like a V, seen from a little above.
    private static func drawRotor(_ a: Double) -> CGImage {
        var cv = PixelCanvas(rw, rh)
        let R = 14.0
        // The far wing first, so the near one passes in front of it.
        for ang in [a, a + .pi].sorted(by: { sin($0) > sin($1) }) {
            var wing = PixelCanvas(rw, rh)
            let far = sin(ang) > 0.25
            let base: UInt32 = far ? 0x4FA142 : 0x63BC4B, light: UInt32 = far ? 0x79C455 : 0x9ADF66
            let dark: UInt32 = far ? 0x2F7038 : 0x3C8B3E, vein: UInt32 = far ? 0xA9D77A : 0xD2F49A
            var r = 1.0
            while r <= R {
                let u = r / R
                // A maple key's wing: narrow at the seed, broad and round at the end, straight along its leading edge.
                let wide = 6.6 * pow(sin(min(1, u * 0.92 + 0.02) * .pi * 0.86), 0.7) * min(1, u * 2.4)
                let tooth = Int(r) % 5 == 0 ? 0.88 : 1.0
                var w = 0.0
                while w <= wide * tooth {
                    let v = w / max(wide, 0.1), across = w - wide * 0.3
                    let X = r * cos(ang) - across * sin(ang), Y = r * sin(ang) + across * cos(ang)
                    let Z = r * 0.20 - 1.6 * u * u - across * 0.10
                    var c = v < 0.38 ? light : v < 0.8 ? base : dark
                    if v < 0.09 { c = vein }                                                   // the rib along the front edge
                    else if abs((r - w * 0.9).truncatingRemainder(dividingBy: 5)) < 0.6, u > 0.3 { c = v < 0.5 ? vein : light }
                    wing.set(Int((hub.x + X).rounded(.down)), Int((hub.y + Z + Y * 0.62).rounded(.down)), c)
                    w += 0.35
                }
                r += 0.35
            }
            for y in 0..<rh { for x in 0..<rw {
                if let c = wing.get(x, y) { cv.set(x, y, c) }
                else if [(1, 0), (-1, 0), (0, 1), (0, -1)].contains(where: { wing.get(x + $0.0, y + $0.1) != nil }) { cv.set(x, y, 0x1F4A2A) }
            } }
        }
        // The two seeds in the middle, where the stem goes in.
        for (dx, c) in [(-2.0, 0x8FBF4A as UInt32), (2.0, 0x78A83E)] {
            cv.blob(hub.x + dx * 0.6, hub.y, 2.3, 2.1, base: 0x4B3A22)
            cv.blob(hub.x + dx * 0.6, hub.y, 1.5, 1.3, base: c, light: 0xC9E57A)
        }
        return cv.image
    }

    /// From its hands up to the bottom of the wings' picture, in whole art pixels.
    private static func gap(_ sp: SpeciesInfo) -> CGFloat { (max(12, CGFloat(sp.headTop) + 9 - handY(sp) - 3 * k) / k).rounded(.up) * k }
    /// How far above its feet the wings reach.
    static func helicopterTop(_ sp: SpeciesInfo) -> CGFloat { handY(sp) + gap(sp) + 19 * k }

    /// The whole helicopter leaf for one Gremlet: anchored at its hands, the wings turning clear above its head.
    static func helicopter(species sp: SpeciesInfo, contentsScale: CGFloat) -> CALayer {
        let gap = gap(sp)
        let W = CGFloat(rw) * k
        let root = CALayer()
        root.anchorPoint = CGPoint(x: 0.5, y: 0)
        root.bounds = CGRect(x: 0, y: 0, width: W, height: gap + CGFloat(rh) * k)
        root.actions = ["position": NSNull(), "transform": NSNull()]
        // The stem, from its hands up into the seeds.
        let n = Int(gap / k) + Int(hub.y) + 2
        var st = PixelCanvas(3, n)
        for y in 0..<n { st.set(0, y, 0x2F5A2A); st.set(1, y, 0x8FC45A); st.set(2, y, 0x2F5A2A) }
        for (rect, img) in [(CGRect(x: W / 2 - 1.5 * k, y: -2 * k, width: 3 * k, height: CGFloat(n) * k), st.image), (CGRect(x: 0, y: gap, width: W, height: CGFloat(rh) * k), rotor(0))] {
            let l = CALayer()
            l.frame = rect; l.contents = img; l.magnificationFilter = .nearest; l.contentsScale = contentsScale
            l.actions = ["contents": NSNull()]
            root.addSublayer(l)
        }
        return root
    }

    /// Turns the wings and swings the whole thing gently from its hands.
    static func spin(_ l: CALayer, id: Int, now: Double = CACurrentMediaTime()) {
        // (A bit over a turn a second: brisk, but you can still see that they're leaves.)
        let img = rotor(Int(now * 32) + id * 3)
        if let r = l.sublayers?.last, (r.contents as! CGImage?) !== img { r.contents = img }
        l.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(Motion.wave(now * 2.2 + Double(id)) * 0.07)))
    }
}
