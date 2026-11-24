import SwiftUI
import GremletsCore

/// The widgets' landscape: a little pixel-art world drawn fresh for each moment. The sky follows the real clock
/// (sunrise, a sun or moon crossing on its arc, sunset, stars), the trees and ground follow the season (blossom,
/// summer green, autumn leaves, snow), and the Gremlets' cottage shows what Claude is up to: a lit window and a
/// smoking chimney while it works, a glowing lantern when it needs you, a flag when it's done.
struct Diorama: View {
    var date: Date
    var mood: TerrariumStatus.State? = nil
    /// Share of the height that's ground.
    var ground: CGFloat = 0.28
    /// Where the cottage stands, 0...1 across (nil: no cottage).
    var cottageAt: CGFloat? = 0.84
    /// Size of one "pixel", in points.
    var pixel: CGFloat = 4
    /// The real weather at the Mac (rain, snow, fog, storms), nil for fair.
    var weather: Sky? = nil
    /// Which of the Mac's homes stands at `cottageAt`.
    var home: Home = .house

    enum Home { case house, office }

    var body: some View {
        Canvas { ctx, size in
            Scenery(date: date, mood: mood, weather: weather).draw(ctx, size: size, ground: ground, cottageAt: cottageAt, p: pixel, home: home)
        }
    }
}

/// Where each widget size puts the ground line and the cottage (the scenes stand the Gremlets on the same line).
enum Backdrop {
    static func ground(_ size: Size) -> CGFloat {
        switch size { case .small: 0.30; case .medium: 0.30; case .large: 0.47 }
    }
    static func cottage(_ size: Size) -> CGFloat? {
        switch size { case .small: 0.80; case .medium: 0.89; case .large: 0.74 }
    }
    /// The large widget has room for the office the Gremlets built; the others get the mossy house.
    static func home(_ size: Size) -> Diorama.Home { size == .large ? .office : .house }
    enum Size { case small, medium, large }
}

struct RGB: Equatable {
    var r, g, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    func scaled(_ k: Double) -> RGB { RGB(min(1, r * k), min(1, g * k), min(1, b * k)) }
    var color: Color { Color(red: r, green: g, blue: b) }
    func color(_ a: Double) -> Color { Color(red: r, green: g, blue: b).opacity(a) }
}

enum Season {
    case winter, spring, summer, autumn
    init(_ d: Date) {
        switch Calendar.current.component(.month, from: d) {
        case 12, 1, 2: self = .winter
        case 3, 4, 5: self = .spring
        case 6, 7, 8: self = .summer
        default: self = .autumn
        }
    }
}

struct Scenery {
    let hour: Double
    let season: Season
    let mood: TerrariumStatus.State?
    let weather: Sky?
    let seed: Int

    init(date: Date, mood: TerrariumStatus.State? = nil, weather: Sky? = nil) {
        let c = Calendar.current.dateComponents([.hour, .minute, .day, .month], from: date)
        hour = Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60
        season = Season(date)
        self.mood = mood
        self.weather = weather
        seed = (c.month ?? 1) * 31 + (c.day ?? 1)
    }

    /// How grey the sky is.
    var overcast: Double {
        switch weather {
        case .cloudy: 0.45
        case .fog: 0.55
        case .drizzle: 0.5
        case .rain: 0.62
        case .storm: 0.82
        case .snow: 0.45
        case .clear, nil: 0
        }
    }
    /// Snow on the ground, roofs and trees: winter, or snowing now.
    var snowy: Bool { season == .winter || weather == .snow }

    /// The colours of one moment of the day.
    struct Look {
        var top, bottom, far, hill, grass: RGB
        var light: Double
        func mix(_ o: Look, _ t: Double) -> Look {
            Look(top: top.mix(o.top, t), bottom: bottom.mix(o.bottom, t), far: far.mix(o.far, t), hill: hill.mix(o.hill, t),
                 grass: grass.mix(o.grass, t), light: light + (o.light - light) * t)
        }
    }
    static let night = Look(top: RGB(0.04, 0.06, 0.16), bottom: RGB(0.15, 0.15, 0.32), far: RGB(0.16, 0.17, 0.31),
                            hill: RGB(0.09, 0.13, 0.20), grass: RGB(0.11, 0.22, 0.16), light: 0.35)
    static let dawn = Look(top: RGB(0.33, 0.40, 0.70), bottom: RGB(0.99, 0.73, 0.58), far: RGB(0.58, 0.47, 0.63),
                           hill: RGB(0.33, 0.36, 0.44), grass: RGB(0.33, 0.50, 0.32), light: 0.75)
    static let day = Look(top: RGB(0.36, 0.64, 0.94), bottom: RGB(0.80, 0.92, 0.98), far: RGB(0.56, 0.69, 0.84),
                          hill: RGB(0.33, 0.54, 0.44), grass: RGB(0.44, 0.69, 0.35), light: 1.0)
    static let dusk = Look(top: RGB(0.27, 0.23, 0.53), bottom: RGB(0.99, 0.58, 0.42), far: RGB(0.50, 0.34, 0.52),
                           hill: RGB(0.28, 0.23, 0.36), grass: RGB(0.24, 0.37, 0.27), light: 0.6)

    var look: Look {
        var L = baseLook
        let o = overcast
        guard o > 0 else { return L }
        let grey = RGB(0.56, 0.60, 0.66).scaled(0.25 + 0.75 * L.light)
        L.top = L.top.mix(grey.scaled(0.85), o)
        L.bottom = L.bottom.mix(grey, o * 0.85)
        L.far = L.far.mix(grey.scaled(0.9), o * 0.5)
        L.hill = L.hill.scaled(1 - o * 0.2)
        L.grass = L.grass.scaled(1 - o * 0.2)
        L.light *= 1 - o * 0.35
        return L
    }

    private var baseLook: Look {
        let keys: [(Double, Look)] = [(0, Self.night), (5, Self.night), (6.5, Self.dawn), (8, Self.day), (17, Self.day),
                                      (18.5, Self.dusk), (20, Self.night), (24, Self.night)]
        for i in 0..<(keys.count - 1) where hour >= keys[i].0 && hour <= keys[i + 1].0 {
            let t = (hour - keys[i].0) / max(0.01, keys[i + 1].0 - keys[i].0)
            return keys[i].1.mix(keys[i + 1].1, t)
        }
        return Self.night
    }

    /// Text colour that reads on this sky.
    var ink: Color { look.light > 0.7 ? Color(red: 0.08, green: 0.12, blue: 0.10) : .white }
    var isDark: Bool { look.light <= 0.7 }

    private func h(_ a: Int, _ b: Int) -> Int {
        var x = UInt64(bitPattern: Int64(a &* 374_761_393 &+ b &* 668_265_263 &+ seed &* 1_442_695_041))
        x = (x ^ (x >> 13)) &* 1_274_126_177
        x ^= x >> 16
        return Int(x % 1_000_003)
    }

    func draw(_ context: GraphicsContext, size: CGSize, ground: CGFloat, cottageAt: CGFloat?, p: CGFloat, home: Diorama.Home = .house) {
        var ctx = context
        let L = look
        let cols = Int((size.width / p).rounded(.up)) + 1, rows = Int((size.height / p).rounded(.up)) + 1
        let gRow = max(4, Int((Double(rows) * Double(1 - ground)).rounded()))
        let dim = 0.25 + 0.75 * L.light
        func px(_ x: Int, _ y: Int, _ w: Int = 1, _ hgt: Int = 1, _ c: Color) {
            guard w > 0, hgt > 0 else { return }
            // Edges snapped to whole points, so neighbouring pixels meet exactly (no hairline seams between rows).
            let x0 = (CGFloat(x) * p).rounded(.down), x1 = (CGFloat(x + w) * p).rounded(.down)
            let y0 = (CGFloat(y) * p).rounded(.down), y1 = (CGFloat(y + hgt) * p).rounded(.down)
            ctx.fill(Path(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)), with: .color(c))
        }
        func disc(_ x: Int, _ y: Int, _ r: Int, _ c: Color) {
            for dy in -r...r {
                let w = Int(Double(r * r - dy * dy).squareRoot().rounded())
                px(x - w, y + dy, 2 * w + 1, 1, c)
            }
        }
        func glow(_ x: Int, _ y: Int, _ radius: CGFloat, _ c: RGB, _ a: Double) {
            let center = CGPoint(x: (CGFloat(x) + 0.5) * p, y: (CGFloat(y) + 0.5) * p)
            ctx.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                     with: .radialGradient(Gradient(colors: [c.color(a), c.color(0)]), center: center, startRadius: 0, endRadius: radius))
        }
        func skyAt(_ r: Int) -> RGB {
            let t = (Double(r) / Double(gRow) * 10).rounded(.down) / 10
            return L.top.mix(L.bottom, t)
        }

        // Sky, in banded steps like an old game, dithered where two bands meet (a 4×4 ordered pattern).
        let bayer = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
        let bands = 10.0
        for r in 0..<gRow {
            let t = Double(r) / Double(gRow) * bands
            let lo = t.rounded(.down), frac = t - lo
            let a = L.top.mix(L.bottom, lo / bands), b = L.top.mix(L.bottom, min(1, (lo + 1) / bands))
            if frac < 0.07 || frac > 0.93 { px(0, r, cols, 1, (frac > 0.93 ? b : a).color); continue }
            px(0, r, cols, 1, a.color)
            for x in 0..<cols where frac > (Double(bayer[r % 4][x % 4]) + 0.5) / 16 { px(x, r, 1, 1, b.color) }
        }
        // The northern lights, some clear winter nights.
        if season == .winter && L.light < 0.5 && overcast < 0.3 && seed % 3 == 0 {
            for c in 0..<cols {
                let x = Double(c)
                let y = Int(Double(gRow) * (0.22 + 0.10 * sin(x * 0.09 + Double(seed)) + 0.05 * sin(x * 0.27)))
                let len = 5 + Int(4 * (1 + sin(x * 0.21 + 1)))
                for k in 0..<len {
                    let tint = RGB(0.35, 1.0, 0.65).mix(RGB(0.70, 0.45, 1.0), Double(k) / Double(len))
                    px(c, y - k, 1, 1, tint.color(0.30 * (1 - Double(k) / Double(len))))
                }
            }
        }

        // Stars.
        if L.light < 0.7 && overcast < 0.4 {
            let a = min(1, (0.7 - L.light) / 0.3)
            for i in 0..<40 {
                let x = h(i, 1) % cols, y = h(i, 2) % max(1, gRow * 6 / 10)
                let bright = i % 6 == 0
                px(x, y, 1, 1, Color.white.opacity(a * (bright ? 0.95 : 0.5)))
                if bright && i % 12 == 0 {
                    px(x - 1, y, 1, 1, Color.white.opacity(a * 0.35)); px(x + 1, y, 1, 1, Color.white.opacity(a * 0.35))
                    px(x, y - 1, 1, 1, Color.white.opacity(a * 0.35)); px(x, y + 1, 1, 1, Color.white.opacity(a * 0.35))
                }
            }
            // A shooting star in some of the night's pictures.
            if h(Int(hour * 6), 81) % 3 == 0 {
                let sx = cols / 5 + h(Int(hour * 6), 82) % (cols / 3), sy = 2 + h(Int(hour * 6), 83) % max(1, gRow / 4)
                for k in 0..<7 { px(sx - k, sy + k / 2, 1, 1, Color.white.opacity(a * (0.95 - Double(k) * 0.13))) }
            }
        }

        // Sun or moon on its arc.
        // (Kept to the right half of the sky, where there's no text.)
        func arcX(_ f: Double) -> Int { Int((0.52 + 0.43 * f) * Double(cols)) }
        if overcast >= 0.5 {
            // Behind the clouds today.
        } else if hour >= 6 && hour < 19.5 {
            let f = (hour - 6) / 13.5, lift = sin(f * .pi)
            let x = arcX(f), y = Int(Double(gRow) * (0.80 - 0.50 * lift))
            let sun = RGB(1.0, 0.93, 0.55).mix(RGB(1.0, 0.55, 0.28), 1 - lift)
            glow(x, y, p * 9, sun, 0.35)
            if lift < 0.45 {
                // Long low light: a few rays fanning out from the sun.
                let strength = (0.45 - lift) / 0.45 * 0.10
                for k in 0..<5 {
                    let ang = Double.pi * (0.62 + Double(k) * 0.09)
                    var ray = Path()
                    let c0 = CGPoint(x: (CGFloat(x) + 0.5) * p, y: (CGFloat(y) + 0.5) * p)
                    let far = CGFloat(cols) * p
                    ray.move(to: c0)
                    ray.addLine(to: CGPoint(x: c0.x + far * CGFloat(cos(ang - 0.025)), y: c0.y + far * CGFloat(sin(ang - 0.025)) * 0.6))
                    ray.addLine(to: CGPoint(x: c0.x + far * CGFloat(cos(ang + 0.025)), y: c0.y + far * CGFloat(sin(ang + 0.025)) * 0.6))
                    ray.closeSubpath()
                    ctx.fill(ray, with: .color(sun.color(strength)))
                }
            }
            disc(x, y, 3, sun.color)
            px(x - 1, y - 2, 2, 1, Color.white.opacity(0.5))
        } else {
            let f = (hour >= 19 ? hour - 19 : hour + 5) / 11.5, lift = sin(min(1, max(0, f)) * .pi)
            let x = arcX(min(1, max(0, f))), y = Int(Double(gRow) * (0.78 - 0.48 * lift))
            glow(x, y, p * 8, RGB(0.85, 0.88, 1.0), 0.22)
            disc(x, y, 3, RGB(0.96, 0.94, 0.84).color)
            disc(x + 2, y - 1, 3, skyAt(y).color)   // the crescent's shadow
            px(x - 2, y + 1, 1, 1, RGB(0.80, 0.78, 0.70).color)
        }

        // Clouds drifting with the hour.
        if L.light > 0.45 || overcast > 0 {
            let heavy = overcast > 0
            for i in 0..<(heavy ? 7 : 3) {
                let w = (heavy ? 14 : 9) + h(i, 4) % (heavy ? 12 : 7)
                let x = (h(i, 3) + Int(hour * 4)) % (cols + w + 10) - w
                let y = (heavy ? 0 : 2) + h(i, 5) % max(1, gRow / (heavy ? 2 : 3))
                let c = RGB(1, 1, 1).mix(L.bottom, 0.15).mix(RGB(0.45, 0.48, 0.55), overcast * 0.8).scaled(dim)
                px(x + 3, y, w - 7, 1, c.color(0.85))
                px(x + 1, y + 1, w - 3, 1, c.color(0.9))
                px(x, y + 2, w, 1, c.color(0.9))
                px(x + 1, y + 3, w - 2, 1, c.mix(L.top, 0.35).color(0.75))
            }
        }
        // Birds by day, in fair weather.
        if L.light > 0.8 && overcast < 0.5 {
            let bird = L.top.scaled(0.45).color(0.8)
            for i in 0..<3 {
                // Low over the hills, between the words and the sun.
                let bx = cols / 4 + (h(i, 91) + Int(hour * 9)) % max(1, cols / 4), by = gRow * 5 / 10 + h(i, 92) % max(1, gRow / 6)
                px(bx - 1, by, 1, 1, bird); px(bx, by + 1, 1, 1, bird); px(bx + 1, by, 1, 1, bird)
            }
        }

        // Far mountains, snow on the high peaks (all of them in winter).
        // Two ranges: a pale far one and a deeper one in front, so the land has depth.
        let farthest = L.far.mix(L.bottom, 0.35), far = L.far.scaled(0.86)
        let scale = Double(rows) * (ground > 0.4 ? 0.20 : 0.30)
        for c in 0..<cols {
            let x = Double(c), s = Double(seed % 7)
            let n0 = 0.62 + 0.22 * sin(x * 0.09 + s + 2) + 0.12 * sin(x * 0.23 + 0.8)
            let h0 = Int(n0 * scale * 1.05)
            px(c, gRow - h0, 1, h0, farthest.color)
            let n = 0.45 + 0.25 * sin(x * 0.13 + s) + 0.14 * sin(x * 0.31 + 1.7) + 0.07 * sin(x * 0.71 + 0.3)
            let ht = Int(n * scale * 0.85)
            px(c, gRow - ht, 1, ht, far.color)
            // Snow on the high peaks of the far range (on every peak in winter), joined to the rock below it.
            if n0 > 0.78 || snowy {
                px(c, gRow - h0, 1, n0 > 0.86 ? 3 : 2, RGB(0.97, 0.98, 1).mix(farthest, 0.15).scaled(dim).color)
            }
        }

        // Village lights on the far hills after dark.
        do {
            if L.light < 0.55 {
                for i in 0..<6 {
                    let vx = (h(i, 131) % cols), vy = gRow - Int(Double(rows) * 0.09) + h(i, 132) % 3
                    glow(vx, vy, p * 1.6, RGB(1, 0.8, 0.45), 0.5)
                    px(vx, vy, 1, 1, RGB(1, 0.85, 0.5).color)
                }
            }
        }
        // A dark line of forest in the middle distance.
        let forest = far.mix(L.hill, 0.55).scaled(0.92)
        for c in 0..<cols {
            let tip = 2 + (h(c, 101) % 3) + (c % 3 == 0 ? 2 : 0)
            let base = gRow - Int(Double(rows) * 0.07)
            px(c, base - tip, 1, tip + 4, forest.color)
        }

        // Near hills, and the trees along them. Their tops catch the light on the sun's side.
        var hillTop = [Int](repeating: gRow, count: cols)
        let sunSide = hour < 13 ? 1 : -1
        for c in 0..<cols {
            let x = Double(c)
            let n = 0.5 + 0.3 * sin(x * 0.06 + Double(seed % 5)) + 0.2 * sin(x * 0.17 + 2)
            let ht = Int(n * Double(rows) * 0.12) + 1
            hillTop[c] = gRow - ht
            px(c, gRow - ht, 1, ht, L.hill.color)
        }
        if L.light > 0.45 && overcast < 0.6 {
            let rim = L.hill.mix(L.bottom, 0.45).mix(RGB(1, 0.92, 0.7), 0.25)
            for c in 1..<(cols - 1) where hillTop[c - sunSide] > hillTop[c] || hillTop[c] < hillTop[c + sunSide] {
                px(c, hillTop[c], 1, 1, rim.color(0.9))
            }
        }
        let cottageCol = cottageAt.map { Int($0 * CGFloat(cols)) }
        var tc = h(3, 3) % 4
        while tc < cols - 1 {
            if let cc = cottageCol, abs(tc - cc) < 9 { tc += 3; continue }
            tree(tc, hillTop[tc], kind: h(tc, 6) % 3, height: 3 + h(tc, 7) % 4, L: L, dim: dim, px: px)
            tc += 3 + h(tc, 9) % 5
        }

        // Ground.
        let top = snowy ? RGB(0.90, 0.93, 0.98).scaled(dim) : L.grass
        let groundRows = rows - gRow
        for r in 0..<groundRows {
            let t = (Double(r) / Double(max(1, groundRows)) * 4).rounded(.down) / 4
            px(0, gRow + r, cols, 1, top.mix(top.scaled(0.55), t * 0.9).color)
        }
        px(0, gRow, cols, 1, top.mix(RGB(1, 1, 1), 0.12).color)
        for c in 0..<cols {
            if h(c, 11) % 4 == 0 { px(c, gRow - 1, 1, 1, top.mix(RGB(1, 1, 1), 0.08).color) }
            if h(c, 13) % 11 == 0 { px(c, gRow - 2, 1, 1, top.color) }
        }
        // What's on the ground this season.
        let decor: [RGB]
        switch season {
        case .spring: decor = [RGB(0.98, 0.70, 0.82), RGB(1, 0.92, 0.45), RGB(1, 1, 1), RGB(0.75, 0.62, 0.95)]
        case .summer: decor = [RGB(1, 0.85, 0.30), RGB(0.95, 0.40, 0.40), RGB(1, 1, 1)]
        case .autumn: decor = [RGB(0.92, 0.50, 0.20), RGB(0.80, 0.30, 0.20), RGB(0.95, 0.75, 0.30)]
        case .winter: decor = [RGB(0.75, 0.82, 0.95)]
        }
        for i in 0..<(cols / 7) {
            let x = h(i, 21) % cols, y = gRow + 1 + h(i, 22) % max(1, min(4, groundRows - 2))
            px(x, y, 1, 1, decor[h(i, 23) % decor.count].scaled(dim).color)
        }

        // A pond on the left, holding the sky (and the moon or sun's sparkle), with lily pads.
        if groundRows > 6 && weather != .snow {
            let pw = max(8, cols / 6), px0 = 2 + seed % 3, py = gRow + max(2, groundRows / 3)
            let water = (snowy ? RGB(0.75, 0.85, 0.95) : L.bottom.mix(L.top, 0.4)).scaled(0.9)
            px(px0 + 2, py, pw - 4, 1, water.color); px(px0, py + 1, pw, 2, water.color); px(px0 + 2, py + 3, pw - 4, 1, water.color)
            px(px0 + 3, py + 1, pw / 3, 1, water.mix(RGB(1, 1, 1), 0.4).color(0.7))   // a glint
            if !snowy {
                let pad = RGB(0.30, 0.62, 0.30).scaled(dim)
                px(px0 + pw - 5, py + 2, 2, 1, pad.color); px(px0 + 4, py + 2, 2, 1, pad.color)
                if season == .summer || season == .spring { px(px0 + pw - 5, py + 1, 1, 1, RGB(1, 0.7, 0.85).color) }
                // Reeds at the edge.
                let reed = RGB(0.35, 0.50, 0.25).scaled(dim)
                for k in 0..<3 { px(px0 + pw - 1 + k, py - 2 + k % 2, 1, 3 - k % 2, reed.color) }
            }
        }
        // Bushes and rocks along the ground line, and mushrooms in autumn.
        for i in 0..<max(2, cols / 14) {
            let x = h(i, 141) % cols
            if let cc = cottageCol, abs(x - cc) < 10 { continue }
            if i % 3 == 0 {
                let rock = RGB(0.55, 0.55, 0.60).scaled(dim)
                px(x, gRow - 1, 3, 2, rock.color); px(x + 1, gRow - 2, 1, 1, rock.mix(RGB(1, 1, 1), 0.3).color)
            } else {
                let bush = (snowy ? RGB(0.85, 0.9, 0.97) : L.grass.scaled(0.75)).scaled(snowy ? dim : 1)
                px(x - 1, gRow - 2, 4, 2, bush.color); px(x, gRow - 3, 2, 1, bush.color)
                if season == .summer || season == .spring { px(x + 1, gRow - 3, 1, 1, RGB(1, 0.5, 0.55).scaled(dim).color) }
            }
        }
        if season == .autumn && groundRows > 3 {
            for i in 0..<3 {
                let x = h(i, 151) % cols, y = gRow + 1 + h(i, 152) % 2
                px(x, y, 2, 1, RGB(0.85, 0.25, 0.20).scaled(dim).color); px(x, y + 1, 1, 1, RGB(0.95, 0.9, 0.85).scaled(dim).color)
            }
        }

        // A worn path from the cottage door down to the bottom edge.
        if let cx = cottageCol, groundRows > 3, !snowy {
            let dirt = RGB(0.62, 0.50, 0.36).scaled(dim).mix(top, snowy ? 0.6 : 0.25)
            for r in 0..<groundRows {
                let w = 2 + r / 3, off = r / 4
                px(cx + 1 - off, gRow + r, w, 1, dirt.color(0.85))
            }
        }
        // Tufts of tall grass along the bottom edge, nearest of all.
        if groundRows > 5 {
            let tuft = top.scaled(0.62)
            for i in 0..<(cols / 3) {
                let x = h(i, 111) % cols, ht = 1 + h(i, 112) % 3
                px(x, rows - ht, 1, ht, tuft.color)
                if ht > 1 { px(x - 1, rows - ht + 1, 1, ht - 1, tuft.color(0.8)); px(x + 1, rows - 1, 1, 1, tuft.color(0.8)) }
            }
        }

        // The Mac's own art: trees with vines, the mossy house (or the office), critters, the log. The old hand-drawn
        // cottage is the fallback when the art isn't bundled.
        if ArtBook.available {
            macArt(ctx, size: size, gRow: gRow, cols: cols, rows: rows, cottageCol: cottageCol, p: p, L: L, dim: dim, home: home, glow: glow, px: px)
        } else if let cx = cottageCol {
            cottage(cx, gRow, L: L, dim: dim, px: px, glow: glow)
        }

        // Butterflies over the grass on fair days.
        if L.light > 0.75 && overcast < 0.5 && season != .winter {
            let wings = [RGB(1, 0.85, 0.3), RGB(0.95, 0.55, 0.85), RGB(0.6, 0.85, 1)]
            for i in 0..<3 {
                let x = (h(i, 161) + Int(hour * 20)) % cols, y = gRow - 4 - h(i, 162) % 5
                let wcol = wings[i % 3].color
                px(x, y, 1, 1, wcol); px(x + 2, y, 1, 1, wcol); px(x + 1, y + 1, 1, 1, RGB(0.2, 0.15, 0.1).color)
            }
        }
        // Leaves drifting down in autumn.
        if season == .autumn && weather != .rain && weather != .storm {
            for i in 0..<8 {
                // Down among the trees, below the words.
                let x = (h(i, 171) + Int(hour * 7)) % cols, y = gRow * 6 / 10 + (h(i, 172) + Int(hour * 11)) % max(1, gRow * 4 / 10)
                px(x, y, 1, 1, [RGB(0.92, 0.5, 0.2), RGB(0.8, 0.3, 0.2), RGB(0.95, 0.75, 0.3)][i % 3].scaled(dim).color(0.9))
            }
        }

        // Fog lying in bands across the hills and the ground.
        if weather == .fog {
            let fog = RGB(0.86, 0.88, 0.92).scaled(dim)
            for k in 0..<4 {
                let y = gRow - 10 + k * 4 + h(k, 41) % 2
                px(0, y, cols, 2, fog.color(0.30 - Double(k) * 0.04))
                px(h(k, 42) % (cols / 2), y - 1, cols / 3, 1, fog.color(0.22))
            }
        }

        // Rain (drizzle, rain, storm) and snow, falling in front of everything.
        let mins = Int(hour * 60)
        switch weather {
        case .drizzle, .rain, .storm:
            let n = cols * rows / (weather == .drizzle ? 160 : (weather == .rain ? 75 : 50))
            let drop = RGB(0.80, 0.88, 1.0)
            for i in 0..<n {
                let x = (h(i, 51) + mins) % cols, y = (h(i, 52) + mins * 3) % rows
                // Slanted streaks, a pixel at a time.
                px(x, y, 1, 1, drop.color(0.5))
                if weather != .drizzle { px(x - 1, y + 1, 1, 1, drop.color(0.42)) }
                if weather == .storm { px(x - 2, y + 2, 1, 1, drop.color(0.32)) }
            }
            // Puddles.
            for i in 0..<(cols / 10) {
                px(h(i, 53) % cols, gRow + 1 + h(i, 54) % 3, 3, 1, L.bottom.mix(RGB(0.7, 0.8, 0.95), 0.5).color(0.7))
            }
        case .snow:
            for i in 0..<(cols * rows / 60) {
                let x = (h(i, 61) + mins / 2) % cols, y = (h(i, 62) + mins * 2) % rows
                px(x, y, 1, 1, Color.white.opacity(i % 3 == 0 ? 0.95 : 0.7))
                if i % 9 == 0 { px(x + 1, y, 1, 1, Color.white.opacity(0.6)) }
            }
        default: break
        }
        // Lightning, in some of the storm's pictures.
        if weather == .storm && h(mins / 20, 71) % 2 == 0 {
            var x = cols / 5 + h(mins, 72) % (cols / 3), y = 0
            let bolt = RGB(1.0, 0.97, 0.75)
            glow(x, gRow / 4, p * 14, bolt, 0.25)
            while y < gRow * 6 / 10 {
                let run = 2 + h(y, 73) % 3
                px(x, y, 1, run, bolt.color)
                y += run
                x += h(y, 74) % 2 == 0 ? 1 : -1
                px(x, y - 1, 1, 1, bolt.color)
            }
        }

        // Fireflies at dusk and night (not in the rain).
        if L.light < 0.65 && season != .winter && (weather == nil || weather == .clear || weather == .cloudy) {
            for i in 0..<9 {
                let x = (h(i, 31) + mins * (i % 3 + 1)) % cols, y = gRow - 7 + h(i + mins, 32) % 9
                glow(x, y, p * 2.2, RGB(0.85, 1, 0.45), 0.45)
                px(x, y, 1, 1, RGB(0.95, 1, 0.6).color)
            }
        }
    }

    private var seasonName: String {
        switch season { case .spring: "spring"; case .summer: "summer"; case .autumn: "autumn"; case .winter: "winter" }
    }

    private func macArt(_ ctx: GraphicsContext, size: CGSize, gRow: Int, cols: Int, rows: Int, cottageCol: Int?, p: CGFloat,
                        L: Look, dim: Double, home: Diorama.Home, glow: (Int, Int, CGFloat, RGB, Double) -> Void,
                        px: (Int, Int, Int, Int, Color) -> Void) {
        let gY = CGFloat(gRow) * p
        let mins = Int(hour * 60)
        let working = mood == .thinking, waiting = mood == .waiting
        let night = L.light < 0.6
        /// Draws a piece of art with its bottom edge at `bottom` (points), `k` points per art pixel, darkened for the hour.
        @discardableResult
        func art(_ name: String, x: CGFloat, bottom: CGFloat, k: CGFloat, flip: Bool = false, light: Double? = nil) -> CGRect? {
            guard let cg = ArtBook.image(name) else { return nil }
            let w = CGFloat(cg.width) * k, h = CGFloat(cg.height) * k
            let r = CGRect(x: x.rounded(), y: (bottom - h).rounded(), width: w.rounded(), height: h.rounded())
            var c = ctx
            let d = light ?? dim
            if d < 0.98 { c.addFilter(.colorMultiply(Color(red: d, green: d, blue: min(1, d * 1.12)))) }
            if flip { c.translateBy(x: r.midX, y: 0); c.scaleBy(x: -1, y: 1); c.translateBy(x: -r.midX, y: 0) }
            c.draw(c.resolve(Image(decorative: cg, scale: 1).interpolation(.none)), in: r)
            return r
        }

        // Moss along the ground line: soft mounds, lighter tops, a few tiny flowers.
        let moss = (snowy ? RGB(0.86, 0.92, 0.97) : RGB(0.31, 0.60, 0.24)).scaled(dim), mossHi = moss.mix(RGB(0.75, 0.95, 0.5), snowy ? 0.1 : 0.45)
        var c = h(1, 201) % 5
        while c < cols {
            let w = 3 + h(c, 202) % 4
            px(c, gRow - 1, w, 1, moss.color); px(c + 1, gRow - 2, max(1, w - 2), 1, mossHi.color)
            if !snowy && h(c, 203) % 3 == 0 { px(c + w / 2, gRow - 3, 1, 1, [RGB(1, 0.95, 0.6), RGB(0.95, 0.6, 0.8), RGB(1, 1, 1)][c % 3].scaled(dim).color) }
            c += w + 2 + h(c, 204) % 7
        }

        // Trees from the Mac, standing behind everything (one or two, by size), their trunks on the ground line.
        let tk = p * 0.30
        // (Kept clear of the words in the top-left: the medium widget gets one tree, behind the Gremlets.)
        let treeSpots: [CGFloat] = home == .office ? [0.08, 0.40] : (size.width > 300 ? [0.47] : [])
        for (i, f) in treeSpots.enumerated() {
            // The medium widget gets the shortest tree (it stands under the words).
            let n = home == .office ? (seed + i * 3) % 4 : 3
            guard let cg = ArtBook.image("tree-\(seasonName)-\(n)") else { continue }
            let mirror = n % 2 == 1
            let anchor = CGFloat(mirror ? 1 - 50.0 / 132.0 : 50.0 / 132.0) * CGFloat(cg.width) * tk
            art("tree-\(seasonName)-\(n)", x: f * size.width - anchor, bottom: gY + p * 0.5, k: tk)
        }

        // The log with its mushrooms, on the left.
        if rows - gRow > 4 {
            art("log-\(seasonName)", x: size.width * (size.width > 300 ? 0.26 : 0.02), bottom: gY + p * 1.5, k: p * 0.42)
        }

        // Home.
        if let cc = cottageCol {
            let cx = (CGFloat(cc) + 0.5) * p
            let lit = working || waiting || night
            if home == .office, let cg = ArtBook.image(night ? "office-night" : "office") {
                let k = p * 0.32
                // The office's ground floor sits on the ground line; its cellar is below the grass.
                let bottom = gY + CGFloat(cg.height - 47) * k
                art(night ? "office-night" : "office", x: cx - CGFloat(cg.width) * k / 2, bottom: bottom, k: k, light: night ? 0.85 : dim)
            } else {
                let k = p * 0.62
                let name = "house-\(seasonName)" + (lit ? "-lit" : "")
                // Warm light around a lit house, behind it.
                if lit {
                    let gc = CGPoint(x: cx, y: gY - 13 * k)
                    ctx.fill(Path(ellipseIn: CGRect(x: gc.x - 28 * k, y: gc.y - 22 * k, width: 56 * k, height: 44 * k)),
                             with: .radialGradient(Gradient(colors: [RGB(1, 0.8, 0.4).color(0.30), RGB(1, 0.8, 0.4).color(0)]),
                                                   center: gc, startRadius: 0, endRadius: 28 * k))
                }
                if let r = art(name, x: cx - 23 * k / 2, bottom: gY + p * 0.25, k: k, light: lit ? max(dim, 0.8) : dim) {
                    // A bird on the roof by day; the rain barrel beside the porch.
                    if !night && overcast < 0.6 { art("bird-\(mins / 7 % 2)", x: r.minX + r.width * 0.12, bottom: r.minY + k * 2, k: k * 0.8) }
                    art(night ? "barrel-night" : "barrel", x: r.maxX + k, bottom: gY + p * 0.25, k: k)
                    // Smoke while Claude works.
                    if working {
                        for s in 0..<5 {
                            let a = 0.55 - Double(s) * 0.1
                            ctx.fill(Path(CGRect(x: (r.maxX - r.width * 0.28 + CGFloat(s % 2) * p * 0.6).rounded(), y: (r.minY - CGFloat(s + 1) * p * 1.1).rounded(),
                                                 width: (p * 0.9).rounded(), height: (p * 0.6).rounded())), with: .color(RGB(0.9, 0.9, 0.95).color(a)))
                        }
                    }
                    // Needs you: a lantern glow on the porch and a "!" over the roof.
                    if waiting {
                        let gx = Int(r.minX / p) - 1, gy = Int(r.midY / p)
                        glow(gx, gy, p * 6, RGB(1.0, 0.6, 0.25), 0.7)
                        let sx = Int(r.midX / p) - 1, sy = Int(r.minY / p) - 6
                        px(sx, sy, 3, 5, RGB(1.0, 0.85, 0.30).color)
                        px(sx + 1, sy + 1, 1, 2, RGB(0.35, 0.20, 0.10).color); px(sx + 1, sy + 4, 1, 1, RGB(0.35, 0.20, 0.10).color)
                    }
                    if mood == .done {
                        let fx = Int(r.maxX / p) + 2
                        px(fx, gRow - 9, 1, 9, RGB(0.38, 0.25, 0.18).scaled(dim).color)
                        px(fx + 1, gRow - 9, 3, 2, RGB(0.30, 0.75, 0.40).color); px(fx + 1, gRow - 7, 2, 1, RGB(0.30, 0.75, 0.40).color)
                    }
                }
            }
        }

        // Critters: a snail making its way along the grass, ladybugs, and bees by day.
        if season != .winter {
            let ck = p * 0.5
            let snailX = CGFloat((mins * 3) % max(1, Int(size.width)))
            art("critter-snail-\(mins % 6)", x: snailX, bottom: gY + p * 2.2, k: ck)
            art("critter-ladybug-\(mins % 4)", x: size.width * 0.47, bottom: gY + p * 1.4, k: ck)
            if size.width > 300 { art("critter-ladybug-\((mins + 2) % 4)", x: size.width * 0.18, bottom: gY - p * 0.6, k: ck, flip: true) }
            if L.light > 0.7 && overcast < 0.5 && size.width > 300 {
                for b in 0..<2 {
                    let bx = size.width * (0.62 + 0.12 * CGFloat(b)) + CGFloat((mins * (b + 2)) % 18)
                    art("critter-bee-\((mins + b) % 2)", x: bx, bottom: gY - p * CGFloat(5 + b * 3), k: ck)
                }
            }
        }
    }

    private func tree(_ c: Int, _ base: Int, kind: Int, height th: Int, L: Look, dim: Double,
                      px: (Int, Int, Int, Int, Color) -> Void) {
        let trunk = RGB(0.32, 0.22, 0.16).scaled(dim).mix(L.hill, 0.3)
        let greens = [RGB(0.20, 0.45, 0.28), RGB(0.28, 0.55, 0.30), RGB(0.16, 0.38, 0.30)]
        let leaf: RGB
        switch season {
        case .autumn: leaf = [RGB(0.90, 0.50, 0.20), RGB(0.78, 0.28, 0.20), RGB(0.93, 0.72, 0.28), RGB(0.22, 0.42, 0.28)][(c + kind) % 4]
        case .spring: leaf = kind == 1 ? RGB(0.98, 0.72, 0.84) : greens[c % 3].mix(RGB(0.6, 0.9, 0.5), 0.3)
        case .summer: leaf = greens[c % 3]
        case .winter: leaf = kind == 1 ? RGB(0.45, 0.35, 0.30) : RGB(0.15, 0.32, 0.26)
        }
        let col = leaf.scaled(dim).mix(L.hill, 0.2).color
        let snow = RGB(0.95, 0.97, 1).scaled(dim).color
        if kind == 1 {
            // Round tree.
            px(c, base - 1, 1, 2, trunk.color)
            px(c - 1, base - 5, 3, 1, col); px(c - 2, base - 4, 5, 2, col); px(c - 1, base - 2, 3, 1, col)
            if snowy { px(c - 1, base - 5, 3, 1, snow) }
        } else {
            // Pine.
            px(c, base, 1, 1, trunk.color)
            for k in 0..<th {
                let w = 1 + 2 * ((th - 1 - k) / 2)
                px(c - w / 2, base - 1 - k, w, 1, col)
            }
            if snowy { px(c, base - th, 1, 1, snow); px(c - 1, base - th + 2, 3, 1, snow) }
        }
    }

    private func cottage(_ cx: Int, _ g: Int, L: Look, dim: Double, px: (Int, Int, Int, Int, Color) -> Void,
                         glow: (Int, Int, CGFloat, RGB, Double) -> Void) {
        let wall = RGB(0.80, 0.64, 0.46).scaled(dim), roof = RGB(0.58, 0.25, 0.22).scaled(dim)
        let wood = RGB(0.38, 0.25, 0.18).scaled(dim), stone = RGB(0.50, 0.50, 0.55).scaled(dim)
        let warm = RGB(1.0, 0.80, 0.40)
        let working = mood == .thinking, waiting = mood == .waiting
        let lit = working || waiting || L.light < 0.6
        // Chimney, then smoke while Claude works.
        px(cx + 2, g - 12, 2, 4, stone.color)
        if working {
            for k in 0..<5 {
                let a = 0.55 - Double(k) * 0.1
                px(cx + 2 + (k % 2), g - 14 - k * 2, 2 - k / 3, 1, RGB(0.85, 0.85, 0.9).color(a))
            }
        }
        // House.
        px(cx - 5, g - 6, 10, 6, wall.color)
        px(cx - 5, g - 1, 10, 1, wall.scaled(0.8).color)
        for k in 0..<5 { px(cx - 6 + k, g - 7 - k, 12 - 2 * k, 1, (k == 0 ? roof.scaled(0.8) : roof).color) }
        if snowy { for k in 2..<5 { px(cx - 6 + k, g - 7 - k, 12 - 2 * k, 1, RGB(0.95, 0.97, 1).scaled(dim).color) } }
        px(cx + 1, g - 4, 2, 4, wood.color)
        if lit { glow(cx - 3, g - 4, 4 * 4.5, warm, 0.45) }
        // Working: the window flickers screen-blue, like someone's at a computer in there.
        let screen = RGB(0.55, 0.80, 1.0)
        if working { glow(cx - 3, g - 4, 4 * 3.5, screen, 0.45) }
        px(cx - 4, g - 5, 3, 2, working ? screen.mix(warm, 0.25).color : (lit ? warm.color : RGB(0.25, 0.32, 0.42).scaled(dim).color))
        px(cx - 3, g - 5, 1, 2, wood.color(0.6))
        // A little fence beside the house.
        for k in 0..<3 { px(cx + 6 + k * 2, g - 3, 1, 3, wood.scaled(1.15).color) }
        px(cx + 6, g - 2, 5, 1, wood.scaled(1.15).color)
        if working {
            // Sparks from the chimney.
            for k in 0..<3 { px(cx + 1 + k * 2, g - 15 - k * 3 - (h(k, 121) % 2), 1, 1, RGB(1.0, 0.75, 0.35).color(0.9 - Double(k) * 0.2)) }
        }
        // A lantern on a post when Claude needs you.
        if waiting {
            px(cx - 9, g - 8, 1, 8, wood.color)
            glow(cx - 9, g - 9, 4 * 6, RGB(1.0, 0.60, 0.25), 0.65)
            px(cx - 10, g - 10, 3, 2, RGB(1.0, 0.70, 0.30).color)
            // A sign over the door: "!"
            px(cx - 1, g - 17, 3, 5, RGB(1.0, 0.85, 0.30).color)
            px(cx, g - 16, 1, 2, RGB(0.35, 0.20, 0.10).color); px(cx, g - 13, 1, 1, RGB(0.35, 0.20, 0.10).color)
        }
        // A flag when it's done.
        if mood == .done {
            px(cx + 7, g - 10, 1, 10, wood.color)
            px(cx + 8, g - 10, 4, 2, RGB(0.30, 0.75, 0.40).color)
            px(cx + 8, g - 8, 2, 1, RGB(0.30, 0.75, 0.40).color)
        }
    }
}
