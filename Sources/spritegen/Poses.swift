// Shared poses and animations. Every species is rendered through the same 20 animations,
// so behavior code can rely on them existing for all 50 Gremlets.

import Foundation

/// `sparkle` is starry-eyed, `down` is on what it's holding, `smug` is half-lidded and pleased with itself.
enum Eyes { case open, blink, sleep, happy, wide, squint, dizzy, sleepy, sparkle, heart, wink, sad, smug, down }
enum Mouth { case none, smile, cat, open, yell, yawn, grin, wobble, beam, tongue, pout, smirk, ooh }
/// `fwd` reaches out in front (toward whatever it's working on), up (+) or down (-); `chin` is a hand at the chin;
/// `clap` is both hands in front, together (0) or apart (1).
enum Arm { case down, up, out, swing(Double), flail(Double), tucked, rub, wave(Double), fwd(Double), chin, clap(Double), cheek, lap, eye, scatter(Double) }
/// `cheek` props its face up, `lap` holds what's in its lap, `eye` holds something up to its eye, `scatter` throws seeds.
/// `kick` lies on its tummy with its feet up behind it, one then the other (-1...1).
/// `seated` sits on an edge with its feet out in front, kicking (-1...1).
enum Legs { case stand, step(Double), dangle(Double), tucked, seated(Double), kick(Double) }
/// What it holds while it works, drawn at its front hand.
enum Tool { case none, can(Double), trowel(Double), shears(Bool), mallet(Double)
    /// A leaf book (0 = open, 0...1 = a page on its way over), a dewdrop magnifier, a hollow-twig telescope (tilted up 0...1),
    /// a birch-bark list (lines written so far, and the quill's dip), a pinch of seeds in the air.
    case book(Double), lens, scope(Double), list(Int, Double), seeds(Double) }
/// `quirk` is one up, one down.
enum Brows { case none, worried, determined, raised, quirk }

struct Pose {
    var sx = 1.0, sy = 1.0      // squash & stretch
    var lift = 0.0              // body raised off the ground
    var lean = 0.0              // whole-body x offset
    var tilt = 0.0              // head-top parts x offset
    var eyes: Eyes = .open
    var look = 0.0              // eye x shift
    var mouth: Mouth = .smile
    var arms: (Arm, Arm) = (.down, .down)
    var legs: Legs = .stand
    var brows: Brows = .none
    var ear = 0.0               // 1 = droop, -1 = swept back / perked
    var tail = 0.0              // -1...1 sway
    var acc = 0                 // accessory state: 0/1 normal, 2 = excited/flare, 3 = sleepy/dim
    var sweat = false
    var bubble = 0.0            // snot bubble radius
    var tear = false
    var blush = 1
    var lying = false           // flattened sleeping pose
    var wing = 0.0              // -1 down stroke ... 0 rest ... 1 raised
    var flying = false          // wings spread for flight
    var tool: Tool = .none
    var front = 0.0             // turning round: 1 = squarely facing you, the tail and other one-sided parts out of sight behind it
    var toolIsLens: Bool { if case .lens = tool { return true }; return false }
    var back = 0.0              // turning round the far way: 1 = its back to you
}

struct Anim { let name: String; let frames: [(Pose, Int)] }

func P(_ f: (inout Pose) -> Void) -> Pose { var p = Pose(); f(&p); return p }

let anims: [Anim] = {
    var a: [Anim] = []
    // Breathing: in and out in small steps, a tail sway, then a blink.
    a.append(Anim(name: "idle", frames: [
        (P { _ in }, 420),
        (P { $0.sx = 1.03; $0.sy = 0.97; $0.tail = 0.3; $0.wing = 0.1 }, 190),
        (P { $0.sx = 1.06; $0.sy = 0.94; $0.acc = 1; $0.tail = 0.6; $0.wing = 0.2 }, 340),
        (P { $0.sx = 1.03; $0.sy = 0.97; $0.tail = 0.8; $0.wing = 0.1 }, 190),
        (P { $0.tail = 1 }, 420),
        (P { $0.eyes = .blink; $0.acc = 1; $0.tail = 0.5 }, 110),
        // ...then a second breath with a glance to one side and a little smile to itself.
        (P { $0.look = 0.8; $0.tilt = 0.4 }, 380),
        (P { $0.look = 0.8; $0.tilt = 0.4; $0.sx = 1.05; $0.sy = 0.95; $0.brows = .raised; $0.acc = 1; $0.tail = 0.4 }, 420),
        (P { $0.eyes = .blink; $0.sx = 1.03; $0.sy = 0.97 }, 100),
        (P { $0.eyes = .happy; $0.blush = 2; $0.tail = 0.6; $0.wing = 0.1 }, 480),
        (P { $0.eyes = .blink }, 80),
    ]))
    a.append(Anim(name: "look", frames: [
        (P { $0.look = -1; $0.tilt = -1 }, 380),
        (P { $0.look = -1; $0.tilt = -1; $0.acc = 1; $0.mouth = .ooh; $0.brows = .raised }, 300),
        (P { $0.eyes = .blink }, 110),
        (P { $0.look = 1; $0.tilt = 1; $0.acc = 1 }, 380),
        (P { $0.look = 1; $0.tilt = 1; $0.mouth = .smirk; $0.brows = .quirk }, 300),
        (P { $0.acc = 1 }, 200),
    ]))
    // A real walk: contact, down, passing, up, then the same on the other foot.
    a.append(Anim(name: "walk", frames: (0..<8).map { k -> (Pose, Int) in
        let s = cos(Double(k) * .pi / 4)
        let beat = k % 4
        return (P {
            $0.legs = .step(s); $0.arms = (.swing(s), .swing(-s)); $0.look = 1; $0.lean = 0.5
            $0.lift = beat == 2 ? 1 : beat == 3 ? 1 : 0
            $0.ear = [0.1, 0.5, 0.2, -0.2][beat]; $0.tail = sin(Double(k) * .pi / 4); $0.acc = (k / 2) % 2
            $0.sx = [1.0, 1.05, 0.99, 0.96][beat]; $0.sy = [1.0, 0.95, 1.01, 1.04][beat]
        }, 70)
    }))
    a.append(Anim(name: "crouch", frames: [
        (P { $0.sx = 1.2; $0.sy = 0.78; $0.eyes = .squint; $0.mouth = .cat; $0.brows = .determined; $0.ear = 0.4; $0.wing = -0.5 }, 120),
    ]))
    a.append(Anim(name: "jump", frames: [
        (P { $0.sx = 0.86; $0.sy = 1.16; $0.lift = 2; $0.arms = (.up, .up); $0.legs = .dangle(0); $0.look = 1; $0.brows = .raised; $0.mouth = .open; $0.ear = -1; $0.acc = 2; $0.wing = 1 }, 110),
        (P { $0.sx = 0.92; $0.sy = 1.1; $0.lift = 2; $0.arms = (.up, .up); $0.legs = .dangle(0.5); $0.look = 1; $0.mouth = .beam; $0.ear = -1; $0.acc = 2; $0.wing = -0.5 }, 110),
    ]))
    a.append(Anim(name: "fall", frames: [
        (P { $0.sy = 1.06; $0.sx = 0.95; $0.lift = 2; $0.arms = (.flail(1), .flail(-1)); $0.legs = .dangle(1); $0.eyes = .wide; $0.mouth = .yell; $0.brows = .worried; $0.sweat = true; $0.ear = -1; $0.wing = 1; $0.acc = 2 }, 80),
        (P { $0.sy = 1.06; $0.sx = 0.95; $0.lift = 2; $0.arms = (.flail(-1), .flail(1)); $0.legs = .dangle(-1); $0.eyes = .wide; $0.mouth = .yell; $0.brows = .worried; $0.sweat = true; $0.ear = -0.6; $0.wing = -1; $0.acc = 0 }, 80),
    ]))
    a.append(Anim(name: "land", frames: [
        (P { $0.sx = 1.3; $0.sy = 0.7; $0.eyes = .squint; $0.mouth = .open; $0.ear = 1; $0.arms = (.out, .out); $0.wing = -1 }, 80),
        (P { $0.sx = 0.92; $0.sy = 1.08; $0.lift = 1; $0.ear = -0.5; $0.wing = 0.5 }, 110),
    ]))
    a.append(Anim(name: "dizzy", frames: (0..<4).map { k -> (Pose, Int) in
        let s = [-1.0, 0, 1, 0][k]
        return (P { $0.eyes = .dizzy; $0.mouth = .wobble; $0.lean = s; $0.tilt = s; $0.arms = k % 2 == 0 ? (.out, .down) : (.down, .out); $0.ear = 1; $0.acc = 3; $0.wing = -0.6 }, 150)
    }))
    a.append(Anim(name: "yawn", frames: [
        (P { $0.eyes = .sleepy }, 160),
        (P { $0.sy = 1.06; $0.arms = (.up, .up); $0.eyes = .squint; $0.mouth = .open; $0.wing = 0.5 }, 180),
        (P { $0.sy = 1.13; $0.sx = 0.9; $0.arms = (.up, .up); $0.eyes = .squint; $0.mouth = .yawn; $0.tear = true; $0.ear = -1; $0.wing = 1 }, 220),
        (P { $0.sy = 1.15; $0.sx = 0.89; $0.arms = (.up, .up); $0.eyes = .squint; $0.mouth = .yawn; $0.tear = true; $0.ear = -1; $0.wing = 1 }, 620),
        (P { $0.sy = 0.94; $0.sx = 1.06; $0.eyes = .sleepy; $0.mouth = .cat; $0.ear = 0.6; $0.acc = 3; $0.wing = -0.6 }, 280),
        (P { $0.sy = 0.92; $0.sx = 1.08; $0.eyes = .blink; $0.ear = 0.8; $0.acc = 3; $0.wing = -1 }, 320),
    ]))
    a.append(Anim(name: "sleep", frames: [0.0, 1.0, 2.0, 1.0].enumerated().map { k, b -> (Pose, Int) in
        (P { $0.lying = true; $0.eyes = .sleep; $0.mouth = .none; $0.bubble = b + 1; $0.arms = (.tucked, .tucked); $0.legs = .tucked
            $0.ear = 1; $0.acc = 3; $0.sy = k == 2 ? 0.96 : 1.0; $0.wing = -1 }, 650)
    }))
    a.append(Anim(name: "wake", frames: [
        (P { $0.lift = 3; $0.sy = 1.15; $0.sx = 0.9; $0.eyes = .wide; $0.mouth = .ooh; $0.brows = .raised; $0.sweat = true; $0.arms = (.out, .out); $0.ear = -1; $0.acc = 2; $0.wing = 1 }, 170),
        (P { $0.lift = 1; $0.sy = 1.04; $0.eyes = .wide; $0.mouth = .smile; $0.ear = -0.5 }, 260),
        (P { $0.arms = (.rub, .rub); $0.eyes = .sleepy; $0.mouth = .wobble }, 380),
        (P { $0.eyes = .blink }, 140),
    ]))
    a.append(Anim(name: "react", frames: [
        (P { $0.sx = 1.2; $0.sy = 0.8; $0.eyes = .happy; $0.mouth = .cat; $0.blush = 2; $0.ear = 0.5; $0.wing = -0.6 }, 80),
        (P { $0.sx = 0.86; $0.sy = 1.16; $0.lift = 3; $0.arms = (.up, .up); $0.eyes = .sparkle; $0.mouth = .beam; $0.blush = 2; $0.ear = -1; $0.acc = 2; $0.wing = 1 }, 100),
        (P { $0.sy = 1.08; $0.lift = 4; $0.arms = (.wave(1), .up); $0.eyes = .sparkle; $0.mouth = .beam; $0.blush = 2; $0.ear = -1; $0.acc = 2; $0.wing = 0 }, 130),
        (P { $0.lift = 2; $0.arms = (.wave(-1), .up); $0.eyes = .happy; $0.mouth = .beam; $0.blush = 2; $0.acc = 2; $0.wing = 1 }, 110),
        (P { $0.sx = 1.14; $0.sy = 0.88; $0.arms = (.out, .out); $0.eyes = .happy; $0.mouth = .cat; $0.blush = 2; $0.wing = -0.5 }, 90),
        (P { $0.eyes = .happy; $0.mouth = .smile; $0.blush = 2; $0.acc = 1 }, 280),
    ]))
    a.append(Anim(name: "pet", frames: (0..<4).map { k -> (Pose, Int) in
        let s = [-1.0, 0, 1, 0][k]
        return (P { $0.eyes = k == 2 ? .heart : .happy; $0.mouth = k == 2 ? .tongue : .cat; $0.blush = 2; $0.tilt = s; $0.lean = s * 0.5; $0.ear = 0.5; $0.tail = s
            $0.sx = k % 2 == 0 ? 1.05 : 1.0; $0.sy = k % 2 == 0 ? 0.95 : 1.0; $0.acc = k % 2; $0.wing = k % 2 == 0 ? 0.4 : 0 }, 220)
    }))
    a.append(Anim(name: "drag", frames: (0..<4).map { k -> (Pose, Int) in
        let s = [1.0, 0, -1, 0][k]
        return (P { $0.lift = 3; $0.sy = 1.12; $0.sx = 0.9; $0.arms = (.up, .up); $0.legs = .dangle(s); $0.eyes = .wide; $0.mouth = k < 2 ? .open : .wobble
            $0.brows = .worried; $0.sweat = k < 2; $0.ear = -0.5; $0.tail = s; $0.lean = s * 0.5; $0.wing = k % 2 == 0 ? 1 : -0.5 }, 110)
    }))
    a.append(Anim(name: "alert", frames: [
        (P { $0.lift = 3; $0.sy = 1.14; $0.sx = 0.9; $0.eyes = .wide; $0.mouth = .ooh; $0.brows = .raised; $0.ear = -1; $0.arms = (.out, .out); $0.acc = 2; $0.wing = 1 }, 150),
        (P { $0.sx = 1.08; $0.sy = 0.92; $0.look = 1; $0.brows = .determined; $0.mouth = .cat }, 260),
    ]))
    // New in v3: flight, signature move, dance, greeting wave, playful run.
    a.append(Anim(name: "fly", frames: [1.0, 0.2, -1.0, 0.2].enumerated().map { k, w -> (Pose, Int) in
        (P { $0.flying = true; $0.wing = w; $0.lift = 3 + (k == 0 ? 1 : 0); $0.legs = .dangle(0.3); $0.arms = (.out, .out); $0.look = 1
            $0.mouth = k < 2 ? .cat : .smile; $0.tail = w * 0.5; $0.ear = -0.5; $0.acc = k % 2 }, 70)
    }))
    a.append(Anim(name: "special", frames: [
        (P { $0.sx = 1.15; $0.sy = 0.85; $0.eyes = .squint; $0.brows = .determined; $0.mouth = .cat; $0.arms = (.down, .down); $0.ear = 0.5; $0.wing = -0.6 }, 160),
        (P { $0.sx = 1.2; $0.sy = 0.8; $0.eyes = .squint; $0.brows = .determined; $0.mouth = .none; $0.ear = 0.7; $0.tail = -1; $0.wing = -1 }, 140),
        (P { $0.sx = 0.9; $0.sy = 1.12; $0.lift = 1; $0.look = 1; $0.eyes = .sparkle; $0.mouth = .yell; $0.arms = (.out, .out); $0.ear = -1; $0.acc = 2; $0.tail = 1; $0.wing = 1; $0.flying = true }, 200),
        (P { $0.sx = 0.92; $0.sy = 1.1; $0.lift = 1; $0.look = 1; $0.eyes = .squint; $0.mouth = .yell; $0.arms = (.out, .out); $0.ear = -1; $0.acc = 2; $0.tail = 0.5; $0.wing = 0.6; $0.flying = true }, 260),
        (P { $0.sx = 1.05; $0.sy = 0.95; $0.eyes = .sparkle; $0.mouth = .beam; $0.blush = 2; $0.acc = 1; $0.wing = 0 }, 220),
        (P { $0.eyes = .smug; $0.mouth = .smirk; $0.blush = 2 }, 240),
    ]))
    a.append(Anim(name: "dance", frames: (0..<6).map { k -> (Pose, Int) in
        let s = sin(Double(k) * .pi / 3)
        return (P { $0.lean = s * 1.5; $0.tilt = s * 1.5; $0.eyes = k == 3 ? .wink : .happy; $0.mouth = k % 3 == 0 ? .beam : .cat; $0.blush = 2
            $0.arms = k % 2 == 0 ? (.wave(1), .out) : (.out, .wave(-1)); $0.lift = k % 3 == 1 ? 2 : 0; $0.legs = .step(s)
            $0.sx = k % 3 == 2 ? 1.08 : 0.97; $0.sy = k % 3 == 2 ? 0.92 : 1.03; $0.tail = s; $0.ear = -0.3; $0.acc = k % 2 == 0 ? 2 : 1; $0.wing = s }, 140)
    }))
    a.append(Anim(name: "wave", frames: (0..<4).map { k -> (Pose, Int) in
        (P { $0.arms = (.down, .wave(k % 2 == 0 ? 1 : -1)); $0.eyes = k == 2 ? .wink : k == 3 ? .open : .happy; $0.mouth = k < 2 ? .beam : k == 2 ? .tongue : .open; $0.blush = 2; $0.look = 1
            $0.tilt = 0.5; $0.ear = -0.4; $0.acc = 1; $0.wing = k % 2 == 0 ? 0.5 : 0 }, 160)
    }))
    a.append(Anim(name: "run", frames: (0..<6).map { k -> (Pose, Int) in
        let s = sin(Double(k) * .pi / 3)
        return (P { $0.legs = .step(s * 1.4); $0.arms = (.flail(s), .flail(-s)); $0.look = 1; $0.lean = 1.2; $0.lift = abs(s) < 0.5 ? 2 : 0
            $0.eyes = k < 3 ? .happy : .open; $0.mouth = .beam; $0.blush = 2; $0.ear = -1; $0.tail = s; $0.acc = 2; $0.wing = s
            $0.sx = abs(s) < 0.5 ? 0.94 : 1.06; $0.sy = abs(s) < 0.5 ? 1.06 : 0.94 }, 70)
    }))
    // New Dec 24: doing things. Each job has its own pose and tool, so you can tell what one's up to at a glance.
    a.append(Anim(name: "hang", frames: [-1.0, -0.4, 0.6, 1.0, 0.4, -0.6].enumerated().map { k, s -> (Pose, Int) in
        (P { $0.lift = 3; $0.sy = 1.06; $0.sx = 0.95; $0.arms = (.up, .up); $0.legs = .dangle(s); $0.lean = s * 0.5; $0.tail = -s
            $0.eyes = k == 4 ? .blink : k == 2 || k == 3 ? .happy : .open; $0.mouth = k == 2 || k == 3 ? .beam : .smile; $0.ear = -0.3; $0.acc = k % 2; $0.wing = 0.3 * s }, 190)
    }))
    a.append(Anim(name: "sit", frames: [
        (P { $0.legs = .seated(-1); $0.sy = 0.96; $0.sx = 1.03; $0.tail = -0.5 }, 330),
        (P { $0.legs = .seated(0); $0.sy = 0.97; $0.sx = 1.02 }, 200),
        (P { $0.legs = .seated(1); $0.sy = 0.96; $0.sx = 1.03; $0.tail = 0.5; $0.acc = 1; $0.tilt = 0.5; $0.eyes = .happy; $0.blush = 2 }, 330),
        (P { $0.legs = .seated(0); $0.sy = 0.97; $0.sx = 1.02 }, 200),
        (P { $0.legs = .seated(-1); $0.sy = 0.96; $0.sx = 1.03; $0.tail = -0.5; $0.look = 1; $0.brows = .raised }, 330),
        (P { $0.legs = .seated(0); $0.sy = 0.97; $0.sx = 1.02; $0.look = 1; $0.eyes = .blink }, 130),
        (P { $0.legs = .seated(1); $0.sy = 0.96; $0.sx = 1.03; $0.tail = 0.5; $0.acc = 1; $0.look = 1 }, 330),
        (P { $0.legs = .seated(0); $0.sy = 0.97; $0.sx = 1.02 }, 200),
    ]))
    a.append(Anim(name: "think", frames: [
        (P { $0.arms = (.down, .chin); $0.tilt = 0.6; $0.look = 1; $0.mouth = .pout; $0.brows = .quirk }, 620),
        (P { $0.arms = (.down, .chin); $0.tilt = 1; $0.look = 1; $0.mouth = .pout; $0.brows = .quirk; $0.acc = 1; $0.sy = 0.97; $0.sx = 1.03 }, 520),
        (P { $0.arms = (.down, .chin); $0.tilt = 1; $0.look = 1; $0.mouth = .pout; $0.eyes = .blink; $0.sy = 0.97; $0.sx = 1.03 }, 120),
        (P { $0.arms = (.down, .chin); $0.tilt = -0.4; $0.look = -1; $0.mouth = .smirk; $0.brows = .raised; $0.acc = 1 }, 620),
    ]))
    a.append(Anim(name: "water", frames: [
        (P { $0.arms = (.down, .fwd(0.6)); $0.tool = .can(0); $0.look = 1; $0.eyes = .down; $0.mouth = .cat }, 200),
        (P { $0.arms = (.down, .fwd(1)); $0.tool = .can(0.5); $0.look = 1; $0.lean = 0.5; $0.sy = 1.03; $0.sx = 0.98 }, 150),
        (P { $0.arms = (.down, .fwd(1)); $0.tool = .can(1); $0.look = 1; $0.lean = 1; $0.tilt = 0.8; $0.eyes = .down; $0.acc = 1; $0.tail = 0.5 }, 300),
        (P { $0.arms = (.down, .fwd(0.8)); $0.tool = .can(1); $0.look = 1; $0.lean = 1; $0.tilt = 1; $0.eyes = .happy; $0.tail = 1; $0.sy = 0.97; $0.sx = 1.03 }, 320),
        (P { $0.arms = (.down, .fwd(1)); $0.tool = .can(1); $0.look = 1; $0.lean = 1; $0.tilt = 0.8; $0.eyes = .happy; $0.acc = 1; $0.tail = 0.5 }, 300),
        (P { $0.arms = (.down, .fwd(0.6)); $0.tool = .can(0.5); $0.look = 1; $0.lean = 0.5 }, 150),
    ]))
    a.append(Anim(name: "dig", frames: [
        (P { $0.arms = (.down, .fwd(1)); $0.tool = .trowel(1); $0.look = 1; $0.sy = 1.05; $0.sx = 0.96; $0.brows = .determined; $0.mouth = .cat; $0.ear = -0.4 }, 170),
        (P { $0.arms = (.down, .fwd(-0.4)); $0.tool = .trowel(0); $0.look = 1; $0.lean = 1; $0.tilt = 1.2; $0.sy = 0.86; $0.sx = 1.12; $0.eyes = .squint; $0.mouth = .cat; $0.ear = 0.5 }, 90),
        (P { $0.arms = (.fwd(-0.8), .fwd(-1)); $0.tool = .trowel(-0.6); $0.look = 1; $0.lean = 1; $0.tilt = 1.2; $0.sy = 0.84; $0.sx = 1.14; $0.eyes = .down; $0.mouth = .tongue; $0.ear = 0.4 }, 200),
        (P { $0.arms = (.fwd(-0.6), .fwd(0)); $0.tool = .trowel(0.4); $0.look = 1; $0.lean = 0.5; $0.tilt = 0.6; $0.sy = 0.94; $0.sx = 1.05; $0.eyes = .down; $0.mouth = .tongue; $0.acc = 1 }, 150),
        (P { $0.arms = (.down, .fwd(0.5)); $0.tool = .trowel(0.8); $0.look = 1; $0.mouth = .smile }, 170),
    ]))
    a.append(Anim(name: "snip", frames: [
        (P { $0.arms = (.down, .fwd(0.4)); $0.tool = .shears(true); $0.look = 1; $0.eyes = .down; $0.mouth = .tongue; $0.sy = 1.02 }, 190),
        (P { $0.arms = (.down, .fwd(0.4)); $0.tool = .shears(false); $0.look = 1; $0.eyes = .squint; $0.mouth = .tongue; $0.lean = 0.5; $0.sy = 0.96; $0.sx = 1.04 }, 110),
        (P { $0.arms = (.down, .fwd(0.2)); $0.tool = .shears(true); $0.look = 1; $0.eyes = .down; $0.mouth = .smile; $0.lean = 0.5; $0.tilt = 0.6 }, 170),
        (P { $0.arms = (.down, .fwd(0.2)); $0.tool = .shears(false); $0.look = 1; $0.mouth = .smile; $0.lean = 1; $0.tilt = 0.6; $0.sy = 0.96; $0.sx = 1.04; $0.acc = 1 }, 110),
        (P { $0.arms = (.down, .fwd(0.3)); $0.tool = .shears(true); $0.look = 1; $0.eyes = .smug; $0.mouth = .smirk }, 120),
    ]))
    a.append(Anim(name: "tap", frames: [
        (P { $0.arms = (.down, .fwd(1)); $0.tool = .mallet(1); $0.look = 1; $0.sy = 1.05; $0.sx = 0.97; $0.brows = .determined; $0.mouth = .cat; $0.ear = -0.4 }, 180),
        (P { $0.arms = (.down, .fwd(0.2)); $0.tool = .mallet(0); $0.look = 1; $0.lean = 1; $0.tilt = 0.8; $0.sy = 0.92; $0.sx = 1.07; $0.eyes = .squint; $0.mouth = .cat; $0.ear = 0.4 }, 80),
        (P { $0.arms = (.down, .fwd(0.4)); $0.tool = .mallet(0.4); $0.look = 1; $0.lean = 0.5; $0.eyes = .down; $0.mouth = .tongue; $0.acc = 1 }, 160),
    ]))
    a.append(Anim(name: "clap", frames: (0..<4).map { k -> (Pose, Int) in
        let open = k % 2 == 0 ? 1.0 : 0.0
        return (P { $0.arms = (.clap(open), .clap(open)); $0.eyes = k == 2 ? .sparkle : .happy; $0.mouth = k < 2 ? .beam : .cat; $0.blush = 2; $0.lift = k == 1 ? 1 : 0
            $0.tail = k < 2 ? 1 : -1; $0.ear = -0.3; $0.acc = k % 2; $0.sy = k % 2 == 0 ? 1.03 : 0.97; $0.sx = k % 2 == 0 ? 0.98 : 1.03 }, 130)
    }))
    a.append(Anim(name: "cheer", frames: [
        (P { $0.sx = 1.14; $0.sy = 0.86; $0.arms = (.down, .down); $0.eyes = .happy; $0.mouth = .cat; $0.blush = 2; $0.ear = 0.5; $0.wing = -0.6 }, 100),
        (P { $0.sx = 0.9; $0.sy = 1.12; $0.lift = 3; $0.arms = (.up, .up); $0.legs = .dangle(0.4); $0.eyes = .sparkle; $0.mouth = .beam; $0.blush = 2; $0.ear = -1; $0.acc = 2; $0.wing = 1 }, 100),
        (P { $0.sy = 1.05; $0.lift = 5; $0.arms = (.wave(-1), .wave(1)); $0.legs = .dangle(-0.4); $0.eyes = .happy; $0.mouth = .beam; $0.blush = 2; $0.ear = -1; $0.acc = 2; $0.wing = 0.3 }, 140),
        (P { $0.sy = 1.05; $0.lift = 3; $0.arms = (.wave(1), .wave(-1)); $0.legs = .dangle(0.4); $0.eyes = .happy; $0.mouth = .beam; $0.blush = 2; $0.ear = -0.6; $0.acc = 2; $0.wing = 1 }, 100),
        (P { $0.sx = 1.1; $0.sy = 0.9; $0.arms = (.out, .out); $0.eyes = .happy; $0.mouth = .grin; $0.blush = 2; $0.ear = 0.4; $0.acc = 1 }, 90),
        (P { $0.arms = (.up, .up); $0.eyes = .wink; $0.mouth = .beam; $0.blush = 2; $0.acc = 1 }, 170),
    ]))
    a.append(Anim(name: "carry", frames: (0..<8).map { k -> (Pose, Int) in
        let s = cos(Double(k) * .pi / 4), beat = k % 4
        return (P { $0.legs = .step(s * 0.9); $0.arms = (.up, .up); $0.look = 1; $0.lean = 0.3; $0.lift = beat >= 2 ? 1 : 0; $0.mouth = k < 4 ? .cat : .tongue
            $0.ear = [0.2, 0.6, 0.3, 0][beat]; $0.tail = sin(Double(k) * .pi / 4); $0.acc = (k / 2) % 2
            $0.sx = [1.02, 1.07, 1.02, 0.99][beat]; $0.sy = [0.98, 0.93, 0.98, 1.01][beat] }, 80)
    }))
    // Acting out what the AI beside it is doing (Dec 24, evening): the props are in its hands, not beside it.
    // Reading: sat with a leaf book in its lap, eyes going along the lines, a page turning over, something funny.
    a.append(Anim(name: "read", frames: {
        func sit(_ look: Double, _ page: Double = 0, _ f: @escaping (inout Pose) -> Void = { _ in }) -> Pose {
            P { $0.legs = .seated(0); $0.sy = 0.97; $0.sx = 1.02; $0.arms = (.lap, .lap); $0.tool = .book(page); $0.look = look; $0.tilt = look * 0.4; $0.eyes = .down; $0.mouth = .none; f(&$0) }
        }
        return [(sit(-1), 260), (sit(-0.3) { $0.tail = 0.4 }, 200), (sit(0.4) { $0.tail = 0.8 }, 200), (sit(1) { $0.acc = 1; $0.brows = .raised; $0.mouth = .ooh }, 260),
                (sit(-0.6) { $0.eyes = .blink }, 90), (sit(-1) { $0.legs = .seated(0.6) }, 230), (sit(0.2) { $0.legs = .seated(0.6) }, 200), (sit(1), 240),
                (sit(1, 0.3) { $0.sy = 0.99 }, 80), (sit(0, 0.6), 80), (sit(-1, 0.9), 80),
                (sit(-0.6) { $0.eyes = .happy; $0.mouth = .beam; $0.blush = 2; $0.sy = 0.93; $0.sx = 1.06 }, 210),
                (sit(-0.6) { $0.eyes = .happy; $0.mouth = .cat; $0.blush = 2; $0.sy = 1; $0.lift = 0.5 }, 210)]
    }()))
    // Searching: a dewdrop magnifier to one eye, creeping along bent low; then "aha!".
    a.append(Anim(name: "search", frames: [
        (P { $0.tool = .lens; $0.arms = (.down, .eye); $0.look = 0.6; $0.lean = 0; $0.sy = 0.96; $0.sx = 1.03; $0.mouth = .none }, 260),
        (P { $0.tool = .lens; $0.arms = (.swing(-1), .eye); $0.look = 1; $0.lean = 1; $0.tilt = 1; $0.sy = 0.88; $0.sx = 1.09; $0.mouth = .cat; $0.legs = .step(0.6); $0.tail = 0.6 }, 300),
        (P { $0.tool = .lens; $0.arms = (.swing(-1), .eye); $0.look = 1; $0.lean = 1.5; $0.tilt = 1.5; $0.sy = 0.85; $0.sx = 1.12; $0.brows = .quirk; $0.mouth = .pout; $0.legs = .step(0.6); $0.tail = 1; $0.acc = 1 }, 340),
        (P { $0.tool = .lens; $0.arms = (.down, .eye); $0.look = 0; $0.lean = 0.3; $0.sy = 0.95; $0.sx = 1.03; $0.mouth = .none; $0.eyes = .blink }, 100),
        (P { $0.tool = .lens; $0.arms = (.swing(1), .eye); $0.look = -0.6; $0.lean = -0.6; $0.tilt = -1; $0.sy = 0.92; $0.sx = 1.05; $0.mouth = .none; $0.legs = .step(-0.6); $0.tail = -0.6 }, 320),
        (P { $0.tool = .lens; $0.arms = (.up, .eye); $0.look = 0.4; $0.sy = 1.09; $0.sx = 0.94; $0.lift = 1; $0.eyes = .sparkle; $0.mouth = .beam; $0.ear = -0.8; $0.acc = 2; $0.wing = 0.6 }, 240),
    ]))
    // Out on the web: a hollow-twig telescope, sweeping up across the sky and back.
    a.append(Anim(name: "scope", frames: [
        (P { $0.tool = .scope(0); $0.arms = (.down, .eye); $0.look = 1; $0.mouth = .none; $0.sy = 0.98 }, 300),
        (P { $0.tool = .scope(0); $0.arms = (.down, .eye); $0.look = 1; $0.lean = 0.5; $0.mouth = .cat; $0.tail = 0.5; $0.acc = 1 }, 280),
        (P { $0.tool = .scope(1); $0.arms = (.down, .eye); $0.look = 1; $0.sy = 1.04; $0.sx = 0.97; $0.tilt = -0.6; $0.mouth = .cat; $0.tail = 1; $0.ear = -0.3 }, 340),
        (P { $0.tool = .scope(1); $0.arms = (.down, .eye); $0.look = 1; $0.sy = 1.08; $0.sx = 0.95; $0.lift = 1; $0.tilt = -0.8; $0.eyes = .sparkle; $0.brows = .raised; $0.mouth = .ooh; $0.tail = 0.4; $0.ear = -0.8; $0.acc = 2 }, 360),
        (P { $0.tool = .scope(1); $0.arms = (.down, .eye); $0.look = 1; $0.sy = 1.02; $0.mouth = .smile; $0.tail = -0.4; $0.acc = 1 }, 240),
    ]))
    // Making a plan: sat with a strip of birch bark, writing line after line, then a satisfied look at it.
    a.append(Anim(name: "note", frames: (0..<8).map { k -> (Pose, Int) in
        (P { $0.legs = .seated(0); $0.sy = k % 2 == 0 ? 0.97 : 0.95; $0.sx = 1.03; $0.arms = (.lap, .lap); $0.tool = .list(min(3, k / 2), k > 6 ? 1 : k % 2 == 0 ? 0 : 0.5)
            $0.look = k == 7 ? 0 : k % 2 == 0 ? -0.6 : 0.6; $0.mouth = k == 7 ? .smirk : k % 4 < 2 ? .tongue : .cat; $0.eyes = k == 7 ? .smug : .down; $0.blush = k == 7 ? 2 : 1
            $0.tail = sin(Double(k) * .pi / 4); $0.acc = k % 2 }, k == 7 ? 620 : 170)
    }))
    // Nothing to do while the AI thinks: on its tummy, chin in its hands, feet swinging behind it.
    a.append(Anim(name: "lounge", frames: [-1.0, -0.3, 0.5, 1.0, 0.5, -0.3].enumerated().map { k, s -> (Pose, Int) in
        (P { $0.sx = 1.14; $0.sy = 0.8 + (k % 3 == 1 ? 0.02 : 0); $0.legs = .kick(s); $0.arms = (.cheek, .cheek); $0.look = k < 3 ? 0.8 : -0.4; $0.tilt = s * 0.6
            $0.mouth = k < 3 ? .smile : .cat; $0.eyes = k == 4 ? .blink : k == 2 || k == 3 ? .smug : .open; $0.tail = s; $0.ear = 0.2; $0.acc = k % 2 }, k == 4 ? 130 : 250)
    }))
    // Limbering up before it starts: arms up on tiptoe, over to one side, the other, and a shake.
    a.append(Anim(name: "stretch", frames: [
        (P { $0.sx = 1.12; $0.sy = 0.86; $0.arms = (.down, .down); $0.eyes = .squint; $0.mouth = .cat; $0.ear = 0.4 }, 130),
        (P { $0.sx = 0.9; $0.sy = 1.14; $0.arms = (.up, .up); $0.eyes = .squint; $0.mouth = .open; $0.ear = -1; $0.lift = 1; $0.wing = 1 }, 260),
        (P { $0.sx = 0.94; $0.sy = 1.08; $0.lean = -1; $0.tilt = -1.6; $0.arms = (.out, .up); $0.eyes = .happy; $0.mouth = .cat; $0.tail = -1 }, 230),
        (P { $0.sx = 0.94; $0.sy = 1.08; $0.lean = 1; $0.tilt = 1.6; $0.arms = (.up, .out); $0.eyes = .happy; $0.mouth = .cat; $0.tail = 1 }, 230),
        (P { $0.sx = 1.06; $0.sy = 0.95; $0.arms = (.clap(0.3), .clap(0.3)); $0.brows = .determined; $0.mouth = .smirk; $0.look = 1; $0.acc = 2 }, 260),
    ]))
    // Taking a bow: a hand out, deep down, and up again beaming.
    a.append(Anim(name: "bow", frames: [
        (P { $0.arms = (.out, .out); $0.eyes = .happy; $0.mouth = .beam; $0.blush = 2; $0.sy = 1.06; $0.sx = 0.96; $0.ear = -0.5; $0.acc = 2 }, 220),
        (P { $0.arms = (.out, .clap(0.2)); $0.eyes = .happy; $0.mouth = .cat; $0.blush = 2; $0.sy = 0.9; $0.sx = 1.06; $0.lean = 0.8; $0.tilt = 1.5; $0.ear = 0.4 }, 110),
        (P { $0.arms = (.out, .clap(0)); $0.eyes = .sleep; $0.mouth = .cat; $0.blush = 2; $0.sy = 0.72; $0.sx = 1.2; $0.lean = 1.4; $0.tilt = 2.4; $0.ear = 0.9; $0.tail = 1 }, 460),
        (P { $0.arms = (.out, .clap(0.2)); $0.eyes = .happy; $0.mouth = .cat; $0.blush = 2; $0.sy = 0.92; $0.sx = 1.05; $0.lean = 0.6; $0.tilt = 1; $0.tail = 0.4 }, 110),
        (P { $0.arms = (.up, .wave(1)); $0.eyes = .wink; $0.mouth = .beam; $0.blush = 2; $0.sy = 1.08; $0.sx = 0.95; $0.lift = 1; $0.ear = -0.8; $0.acc = 2 }, 200),
        (P { $0.arms = (.up, .wave(-1)); $0.eyes = .happy; $0.mouth = .grin; $0.blush = 2; $0.ear = -0.5; $0.acc = 1 }, 200),
    ]))
    // Sowing on the move: a hand into the seeds and a wide throw, once every four steps.
    a.append(Anim(name: "sow", frames: (0..<8).map { k -> (Pose, Int) in
        let s = cos(Double(k) * .pi / 4), beat = k % 4
        return (P { $0.legs = .step(s); $0.look = 1; $0.lean = 0.5; $0.lift = beat >= 2 ? 1 : 0; $0.mouth = k > 3 ? .beam : .cat; $0.eyes = k == 5 || k == 6 ? .happy : .open
            $0.arms = (.tucked, .scatter([0, -0.3, -0.6, 0.2, 1, 0.8, 0.5, 0.2][k])); $0.tool = k >= 4 && k <= 6 ? .seeds(Double(k - 4) / 2) : .none
            $0.ear = [0.1, 0.5, 0.2, -0.2][beat]; $0.tail = sin(Double(k) * .pi / 4); $0.acc = (k / 2) % 2
            $0.sx = [1.0, 1.05, 0.99, 0.96][beat]; $0.sy = [1.0, 0.95, 1.01, 1.04][beat] }, 80)
    }))
    // Something went wrong: hands to its head, a shake of it... then it squares up to have another go.
    a.append(Anim(name: "oops", frames: [
        (P { $0.lift = 2; $0.sy = 1.12; $0.sx = 0.92; $0.arms = (.up, .up); $0.eyes = .wide; $0.mouth = .open; $0.brows = .worried; $0.sweat = true; $0.ear = -1; $0.acc = 2; $0.wing = 1 }, 200),
        (P { $0.sy = 0.88; $0.sx = 1.1; $0.arms = (.cheek, .cheek); $0.eyes = .squint; $0.mouth = .wobble; $0.brows = .worried; $0.lean = -0.8; $0.tilt = -1.2; $0.sweat = true; $0.ear = 1 }, 170),
        (P { $0.sy = 0.88; $0.sx = 1.1; $0.arms = (.cheek, .cheek); $0.eyes = .squint; $0.mouth = .wobble; $0.brows = .worried; $0.lean = 0.8; $0.tilt = 1.2; $0.sweat = true; $0.ear = 1 }, 170),
        (P { $0.sy = 0.9; $0.sx = 1.08; $0.arms = (.cheek, .cheek); $0.eyes = .squint; $0.mouth = .wobble; $0.brows = .worried; $0.lean = -0.6; $0.tilt = -0.8; $0.ear = 0.8 }, 170),
        (P { $0.sy = 0.94; $0.sx = 1.05; $0.arms = (.down, .chin); $0.look = 1; $0.eyes = .sad; $0.mouth = .pout; $0.brows = .worried; $0.ear = 0.5 }, 420),
        (P { $0.sy = 1.05; $0.sx = 0.97; $0.arms = (.clap(0.2), .clap(0.2)); $0.look = 1; $0.brows = .determined; $0.mouth = .grin; $0.ear = -0.5; $0.acc = 2 }, 380),
    ]))
    // Talking: the mouth going, a nod on the beat, a hand making the point.
    a.append(Anim(name: "talk", frames: [
        (P { $0.mouth = .open; $0.brows = .raised; $0.look = 0.4; $0.sy = 1.03; $0.sx = 0.98 }, 110),
        (P { $0.mouth = .smile; $0.look = 0.4 }, 90),
        (P { $0.mouth = .open; $0.look = 0.4; $0.tilt = 0.6; $0.arms = (.down, .out); $0.tail = 0.5 }, 120),
        (P { $0.mouth = .cat; $0.look = 0.4; $0.tilt = 0.6; $0.arms = (.down, .out); $0.sy = 0.97; $0.sx = 1.02; $0.tail = 0.8 }, 100),
        (P { $0.mouth = .beam; $0.eyes = .happy; $0.look = 0.2; $0.arms = (.down, .out); $0.acc = 1; $0.tail = 1 }, 130),
        (P { $0.mouth = .smile; $0.eyes = .blink; $0.tail = 0.5 }, 90),
    ]))
    // Turning round, facing right to facing left: a little dip, a hop facing you, then the face leads the way round the
    // other side. The last two are shown mirrored. (See Turning in the app.)
    func turn(_ name: String, _ f: @escaping (inout Pose) -> Void) -> Anim {
        Anim(name: name, frames: [
            (P { f(&$0); $0.look = 0.5; $0.front = 0.45; $0.sx *= 1.05; $0.sy *= 0.95; $0.ear = 0.4 }, 60),
            (P { f(&$0); $0.look = 0; $0.front = 1; $0.lift += 1; $0.sx *= 0.98; $0.sy *= 1.04; $0.ear = -0.5; $0.wing = 0.5 }, 70),
            (P { f(&$0); $0.look = 2.9; $0.front = 0.55; $0.sx *= 1.02; $0.sy *= 0.98; $0.tilt = 0.8; $0.tail = -0.8 }, 60),
            (P { f(&$0); $0.look = 1.8; $0.front = 0.15; $0.tilt = 0.4; $0.tail = -0.4; $0.acc = 1 }, 70),
        ])
    }
    a.append(turn("turn") { _ in })
    a.append(turn("turnhang") { $0.lift = 3; $0.arms = (.up, .up); $0.legs = .dangle(0.4); $0.mouth = .cat })
    a.append(turn("turnfly") { $0.flying = true; $0.lift = 3; $0.arms = (.out, .out); $0.legs = .dangle(0.3) })
    a.append(turn("turnsit") { $0.legs = .seated(0); $0.sy = 0.97; $0.sx = 1.02 })
    a.append(turn("turncarry") { $0.arms = (.up, .up); $0.mouth = .cat })
    // A twirl: round the far way, so you see its back.
    a.append(Anim(name: "twirl", frames: [
        (P { $0.look = 3.8; $0.sx = 0.97; $0.sy = 1.03; $0.lift = 1; $0.arms = (.out, .down); $0.tail = -1; $0.eyes = .happy }, 60),
        (P { $0.back = 0.5; $0.look = 6; $0.lift = 2; $0.arms = (.out, .out); $0.ear = -0.6; $0.acc = 2; $0.wing = 0.6; $0.tail = -1 }, 60),
        (P { $0.back = 1; $0.lift = 2; $0.arms = (.out, .out); $0.ear = -0.6; $0.acc = 2; $0.wing = 0.8 }, 80),
    ]))
    return a
}()
