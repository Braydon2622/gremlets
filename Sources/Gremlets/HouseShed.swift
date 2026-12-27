import AppKit
import GremletsCore

/// The garden shed that hangs in the top-right corner: a plank cabin under a thick mossy gable, with a hayloft window, a
/// door with a lamp beside it, a window over potted seedlings, and a rake and a spade leaning on its wall. (44 × 26 px;
/// the porch top, where Gremlets stand, is two pixels up.)
///
/// Everything it owns stays left of x 18: the vegetable patch, the rain barrel, the basket and the pantry have the rest
/// of the porch.
enum GardenShedArt {
    static let picture: HousePicture = {
        let off = body(lit: false), on = body(lit: true)
        return HousePicture(body: off.image, lights: HousePaint.difference(on, off), foliage: (-1...1).map { leaves(lean: $0).image },
                            hangers: [], chimney: (0, 0), window: (11.5, 7.5))
    }()

    /// The whole picture, for previews and exports.
    static func shed(lit: Bool) -> CGImage { picture.still(lit: lit) }

    private static func body(lit: Bool) -> PixelCanvas {
        typealias P = HousePaint
        var cv = PixelCanvas(44, 26)
        let glass = lit ? P.warm : P.night, glassHi = lit ? P.warmHi : P.nightHi
        // The twig porch, the same as the cottage's.
        for x in 0..<44 {
            cv.set(x, 0, x % 5 == 1 ? P.bark[0] : P.bark[1])
            cv.set(x, 1, x % 5 == 1 ? P.oak[0] : (x % 5 == 2 ? P.oak[3] : P.oak[2]))
        }
        // Walls and gable: upright planks, lit from the left, in shade under the roof.
        for x in 2...13 { for y in 2...19 where y < 12 || abs(Double(x) - 7.5) < (22 - Double(y)) * 0.72 - 1.5 {
            var v = 0.86 - Double(x - 2) * 0.04
            if x % 3 == 1 { v -= 0.26 }
            if x == 13 { v = 0.1 }
            if y == 11 { v -= 0.35 } else if y > 11 { v -= 0.12 }
            cv.set(x, y, P.tone(P.oak, v))
        }}
        cv.set(8, 4, P.oak[1]); cv.set(3, 10, P.oak[1])   // knots
        cv.hspan(2, 13, 12, P.bark[2]); cv.hspan(2, 6, 12, P.bark[3])   // the tie beam
        // The roof: turf laid thick over both slopes, bright on the sunny one, with a ragged hem.
        for y in 11...23 {
            let half = min(8, Int(((23.4 - Double(y)) * 0.72).rounded()))
            for d in max(0, half - 3)...half {
                for left in [true, false] {
                    let x = left ? 7 - d : 8 + d
                    if y == 11 && d < half - 2 { continue }
                    var v = left ? 0.72 : 0.42
                    if d == half { v += left ? 0.28 : 0.18 } else if d == half - 3 || y == 11 { v -= 0.36 }
                    if (x * 5 + y * 3) % 7 < 2 { v -= 0.2 }
                    cv.set(x, y, P.tone(P.moss, v))
                }
            }
        }
        cv.set(7, 23, P.moss[4]); cv.set(8, 23, P.moss[3])
        for (x, y) in [(1, 10), (5, 13), (14, 10), (10, 14)] { cv.set(x, y, P.moss[1]) }   // strands off the hem
        cv.set(3, 18, 0xFFFFFF); cv.set(11, 20, 0xFFE45C)
        // The hayloft window in the gable.
        for (x, y) in [(7, 17), (8, 17), (6, 16), (9, 16), (6, 15), (9, 15), (7, 14), (8, 14)] { cv.set(x, y, P.dark) }
        cv.rect(7, 15, 2, 2, glass); cv.set(7, 16, glassHi)
        // The door: a light frame round braced boards, a brass latch, a stone step.
        cv.rect(2, 2, 5, 8, P.oak[4]); cv.vspan(6, 2, 9, P.oak[2])
        cv.rect(3, 2, 3, 7, 0x4F7F4A); cv.vspan(4, 2, 8, 0x5F9457); cv.hspan(3, 5, 7, 0x3D683C); cv.hspan(3, 5, 3, 0x3D683C)
        cv.set(5, 5, 0xFFD36B)
        cv.hspan(2, 6, 1, P.stone[3])
        // The lamp on its bracket.
        cv.set(7, 9, P.iron); cv.set(7, 8, lit ? P.warmHi : 0xB9A67A); cv.set(7, 7, lit ? P.warm : 0x8E7A52); cv.set(7, 6, P.iron)
        // The window, and its sill.
        cv.rect(9, 6, 5, 4, P.dark); cv.rect(10, 6, 3, 3, glass)
        cv.set(10, 8, glassHi); cv.set(11, 8, glassHi); cv.set(10, 7, glassHi)
        if lit { cv.set(12, 6, P.warmLow) }
        cv.hspan(9, 13, 5, P.oak[4])
        // Pots along the wall under it (their seedlings: see `leaves`).
        for x in [9, 12] { cv.hspan(x, x + 1, 2, 0xA8502E); cv.set(x, 3, 0xD87A4C); cv.set(x + 1, 3, 0xC2643A) }
        // A spade and a rake, leaning.
        cv.vspan(14, 4, 7, P.oak[4]); cv.rect(14, 2, 2, 2, P.stone[3])
        cv.vspan(16, 2, 7, P.oak[4]); cv.hspan(15, 17, 8, P.stone[2]); for x in [15, 17] { cv.set(x, 9, P.stone[3]) }
        return P.outlined(cv, 0.62, keep: P.petals)
    }

    /// The seedlings in their pots, a fern frond off the eaves, and a tuft on the ridge.
    private static func leaves(lean d: Int) -> PixelCanvas {
        typealias P = HousePaint
        var cv = PixelCanvas(44, 26)
        cv.set(9, 4, P.moss[2]); cv.set(10, 4, P.moss[4]); cv.set(9 + max(0, d), 5, P.moss[3])
        cv.set(12, 4, P.moss[2]); cv.set(13, 4, P.moss[3]); cv.set(12 + max(0, d), 5, 0xFF8FB1)
        cv.set(7, 24, P.moss[2]); cv.set(8, 24, P.moss[3]); cv.set(6 + max(0, d), 25, P.moss[4]); cv.set(9 + min(0, d), 25, P.moss[4])
        return P.outlined(cv, 0.85, keep: P.petals + [P.moss[4]])
    }
}

/// The leaf that swings in the top-right corner when the houses leave room for it: one broad leaf, cupped, sunlit from
/// the left, with a midrib and paired veins. (34 × 10 px; its middle, where Gremlets stand, is 3 px up.)
enum LeafSwingArt {
    static let leaf: CGImage = {
        var cv = PixelCanvas(34, 10)
        let green: [UInt32] = [0x3F7F33, 0x559C3C, 0x70B948, 0x92D45E, 0xBCEB86]
        for x in 1..<33 {
            let t = Double(x - 1) / 31
            let cup = Int((pow(abs(t - 0.5) * 2, 2) * 4).rounded()), thick = 3 + Int((sin(t * .pi) * 2).rounded())
            for y in 0..<thick {
                var v = 0.62 - t * 0.28 + (y == thick - 1 ? 0.34 : y == 0 ? -0.38 : 0)
                // Veins run up and out from the midrib, a bright cell between each pair.
                let vein = (x < 17 ? x + y : x - y + 40) % 5
                if y > 0, y < thick - 1 { v += vein == 0 ? -0.3 : vein == 2 ? 0.12 : 0 }
                cv.set(x, 1 + cup + y, HousePaint.tone(green, v))
            }
            if x < 32 { cv.set(x, 1 + cup + max(0, thick / 2 - 1), x > 18 ? 0x7FBB55 : 0xA4D872) }
        }
        // The stem curling off the right end; dew, and two small flowers.
        cv.set(33, 6, green[0]); cv.set(33, 7, green[0]); cv.set(32, 8, green[1]); cv.set(31, 9, green[1])
        cv.set(9, 5, 0xE8F8FF); cv.set(21, 5, 0xFF8FB1); cv.set(23, 5, 0xFFE45C)
        return HousePaint.outlined(cv, 0.68, keep: HousePaint.petals + [0xE8F8FF]).image
    }()
}
