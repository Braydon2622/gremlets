// Draws the app icon options (1024×1024, true pixel art on a 64×64 grid) and a preview sheet with them masked like
// on the Home Screen.  swift ios/scripts/make-icons.swift <repo> <out dir>
//   A "Cottage"   the widget world at dusk: lit cottage, a moon, Kindlet in front
//   B "Allow"     Bonsaiback with a speech bubble holding a green check: the remote, in one look
//   C "Terminal"  Kindlet sitting on a glowing terminal window at night, stars and fireflies
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let repo = args[1], outDir = args[2]
let N = 1024, G = 64, P = N / G   // 64 big pixels of 16 px
let space = CGColorSpace(name: CGColorSpace.sRGB)!

struct C { var r, g, b: Double; init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(hex: Int) { r = Double((hex >> 16) & 255) / 255; g = Double((hex >> 8) & 255) / 255; b = Double(hex & 255) / 255 }
    func mix(_ o: C, _ t: Double) -> C { C(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    var cg: CGColor { CGColor(colorSpace: space, components: [r, g, b, 1])! } }

func sprite(_ species: String, frame: Int = 0) -> CGImage {
    let url = URL(fileURLWithPath: "\(repo)/Species/\(species)/sheet.png")
    let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
    let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    return sheet.cropping(to: CGRect(x: frame * 32, y: 0, width: 32, height: 32))!
}

final class Canvas {
    let ctx: CGContext
    init() {
        // No alpha channel: App Store icons must be opaque.
        ctx = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .none
        // Top-left origin, in big pixels.
        ctx.translateBy(x: 0, y: CGFloat(N)); ctx.scaleBy(x: 1, y: -1)
    }
    func px(_ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ c: C, _ a: Double = 1) {
        ctx.setFillColor(CGColor(colorSpace: space, components: [c.r, c.g, c.b, a])!)
        ctx.fill(CGRect(x: x * P, y: y * P, width: w * P, height: h * P))
    }
    /// A vertical gradient in bands, dithered between them (4×4 Bayer), like an old console sky.
    func sky(_ top: C, _ bottom: C, rows: ClosedRange<Int>, bands: Int = 8) {
        let bayer = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
        let span = Double(rows.upperBound - rows.lowerBound + 1)
        for y in rows {
            let t = Double(y - rows.lowerBound) / span * Double(bands)
            let lo = floor(t), frac = t - lo
            for x in 0..<G {
                let k = frac > (Double(bayer[y % 4][x % 4]) + 0.5) / 16 ? lo + 1 : lo
                px(x, y, 1, 1, top.mix(bottom, min(1, k / Double(bands))))
            }
        }
    }
    func disc(_ cx: Int, _ cy: Int, _ r: Int, _ c: C) {
        for dy in -r...r { let w = Int(Double(r * r - dy * dy).squareRoot().rounded()); px(cx - w, cy + dy, 2 * w + 1, 1, c) }
    }
    func glow(_ cx: Double, _ cy: Double, _ radius: Double, _ c: C, _ a: Double) {
        let center = CGPoint(x: cx * Double(P), y: cy * Double(P))
        let g = CGGradient(colorsSpace: space, colors: [CGColor(colorSpace: space, components: [c.r, c.g, c.b, a])!,
                                                         CGColor(colorSpace: space, components: [c.r, c.g, c.b, 0])!] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius * Double(P), options: [])
    }
    /// A 32×32 sprite, `scale` big pixels per sprite pixel... drawn at sprite resolution × scale/2 (sprites are finer than the grid).
    func draw(_ img: CGImage, x: Double, y: Double, size: Double, flip: Bool = false) {
        ctx.saveGState()
        let r = CGRect(x: x * Double(P), y: y * Double(P), width: size * Double(P), height: size * Double(P))
        // Undo the flip for the image so it's upright.
        ctx.translateBy(x: flip ? r.maxX : r.minX, y: r.maxY); ctx.scaleBy(x: flip ? -1 : 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        ctx.restoreGState()
    }
    func save(_ name: String) -> CGImage {
        let img = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(outDir)/\(name)") as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        return img
    }
}

// Deterministic sprinkle.
func hash(_ a: Int, _ b: Int) -> Int { var x = UInt64(a &* 73856093 ^ b &* 19349663); x = (x ^ (x >> 13)) &* 1274126177; return Int(x % 100_003) }

// MARK: A — Cottage at dusk
func iconA() -> CGImage {
    let c = Canvas()
    c.sky(C(hex: 0x2B2A6B), C(hex: 0xFF9A5C), rows: 0...44, bands: 9)
    for i in 0..<26 { let x = hash(i, 1) % G, y = hash(i, 2) % 16; c.px(x, y, 1, 1, C(1, 1, 1), i % 4 == 0 ? 0.95 : 0.55) }
    c.glow(46, 15, 13, C(hex: 0xFFE7A8), 0.45)
    c.disc(46, 15, 5, C(hex: 0xFFF1C9)); c.disc(48, 13, 4, C(hex: 0x4A3D7E).mix(C(hex: 0xFFF1C9), 0.0))  // crescent
    c.disc(48, 13, 4, C(hex: 0x3B3672))
    // Far hills, near hills.
    for x in 0..<G { let h = Int(7 + 4 * sin(Double(x) * 0.15 + 1) + 2 * sin(Double(x) * 0.4)); c.px(x, 44 - h, 1, h, C(hex: 0x6B4E86)) }
    for x in 0..<G { let h = Int(4 + 3 * sin(Double(x) * 0.11 + 3)); c.px(x, 46 - h, 1, h + 1, C(hex: 0x3E3B63)) }
    // Ground.
    c.px(0, 46, G, 18, C(hex: 0x2F5A3C)); c.px(0, 46, G, 1, C(hex: 0x5C9154)); c.px(0, 52, G, 12, C(hex: 0x264A33))
    for i in 0..<30 { c.px(hash(i, 5) % G, 47 + hash(i, 6) % 14, 1, 1, [C(hex: 0xF7C64A), C(hex: 0xE86A6A), C(hex: 0xFFFFFF)][i % 3]) }
    // Cottage, right.
    let cx = 49, g = 46
    c.px(cx - 7, g - 9, 14, 9, C(hex: 0xC99A6B)); c.px(cx - 7, g - 1, 14, 1, C(hex: 0x9A7350))
    for k in 0..<7 { c.px(cx - 9 + k, g - 10 - k, 18 - 2 * k, 1, k == 0 ? C(hex: 0x7A2E2A) : C(hex: 0x9E3B33)) }
    c.px(cx + 3, g - 18, 3, 5, C(hex: 0x6E6E78))
    c.glow(Double(cx - 3), Double(g - 5), 6, C(hex: 0xFFC766), 0.7)
    c.px(cx - 5, g - 7, 4, 3, C(hex: 0xFFD27A)); c.px(cx - 3, g - 7, 1, 3, C(hex: 0x6B4A33))
    c.px(cx + 1, g - 6, 3, 6, C(hex: 0x5A3A26))
    for k in 0..<4 { c.px(cx + 4 + (k % 2), g - 20 - k * 2, 2, 1, C(0.9, 0.9, 0.95), 0.55 - Double(k) * 0.1) }
    // Kindlet, big, front left, with a warm rim from the window.
    c.glow(20, 40, 14, C(hex: 0xFF9A5C), 0.35)
    c.draw(sprite("kindlet"), x: 2, y: 18, size: 34)
    return c.save("icon-A-cottage.png")
}

// MARK: B — Allow
func iconB() -> CGImage {
    let c = Canvas()
    c.sky(C(hex: 0x1F6E5C), C(hex: 0x0E3B3A), rows: 0...63, bands: 10)
    // Soft grid of pixel sparkles.
    for i in 0..<18 { c.px(hash(i, 7) % G, hash(i, 8) % 30, 1, 1, C(hex: 0x9FF0C8), 0.35) }
    // Speech bubble, top right.
    let bx = 30, by = 6, bw = 28, bh = 18
    c.px(bx + 1, by, bw - 2, bh, C(1, 1, 1)); c.px(bx, by + 1, bw, bh - 2, C(1, 1, 1))
    c.px(bx + 3, by + bh, 4, 2, C(1, 1, 1)); c.px(bx + 2, by + bh + 2, 2, 2, C(1, 1, 1)); c.px(bx + 1, by + bh + 4, 1, 1, C(1, 1, 1))
    c.px(bx + 1, by + bh - 1, bw - 2, 1, C(hex: 0xD7E3DD))
    // Check mark.
    let check: [(Int, Int)] = [(0, 5), (1, 6), (2, 7), (3, 8), (4, 7), (5, 6), (6, 5), (7, 4), (8, 3), (9, 2), (10, 1), (11, 0)]
    for (dx, dy) in check { c.px(bx + 8 + dx, by + 4 + dy, 2, 3, C(hex: 0x2BB673)) }
    // Ground strip and the Gremlet.
    c.px(0, 52, G, 12, C(hex: 0x0A2C2B)); c.px(0, 52, G, 1, C(hex: 0x2F8F6F))
    c.glow(20, 46, 16, C(hex: 0x6DF0B0), 0.30)
    c.draw(sprite("bonsaiback2"), x: 1, y: 22, size: 36)
    return c.save("icon-B-allow.png")
}

// MARK: C — Terminal
func iconC() -> CGImage {
    let c = Canvas()
    c.sky(C(hex: 0x0B1026), C(hex: 0x1E2A5A), rows: 0...63, bands: 8)
    for i in 0..<40 { c.px(hash(i, 11) % G, hash(i, 12) % G, 1, 1, C(1, 1, 1), i % 5 == 0 ? 0.9 : 0.4) }
    // Terminal window.
    let x0 = 8, y0 = 30, w = 48, h = 28
    c.glow(32, 44, 26, C(hex: 0xF0905A), 0.35)
    c.px(x0, y0, w, h, C(hex: 0x16182A)); c.px(x0, y0, w, 4, C(hex: 0x2E3150))
    for (i, col) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() { c.px(x0 + 2 + i * 3, y0 + 1, 2, 2, C(hex: col)) }
    c.px(x0, y0, w, 1, C(hex: 0x4A4E78)); c.px(x0, y0 + h - 1, w, 1, C(hex: 0x0A0B14))
    // "> _" prompt in Claude orange, and a line of text.
    let o = C(hex: 0xE8875B)
    c.px(x0 + 4, y0 + 8, 1, 1, o); c.px(x0 + 5, y0 + 9, 1, 1, o); c.px(x0 + 6, y0 + 10, 1, 1, o); c.px(x0 + 5, y0 + 11, 1, 1, o); c.px(x0 + 4, y0 + 12, 1, 1, o)
    c.px(x0 + 9, y0 + 12, 4, 1, C(1, 1, 1))
    for (i, len) in [14, 22, 9].enumerated() { c.px(x0 + 4, y0 + 16 + i * 3, len, 1, C(hex: 0x6C7AA8), 0.8) }
    c.px(x0 + 30, y0 + 16, 8, 1, C(hex: 0x2BB673))
    // Kindlet sitting on top of the window.
    c.draw(sprite("kindlet"), x: 18, y: 2, size: 30)
    // Fireflies.
    for i in 0..<6 { let x = 4 + hash(i, 13) % 56, y = 4 + hash(i, 14) % 22; c.glow(Double(x) + 0.5, Double(y) + 0.5, 2.2, C(hex: 0xD8FF7A), 0.6); c.px(x, y, 1, 1, C(hex: 0xEFFFB0)) }
    return c.save("icon-C-terminal.png")
}

/// The terminal window shared by the C icons; returns its top-left.
func terminal(_ c: Canvas, x0: Int = 8, y0: Int = 30, w: Int = 48, h: Int = 28, promptSprout: Bool = false) {
    c.glow(32, Double(y0 + h / 2), 26, C(hex: 0xF0905A), 0.32)
    c.px(x0, y0, w, h, C(hex: 0x16182A)); c.px(x0, y0, w, 4, C(hex: 0x2E3150))
    for (i, col) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() { c.px(x0 + 2 + i * 3, y0 + 1, 2, 2, C(hex: col)) }
    c.px(x0, y0, w, 1, C(hex: 0x4A4E78)); c.px(x0, y0 + h - 1, w, 1, C(hex: 0x0A0B14))
    let o = C(hex: 0xE8875B)
    c.px(x0 + 4, y0 + 8, 1, 1, o); c.px(x0 + 5, y0 + 9, 1, 1, o); c.px(x0 + 6, y0 + 10, 1, 1, o); c.px(x0 + 5, y0 + 11, 1, 1, o); c.px(x0 + 4, y0 + 12, 1, 1, o)
    c.px(x0 + 9, y0 + 12, 4, 1, C(1, 1, 1))
    for (i, len) in [14, 22, 9].enumerated() { c.px(x0 + 4, y0 + 16 + i * 3, len, 1, C(hex: 0x6C7AA8), 0.8) }
    c.px(x0 + 30, y0 + 16, 8, 1, C(hex: 0x2BB673))
}

func nightSky(_ c: Canvas) {
    c.sky(C(hex: 0x0B1026), C(hex: 0x1E2A5A), rows: 0...63, bands: 8)
    for i in 0..<40 { c.px(hash(i, 11) % G, hash(i, 12) % G, 1, 1, C(1, 1, 1), i % 5 == 0 ? 0.9 : 0.4) }
}

func fireflies(_ c: Canvas, _ n: Int = 6) {
    for i in 0..<n { let x = 4 + hash(i, 13) % 56, y = 4 + hash(i, 14) % 22; c.glow(Double(x) + 0.5, Double(y) + 0.5, 2.2, C(hex: 0xD8FF7A), 0.6); c.px(x, y, 1, 1, C(hex: 0xEFFFB0)) }
}

// MARK: C1 — the final (v2) Gremlets peeking over the terminal
func iconC1() -> CGImage {
    let c = Canvas()
    nightSky(c)
    terminal(c, y0: 32)
    // Three of the final Gremlets, feet on the window's top edge.
    c.draw(sprite("bouldergolem2"), x: 6, y: 13, size: 22)
    c.draw(sprite("bonsaiback2"), x: 21, y: 10, size: 24)
    c.draw(sprite("antlerstrider2"), x: 37, y: 13, size: 22, flip: true)
    fireflies(c, 4)
    return c.save("icon-C1-crew.png")
}

// MARK: C2 — a sprout emblem for all Gremlets
/// Every Gremlet has something growing on it: the sprout is their shared mark.
func sprout(_ c: Canvas, cx: Int, base: Int, s: Int) {
    let stem = C(hex: 0x4FA84A), leaf = C(hex: 0x7ED957), hi = C(hex: 0xC6F59A), dark = C(hex: 0x2E7A3A)
    c.px(cx, base - 6 * s, s, 6 * s, stem)
    // Left leaf.
    c.px(cx - 4 * s, base - 9 * s, 3 * s, s, leaf); c.px(cx - 5 * s, base - 8 * s, 5 * s, s, leaf); c.px(cx - 4 * s, base - 7 * s, 4 * s, s, dark)
    c.px(cx - 4 * s, base - 9 * s, s, s, hi)
    // Right leaf (bigger).
    c.px(cx + s, base - 12 * s, 4 * s, s, leaf); c.px(cx + s, base - 11 * s, 6 * s, s, leaf); c.px(cx + s, base - 10 * s, 6 * s, s, leaf)
    c.px(cx + 2 * s, base - 9 * s, 4 * s, s, dark); c.px(cx + 4 * s, base - 12 * s, s, s, hi)
}

func iconC2() -> CGImage {
    let c = Canvas()
    nightSky(c)
    terminal(c, y0: 30)
    c.glow(32, 18, 14, C(hex: 0x9CFF8A), 0.35)
    sprout(c, cx: 30, base: 30, s: 2)
    // The sprout's soil: a little pot of moss on the window's edge.
    c.px(24, 28, 16, 2, C(hex: 0x3C8D45)); c.px(25, 27, 14, 1, C(hex: 0x5DB35A))
    fireflies(c, 5)
    return c.save("icon-C2-sprout.png")
}

// MARK: - Five more, from the Mac's own art (ios/Shared/Art)

func art(_ name: String) -> CGImage {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(repo)/ios/Shared/Art/\(name).png") as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}
extension Canvas {
    /// Draws art with its top-left at (x, y) device pixels, `k` device pixels per art pixel.
    func put(_ img: CGImage, x: Int, y: Int, k: Int, flip: Bool = false) {
        ctx.saveGState()
        let w = img.width * k, h = img.height * k
        ctx.translateBy(x: CGFloat(flip ? x + w : x), y: CGFloat(y + h)); ctx.scaleBy(x: flip ? -1 : 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.restoreGState()
    }
    /// A moss mound along the bottom, `top` big pixels down, with lighter bumps and tiny flowers.
    func mossMound(top: Int, base: C = C(hex: 0x3F8A3A), hi: C = C(hex: 0x7CCB5A)) {
        for x in 0..<G {
            let bump = Int(1.5 + 1.5 * sin(Double(x) * 0.5) + Double(hash(x, 21) % 2))
            px(x, top - bump, 1, G - top + bump, base)
            px(x, top - bump, 1, 1, hi)
        }
        px(0, top + 3, G, G - top - 3, base.mix(C(0, 0, 0), 0.25))
        for i in 0..<9 { px(hash(i, 22) % G, top + 1 + hash(i, 23) % 2, 1, 1, [C(hex: 0xFFF3A0), C(hex: 0xF7A6C8), C(1, 1, 1)][i % 3]) }
    }
}

/// 1. The hanging house: hanging from a mossy branch on two ropes, lit, at dusk.
func icon1() -> CGImage {
    let c = Canvas()
    c.sky(C(hex: 0x1C2B4E), C(hex: 0xE88A63), rows: 0...63, bands: 10)
    for i in 0..<24 { c.px(hash(i, 31) % G, hash(i, 32) % 20, 1, 1, C(1, 1, 1), i % 4 == 0 ? 0.9 : 0.45) }
    // The branch across the top, mossy, with vines.
    for x in 0..<G { let y = 9 + Int(2 * sin(Double(x) * 0.12)); c.px(x, y, 1, 3, C(hex: 0x5E3B22)); c.px(x, y - 1, 1, 1, C(hex: 0x6FBF4E)); if x % 3 == 0 { c.px(x, y - 2, 1, 1, C(hex: 0x4F9A3E)) } }
    for (vx, len) in [(6, 14), (13, 9), (52, 12), (58, 18)] { for k in 0..<len { c.px(vx + (k / 4) % 2, 11 + k, 1, 1, C(hex: k % 5 == 0 ? 0x8BD66A : 0x4F9A3E)) } }
    // Ropes and the house.
    let k = 19, house = art("house-summer-lit")
    let hx = (N - house.width * k) / 2, hy = 330
    c.ctx.setFillColor(C(hex: 0xC9A06A).cg)
    c.ctx.fill(CGRect(x: hx + 3 * k, y: 11 * P, width: 10, height: hy - 11 * P + 4))
    c.ctx.fill(CGRect(x: hx + (house.width - 4) * k, y: 11 * P, width: 10, height: hy - 11 * P + 4))
    c.glow(32, Double(hy) / Double(P) + 18, 20, C(hex: 0xFFC766), 0.5)
    c.put(house, x: hx, y: hy, k: k)
    fireflies(c, 6)
    return c.save("icon-1-hanging-house.png")
}

/// 2. The acorn hut, lit, on a moss mound.
func icon2() -> CGImage {
    let c = Canvas()
    c.sky(C(hex: 0x0F1C3D), C(hex: 0x3B3A78), rows: 0...63, bands: 9)
    for i in 0..<36 { c.px(hash(i, 41) % G, hash(i, 42) % 36, 1, 1, C(1, 1, 1), i % 5 == 0 ? 0.9 : 0.4) }
    c.glow(32, 36, 26, C(hex: 0xFFB45C), 0.45)
    c.mossMound(top: 52)
    let hut = art("acorn-lit"), k = 24
    c.put(hut, x: (N - hut.width * k) / 2, y: 52 * P - hut.height * k + 2 * P, k: k)
    fireflies(c, 5)
    return c.save("icon-2-acorn-hut.png")
}

/// 3. The menu-bar Gremlet, big: peeking out of its moss mound with a sprout on its head.
func icon3() -> CGImage {
    let c = Canvas()
    c.sky(C(hex: 0x8FD3F0), C(hex: 0xFBE7C6), rows: 0...63, bands: 9)
    c.glow(46, 14, 14, C(hex: 0xFFF2B0), 0.6)
    c.disc(46, 14, 5, C(hex: 0xFFE27A))
    for (cx, cy, w) in [(10, 12, 12), (22, 7, 9)] { c.px(cx, cy, w, 2, C(1, 1, 1), 0.9); c.px(cx + 2, cy - 1, w - 4, 1, C(1, 1, 1), 0.9) }
    c.mossMound(top: 50)
    let logo = art("logo-1"), k = 13   // 44×36 (2 px per logo pixel)
    let lx = (N - logo.width * k) / 2, ly = 50 * P - logo.height * k + 4 * P
    c.glow(32, 38, 22, C(1, 1, 1), 0.35)
    c.put(logo, x: lx, y: ly, k: k)
    return c.save("icon-3-moss-peeker.png")
}

/// 4. The terminal, overgrown: moss along the top, vines over the glass, a mushroom, a ladybug, a sprout cursor.
func icon4() -> CGImage {
    let c = Canvas()
    nightSky(c)
    let x0 = 8, y0 = 22, w = 48, h = 32
    c.glow(32, 38, 26, C(hex: 0x7CE07A), 0.22)
    c.px(x0, y0, w, h, C(hex: 0x16182A)); c.px(x0, y0, w, 4, C(hex: 0x2E3150))
    for (i, col) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() { c.px(x0 + 2 + i * 3, y0 + 1, 2, 2, C(hex: col)) }
    // Moss over the top edge, spilling down the sides.
    for x in (x0 - 2)..<(x0 + w + 2) {
        let d = 1 + hash(x, 51) % 3
        c.px(x, y0 - 2, 1, d + 1, C(hex: 0x4F9A3E)); c.px(x, y0 - 2, 1, 1, C(hex: 0x8BD66A))
    }
    for (vx, len) in [(x0 + 3, 12), (x0 + 19, 7), (x0 + 37, 15), (x0 + 45, 9)] {
        for k in 0..<len { c.px(vx + (k / 3) % 2, y0 + 1 + k, 1, 1, C(hex: k % 4 == 0 ? 0x8BD66A : 0x3E7A34)) }
        c.px(vx - 1, y0 + len, 3, 1, C(hex: 0x6FBF4E))
    }
    // The prompt, with a sprout for the cursor.
    let o = C(hex: 0xE8875B)
    c.px(x0 + 6, y0 + 13, 1, 1, o); c.px(x0 + 7, y0 + 14, 1, 1, o); c.px(x0 + 8, y0 + 15, 1, 1, o); c.px(x0 + 7, y0 + 16, 1, 1, o); c.px(x0 + 6, y0 + 17, 1, 1, o)
    c.glow(Double(x0 + 15), Double(y0 + 12), 8, C(hex: 0x9CFF8A), 0.45)
    sprout(c, cx: x0 + 14, base: y0 + 19, s: 2)
    for (i, len) in [16, 24, 11].enumerated() { c.px(x0 + 6, y0 + 22 + i * 3, len, 1, C(hex: 0x6C7AA8), 0.8) }
    c.px(x0 + 26, y0 + 22, 9, 1, C(hex: 0x2BB673))
    // A mushroom on the corner, a ladybug on the moss.
    c.px(x0 + w - 2, y0 - 6, 6, 2, C(hex: 0xE04A3A)); c.px(x0 + w - 1, y0 - 7, 4, 1, C(hex: 0xE04A3A)); c.px(x0 + w, y0 - 6, 1, 1, C(1, 1, 1)); c.px(x0 + w + 2, y0 - 5, 1, 1, C(1, 1, 1))
    c.px(x0 + w, y0 - 4, 2, 3, C(hex: 0xF2E6CF))
    c.put(art("critter-ladybug-0"), x: (x0 + 12) * P, y: (y0 - 5) * P, k: 14)
    fireflies(c, 4)
    return c.save("icon-4-overgrown-terminal.png")
}

/// 5. Snail mail: the snail on the moss carrying a glowing note with a "!" (the alerts, on their way).
func icon5() -> CGImage {
    let c = Canvas()
    c.sky(C(hex: 0x2C4A6E), C(hex: 0xF3B37A), rows: 0...63, bands: 10)
    c.mossMound(top: 46)
    let snail = art("critter-snail-0"), k = 64
    let sx = (N - snail.width * k) / 2 - 20, sy = 46 * P - snail.height * k + 3 * P
    c.put(snail, x: sx, y: sy, k: k)
    // The note on its shell, glowing.
    let nx = 22, ny = 15
    c.glow(Double(nx + 6), Double(ny + 5), 12, C(hex: 0xFFE08A), 0.55)
    c.px(nx, ny, 12, 9, C(hex: 0xFFF6DD)); c.px(nx, ny, 12, 1, C(hex: 0xE8D6AE))
    c.px(nx + 1, ny + 1, 5, 4, C(hex: 0xF2E4C2)); c.px(nx + 6, ny + 1, 5, 4, C(hex: 0xF2E4C2))   // the flap
    c.px(nx + 5, ny + 2, 2, 4, C(hex: 0xE8875B)); c.px(nx + 5, ny + 7, 2, 1, C(hex: 0xE8875B))   // "!"
    c.px(nx + 5, ny + 9, 1, 3, C(hex: 0x8B5A2B))   // tied to the shell
    return c.save("icon-5-snail-mail.png")
}

let icons = [icon1(), icon2(), icon3(), icon4(), icon5()]

// Preview sheet: each icon masked like on the Home Screen, at two sizes, on a wallpaper-ish background.
let W = 90 + icons.count * 360, H = 560
let sheet = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let bg = CGGradient(colorsSpace: space, colors: [C(hex: 0x6E8FC0).cg, C(hex: 0x3A2E4A).cg] as CFArray, locations: [0, 1])!
sheet.drawLinearGradient(bg, start: CGPoint(x: 0, y: H), end: .zero, options: [])
sheet.interpolationQuality = .high
for (i, img) in icons.enumerated() {
    let x = 60 + i * 360
    for (size, y) in [(300, 200), (90, 50)] {
        let ox = size == 300 ? x : x + 105
        let r = CGRect(x: ox, y: y, width: size, height: size)
        sheet.saveGState()
        sheet.addPath(CGPath(roundedRect: r, cornerWidth: CGFloat(size) * 0.225, cornerHeight: CGFloat(size) * 0.225, transform: nil))
        sheet.clip(); sheet.draw(img, in: r); sheet.restoreGState()
    }
}
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(outDir)/icon-options.png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, sheet.makeImage()!, nil); CGImageDestinationFinalize(out)
print("wrote \(icons.count) icons and icon-options.png")
