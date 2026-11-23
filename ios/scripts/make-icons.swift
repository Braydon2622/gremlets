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
        ctx = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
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

let icons = [iconC1(), iconC2(), iconC()]

// Preview sheet: each icon masked like on the Home Screen, at two sizes, on a wallpaper-ish background.
let W = 1800, H = 760
let sheet = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let bg = CGGradient(colorsSpace: space, colors: [C(hex: 0x6E8FC0).cg, C(hex: 0x3A2E4A).cg] as CFArray, locations: [0, 1])!
sheet.drawLinearGradient(bg, start: CGPoint(x: 0, y: H), end: .zero, options: [])
sheet.interpolationQuality = .high
for (i, img) in icons.enumerated() {
    let x = 90 + i * 580
    for (size, y) in [(440, 200), (120, 40)] {
        let ox = size == 440 ? x : x + 160
        let r = CGRect(x: ox, y: y, width: size, height: size)
        sheet.saveGState()
        sheet.addPath(CGPath(roundedRect: r, cornerWidth: CGFloat(size) * 0.225, cornerHeight: CGFloat(size) * 0.225, transform: nil))
        sheet.clip(); sheet.draw(img, in: r); sheet.restoreGState()
    }
}
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(outDir)/icon-options.png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, sheet.makeImage()!, nil); CGImageDestinationFinalize(out)
print("wrote 3 icons and icon-options.png")
