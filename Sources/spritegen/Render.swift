// Species description + the core renderer that assembles a creature for one pose.

import Foundation

/// A drawing step that can read the computed body/head/face geometry.
typealias Draw = (inout Canvas, Ctx) -> Void

enum BodyKind { case round, egg, pear, pebble, cloud, coil, longneck, bugHead }
enum EyeStyle { case normal, light, bug(UInt32), spider, hollow, glow(UInt32), dot, cyclops }
enum Feet { case nubs, big, hooves(UInt32), talons(UInt32), insect, webbed(UInt32), slime(UInt32), none }

struct Species {
    var id: String
    var name: String
    var element: String
    var family: String
    var blurb: String
    var body: BodyKind = .round
    var rx = 7.5, ry = 7.0
    var main: UInt32
    var accent: UInt32 = 0xFFFFFF
    var accent2: UInt32 = 0xFFFFFF
    var belly: UInt32? = nil
    var head: UInt32? = nil
    var limb: UInt32? = nil
    var eye: UInt32 = 0x2A1A14
    var cheek: UInt32 = 0xFF9EB0
    var eyeStyle: EyeStyle = .normal
    var restEyes: Eyes? = nil
    var feet: Feet = .nubs
    var fluffy = false
    var glossy = false
    var beak = false
    var fangs = false
    var teeth = false
    var faceV = -0.12
    var eyeGap = 0.42
    var mouthDY = 2
    var armsUp = false
    var noArms = false
    var cheeks = true
    /// Replaces the standard ellipse body with a custom silhouette (spirits: umbrellas, leaves, kites...).
    var bodyDraw: Draw? = nil
    /// Mouth used whenever a pose asks for the default smile (many spirits have no mouth).
    var restMouth: Mouth? = nil
    var back: [Draw] = []
    var surface: [Draw] = []
    var muzzle: Draw? = nil
    var top: [Draw] = []
    var front: [Draw] = []
    var flies = false
    var floats = false
    var special = "sparkle"
    var walkSpeed = 65.0
    var jumpPower = 1.0
    var sleepiness = 1.0
}

func species(_ id: String, _ name: String, _ element: String, _ family: String, main: UInt32, _ blurb: String,
             _ f: (inout Species) -> Void) -> Species {
    var s = Species(id: id, name: name, element: element, family: family, blurb: blurb, main: main)
    f(&s)
    return s
}

struct Ctx {
    let sp: Species
    let p: Pose
    let R: Ramp, A: Ramp, A2: Ramp, L: Ramp
    let cx: Double, cy: Double, rx: Double, ry: Double, bottom: Double
    var hcx: Double, hcy: Double, hrx: Double, hry: Double
    var bodyEll: [Ell] = []
    var eyeY = 0, lx = 0, rxp = 0, mx = 0, mouthY = 0
    var faceCX = 0.0
    var headTop: Double { hcy - hry }
    /// Head-top anchor x (follows head tilt).
    var hx: Double { hcx + p.tilt * 0.8 }
}

/// Room the standing pose leaves above and to the left of the figure, in pixels.
private var margins: [String: (top: Int, left: Int)] = [:]
private func margin(_ sp: Species) -> (top: Int, left: Int) {
    if let m = margins[sp.id] { return m }
    let cv = render(sp, Pose())
    let filled = (0..<(W * H)).filter { cv.px[$0] != nil }
    let m = (top: filled.map { $0 / W }.min() ?? 0, left: filled.map { $0 % W }.min() ?? 0)
    margins[sp.id] = m
    return m
}

func footHeight(_ sp: Species) -> Double {
    let hasFeet: Bool = { if case .none = sp.feet { return false }; if case .slime = sp.feet { return false }; return true }()
    return sp.floats ? 3.5 : (hasFeet ? 2.5 : 0.8)
}

/// How far above the ground the raised arms are in a pose (see `Arm.up`).
func handsUp(_ sp: Species, _ p: Pose) -> Double { footHeight(sp) + p.lift + sp.ry * p.sy * 1.6 }

/// Draws a part on its own and slides it across the body as the creature turns: a one-sided part (a tail, a satchel) goes
/// towards the middle, a symmetrical one (ears, wings) stays put.
private func slid(_ cv: inout Canvas, _ cx: Double, _ k: Double, onto body: Canvas? = nil, _ draw: (inout Canvas) -> Void) {
    guard k > 0 || body != nil else { draw(&cv); return }
    // Drawn over what's there, so parts that look at the picture so far still work; then only what changed is moved.
    var on = cv; draw(&on)
    let changed = (0..<(W * H)).filter { on.px[$0] != cv.px[$0] && on.px[$0] != nil }
    guard !changed.isEmpty else { return }
    let xs = changed.map { $0 % W }, mid = Double(xs.min()! + xs.max()! + 1) / 2
    let dx = Int(((cx - mid) * k).rounded())
    for i in changed {
        let x = i % W + dx
        guard x >= 0, x < W else { continue }
        if let body, body.px[(i / W) * W + x] == nil { continue }
        cv.px[(i / W) * W + x] = on.px[i]
    }
}

func render(_ sp: Species, _ pose: Pose) -> Canvas {
    var p = pose
    // The tall guardians fill the frame: lift them only as far as there's room, or their tops get cut off.
    if sp.family == "versiontwo", p.lift > 1 { p.lift = min(p.lift, Double(max(1, margin(sp).top))) }
    if case .open = p.eyes, let r = sp.restEyes { p.eyes = r }
    if p.mouth == .smile, let m = sp.restMouth { p.mouth = m }
    if sp.armsUp && !p.lying {
        func lift(_ a: Arm) -> Arm {
            switch a { case .down, .swing, .tucked: return .up; default: return a }
        }
        p.arms = (lift(p.arms.0), lift(p.arms.1))
    }
    var cv = Canvas()

    let hasFeet: Bool = { if case .none = sp.feet { return false }; if case .slime = sp.feet { return false }; return true }()
    let feetH = footHeight(sp)
    let rx = sp.rx * p.sx * (p.lying ? 1.14 : 1)
    let ry = sp.ry * p.sy * (p.lying ? 0.8 : 1)
    let holding: Bool = { switch p.tool { case .none, .book, .list, .seeds: return false; default: return true } }()
    let cx = 16 + p.lean - (holding ? max(0, min(3.5, sp.rx - 6, Double(margin(sp).left))) : 0)     // room in front for the tool
    let seated: Bool = { if case .seated = p.legs { return true }; return false }()
    let bottom = GROUND - feetH - p.lift + (p.lying ? 0.5 : 0) + (seated && hasFeet && !sp.floats ? 1.6 : 0)
    let cy = bottom - ry

    var bodyEll: [Ell]
    var head: Ell? = nil
    // How far a head set to one side (a long neck) has come round to the middle.
    let round = max(p.front, p.back), side = 1 - round
    switch sp.body {
    case .round:
        bodyEll = [Ell(cx: cx, cy: cy, rx: rx, ry: ry)]
    case .egg:
        bodyEll = [Ell(cx: cx, cy: cy + ry * 0.15, rx: rx, ry: ry * 0.85), Ell(cx: cx, cy: cy - ry * 0.25, rx: rx * 0.86, ry: ry * 0.75)]
    case .pear:
        bodyEll = [Ell(cx: cx, cy: cy + ry * 0.25, rx: rx, ry: ry * 0.75), Ell(cx: cx, cy: cy - ry * 0.35, rx: rx * 0.74, ry: ry * 0.65)]
    case .pebble:
        bodyEll = [Ell(cx: cx, cy: cy + ry * 0.12, rx: rx, ry: ry * 0.88), Ell(cx: cx - rx * 0.25, cy: cy - ry * 0.3, rx: rx * 0.7, ry: ry * 0.7),
                   Ell(cx: cx + rx * 0.3, cy: cy - ry * 0.15, rx: rx * 0.7, ry: ry * 0.75)]
    case .cloud:
        bodyEll = [Ell(cx: cx, cy: cy + ry * 0.1, rx: rx * 0.8, ry: ry * 0.9), Ell(cx: cx - rx * 0.55, cy: cy + ry * 0.3, rx: rx * 0.5, ry: ry * 0.6),
                   Ell(cx: cx + rx * 0.55, cy: cy + ry * 0.25, rx: rx * 0.5, ry: ry * 0.62), Ell(cx: cx - rx * 0.25, cy: cy - ry * 0.5, rx: rx * 0.48, ry: ry * 0.5),
                   Ell(cx: cx + rx * 0.3, cy: cy - ry * 0.38, rx: rx * 0.45, ry: ry * 0.48)]
    case .coil:
        bodyEll = [Ell(cx: cx, cy: cy + ry * 0.5, rx: rx, ry: ry * 0.5), Ell(cx: cx - 1.4 * side, cy: cy - ry * 0.02, rx: rx * 0.78, ry: ry * 0.42)]
        head = Ell(cx: cx + side + p.tilt * 0.4, cy: cy - ry * 0.6, rx: rx * 0.66, ry: ry * 0.55)
    case .longneck:
        bodyEll = [Ell(cx: cx - rx * 0.15 * side, cy: cy + ry * 0.4, rx: rx, ry: ry * 0.6)]
            + curve((cx + rx * 0.3 * side, cy + ry * 0.15), (cx + rx * 0.62 * side, cy - ry * 0.4), (cx + rx * 0.32 * side + p.tilt * 0.5, cy - ry * 0.9), r0: 2.8, r1: 2.0, steps: 6)
        head = Ell(cx: cx + rx * 0.34 * side + p.tilt * 0.6, cy: cy - ry * 1.02, rx: max(4.2, rx * 0.52), ry: max(3.4, ry * 0.46))
    case .bugHead:
        bodyEll = [Ell(cx: cx, cy: cy + ry * 0.18, rx: rx, ry: ry * 0.82)]
        head = Ell(cx: cx + p.tilt * 0.3, cy: cy - ry * 0.6, rx: rx * 0.66, ry: ry * 0.5)
    }

    var ctx = Ctx(sp: sp, p: p, R: Ramp(sp.main), A: Ramp(sp.accent), A2: Ramp(sp.accent2), L: Ramp(sp.limb ?? sp.main),
                  cx: cx, cy: cy, rx: rx, ry: ry, bottom: bottom,
                  hcx: head?.cx ?? cx, hcy: head?.cy ?? cy, hrx: head?.rx ?? rx, hry: head?.ry ?? ry)
    ctx.bodyEll = bodyEll

    // Face anchors (computed early so back/top parts can align with them).
    ctx.faceCX = ctx.hcx + p.look * 0.9 + p.lean * 0.3
    ctx.eyeY = Int((ctx.hcy + ctx.hry * sp.faceV).rounded()) + (p.lying ? 1 : 0)
    let away = max(0, p.look - 1)     // the face going round the side: its features bunch up towards the edge
    let gap = max(away > 0 ? 1.8 : 2.6, ctx.hrx * sp.eyeGap * (1 - min(0.4, away * 0.12)))
    ctx.lx = Int((ctx.faceCX - gap).rounded())
    ctx.rxp = Int((ctx.faceCX + gap).rounded()) - 1
    ctx.mx = Int(ctx.faceCX.rounded())
    ctx.mouthY = ctx.eyeY + sp.mouthDY

    // 1. Behind the body.
    let behind = p.back > 0           // seen from behind: what's on its back is in front of it
    if !behind { for d in sp.back { slid(&cv, cx, round) { d(&$0, ctx) } } }

    // 2. Feet.
    if case .kick(let k) = p.legs, hasFeet { drawKick(&cv, ctx, k) } else if !seated { drawFeet(&cv, ctx) }

    // 3. Body (+ fur) and separate head.
    if let custom = sp.bodyDraw {
        custom(&cv, ctx)
    } else {
        cv.blob(bodyEll, ctx.R, glossy: sp.glossy)
        if sp.fluffy { fluff(&cv, bodyEll, ctx.R, cx: cx, cy: cy) }
    }
    if let b = sp.belly, sp.bodyDraw == nil, !behind {
        let by = head != nil ? cy + ry * 0.38 : cy + ry * 0.3
        let bx = sp.body == .longneck ? cx - rx * 0.1 : cx + p.look * 0.3
        let bry = sp.body == .longneck ? ry * 0.32 : ry * 0.52
        cv.ellipse(bx, by, rx * 0.58, bry, Ramp(b), outline: false, glossy: sp.glossy)
    }
    if let h = head {
        cv.blob([h], Ramp(sp.head ?? sp.main), glossy: sp.glossy)
        if sp.fluffy { fluff(&cv, [h], Ramp(sp.head ?? sp.main), cx: h.cx, cy: h.cy) }
    }

    // 4. Markings on the body.
    if !behind || sp.bodyDraw == nil { for d in sp.surface { slid(&cv, cx, round) { d(&$0, ctx) } } }

    // 5. Face. (Going round the side, it disappears over the edge of the body.)
    if !behind {
        let body = away > 0 ? cv : nil
        if let m = sp.muzzle { slid(&cv, cx, 0, onto: body) { m(&$0, ctx) } }
        slid(&cv, cx, 0, onto: body) { drawFace(&$0, ctx) }
    }

    // 6. Head-top accessories, 7. held items / overlays, 8. arms.
    if behind { for d in sp.back { slid(&cv, cx, round) { d(&$0, ctx) } } }
    for d in sp.top { slid(&cv, cx, round) { d(&$0, ctx) } }
    if !behind { for d in sp.front { slid(&cv, cx, round) { d(&$0, ctx) } } }
    if seated && hasFeet { drawFeet(&cv, ctx) }     // feet out in front of it
    drawTool(&cv, ctx)
    if !sp.noArms { drawArms(&cv, ctx) }

    // 9. Emotes.
    let pal = facePalette(ctx)
    if p.sweat { cv.stamp([".o.", "obo", "oBo", ".o."], Int(ctx.hcx + ctx.hrx * 0.75), Int(ctx.headTop) + 1, pal) }
    if p.tear {
        for x in [ctx.lx - 2, ctx.rxp + 2] { cv.plot(x, ctx.eyeY + 1, pal["b"]!); cv.plot(x, ctx.eyeY + 2, pal["B"]!) }
    }
    if p.bubble > 0 {
        let bx = Double(ctx.mx) + 2.5, by = Double(ctx.mouthY) - p.bubble * 0.4, r = p.bubble
        for y in 0..<H { for x in 0..<W {
            let dx = Double(x) + 0.5 - bx, dy = Double(y) + 0.5 - by
            let d = (dx * dx + dy * dy).squareRoot()
            if d <= r + 0.5 && d > r - 0.6 { cv.plot(x, y, Ramp(0xB5E6FF).base) }
        }}
        cv.plot(Int(bx - r * 0.4), Int(by - r * 0.4), 0xFFFFFF)
    }
    return cv
}

/// Fur tufts: pushes the outline outward at regular angles around the body so the silhouette looks fuzzy.
/// Uses angle (not x/y) so tufts stay put while the body squashes.
func fluff(_ cv: inout Canvas, _ es: [Ell], _ r: Ramp, cx: Double, cy: Double) {
    let (set, _) = blobPixels(es)
    var ring: [Int] = []
    for p in set {
        let x = p % W, y = p / W
        if [(-1, 0), (1, 0), (0, -1), (0, 1)].contains(where: { !set.contains((y + $0.1) * W + x + $0.0) }) { ring.append(p) }
    }
    for p in ring {
        let x = Double(p % W) + 0.5, y = Double(p / W) + 0.5
        let a = atan2(y - cy, x - cx)
        guard y < cy + 4, sin(a * 11) > 0.45 else { continue }
        let ox = cos(a), oy = sin(a)
        let nx = Int((x + ox * 1.3).rounded(.down)), ny = Int((y + oy * 1.3).rounded(.down))
        if cv.get(nx, ny) == nil || cv.get(nx, ny) == r.outline {
            cv.plot(p % W, p / W, sphereTone((ox * 0.9, oy * 0.9), glossy: false) >= 2 ? r.light : r.base)
            cv.plot(nx, ny, r.outline)
        }
    }
}

func facePalette(_ c: Ctx) -> [Character: UInt32] {
    var d = Ramp(c.sp.eye).outline
    if case .glow(let g) = c.sp.eyeStyle { d = Ramp(g).outline }
    return ["D": d, "W": 0xFFFFFF, "I": Ramp(c.sp.eye).light, "R": 0xD9445A, "r": 0xFF8FA0,
            "B": Ramp(0x9AD8FF).base, "b": Ramp(0x9AD8FF).light, "o": Ramp(0x9AD8FF).outline]
}

/// How wide the eyes can be on this head: big ones where there's room, the old small ones on little heads, on the tall
/// guardians' stone faces, and while the face goes round the side.
func bigEyes(_ c: Ctx) -> Bool {
    guard c.sp.family != "versiontwo", c.p.look <= 1.2, c.rxp - c.lx >= 4 else { return false }
    return c.hrx >= 5.4
}

func drawFace(_ cv: inout Canvas, _ c: Ctx) {
    let p = c.p
    var pal = facePalette(c)
    pal["H"] = 0xE8486A; pal["h"] = 0xFFA6B8
    let lx = c.lx, rxp = c.rxp, eyeY = c.eyeY, big = bigEyes(c)
    /// Two eyes with their top row at `eyeY + top`; `right` when the two differ.
    func eyes(_ rows: [String], top: Int = -1, mirror: Bool = false, right: [String]? = nil, rightTop: Int? = nil, palette: [Character: UInt32]? = nil) {
        let pl = palette ?? pal, r = right ?? rows
        cv.stamp(rows, lx - rows[0].count / 2, eyeY + top, pl)
        cv.stamp(r, rxp - (r[0].count - 1) / 2, eyeY + (rightTop ?? top), pl, flipX: mirror)
    }
    let arc = big ? [".DD.", "D..D"] : [".D.", "D.D"]
    let shut = big ? ["D..D", ".DD."] : ["D.D", ".D."]
    /// The looks that are only lines, the same for every kind of eye.
    func lines() -> Bool {
        switch p.eyes {
        case .blink: eyes([big ? "DDD" : "DD"], top: big ? 0 : 1); return true
        case .sleep: eyes(shut, top: 0); return true
        case .happy: eyes(arc); return true
        case .squint: eyes(["D..", ".DD", "D.."], mirror: true); return true
        case .dizzy: eyes(["D.D", ".D.", "D.D"]); return true
        case .heart: eyes(["h.H", "HHH", ".H."]); return true
        default: return false
        }
    }
    var browTop = big ? -4 : -3
    switch c.sp.eyeStyle {
    case .normal, .spider:
        if !lines() {
            let open = big ? ["DD", "WD", "DD", "DI"] : ["WD", "DD", "DI"], top = big ? -2 : -1
            switch p.eyes {
            case .wide: big ? eyes([".DD.", "DWDD", "DDDD", ".DD."], top: -2) : eyes(["DDD", "DWD", "DDD"])
            case .sparkle: big ? eyes([".DD.", "WWDD", "WDDW", ".DD."], top: -2) : eyes(["DWD", "WDD", "DDW"])
            case .sleepy: big ? eyes(["DDD", "DDI"], top: 0) : eyes(["DD", "DI"], top: 0)
            case .down: big ? eyes(["DDD", ".DD", ".DI"], top: -1) : eyes(["DD", "WD"], top: 0)
            case .smug: big ? eyes(["DDDD", ".WD.", ".DD."], top: -1) : eyes(["DDD", ".D."], top: 0)
            case .sad: big ? eyes([".D", "WD", "DD", "DW"], top: -2, mirror: true) : eyes([".D", "WD", "DW"], mirror: true)
            case .wink: eyes(open, top: top, right: arc, rightTop: -1)
            default: eyes(open, top: top)
            }
        }
    case .light:
        pal["D"] = 0xFFFFFF
        var dark = pal; dark["P"] = Ramp(c.sp.eye).outline
        if !lines() {
            let open = big ? ["DDD", "DPD", "DPD", "DDD"] : ["DD", "DP", "DP"], top = big ? -2 : -1
            switch p.eyes {
            case .wide: big ? eyes([".DD.", "DDDD", "DPPD", ".DD."], top: -2, palette: dark) : eyes(["DDD", "DPD", "DDD"], palette: dark)
            case .sparkle: big ? eyes([".DD.", "DPPD", "DPDD", ".DD."], top: -2, palette: dark) : eyes(["DDD", "DPP", "DPD"], palette: dark)
            case .sleepy, .smug: eyes(big ? ["DDD", "DPP"] : ["DD", "DP"], top: 0, palette: dark)
            case .down: eyes(big ? ["DDD", "DPP", "DPP"] : ["DD", "DP"], top: big ? -1 : 0, palette: dark)
            case .sad: eyes(big ? ["..D", "DDD", "DPP", "DDD"] : [".D", "DP", "DD"], top: top, mirror: true, palette: dark)
            case .wink: eyes(open, top: top, right: arc, rightTop: -1, palette: dark)
            default: eyes(open, top: top, palette: dark)
            }
        }
    case .bug(let col):
        browTop = -5
        let b = Ramp(col)
        let bugPal: [Character: UInt32] = ["o": b.outline, "c": b.base, "s": b.shade, "W": 0xFFFFFF, "l": b.light]
        let wide = max(3.5, c.hrx * 0.62)
        let bl = Int((c.faceCX - wide).rounded()) - 1, br = Int((c.faceCX + wide).rounded()) - 2
        func bug(_ rows: [String], _ right: [String]? = nil) { cv.stamp(rows, bl, eyeY - 2, bugPal); cv.stamp(right ?? rows, br, eyeY - 2, bugPal) }
        let open = [".oo.", "oWlo", "ocso", ".oo."]
        switch p.eyes {
        case .open: bug(open)
        case .wide, .sparkle: bug([".oo.", "oWWo", "oWlo", ".oo."])
        case .sleepy, .smug, .down: bug(["....", "oooo", "oWso", ".oo."])
        case .sad: bug(["...o", ".olo", "oWWo", ".oo."], ["o...", "olo.", "oWWo", ".oo."])
        case .wink: bug(open, ["....", ".oo.", "o..o", "...."])
        default:
            pal["D"] = b.outline
            _ = lines()
        }
    case .hollow:
        if !lines() {
            switch p.eyes {
            case .sleepy, .smug, .down: eyes(["DD"], top: 1)
            case .wink: eyes(["DD", "DD", "DD"], right: arc)
            default: eyes(["DD", "DD", "DD"])
            }
        }
    case .dot:
        if !lines() {
            // Bead eyes: a round bead with a glint where there's room, a plain dot on the little stone faces.
            let open = big ? ["WD", "DD", "DD"] : ["D", "D"]
            switch p.eyes {
            case .sleepy: eyes(big ? ["DD"] : ["D"], top: 1)
            case .down, .smug: eyes(big ? ["DD", "WD"] : ["D"], top: 0)
            case .wide: eyes(big ? ["DDD", "DWD", "DDD"] : ["DD", "DD"])
            case .sparkle: eyes(big ? ["DWD", "WDD", "DDW"] : ["DW", "DD"])
            case .sad: eyes(big ? [".D", "WD", "DW"] : ["D", "D"], mirror: true)
            case .wink: eyes(open, right: arc)
            default: eyes(open)
            }
        }
    case .cyclops:
        browTop = -4
        let rows: [String]
        switch p.eyes {
        case .open: rows = [".DD.", "DWDD", "DDID", ".DD."]
        case .wide: rows = [".DD.", "DWWD", "DWWD", ".DD."]
        case .sparkle: rows = [".DD.", "DWWD", "DWDW", ".DD."]
        case .heart: rows = ["h..H", "HHHH", ".HH.", "...."]
        case .blink, .squint: rows = ["....", "....", "DDDD"]
        case .sleepy, .smug, .down: rows = ["....", "DDDD", "DWID", ".DD."]
        case .sad: rows = ["....", ".DD.", "DWWD", ".DD."]
        case .happy, .wink: rows = ["....", ".DD.", "D..D"]
        case .sleep: rows = ["....", "D..D", ".DD."]
        case .dizzy: rows = ["D..D", ".DD.", ".DD.", "D..D"]
        }
        cv.stamp(rows, c.mx - 2, eyeY - 2, pal)
    case .glow(let g):
        let gr = Ramp(g)
        var gp = pal; gp["W"] = gr.spec; gp["I"] = gr.light; gp["G"] = gr.base
        if !lines() {
            let open = big ? ["GG", "WG", "GG", "GI"] : ["WG", "GG", "GI"], top = big ? -2 : -1
            switch p.eyes {
            case .wide: big ? eyes([".GG.", "GWWG", "GWGG", ".GG."], top: -2, palette: gp) : eyes(["GGG", "GWG", "GGG"], palette: gp)
            case .sparkle: big ? eyes([".GG.", "WWGG", "WGGW", ".GG."], top: -2, palette: gp) : eyes(["GWG", "WGG", "GGW"], palette: gp)
            case .sleepy: eyes([big ? "GGG" : "GG", big ? "GGI" : "GI"], top: 0, palette: gp)
            case .down: eyes(big ? ["GGG", ".WG", ".GI"] : ["WG", "GI"], top: big ? -1 : 0, palette: gp)
            case .smug: eyes(big ? ["GGGG", ".WG."] : ["GGG", ".G."], top: 0, palette: gp)
            case .sad: eyes(big ? [".G", "WG", "GG", "GW"] : [".G", "WG", "GG"], top: top, mirror: true, palette: gp)
            case .wink: eyes(open, top: top, right: arc, rightTop: -1, palette: gp)
            default: eyes(open, top: top, palette: gp)
            }
        }
    }
    if case .spider = c.sp.eyeStyle, p.eyes != .sleep && p.eyes != .blink {
        cv.plot(lx - 3, eyeY - 3, pal["D"]!); cv.plot(rxp + 3, eyeY - 3, pal["D"]!)
    }

    // Brows.
    let by = eyeY + browTop
    let one: Bool = { if case .cyclops = c.sp.eyeStyle { return true }; return false }()
    if one {
        if p.brows != .none { cv.stamp(p.brows == .raised ? ["DDD"] : ["DD"], c.mx - 1, by, pal) }
    } else {
        switch p.brows {
        case .worried: cv.stamp([".DD", "D.."], lx - 1, by, pal); cv.stamp(["DD.", "..D"], rxp - 1, by, pal)
        case .determined: cv.stamp(["DD.", "..D"], lx - 1, by, pal); cv.stamp([".DD", "D.."], rxp - 1, by, pal)
        case .raised: cv.stamp([".DD"], lx - 1, by - 1, pal); cv.stamp(["DD."], rxp - 1, by - 1, pal)
        case .quirk: cv.stamp(["DDD"], lx - 1, by + 1, pal); cv.stamp([".DD", "D.."], rxp - 1, by - 1, pal)
        case .none: break
        }
    }
    // Cheeks: a soft pair of pixels, deeper when it's pleased.
    let noCheeks: Bool = !c.sp.cheeks || { switch c.sp.eyeStyle { case .hollow, .cyclops: return true; default: return false } }()
    if p.blush > 0 && !noCheeks {
        let ch = c.sp.cheek, y = eyeY + 2, out = big ? 3 : 2
        cv.plot(lx - 2, y, ch); cv.plot(rxp + 2, y, ch)
        for x in [lx - out, rxp + out] where cv.get(x, y) != nil && cv.get(x, y) != c.R.outline { cv.plot(x, y, ch) }
        if p.blush > 1 {
            cv.plot(lx - 1, y, ch); cv.plot(rxp + 1, y, ch)
            if big { cv.plot(lx - 2, y + 1, ch); cv.plot(rxp + 2, y + 1, ch) }
        }
    }
    // Mouth.
    let mx = c.mx, my = c.mouthY
    var mp = facePalette(c)
    if case .light = c.sp.eyeStyle { mp["D"] = Ramp(c.sp.head ?? c.sp.main).outline }
    if c.sp.beak {
        switch p.mouth {
        case .open, .grin, .ooh, .tongue: cv.stamp(["DD"], mx - 1, my, mp)
        case .yell, .yawn, .beam: cv.stamp(["DDD", "DRD"], mx - 2, my, mp)
        default: break
        }
        return
    }
    switch p.mouth {
    case .none: break
    case .smile: cv.stamp(["D..D", ".DD."], mx - 2, my, mp)
    case .cat: cv.stamp(["D.D.D", ".D.D."], mx - 3, my, mp)
    case .open: cv.stamp(["DDDD", "DRrD", ".DD."], mx - 2, my, mp)
    case .yell: cv.stamp([".DD.", "DRRD", "DrRD", ".DD."], mx - 2, my, mp)
    case .yawn: cv.stamp([".DDD.", "DRRRD", "DRrRD", "DRRRD", ".DDD."], mx - 3, my - 1, mp)
    case .grin: cv.stamp(["DDDDD", "DRrRD", ".DDD."], mx - 3, my, mp)
    case .beam: cv.stamp(["DWWWD", "DRrRD", ".DDD."], mx - 3, my, mp)
    case .wobble: cv.stamp([".D.D.", "D.D.D"], mx - 3, my, mp)
    case .tongue: cv.stamp(["DDDD", ".DrD", "..D."], mx - 2, my, mp)
    case .pout: cv.stamp([".DD.", "D..D"], mx - 2, my, mp)
    case .smirk: cv.stamp(["...D", "DDD."], mx - 1, my, mp)
    case .ooh: cv.stamp([".D.", "DRD", ".D."], mx - 2, my, mp)
    }
    if c.sp.fangs, [Mouth.smile, .cat, .grin].contains(p.mouth) {
        cv.plot(mx, my + 2, 0xFFFFFF)
        if case .grin = p.mouth { cv.plot(mx - 2, my + 1, 0xFFFFFF) }
    }
    if c.sp.teeth, [Mouth.smile, .cat].contains(p.mouth) {
        cv.plot(mx - 1, my + 2, 0xFFFFFF); cv.plot(mx, my + 2, 0xFFFFFF)
        cv.plot(mx - 1, my + 3, mp["D"]!); cv.plot(mx, my + 3, mp["D"]!)
    }
}

func drawFeet(_ cv: inout Canvas, _ c: Ctx) {
    let p = c.p, rx = c.rx, cx = c.cx
    let footY = GROUND - 1.4
    var rampF = Ramp(c.L.shade)
    var frx = 2.3, fry = 1.5
    switch c.sp.feet {
    case .none: return
    case .slime(let col):
        cv.ellipse(cx, GROUND - 1.2 - max(0, p.lift - 1), rx * 1.05, 1.5, Ramp(col), glossy: true)   // off the ground with its body
        return
    case .big: frx = 2.9; fry = 1.8
    case .hooves(let col): rampF = Ramp(col)
    case .webbed(let col): rampF = Ramp(col); frx = 2.8; fry = 1.3
    case .talons(let col): rampF = Ramp(col); frx = 2.0; fry = 1.2
    case .insect:
        let leg = c.L.outline, end = GROUND - 1 - max(0, p.lift - 1)
        cv.line(cx - rx * 0.85, c.cy + c.ry * 0.45, cx - rx - 2, end, leg)
        cv.line(cx + rx * 0.85, c.cy + c.ry * 0.45, cx + rx + 2, end, leg)
    case .nubs: break
    }
    if c.sp.floats { return }
    func foot(_ x: Double, _ y: Double) {
        cv.ellipse(x, y, frx, fry, rampF)
        if case .talons(let col) = c.sp.feet {
            let t = Ramp(col).outline
            cv.plot(x - 2, y + 1, t); cv.plot(x + 2, y + 1, t)
        }
        if case .big = c.sp.feet {
            cv.plot(x + 1, y + 1, 0xFFF6E8); cv.plot(x + 2.5, y + 0.5, 0xFFF6E8)
        }
    }
    switch p.legs {
    case .stand:
        foot(cx - rx * 0.45, footY); foot(cx + rx * 0.45, footY)
    case .step(let s):
        foot(cx - rx * 0.45 - s * 1.6, footY - max(0, s) * 1.2)
        foot(cx + rx * 0.45 + s * 1.6, footY - max(0, -s) * 1.2)
    case .dangle(let k):
        let fy = c.bottom + 1.2
        foot(cx - rx * 0.4 - k * 0.6, fy + max(0, k) * 0.8)
        foot(cx + rx * 0.4 - k * 0.6, fy + max(0, -k) * 0.8)
    case .kick: break
    case .tucked:
        foot(cx - rx * 0.55, GROUND - 1.2); foot(cx + rx * 0.55, GROUND - 1.2)
    case .seated(let k):
        foot(cx - rx * 0.32 + 0.6, footY - max(0, k) * 1.1); foot(cx + rx * 0.42 + 0.6, footY - max(0, -k) * 1.1)
    }
}

/// Feet up behind it, swinging, for one lying on its tummy (they show over its back).
func drawKick(_ cv: inout Canvas, _ c: Ctx, _ k: Double) {
    if c.sp.floats { return }
    let r = Ramp(c.L.shade), x = c.cx - c.rx * 0.82, y = c.cy - c.ry * 0.62
    cv.ellipse(x - 0.6 + k * 0.5, y - max(0, k) * 2.6, 1.9, 1.9, r)
    cv.ellipse(x + 2.6 - k * 0.5, y - 0.8 - max(0, -k) * 2.6, 1.9, 1.9, r)
}

/// The top left corner of what it has in its lap: low enough to leave its face showing.
func lapTop(_ c: Ctx) -> Int { min(max(c.mouthY + 1, c.eyeY + 3), Int(GROUND) - 7) }

/// Where the front hand is when it reaches forward.
func frontHand(_ c: Ctx, _ k: Double) -> (Double, Double) {
    (min(24.5, c.cx + c.rx * 0.95 + 0.6), min(GROUND - 2, max(c.cy + c.ry * 0.25, Double(c.eyeY) + 2.6) - k * 2.6))
}

/// The tool in its front hand: a watering can that tips, a trowel, garden shears, a little mallet.
func drawTool(_ cv: inout Canvas, _ c: Ctx) {
    var k = 0.0
    if case .fwd(let f) = c.p.arms.1 { k = f }
    let (hx, hy) = frontHand(c, k)
    var x = Int(hx.rounded())
    let y = Int(hy.rounded())
    // No arm to hold it with: keep it right up against the body, so it doesn't hang in the air.
    if c.sp.noArms, case .none = c.p.tool {} else if c.sp.noArms {
        let edge = (0..<W).last { px in (y - 2...y + 1).contains { cv.get(px, $0) != nil } } ?? x
        x = min(x, edge + 1)
    }
    let wood = Ramp(0xB97A3E), steel = Ramp(0xC4D0D6), tin = Ramp(0x5FA3BC)
    let pal: [Character: UInt32] = ["o": tin.outline, "b": tin.base, "l": tin.light, "s": tin.shade, "w": wood.base, "v": wood.light, "W": wood.outline,
                                    "m": steel.base, "M": Ramp(0x6B7C86).outline, "h": steel.light, "d": 0x8FD3F4]
    switch c.p.tool {
    case .none: return
    case .can(let tip):
        if tip < 0.3 { cv.stamp([".oooo...", "o....o.o", "ollbbooo", "olbbbbo.", "obbbso..", ".oooo..."], x, y - 3, pal) }
        else if tip < 0.8 { cv.stamp([".ooo....", "olboo...", "olbbbo..", ".obbbboo", "..osso.o", "...oo..."], x, y - 4, pal) }
        else { cv.stamp(["..oooo..", ".olllbo.", ".obbbbo.", "..obbso.", "...osooo", "....o.od", ".....d.d"], x - 1, y - 5, pal) }
    case .trowel(let up):
        if up > 0.7 { cv.stamp(["...MM", "..MhM", "..MmM", ".vMM.", "wv...", "Ww..."], x, y - 5, pal) }
        else if up > 0.1 { cv.stamp(["Wvv...", ".WwMM.", "...MhM", "...MmM", "....M."], x, y - 1, pal) }
        else { cv.stamp(["Wv...", ".wM..", ".MhM.", ".MmM.", "..M.."], x, y - 1, pal) }
    case .shears(let open):
        if open { cv.stamp([".....M", "ww.MmM", "WwMhM.", "..Mm..", "WwMhM.", "ww.MmM", ".....M"], x, y - 3, pal) }
        else { cv.stamp(["ww....", "WwMMMM", "..MhhM", "WwMMMM", "ww...."], x, y - 2, pal) }
    case .book(let page):
        let bx = c.mx - 6, by = lapTop(c)
        var pal = pal; let leaf = Ramp(0x5FA84B)
        for (k, v) in ["c": 0xFFF6DC, "e": 0xD9C79A, "g": leaf.base, "L": leaf.light, "G": leaf.shade, "O": leaf.outline] as [Character: UInt32] { pal[k] = v }
        if page > 0.75 { cv.stamp([".ccc...", "ceccc..", ".cccec."], bx + 1, by - 2, pal) }
        else if page > 0.45 { cv.stamp([".ccc.", "ccecc", ".cec.", "..c.."], bx + 4, by - 3, pal) }
        else if page > 0 { cv.stamp(["...ccc.", "..cccec", ".cec.c."], bx + 5, by - 2, pal) }
        cv.stamp([".cccccOccccc.", "OgLggGOGggLgO", "OLgggGOGgggLO", "OggLgGOGgLggO", "OgLggGOGggLgO", "OgggGGOGGgggO", ".OOOOO.OOOOO."], bx, by, pal)
    case .list(let lines, let dip):
        let bx = c.mx - 5, by = lapTop(c)
        var pal = pal; let bark = Ramp(0xF3EAD8)
        for (k, v) in ["c": bark.base, "C": bark.shade, "O": bark.outline, "i": 0x5B4A3C, "t": 0x59A146, "f": 0x7CC6E8, "F": 0xD8F1FB] as [Character: UInt32] { pal[k] = v }
        cv.stamp(["OOOOOOOOOO", "OccccccccO", "OccccccccO", "OccccccccO", "OccccccccO", "OCCCCCCCCO"], bx, by, pal)
        for k in 0..<max(0, min(3, lines)) { cv.stamp(["t.iiii"], bx + 2, by + 1 + k * 2, pal) }
        if dip < 1 {   // the quill, on the line it's writing
            let qx = bx + 4 + Int(dip * 6), qy = by + 1 + min(2, lines) * 2
            cv.stamp(["...fF", "..fFf", "..Ff.", ".i...", "i...."], qx, qy - 4, pal)
        }
    case .lens:
        let ring = Ramp(0x9A6536), glass = Ramp(0xBFE9F7), d = facePalette(c)["D"]!
        let p: [Character: UInt32] = ["o": ring.outline, "r": ring.light, "b": glass.base, "w": 0xFFFFFF, "D": d, "h": ring.base]
        cv.stamp(["...ooo....", ".oorrroo..", ".orwbbro..", "orbDDDbro.", "orbDwDbro.", "orbDDDbro.", ".orbbbro..", ".oorrroho.", "...ooo.hho", "........oo"], c.rxp - 4, c.eyeY - 4, p)
    case .scope(let up):
        let w = Ramp(0xA8713F), p: [Character: UInt32] = ["o": w.outline, "b": w.base, "l": w.light, "s": w.shade, "g": 0xBFE9F7, "m": 0x6FAE4E]
        if up > 0.5 { cv.stamp(["......ooo.", "....oollgo", "..oollbbgo", "oollmbbgo.", "olbbmsoo..", "obssoo....", ".ooo......"], c.rxp - 1, c.eyeY - 5, p) }
        else { cv.stamp([".....oooo.", "oooooollgo", "ollmllbbgo", "obbmbbbbgo", "ooooossbgo", ".....oooo."], c.rxp - 1, c.eyeY - 2, p) }
    case .seeds(let t):
        let sx = min(27, c.cx + c.rx + 2), sy = c.cy - 1
        for (i, q) in [(0.0, 0.0), (1.8, 1.6), (3.2, -0.6)].enumerated() {
            cv.plot(sx + q.0 + t * 2.5, sy + q.1 - 2 + t * t * 7 + Double(i % 2), i == 1 ? 0x8A5A2E : 0xC98F4A)
        }
    case .mallet(let up):
        if up > 0.7 { cv.stamp(["WWWWW", "WvvwW", "WwwwW", "WWWWW", "..w..", ".Ww.."], x - 1, y - 6, pal) }
        else if up > 0.2 { cv.stamp(["...WW.", "..WvwW", ".wvwwW", "ww.WwW", "....W."], x, y - 3, pal) }
        else { cv.stamp(["...WWW", "...WvW", "wwwwwW", "WWWWwW", "...WWW"], x, y - 1, pal) }
    }
}

func drawArms(_ cv: inout Canvas, _ c: Ctx) {
    let cx = c.cx, cy = c.cy, rx = c.rx, ry = c.ry
    let ar = c.L
    let baseY = max(cy + ry * 0.3, Double(c.eyeY) + 3.2)
    func arm(_ a: Arm, _ side: Double) {
        let baseX = cx + side * (rx * 0.92)
        switch a {
        case .down: cv.ellipse(baseX, baseY, 1.2, 1.6, ar)
        case .tucked: break
        case .up: cv.ellipse(cx + side * (rx * 0.85), cy - ry * 0.6, 1.2, 1.8, ar)
        case .out: cv.ellipse(cx + side * (rx + 1.2), cy + ry * 0.1, 1.8, 1.2, ar)
        case .swing(let s): cv.ellipse(baseX + s * 0.8, baseY - abs(s) * 0.6, 1.2, 1.6, ar)
        case .flail(let s): cv.ellipse(cx + side * (rx + 1), cy - ry * 0.3 + s * 2.2, 1.3, 1.6, ar)
        case .wave(let s): cv.ellipse(cx + side * (rx * 0.9) + s, cy - ry * 0.75, 1.2, 1.8, ar)
        case .fwd(let k):
            let h = frontHand(c, k)
            cv.ellipse(side > 0 ? h.0 - 0.8 : cx + rx * 0.45, h.1 + (side > 0 ? 0 : 0.8), 1.5, 1.2, ar)
        case .chin: cv.ellipse(Double(c.mx) + 2.2, min(Double(c.mouthY) + 2.8, c.bottom - 1), 1.4, 1.5, ar)
        case .clap(let open):   // below the mouth, so the happy face shows
            cv.ellipse(cx + side * (1.3 + open * max(2.6, rx * 0.5)), min(Double(c.mouthY) + 4.6, c.bottom - 0.6) - open * 0.6, 1.5, 1.4, ar)
        case .cheek: cv.ellipse(Double(c.mx) + side * max(4, rx * 0.5), min(Double(c.mouthY) + 1.4, c.bottom - 1), 1.6, 1.7, ar)
        case .lap: cv.ellipse(Double(c.mx) + side * 6.2, Double(lapTop(c)) + 3.4, 1.5, 1.6, ar)
        case .eye: cv.ellipse(Double(c.rxp) + 3.6, Double(c.eyeY) + (c.p.toolIsLens ? 5.2 : 2.6), 1.5, 1.5, ar)
        case .scatter(let k): cv.ellipse(cx + rx * 0.75 + k * 3, baseY - max(0, k) * 3.4, 1.7, 1.3, ar)
        case .rub: cv.ellipse(side < 0 ? Double(c.lx) : Double(c.rxp) + 1, Double(c.eyeY) + 1.5, 1.6, 1.6, ar)
        }
    }
    arm(c.p.arms.0, -1); arm(c.p.arms.1, 1)
}
