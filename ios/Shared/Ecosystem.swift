import SwiftUI
import GremletsCore

/// The near part of the widgets' world, drawn as one place at one pixel size (the Mac art's: `a` points per pixel):
/// a big mossy tree with the acorn hut hanging from its branch, the Gremlets' mossy house on the ground with a
/// stepping-stone path, a stream with lily pads and a frog, grass, moss, rocks and flowers by season, and the life
/// in it — bees working the flowers, a snail on its rock, a ladybug, butterflies, a bird on the branch, fireflies over
/// the water at night, leaves coming down in autumn. Everything moves a little with the clock, so each refresh is a
/// new moment. The far landscape (sky, hills, weather) is `Scenery`'s.
struct Ecosystem {
    let sc: Scenery
    let size: Backdrop.Size

    /// Where things go for each widget size, as fractions of the width (the words live top-left; the Gremlets stand
    /// where GremletScene puts them).
    struct Layout {
        var tree: CGFloat?          // trunk centre (may be past the right edge)
        var branchY: CGFloat        // how far down the branch is, as a fraction of the ground line
        var hut: CGFloat?           // the hanging hut's centre
        var house: CGFloat?         // the mossy house's centre
        var stream: (back: CGFloat, front: CGFloat)?
        var rock: CGFloat
        var flowers: [CGFloat]
    }

    var layout: Layout {
        switch size {
        case .small: Layout(tree: 1.30, branchY: 0.52, hut: 0.78, house: nil, stream: (0.30, 0.10), rock: 0.50, flowers: [0.08, 0.58])
        case .medium: Layout(tree: 1.0, branchY: 0.20, hut: 0.84, house: 0.37, stream: (0.22, 0.06), rock: 0.48, flowers: [0.15, 0.27, 0.47, 0.75])
        case .large: Layout(tree: 0.97, branchY: 0.42, hut: 0.80, house: 0.66, stream: (0.30, 0.04), rock: 0.50, flowers: [0.16, 0.34, 0.52, 0.72])
        }
    }

    // MARK: Drawing

    func draw(_ ctx: GraphicsContext, canvas: CGSize, groundY: CGFloat, a: CGFloat) {
        let W = Int(canvas.width / a) + 1, H = Int(canvas.height / a) + 1, G = Int((groundY / a).rounded())
        let L = sc.look, light = L.light
        let dim = 0.25 + 0.75 * light
        let night = light < 0.6
        let mins = Int(sc.hour * 60)
        let lay = layout
        let season = sc.season, snowy = sc.snowy
        let fair = sc.overcast < 0.5 && sc.weather != .rain && sc.weather != .storm && sc.weather != .drizzle

        func h(_ x: Int, _ y: Int) -> Int {
            var v = UInt64(bitPattern: Int64(x &* 73_856_093 ^ y &* 19_349_663 ^ sc.seed &* 83_492_791))
            v = (v ^ (v >> 13)) &* 1_274_126_177; v ^= v >> 16
            return Int(v % 1_000_003)
        }
        func c(_ rgb: RGB, _ alpha: Double = 1) -> Color { rgb.scaled(dim).color(alpha) }
        func px(_ x: Int, _ y: Int, _ w: Int = 1, _ hh: Int = 1, _ col: Color) {
            guard w > 0, hh > 0 else { return }
            let x0 = (CGFloat(x) * a).rounded(.down), x1 = (CGFloat(x + w) * a).rounded(.down)
            let y0 = (CGFloat(y) * a).rounded(.down), y1 = (CGFloat(y + hh) * a).rounded(.down)
            ctx.fill(Path(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)), with: .color(col))
        }
        func glow(_ x: Double, _ y: Double, _ r: Double, _ col: RGB, _ alpha: Double) {
            let p = CGPoint(x: x * a, y: y * a), rr = r * a
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)),
                     with: .radialGradient(Gradient(colors: [col.color(alpha), col.color(0)]), center: p, startRadius: 0, endRadius: rr))
        }
        /// Mac art, `bottom` in pixels, one art pixel per scene pixel.
        @discardableResult
        func art(_ name: String, x: Int, bottom: Int, flip: Bool = false, lightTo: Double? = nil) -> (w: Int, h: Int)? {
            guard let cg = ArtBook.image(name) else { return nil }
            let r = CGRect(x: CGFloat(x) * a, y: CGFloat(bottom - cg.height) * a, width: CGFloat(cg.width) * a, height: CGFloat(cg.height) * a)
            var g = ctx
            let d = lightTo ?? dim
            if d < 0.98 { g.addFilter(.colorMultiply(Color(red: d, green: d, blue: min(1, d * 1.12)))) }
            if flip { g.translateBy(x: r.midX, y: 0); g.scaleBy(x: -1, y: 1); g.translateBy(x: -r.midX, y: 0) }
            g.draw(g.resolve(Image(decorative: cg, scale: 1).interpolation(.none)), in: r)
            return (cg.width, cg.height)
        }
        func fx(_ f: CGFloat) -> Int { Int(f * CGFloat(W)) }

        // Palette for the season.
        let grassTop = snowy ? RGB(0.90, 0.94, 0.99) : (season == .autumn ? RGB(0.55, 0.66, 0.30) : RGB(0.45, 0.72, 0.32))
        let grassDark = snowy ? RGB(0.72, 0.80, 0.90) : grassTop.scaled(0.72)
        let moss = snowy ? RGB(0.80, 0.88, 0.95) : RGB(0.30, 0.58, 0.25), mossHi = snowy ? RGB(0.95, 0.97, 1) : RGB(0.56, 0.82, 0.38)
        let bark = RGB(0.40, 0.27, 0.18), barkDark = RGB(0.27, 0.18, 0.12), barkHi = RGB(0.55, 0.39, 0.26)
        let leafSets: [RGB]
        switch season {
        case .spring: leafSets = [RGB(0.86, 0.55, 0.70), RGB(0.97, 0.74, 0.84), RGB(1.0, 0.90, 0.94)]
        case .summer: leafSets = [RGB(0.20, 0.45, 0.24), RGB(0.32, 0.62, 0.30), RGB(0.55, 0.80, 0.40)]
        case .autumn: leafSets = [RGB(0.65, 0.28, 0.14), RGB(0.88, 0.50, 0.18), RGB(0.98, 0.76, 0.32)]
        case .winter: leafSets = [RGB(0.20, 0.30, 0.28), RGB(0.30, 0.42, 0.36), RGB(0.92, 0.95, 1.0)]
        }

        // 1. The stream, winding from the back to the front edge.
        var water = Set<Int>()   // x positions of water at the ground line's first rows (no grass there)
        if let s = lay.stream {
            let x0 = Double(fx(s.back)), x1 = Double(fx(s.front)), rows = H - G
            let surface = snowy ? RGB(0.82, 0.90, 0.98) : L.bottom.mix(L.top, 0.35).mix(RGB(0.35, 0.55, 0.75), 0.35)
            let sand = RGB(0.70, 0.62, 0.46), deep = surface.scaled(0.72).mix(RGB(0.15, 0.30, 0.45), 0.35)
            for r in 0..<rows {
                let t = Double(r) / Double(max(1, rows - 1))
                let cx = x0 + (x1 - x0) * t + 5 * sin(t * 4.2 + Double(sc.seed % 7))
                let half = 2.5 + 11 * t * t + 2 * t
                let l = Int((cx - half).rounded()), w = max(3, Int(half * 2))
                // Sandy banks with pebbles, then the water: lighter at the edges, deep down the middle.
                px(l - 2, G + r, 2, 1, c(sand)); px(l + w, G + r, 2, 1, c(sand.scaled(0.85)))
                if h(r, 404) % 4 == 0 { px(l - 2 + h(r, 405) % 2, G + r, 1, 1, c(RGB(0.55, 0.55, 0.56))) }
                px(l, G + r, w, 1, c(surface))
                if w > 5 { px(l + w / 4, G + r, w / 2, 1, c(deep)) }
                px(l, G + r, 1, 1, c(surface.mix(RGB(1, 1, 1), 0.25)))
                if r < 3 { for x in (l - 1)...(l + w) { water.insert(x) } }
                // Glints drifting downstream with the minutes.
                if !snowy && (r + mins / 2) % 5 == 0 { px(l + 1 + (r * 3 + mins) % max(1, w - 2), G + r, 2, 1, Color.white.opacity(night ? 0.25 : 0.55)) }
                // Stones in the water and on the banks.
                if h(r, 401) % 9 == 0 { px(l + h(r, 402) % max(1, w), G + r, 2, 1, c(RGB(0.55, 0.56, 0.58))) }
                if h(r, 403) % 7 == 0 { px(l - 3, G + r, 2, 1, c(RGB(0.60, 0.60, 0.62))) }
            }
            // Reeds where it starts, lily pads and a frog where it's wide.
            if !snowy {
                for k in 0..<4 { let rx = Int(x0) + 3 + k; px(rx, G - 3 - k % 2, 1, 4 + k % 2, c(RGB(0.32, 0.52, 0.26))) }
                px(Int(x0) + 4, G - 4, 1, 2, c(RGB(0.48, 0.32, 0.20)))   // a cattail
                if rows > 10 {
                    let t = 0.7, ly = G + Int(Double(rows - 1) * t)
                    let lcx = Int(x0 + (x1 - x0) * t + 3 * sin(t * 5.5 + Double(sc.seed % 7)))
                    px(lcx - 3, ly, 3, 1, c(RGB(0.30, 0.62, 0.30))); px(lcx + 2, ly + 1, 2, 1, c(RGB(0.30, 0.62, 0.30)))
                    if season != .winter && (season == .summer || season == .spring) { px(lcx - 2, ly - 1, 1, 1, c(RGB(1, 0.75, 0.85))) }
                    if fair && !night {
                        // The frog, sitting on the pad.
                        let f = RGB(0.36, 0.66, 0.30)
                        px(lcx - 3, ly - 2, 3, 2, c(f)); px(lcx - 3, ly - 3, 1, 1, c(f)); px(lcx - 1, ly - 3, 1, 1, c(f))
                        px(lcx - 3, ly - 3, 1, 1, Color.black.opacity(0.8)); px(lcx - 1, ly - 3, 1, 1, Color.black.opacity(0.8))
                    }
                }
            }
        }

        // 2. The big tree, half in the picture, its branch holding the hut. (Behind the house and the ground life.)
        if let tf = lay.tree {
            let tx = fx(tf), branchY = Int(CGFloat(G) * lay.branchY) + 6
            let tw = 9
            // Roots into the moss.
            for k in 0..<4 { px(tx - tw / 2 - 4 + k, G - 3 + k, 3, 1, c(bark)); px(tx + tw / 2 + 1 + k, G - 3 + k, 3, 1, c(barkDark)) }
            // Trunk, with bark streaks and moss climbing its shady side.
            for y in -2..<G {
                px(tx - tw / 2, y, tw, 1, c(bark))
                px(tx - tw / 2, y, 2, 1, c(barkHi))
                px(tx + tw / 2 - 2, y, 2, 1, c(barkDark))
                if h(y, 411) % 4 == 0 { px(tx - 1 + h(y, 412) % 3, y, 1, 2, c(barkDark)) }
                if y > branchY && h(y, 413) % 3 != 0 { px(tx + tw / 2 - 3, y, 2 + h(y, 414) % 2, 1, c(moss)) }
            }
            px(tx - 1, G - 14, 3, 4, c(RGB(0.15, 0.10, 0.08)))   // a knot hole
            // The branch, reaching left, mossy on top.
            if let hf = lay.hut {
                let bx = fx(hf) - 14
                for x in bx..<(tx - tw / 2 + 1) {
                    let t = Double(x - bx) / Double(max(1, tx - bx))
                    let y = branchY - Int(3 * (1 - t) * (1 - t))
                    let th = 2 + Int(2 * t)
                    px(x, y, 1, th, c(bark)); px(x, y + th - 1, 1, 1, c(barkDark))
                    px(x, y - 1, 1, 1, c(h(x, 415) % 3 == 0 ? mossHi : moss))
                    if snowy { px(x, y - 1, 1, 1, c(RGB(0.95, 0.97, 1))) }
                }
                // Leafy tufts along it.
                if season != .winter { for k in 0..<3 { let lx = bx + 4 + k * 9; leafClump(lx, branchY - 3, 4, leafSets, px: px, c: c, h: h) } }
            }
            // Canopy: big shaded clumps, mostly above the top edge, with vines hanging out of it.
            if season != .winter || true {
                let clumps: [(Int, Int, Int)] = [(tx - 14, branchY - 12, 11), (tx + 2, branchY - 16, 13), (tx - 26, branchY - 8, 8), (tx + 12, branchY - 6, 9)]
                // (The small widget only sees the branch: its words fill the top.)
                for (cx, cy, r) in clumps where season != .winter && size != .small { leafClump(cx, cy, r, leafSets, px: px, c: c, h: h) }
                if season == .winter {
                    // Bare limbs with snow on them.
                    for k in 0..<5 {
                        let ex = tx - 6 - k * 6, ey = branchY - 10 - (k % 2) * 6
                        var x = tx, y = branchY - 2
                        while x > ex { px(x, y, 2, 1, c(barkDark)); px(x, y - 1, 2, 1, c(RGB(0.95, 0.97, 1))); x -= 1; if h(x, 416 + k) % 3 == 0 { y -= 1 }; if y < ey { break } }
                    }
                }
                // Vines.
                for k in 0..<6 {
                    let vx = tx - 30 + k * 7 + h(k, 417) % 3, vy = branchY - 4 + h(k, 418) % 4, len = 6 + h(k, 419) % 12
                    guard vx < W, vx > fx(lay.hut ?? 0) + 8 || vx < fx(lay.hut ?? 0) - 9 else { continue }
                    for j in 0..<len {
                        px(vx + (j / 5) % 2, vy + j, 1, 1, c(RGB(0.24, 0.46, 0.24)))
                        if j % 3 == 1 && season != .winter { px(vx + (j / 5) % 2 + (j % 2 == 0 ? 1 : -1), vy + j, 1, 1, c(leafSets[1])) }
                    }
                }
            }
            // The hut, hanging on two ropes.
            if let hf = lay.hut, let hut = ArtBook.image(night || sc.mood == .thinking ? "acorn-lit" : "acorn") {
                let hx = fx(hf) - hut.width / 2
                let ropeTop = branchY - 1, hutTop = branchY + 5
                for rx in [hx + 9, hx + 20] { px(rx, ropeTop, 1, hutTop - ropeTop + 2, c(RGB(0.70, 0.55, 0.35))) }
                if night { glow(Double(hx + 14), Double(hutTop + 14), 14, RGB(1, 0.75, 0.4), 0.35) }
                art(night || sc.mood == .thinking ? "acorn-lit" : "acorn", x: hx, bottom: hutTop + hut.height, lightTo: night ? 0.9 : dim)
                // A bird perched on the branch by day.
                if !night && fair { art("bird-\(mins / 9 % 2)", x: hx + hut.width + 2, bottom: branchY) }
            }
        }

        // 3. The ground's edge: grass blades of two greens, moss patches, the odd mossy rock.
        for x in 0..<W where !water.contains(x) {
            let bh = 1 + h(x, 421) % 3
            px(x, G - bh, 1, bh, c(h(x, 422) % 3 == 0 ? grassDark : grassTop))
            if h(x, 423) % 5 == 0 { px(x, G - bh - 1, 1, 1, c(grassTop.mix(RGB(1, 1, 1), 0.2))) }
        }
        for k in 0..<max(3, W / 25) {
            let mx = h(k, 431) % W, mw = 4 + h(k, 432) % 6
            guard !water.contains(mx) else { continue }
            px(mx, G - 1, mw, 1, c(moss)); px(mx + 1, G - 2, mw - 2, 1, c(mossHi))
        }
        // A mossy rock with a snail making its rounds on it.
        let rx = fx(lay.rock)
        px(rx - 4, G - 4, 8, 4, c(RGB(0.52, 0.52, 0.56))); px(rx - 3, G - 5, 6, 1, c(RGB(0.60, 0.60, 0.64)))
        px(rx - 4, G - 5, 5, 1, c(moss)); px(rx - 3, G - 6, 3, 1, c(mossHi)); px(rx + 2, G - 2, 2, 1, c(RGB(0.42, 0.42, 0.46)))
        if season != .winter && !night {
            let along = (mins / 3) % 14
            art("critter-snail-\(mins % 6)", x: rx - 9 + along, bottom: along < 7 ? G - 5 : G + 1, flip: (mins / 42) % 2 == 1)
        }

        // 4. Flowers, in little clusters of one kind, with life around them.
        let kinds: [(petal: RGB, eye: RGB)]
        switch season {
        case .spring: kinds = [(RGB(1, 1, 1), RGB(1, 0.85, 0.3)), (RGB(0.75, 0.62, 0.98), RGB(0.95, 0.9, 0.6)), (RGB(1, 0.72, 0.84), RGB(1, 0.9, 0.5))]
        case .summer: kinds = [(RGB(0.95, 0.30, 0.25), RGB(0.2, 0.1, 0.1)), (RGB(1, 0.88, 0.30), RGB(0.6, 0.35, 0.1)), (RGB(1, 1, 1), RGB(1, 0.85, 0.3))]
        case .autumn: kinds = [(RGB(0.90, 0.55, 0.20), RGB(0.5, 0.25, 0.1)), (RGB(0.75, 0.40, 0.60), RGB(0.95, 0.85, 0.5))]
        case .winter: kinds = []
        }
        var heads: [(Int, Int)] = []
        if !kinds.isEmpty {
            for (i, f) in lay.flowers.enumerated() {
                let cx = fx(f), kind = kinds[(i + sc.seed) % kinds.count]
                for j in 0..<(3 + h(i, 441) % 3) {
                    let x = cx + j * 2 - 3 + h(j, 442 + i) % 2, top = G - 3 - h(j, 443 + i) % 3
                    guard !water.contains(x) else { continue }
                    px(x, top + 1, 1, G - top - 1, c(RGB(0.28, 0.52, 0.26)))
                    px(x - 1, top, 3, 1, c(kind.petal)); px(x, top - 1, 1, 1, c(kind.petal)); px(x, top, 1, 1, c(kind.eye))
                    heads.append((x, top))
                }
            }
        }
        if fair && !night && !heads.isEmpty && season != .winter {
            // Bees circling a cluster; a ladybug on a flower; butterflies.
            let (bx, by) = heads[(mins / 10) % heads.count]
            for b in 0..<2 {
                let ang = Double(mins * (3 + b)) * 0.37 + Double(b) * 2.6
                art("critter-bee-\((mins + b) % 2)", x: bx + Int(7 * cos(ang)) - 4, bottom: by - 3 + Int(4 * sin(ang)))
            }
            let (lx, ly) = heads[(mins / 17 + 1) % heads.count]
            art("critter-ladybug-\(mins % 4)", x: lx - 4, bottom: ly + 1)
            let wings = [RGB(1, 0.85, 0.3), RGB(0.95, 0.55, 0.85), RGB(0.55, 0.80, 1)]
            for k in 0..<2 {
                let (fx0, fy0) = heads[(k * 5 + mins / 7) % heads.count]
                let x = fx0 + 3 + Int(4 * sin(Double(mins + k * 9) * 0.5)), y = fy0 - 7 - k * 3
                let up = (mins + k) % 2 == 0
                px(x, y, 1, up ? 1 : 2, c(wings[k])); px(x + 2, y, 1, up ? 1 : 2, c(wings[k])); px(x + 1, y + 1, 1, 1, Color.black.opacity(0.6))
            }
        }

        // 5. The mossy house, a stepping-stone path down from its door, and the barrel.
        if let hf = lay.house {
            let lit = night || sc.mood == .thinking || sc.mood == .waiting
            let name = "house-\(sc.seasonName)" + (lit ? "-lit" : "")
            if let img = ArtBook.image(name) {
                let hx = fx(hf) - img.width / 2
                if lit { glow(Double(hx) + Double(img.width) / 2, Double(G - 12), 18, RGB(1, 0.8, 0.4), 0.30) }
                art(name, x: hx, bottom: G + 1, lightTo: lit ? max(dim, 0.8) : dim)
                art(night ? "barrel-night" : "barrel", x: hx + img.width + 1, bottom: G + 1)
                // Path stones.
                for k in 0..<5 {
                    let sx = hx + img.width / 2 - 1 + k * 2 - k / 2 + (k % 2), sy = G + 2 + k * 3
                    guard sy < H - 1 else { break }
                    px(sx, sy, 3, 2, c(RGB(0.64, 0.62, 0.58))); px(sx, sy, 3, 1, c(RGB(0.74, 0.72, 0.68)))
                }
                // Smoke while Claude works; a lantern and a "!" when it needs you; a flag when it's done.
                if sc.mood == .thinking {
                    for s in 0..<6 { px(hx + img.width - 6 + (s % 2), G - img.height - 2 - s * 2, 2, 1, RGB(0.92, 0.92, 0.96).color(0.6 - Double(s) * 0.09)) }
                }
                if sc.mood == .waiting {
                    px(hx - 4, G - 10, 1, 10, c(barkDark))
                    glow(Double(hx - 4), Double(G - 11), 9, RGB(1, 0.6, 0.25), 0.75)
                    px(hx - 5, G - 12, 3, 2, RGB(1, 0.75, 0.35).color)
                    // The "!" hangs on the lantern post, below the words.
                    let sx = hx - 5, sy = G - 21
                    px(sx - 1, sy, 4, 7, RGB(1, 0.86, 0.32).color)
                    px(sx, sy + 1, 2, 3, RGB(0.35, 0.2, 0.1).color); px(sx, sy + 5, 2, 1, RGB(0.35, 0.2, 0.1).color)
                }
                if sc.mood == .done {
                    px(hx - 3, G - 14, 1, 14, c(barkDark))
                    px(hx - 2, G - 14, 5, 3, RGB(0.30, 0.75, 0.40).color); px(hx - 2, G - 11, 3, 1, RGB(0.30, 0.75, 0.40).color)
                }
            }
        }

        // Texture across the whole meadow, thicker towards the front, so it reads as grass and not as paint.
        for y in (G + 1)..<H {
            let depth = Double(y - G) / Double(max(1, H - G))
            let n = Int(Double(W) * (0.03 + 0.06 * depth))
            for k in 0..<n {
                let x = h(k, 480 + y) % W
                guard !water.contains(x) || y > G + 2 else { continue }
                px(x, y, 1 + Int(depth * 2), 1, c(h(k, 481 + y) % 2 == 0 ? grassDark : grassTop.mix(RGB(1, 1, 1), 0.12), 0.35 + 0.30 * depth))
            }
        }
        // A second row of flowers and ferns nearer the front (the bigger sizes, where there's room below the Gremlets).
        if size != .small && !kinds.isEmpty {
            for k in 0..<(size == .large ? 5 : 3) {
                let x = 10 + h(k, 491) % max(1, W - 20), y = G + 6 + h(k, 492) % max(1, min(14, H - G - 8))
                let kind = kinds[(k + 1) % kinds.count]
                for j in 0..<3 {
                    let fx0 = x + j * 2 - 2, top = y - 2 - (j % 2)
                    px(fx0, top + 1, 1, y - top, c(RGB(0.28, 0.52, 0.26)))
                    px(fx0 - 1, top, 3, 1, c(kind.petal)); px(fx0, top, 1, 1, c(kind.eye))
                }
                // A fern beside them.
                for j in 0..<4 { px(x + 5 + j, y - 1 - j, 1, 1, c(RGB(0.26, 0.50, 0.26))); px(x + 5 + j, y - j + 1, 1, 1, c(RGB(0.22, 0.44, 0.22))) }
            }
        }
        // A ring of mushrooms by the water.
        if let s = lay.stream, season != .winter {
            let mx = fx(s.back) + 10, my = G + 4
            for k in 0..<4 {
                let x = mx + k * 3 - (k % 2), y = my + (k % 2) * 2
                px(x - 1, y - 2, 3, 1, c(RGB(0.82, 0.30, 0.22))); px(x, y - 3, 1, 1, c(RGB(0.82, 0.30, 0.22)))
                px(x, y - 2, 1, 1, c(RGB(1, 1, 1))); px(x, y - 1, 1, 2, c(RGB(0.95, 0.9, 0.82)))
            }
        }

        // 6. Small things in the grass at the very front: tufts, a mushroom pair, fallen leaves in autumn.
        for k in 0..<max(4, W / 12) {
            let x = h(k, 451) % W, y = H - 1 - h(k, 452) % 4
            guard y > G + 3 else { continue }
            px(x, y - 2, 1, 3, c(grassDark)); px(x + 1, y - 1, 1, 2, c(grassDark)); px(x - 1, y - 1, 1, 2, c(grassDark))
        }
        if season == .autumn || season == .summer {
            let mx = fx(lay.rock) + 9
            px(mx, G - 3, 3, 1, c(RGB(0.85, 0.25, 0.20))); px(mx + 1, G - 4, 1, 1, c(RGB(0.85, 0.25, 0.20))); px(mx + 1, G - 3, 1, 1, c(RGB(1, 1, 1)))
            px(mx + 1, G - 2, 1, 2, c(RGB(0.95, 0.9, 0.82)))
        }
        if season == .autumn, let tf = lay.tree {
            for k in 0..<7 {
                let x = fx(tf) - 40 + (h(k, 461) + mins * (k % 3 + 1)) % 40, y = (h(k, 462) + mins * 2) % max(1, G)
                px(x, y, 1, 1, c(leafSets[k % 3]))
            }
        }

        // 7. Night: fireflies over the water and round the tree.
        if night && sc.season != .winter && (sc.weather == nil || sc.weather == .clear || sc.weather == .cloudy) {
            for k in 0..<7 {
                let base = k < 4 ? (lay.stream.map { fx($0.back) } ?? 10) : (lay.tree.map { fx($0) - 25 } ?? W / 2)
                let x = base + (h(k, 471) + mins * (k % 3 + 1)) % 22 - 11, y = G - 4 - (h(k + mins, 472) % 12)
                glow(Double(x) + 0.5, Double(y) + 0.5, 3, RGB(0.85, 1, 0.45), 0.55)
                px(x, y, 1, 1, RGB(0.95, 1, 0.6).color)
            }
        }
    }

    /// A round, shaded clump of leaves: dark underneath, light on top, ragged at the edge.
    private func leafClump(_ cx: Int, _ cy: Int, _ r: Int, _ tones: [RGB],
                           px: (Int, Int, Int, Int, Color) -> Void, c: (RGB, Double) -> Color, h: (Int, Int) -> Int) {
        for dy in -r...r {
            for dx in -r...r {
                let d = Double(dx * dx + dy * dy) / Double(r * r)
                guard d <= 1 else { continue }
                if d > 0.75 && h(cx + dx, cy + dy) % 3 == 0 { continue }   // ragged edge
                let shade = Double(dy) / Double(r) * 0.8 - Double(dx) / Double(r) * 0.25
                let tone = shade > 0.35 ? tones[0] : (shade < -0.35 ? tones[2] : tones[1])
                px(cx + dx, cy + dy, 1, 1, c(tone, 1))
            }
        }
    }
}

extension Scenery {
    var seasonName: String {
        switch season { case .spring: "spring"; case .summer: "summer"; case .autumn: "autumn"; case .winter: "winter" }
    }
}
