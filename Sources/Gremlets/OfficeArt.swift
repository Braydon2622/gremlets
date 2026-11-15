// Back Office only: left out of public builds (scripts/bundle.sh --public).
#if !PUBLIC_BUILD
import AppKit
import GremletsCore

/// What the building looks like at one moment (OfficeRenderer fills it in from `Office` and its own animations).
struct OfficeScene {
    var rooms: Set<OfficeRoom>
    var t: Double
    var night: Bool
    // Workshop
    var workers = 0, lantern = false, flag = false
    // Railroad: a car moving (x in art px, carrying a sale or rolling out as a return), cargo on the platform, signal.
    var car: (x: Double, returning: Bool)?
    var cargo = 0
    var signalRed = false
    // Aquarium
    var fish: [Office.Fish] = []
    // Post Office: letters in the pigeonholes (unread first), the pigeon flying in (0...1) or nil.
    var letters = 0, unread = 0
    var pigeon: Double?
    // Factory: crates on the belt (x in art px, ok?), the last stamp (true green, false smoke), its lantern.
    var crates: [(x: Double, ok: Bool)] = []
    var factoryLantern = false
    // Notice Board: reminders (yellow) and updates (blue), newest last.
    var notes: [Bool] = []
    // Farm Racetrack: the car's way round (0...1 per lap, nil parked), green or red trade, today green, health.
    var racer: (u: Double, green: Bool)?
    var farmGreen = false
    var farmHealthy = true
    /// A red day: a Gremlet sits on the notice board's roof under an umbrella.
    var rain = false
    /// How far the office has grown (0...5): flower boxes, string lights, ivy, a gold sign, a clock tower.
    var level = 0
    /// Rooms switched on that haven't had anything to show yet: curtained windows, waiting.
    var dormant: Set<OfficeRoom> = []
}

/// Pixel art for the Back Office: one building (120 × 78 art pixels), two floors and a mossy roof. Ground floor: the
/// Railroad (a track through a little station, cargo stacking up on the platform, a signal) and the Factory (a
/// conveyor with crates, a stamp, a chimney). Upstairs: the Workshop (desks), the Aquarium (a tank of fish) and the
/// Post Office (pigeonholes and a mailbox). A room that's switched off has its windows boarded up.
enum OfficeArt {
    static let width = 138, height = 78

    static func building(_ s: OfficeScene) -> CGImage {
        var cv = PixelCanvas(width, height)
        let wood: UInt32 = 0xB8875A, woodDark: UInt32 = 0x8A5A35, woodLine: UInt32 = 0xA5764C, ink: UInt32 = 0x3A2614
        // Foundation and the two floors' walls.
        cv.rect(0, 0, 120, 2, 0x8A7A68)
        cv.rect(0, 2, 72, 28, 0x6B4A34)                       // the station, open at the front
        cv.rect(72, 2, 48, 28, 0x9E5A44)                      // the factory's brick
        for y in stride(from: 4, to: 30, by: 3) { for x in stride(from: 72 + (y % 2) * 3, to: 120, by: 6) { cv.set(x, y, 0x844634) } }
        cv.rect(0, 30, 120, 2, woodDark)                      // the floor beam
        cv.rect(0, 32, 120, 28, wood)
        for y in stride(from: 35, to: 60, by: 4) { cv.rect(0, y, 120, 1, woodLine) }
        cv.rect(39, 32, 1, 28, woodDark); cv.rect(79, 32, 1, 28, woodDark); cv.rect(71, 2, 1, 28, 0x553620)
        // The moss roof, the pigeon loft and the flagpole.
        for (i, y) in (60...67).enumerated() { cv.rect(i, y, 120 - 2 * i, 1, i == 0 ? 0x4C8A3A : (i % 2 == 0 ? 0x6CC04A : 0x7FCB5A)) }
        for x in stride(from: 2, to: 118, by: 7) { cv.set(x, 59, 0x5E9E46); cv.set(x + 1, 58, 0x4C8A3A) }   // moss hanging over the edge
        board(&cv, s.night)
        dressRoof(&cv)

        // ---- Railroad (x 0...70)
        if s.rooms.contains(.railroad) {
            cv.rect(0, 3, 71, 1, 0x5E5A52); cv.rect(0, 5, 71, 1, 0x5E5A52)
            for x in stride(from: 1, to: 71, by: 3) { cv.rect(x, 2, 1, 5, 0x6B4428) }
            cv.rect(20, 7, 38, 3, 0xA89C8A); cv.rect(20, 9, 38, 1, 0xC8BCA8)       // the platform
            for i in 0..<min(12, s.cargo) {
                let x = 23 + (i % 4) * 8, y = 10 + (i / 4) * 4
                cv.rect(x, y, 6, 3, i % 3 == 0 ? 0xC9A15A : i % 3 == 1 ? 0xB8924E : 0xD9B46A); cv.set(x + 2, y + 1, 0x8A6A3A)
            }
            cv.rect(26, 22, 22, 4, 0xF2E6D0); cv.rect(26, 22, 22, 1, 0xC9A15A)      // the station sign
            for x in stride(from: 28, to: 46, by: 3) { cv.set(x, 24, 0x8A6A3A) }
            cv.rect(64, 6, 1, 14, 0x3A3A3A); cv.rect(63, 17, 3, 4, 0x2A2A2A)          // the signal
            cv.set(64, 19, s.signalRed ? 0xFF4A3A : 0x4A2A2A); cv.set(64, 18, s.signalRed ? 0x2A4A2A : 0x5FE06A)
            if let car = s.car {
                let x = Int(car.x.rounded())
                let body: UInt32 = car.returning ? 0x8A7A68 : 0x3F8CC9
                cv.rect(x, 7, 10, 5, body); cv.rect(x, 11, 10, 1, car.returning ? 0x6A5A48 : 0x6FB8F0)
                cv.set(x + 1, 6, 0x2A2A2A); cv.set(x + 2, 6, 0x2A2A2A); cv.set(x + 7, 6, 0x2A2A2A); cv.set(x + 8, 6, 0x2A2A2A)
                if !car.returning { cv.rect(x + 3, 12, 4, 3, 0xF5B82E); cv.set(x + 4, 13, 0xFFE45C) }
            }
        } else if s.dormant.contains(.railroad) { curtained(&cv, 4, 8, 64, 18, s.night) } else { boarded(&cv, 4, 8, 64, 18) }

        // ---- Factory (x 72...119)
        if s.rooms.contains(.factory) {
            cv.rect(76, 8, 40, 2, 0x3A3A3A)
            for x in stride(from: 77, to: 116, by: 4) { cv.set(x, 7, 0x6A6A6A) }
            cv.rect(76, 4, 1, 4, 0x553620); cv.rect(115, 4, 1, 4, 0x553620)
            for c in s.crates {
                let x = Int(c.x.rounded())
                cv.rect(x, 10, 5, 4, 0xC9A15A); cv.rect(x, 13, 5, 1, 0xA88445); cv.set(x + 2, 11, 0x8A6A3A)
                if x >= 104 { cv.rect(x + 1, 11, 3, 2, c.ok ? 0x5FAF4A : 0x5A5A5A) }   // stamped (or scorched)
            }
            cv.rect(104, 18, 6, 3, 0x6B4428); cv.rect(106, 14, 2, 4, 0x8A5A35)        // the stamp press
            cv.rect(74, 16, 2, 3, s.factoryLantern ? 0xFFC845 : 0x8A7A58)
            // The chimney, through the roof.
            cv.rect(108, 60, 5, 12, 0xB0603A); cv.rect(107, 71, 7, 1, 0x8A4A2E)
        } else if s.dormant.contains(.factory) { curtained(&cv, 78, 8, 36, 16, s.night) } else { boarded(&cv, 78, 8, 36, 16) }

        // ---- Workshop (x 0...38)
        if s.rooms.contains(.workshop) {
            let glass: UInt32 = s.night ? 0xFFD36B : (s.workers > 0 ? 0xF2E3B0 : 0x5A6A88)
            cv.rect(3, 35, 33, 21, 0x6B4428); cv.rect(4, 36, 31, 19, glass)
            for (i, x) in [7, 17, 27].enumerated() {
                if i < s.workers {
                    let bob = (Int(s.t * 2.5) + i) % 2
                    cv.rect(x, 41 + bob, 4, 4, 0x8BD66A); cv.set(x + 1, 45 + bob, 0x5E9E46)
                    cv.set(x, 43 + bob, 0x2A1A10); cv.set(x + 3, 43 + bob, 0x2A1A10)
                }
                cv.rect(x - 2, 38, 8, 3, 0x8A5A35); cv.set(x + 5, 41, 0xF6EFDF)
            }
            cv.rect(36, 44, 2, 1, 0x3A2A1C); cv.rect(36, 40, 3, 4, s.lantern ? 0xFFC845 : 0x8A7A58); cv.set(37, 42, s.lantern ? 0xFFF0B8 : 0x9A8A68)
            cv.rect(8, 68, 1, 9, 0x6B4428)
            if s.flag { cv.rect(9, 72, 6, 4, 0x5FAF4A); cv.set(9, 75, 0x9BDB6E); cv.set(14, 72, 0x4C8A3A) }
        } else if s.dormant.contains(.workshop) { curtained(&cv, 4, 36, 31, 19, s.night) } else { boarded(&cv, 4, 36, 31, 19) }

        // ---- Aquarium (x 40...78)
        if s.rooms.contains(.aquarium) {
            let murky = s.fish.contains { $0.error }
            cv.rect(42, 34, 36, 24, 0x6B4428)
            cv.rect(43, 35, 34, 22, murky ? 0x5A7A5A : (s.night ? 0x2F5C80 : 0x5BA7D9))
            cv.rect(43, 54, 34, 3, murky ? 0x6A8A6A : (s.night ? 0x4A7AA0 : 0x8FCBEF))
            cv.rect(43, 35, 34, 2, 0xD8C8A0)                                       // sand
            for (x, h) in [(46, 6), (49, 4), (70, 7), (73, 5)] { for k in 0..<h { cv.set(x + (k % 2), 37 + k, 0x4C8A3A) } }
            for i in 0..<3 { let y = 37 + Int((s.t * 6 + Double(i * 7)).truncatingRemainder(dividingBy: 17)); cv.set(52 + i * 7, y, 0xDFF4FF) }
            for (i, f) in s.fish.prefix(6).enumerated() {
                let len = 4 + Int((min(3, f.size) * 1.5).rounded())
                let span = 30.0 - Double(len)
                let phase = s.t * (f.paused ? 0.05 : 0.25 + 0.05 * Double(i)) + Double(i) * 1.7
                let u = (sin(phase) + 1) / 2
                let x = 44 + Int((u * span).rounded())
                let y = f.paused ? 37 : 39 + (i * 3) % 14 + Int((sin(s.t * 1.3 + Double(i)) * 1).rounded())
                let dir = cos(phase) >= 0 ? 1 : -1
                let col: UInt32 = f.paused ? 0x9A9A9A : f.pnl >= 0 ? 0x5FD06A : 0xF06A5A
                let shade: UInt32 = f.paused ? 0x7A7A7A : f.pnl >= 0 ? 0x3FA04A : 0xC04A3A
                for k in 0..<len { cv.set(x + k, y, col); if len > 4 && k > 0 && k < len - 1 { cv.set(x + k, y + 1, shade) } }
                let tail = dir > 0 ? x - 1 : x + len
                cv.set(tail, y + 1, shade); cv.set(tail, y - 1, shade)
                cv.set(dir > 0 ? x + len - 1 : x, y, 0x1E1A16)                    // the eye
                if f.paused, Int(s.t) % 2 == 0 { cv.set(x + len / 2, y + 3, 0xDFF4FF) }
            }
        } else if s.dormant.contains(.aquarium) { curtained(&cv, 43, 35, 34, 22, s.night) } else { boarded(&cv, 43, 35, 34, 22) }

        // ---- Post Office (x 80...119)
        if s.rooms.contains(.postOffice) {
            cv.rect(80, 32, 40, 28, 0xE8DCC2)
            for y in stride(from: 35, to: 60, by: 4) { cv.rect(80, y, 40, 1, 0xD8CCB0) }
            for r in 0..<3 { for c in 0..<5 {
                let x = 83 + c * 4, y = 41 + r * 4, i = r * 5 + c
                cv.rect(x, y, 4, 4, 0x8A5A35); cv.rect(x + 1, y + 1, 2, 2, 0x5A3A20)
                if i < s.letters { cv.rect(x + 1, y + 1, 2, 2, i < s.unread ? 0xFFFFFF : 0xD8CCB0) }
            }}
            cv.rect(106, 35, 8, 9, 0x3F6CC9); cv.rect(106, 43, 8, 1, 0x2F5099); cv.rect(108, 40, 4, 1, 0x1E2A50)   // mailbox
            if s.unread > 0 { cv.rect(114, 40, 1, 6, 0x553620); cv.rect(115, 44, 3, 2, 0xE0453A) } else { cv.rect(114, 39, 4, 1, 0xE0453A) }
            // The pigeon loft on the roof, and the pigeon (at home, or flying in with a letter).
            cv.rect(90, 68, 12, 6, 0xC9A15A); cv.rect(89, 74, 14, 1, 0x8A5A35); cv.rect(94, 69, 4, 3, 0x3A2614)
            let (px, py): (Int, Int)
            if let p = s.pigeon { px = Int(118 - p * 22); py = Int(76 - p * 4) } else { px = 98; py = 75 }
            let wing = s.pigeon != nil && Int(s.t * 10) % 2 == 0
            cv.rect(px, py - 2, 3, 2, 0x9AA0AA); cv.set(px - 1, py - 1, 0x9AA0AA); cv.set(px - 1, py, 0x6A6E78)
            cv.set(px + 1, py - (wing ? 0 : 3), 0x7A808A); cv.set(px - 2, py - 1, 0xF2B640)
            if s.pigeon != nil { cv.rect(px + 1, py - 4, 2, 1, 0xFFFFFF) }
        } else if s.dormant.contains(.postOffice) { curtained(&cv, 82, 36, 34, 20, s.night) } else { boarded(&cv, 82, 36, 34, 20) }
        // ---- Notice Board (outside, by the post office): a cork board on two posts under a little moss roof.
        if s.rooms.contains(.board) {
            cv.rect(123, 0, 1, 40, 0x6B4428); cv.rect(135, 0, 1, 40, 0x6B4428)
            cv.rect(121, 16, 17, 22, 0x6B4428); cv.rect(122, 17, 15, 20, 0xC8965A)
            for x in stride(from: 123, to: 137, by: 3) { for y in stride(from: 18, to: 37, by: 4) { cv.set(x, y, 0xB0804A) } }
            for (i, r) in s.notes.suffix(15).enumerated() {
                let x = 123 + (i % 3) * 5, y = 33 - (i / 3) * 4
                cv.rect(x, y, 4, 3, r ? 0xFFE45C : 0xBFE6FA); cv.set(x + 1, y + 2, r ? 0xE0453A : 0x3F8CC9)
                cv.set(x + 1, y, r ? 0xD8B83A : 0x8FB8D8); cv.set(x + 2, y + 1, r ? 0xD8B83A : 0x8FB8D8)
            }
            for (i, y) in (38...40).enumerated() { cv.rect(120 + i, y, 18 - 2 * i, 1, i % 2 == 0 ? 0x6CC04A : 0x4C8A3A) }
            if s.rain {   // keeping you company under a leaf umbrella
                let bob = Int(s.t * 1.5) % 2
                cv.rect(127, 41, 5, 4, 0x8BD66A); cv.set(128, 43, 0x2A1A10); cv.set(130, 43, 0x2A1A10); cv.rect(127, 41, 5, 1, 0x5E9E46)
                cv.rect(129, 45, 1, 5 + bob, 0x6B4428)
                for (i, w) in [11, 9, 5].enumerated() { cv.rect(129 - w / 2, 50 + bob + i, w, 1, i == 0 ? 0x3F9A4A : 0x5FBF5A) }
            }
        }
        // ---- Growth: the office fills out as the work piles up (OfficeController.levels).
        if s.level >= 1 {   // flower boxes under the upstairs windows
            for (x0, x1) in [(4, 35), (43, 77)] {
                cv.rect(x0, 33, x1 - x0, 2, 0x8A5A35)
                for x in stride(from: x0 + 1, to: x1, by: 3) { cv.set(x, 35, [0xF27BA8, 0xFFD24A, 0xF6EFDF, 0xB07BF2][(x / 3) % 4]); cv.set(x + 1, 35, 0x5E9E46) }
            }
        }
        if s.level >= 2 {   // string lights along the roof's edge
            for x in stride(from: 3, to: 117, by: 4) {
                let on = s.night || (Int(s.t * 2) + x / 4) % 3 != 0
                cv.set(x, 58, on ? [0xFFE45C, 0xF27BA8, 0x7FD4FF, 0x9BEA7A][(x / 4) % 4] : 0x6A5A48)
                cv.set(x + 2, 59, 0x3A2A1C)
            }
        }
        if s.level >= 3 {   // ivy up the walls
            for y in stride(from: 3, to: 58, by: 1) where (y * 7) % 5 < 3 {
                cv.set(0, y, y % 3 == 0 ? 0x4C8A3A : 0x5FAF4A); if y % 4 == 0 { cv.set(1, y, 0x6CC04A) }
                if y < 30, y % 3 != 1 { cv.set(119, y, 0x4C8A3A); if y % 5 == 0 { cv.set(118, y, 0x6CC04A) } }
            }
        }
        if s.level >= 4 {   // a gold sign over the station
            cv.rect(24, 27, 26, 3, 0xD9A82E); cv.rect(25, 28, 24, 1, 0xF5D36A)
            for x in stride(from: 27, to: 48, by: 4) { cv.set(x, 28, 0x8A6A1A) }
        }
        if s.level >= 5, s.rooms.contains(.postOffice) {   // the pigeon loft becomes a clock tower
            cv.rect(91, 74, 10, 4, 0xC9A15A); cv.rect(90, 77, 12, 1, 0x8A5A35)
            cv.rect(94, 74, 4, 3, 0xF6EFDF)
            let h = Int(s.t / 3) % 4
            cv.set(95 + (h == 1 ? 1 : 0), 75 + (h == 0 ? 1 : 0), 0x1E1A16); cv.set(95, 75, 0x1E1A16)
        }

        // ---- Rooftop Farm (on the roof, between the flagpole and the pigeon loft): two planter boxes of crops.
        // A trade in progress = the little farmer walking the rows (green sprout: a winning trade, red: a losing one);
        // a green day = the sunflower in bloom; the farm needing a look = a wilted crop with a small sign.
        if s.rooms.contains(.farm) {
            let soil: UInt32 = 0x5A3A22, plank: UInt32 = 0x9A6A3C, plankDark: UInt32 = 0x6B4428
            for (x0, x1) in [(18, 48), (54, 84)] {
                cv.rect(x0, 68, x1 - x0, 3, plank); cv.rect(x0, 68, x1 - x0, 1, plankDark)
                cv.rect(x0, 70, x1 - x0, 1, 0xB8875A)
                cv.rect(x0 + 1, 71, x1 - x0 - 2, 1, soil)
                for x in stride(from: x0 + 2, to: x1 - 1, by: 4) { cv.set(x, 68, plankDark) }
                for (i, x) in stride(from: x0 + 2, to: x1 - 2, by: 3).enumerated() {
                    switch (i + x0) % 3 {
                    case 0:   // leafy greens
                        cv.set(x, 72, 0x4C8A3A); cv.set(x + 1, 72, 0x6CC04A); cv.set(x, 73, 0x7FCB5A)
                    case 1:   // carrot tops
                        cv.set(x, 72, 0x5E9E46); cv.set(x, 73, 0x7FCB5A); cv.set(x + 1, 74, 0x5E9E46); cv.set(x, 71, 0xF08A2A)
                    default:  // a little tomato vine
                        cv.set(x, 72, 0x4C8A3A); cv.set(x, 73, 0x5E9E46); cv.set(x + 1, 73, 0xE0453A)
                    }
                }
            }
            // the sunflower at the end of the second box: blooms on a green day, a closed bud otherwise
            cv.rect(87, 68, 1, 8, 0x4C8A3A); cv.set(86, 71, 0x6CC04A); cv.set(85, 72, 0x6CC04A); cv.set(88, 73, 0x6CC04A)
            if s.farmGreen {
                for dy in -2...2 { for dx in -2...2 where abs(dx) + abs(dy) <= 3 && !(abs(dx) == 2 && abs(dy) == 2) { cv.set(87 + dx, 78 + dy, (dx + dy) % 2 == 0 ? 0xFFD24A : 0xF2B640) } }
                cv.rect(86, 77, 2, 2, 0x7A4A1A)
            } else {
                cv.rect(86, 76, 2, 2, 0x6CC04A); cv.set(87, 78, 0x5E9E46)
            }
            if !s.farmHealthy {   // a wilted crop and a little sign: needs a look
                cv.set(22, 72, 0xA88A3A); cv.set(23, 73, 0xA88A3A)
                cv.rect(25, 72, 1, 3, plankDark); cv.rect(23, 75, 5, 3, 0xF6EFDF); cv.set(25, 76, 0xE0453A)
            }
            if let r = s.racer {   // the farmer, walking the rows with today's sprout
                let x = 19 + Int((r.u.truncatingRemainder(dividingBy: 1)) * 64)
                let bob = Int(s.t * 4) % 2
                cv.rect(x, 71 + bob, 3, 3, 0x8BD66A); cv.rect(x, 74 + bob, 3, 1, 0x5E9E46)
                cv.set(x, 72 + bob, 0x2A1A10); cv.set(x + 2, 72 + bob, 0x2A1A10)
                cv.set(x + 3, 73 + bob, r.green ? 0x5FD06A : 0xE0453A); cv.set(x + 3, 74 + bob, 0x4C8A3A)
            }
        }
        dressMoss(&cv, s)
        _ = ink
        cv.outline(0.72)
        return cv.image
    }

    /// The storm cloud that hangs over the building on a red day (64 × 18).
    static func cloud(_ t: Double) -> CGImage {
        var cv = PixelCanvas(64, 18)
        let drift = sin(t * 0.4) * 1.5
        for (cx, cy, r) in [(12.0, 7.0, 6.5), (24, 10, 8.5), (38, 10, 9), (51, 7, 7)] {
            cv.blob(cx + drift, cy, r, r * 0.75, base: 0x8C93A3, light: 0xAEB4C2, shade: 0x6A7182)
        }
        cv.rect(6, 1, 52, 4, 0x6A7182)
        cv.outline(0.7)
        return cv.image
    }

    /// Polish: roof shingles with a light top edge, moss tufts along the ridge, and sills under the upstairs windows.
    private static func dressRoof(_ cv: inout PixelCanvas) {
        for (i, y) in (60...66).enumerated() {
            for x in stride(from: i + 2 + (y % 2) * 2, to: 118 - i, by: 4) { cv.set(x, y, y % 2 == 0 ? 0x5EAE42 : 0x6FBF50) }
        }
        cv.rect(7, 67, 106, 1, 0x9BDB6E)                                         // sunlit ridge
        for x in stride(from: 8, to: 112, by: 5) { cv.set(x, 68, 0x7FCB5A); if x % 3 == 0 { cv.set(x + 1, 69, 0x6CC04A) } }
        cv.rect(3, 34, 33, 1, 0xD9B07A); cv.rect(42, 33, 36, 1, 0xD9B07A)        // window sills
        cv.rect(0, 31, 120, 1, 0x6E4426)                                          // a shadow under the floor beam
    }

    /// The moss meets the building: a mossy skirt along the foundation (matching the floor moss it stands in), creeping
    /// up the corners and round the notice board's posts, and trails dripping from the roof's edge.
    private static func dressMoss(_ cv: inout PixelCanvas, _ s: OfficeScene) {
        if s.rooms.contains(.workshop) { cv.set(5, 54, 0xFFFFFF); cv.set(6, 53, 0xFFFFFF) }   // glints on the glass
        if s.rooms.contains(.aquarium) { cv.set(44, 55, 0xFFFFFF); cv.set(45, 54, 0xFFFFFF) }
        let greens: [UInt32] = [0x4C8A3A, 0x5E9E46, 0x6CC04A, 0x7FCB5A]
        for x in 0..<120 {
            let h = 1 + (x * 7 + x / 3) % 3
            for y in 0..<h { cv.set(x, y, greens[(x + y) % 4]) }
            if (x * 13) % 11 == 0 { cv.set(x, h, 0x9BDB6E) }                        // a sprig
            if (x * 17) % 23 == 0 { cv.set(x, h, [0xF6EFDF, 0xFFD24A, 0xF27BA8][x % 3]) }   // a tiny flower
        }
        for (x, top) in [(0, 9), (1, 6), (2, 4), (119, 8), (118, 5), (117, 3)] { for y in 2..<top { cv.set(x, y, greens[(x + y) % 4]) } }
        if s.rooms.contains(.board) { for x in [122, 123, 124, 134, 135, 136] { for y in 0..<(2 + x % 3) { cv.set(x, y, greens[(x + y) % 4]) } } }
        for (x, len) in [(4, 4), (13, 2), (27, 5), (46, 3), (61, 4), (83, 2), (97, 5), (112, 3)] {
            for k in 0..<len { cv.set(x + (k % 2), 58 - k, k == len - 1 ? 0x7FCB5A : 0x4C8A3A) }
        }
    }

    /// The main door between the station and the factory.
    private static func board(_ cv: inout PixelCanvas, _ night: Bool) {
        cv.rect(66, 22, 6, 1, 0x553620)
    }

    /// A room that's open but has nothing to show yet: a window with drawn curtains (and a warm glow at night).
    private static func curtained(_ cv: inout PixelCanvas, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ night: Bool) {
        cv.rect(x, y, w, h, night ? 0xE8C77A : 0x5A6A88)
        let cw = max(3, w / 3)
        for k in 0..<cw { let shade: UInt32 = k % 2 == 0 ? 0xC98A9A : 0xB87888
            cv.rect(x + k, y, 1, h, shade); cv.rect(x + w - 1 - k, y, 1, h, shade) }
        cv.rect(x, y + h - 2, w, 2, 0x8A5A35)                                    // the curtain rail
        cv.rect(x + cw - 1, y + h / 2, 1, 1, 0xF6EFDF); cv.rect(x + w - cw, y + h / 2, 1, 1, 0xF6EFDF)   // tie-backs
    }

    /// Planks over a window (that room is switched off).
    private static func boarded(_ cv: inout PixelCanvas, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        cv.rect(x, y, w, h, 0x4A3A2C)
        for k in stride(from: 0, to: h, by: 4) { cv.rect(x, y + k, w, 2, 0x8A6A48) }
        for i in 0..<w where (i + y) % 9 == 0 { cv.rect(x + i, y, 1, h, 0x6B4A34) }
    }

    /// A small paper card: a coloured dot for the severity, the title, and the detail or amount underneath.
    static func card(_ e: OfficeEvent, scale: CGFloat) -> CGImage? {
        let sub = e.detail ?? e.amount.map { String(format: "%.2f", $0) }
        return paper(lines: [(e.title, sub)], dots: [e.severity], header: nil, scale: scale, maxWidth: 260)
    }

    /// Hovering the building: today at a glance, and the letters (sender and first line only).
    static func summary(_ r: Office.Report, letters: [Office.Letter], board: [Office.Note] = [], rooms: Set<OfficeRoom>, scale: CGFloat) -> CGImage? {
        var lines: [(String, String?)] = []
        var dots: [OfficeEvent.Severity] = []
        func money(_ v: Double) -> String { (v < 0 ? "-" : "") + String(format: "$%.2f", abs(v)) }
        if rooms.contains(.workshop) { lines.append(("Workshop", "\(r.claudeDone) Claude task\(r.claudeDone == 1 ? "" : "s") done today")); dots.append(.good) }
        if rooms.contains(.railroad) { lines.append(("Railroad", "\(r.sales) sale\(r.sales == 1 ? "" : "s") · \(money(r.salesTotal))" + (r.returns > 0 ? " · \(r.returns) returned" : ""))); dots.append(.info) }
        if rooms.contains(.aquarium) { lines.append(("Aquarium", r.bots == 0 ? "no bots reporting yet" : "\(r.bots) bot\(r.bots == 1 ? "" : "s") · \(money(r.pnl)) today" + (r.botTrouble > 0 ? " · \(r.botTrouble) need a look" : ""))); dots.append(r.botTrouble > 0 ? .warn : r.pnl >= 0 ? .good : .urgent) }
        if rooms.contains(.postOffice) {
            lines.append(("Post Office", letters.isEmpty ? "no letters" : "\(letters.count) letter\(letters.count == 1 ? "" : "s")")); dots.append(.info)
            for l in letters.suffix(3).reversed() { lines.append(("  ✉︎ " + l.from, l.line)); dots.append(l.read ? .info : .good) }
        }
        if rooms.contains(.board) {
            lines.append(("Notice Board", "\(r.reminders) reminder\(r.reminders == 1 ? "" : "s") · \(r.updates) update\(r.updates == 1 ? "" : "s")")); dots.append(r.reminders > 0 ? .warn : .info)
            for n in board.suffix(4).reversed() { lines.append(((n.reminder ? "  📌 " : "  ✦ ") + n.title, n.detail)); dots.append(n.reminder ? .warn : .info) }
        }
        if rooms.contains(.farm) { lines.append(("Rooftop Farm", r.farmTrades == 0 ? "no trades today" : "\(r.farmTrades) trade\(r.farmTrades == 1 ? "" : "s") · \(money(r.farmPnl))")); dots.append(r.farmTrades == 0 ? .info : r.farmPnl >= 0 ? .good : .urgent) }
        if rooms.contains(.factory) { lines.append(("Factory", "\(r.runs) run\(r.runs == 1 ? "" : "s")" + (r.runsFailed > 0 ? " · \(r.runsFailed) failed" : ""))); dots.append(r.runsFailed > 0 ? .urgent : .good) }
        return paper(lines: lines, dots: dots, header: "Today in the Back Office", scale: scale, maxWidth: 300)
    }

    static func paper(lines: [(String, String?)], dots: [OfficeEvent.Severity], header: String?, scale: CGFloat, maxWidth: CGFloat) -> CGImage? {
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold), small = NSFont.systemFont(ofSize: 10), head = NSFont.systemFont(ofSize: 10, weight: .bold)
        var w: CGFloat = 120
        for (a, b) in lines {
            w = max(w, (a as NSString).size(withAttributes: [.font: font]).width + 30)
            if let b { w = max(w, (b as NSString).size(withAttributes: [.font: small]).width + 30) }
        }
        w = min(maxWidth, w)
        let rowH: [CGFloat] = lines.map { $0.1 == nil ? 16 : 29 }
        let h = rowH.reduce(10, +) + (header == nil ? 0 : 16)
        guard let ctx = CGContext(data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let r = CGRect(x: 1, y: 1, width: w - 2, height: h - 2)
        ctx.setFillColor(NSColor(red: 0.96, green: 0.93, blue: 0.86, alpha: 0.96).cgColor)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil)); ctx.fillPath()
        ctx.setStrokeColor(NSColor(red: 0.79, green: 0.63, blue: 0.35, alpha: 1).cgColor); ctx.setLineWidth(1.2)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil)); ctx.strokePath()
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let ink = NSColor(red: 0.29, green: 0.20, blue: 0.13, alpha: 1)
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        var y = h - 6
        if let header {
            y -= 14
            NSAttributedString(string: header.uppercased(), attributes: [.font: head, .foregroundColor: ink.withAlphaComponent(0.55), .kern: 0.6]).draw(in: CGRect(x: 10, y: y, width: w - 16, height: 13))
            y -= 2
        }
        for (i, (a, b)) in lines.enumerated() {
            y -= rowH[i]
            let dot: NSColor = [.info: NSColor(red: 0.55, green: 0.62, blue: 0.75, alpha: 1), .good: NSColor(red: 0.37, green: 0.69, blue: 0.29, alpha: 1),
                                .warn: NSColor(red: 0.95, green: 0.70, blue: 0.20, alpha: 1), .urgent: NSColor(red: 0.88, green: 0.30, blue: 0.25, alpha: 1)][i < dots.count ? dots[i] : .info]!
            ctx.setFillColor(dot.cgColor); ctx.fillEllipse(in: CGRect(x: 9, y: y + rowH[i] - 13, width: 6, height: 6))
            NSAttributedString(string: a, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: p]).draw(in: CGRect(x: 20, y: y + rowH[i] - 17, width: w - 26, height: 15))
            if let b { NSAttributedString(string: b, attributes: [.font: small, .foregroundColor: ink.withAlphaComponent(0.7), .paragraphStyle: p]).draw(in: CGRect(x: 20, y: y + 2, width: w - 26, height: 14)) }
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
#endif
