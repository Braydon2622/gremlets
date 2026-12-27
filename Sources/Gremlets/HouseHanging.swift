import AppKit
import GremletsCore

/// One of the hanging homes, taken apart so its pieces can move on their own: the still picture (`body`), what lights
/// up in it (`lights`, laid over it and faded in), its leaves in three poses (`foliage`: leaning left, still, leaning
/// right) and the things that hang from it. All three pictures share one size and origin (art pixels, bottom left).
struct HousePicture {
    /// Something that swings from a point on the house: its picture hangs by the middle of its top edge.
    struct Hanger { let unlit: CGImage, lit: CGImage; let x: Double, top: Double; let lag: Double }
    let body: CGImage, lights: CGImage, foliage: [CGImage]
    let hangers: [Hanger]
    /// The top of the chimney.
    let chimney: (x: Double, y: Double)
    /// Where the light spills from (the middle of the big window).
    let window: (x: Double, y: Double)

    /// Everything laid together, hanging still: for postcards, previews and exports.
    func still(lit: Bool, cropLeft: Int = 0) -> CGImage {
        let w = body.width, h = body.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return body }
        ctx.interpolationQuality = .none
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(body, in: all)
        if lit { ctx.draw(lights, in: all) }
        ctx.draw(foliage[1], in: all)
        for g in hangers {
            let img = lit ? g.lit : g.unlit
            ctx.draw(img, in: CGRect(x: g.x - Double(img.width) / 2, y: g.top - Double(img.height), width: Double(img.width), height: Double(img.height)))
        }
        let img = ctx.makeImage() ?? body
        return cropLeft > 0 ? img.cropping(to: CGRect(x: cropLeft, y: 0, width: w - cropLeft, height: h)) ?? img : img
    }
}

/// Shared paints for the two hanging homes. The light comes from the upper left on both.
enum HousePaint {
    static let oak: [UInt32] = [0x6E4527, 0x8A5A33, 0xA8713F, 0xC28A52, 0xDBA96F]
    static let bark: [UInt32] = [0x3F2718, 0x5A3924, 0x775033, 0x946944, 0xB4875A]
    static let moss: [UInt32] = [0x2F6330, 0x44843A, 0x5E9E46, 0x7CBF55, 0xA2DC74]
    static let stone: [UInt32] = [0x5C5A56, 0x7C7972, 0x9A968C, 0xB9B4A8, 0xD3CEC1]
    static let iron: UInt32 = 0x3A2A1C, dark: UInt32 = 0x4A2C1A
    static let warm: UInt32 = 0xFFCF63, warmHi: UInt32 = 0xFFF0B8, warmLow: UInt32 = 0xF2A544
    static let night: UInt32 = 0x36425C, nightHi: UInt32 = 0x6F80A3
    static let petals: [UInt32] = [0xFF8FB1, 0xFFE45C, 0xFFFFFF, 0xB98CFF, 0x8FD3FF]
    static let bulbsLit: [UInt32] = [0xFFE45C, 0xFF9DB8, 0x9BDCFF, 0xC4F58A]
    static let bulbsOff: [UInt32] = [0xB3A56B, 0xB08A94, 0x86A3B5, 0x93AE78]

    /// The paint for a brightness, 0 (in shade) to 1 (facing the light).
    static func tone(_ p: [UInt32], _ v: Double) -> UInt32 { p[max(0, min(p.count - 1, Int((v * Double(p.count - 1)).rounded())))] }

    /// The pixels of `lit` that differ from `unlit`.
    static func difference(_ lit: PixelCanvas, _ unlit: PixelCanvas) -> CGImage {
        var out = PixelCanvas(lit.w, lit.h)
        for i in lit.px.indices where lit.px[i] != unlit.px[i] { out.px[i] = lit.px[i] }
        return out.image
    }

    /// Outlined, except for the small bright things (petals, spots, lights), which stay clean.
    static func outlined(_ cv: PixelCanvas, _ f: Double, keep: [UInt32]) -> PixelCanvas {
        var out = cv
        out.outline(f)
        for i in cv.px.indices { if let c = cv.px[i], keep.contains(c) { out.px[i] = c } }
        return out
    }

    /// The porch lantern (3 × 5 px): a ring, a cap, two rows of glass, a base.
    static func lantern(lit: Bool) -> CGImage {
        var cv = PixelCanvas(3, 5)
        cv.set(1, 4, iron)
        cv.hspan(0, 2, 3, 0x5A3924); cv.hspan(0, 2, 0, iron)
        for y in 1...2 { cv.set(0, y, lit ? warmLow : 0x8E7A52); cv.set(1, y, lit ? warmHi : 0xB9A67A); cv.set(2, y, lit ? warm : 0x7A6846) }
        return cv.image
    }

    /// Wind chimes (3 × 5 px): a bar, two reeds, and an acorn between them.
    static let chimes: CGImage = {
        var cv = PixelCanvas(3, 5)
        cv.hspan(0, 2, 4, 0x5A3924)
        cv.vspan(0, 2, 3, 0xD9C48A); cv.vspan(2, 1, 3, 0xB99A5C)
        cv.set(1, 3, iron); cv.set(1, 2, 0x5A3924); cv.set(1, 1, 0xC28A52)
        return cv.image
    }()

    /// Chimney smoke (8 × 12 px), twelve steps of a slow loop: two wisps rise, drift to the right and thin out.
    static let smoke: [CGImage] = (0..<12).map { f in
        var cv = PixelCanvas(8, 12)
        let shapes = [["ww"], [".w.", "wwg"], [".ww.", "wwwg", ".gg."], ["..w", "wg."], ["w.g"]]
        for k in 0..<2 {
            let t = (Double(f) / 12 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
            let rows = shapes[min(4, Int(t * 5))]
            let x = Int((t * 3.4 + sin(t * 2 * .pi) * 0.6).rounded()), y = Int((t * 9.4).rounded())
            for (j, row) in rows.enumerated() { for (i, ch) in row.enumerated() where ch != "." {
                cv.set(x + i, y + rows.count - 1 - j, ch == "w" ? 0xF0ECE4 : 0xC6BFB4)
            }}
        }
        return cv.image
    }
}

/// The oak house that hangs under the notch: an acorn cottage. Plank walls bulge out under a scaly acorn-cup roof with
/// moss down its sunny side, a round-topped door, a window with a flower box, a stone chimney, and a porch running out
/// to the right to a lantern on a post. (23 px wide; the porch is the bottom two rows; the door is at 9...12.)
///
/// It grows: a porch rail with ivy and acorn chimes (1), a loft in a smaller acorn (2), a rooftop sapling and a
/// flowering vine (3), a birdhouse on the post and a string of lights (4).
enum HangingHouseArt {
    private static var cache: [String: HousePicture] = [:]

    static func house(lit: Bool, month: Int = 6, mail: Bool = false, stage: Int = 0, daisies: Int = 3) -> CGImage {
        picture(month: month, mail: mail, stage: stage, daisies: daisies).still(lit: lit)
    }

    static func picture(month: Int, mail: Bool, stage: Int, daisies: Int) -> HousePicture {
        let key = "\(month)-\(mail)-\(stage)-\(min(daisies, 6))"
        if let c = cache[key] { return c }
        let off = body(lit: false, month: month, mail: mail, stage: stage, daisies: daisies)
        let on = body(lit: true, month: month, mail: mail, stage: stage, daisies: daisies)
        var hang = [HousePicture.Hanger(unlit: HousePaint.lantern(lit: false), lit: HousePaint.lantern(lit: true), x: 20.5, top: 9, lag: 0.9)]
        if stage >= 1 { hang.append(.init(unlit: HousePaint.chimes, lit: HousePaint.chimes, x: 16.5, top: 11, lag: 1.5)) }
        let p = HousePicture(body: off.image, lights: HousePaint.difference(on, off), foliage: (-1...1).map { leaves(lean: $0, month: month, stage: stage).image },
                             hangers: hang, chimney: (12.5, 19), window: (5, 7.5))
        if cache.count > 12 { cache.removeAll() }   // (only ever a few looks a day)
        cache[key] = p
        return p
    }

    private static func height(_ stage: Int) -> Int { stage >= 3 ? 30 : stage == 2 ? 27 : 20 }

    /// An acorn cup from `x0`...`x1`, its rim at `y`: rows of overlapping scales, brighter up and to the left.
    private static func cup(_ cv: inout PixelCanvas, rows: [(Int, Int)], y: Int) {
        let mid = Double(rows[0].0 + rows[0].1) / 2, half = Double(rows[0].1 - rows[0].0) / 2 + 0.5
        for (k, r) in rows.enumerated() {
            for x in r.0...r.1 {
                let across = (Double(x) - mid) / half
                var v = 0.52 - across * 0.3 + Double(k) / Double(rows.count) * 0.22
                // Scales four wide and two tall, each row set half a scale along: a dark notch, a bright shoulder.
                let col = (x + ((k + 1) / 2) * 2) % 4
                if col == 0 { v -= k % 2 == 1 ? 0.34 : 0.14 } else if col == 1 && k % 2 == 0 { v += 0.22 }
                if k == 0 { v = 0.1 + (across < -0.2 ? 0.12 : 0) }
                cv.set(x, y + k, HousePaint.tone(HousePaint.bark, v))
            }
        }
    }

    private static func body(lit: Bool, month: Int, mail: Bool, stage: Int, daisies: Int) -> PixelCanvas {
        typealias P = HousePaint
        var cv = PixelCanvas(23, height(stage))
        let glass = lit ? P.warm : P.night, glassHi = lit ? P.warmHi : P.nightHi

        // The porch: a beam, and planks along it.
        for x in 0...22 {
            cv.set(x, 0, x % 6 == 2 ? P.bark[0] : P.bark[1])
            cv.set(x, 1, x % 4 == 3 ? P.oak[0] : (x % 4 == 0 ? P.oak[3] : P.oak[2]))
        }
        // The walls: upright oak planks on a stone footing, rounding away from the light, shaded under the roof.
        for x in 1...14 { cv.set(x, 2, P.tone(P.stone, (x % 3 == 0 ? 0.25 : 0.75) - Double(x) * 0.02)) }
        for x in 1...14 { for y in 3...10 {
            var v = 0.82 - Double(x - 1) * 0.045
            if x % 3 == 2 { v -= 0.24 }
            if x == 1 { v = 0.72 }
            if x == 14 { v = 0.08 }
            if y == 10 { v -= 0.45 } else if y == 9 { v -= 0.2 }
            cv.set(x, y, P.tone(P.oak, v))
        }}
        cv.set(13, 4, P.oak[0]); cv.set(8, 6, P.oak[1])   // knots
        // The window, four panes in a frame, with curtains when somebody's home.
        cv.rect(2, 5, 6, 5, P.dark); cv.hspan(2, 7, 9, P.oak[1])
        cv.rect(3, 6, 4, 3, glass)
        cv.set(3, 8, glassHi); cv.set(4, 8, glassHi); cv.set(3, 7, glassHi)
        if lit { cv.set(6, 6, P.warmLow); cv.set(5, 6, P.warmLow); cv.set(6, 8, 0xE8909E); cv.set(6, 7, 0xE8909E) } else { cv.set(6, 6, 0x2A3348) }
        // The flower box: leaves to start the day, daisies as they bring them home.
        cv.hspan(2, 7, 3, P.oak[1]); cv.hspan(2, 7, 4, P.moss[2])
        for k in 0..<6 { cv.set(2 + k, k % 2 == 0 ? 4 : 5, k < daisies ? (k % 3 == 1 ? 0xFFE45C : 0xFFFFFF) : (k % 2 == 0 ? P.moss[3] : P.dark)) }
        // The door: an arch of lighter wood round dark boards, a brass knob, a doorstep.
        cv.rect(9, 3, 5, 5, P.oak[4]); cv.hspan(10, 12, 8, P.oak[4])
        cv.rect(10, 3, 3, 5, 0x7A3F26); cv.vspan(11, 3, 7, 0x8F4E2E); cv.set(12, 5, 0xFFD36B)
        cv.vspan(13, 3, 7, P.oak[2])
        cv.set(11, 7, lit ? P.warm : 0x5B6A86)   // a peephole pane
        cv.hspan(9, 13, 2, P.stone[4])
        // The chimney, behind the roof's shoulder.
        for y in 13...18 { cv.set(12, y, y % 2 == 0 ? P.stone[3] : P.stone[2]); cv.set(13, y, y % 2 == 0 ? P.stone[1] : P.stone[0]) }
        cv.hspan(11, 14, 18, P.stone[1]); cv.set(11, 18, P.stone[3])
        // The roof: an acorn's cup.
        cup(&cv, rows: [(0, 15), (0, 15), (0, 15), (1, 14), (1, 14), (2, 13), (4, 11)], y: 11)
        if stage < 2 { cv.hspan(6, 9, 18, P.bark[3]); cv.set(7, 19, P.bark[2]); cv.set(8, 19, P.bark[1]) }   // its stalk
        // Moss down the sunny side, thick at the top, ragged at its edge.
        let edge = [13, 12, 14, 13, 12, 14, 15, 16, 16, 17, 17, 17, 18, 18, 18, 18]
        for x in 0...11 { for y in edge[x]..<18 where cv.solid(x, y) {
            let top = !cv.solid(x, y + 1), hem = y == edge[x]
            cv.set(x, y, top ? P.moss[4] : hem ? P.moss[1] : (x * 5 + y * 3) % 7 < 2 ? P.moss[3] : P.moss[2])
        }}
        // Who left this? A letter against the doorpost.
        if mail { cv.rect(16, 2, 3, 2, 0xFFF4DC); cv.set(17, 3, 0xE0453A) }
        // The post at the porch's end, with an arm for the lantern.
        cv.vspan(22, 2, 9, P.bark[1]); cv.hspan(20, 22, 9, P.bark[2]); cv.set(21, 8, P.bark[1])

        if stage >= 1 {
            // A rail round the porch, and a bracket on the eaves for the chimes.
            for x in [15, 18, 21] { cv.vspan(x, 2, 3, P.oak[1]) }
            cv.hspan(15, 21, 4, P.oak[3])
            cv.set(16, 11, P.bark[1])
        }
        if stage >= 2 {
            // The loft: a smaller acorn, with a round window over its own flower box.
            for x in 3...9 { for y in 17...21 {
                var v = 0.9 - Double(x - 3) * 0.06
                if x == 5 || x == 8 { v -= 0.2 }
                if x == 9 { v = 0.2 }
                if y == 21 { v -= 0.3 }
                cv.set(x, y, P.tone(P.oak, v))
            }}
            for (x, y) in [(5, 18), (6, 18), (7, 18), (4, 19), (8, 19), (4, 20), (8, 20), (5, 21), (6, 21), (7, 21)] { cv.set(x, y, P.dark) }
            for (x, y) in [(5, 19), (6, 19), (7, 19), (5, 20), (6, 20), (7, 20)] { cv.set(x, y, x == 5 || (x == 6 && y == 20) ? glassHi : glass) }
            cv.hspan(4, 8, 17, P.moss[2]); cv.set(4, 18, 0xFF8FB1); cv.set(6, 18, 0xFFE45C); cv.set(8, 18, 0xFF8FB1)
            cup(&cv, rows: [(2, 10), (2, 10), (3, 9), (4, 8)], y: 22)
            for (x, y) in [(2, 23), (3, 24), (4, 24), (4, 25), (5, 25), (3, 23), (6, 25)] { cv.set(x, y, y >= 25 || x == 2 ? P.moss[4] : P.moss[2]) }
            if stage == 2 { cv.set(6, 26, P.bark[2]) }
        }
        if stage >= 3 {
            // The sapling's trunk (its leaves stir: see `leaves`), and a vine up the corner of the house.
            cv.vspan(6, 26, 27, P.bark[2])
            for (x, y) in [(14, 3), (14, 4), (13, 5), (14, 6), (14, 7), (13, 8), (14, 9), (14, 10)] { cv.set(x, y, y % 2 == 0 ? P.moss[3] : P.moss[1]) }
            cv.set(13, 6, 0xFF8FB1); cv.set(13, 9, 0xFFFFFF)
        }
        if stage >= 4 {
            // A birdhouse up on the post, and lights strung to it from the loft.
            cv.vspan(21, 10, 10, P.bark[1])
            cv.rect(20, 11, 3, 3, 0xC9693F); cv.vspan(22, 11, 13, 0x9A4A2C); cv.set(21, 12, P.iron)
            cv.hspan(19, 22, 14, P.bark[3]); cv.hspan(20, 22, 15, P.bark[2])
            let bulbs = lit ? P.bulbsLit : P.bulbsOff
            for x in 11...19 {
                let t = Double(x - 10) / 10
                let y = Int((22 - t * 7 - sin(t * .pi) * 1.8).rounded())
                cv.set(x, y, x % 2 == 1 ? bulbs[(x / 2) % bulbs.count] : P.iron)
            }
        }
        // The moss through the year.
        var r = ArtRNG(s: 9137)
        for y in 11..<cv.h { for x in 0...11 {
            guard let c = cv.get(x, y), P.moss.contains(c) else { continue }
            let roll = r.next()
            switch month {
            case 3, 4, 5: if roll < 0.2 { cv.set(x, y, roll < 0.1 ? 0xFF9DBB : 0xFFD6E6) }
            case 9, 10, 11: cv.set(x, y, c == P.moss[1] ? 0x8A4A2A : [0xD9853A, 0xC2562E, 0xE8B04A][Int(roll * 3)])
            case 12, 1, 2: if !cv.solid(x, y + 1) || !cv.solid(x, y + 2) { cv.set(x, y, 0xF1F6FF) }
            default: break
            }
        }}
        return P.outlined(cv, 0.62, keep: P.petals + P.bulbsLit + P.bulbsOff + [0xFFF4DC, 0xF1F6FF])
    }

    /// What the breeze moves: the potted fern, moss strands off the eaves, ivy on the rail, the sapling's crown.
    private static func leaves(lean d: Int, month: Int, stage: Int) -> PixelCanvas {
        typealias P = HousePaint
        var cv = PixelCanvas(23, height(stage))
        let autumn = (9...11).contains(month), winter = [12, 1, 2].contains(month)
        let leaf = autumn ? [0xB5532C, 0xD9853A, 0xF2B84A] as [UInt32] : [P.moss[1], P.moss[2], P.moss[4]]
        // Strands of moss: the ends swing.
        cv.set(1, 10, P.moss[1]); cv.set(1 + min(0, d), 9, P.moss[2])
        cv.set(4, 10, P.moss[1])
        if stage == 0 {
            // The fern in its pot.
            cv.hspan(17, 18, 2, 0xC2643A)
            cv.set(17, 3, P.moss[1]); cv.set(18, 3, P.moss[2]); cv.set(16 + max(0, d), 4, P.moss[3]); cv.set(18 + max(0, d), 4, P.moss[4])
        } else {
            // Ivy along the rail, a tendril hanging from it.
            for (x, y) in [(15, 4), (16, 4), (17, 4), (16, 3), (19, 4)] { cv.set(x, y, (x + y) % 2 == 0 ? P.moss[3] : P.moss[1]) }
            cv.set(16 + d, 2, P.moss[2])
            cv.set(17, 5, stage >= 3 ? 0xFF8FB1 : P.moss[3])
        }
        if stage >= 3 {
            // The sapling's crown, leaning a pixel with the breeze.
            if winter { for (x, y) in [(5, 28), (7, 28), (4, 29), (6, 29), (8, 29)] { cv.set(x, y, P.bark[2]) } } else {
                for (x, y, t) in [(5, 27, 0), (7, 27, 0), (4, 28, 1), (5, 28, 1), (6, 28, 0), (7, 28, 1), (8, 28, 0)] { cv.set(x, y, leaf[t]) }
                for (x, t) in [(5, 2), (6, 2), (7, 1)] { cv.set(x + d, 29, leaf[t]) }
                if !autumn { cv.set(4 + max(0, d), 28, 0xFF8FB1); cv.set(7, 28, 0xFFFFFF) }
            }
        }
        return P.outlined(cv, 0.78, keep: P.petals)
    }
}

/// The toadstool cottage in the top-left corner: a spotted red cap over a cream stem, with a round-topped door, a
/// round window, and a twig porch running out to the right to a lantern. (38 × 28 px; the same picture as before with
/// two more pixels on the left, so the cap's rim is whole. The porch top is two pixels up.)
///
/// It grows: a stepladder and a fern (1), bunting (2), an attic window and flowers on the cap (3), a birdhouse and
/// fairy lights under the rim (4).
enum NestHutArt {
    static let padLeft = 2
    private static var cache: [Int: HousePicture] = [:]

    /// The size and place of the original picture, for whatever draws it whole.
    static func hut(lit: Bool, stage: Int = 0) -> CGImage { picture(stage: stage).still(lit: lit, cropLeft: padLeft) }

    static func picture(stage: Int) -> HousePicture {
        if let c = cache[stage] { return c }
        let off = body(lit: false, stage: stage), on = body(lit: true, stage: stage)
        let p = HousePicture(body: off.image, lights: HousePaint.difference(on, off), foliage: (-1...1).map { leaves(lean: $0, stage: stage).image },
                             hangers: [.init(unlit: HousePaint.lantern(lit: false), lit: HousePaint.lantern(lit: true), x: 35.5, top: 8, lag: 0.9)],
                             chimney: (18, 26), window: (16.5, 8.5))
        cache[stage] = p
        return p
    }

    /// The cap's outline: the original's (the autumn leaves lie on it), rounded off at the rim.
    private static func capTop(_ x: Int) -> Int? { x < -2 || x > 23 ? nil : TopStructureArt.capTop(x) }

    private static func body(lit: Bool, stage: Int) -> PixelCanvas {
        typealias P = HousePaint
        var cv = PixelCanvas(38, 28)
        let o = padLeft
        let glass = lit ? P.warm : P.night, glassHi = lit ? P.warmHi : P.nightHi
        let cream: [UInt32] = [0xB49A74, 0xD2BA90, 0xEAD8B4, 0xF8EBCF, 0xFFF8E8]
        let red: [UInt32] = [0x8E2A2A, 0xB53A33, 0xD94C3C, 0xEC6A52, 0xF98F74]
        let spot: UInt32 = 0xFFF5E2, spotShade: UInt32 = 0xE9CDB4
        // The twig porch.
        for x in 0..<36 {
            cv.set(x + o, 0, x % 5 == 1 ? P.bark[0] : P.bark[1])
            cv.set(x + o, 1, x % 5 == 1 ? P.oak[0] : (x % 5 == 2 ? P.oak[3] : P.oak[2]))
        }
        // The chimney, behind the cap's shoulder.
        for y in 19...24 { cv.set(15 + o, y, y % 2 == 0 ? P.stone[3] : P.stone[2]); cv.set(16 + o, y, y % 2 == 0 ? P.stone[1] : P.stone[0]) }
        cv.hspan(14 + o, 17 + o, 25, P.stone[1]); cv.set(14 + o, 25, P.stone[3])
        // The stem: plump, lit from the left, in the cap's shade at the top.
        for y in 2...12 {
            let hw = [8, 7.4, 7, 7, 7, 7, 7, 7, 7, 7.1, 7.3][y - 2]
            for x in Int((11 - hw).rounded())...Int((11 + hw).rounded()) - 1 {
                let a = (Double(x) + 0.5 - 11) / hw
                var v = 0.82 - max(0, a + 0.15) * 0.75
                if y >= 11 { v -= 0.5 } else if y == 10 { v -= 0.25 }
                cv.set(x + o, y, P.tone(cream, v))
            }
        }
        // The gills under the rim, then the cap: a dome, brightest up and to the left, a dark lip along the bottom.
        for x in -1...22 { cv.set(x + o, 12, x % 2 == 0 ? 0xC9A57A : 0xEBD3AA) }
        for x in -2...23 {
            guard let top = capTop(x) else { continue }
            for y in 13...top {
                let a = (Double(x) + 0.5 - 11) / 13, b = (Double(y) - 13) / 10
                var v = 0.56 - a * 0.42 + b * 0.24 - a * a * 0.1
                if y == 13 { v -= 0.34 }
                if y == top && a < 0.35 { v += 0.12 }
                cv.set(x + o, y, P.tone(red, v))
            }
        }
        // Its spots, rounder ones near the middle, slivers at the edges.
        for (x, y, w, h) in [(3, 17, 3, 2), (9, 19, 3, 3), (16, 16, 3, 2), (10, 15, 2, 1), (0, 15, 1, 1), (21, 15, 1, 1), (6, 21, 2, 1), (14, 22, 1, 1)] where !(stage >= 3 && x == 3) {
            for dx in 0..<w { for dy in 0..<h {
                cv.set(x + dx + o, y + dy, (w > 1 && dx == w - 1 && dy == 0) || x > 15 && dy == 0 ? spotShade : spot)
            }}
        }
        // The door: an arch of light wood round dark boards, a brass knob, a mat.
        cv.rect(6 + o, 2, 5, 5, P.oak[3]); cv.hspan(7 + o, 9 + o, 7, P.oak[3]); cv.vspan(10 + o, 2, 6, P.oak[1])
        cv.rect(7 + o, 2, 3, 5, 0x7A4A28); cv.vspan(8 + o, 2, 6, 0x935C34); cv.set(9 + o, 4, 0xFFD36B)
        cv.hspan(6 + o, 10 + o, 1, 0xC2643A)
        // The round window and its sill.
        for (x, y) in [(13, 10), (14, 10), (15, 10), (12, 9), (12, 8), (12, 7), (16, 9), (16, 8), (16, 7)] { cv.set(x + o, y, y == 10 || x == 12 ? P.oak[2] : P.oak[0]) }
        for x in 13...15 { for y in 7...9 { cv.set(x + o, y, x == 13 || (x == 14 && y == 9) ? glassHi : glass) } }
        if lit { cv.set(15 + o, 7, P.warmLow) }
        cv.hspan(12 + o, 16 + o, 5, P.oak[2]); cv.set(13 + o, 6, 0xFFFFFF); cv.set(15 + o, 6, 0xFF8FB1); cv.set(14 + o, 6, P.moss[2]); cv.set(12 + o, 6, P.moss[3])
        // The stalk on top, and the lantern's post.
        cv.vspan(11 + o, 24, 26, P.bark[2])
        cv.vspan(35 + o, 2, 8, P.bark[1]); cv.hspan(33 + o, 34 + o, 8, P.bark[2])

        if stage >= 1 {
            for y in [3, 5] { cv.hspan(0 + o, 2 + o, y, P.oak[3]) }
            cv.vspan(0 + o, 2, 6, P.oak[1]); cv.vspan(2 + o, 2, 6, P.oak[0])
        }
        if stage >= 2 {
            cv.vspan(20 + o, 2, 9, P.bark[2])   // the bunting's other post
            cv.hspan(20 + o, 34 + o, 9, P.bark[1])
        }
        if stage >= 3 {
            // The attic window, a hood of cap over it.
            for (x, y) in [(5, 15), (6, 15), (7, 15), (4, 16), (8, 16), (4, 17), (8, 17), (5, 18), (6, 18), (7, 18)] { cv.set(x + o, y, y == 18 ? P.oak[3] : P.oak[1]) }
            for x in 5...7 { for y in 16...17 { cv.set(x + o, y, x == 5 || (x == 6 && y == 17) ? glassHi : glass) } }
        }
        if stage >= 4 {
            let bulbs = lit ? P.bulbsLit : P.bulbsOff
            for x in stride(from: 0, through: 22, by: 2) { cv.set(x + o, 11, bulbs[(x / 2) % bulbs.count]) }
            cv.vspan(28 + o, 2, 10, P.bark[2])
            cv.rect(27 + o, 11, 3, 3, 0xC9693F); cv.vspan(29 + o, 11, 13, 0x9A4A2C); cv.set(28 + o, 12, P.iron)
            cv.hspan(26 + o, 30 + o, 14, P.bark[3]); cv.hspan(27 + o, 29 + o, 15, P.bark[2])
        }
        return P.outlined(cv, 0.62, keep: P.petals + P.bulbsLit + P.bulbsOff + [spot])
    }

    /// The sprig on the stalk, the porch flowers, the fern, the bunting and the flowers on the cap.
    private static func leaves(lean d: Int, stage: Int) -> PixelCanvas {
        typealias P = HousePaint
        var cv = PixelCanvas(38, 28)
        let o = padLeft
        cv.set(12 + o, 26, P.moss[3]); cv.set(13 + o + min(0, d), 27, P.moss[4]); cv.set(10 + o, 25, P.moss[2]); cv.set(9 + o + max(0, d), 26, P.moss[3])
        for (k, (x, c)) in ([(23, 0xFF8FB1), (25, 0xFFE45C), (31, 0xFFFFFF)] as [(Int, UInt32)]).enumerated() {
            cv.set(x + o, 2, P.moss[1]); cv.set(x + o, 3, P.moss[3]); cv.set(x + o + (k == 1 ? -min(0, d) : max(0, d)), 4, c)
        }
        if stage >= 1 {
            cv.set(19 + o, 2, P.moss[1]); cv.set(19 + o, 3, P.moss[2])
            cv.set(18 + o + max(0, d), 4, P.moss[4]); cv.set(20 + o + max(0, d), 4, P.moss[3]); cv.set(17 + o, 3, P.moss[3]); cv.set(21 + o, 3, P.moss[2])
        }
        if stage >= 2 {
            // Bunting: little pennants, their tips blowing.
            let flags: [UInt32] = [0xE8574A, 0xFFD84F, 0x7FC4F2, 0xFF8FB1, 0xA6E070]
            for (k, x) in stride(from: 21, through: 31, by: 3).enumerated() where !(stage >= 4 && x == 27) {
                let c = flags[k % flags.count]
                cv.set(x + o, 8, c); cv.set(x + 1 + o, 8, c); cv.set(x + o + (d > 0 ? 1 : 0), 7, PixelCanvas.scale(c, 0.85))
            }
        }
        if stage >= 3 {
            for (x, c) in [(2, 0xFFE45C), (7, 0xFF8FB1), (19, 0x8FD3FF)] as [(Int, UInt32)] {
                if let t = TopStructureArt.capTop(x) { cv.set(x + o, t + 1, P.moss[3]); cv.set(x + o + (x == 7 ? max(0, d) : 0), t + 2, c) }
            }
        }
        return P.outlined(cv, 0.8, keep: P.petals + [0xE8574A, 0xFFD84F, 0x7FC4F2, 0xA6E070])
    }
}
