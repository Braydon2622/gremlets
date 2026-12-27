import AppKit
import GremletsCore

/// Draws the grove and the special events: grove plants (growing, swaying, glowing), the Stormwyrm (body, health
/// bar, lightning), meteor streaks, star shards, thrown berries, the seed in games of catch, petals and banners.
/// All of it lives in the same click-through overlay as the Gremlets.
final class SpectacleRenderer {
    unowned let overlay: OverlayController
    let world: World

    private struct PlantLayer { let layer: CALayer; var glow: CALayer?; var key: String; var si: Int; var size: CGSize }
    private var plants: [Int: PlantLayer] = [:]
    private var brackets: [Int: (layer: CALayer, key: String)] = [:]
    private var podLayers: [String: (branch: CALayer, pod: CALayer, rope: CAShapeLayer, key: String)] = [:]
    private var liftLayer: CALayer?
    private var carryLayers: [Int: (layer: CALayer, what: String)] = [:]
    private var nextMowPuff: [Int: CFTimeInterval] = [:]
    private var swingLayer: CAShapeLayer?
    private var cornerBranchLayers: [CALayer] = []
    private var cornerStumpLayers: [CALayer] = []
    private var fireflyLayers: [Int: CALayer] = [:]
    private var moodLayers: [Int: (layer: CALayer, mood: String)] = [:]
    private var nextSeasonDrift = 0.0
    private var propLayers: [Int: (layer: CALayer, what: String)] = [:]
    private var seedlingLayers: [String: CALayer] = [:]
    private var gardenLayers: [String: CALayer] = [:]
    private var summaryLayers: [Int: (board: CALayer, text: CATextLayer, key: String)] = [:]
    private var nextMossGust = 0.0
    private var questLayers: (board: CALayer, note: CATextLayer, key: String)?
    /// What the quest messenger says (set by the app).
    var questLine: (() -> String)?
    private var topStructureLayers: [Int: (art: CALayer, ropes: CAShapeLayer, key: String)] = [:]
    private var notchLayers: (house: CALayer, hammock: CALayer, ropes: CAShapeLayer, key: String)?
    private var snapUntil: [Int: CFTimeInterval] = [:]
    private var squashUntil: [Int: CFTimeInterval] = [:]
    /// Plants along the AIs' text boxes: their picture, age, and when they were last brushed past.
    var meadowLayers: [String: (layer: CALayer, stage: Int, brushed: Double)] = [:]
    private var houses: [Int: (layer: CALayer, ground: CALayer, key: String)] = [:]
    private var bridgeLayers: [Int: (layer: CALayer, blocks: Int)] = [:]
    private var stairLayers: [Int: (layer: CALayer, key: Int)] = [:]
    private var railLayers: [Int: (rail: CALayer, cart: CALayer, px: Int, frame: Int)] = [:]
    private var nextCartSpark: [Int: CFTimeInterval] = [:]
    private var zipLayers: [Int: (line: CAShapeLayer, top: CALayer, bottom: CALayer)] = [:]
    private var doorLayer: (glow: CAGradientLayer, line: CAShapeLayer, side: Double)?
    private var routeLayers: [Int: (line: CAShapeLayer, until: CFTimeInterval)] = [:]
    private var pulleyLayers: [Int: CALayer] = [:]
    private var chestLayers: [Int: (layer: CALayer, key: String)] = [:]
    private var flagLayers: [Int: CALayer] = [:]
    private var stackLayers: [Int: (layer: CALayer, n: Int)] = [:]
    private var signLayers: [Int: (layer: CALayer, sign: HeldSign)] = [:]
    var allMoss: [CALayer] { mossLayers.values.map(\.layer) }
    var treeLayers: [CALayer] { plants.values.flatMap { [$0.layer, $0.glow].compactMap { $0 } } }
    private static let mossBehind: CGFloat = -0.2
    private var mossLayers: [String: (layer: CALayer, key: String)] = [:]
    /// Stretches of moss just watered or tended: a shade lighter for a while, with a new shoot, so it shows at once.
    private struct Fresh { var window: Int, offset: Double, from: CFTimeInterval, id: Int, popped = false }
    private var fresh: [Fresh] = [], nextFresh = 0
    private var freshLights: [String: (layer: CALayer, key: String)] = [:]
    static let freshFor = 20.0, freshHalf = 30.0
    private var planLayers: [Int: (layer: CALayer, key: String)] = [:]
    private var packLayers: [Int: (layer: CALayer, level: Int)] = [:]
    private var lastMoss: CFTimeInterval = 0
    private var windowPrev: [Int: Vec2] = [:]
    private var windowSway: [Int: Double] = [:]
    private var mossWindows: [Int: Rect] = [:]
    private var nextShed: [Int: CFTimeInterval] = [:]
    private var snowLayers: [String: (layer: CALayer, key: String)] = [:]
    private var snowmanLayers: [Int: (layer: CALayer, key: String)] = [:]
    private var leafLayers: [Int: CALayer] = [:]
    private var lastWeatherTick: CFTimeInterval = 0
    private var lastSnowCaps: CFTimeInterval = 0
    private var splashBudget = 0.0, flakeBudget = 0.0
    private var nextDrip: CFTimeInterval = 0
    private var ropes: [Int: (line: CAShapeLayer, hook: CALayer)] = [:]
    private var nextHouseSmoke: [Int: CFTimeInterval] = [:]
    private var pennants: [Int: CALayer] = [:]
    private var balls: [CALayer] = []
    private var shards: [Int: CALayer] = [:]
    private var emitter: CAEmitterLayer?
    /// Gremlets flung by a friend spin until they land.
    private(set) var spinning: [Int: CFTimeInterval] = [:]

    init(overlay: OverlayController, world: World) { self.overlay = overlay; self.world = world }

    private var screens: [OverlayController.ScreenRef] { overlay.screenRefs }

    func local(_ p: Vec2) -> (Int, CGPoint)? {
        guard !screens.isEmpty else { return nil }
        let si = overlay.screenIndexFor(p)
        let o = screens[si].frame.origin
        return (si, CGPoint(x: p.x - o.x, y: p.y - o.y))
    }

    func attach(_ l: CALayer, _ si: Int) {
        guard si < screens.count else { return }
        if l.superlayer !== screens[si].root { l.removeFromSuperlayer(); screens[si].root.addSublayer(l) }
        l.contentsScale = screens[si].scale
    }

    func pixelLayer() -> CALayer {
        let l = CALayer()
        l.magnificationFilter = .nearest
        l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "transform": NSNull(), "opacity": NSNull(), "hidden": NSNull()]
        return l
    }

    func rebuild() {
        for p in plants.values { p.layer.removeFromSuperlayer(); p.glow?.removeFromSuperlayer() }
        plants.removeAll()
        // Whatever sways, twinkles or pulses for ever is made again too: it's only set going when it's made.
        for l in flagLayers.values { l.removeFromSuperlayer() }; flagLayers.removeAll()
        for l in shards.values { l.removeFromSuperlayer() }; shards.removeAll()
        for e in moodLayers.values { e.layer.removeFromSuperlayer() }; moodLayers.removeAll()
        if let e = doorLayer { e.glow.removeFromSuperlayer(); e.line.removeFromSuperlayer(); doorLayer = nil }
    }

    // MARK: Frame

    private var gliders: [Int: CALayer] = [:]
    private var spirits: [(layer: CALayer, home: CGPoint, si: Int, born: CFTimeInterval, phase: Double)] = []
    private var nextSpirit = 0.0
    private var pot: CALayer?

    func render() {
        renderGrove()
        renderGliders(); renderKite()
        renderSpirits()
        renderCampfire()
        renderFerry()
        renderMerchant()
        renderVillage()
        renderBridges()
        renderStairs(); renderRails()
        renderExpeditions()
        renderMoss()
        renderFireflies()
        renderMoods()
        renderHeldProps()
        renderMeadows()
        renderSeedlings()
        renderGarden2()
        renderSeason()
        renderWeather()
        renderPods()
        renderNotch()
        renderCornerBranch()
        renderCornerStumps()
        renderTopStructures()
        renderLift()
        renderCarried()
        renderPlans()
        renderRoutes()
        renderRopes()
        renderSpectacle()
        renderBalls()
        let now = CACurrentMediaTime()
        for (id, _) in spinning where world.creatures.first(where: { $0.id == id })?.activity != .airborne || now - spinning[id]! > 3 {
            spinning[id] = nil
        }
    }

    // MARK: Grove

    private func renderGrove() {
        guard let floor = world.groveFloor else { return }
        let now = CACurrentMediaTime()
        let featured = world.grove.featured
        // One plant at a time: put away any other that was showing.
        for (i, pl) in plants where featured != nil && i != featured {
            fade(pl.layer, to: 0, remove: true); pl.glow?.removeFromSuperlayer(); plants[i] = nil
            if let b = brackets[i] { b.layer.removeFromSuperlayer(); brackets[i] = nil }
        }
        for i in world.grove.plants.indices where featured == nil || featured == i {
            let p = world.grove.plants[i]
            let base = world.grove.base(i, floor: floor), sz = world.grove.size(i)
            guard let (si, pt) = local(base) else { continue }
            let variant = p.kind == .snapjaw ? ((snapUntil[i] ?? 0) > now ? 1 : 0)
                : p.kind == .bouncecap ? ((squashUntil[i] ?? 0) > now ? 1 : 0) : 0
            let night = world.isNight
            let key = "\(p.kind.rawValue)-\(p.level)-\(p.berries)-\(variant)-\(night)-\(p.golden)"
            var pl = plants[i] ?? {
                let l = pixelLayer()
                l.anchorPoint = CGPoint(x: 0.5, y: 0)
                l.zPosition = -5
                // A gentle breeze: every plant sways a little, out of step with its neighbours.
                let sway = CABasicAnimation(keyPath: "transform.rotation.z")
                sway.fromValue = -0.018; sway.toValue = 0.018
                sway.duration = 2.6 + Double(i) * 0.37
                sway.autoreverses = true; sway.repeatCount = .infinity
                sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                if ![.skyvine, .wishwillow].contains(p.kind) { l.play(sway, forKey: "sway") }
                popIn(l)
                return PlantLayer(layer: l, glow: nil, key: "", si: -1, size: .zero)
            }()
            if pl.si != si { attach(pl.layer, si); pl.si = si; pl.glow.map { attach($0, si) } }
            if pl.key != key {
                pl.layer.contents = GroveArt.image(p, size: sz, variant: variant, night: night)
                pl.key = key
            }
            let size = CGSize(width: sz.x, height: sz.y)
            if pl.size != size { pl.layer.bounds = CGRect(origin: .zero, size: size); pl.size = size }
            pl.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y)
            // The lanternbloom lights up the dark.
            if p.kind == .lanternbloom {
                if night || world.spectacle != nil {
                    let g = pl.glow ?? {
                        let g = CALayer()
                        g.zPosition = -6
                        g.contents = GroveArt.glow(NSColor(red: 1, green: 0.8, blue: 0.35, alpha: 1), radius: 80)
                        let pulse = CABasicAnimation(keyPath: "opacity")
                        pulse.fromValue = 0.7; pulse.toValue = 1; pulse.duration = 1.8
                        pulse.autoreverses = true; pulse.repeatCount = .infinity
                        g.play(pulse, forKey: "pulse")
                        attach(g, si)
                        return g
                    }()
                    let r = sz.y * 1.3
                    g.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
                    g.position = CGPoint(x: pt.x + sz.x * 0.1, y: pt.y + sz.y * 0.74)
                    pl.glow = g
                } else if let g = pl.glow { g.removeFromSuperlayer(); pl.glow = nil }
            }
            plants[i] = pl
            // Its bracket on the wall, under the pot.
            if let reach = world.grove.bracketReach(i), let (bsi, bpt) = local(Vec2(floor.minX, base.y)) {
                let px = max(12, Int(reach / 3))
                var e = brackets[i] ?? { let l = pixelLayer(); l.anchorPoint = .zero; l.zPosition = -5.5; popIn(l); return (l, "") }()
                attach(e.layer, bsi)
                let k = "\(px)"
                if e.key != k {
                    let img = BonsaiArt.bracket(widthPx: px, hanging: i % 2 == 1)
                    e.layer.contents = img
                    e.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                    e.key = k
                }
                e.layer.position = CGPoint(x: bpt.x.rounded(), y: bpt.y.rounded() - 42)
                brackets[i] = e
            } else if let e = brackets[i] { e.layer.removeFromSuperlayer(); brackets[i] = nil }
        }
        for i in brackets.keys where i >= world.grove.plants.count { brackets[i]?.layer.removeFromSuperlayer(); brackets[i] = nil }
        for i in plants.keys where i >= world.grove.plants.count {
            plants[i]?.layer.removeFromSuperlayer(); plants[i]?.glow?.removeFromSuperlayer(); plants[i] = nil
        }
    }

    func handle(_ events: [GroveEvent]) {
        guard let floor = world.groveFloor else { return }
        for e in events {
            switch e {
            case .fed:
                // A little shower of sparks over the whole grove: Claude's work feeding it.
                for i in world.grove.plants.indices where world.grove.featured == nil || world.grove.featured == i {
                    let sz = world.grove.size(i)
                    if let (si, pt) = local(world.grove.base(i, floor: floor) + Vec2(0, sz.y * 0.6)) {
                        overlay.burst([Effects.sparkle, Effects.smallStar], si: si, at: pt, count: 3, dx: -30...30, dy: 10...50, duration: 1.2, stagger: 0.1)
                    }
                }
            case .planted(let i):
                if let l = plants[i]?.layer { boing(l, amount: 0.2) }
            case .levelUp(let i, let level):
                let p = world.grove.plants[i], sz = world.grove.size(i)
                if let (si, pt) = local(world.grove.base(i, floor: floor) + Vec2(0, sz.y * 0.5)) {
                    overlay.burst([Effects.sparkle, Effects.star, Effects.leaf, Effects.petal], si: si, at: pt, count: 16,
                                  dx: -sz.x...sz.x, dy: 20...(sz.y + 60), duration: 1.8, stagger: 0.04)
                }
                _ = (p, level)
                if let l = plants[i]?.layer { boing(l, amount: 0.25) }
            case .berryPicked(let i, _):
                if let l = plants[i]?.layer { boing(l, amount: 0.08) }
            case .bounce(let i, _):
                squashUntil[i] = CACurrentMediaTime() + 0.18
                if let l = plants[i]?.layer { boing(l, amount: 0.18) }
            case .wish(let i):
                if let (si, pt) = local(world.grove.base(i, floor: floor) + Vec2(0, world.grove.size(i).y)) {
                    overlay.burst([Effects.star, Effects.sparkle], si: si, at: pt, count: 10, dx: -60...60, dy: 20...120, duration: 2, stagger: 0.08)
                }
            case .chomp(let i):
                snapUntil[i] = CACurrentMediaTime() + 0.35
            case .claimed(let n, _):
                guard n < world.grove.village.count else { continue }
                let h = world.grove.village[n]
                if let (si, pt) = local(Vec2(floor.minX + h.x * floor.w, floor.minY + h.h)) {
                    overlay.burst([Effects.heart, Effects.sparkle], si: si, at: pt, count: 6, dx: -30...30, dy: 10...50, duration: 1.2, stagger: 0.05)
                }
            case .wentHome(let n, _), .leftHome(let n, _):
                guard n < world.grove.village.count else { continue }
                let h = world.grove.village[n]
                if let (si, pt) = local(Vec2(floor.minX + h.x * floor.w, floor.minY + 8)) {
                    overlay.burst([Effects.dust, Effects.smallStar], si: si, at: pt, count: 3, dx: -16...16, dy: 0...18, duration: 0.5)
                }
                if let l = houses[n]?.layer { boing(l, amount: 0.05) }
            case .cornerCleared:
                if let (si, pt) = local(Vec2(floor.minX + 60, floor.minY + 10)) {
                    overlay.burst([Effects.leaf, Effects.leaf2], si: si, at: pt, count: 6, dx: -40...40, dy: 0...40, duration: 1.0, stagger: 0.04)
                }
            case .played(let i, _):
                guard world.grove.plants.indices.contains(i), let (si, pt) = local(world.grove.base(i, floor: floor)) else { break }
                if world.grove.plants[i].kind == .leafpile {
                    overlay.burst([Effects.leaf, Effects.leaf2, Effects.leaf], si: si, at: CGPoint(x: pt.x, y: pt.y + 12), count: 14, dx: -60...60, dy: 20...90, duration: 1.3, stagger: 0.02)
                } else {
                    // The seeds float away on the breeze.
                    overlay.burst([Effects.sparkle, Effects.petal], si: si, at: CGPoint(x: pt.x, y: pt.y + 36), count: 12, dx: 30...160, dy: 30...140, duration: 3.0, stagger: 0.08)
                }
            case .houseAdded(let n):
                guard n < world.grove.village.count else { continue }
                let h = world.grove.village[n]
                if let (si, pt) = local(Vec2(floor.minX + h.x * floor.w, floor.minY + h.h * 0.5)) {
                    overlay.burst([Effects.sparkle, Effects.star, Effects.dust], si: si, at: pt, count: 12, dx: -h.w * 0.6...h.w * 0.6, dy: -10...h.h * 0.7, duration: 1.2, stagger: 0.04)
                }
            }
        }
    }

    /// A floating caption over a grove plant.
    private func label(_ text: String, at i: Int, color: NSColor) {
        guard let floor = world.groveFloor, i < world.grove.plants.count else { return }
        let top = world.grove.base(i, floor: floor) + Vec2(0, world.grove.size(i).y + 24)
        guard let (si, pt) = local(top) else { return }
        floatText(text, si: si, at: pt, color: color, size: 15, rise: 50, duration: 3.2)
    }

    func floatText(_ text: String, si: Int, at pt: CGPoint, color: NSColor, size: CGFloat, rise: CGFloat, duration: Double) {
        guard si < screens.count else { return }
        let t = CATextLayer()
        t.string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .heavy),
            .foregroundColor: NSColor.white,
            .strokeColor: color.blended(withFraction: 0.5, of: .black) ?? .black,
            .strokeWidth: -3.5,
        ])
        t.contentsScale = screens[si].scale
        t.alignmentMode = .center
        let w = CGFloat(text.count) * size * 0.62 + 24
        t.bounds = CGRect(x: 0, y: 0, width: w, height: size * 1.5)
        t.position = pt
        t.zPosition = 90
        t.shadowOpacity = 0.6; t.shadowRadius = 3; t.shadowOffset = .zero; t.shadowColor = color.cgColor
        screens[si].root.addSublayer(t)
        let move = CABasicAnimation(keyPath: "position.y"); move.byValue = rise
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.1, 0.75, 1]
        let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.4, 1.15, 1]; pop.keyTimes = [0, 0.12, 0.2]
        let g = CAAnimationGroup(); g.animations = [move, fade, pop]; g.duration = duration
        g.isRemovedOnCompletion = false; g.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { t.removeFromSuperlayer() }
        t.play(g, forKey: "float")
        CATransaction.commit()
    }

    func boing(_ l: CALayer, amount: Double) {
        let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
        a.values = [1, 1 - amount, 1 + amount * 0.6, 1 - amount * 0.25, 1]
        a.duration = 0.45
        l.play(a, forKey: "boing")
    }

    func popIn(_ l: CALayer) {
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [0.1, 1.15, 0.95, 1]; a.duration = 0.6
        l.play(a, forKey: "pop")
    }

    // MARK: Storybook touches

    /// A big leaf held overhead while gliding.
    private var kiteLayer: CALayer?
    private var kiteString: CAShapeLayer?

    /// The kite on its string, pointing away from the hand that holds it.
    private func renderKite() {
        guard let k = world.kite, let flyer = world.creatures.first(where: { $0.id == k.flyer }),
              let (si, kp) = local(k.pos), let (si2, hp) = local(world.kiteHand(flyer)), si == si2 else {
            if let l = kiteLayer { fade(l, to: 0, remove: true); kiteLayer = nil }
            kiteString?.removeFromSuperlayer(); kiteString = nil
            return
        }
        let l = kiteLayer ?? {
            let l = pixelLayer(); l.contents = StoryArt.kite(seed: k.seed)
            l.bounds = CGRect(x: 0, y: 0, width: 33, height: 66); l.anchorPoint = CGPoint(x: 0.5, y: 0.75); l.zPosition = 26
            popIn(l); return l
        }()
        attach(l, si)
        l.position = CGPoint(x: kp.x.rounded(), y: kp.y.rounded())
        l.transform = CATransform3DMakeRotation(atan2(kp.y - hp.y, kp.x - hp.x) - .pi / 2, 0, 0, 1)
        let s = kiteString ?? {
            let s = CAShapeLayer(); s.strokeColor = NSColor(white: 0.2, alpha: 0.7).cgColor; s.fillColor = nil; s.lineWidth = 1
            s.zPosition = 25; s.actions = ["path": NSNull(), "position": NSNull()]; return s
        }()
        attach(s, si)
        let path = CGMutablePath()
        path.move(to: hp)
        path.addQuadCurve(to: kp, control: CGPoint(x: (hp.x + kp.x) / 2, y: (hp.y + kp.y) / 2 - 16))
        s.path = path
        kiteLayer = l; kiteString = s
    }

    private func renderGliders() {
        var alive = Set<Int>()
        for c in world.creatures where c.gliding {
            guard let (si, pt) = local(c.pos + Vec2(0, Double(LeafRides.handY(c)))) else { continue }
            alive.insert(c.id)
            let l = gliders[c.id] ?? { let l = LeafRides.helicopter(species: c.species, contentsScale: NSScreen.main?.backingScaleFactor ?? 2); l.zPosition = -0.001; popIn(l); return l }()   // (the stem comes up from behind its head)
            attach(l, si)
            l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            LeafRides.spin(l, id: c.id)
            gliders[c.id] = l
        }
        for (id, l) in gliders where !alive.contains(id) { l.removeFromSuperlayer(); gliders[id] = nil }
    }

    /// Shy little night spirits drift around the grove and the village after dark, and hide when a Gremlet comes close.
    private func renderSpirits() {
        let now = CACurrentMediaTime()
        guard let floor = world.groveFloor else { return }
        if world.isNight && spirits.count < 6 && now >= nextSpirit {
            nextSpirit = now + Double.random(in: 4...10)
            var spots: [Vec2] = world.grove.plants.indices.map { world.grove.base($0, floor: floor) + Vec2(0, world.grove.size($0).y * 0.5) }
            spots += world.grove.village.map { Vec2(floor.minX + $0.x * floor.w, floor.minY + $0.h * 0.6) }
            if let home = spots.randomElement(), let (si, pt) = local(home + Vec2(Double.random(in: -60...60), Double.random(in: 0...50))) {
                let l = pixelLayer()
                l.contents = StoryArt.spirit(frame: 0)
                l.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
                l.zPosition = 22
                l.shadowColor = NSColor(red: 0.8, green: 1, blue: 0.7, alpha: 1).cgColor; l.shadowRadius = 6; l.shadowOpacity = 0.9; l.shadowOffset = .zero
                l.opacity = 0
                attach(l, si)
                spirits.append((l, pt, si, now, Double.random(in: 0...6)))
            }
        }
        var keep: [(layer: CALayer, home: CGPoint, si: Int, born: CFTimeInterval, phase: Double)] = []
        for s in spirits {
            let age = now - s.born
            let o = screens.indices.contains(s.si) ? screens[s.si].frame.origin : .zero
            let p = CGPoint(x: s.home.x + CGFloat(sin(age * 0.7 + s.phase) * 24), y: s.home.y + CGFloat(sin(age * 1.3 + s.phase) * 10))
            let world0 = Vec2(Double(p.x + o.x), Double(p.y + o.y))
            let shy = world.creatures.contains { $0.homeUntil == nil && ($0.pos + Vec2(0, $0.size.y / 2) - world0).length < 90 }
            let life = 18.0
            var alpha = min(1, age / 1.5) * min(1, (life - age) / 1.5)
            if shy || !world.isNight { alpha = 0 }
            s.layer.opacity = Float(max(0, alpha)) * 0.95
            s.layer.position = p
            s.layer.contents = StoryArt.spirit(frame: Int(age * 3) % 2)
            if age < life && !(shy && age > 2) { keep.append(s) } else { s.layer.removeFromSuperlayer() }
        }
        spirits = keep
    }

    /// A pot bubbling by the lanternbloom while Gremlets sit around the campfire.
    private func renderCampfire() {
        guard let floor = world.groveFloor, let i = world.grove.plant(of: .lanternbloom), world.grove.featured == nil || world.grove.featured == i,
              world.creatures.contains(where: { $0.campfire }) else {
            if let p = pot { p.removeFromSuperlayer(); pot = nil }
            return
        }
        let b = world.grove.base(i, floor: floor), sz = world.grove.size(i)
        guard let (si, pt) = local(b + Vec2(sz.x * 0.8, 0)) else { return }
        let p = pot ?? { let l = pixelLayer(); l.contents = StoryArt.pot; l.anchorPoint = CGPoint(x: 0.5, y: 0); l.bounds = CGRect(x: 0, y: 0, width: 21, height: 18); l.zPosition = -1; popIn(l); return l }()
        attach(p, si)
        p.position = pt
        pot = p
        if Int(CACurrentMediaTime() * 10) % 9 == 0 {
            overlay.burst([Effects.steam], si: si, at: CGPoint(x: pt.x, y: pt.y + 18), count: 1, dx: -6...6, dy: 20...40, duration: 1.6)
        }
    }

    // MARK: Village, bridges, ropes

    private var pathLayer: (layer: CALayer, key: String)?

    private func renderVillage() {
        guard world.villageOn, let floor = world.groveFloor else { return }
        // The path runs from the first house to the last.
        let xs = world.grove.village.map { floor.minX + $0.x * floor.w }
        if let lo = xs.min(), let hi = xs.max(), hi - lo > 40, let (si, pt) = local(Vec2(lo - 40, floor.minY)) {
            let px = Int((hi - lo + 80) / artScale / 6) * 6
            let key = "\(px)-\(si)"
            var e = pathLayer ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0, y: 0); l.zPosition = -5.5; return (l, "") }()
            attach(e.layer, si)
            if e.key != key {
                let img = VillageArt.path(widthPx: px)
                e.layer.contents = img
                e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                e.key = key
            }
            e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            pathLayer = e
        } else if let e = pathLayer { e.layer.removeFromSuperlayer(); pathLayer = nil }
        let night = world.isNight
        for (n, h) in world.grove.village.enumerated() {
            guard let (si, pt) = local(Vec2(floor.minX + h.x * floor.w, floor.minY)) else { continue }
            if h.biome == "mine" { renderMine(n, h, si: si, at: pt); continue }
            if h.biome.hasPrefix("item:"), let item = VillageItem(rawValue: String(h.biome.dropFirst(5))) { renderItem(n, item, si: si, at: pt); continue }
            guard let b = Biome(rawValue: h.biome) else { continue }
            let stage = BuildArt.overgrowthStage(hours: h.builtAt.map { (Date().timeIntervalSince1970 - $0) / 3600 } ?? 0)
            // The Gremlets finish what Claude's session started: a house in the village is always complete.
            let blocks = max(h.blocks, BuildArt.cells(b).count)
            let key = "\(h.biome)-\(blocks)-\(night)-\(si)-\(stage)-\(world.month)"
            var entry = houses[n] ?? {
                let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = -4
                // A strip of its biome's ground under it, so each house sits in its own little patch of world.
                let g = pixelLayer(); g.anchorPoint = CGPoint(x: 0.5, y: 1); g.zPosition = -4.1
                popIn(l)
                return (l, g, "")
            }()
            attach(entry.layer, si); attach(entry.ground, si)
            if entry.key != key, let img = BuildArt.image(b, blocks: blocks, night: night, overgrowth: stage, seed: UInt64(n * 31 + 7), month: world.month) {
                entry.layer.contents = img
                entry.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                let gw = Int(h.w / 3) + 8
                let ground = IslandArt.body(b, widthPx: gw, seed: UInt64(n * 13 + 1))
                entry.ground.contents = ground
                entry.ground.bounds = CGRect(x: 0, y: 0, width: ground.width * 3, height: 6)   // only the top soil shows
                entry.ground.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 2.0 / Double(ground.height))
                entry.key = key
            }
            entry.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y)
            entry.ground.position = CGPoint(x: pt.x.rounded(), y: pt.y + 6)
            houses[n] = entry
            // Its owner's pennant on the roof.
            if let owner = h.owner {
                let p = pennants[n] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0, y: 0); l.zPosition = -3.9; l.bounds = CGRect(x: 0, y: 0, width: 15, height: 15); popIn(l); return l }()
                attach(p, si)
                p.contents = OwnerArt.pennant(OwnerArt.color(for: owner))
                let f = entry.layer.frame
                p.position = CGPoint(x: f.minX + f.width * 0.25, y: f.maxY - 3)
                pennants[n] = p
            } else if let p = pennants[n] { p.removeFromSuperlayer(); pennants[n] = nil }
            // Someone's home: smoke from the chimney, and the odd "z" drifting out.
            let now = CACurrentMediaTime()
            if world.creatures.contains(where: { $0.homeHouse == n }), now >= (nextHouseSmoke[n] ?? 0) {
                nextHouseSmoke[n] = now + 1.4
                let f = entry.layer.frame, ch = BuildArt.chimney(b)
                overlay.burst([Effects.smoke], si: si, at: CGPoint(x: f.minX + f.width * ch.x, y: f.minY + f.height * ch.y), count: 1, dx: 4...14, dy: 26...44, duration: 2.2)
                if Int(now) % 3 == 0 { overlay.burst([Effects.zzz], si: si, at: CGPoint(x: f.midX, y: f.maxY - 10), count: 1, dx: -10...10, dy: 20...34, duration: 1.8) }
            }
        }
        for n in pennants.keys where n >= world.grove.village.count { pennants[n]?.removeFromSuperlayer(); pennants[n] = nil }
        for n in houses.keys where n >= world.grove.village.count {
            houses[n]?.layer.removeFromSuperlayer(); houses[n]?.ground.removeFromSuperlayer(); houses[n] = nil
        }
    }

    private func renderMine(_ n: Int, _ h: House, si: Int, at pt: CGPoint) {
        let night = world.isNight
        let key = "mine-\(night)-\(si)"
        var entry = houses[n] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = -4; popIn(l); return (l, CALayer(), "") }()
        attach(entry.layer, si)
        if entry.key != key {
            let img = AdventureArt.mine(night: night)
            entry.layer.contents = img
            entry.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
            entry.key = key
        }
        entry.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y)
        houses[n] = entry
        // Digging inside: puffs of dust and the odd spark from the entrance.
        let now = CACurrentMediaTime()
        if world.creatures.contains(where: { $0.homeHouse == n && $0.mining }), now >= (nextHouseSmoke[n] ?? 0) {
            nextHouseSmoke[n] = now + Double.random(in: 0.5...0.9)
            let door = CGPoint(x: pt.x - 0, y: pt.y + 12)
            overlay.burst([Effects.dust, Effects.smallStar], si: si, at: door, count: 1, dx: -20...20, dy: 4...20, duration: 0.6)
        }
    }

    private func renderItem(_ n: Int, _ item: VillageItem, si: Int, at pt: CGPoint) {
        let night = world.isNight
        let frame = item == .windmill ? Int(CACurrentMediaTime() * 2.5) % 2 : 0
        let key = "\(item.rawValue)-\(night)-\(frame)-\(si)"
        var entry = houses[n] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = -4.5; popIn(l); return (l, CALayer(), "") }()
        attach(entry.layer, si)
        if entry.key != key {
            let img = VillageArt.item(item, night: night, frame: frame)
            entry.layer.contents = img
            entry.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
            entry.key = key
            if item == .lamps || item == .arch {
                entry.layer.shadowColor = NSColor(red: 1, green: 0.85, blue: 0.5, alpha: 1).cgColor
                entry.layer.shadowRadius = night ? 8 : 0; entry.layer.shadowOpacity = night ? 0.8 : 0; entry.layer.shadowOffset = .zero
            }
        }
        entry.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y)
        houses[n] = entry
        // The hot spring steams.
        let now = CACurrentMediaTime()
        if item == .spring, now >= (nextHouseSmoke[n] ?? 0) {
            nextHouseSmoke[n] = now + Double.random(in: 0.6...1.2)
            overlay.burst([Effects.steam], si: si, at: CGPoint(x: pt.x + .random(in: -40...40), y: pt.y + 14), count: 1, dx: -8...8, dy: 24...44, duration: 1.8)
        }
    }

    private var merchantLayer: CALayer?

    private func renderMerchant() {
        guard let m = world.merchant, let floor = world.groveFloor, let (si, pt) = local(Vec2(m.x, floor.minY)) else {
            if let l = merchantLayer { fade(l, to: 0, remove: true); merchantLayer = nil }
            return
        }
        let l = merchantLayer ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 5; l.bounds = CGRect(x: 0, y: 0, width: 54, height: 78); popIn(l); return l }()
        attach(l, si)
        let walking = m.phase != .trading
        l.contents = VillageArt.merchant(frame: walking ? Int(CACurrentMediaTime() * 4) % 2 : 0)
        l.position = CGPoint(x: pt.x.rounded(), y: pt.y)
        l.transform = CATransform3DMakeScale(m.facing < 0 ? -1 : 1, 1, 1)
        merchantLayer = l
    }

    func handle(_ events: [MerchantEvent]) {
        for e in events {
            switch e {
            case .sold(let item):
                // A little shower of the gems it cost, over the merchant, then the new thing pops up with sparkles.
                if let m = world.merchant, let floor = world.groveFloor, let (si, pt) = local(Vec2(m.x, floor.minY + 80)) {
                    let gems = item.cost.flatMap { Array(repeating: AdventureArt.gem($0.key), count: $0.value) }
                    overlay.burst(gems, si: si, at: pt, count: gems.count, dx: -30...30, dy: 10...50, duration: 1.2, stagger: 0.08)
                }
                if let n = world.grove.village.lastIndex(where: { $0.biome == item.houseKey }), let floor = world.groveFloor {
                    let h = world.grove.village[n]
                    if let (si, pt) = local(Vec2(floor.minX + h.x * floor.w, floor.minY + h.h * 0.5)) {
                        overlay.burst([Effects.sparkle, Effects.star], si: si, at: pt, count: 10, dx: -h.w * 0.6...h.w * 0.6, dy: 0...h.h * 0.8, duration: 1.2, stagger: 0.04)
                    }
                }
            case .drink(let id):
                if let c = world.creatures.first(where: { $0.id == id }), let (si, pt) = local(c.pos + Vec2(0, c.size.y * 0.8)) {
                    overlay.burst([Effects.bubble, Effects.heart], si: si, at: pt, count: 2, dx: -10...10, dy: 14...30, duration: 1)
                }
            case .soak(let id):
                if let c = world.creatures.first(where: { $0.id == id }), let (si, pt) = local(c.pos + Vec2(0, c.size.y * 0.5)) {
                    overlay.burst([Effects.steam, Effects.heart, Effects.steam], si: si, at: pt, count: 6, dx: -24...24, dy: 20...60, duration: 2, stagger: 0.6)
                }
            case .arrived, .left:
                break
            }
        }
    }

    private var ferryLayer: CALayer?

    private func renderFerry() {
        guard let fe = world.ferry, let (si, pt) = local(fe.pos) else {
            if let l = ferryLayer { fade(l, to: 0, remove: true); ferryLayer = nil }
            return
        }
        let l = ferryLayer ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 12; l.bounds = CGRect(x: 0, y: 0, width: 132, height: 102); popIn(l); return l }()
        attach(l, si)
        l.contents = AdventureArt.ferry(frame: Int(CACurrentMediaTime() * 10) % 2)
        // The deck (art row 9) lines up with the ferry's walkable surface.
        l.position = CGPoint(x: pt.x.rounded(), y: (pt.y + Ferry.deckHeight - 27).rounded())
        l.transform = CATransform3DMakeScale(fe.facing < 0 ? -1 : 1, 1, 1)
        ferryLayer = l
    }

    func handle(_ events: [AdventureEvent]) {
        for e in events {
            switch e {
            case .gemFound(let g, let id):
                if let c = world.creatures.first(where: { $0.id == id }), let (si, pt) = local(c.pos + Vec2(0, c.size.y + 6)) {
                    overlay.burst([AdventureArt.gem(g)], si: si, at: pt, count: 1, dx: 0...0, dy: 30...40, duration: 1.8)
                    overlay.burst([Effects.sparkle, Effects.smallStar], si: si, at: pt, count: g == .starstone ? 10 : 4, dx: -24...24, dy: 0...40, duration: 0.9)
                }
            case .pebble(let id):
                if let c = world.creatures.first(where: { $0.id == id }), let (si, pt) = local(c.pos + Vec2(0, c.size.y + 6)) {
                    overlay.burst([AdventureArt.pebble], si: si, at: pt, count: 1, dx: 0...0, dy: 20...26, duration: 1.2)
                }
            case .digging, .ferryArrived, .ferryLeft, .ferryCrossed:
                break
            }
        }
    }

    /// Lanterns rising from the village and the grove, one per Claude task finished today.
    private func releaseLanterns() {
        guard let floor = world.groveFloor, let (si, _) = local(Vec2(floor.minX + 10, floor.minY + 10)) else { return }
        let count = max(8, min(40, world.tasksToday))
        var spots: [Double] = world.grove.village.map { floor.minX + $0.x * floor.w }
        spots += world.grove.plants.indices.map { world.grove.base($0, floor: floor).x }
        if spots.isEmpty { spots = [floor.minX + floor.w / 2] }
        let o = screens[si].frame.origin
        for i in 0..<count {
            let x0 = spots[i % spots.count] + Double.random(in: -40...40)
            let start = CGPoint(x: x0 - o.x, y: floor.minY - o.y + 30)
            let l = CALayer()
            l.contents = AdventureArt.lantern
            l.magnificationFilter = .nearest
            l.bounds = CGRect(x: 0, y: 0, width: 21, height: 27)
            l.zPosition = 20
            l.shadowColor = NSColor(red: 1, green: 0.7, blue: 0.3, alpha: 1).cgColor; l.shadowRadius = 10; l.shadowOpacity = 0.9; l.shadowOffset = .zero
            attach(l, si)
            let rise = CAKeyframeAnimation(keyPath: "position")
            let h = CGFloat(Double.random(in: 0.55...0.9)) * screens[si].frame.height
            rise.values = (0...8).map { k -> NSValue in
                let t = CGFloat(k) / 8
                let sway = CGFloat(sin(Double(t) * 7 + Double(i))) * 22
                return NSValue(point: CGPoint(x: start.x + sway + t * 40, y: start.y + h * t))
            }
            let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.1, 0.7, 1]
            let g = CAAnimationGroup(); g.animations = [rise, fade]
            g.duration = Double.random(in: 14...22)
            g.beginTime = CACurrentMediaTime() + Double(i) * 0.6
            g.fillMode = .both; g.isRemovedOnCompletion = false
            CATransaction.begin(); CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
            l.play(g, forKey: "rise")
            CATransaction.commit()
        }
    }

    private func renderBridges() {
        var alive = Set<Int>()
        for b in world.bridges where b.blocks > 0 {
            alive.insert(b.id)
            let (lo, hi) = b.builtSpan
            guard let (si, pt) = local(Vec2(lo, b.y)) else { continue }
            var e = bridgeLayers[b.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0, y: 1); l.zPosition = -0.3; return (l, -1) }()
            attach(e.layer, si)
            if e.blocks != b.blocks {
                let img = BridgeArt.image(blocks: b.blocks, fromLeft: b.fromLeft, total: b.totalBlocks)
                e.layer.contents = img
                e.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                e.blocks = b.blocks
            }
            e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y + 9)   // rails stick up above the deck
            _ = hi
            bridgeLayers[b.id] = e
        }
        for (id, e) in bridgeLayers where !alive.contains(id) { e.layer.removeFromSuperlayer(); bridgeLayers[id] = nil }
    }

    /// Wooden staircases up to windows, block by block.
    private func renderStairs() {
        var alive = Set<Int>()
        for s in world.stairs where s.standing > 0 {
            alive.insert(s.id)
            guard let (si, pt) = local(Vec2(s.minX, s.base.y)) else { continue }
            var e = stairLayers[s.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0, y: 0); l.zPosition = -0.3; return (l, -1) }()
            attach(e.layer, si)
            let key = s.built * 1000 + s.first
            if e.key != key {
                let img = TerrainArt.stairs(steps: s.steps, built: s.built, first: s.first, dir: s.dir)
                e.layer.contents = img
                e.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                e.key = key
            }
            e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            stairLayers[s.id] = e
        }
        for (id, e) in stairLayers where !alive.contains(id) { e.layer.removeFromSuperlayer(); stairLayers[id] = nil }
    }

    /// Rails along wide windows, and the carts rolling on them (sparks when they're going fast).
    private func renderRails() {
        var alive = Set<Int>()
        let now = CACurrentMediaTime()
        for r in world.rails where r.laid > 0 {
            alive.insert(r.id)
            let (lo, hi) = r.laidSpan
            guard let (si, pt) = local(Vec2(lo, r.y)) else { continue }
            var e = railLayers[r.id] ?? {
                let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0, y: 0); l.zPosition = -0.25
                let c = pixelLayer(); c.anchorPoint = CGPoint(x: 0.5, y: 0); c.zPosition = 0.6
                return (l, c, -1, -1)
            }()
            attach(e.rail, si)
            let px = max(2, Int(((hi - lo) / 3).rounded()))
            if e.px != px {
                e.rail.contents = TerrainArt.rail(widthPx: px)
                e.rail.bounds = CGRect(x: 0, y: 0, width: px * 3, height: 9)
                e.px = px
            }
            e.rail.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 3)
            if r.isComplete, let (csi, cpt) = local(Vec2(r.cart.x, r.y)) {
                let fresh = e.frame < 0
                attach(e.cart, csi)
                let frame = abs(r.cart.vel) > 5 ? Int(now * 10) % 2 : 0
                if e.frame != frame {
                    let img = TerrainArt.cart(frame: frame)
                    e.cart.contents = img
                    e.cart.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                    e.frame = frame
                }
                e.cart.position = CGPoint(x: cpt.x.rounded(), y: cpt.y.rounded() + 2)
                if fresh { popIn(e.cart) }
                if abs(r.cart.vel) > 150, now >= (nextCartSpark[r.id] ?? 0) {
                    nextCartSpark[r.id] = now + 0.25
                    let back = r.cart.vel > 0 ? -14.0 : 14.0
                    overlay.burst([Effects.sparkle, Effects.smallStar], si: csi, at: CGPoint(x: cpt.x + back, y: cpt.y + 4), count: 1, dx: (back - 6)...(back + 6), dy: 4...18, duration: 0.3)
                }
            } else {
                e.cart.removeFromSuperlayer()
            }
            railLayers[r.id] = e
        }
        for (id, e) in railLayers where !alive.contains(id) { e.rail.removeFromSuperlayer(); e.cart.removeFromSuperlayer(); railLayers[id] = nil }
    }

    func handle(_ events: [TerrainEvent]) {
        for e in events {
            switch e {
            case .stairBlock(let p, _):
                if let (si, pt) = local(p) { overlay.burst([Effects.dust, Effects.smallStar], si: si, at: pt, count: 2, dx: -10...10, dy: -4...12, duration: 0.4) }
            case .stairBlockTaken(let p, let by):
                guard let (si, pt) = local(p) else { continue }
                // The block hops up out of the staircase and arcs into the climber's arms.
                if let id = by, let c = world.creatures.first(where: { $0.id == id }), let (_, head) = local(c.pos + Vec2(c.facing * 2, c.species.headTop - 2 + Double(max(0, c.blocksInHand - 1)) * 15)) {
                    let img = TerrainArt.blockStack(1)
                    let l = pixelLayer(); l.contents = img
                    l.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                    l.zPosition = 1.2
                    attach(l, si)
                    l.position = pt
                    let path = CGMutablePath()
                    path.move(to: pt)
                    path.addQuadCurve(to: head, control: CGPoint(x: (pt.x + head.x) / 2, y: max(pt.y, head.y) + 34))
                    let fly = CAKeyframeAnimation(keyPath: "position"); fly.path = path
                    let spin = CABasicAnimation(keyPath: "transform.rotation.z"); spin.fromValue = 0; spin.toValue = (head.x > pt.x ? -1 : 1) * Double.pi
                    let g = CAAnimationGroup(); g.animations = [fly, spin]; g.duration = 0.34
                    g.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    l.position = head
                    l.play(g, forKey: "fly")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { l.removeFromSuperlayer() }
                    overlay.burst([Effects.dust], si: si, at: pt, count: 2, dx: -8...8, dy: -4...8, duration: 0.3)
                } else {
                    overlay.burst([Effects.dust, Effects.smallStar], si: si, at: pt, count: 3, dx: -10...10, dy: 6...18, duration: 0.4)
                }
            case .blocksStowed(let by):
                if let c = world.creatures.first(where: { $0.id == by }), let (si, pt) = local(c.pos + Vec2(0, c.size.y)) {
                    overlay.burst([Effects.sparkle], si: si, at: pt, count: 3, dx: -10...10, dy: 4...16, duration: 0.5)
                }
            case .stairsDone(let id):
                if let s = world.stairs.first(where: { $0.id == id }), let (si, pt) = local(Vec2((s.minX + s.maxX) / 2, s.topY)) {
                    overlay.burst([Effects.sparkle, Effects.star], si: si, at: pt, count: 8, dx: -60...60, dy: 0...40, duration: 0.9, stagger: 0.03)
                }
            case .stairsCrumbled(let blocks):
                for p in blocks {
                    if let (si, pt) = local(p) { overlay.burst([WeatherArt.block, Effects.dust], si: si, at: pt, count: 1, dx: -12...12, dy: -170 ... -60, duration: 0.9) }
                }
            case .railDone(let id):
                if let r = world.rails.first(where: { $0.id == id }) {
                    for x in stride(from: r.minX, through: r.maxX, by: 60) {
                        if let (si, pt) = local(Vec2(x, r.y)) { overlay.burst([Effects.sparkle], si: si, at: pt, count: 1, dx: -10...10, dy: 6...24, duration: 0.7, delay: (x - r.minX) / 600) }
                    }
                }
            case .railCrumbled(let lo, let hi, let y):
                for x in stride(from: lo, through: hi, by: 45) {
                    if let (si, pt) = local(Vec2(x, y)) { overlay.burst([Effects.dust, BridgeArt.plank], si: si, at: pt, count: 1, dx: -8...8, dy: -120 ... -40, duration: 0.8) }
                }
            case .cartBounce(let p):
                if let (si, pt) = local(p) { overlay.burst([Effects.sparkle, Effects.smallStar, Effects.dust], si: si, at: pt, count: 6, dx: -24...24, dy: 6...40, duration: 0.5, stagger: 0.02) }
            case .boarded(_, let by):
                if let c = world.creatures.first(where: { $0.id == by }), let (si, pt) = local(c.pos + Vec2(0, c.size.y)) {
                    overlay.burst([Effects.smallStar], si: si, at: pt, count: 2, dx: -10...10, dy: 10...24, duration: 0.6)
                }
            }
        }
    }

    /// Ziplines (cable, posts, the pulley a rider hangs from), chests, summit flags, and the blocks climbers carry.
    private func renderExpeditions() {
        var alive = Set<Int>()
        for z in world.allZiplines {
            alive.insert(z.id)
            guard let (si, top) = local(z.top), let (_, bottom) = local(z.bottom) else { continue }
            var e = zipLayers[z.id] ?? {
                let line = CAShapeLayer()
                // A vine strung between two stakes, not a cable.
                line.strokeColor = NSColor(red: 0.30, green: 0.55, blue: 0.24, alpha: 1).cgColor
                line.lineWidth = 2.5; line.fillColor = nil; line.zPosition = -0.35
                line.lineDashPattern = [7, 1.5]
                line.actions = ["path": NSNull()]
                let t = pixelLayer(); t.contents = TerrainArt.zipPost; t.bounds = CGRect(x: 0, y: 0, width: 15, height: 30); t.anchorPoint = CGPoint(x: 0.5, y: 0); t.zPosition = -0.34
                let b = pixelLayer(); b.contents = TerrainArt.zipPost; b.bounds = t.bounds; b.anchorPoint = CGPoint(x: 0.5, y: 0); b.zPosition = -0.34
                popIn(t); popIn(b)
                return (line, t, b)
            }()
            attach(e.line, si); attach(e.top, si); attach(e.bottom, si)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: top.x, y: top.y + 2))
            path.addQuadCurve(to: CGPoint(x: bottom.x, y: bottom.y + 2), control: CGPoint(x: (top.x + bottom.x) / 2, y: (top.y + bottom.y) / 2 - 9))
            e.line.path = path
            e.top.position = CGPoint(x: top.x.rounded(), y: (top.y - Zipline.hang).rounded())
            e.bottom.position = CGPoint(x: bottom.x.rounded(), y: (bottom.y - Zipline.hang).rounded())
            zipLayers[z.id] = e
        }
        for (id, e) in zipLayers where !alive.contains(id) { e.line.removeFromSuperlayer(); e.top.removeFromSuperlayer(); e.bottom.removeFromSuperlayer(); zipLayers[id] = nil }
        // Pulleys over riders, block stacks over climbers.
        var riders = Set<Int>(), climbers = Set<Int>()
        for c in world.creatures {
            if c.isZipping, let (si, pt) = local(c.pos + Vec2(0, Zipline.hang)) {
                riders.insert(c.id)
                let l = pulleyLayers[c.id] ?? { let l = pixelLayer(); l.contents = TerrainArt.pulley; l.bounds = CGRect(x: 0, y: 0, width: 21, height: 27); l.anchorPoint = CGPoint(x: 0.5, y: 1); l.zPosition = 1.2; return l }()
                attach(l, si)
                l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() + 4)
                pulleyLayers[c.id] = l
            }
            if c.blocksInHand > 0, let (si, pt) = local(c.pos + Vec2(c.facing * 2, c.species.headTop - 2)) {
                climbers.insert(c.id)
                var e = stackLayers[c.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 1.1; popIn(l); return (l, -1) }()
                attach(e.layer, si)
                if e.n != c.blocksInHand {
                    let img = TerrainArt.blockStack(c.blocksInHand)
                    e.layer.contents = img
                    e.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                    e.n = c.blocksInHand
                }
                e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
                stackLayers[c.id] = e
            }
        }
        // Signs held up over heads (battery low, no signal), bobbing a little.
        var holders = Set<Int>()
        for c in world.creatures {
            guard let s = c.sign, let (si, pt) = local(c.pos + Vec2(0, c.species.headTop - 4)) else { continue }
            holders.insert(c.id)
            var e = signLayers[c.id] ?? {
                let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 1.1
                let img = SignArt.image(s); l.contents = img; l.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                popIn(l)
                return (l, s)
            }()
            if e.sign != s { let img = SignArt.image(s); e.layer.contents = img; e.sign = s }
            attach(e.layer, si)
            e.layer.position = CGPoint(x: pt.x.rounded(), y: (pt.y + Motion.wave(CACurrentMediaTime() * 3 + Double(c.id)) * 2).rounded())
            signLayers[c.id] = e
        }
        for (id, e) in signLayers where !holders.contains(id) { fade(e.layer, to: 0, remove: true); signLayers[id] = nil }
        for (id, l) in pulleyLayers where !riders.contains(id) { l.removeFromSuperlayer(); pulleyLayers[id] = nil }
        for (id, e) in stackLayers where !climbers.contains(id) { fade(e.layer, to: 0, remove: true); stackLayers[id] = nil }
        // Chests: on their perch, or over a carrier's head (with a little bob).
        var chestsAlive = Set<Int>()
        let now = CACurrentMediaTime()
        for ch in world.chests {
            chestsAlive.insert(ch.id)
            guard let (si, pt) = local(ch.pos) else { continue }
            var e = chestLayers[ch.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = ch.carriedBy == nil ? -0.2 : 1.15; popIn(l); return (l, "") }()
            attach(e.layer, si)
            let key = "\(ch.golden)-\(ch.carriedBy != nil)"
            if e.key != key {
                let img = TerrainArt.chest(open: false, golden: ch.golden)
                e.layer.contents = img
                e.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                e.layer.zPosition = ch.carriedBy == nil ? -0.2 : 1.15
                if ch.golden {
                    e.layer.shadowColor = NSColor(red: 1, green: 0.85, blue: 0.4, alpha: 1).cgColor
                    e.layer.shadowRadius = 8; e.layer.shadowOpacity = 0.8; e.layer.shadowOffset = .zero
                }
                e.key = key
            }
            let bob = ch.carriedBy == nil ? 0 : Motion.wave(now * 5) * 2
            e.layer.position = CGPoint(x: pt.x.rounded(), y: (pt.y + bob).rounded())
            chestLayers[ch.id] = e
        }
        for (id, e) in chestLayers where !chestsAlive.contains(id) { e.layer.removeFromSuperlayer(); chestLayers[id] = nil }
        // Flags.
        var flagsAlive = Set<Int>()
        for f in world.flags {
            flagsAlive.insert(f.id)
            guard let (si, pt) = local(f.pos) else { continue }
            let l = flagLayers[f.id] ?? {
                let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.15, y: 0); l.zPosition = -0.25
                let img = TerrainArt.summitFlag(OwnerArt.color(for: f.owner))
                l.contents = img; l.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                let wave = CABasicAnimation(keyPath: "transform.rotation.z")
                wave.fromValue = -0.05; wave.toValue = 0.05; wave.duration = 0.9; wave.autoreverses = true; wave.repeatCount = .infinity
                l.play(wave, forKey: "wave")
                popIn(l)
                return l
            }()
            attach(l, si)
            l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            flagLayers[f.id] = l
        }
        for (id, l) in flagLayers where !flagsAlive.contains(id) { fade(l, to: 0, remove: true); flagLayers[id] = nil }
    }

    /// Where plank `k` of a worker's plan bridge sits (global), or nil.
    private func plankPoint(_ c: Creature, _ k: Int) -> Vec2? {
        guard let j = c.job, j.planTotal > 0, let wid = j.windowID, let w = world.windows[wid] else { return nil }
        let tree = world.bonsaiPlacements.first { $0.windowID == wid }
        let fromRight = tree.map { $0.base.x < w.minX + w.w / 2 } ?? true
        let step = 6 * artScale
        let x = fromRight ? w.maxX - 14 - Double(j.planTotal - k) * step + step / 2 : w.minX + 14 + Double(k) * step + step / 2
        return Vec2(x, w.maxY)
    }

    /// Claude's plan as a row of planks on its terminal's top edge, and the pack its Gremlet carries as context fills.
    private func renderPlans() {
        var alive = Set<Int>(), packs = Set<Int>()
        for c in world.creatures {
            guard let j = c.job, j.kind == .claude else { continue }
            if j.planTotal > 0, let wid = j.windowID, let w = world.windows[wid], let p0 = plankPoint(c, 0) {
                let x0 = p0.x - 3 * artScale
                if let (si, pt) = local(Vec2(x0, w.maxY)) {
                    alive.insert(c.id)
                    var e = planLayers[c.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0, y: 0); l.zPosition = 1.45; popIn(l); return (l, "") }()
                    attach(e.layer, si)
                    let key = "\(j.planTotal)-\(j.planDone)"
                    if e.key != key {
                        let img = PlanArt.bridge(total: j.planTotal, done: j.planDone)
                        e.layer.contents = img
                        e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                        e.key = key
                    }
                    e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 2)
                    planLayers[c.id] = e
                }
            }
            if let pct = j.contextPct, let (si, pt) = local(c.pos + Vec2(-c.facing * c.size.x * 0.28, c.species.headTop * 0.42)) {
                packs.insert(c.id)
                let level = min(4, pct / 22)
                var e = packLayers[c.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0.5); l.zPosition = 1.05; return (l, -1) }()
                attach(e.layer, si)
                if e.level != level {
                    let img = PackLevelCache.image(level)
                    e.layer.contents = img
                    e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                    if e.level >= 0 { boing(e.layer, amount: 0.15) }
                    e.level = level
                }
                e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
                packLayers[c.id] = e
            }
        }
        for (id, e) in planLayers where !alive.contains(id) { fade(e.layer, to: 0, remove: true); planLayers[id] = nil }
        for (id, e) in packLayers where !packs.contains(id) { e.layer.removeFromSuperlayer(); packLayers[id] = nil }
    }

    func handle(_ events: [ClaudePlanEvent]) {
        for e in events {
            switch e {
            case .planSet(let w, let total):
                if total > 0 { overlay.showBubble("The plan: \(total) step\(total == 1 ? "" : "s")", on: w, seconds: 2.5) }
            case .stepDone(let w, let k):
                guard let c = world.creatures.first(where: { $0.id == w }), let p = plankPoint(c, k), let (si, pt) = local(p) else { continue }
                overlay.burst([Effects.dust, Effects.sparkle], si: si, at: pt, count: 4, dx: -10...10, dy: 0...18, duration: 0.6)
            case .planComplete(let w):
                guard let c = world.creatures.first(where: { $0.id == w }), let j = c.job else { continue }
                for k in 0..<j.planTotal {
                    if let p = plankPoint(c, k), let (si, pt) = local(p) {
                        overlay.burst([Effects.star], si: si, at: pt, count: 1, dx: -4...4, dy: 6...30, duration: 0.9, delay: Double(k) * 0.05)
                    }
                }
                overlay.showBubble("Every step done! ✓", on: w, seconds: 3)
            case .contextFilling(let w, let pct):
                overlay.showBubble("My pack's \(pct)% full… Claude may compact soon", on: w, seconds: 5)
            case .unpacked(let w):
                // Out of the rucksack it all comes (a little puff of leaves and notes), and it's light again.
                if let c = world.creatures.first(where: { $0.id == w }), let (si, pt) = local(c.pos + Vec2(-c.facing * c.size.x * 0.28, c.species.headTop * 0.5)) {
                    overlay.burst([Effects.leaf, Effects.leaf2, ToolPropArt.image("list")!, Effects.sparkle], si: si, at: pt, count: 8, dx: -40...40, dy: 6...40, duration: 1.0, stagger: 0.06)
                }
                overlay.showBubble(["Ahh, lighter!", "Unpacked. Much better.", "*stretch*"].randomElement()!, on: w, seconds: 2.4)
            case .knocked(let w):
                // Tap tap on the glass: two small rings where it's standing.
                if let c = world.creatures.first(where: { $0.id == w }), let (si, pt) = local(c.pos + Vec2(c.facing * c.size.x * 0.4, 6)) {
                    for k in 0..<2 { overlay.burst([Effects.sparkle], si: si, at: pt, count: 1, dx: -2...2, dy: 0...4, duration: 0.5, delay: Double(k) * 0.35) }
                }
                overlay.showBubble("tap tap… Claude's still waiting for you", on: w, seconds: 3.5)
            case .goodbye(let w):
                overlay.showBubble(["Bye for now!", "Good session. Off home!", "See you next time."].randomElement()!, on: w, seconds: 2.5)
            }
        }
    }

    /// Water falling from the spout of the can a Gremlet is holding onto the ground at `pt` (it brings its own can, so
    /// none is drawn here), once it has tipped it.
    private func pour(_ si: Int, _ pt: CGPoint) {
        overlay.burst([Effects.rain], si: si, at: CGPoint(x: pt.x, y: pt.y + 16), count: 8, dx: -5...5, dy: -16 ... -8, duration: 0.45, delay: 0.35, stagger: 0.17)
    }

    func handle(_ events: [MossEvent]) {
        for e in events {
            switch e {
            case .planted(let id, let by):
                if let p = world.mossPatches.first(where: { $0.id == id }), let b = world.bed(p.windowID), let (si, pt) = local(Vec2(b.minX + p.offset, b.y)) {
                    overlay.burst([Effects.leaf, Effects.sparkle], si: si, at: pt, count: 6, dx: -24...24, dy: 0...24, duration: 0.8)
                }
                overlay.showBubble(["A little moss here…", "Grow, little tuft!", "Planting!"].randomElement()!, on: by, seconds: 1.8)
            case .tended(let id, let by):
                if let p = world.mossPatches.first(where: { $0.id == id }), let b = world.bed(p.windowID), let (si, pt) = local(Vec2(b.minX + p.offset, b.y)) { pour(si, pt); freshen(p.windowID, p.offset) }
                _ = by
            case .padBuilt(let id, let by):
                if let p = world.mossPads.first(where: { $0.id == id }), let v = world.mossVines.first(where: { $0.key == p.vine }), let (si, pt) = local(Vec2(v.x, v.bottom + p.height)) {
                    overlay.burst([Effects.leaf, Effects.leaf2, Effects.sparkle], si: si, at: pt, count: 10, dx: -40...40, dy: -10...30, duration: 1.0, stagger: 0.03)
                }
                overlay.showBubble(["Woven it!", "A platform!", "Comfy."].randomElement()!, on: by, seconds: 1.8)
            case .padLost(let p):
                if let (si, pt) = local(p) { overlay.burst([Effects.leaf, Effects.dust], si: si, at: pt, count: 6, dx: -20...20, dy: -60 ... -10, duration: 0.8) }
            case .climbing:
                break
            case .tree(let chore, let project, let by):
                if project.isEmpty { BonsaiRenderer.sayUp(chore, by, overlay) } else { overlay.bonsaiFX.play(chore, project: project, by: by) }
            case .pruned(let p, let by):
                // Snip! A clump of moss tumbles off the end.
                if let (si, pt) = local(p) {
                    overlay.burst([Effects.leaf, Effects.leaf2, Effects.leaf], si: si, at: pt, count: 9, dx: -24...24, dy: -90 ... -20, duration: 1.1, stagger: 0.03)
                }
                overlay.showBubble(["Snip!", "There, tidy.", "Not too long now."].randomElement()!, on: by, seconds: 1.6)
            case .sliding(let by):
                if let c = world.creatures.first(where: { $0.id == by }), let (si, pt) = local(c.pos + Vec2(0, c.size.y)) {
                    overlay.burst([Effects.leaf, Effects.leaf2], si: si, at: pt, count: 4, dx: -12...12, dy: -40 ... 0, duration: 0.8)
                }
                if Int.random(in: 0..<2) == 0 { overlay.showBubble(["Wheee!", "Weee!"].randomElement()!, on: by, seconds: 1.2) }
            case .watered(let p, let by):
                // A little shower from the can in its hand; the moss perks up.
                if let (si, pt) = local(p) { pour(si, pt) }
                if let top = world.topEdges.first(where: { abs($0.y - p.y) < 3 && $0.supports(x: p.x) }), let b = world.bed(top.ownerID) { freshen(top.ownerID, p.x - b.minX) }
                else if let i = world.screens.firstIndex(where: { p.x >= $0.minX && p.x < $0.maxX && abs($0.minY - p.y) < 3 }) { freshen(-1 - i, p.x - world.screens[i].minX) }
                if world.mossThirsty || Int.random(in: 0..<4) == 0 { overlay.showBubble(["There you go.", "Drink up, moss!", "So thirsty…"].randomElement()!, on: by, seconds: 1.6) }
            case .trimmed(let p, let by):
                // Snip snip: clippings tumble off the edge.
                if let (si, pt) = local(p) {
                    overlay.burst([Effects.leaf, Effects.leaf2], si: si, at: CGPoint(x: pt.x, y: pt.y + 6), count: 7, dx: -30...30, dy: -50 ... 10, duration: 0.9, stagger: 0.04)
                }
                if Int.random(in: 0..<3) == 0 { overlay.showBubble(["Snip snip!", "Tidy.", "Just a trim."].randomElement()!, on: by, seconds: 1.6) }
            }
        }
    }

    func handle(_ events: [SproutEvent]) {
        for e in events {
            switch e {
            case .sprouted(let p):
                if let (si, pt) = local(p) { overlay.burst([Effects.leaf, Effects.sparkle], si: si, at: pt, count: 3, dx: -10...10, dy: 4...18, duration: 0.6) }
            case .watered(let p, _):
                if let (si, pt) = local(p) { pour(si, pt) }
            case .picked(let kind, let p, let by):
                if let (si, pt) = local(p) { overlay.burst([Effects.leaf, Effects.sparkle], si: si, at: pt, count: 4, dx: -14...14, dy: 4...24, duration: 0.7) }
                if Int.random(in: 0..<2) == 0 {
                    overlay.showBubble((kind == .daisy ? ["A daisy!", "So pretty.", "For you…"] : ["Ooh, a mushroom!", "Look what I found!", "A good one."]).randomElement()!, on: by, seconds: 1.6)
                }
            case .gave(_, let from, let to):
                if let c = world.creatures.first(where: { $0.id == to }), let (si, pt) = local(c.pos + Vec2(0, c.size.y)) {
                    overlay.burst([Effects.heart], si: si, at: pt, count: 2, dx: -10...10, dy: 6...24, duration: 1.0, stagger: 0.15)
                }
                if Int.random(in: 0..<2) == 0 { overlay.showBubble(["For you!", "Here!", "I picked this."].randomElement()!, on: from, seconds: 1.5) }
            case .ate(let p, let by):
                if let (si, pt) = local(p + Vec2(0, 20)) { overlay.burst([Effects.heart, Effects.sparkle], si: si, at: pt, count: 2, dx: -8...8, dy: 8...22, duration: 0.8) }
                if Int.random(in: 0..<2) == 0 { overlay.showBubble(["Yum!", "Berries!", "Mm, sweet."].randomElement()!, on: by, seconds: 1.4) }
            case .seedsBlown(let p, let dir, let by):
                // The clock comes apart and the seeds float off on the breeze.
                if let (si, pt) = local(p + Vec2(0, 24)) {
                    let dx = dir > 0 ? 60.0...220.0 : -220.0 ... -60.0
                    overlay.burst([SproutArt.seed], si: si, at: pt, count: 10, dx: dx, dy: 20...120, duration: 2.6, stagger: 0.06)
                }
                if let by, Int.random(in: 0..<2) == 0 { overlay.showBubble(["Fwoo!", "Make a wish!", "Fly, little seeds!"].randomElement()!, on: by, seconds: 1.6) }
            case .seedLanded(let p):
                if let (si, pt) = local(p) {
                    overlay.burst([SproutArt.seed], si: si, at: CGPoint(x: pt.x, y: pt.y + 40), count: 1, dx: -4...4, dy: -40 ... -30, duration: 1.0)
                    overlay.burst([Effects.leaf, Effects.sparkle], si: si, at: pt, count: 4, dx: -14...14, dy: 2...16, duration: 0.7, stagger: 0.8)
                }
            case .wilted(let p):
                if let (si, pt) = local(p) { overlay.burst([Effects.leaf2], si: si, at: pt, count: 3, dx: -14...14, dy: -20...6, duration: 0.8) }
            case .caughtFirefly(let p, let by):
                if let (si, pt) = local(p) { overlay.burst([Effects.sparkle], si: si, at: pt, count: 4, dx: -12...12, dy: 4...26, duration: 0.9, stagger: 0.08) }
                overlay.showBubble(["Got one!", "So glowy…", "Off you go, little light."].randomElement()!, on: by, seconds: 1.8)
            case .poofed(let from, let to):
                if let (si, pt) = local(from + Vec2(0, 20)) { overlay.burst([Effects.leaf, Effects.leaf2], si: si, at: pt, count: 5, dx: -20...20, dy: -10...20, duration: 0.6) }
                if let (si, pt) = local(to + Vec2(0, 16)) { overlay.burst([Effects.sparkle, Effects.leaf], si: si, at: pt, count: 4, dx: -14...14, dy: 0...20, duration: 0.6) }
            case .missedFirefly(let by):
                if Int.random(in: 0..<3) == 0 { overlay.showBubble(["Almost!", "Hee!", "Come back!"].randomElement()!, on: by, seconds: 1.2) }
            case .boxed(let p, let by):
                if let (si, pt) = local(p) { overlay.burst([Effects.sparkle, Effects.heart], si: si, at: pt, count: 3, dx: -10...10, dy: 4...20, duration: 0.8, stagger: 0.1) }
                if Int.random(in: 0..<2) == 0 { overlay.showBubble(["For the window box!", "There. Pretty.", "Home sweet home."].randomElement()!, on: by, seconds: 1.6) }
            }
        }
    }

    func handle(_ events: [TeamEvent]) {
        func at(_ id: Int, _ up: Double = 1) -> (Int, CGPoint)? {
            guard let c = world.creatures.first(where: { $0.id == id }) else { return nil }
            return local(c.pos + Vec2(0, c.size.y * up))
        }
        for e in events {
            switch e {
            case .boostStarted(let climber, let helper):
                overlay.showBubble(["Give me a boost?", "Little help?", "Lift me up?"].randomElement()!, on: climber, seconds: 2.2)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.overlay.showBubble(["On it!", "I got you.", "Hop on!"].randomElement()!, on: helper, seconds: 2) }
            case .heave(let climber, let helper):
                overlay.showBubble("Hup!", on: helper, seconds: 1.2)
                if let (si, pt) = at(climber, 0.2) { overlay.burst([Effects.dust, Effects.smallStar], si: si, at: pt, count: 6, dx: -24...24, dy: -6...20, duration: 0.6) }
            case .boostDone(let climber, let helper):
                if let (si, pt) = at(climber) { overlay.burst([Effects.heart, Effects.sparkle], si: si, at: pt, count: 5, dx: -20...20, dy: 10...40, duration: 1.0) }
                overlay.showBubble(["Thanks!", "Made it! Thank you!", "Teamwork!"].randomElement()!, on: climber, seconds: 2.2)
                _ = helper
            case .boostFailed:
                break
            case .danced(let id):
                if let (si, pt) = at(id, 1.1) { overlay.burst([Effects.note, Effects.sparkle], si: si, at: pt, count: 5, dx: -24...24, dy: 6...36, duration: 1.0) }
                overlay.showBubble(["♪ I love this one!", "♫ ♪", "Dance break! ♪"].randomElement()!, on: id, seconds: 2.0)
            case .posed(let ids):
                for id in ids {
                    if let (si, pt) = at(id, 1.1) { overlay.burst([Effects.sparkle, Effects.smallStar], si: si, at: pt, count: 3, dx: -20...20, dy: 4...24, duration: 0.7) }
                }
                if let first = ids.randomElement() { overlay.showBubble(["Cheese!", "Get my good side!", "📸 ✌️", "Ready!"].randomElement()!, on: first, seconds: 2.2) }
            case .signUp(let id, let s):
                let text: String = {
                    switch s {
                    case .battery: return "Battery's getting low! 🔋"
                    case .noSignal: return "No internet… 📡"
                    case .meeting: return overlay.meetingTitle.map { "\($0) in 5 min! ⏰" } ?? "Meeting in 5 min! ⏰"
                    case .bedtime: return ["It's getting late… 🌙", "Bedtime soon? 🌙", "We're sleepy… are you? 🌙"].randomElement()!
                    case .hungry: return ["Snack time? 🍓 (right-click me)", "Got a berry? 🍓", "Tummy's rumbling… 🍓"].randomElement()!
                    case .waiting: return ["I'll keep your plant safe till you're back 🌱", "Waiting for you… 🌱", "Your seedling misses you 🌱"].randomElement()!
                    }
                }()
                overlay.showBubble(text, on: id, seconds: s == .meeting ? 4.5 : 3)
            case .signDown(let id, let s, let cheer):
                if cheer {
                    let text: String = {
                        switch s {
                        case .battery: return "Ahh, power! ⚡"
                        case .noSignal: return "We're back online!"
                        case .hungry: return ["Yum! Thank you! 🍓", "Mmm, berries!", "So good! 💚"].randomElement()!
                        case .waiting: return ["Welcome back! Let's grow 🌱", "There you are! 🌱"].randomElement()!
                        default: return "Okay!"
                        }
                    }()
                    overlay.showBubble(text, on: id, seconds: 2.4)
                }
                if cheer, let (si, pt) = at(id) { overlay.burst([Effects.sparkle, Effects.star], si: si, at: pt, count: 6, dx: -24...24, dy: 10...40, duration: 0.9) }
            }
        }
    }

    func handle(_ events: [ExpeditionEvent]) {
        for e in events {
            switch e {
            case .started(let by, let goal, _):
                if case .treasure = goal { overlay.showBubble(["Treasure! Back soon.", "Ooh, a chest. Mine!", "Off to get it!"].randomElement()!, on: by, seconds: 2.5) }
                else { overlay.showBubble(["To the top!", "Summit time.", "Going up!"].randomElement()!, on: by, seconds: 2.5) }
                showRoute(of: by)
            case .legDone:
                break
            case .gaveUp(let by):
                overlay.showBubble("Hmph. Another day.", on: by, seconds: 2)
            case .chestAppeared(let id):
                if let ch = world.chests.first(where: { $0.id == id }), let (si, pt) = local(ch.pos + Vec2(0, 14)) {
                    overlay.burst([Effects.sparkle, Effects.star], si: si, at: pt, count: 8, dx: -30...30, dy: 0...40, duration: 1.2, stagger: 0.05)
                }
            case .chestTaken(_, let by):
                if let c = world.creatures.first(where: { $0.id == by }), let (si, pt) = local(c.pos + Vec2(0, c.size.y)) {
                    overlay.burst([Effects.sparkle, Effects.smallStar], si: si, at: pt, count: 5, dx: -20...20, dy: 10...40, duration: 0.8)
                }
                overlay.showBubble("Got it!", on: by, seconds: 1.8)
            case .chestDropped:
                break
            case .chestOpened(_, let by, let gem):
                if let c = world.creatures.first(where: { $0.id == by }), let (si, pt) = local(c.pos + Vec2(0, c.size.y)) {
                    overlay.burst([AdventureArt.gem(gem), Effects.sparkle, Effects.star], si: si, at: pt, count: 12, dx: -50...50, dy: 10...80, duration: 1.6, stagger: 0.04)
                }
                overlay.showBubble(gem == .starstone ? "A starstone! ✨" : "\(gem.name == "Amber" || gem == .amethyst || gem == .emerald ? "An" : "A") \(gem.name.lowercased())!", on: by, seconds: 3.5)
            case .summit(let by, _):
                if let c = world.creatures.first(where: { $0.id == by }), let (si, pt) = local(c.pos + Vec2(0, c.size.y)) {
                    overlay.burst([Effects.star, Effects.sparkle, Effects.smallStar], si: si, at: pt, count: 14, dx: -60...60, dy: 10...90, duration: 1.6, stagger: 0.04)
                }
                overlay.showBubble(["Made it to the top!", "Highest point. Claimed.", "What a view."].randomElement()!, on: by, seconds: 3.5)
            case .flagLost:
                break
            case .zipMade(let id):
                if let z = world.allZiplines.first(where: { $0.id == id }), let (si, pt) = local(z.top) {
                    overlay.burst([Effects.sparkle], si: si, at: pt, count: 3, dx: -10...10, dy: -4...10, duration: 0.4)
                }
            case .zipped(let by, _):
                overlay.showBubble("Wheee!", on: by, seconds: 1.4)
            case .zipLost:
                break
            }
        }
    }

    /// The doorway to a linked screen: a soft glow and a dashed line at the edge of the main screen's floor.
    private func renderDoor() {
        guard let d = world.door, let floor = world.groveFloor, let (si, pt) = local(Vec2(d > 0 ? floor.maxX : floor.minX, floor.minY)) else {
            if let e = doorLayer { e.glow.removeFromSuperlayer(); e.line.removeFromSuperlayer(); doorLayer = nil }
            return
        }
        var e = doorLayer ?? {
            let glow = CAGradientLayer()
            glow.colors = [NSColor(red: 0.66, green: 0.55, blue: 0.92, alpha: 0).cgColor, NSColor(red: 0.66, green: 0.55, blue: 0.92, alpha: 0.5).cgColor]
            glow.startPoint = CGPoint(x: 0.5, y: 1); glow.endPoint = CGPoint(x: 0.5, y: 0)
            glow.bounds = CGRect(x: 0, y: 0, width: 26, height: 150); glow.zPosition = -6
            let line = CAShapeLayer()
            line.strokeColor = NSColor(red: 0.66, green: 0.55, blue: 0.92, alpha: 1).cgColor
            line.lineWidth = 3; line.lineDashPattern = [8, 6]; line.fillColor = nil; line.zPosition = -5.9
            let p = CGMutablePath(); p.move(to: CGPoint(x: 0, y: 20)); p.addLine(to: CGPoint(x: 0, y: 150)); line.path = p
            let dash = CABasicAnimation(keyPath: "lineDashPhase"); dash.fromValue = 0; dash.toValue = -14; dash.duration = 0.5; dash.repeatCount = .infinity
            line.play(dash, forKey: "dash")
            return (glow, line, d)
        }()
        attach(e.glow, si); attach(e.line, si)
        e.glow.anchorPoint = CGPoint(x: d > 0 ? 1 : 0, y: 0)
        e.glow.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
        e.line.position = CGPoint(x: (pt.x - d * 3).rounded(), y: pt.y.rounded())
        e.side = d
        doorLayer = e
    }

    /// The plan, drawn for a few seconds when an expedition sets out: a dotted line from the Gremlet through every
    /// leg to the goal, so you can see the route it worked out across your windows before it takes it.
    private func showRoute(of id: Int) {
        guard let c = world.creatures.first(where: { $0.id == id }), let ex = c.expedition, !ex.legs.isEmpty,
              let (si, start) = local(c.pos + Vec2(0, c.size.y * 0.5)) else { return }
        let o = screens[si].frame.origin
        let path = CGMutablePath()
        path.move(to: start)
        var last = c.pos
        for leg in ex.legs {
            let a = Vec2(leg.actX.clamped(leg.from.minX, leg.from.maxX), leg.from.y + 24)
            let tx = leg.method == .walk || leg.method == .drop ? leg.actX : (leg.from.minX + leg.from.maxX) / 2 > (leg.to.minX + leg.to.maxX) / 2 ? leg.to.maxX - 30 : leg.to.minX + 30
            let b = Vec2(tx.clamped(leg.to.minX + 10, leg.to.maxX - 10), leg.to.y + 24)
            path.addLine(to: CGPoint(x: a.x - o.x, y: a.y - o.y))
            // Arcs for the airborne moves, straight runs for the rest.
            switch leg.method {
            case .jump, .grapple, .glide, .zip, .drop:
                let lift: Double = leg.method == .drop || leg.method == .glide || leg.method == .zip ? 20 : max(60, (b.y - a.y) * 0.5 + 40)
                path.addQuadCurve(to: CGPoint(x: b.x - o.x, y: b.y - o.y), control: CGPoint(x: (a.x + b.x) / 2 - o.x, y: max(a.y, b.y) + lift - o.y))
            default:
                path.addLine(to: CGPoint(x: b.x - o.x, y: b.y - o.y))
            }
            last = b
        }
        _ = last
        let l = routeLayers[id]?.line ?? {
            let l = CAShapeLayer()
            l.fillColor = nil; l.lineWidth = 2.5; l.lineCap = .round; l.lineJoin = .round
            l.lineDashPattern = [1, 9]; l.zPosition = 25
            l.actions = ["path": NSNull(), "opacity": NSNull()]
            let flow = CABasicAnimation(keyPath: "lineDashPhase"); flow.fromValue = 0; flow.toValue = -10; flow.duration = 0.6; flow.repeatCount = .infinity
            l.play(flow, forKey: "flow")
            return l
        }()
        l.strokeColor = NSColor(red: 1, green: 0.93, blue: 0.6, alpha: 0.95).cgColor
        l.shadowColor = NSColor(red: 0.2, green: 0.15, blue: 0.1, alpha: 1).cgColor; l.shadowRadius = 2; l.shadowOpacity = 0.8; l.shadowOffset = .zero
        l.path = path
        l.opacity = 1
        attach(l, si)
        routeLayers[id] = (l, CACurrentMediaTime() + 4.5)
    }

    private func renderRoutes() {
        let now = CACurrentMediaTime()
        for (id, e) in routeLayers {
            let left = e.until - now
            if left <= 0 { e.line.removeFromSuperlayer(); routeLayers[id] = nil; continue }
            e.line.opacity = Float(min(1, left / 1.2))
        }
    }

    // MARK: Overgrowth

    /// Moss over everything, by how long Claude has been working (`World.mossMinutes`):
    /// from 10 minutes, carpets creep in from the ends of every window top; from 40, strands hang down window sides
    /// and vines climb the screen's side edges; from 90, the carpets meet in the middle and flower; from 150, moss
    /// fringes the bottom of the menu bar and the floor; at 300 everything is covered.
    private func renderMoss() {
        // Every frame while anything moves, so moss stays glued to a window being dragged (images are only redrawn when
        // they change); ten times a second when it's all standing still.
        let now = CACurrentMediaTime()
        if now - lastMoss < 0.1, fresh.isEmpty, mossWindows == world.windows, windowSway.values.allSatisfy({ abs($0) < 0.002 }) { return }
        mossWindows = world.windows
        let dt = min(0.1, max(0.001, now - lastMoss))
        lastMoss = now
        let m = world.mossMinutes
        // How each window is moving: strands swing the other way and settle back; a quick drag shakes bits loose.
        var moved: [Int: Vec2] = [:]
        for (id, r) in world.windows {
            let p = Vec2(r.minX, r.maxY)
            if let q = windowPrev[id] { moved[id] = p - q }
            windowPrev[id] = p
            let v = (moved[id]?.x ?? 0) / dt
            let target = (-v * 0.0006).clamped(-0.45, 0.45)
            let s = windowSway[id] ?? 0
            windowSway[id] = s + (target - s) * min(1, dt * 9)
        }
        for id in windowPrev.keys where world.windows[id] == nil { windowPrev[id] = nil; windowSway[id] = nil }
        var alive = Set<String>()
        let night = world.isNight
        let winter = [12, 1, 2].contains(world.month)
        func place(_ key: String, _ si: Int, at p: CGPoint, anchor: CGPoint, flip: Bool = false, rotate: Double = 0, z: CGFloat = 1.3, lip: Int? = nil, imageKey: String, make: () -> CGImage) {
            alive.insert(key)
            var e = mossLayers[key] ?? {
                let l = pixelLayer(); l.zPosition = lip == nil ? z : Self.mossBehind
                let grow = CABasicAnimation(keyPath: "opacity"); grow.fromValue = 0; grow.toValue = 1; grow.duration = 1.2
                l.play(grow, forKey: "grow")
                return (l, "")
            }()
            attach(e.layer, si)
            if e.key != imageKey {
                let img = make()
                e.layer.contents = img
                e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                e.key = imageKey
            }
            e.layer.anchorPoint = anchor
            var t = CGAffineTransform(scaleX: flip ? -1 : 1, y: 1)
            if rotate != 0 { t = t.rotated(by: rotate) }
            e.layer.setAffineTransform(t)
            e.layer.position = CGPoint(x: p.x.rounded(), y: p.y.rounded())
            mossLayers[key] = e
            // What they walk on grows behind them, so it never hides a face; just its bottom rows (`lip`) are drawn
            // again in front, over their feet.
            guard let lip else { return }
            let front = key + "~"
            alive.insert(front)
            var f = mossLayers[front] ?? {
                let l = pixelLayer(); l.zPosition = 1.3
                let grow = CABasicAnimation(keyPath: "opacity"); grow.fromValue = 0; grow.toValue = 1; grow.duration = 1.2
                l.play(grow, forKey: "grow")
                return (l, "")
            }()
            attach(f.layer, si)
            if f.key != imageKey {
                let b = e.layer.bounds, rows = min(b.height, Double(lip) * artScale)
                f.layer.contents = e.layer.contents
                f.layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: rows / max(1, b.height))
                f.layer.bounds = CGRect(x: 0, y: 0, width: b.width, height: rows)
                f.key = imageKey
            }
            f.layer.anchorPoint = .zero
            f.layer.setAffineTransform(t)
            f.layer.position = e.layer.position
            mossLayers[front] = f
        }
        // Desktop widgets have big rounded corners: what grows there follows the curve.
        let round = WindowTracker.widgetCorner
        func drop(_ id: Int, _ x: Double) -> Double {
            guard world.widgetIDs.contains(id), let w = world.windows[id] else { return 0 }
            return MossArt.cornerDrop(min(x - w.minX, w.maxX - x), round)
        }
        // Widgets sit in rows: just a low trim of moss where there's another right above, so it doesn't grow over it.
        func tucked(_ id: Int, _ lo: Double, _ hi: Double, _ y: Double) -> Bool {
            world.widgetIDs.contains(id) && world.widgetIDs.contains { o in
                guard o != id, let w = world.windows[o] else { return false }
                return w.minY >= y - 1 && w.minY < y + 45 && w.minX < hi && w.maxX > lo
            }
        }
        if m >= 10 {
            // Window tops: carpets creeping in from both ends.
            // Spreads quicker and thicker than it used to: noticeable within the first hour.
            let reach = ((m - 10) / 55).clamped(0, 1)       // fraction of each half covered
            let density = ((m - 10) / 110).clamped(0, 1)
            var segIndex: [Int: Int] = [:]
            // Along each window's whole visible top, even right up under the menu bar where nobody walks.
            for s in world.topEdges.filter({ $0.width >= 40 }).sorted(by: { ($0.ownerID, $0.minX) < ($1.ownerID, $1.minX) }) {
                let seg = segIndex[s.ownerID, default: 0]; segIndex[s.ownerID] = seg + 1
                let half = s.width / 2 * max(0.12, reach)
                // A quick drag shakes a few bits of moss off the ends.
                if let d = moved[s.ownerID], d.length > 9, density > 0.15, now >= nextShed[s.ownerID] ?? 0, let (si, pt) = local(Vec2(s.minX + 10, s.y)) {
                    nextShed[s.ownerID] = now + 0.35
                    let ex = d.x > 0 ? pt.x : pt.x + s.width - 20
                    overlay.burst([Effects.leaf, Effects.leaf2], si: si, at: CGPoint(x: ex, y: pt.y), count: 2, dx: -20...20, dy: -60 ... -20, duration: 0.9)
                }
                // (Rounded up once the two halves are due to meet, or they'd leave a gap in the middle.)
                let px = max(4, Int((half / artScale / 4).rounded(reach >= 1 ? .up : .down)) * 4)
                let low = tucked(s.ownerID, s.minX, s.maxX, s.y), density = low ? min(density, 0.1) : density
                let dq = Int(density * 5) + (low ? 100 : 0)
                for (end, x, flip) in [("l", s.minX, false), ("r", s.maxX, true)] {
                    guard let (si, pt) = local(Vec2(x, s.y)) else { continue }
                    let seed = UInt64(abs(s.ownerID) &* 31 &+ (end == "l" ? 1 : 2))
                    // (Only at the widget's own corner, not where another window cuts its top short.)
                    let corner = world.widgetIDs.contains(s.ownerID) && world.windows[s.ownerID].map { abs((flip ? $0.maxX : $0.minX) - x) < 1 } == true ? round / artScale : 0
                    let below = corner > 0 ? Double(MossArt.cornerRows(corner)) : 0
                    place("w\(s.ownerID)-\(seg)-\(end)", si, at: CGPoint(x: pt.x, y: pt.y - (3 + below) * artScale), anchor: CGPoint(x: 0, y: 0), flip: flip, lip: 5 + Int(below),
                          imageKey: "\(px)-\(dq)-\(night)-\(world.mossThirsty)-\(winter)-\(corner > 0)") { MossArt.carpet(lengthPx: px, density: density, seed: seed, night: night, dry: world.mossThirsty, snow: winter, corner: corner) }
                }
            }
        }
        // Vines (the engine's, so what you see is what they climb): window strands hang down, edge vines climb up.
        for v in world.mossVines {
            var lpx = max(6, Int(v.length / artScale / 4) * 4)
            switch v.anchor {
            case .windowSide(let wid, _):
                // (From where a widget's side starts, under its rounded corner.)
                let under = world.widgetIDs.contains(wid) ? round * 0.7 : 0
                lpx = max(4, lpx - Int(under / artScale))
                guard let (si, pt) = local(Vec2(v.x, v.top - under)) else { continue }
                let seed = UInt64(v.key.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF })
                let swing: Double = { if case .windowSide(let wid, _) = v.anchor { return windowSway[wid] ?? 0 }; return 0 }()
                place("s\(v.key)", si, at: CGPoint(x: pt.x, y: pt.y + 4), anchor: CGPoint(x: 0.5, y: 1), rotate: swing, z: Self.mossBehind,   // (it hangs past the houses: never over a face)
                      imageKey: "\(lpx)-\(m >= 90)-\(under > 0)") { MossArt.strand(lengthPx: lpx, seed: seed, bloom: m >= 90, cap: under == 0) }
            case .screenEdge(let i, let side):
                guard let (si, pt) = local(Vec2(v.x - side * 6, v.bottom)) else { continue }
                place("v\(v.key)", si, at: pt, anchor: CGPoint(x: 0, y: 0.5), rotate: Double.pi / 2,
                      imageKey: "\(lpx)-\(Int((m / 60).rounded()))") { MossArt.carpet(lengthPx: lpx, density: (m / 300).clamped(0.1, 1), seed: UInt64(i * 7 + (side < 0 ? 1 : 2)), night: night, dry: world.mossThirsty, snow: winter) }
            }
        }
        // Bridges the moss has woven between windows.
        for b in world.mossBridges {
            guard let (si, pt) = local(Vec2(b.minX, b.y)) else { continue }
            let px = max(8, Int((b.maxX - b.minX) / artScale))
            place("br\(b.key)", si, at: CGPoint(x: pt.x, y: pt.y - 3 * artScale), anchor: CGPoint(x: 0, y: 0), lip: 5,
                  imageKey: "\(px)-\(night)") { MossArt.bridge(lengthPx: px, seed: UInt64(b.key.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }), night: night) }
        }
        // Platforms woven into the edge vines.
        for p in world.mossPads {
            guard let v = world.mossVines.first(where: { $0.key == p.vine }), case .screenEdge(_, let side) = v.anchor else { continue }
            let lo = side < 0 ? v.x - 8 : v.x + 8 - MossPad.width
            guard let (si, pt) = local(Vec2(lo, v.bottom + p.height)) else { continue }
            place("pad\(p.id)", si, at: CGPoint(x: pt.x, y: pt.y - 6 * artScale), anchor: CGPoint(x: 0, y: 0), imageKey: "\(night)") { MossArt.pad(seed: UInt64(p.id), night: night) }
        }
        // Tufts the Gremlets planted along window tops.
        for p in world.mossPatches {
            guard let b = world.bed(p.windowID), let top = world.bedSurface(p.windowID, at: b.minX + p.offset) else { continue }
            // On a widget it keeps to the flat part of the top.
            let inset = world.widgetIDs.contains(p.windowID) ? round * 0.6 : 0
            let x0 = (b.minX + p.offset - p.width / 2).clamped(top.minX + inset, max(top.minX + inset, top.maxX - 10 - inset))
            let px = max(6, Int(min(p.width, top.maxX - inset - x0) / artScale / 3) * 3)
            let low = tucked(p.windowID, x0, x0 + Double(px) * artScale, top.y)
            guard let (si, pt) = local(Vec2(x0, top.y)) else { continue }
            let dq = Int(p.size * 4)
            place("p\(p.id)", si, at: CGPoint(x: pt.x, y: pt.y - 3 * artScale), anchor: CGPoint(x: 0, y: 0), lip: 5,
                  imageKey: "\(px)-\(dq)-\(night)-\(world.mossThirsty)-\(winter)-\(world.testMood > 0.3)-\(low)") { MossArt.carpet(lengthPx: px, density: low ? 0.1 : min(1, 0.3 + p.size * 0.7 + max(0, world.testMood) * 0.3), seed: UInt64(p.id &* 977), night: night, dry: world.mossThirsty, snow: winter) }
        }
        // Little things growing in the moss: daisies, mushrooms, berries, dandelions.
        for sp in world.sprouts {
            guard let b = world.bed(sp.windowID), let top = world.bedSurface(sp.windowID, at: b.minX + sp.offset),
                  let (si, pt) = local(Vec2(b.minX + sp.offset, top.y)) else { continue }
            place("s\(sp.id)", si, at: CGPoint(x: pt.x.rounded(), y: pt.y - 1 * artScale - drop(sp.windowID, b.minX + sp.offset)), anchor: CGPoint(x: 0.5, y: 0),
                  rotate: (windowSway[sp.windowID] ?? 0) * 0.5, z: Self.mossBehind + 0.01, imageKey: "\(sp.stage)-\(night)-\(sp.tint ?? 0)") { SproutArt.image(sp.kind, stage: sp.stage, night: night, tint: sp.tint) }
        }
        // Screens: moss along the bottom of the screen (just above the Dock), creeping in from both corners as the
        // moss grows.
        for (i, scr) in world.screens.enumerated() {
            // (No moss hanging from the menu bar: it wasn't growing on anything.)
            for (k, span) in world.floorMoss(i).enumerated() {
                let fpx = max(8, Int((span.hi - span.lo) / artScale / 4) * 4)
                let density = ((m - 15) / 200).clamped(0.35, 1)
                if let (si, pt) = local(Vec2(k == 0 ? span.lo : span.hi - Double(fpx) * artScale, scr.minY)) {
                    place("floor\(i)-\(k)", si, at: CGPoint(x: pt.x, y: pt.y - 3 * artScale), anchor: CGPoint(x: 0, y: 0), lip: 5,
                          imageKey: "\(fpx)-\(Int(density * 4))-\(night)-\(world.mossThirsty)-\(winter)") { MossArt.carpet(lengthPx: fpx, density: density, seed: UInt64(i * 2 + k + 60), night: night, dry: world.mossThirsty, snow: winter, taperLeft: k == 1, taperRight: k == 0) }
                }
            }
        }
        // What's just been watered: a new shoot, and the moss round it a shade lighter.
        fresh.removeAll { now - $0.from > Self.freshFor || world.bed($0.window) == nil }
        for (i, f) in fresh.enumerated() where now >= f.from {
            guard let b = world.bed(f.window), let top = world.bedSurface(f.window, at: b.minX + f.offset), let (si, pt) = local(Vec2(b.minX + f.offset, top.y)) else { continue }
            place("f\(f.id)", si, at: CGPoint(x: pt.x, y: pt.y - 1 * artScale - drop(f.window, b.minX + f.offset)), anchor: CGPoint(x: 0.5, y: 0), z: Self.mossBehind + 0.01, imageKey: "shoot") { Self.shoot }
            if !f.popped, let l = mossLayers["f\(f.id)"]?.layer {
                fresh[i].popped = true
                let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.1, 1.2, 1]; pop.keyTimes = [0, 0.65, 1]; pop.duration = 0.3
                l.play(pop, forKey: "shoot")
            }
        }
        lightFresh(now)
        for (k, e) in mossLayers where !alive.contains(k) { fade(e.layer, to: 0, remove: true); mossLayers[k] = nil }
    }

    private static let shoot = Effects.pixels([
        ".kk...kk.",
        "kllk.kllk",
        "kgllklgmk",
        ".kggdgmk.",
        "..kkdkk..",
        "...kdk...",
        "...kdk...",
        "...kdk...",
        "...kdk...",
        "...kdk...",
        "...kdk...",
    ], ["k": 0x2F6B2C, "g": 0x7FCB45, "m": 0x5FAE3A, "l": 0xC4EE70, "d": 0x6DB83F])

    private func freshen(_ window: Int, _ offset: Double) {
        let now = CACurrentMediaTime() + 0.6   // as the water lands
        if let i = fresh.firstIndex(where: { $0.window == window && abs($0.offset - offset) < Self.freshHalf }) {
            if now - fresh[i].from > 1 { fresh[i].from = now - 1.1 }   // (still fresh: it stays so for longer)
            return
        }
        nextFresh += 1
        fresh.append(Fresh(window: window, offset: offset, from: now, id: nextFresh))
        if fresh.count > 6 { fresh.removeFirst() }
    }

    /// A little lighter picture of just that stretch, laid over the carpets and tufts there. Made once, when it's
    /// watered (and again only if the moss itself changes), so the big moss pictures are never redrawn for it.
    private func lightFresh(_ now: CFTimeInterval) {
        var used = Set<String>()
        for f in fresh where now >= f.from {
            guard let b = world.bed(f.window), let top = world.bedSurface(f.window, at: b.minX + f.offset), let (_, pt) = local(Vec2(b.minX + f.offset, top.y)) else { continue }
            let glow = Float(min(1, (now - f.from) / 0.5, (Self.freshFor - (now - f.from)) / 4))
            for (k, e) in mossLayers where k.hasPrefix(f.window >= 0 ? "w\(f.window)-" : "floor\(-1 - f.window)-") || k.hasPrefix("p") && !k.hasPrefix("pad") {
                let r = e.layer.frame, flip = e.layer.affineTransform().a < 0
                guard r.minX < pt.x + Self.freshHalf, r.maxX > pt.x - Self.freshHalf, abs(r.minY - pt.y) < 40, let whole = e.layer.contents else { continue }
                let img = whole as! CGImage, w = Int(2 * Self.freshHalf / artScale)
                let mid = Int((flip ? r.maxX - pt.x : pt.x - r.minX) / artScale), x = mid - w / 2
                let rows = Int((e.layer.bounds.height / artScale).rounded())
                let name = "\(f.id) \(k)", key = "\(e.key) \(x) \(rows)"
                used.insert(name)
                var g = freshLights[name] ?? { let l = pixelLayer(); l.anchorPoint = .zero; return (l, "") }()
                if g.key != key {
                    guard let light = Self.lighter(img, x: x, width: w, rows: rows) else { continue }
                    g.layer.contents = light
                    g.layer.bounds = CGRect(x: 0, y: 0, width: Double(w) * artScale, height: Double(rows) * artScale)
                    g.layer.position = CGPoint(x: Double(x) * artScale, y: 0)
                    g.key = key
                }
                if g.layer.superlayer !== e.layer { e.layer.addSublayer(g.layer) }
                if g.layer.opacity != glow { g.layer.opacity = glow }
                freshLights[name] = g
            }
        }
        for (k, g) in freshLights where !used.contains(k) { g.layer.removeFromSuperlayer(); freshLights[k] = nil }
    }

    /// The bottom `rows` of `width` columns of a moss picture as one light green, see-through towards the ends.
    private static func lighter(_ img: CGImage, x: Int, width: Int, rows: Int) -> CGImage? {
        guard width > 0, rows > 0, let ctx = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: -x, y: 0, width: img.width, height: img.height))
        ctx.setBlendMode(.sourceIn)
        for c in 0..<width {
            let edge = Double(min(c, width - 1 - c)) / Double(width) * 4
            ctx.setFillColor(CGColor(red: 0.66, green: 0.96, blue: 0.40, alpha: edge > 1 ? 0.42 : edge > 0.5 ? 0.28 : 0.14))
            ctx.fill(CGRect(x: c, y: 0, width: 1, height: rows))
        }
        return ctx.makeImage()
    }

    private func renderRopes() {
        var alive = Set<Int>()
        for c in world.creatures {
            guard let a = c.grapple, let (si, hand) = local(c.pos + Vec2(c.facing * c.size.x * 0.15, c.size.y * 0.6)) else { continue }
            alive.insert(c.id)
            let o = screens[si].frame.origin
            let anchor = CGPoint(x: a.x - o.x, y: a.y - o.y)
            let r = ropes[c.id] ?? {
                let line = CAShapeLayer()
                line.strokeColor = NSColor(red: 0.35, green: 0.62, blue: 0.28, alpha: 1).cgColor
                line.lineWidth = 2; line.fillColor = nil; line.zPosition = 20
                line.actions = ["path": NSNull()]
                let hook = pixelLayer(); hook.contents = BridgeArt.hook; hook.bounds = CGRect(x: 0, y: 0, width: 15, height: 12)
                hook.anchorPoint = CGPoint(x: 0.5, y: 0); hook.zPosition = 21
                return (line, hook)
            }()
            attach(r.line, si); attach(r.hook, si)
            let path = CGMutablePath()
            path.move(to: hand)
            // A little sag in the rope.
            let mid = CGPoint(x: (hand.x + anchor.x) / 2, y: (hand.y + anchor.y) / 2 - 10)
            path.addQuadCurve(to: anchor, control: mid)
            r.line.path = path
            r.hook.position = anchor
            ropes[c.id] = r
        }
        for (id, r) in ropes where !alive.contains(id) { r.line.removeFromSuperlayer(); r.hook.removeFromSuperlayer(); ropes[id] = nil }
    }

    func handle(_ events: [BuildEvent]) {
        for e in events {
            switch e {
            case .bridgeBlock(let p, _):
                if let (si, pt) = local(p) { overlay.burst([Effects.dust, Effects.smallStar], si: si, at: pt, count: 2, dx: -10...10, dy: -6...10, duration: 0.4) }
            case .bridgeDone(let id):
                if let b = world.bridges.first(where: { $0.id == id }), let (si, pt) = local(Vec2((b.minX + b.maxX) / 2, b.y + 10)) {
                    overlay.burst([Effects.sparkle, Effects.star], si: si, at: pt, count: 8, dx: -60...60, dy: 0...40, duration: 0.9, stagger: 0.03)
                }
            case .bridgeCrumbled(let lo, let hi, let y):
                var x = lo
                while x < hi {
                    if let (si, pt) = local(Vec2(x, y)) {
                        overlay.burst([BridgeArt.plank, Effects.dust], si: si, at: pt, count: 1, dx: -10...10, dy: -160 ... -60, duration: 0.9)
                    }
                    x += Bridge.blockWidth
                }
            case .grapple:
                break
            case .houseAdded:
                break
            }
        }
    }

    // MARK: Spectacles

    private func renderSpectacle() {
        guard let s = world.spectacle else {
            for (_, l) in shards { l.removeFromSuperlayer() }; shards.removeAll()
            return
        }
        renderShards(s)
    }

    private func renderShards(_ s: Spectacle) {
        var alive = Set<Int>()
        for sh in s.shards {
            alive.insert(sh.id)
            guard let (si, pt) = local(sh.pos + Vec2(0, 10)) else { continue }
            let l = shards[sh.id] ?? {
                let l = pixelLayer()
                l.contents = SkyArt.shard
                l.bounds = CGRect(x: 0, y: 0, width: 15, height: 15)
                l.zPosition = 40
                l.shadowColor = NSColor.yellow.cgColor; l.shadowRadius = 6; l.shadowOpacity = 0.9; l.shadowOffset = .zero
                let tw = CABasicAnimation(keyPath: "transform.scale")
                tw.fromValue = 0.8; tw.toValue = 1.25; tw.duration = 0.5; tw.autoreverses = true; tw.repeatCount = .infinity
                l.play(tw, forKey: "twinkle")
                shards[sh.id] = l
                return l
            }()
            attach(l, si)
            l.position = pt
        }
        for (id, l) in shards where !alive.contains(id) { l.removeFromSuperlayer(); shards[id] = nil }
    }

    private func renderBalls() {
        while balls.count < world.playBalls.count { balls.append(pixelLayer()) }
        for (i, l) in balls.enumerated() {
            guard i < world.playBalls.count, let (si, pt) = local(world.playBalls[i].pos) else { l.isHidden = true; continue }
            attach(l, si)
            l.contents = SkyArt.seedBall
            l.bounds = CGRect(x: 0, y: 0, width: 15, height: 15)
            l.position = pt
            l.zPosition = 30
            l.transform = CATransform3DMakeRotation(CGFloat(world.playBalls[i].age * 9), 0, 0, 1)
            l.isHidden = false
        }
    }

    func handle(_ events: [SpectacleEvent]) {
        for e in events {
            switch e {
            case .started(let k):
                if k == .festival { startEmitter(petals: true) }
                if k == .lanterns { releaseLanterns() }
            case .shardCollected(let p, _):
                if let (si, pt) = local(p + Vec2(0, 14)) {
                    overlay.burst([Effects.sparkle, Effects.star], si: si, at: pt, count: 6, dx: -26...26, dy: 10...50, duration: 0.9)
                    floatText("+✦", si: si, at: CGPoint(x: pt.x, y: pt.y + 26), color: .systemYellow, size: 16, rise: 30, duration: 1)
                }
            case .meteor(let from, let to):
                meteor(from, to)
            case .ended:
                stopEmitter()
            }
        }
    }

    func handleWorld(_ e: WorldEvent) {
        switch e {
        case .tossed(let id, _):
            spinning[id] = CACurrentMediaTime()
        case .highFive(let a, let b):
            guard let ca = world.creatures.first(where: { $0.id == a }), let cb = world.creatures.first(where: { $0.id == b }) else { return }
            let mid = (ca.pos + cb.pos) * 0.5 + Vec2(0, ca.size.y * 0.7)
            if let (si, pt) = local(mid) {
                overlay.burst([Effects.sparkle, Effects.star, Effects.smallStar], si: si, at: pt, count: 10, dx: -50...50, dy: -10...60, duration: 0.8)
                floatText("✋", si: si, at: CGPoint(x: pt.x, y: pt.y + 10), color: .systemPink, size: 22, rise: 24, duration: 0.8)
            }
        case .caught(let id):
            if let c = world.creatures.first(where: { $0.id == id }), let (si, pt) = local(c.pos + Vec2(0, c.size.y * 0.8)) {
                overlay.burst([Effects.smallStar], si: si, at: pt, count: 2, dx: -16...16, dy: 6...20, duration: 0.5)
            }
        default: break
        }
    }

    // MARK: Effects

    private func meteor(_ from: Vec2, _ to: Vec2) {
        guard let (si, a) = local(from) else { return }
        let o = screens[si].frame.origin
        let b = CGPoint(x: to.x - o.x, y: to.y - o.y)
        let l = CAGradientLayer()
        l.colors = [NSColor.white.cgColor, NSColor(red: 1, green: 0.9, blue: 0.5, alpha: 0.6).cgColor, NSColor.clear.cgColor]
        l.startPoint = CGPoint(x: 0, y: 0.5); l.endPoint = CGPoint(x: 1, y: 0.5)
        l.bounds = CGRect(x: 0, y: 0, width: 140, height: 4)
        l.cornerRadius = 2
        l.anchorPoint = CGPoint(x: 0, y: 0.5)
        l.zPosition = -10
        l.transform = CATransform3DMakeRotation(atan2(a.y - b.y, a.x - b.x), 0, 0, 1)
        l.shadowColor = NSColor.yellow.cgColor; l.shadowRadius = 5; l.shadowOpacity = 1; l.shadowOffset = .zero
        screens[si].root.addSublayer(l)
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: a); move.toValue = NSValue(point: b)
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.1, 0.7, 1]
        let g = CAAnimationGroup(); g.animations = [move, fade]; g.duration = Double.random(in: 0.6...1.0)
        g.isRemovedOnCompletion = false; g.fillMode = .forwards
        CATransaction.begin(); CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.play(g, forKey: "meteor")
        CATransaction.commit()
    }

    private func startEmitter(petals: Bool) {
        stopEmitter()
        guard let floor = world.groveFloor, let (si, _) = local(Vec2(floor.x + floor.w / 2, floor.y + floor.h / 2)) else { return }
        let size = screens[si].frame.size
        let e = CAEmitterLayer()
        // Only over the grove, low down: a gentle drift, not a takeover.
        e.emitterPosition = CGPoint(x: size.width / 2, y: 260)
        e.emitterSize = CGSize(width: size.width * 0.75, height: 1)
        e.emitterShape = .line
        e.zPosition = 85
        let images = petals ? [Effects.petal, Effects.leaf, Effects.sparkle] : [Effects.star, Effects.sparkle, Effects.smallStar]
        e.emitterCells = images.map { img in
            let c = CAEmitterCell()
            c.contents = img
            c.birthRate = petals ? 1.2 : 3
            c.lifetime = 7
            c.velocity = 25; c.velocityRange = 15
            c.emissionLongitude = -.pi / 2; c.emissionRange = 0.5
            c.yAcceleration = -30
            c.spin = 1.2; c.spinRange = 2.5
            c.scale = 3; c.scaleRange = 1
            c.magnificationFilter = CALayerContentsFilter.nearest.rawValue
            return c
        }
        attach(e, si)
        emitter = e
    }

    private func stopEmitter() {
        guard let e = emitter else { return }
        e.birthRate = 0
        emitter = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { e.removeFromSuperlayer() }
    }

    func fade(_ l: CALayer, to: Float, remove: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        CATransaction.setAnimationDuration(0.6)
        if remove { CATransaction.setCompletionBlock { l.removeFromSuperlayer() } }
        l.opacity = to
        CATransaction.commit()
    }

    /// The hanging houses, and the branches and platforms at the sides: all faint while your mouse is near.
    var seeThroughThings: [SeeThrough.Thing] {
        var out: [SeeThrough.Thing] = []
        if let n = notchLayers { out.append(.init(id: "houseHome", body: [n.house, n.hammock], with: [n.ropes] + [swingLayer].compactMap { $0 })) }
        for (id, e) in topStructureLayers { out.append(.init(id: "house\(id)", body: [e.art], with: [e.ropes])) }
        for (p, e) in podLayers { out.append(.init(id: "house-\(p)", body: [e.pod, e.branch], with: [e.rope])) }
        for (i, l) in cornerBranchLayers.enumerated() { out.append(.init(id: "corner\(i)", body: [l])) }
        for (i, l) in cornerStumpLayers.enumerated() { out.append(.init(id: "stump\(i)", body: [l])) }
        for (k, e) in mossLayers where k.hasPrefix("pad") { out.append(.init(id: k, body: [e.layer])) }
        return out
    }

    // MARK: Hit testing (for click-through)

    /// The hanging houses on screen right now, and what they hang by.
    var houseLayers: [CALayer] {
        var out: [CALayer] = notchLayers.map { [$0.house, $0.ropes] } ?? []
        for e in topStructureLayers.values where e.art is HouseLayer { out += [e.art, e.ropes] }
        return out
    }
    /// The hanging house under a point (its picture in global points), if any.
    func hangingHouse(at p: CGPoint) -> CGRect? {
        for l in houseLayers {
            guard let h = l as? HouseLayer, !h.isHidden, let root = h.superlayer, let s = overlay.screenFrame(root: root) else { continue }
            let f = h.frame.offsetBy(dx: s.minX, dy: s.minY)
            if f.contains(p), h.covers(CGPoint(x: p.x - f.minX, y: p.y - f.minY)) { return f }
        }
        return nil
    }
    func nodHouse(at r: CGRect) {
        for case let h as HouseLayer in houseLayers {
            guard let root = h.superlayer, let s = overlay.screenFrame(root: root), h.frame.offsetBy(dx: s.minX, dy: s.minY) == r else { continue }
            let a = CAKeyframeAnimation(keyPath: "transform.translation.y"); a.values = [0, -4, 2, -1, 0]; a.duration = 0.4
            h.play(a, forKey: "nod")
        }
    }
    /// While Gremlets is off: just the houses, where they belong, with their lights out.
    func housesOnly() {
        renderNotch(); renderTopStructures()
        for case let h as HouseLayer in houseLayers { h.lightsOut() }
    }

    /// The village house under a point, if any.
    func house(at p: Vec2) -> Int? {
        guard let floor = world.groveFloor else { return nil }
        return world.grove.village.indices.last { n in
            let h = world.grove.village[n]
            return abs(p.x - (floor.minX + h.x * floor.w)) < h.w * 0.45 && p.y >= floor.minY && p.y < floor.minY + h.h
        }
    }

    /// Clicking a village house: the work it remembers.
    func describeHouse(_ n: Int) {
        guard let floor = world.groveFloor, n < world.grove.village.count else { return }
        let h = world.grove.village[n]
        var parts = ["Built while Claude worked on \(h.project ?? "a project")", "\(h.blocks) edits"]
        if let d = h.day { parts.append(d) }
        if let o = h.owner { parts.insert("\(overlay.species[o]?.info.name ?? "A Gremlet")'s home", at: 0) }
        if world.creatures.contains(where: { $0.homeHouse == n }) { parts.append("someone's asleep inside") }
        if let (si, pt) = local(Vec2(floor.minX + h.x * floor.w, floor.minY + h.h + 24)) {
            floatText(parts.joined(separator: " · "), si: si, at: pt, color: .systemBrown, size: 14, rise: 40, duration: 3.6)
        }
        if let l = houses[n]?.layer { boing(l, amount: 0.08) }
    }

    /// The grove plant under a point, if any.
    func plant(at p: Vec2) -> Int? {
        guard let floor = world.groveFloor else { return nil }
        return world.grove.plants.indices.first { i in
            let b = world.grove.base(i, floor: floor), sz = world.grove.size(i)
            return abs(p.x - b.x) < sz.x * 0.42 && p.y >= b.y && p.y < b.y + sz.y * 0.95
        }
    }

    /// Clicking a grove plant: what it is, its level, and how many Claude tasks until it grows.
    func describePlant(_ i: Int) {
        let p = world.grove.plants[i]
        var text = "\(p.kind.name) · Lv \(p.level) · \(p.kind.power)"
        if p.kind == .sunberry { text += " · \(p.berries) berries" }
        if p.level < 5 {
            let need = GrovePlant.thresholds[p.level - 1] * p.kind.cost - p.sparks
            text += " · \(Int(need.rounded(.up))) more Claude tasks to Lv \(p.level + 1)"
        }
        label(text, at: i, color: .systemGreen)
        if let l = plants[i]?.layer { boing(l, amount: 0.12) }
    }

}

// MARK: Weather (see Weather.swift): only where it lands, never across the middle of the screen.

extension SpectacleRenderer {
    private var weatherSurfaces: [Surface] {
        (world.topEdges + world.surfaces.filter { $0.kind == .floor }).filter { $0.width >= 40 }
    }

    /// A random point on a window top or the floor, weighted by width.
    private func randomLanding(_ ss: [Surface]) -> (Surface, Double)? {
        let total = ss.reduce(0) { $0 + $1.width }
        guard total > 0 else { return nil }
        var pick = Double.random(in: 0..<total)
        for s in ss { if pick < s.width { return (s, s.minX + pick) }; pick -= s.width }
        return nil
    }

    fileprivate func renderWeather() {
        let now = CACurrentMediaTime()
        let dt = min(0.25, max(0, now - lastWeatherTick))
        lastWeatherTick = now
        let w = world.weather
        let ss = weatherSurfaces

        // Rain: a short streak drops onto a window top or the floor and splashes; drips run off window corners.
        if let w, w.sky.isWet {
            splashBudget += dt * w.sky.splashRate
            while splashBudget >= 1 {
                splashBudget -= 1
                guard let (s, x) = randomLanding(ss) else { break }
                raindrop(at: Vec2(x, s.y), slant: min(18, w.windKmh * 0.5) * (Bool.random() ? 1 : -1))
            }
            if now >= nextDrip {
                nextDrip = now + Double.random(in: 0.5...1.6) * (w.sky == .drizzle ? 2 : w.sky == .storm ? 0.6 : 1)
                let corners = ss.filter { $0.kind == .windowTop }.flatMap { s -> [Vec2] in
                    guard let r = world.windows[s.ownerID] else { return [] }
                    return [abs(s.minX - r.minX) < 2 ? Vec2(s.minX + 2, s.y) : nil, abs(s.maxX - r.maxX) < 2 ? Vec2(s.maxX - 2, s.y) : nil].compactMap { $0 }
                }
                if let p = corners.randomElement() { drip(from: p) }
            }
        } else { splashBudget = 0 }

        // Snow: flakes settle onto edges (falling only the last bit of the way) and snow lies along them.
        if w?.sky == .snow {
            flakeBudget += dt * 5
            while flakeBudget >= 1 {
                flakeBudget -= 1
                guard let (s, x) = randomLanding(ss) else { break }
                flake(onto: Vec2(x, s.y), drift: (w?.windKmh ?? 0) * 0.8)
            }
        } else { flakeBudget = 0 }
        renderSnowCaps(ss, now: now)
        renderSnowmen()
        renderLeaves(now: now)
    }

    private func raindrop(at p: Vec2, slant: Double) {
        guard let (si, pt) = local(p) else { return }
        let streak = CALayer()
        streak.backgroundColor = NSColor(red: 0.74, green: 0.85, blue: 0.96, alpha: 0.75).cgColor
        streak.bounds = CGRect(x: 0, y: 0, width: 1.5, height: 9)
        streak.zPosition = 1.4
        streak.actions = ["position": NSNull(), "opacity": NSNull()]
        attach(streak, si)
        let fall = CABasicAnimation(keyPath: "position")
        fall.fromValue = NSValue(point: CGPoint(x: pt.x - slant, y: pt.y + 46))
        fall.toValue = NSValue(point: CGPoint(x: pt.x, y: pt.y + 4))
        fall.duration = 0.2
        fall.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fall.fillMode = .both; fall.isRemovedOnCompletion = false
        let tilt = CATransform3DMakeRotation(CGFloat(atan2(slant, 42)), 0, 0, 1)
        streak.transform = tilt
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            streak.removeFromSuperlayer()
            guard let self else { return }
            let sp = self.pixelLayer()
            sp.contents = ClimateArt.splash
            sp.bounds = CGRect(x: 0, y: 0, width: 21, height: 12)
            sp.anchorPoint = CGPoint(x: 0.5, y: 0)
            sp.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 1)
            sp.zPosition = 1.4
            self.attach(sp, si)
            let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.4; grow.toValue = 1.1
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.85; fade.toValue = 0
            let g = CAAnimationGroup(); g.animations = [grow, fade]; g.duration = 0.32
            g.fillMode = .both; g.isRemovedOnCompletion = false
            CATransaction.begin(); CATransaction.setCompletionBlock { sp.removeFromSuperlayer() }
            sp.play(g, forKey: "splash")
            CATransaction.commit()
        }
        streak.play(fall, forKey: "fall")
        CATransaction.commit()
    }

    private func drip(from p: Vec2) {
        guard let (si, pt) = local(p) else { return }
        let d = CALayer()
        d.backgroundColor = NSColor(red: 0.70, green: 0.84, blue: 0.97, alpha: 0.9).cgColor
        d.bounds = CGRect(x: 0, y: 0, width: 3, height: 4)
        d.cornerRadius = 1.5
        d.zPosition = 1.4
        attach(d, si)
        let swell = CABasicAnimation(keyPath: "transform.scale.y"); swell.fromValue = 0.3; swell.toValue = 1.3; swell.duration = 0.5
        let fall = CABasicAnimation(keyPath: "position")
        fall.fromValue = NSValue(point: CGPoint(x: pt.x, y: pt.y - 2)); fall.toValue = NSValue(point: CGPoint(x: pt.x, y: pt.y - 80))
        fall.beginTime = 0.5; fall.duration = 0.45; fall.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0; fade.beginTime = 0.75; fade.duration = 0.2
        let g = CAAnimationGroup(); g.animations = [swell, fall, fade]; g.duration = 0.95
        g.fillMode = .both; g.isRemovedOnCompletion = false
        d.position = CGPoint(x: pt.x, y: pt.y - 2)
        CATransaction.begin(); CATransaction.setCompletionBlock { d.removeFromSuperlayer() }
        d.play(g, forKey: "drip")
        CATransaction.commit()
    }

    private func flake(onto p: Vec2, drift: Double) {
        guard let (si, pt) = local(p) else { return }
        let f = CALayer()
        f.backgroundColor = NSColor.white.cgColor
        let size: CGFloat = Bool.random() ? 3 : 2
        f.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        f.zPosition = 1.4
        f.opacity = 0
        attach(f, si)
        let fall = CAKeyframeAnimation(keyPath: "position")
        let x0 = Double(pt.x) - drift, y0 = Double(pt.y)
        fall.values = (0...6).map { k -> NSValue in
            let t = Double(k) / 6
            let x = x0 + drift * t + sin(t * 7 + x0) * 5
            return NSValue(point: CGPoint(x: x, y: y0 + 70 * (1 - t) + 3))
        }
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 0.95, 0.95, 0]; fade.keyTimes = [0, 0.2, 0.85, 1]
        let g = CAAnimationGroup(); g.animations = [fall, fade]; g.duration = Double.random(in: 2.8...4.2)
        g.fillMode = .both; g.isRemovedOnCompletion = false
        CATransaction.begin(); CATransaction.setCompletionBlock { f.removeFromSuperlayer() }
        f.play(g, forKey: "flake")
        CATransaction.commit()
    }

    /// Snow lying along window tops and the floor, by `World.snowDepth`.
    private func renderSnowCaps(_ ss: [Surface], now: CFTimeInterval) {
        guard now - lastSnowCaps > 0.15 else { return }
        lastSnowCaps = now
        let depth = world.snowDepth
        var alive = Set<String>()
        if depth > 0.03 {
            for s in ss {
                // The floor drift stays low so it never piles up over the bottoms of windows.
                let d = s.kind == .floor ? depth * 0.5 : depth
                let dq = Int((d * 6).rounded())
                guard let (si, pt) = local(Vec2(s.minX, s.y)) else { continue }
                let key = "\(s.kind == .floor ? "f" : "w")\(s.ownerID)-\(Int(s.minX))"
                let px = max(6, Int(s.width / artScale / 4) * 4)
                alive.insert(key)
                var e = snowLayers[key] ?? {
                    let l = pixelLayer(); l.zPosition = 1.35; l.anchorPoint = .zero
                    let grow = CABasicAnimation(keyPath: "opacity"); grow.fromValue = 0; grow.toValue = 1; grow.duration = 1.5
                    l.play(grow, forKey: "grow")
                    return (l, "")
                }()
                attach(e.layer, si)
                let imageKey = "\(px)-\(dq)"
                if e.key != imageKey {
                    let img = ClimateArt.cap(lengthPx: px, depth: d, seed: UInt64(abs(s.ownerID) &* 131 &+ Int(abs(s.minX))))
                    e.layer.contents = img
                    e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                    e.key = imageKey
                }
                e.layer.position = CGPoint(x: pt.x.rounded(), y: (pt.y - 3 * artScale).rounded())
                snowLayers[key] = e
            }
        }
        for (k, e) in snowLayers where !alive.contains(k) { fade(e.layer, to: 0, remove: true); snowLayers[k] = nil }
    }

    private func renderSnowmen() {
        var alive = Set<Int>()
        for m in world.snowmen {
            guard let (si, pt) = local(Vec2(m.x, m.floorY)) else { continue }
            alive.insert(m.id)
            var e = snowmanLayers[m.id] ?? {
                let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 1.36
                popIn(l)
                return (l, "")
            }()
            attach(e.layer, si)
            let key = "\(m.stage)"
            if e.key != key {
                let img = ClimateArt.snowman(stage: m.stage, seed: UInt64(m.id))
                e.layer.contents = img
                e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                if !e.key.isEmpty { popIn(e.layer) }
                e.key = key
            }
            e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 2)
            // Melting: it slumps and fades.
            e.layer.setAffineTransform(CGAffineTransform(scaleX: 1 + m.melt * 0.25, y: max(0.15, 1 - m.melt * 0.8)))
            e.layer.opacity = Float(1 - m.melt * 0.6)
            snowmanLayers[m.id] = e
        }
        for (id, e) in snowmanLayers where !alive.contains(id) { fade(e.layer, to: 0, remove: true); snowmanLayers[id] = nil }
    }

    /// In the rain, a leaf held over the head (flipped to the way it's walking, bobbing with its steps).
    private func renderLeaves(now: CFTimeInterval) {
        var holders = Set<Int>()
        for c in world.creatures where world.holdsLeaf(c) {
            guard let (si, pt) = local(c.pos + Vec2(c.facing * 3, c.species.headTop - 3)) else { continue }
            holders.insert(c.id)
            let l = leafLayers[c.id] ?? {
                let l = pixelLayer(); l.contents = ClimateArt.leafUmbrella
                l.bounds = CGRect(x: 0, y: 0, width: 25 * 3, height: 15 * 3)
                l.anchorPoint = CGPoint(x: 10.5 / 25, y: 0); l.zPosition = 1.1
                popIn(l)
                return l
            }()
            attach(l, si)
            let bob = c.activity == .walk || c.activity == .run ? abs(sin(now * 9 + Double(c.id))) * 2 : 0
            l.setAffineTransform(CGAffineTransform(scaleX: c.facing < 0 ? -1 : 1, y: 1))
            l.position = CGPoint(x: pt.x.rounded(), y: (pt.y + bob).rounded())
            leafLayers[c.id] = l
        }
        for (id, l) in leafLayers where !holders.contains(id) { fade(l, to: 0, remove: true); leafLayers[id] = nil }
    }
}

// MARK: The home under the notch (see Notch.swift)

extension SpectacleRenderer {
    fileprivate func renderNotch() {
        guard let n = world.notchHome, world.notchHomeShowing, let (si, base) = local(Vec2(n.houseMinX, n.houseBottom)) else {
            if let l = notchLayers { l.house.removeFromSuperlayer(); l.hammock.removeFromSuperlayer(); l.ropes.removeFromSuperlayer(); notchLayers = nil }
            swingLayer?.removeFromSuperlayer(); swingLayer = nil
            return
        }
        let lit = world.houseLightsOn, still = world.compact || Motion.reduced, t = CACurrentMediaTime()
        swingLayer.map { attach($0, si) }
        var l = notchLayers ?? {
            let house = HouseLayer(); house.zPosition = -0.02   // whoever's on the porch stands in front
            let hammock = pixelLayer(); hammock.anchorPoint = CGPoint(x: 0.5, y: 0); hammock.zPosition = 1.15
            // Two-strand rope: a dark line with a lighter twist along it.
            let ropes = CAShapeLayer(); ropes.strokeColor = NSColor(red: 0.42, green: 0.30, blue: 0.19, alpha: 1).cgColor
            ropes.lineWidth = 2.5; ropes.fillColor = nil; ropes.zPosition = -0.015
            let twist = CAShapeLayer(); twist.strokeColor = NSColor(red: 0.76, green: 0.61, blue: 0.40, alpha: 1).cgColor
            twist.lineWidth = 1.5; twist.fillColor = nil; twist.lineDashPattern = [3, 2]
            ropes.addSublayer(twist)
            popIn(house); popIn(hammock)
            return (house, hammock, ropes, "")
        }()
        for layer in [l.house, l.hammock, l.ropes] as [CALayer] { attach(layer, si) }
        let house = l.house as! HouseLayer
        let stage = world.houseStage
        let key = "\(Int(n.minX))-\(Int(n.maxX))-\(world.month)-\(world.mailWaiting)-\(world.isNight)-\(stage)-\(world.houseDaisies)"
        if l.key != key {
            house.show(HangingHouseArt.picture(month: world.month, mail: world.mailWaiting, stage: stage, daisies: world.houseDaisies))
            let hm = NotchArt.hammock(widthPx: Int((n.hammock.maxX - n.hammock.minX) / 3), lights: world.isNight)
            l.hammock.contents = hm
            l.hammock.bounds = CGRect(x: 0, y: 0, width: hm.width * 3, height: hm.height * 3)
            l.key = key
        }
        notchLayers = l
        func standing(_ y: Double, _ x0: Double, _ x1: Double) -> Bool {
            world.creatures.contains { $0.homeUntil == nil && $0.isGrounded && abs($0.pos.y - y) < 2 && $0.pos.x >= x0 && $0.pos.x <= x1 }
        }
        // Nudged by the pointer: it swings on its ropes, and what hangs from it follows.
        let age = still ? HouseMotion.nudgeLasts : world.homeNudgeAge
        let looked = house.tick(t, nudge: age, lit: lit, night: world.isNight, smoking: lit || !world.insideHangingHome.isEmpty,
                                occupied: standing(n.porch.y, n.porch.minX, n.porch.maxX), still: still)
        // (Between looks it holds still, unless the notch or the screen moved.)
        let spot: [CGFloat] = [base.x, base.y, n.hammock.minX, n.hammock.maxX, n.menuBottom]
        guard looked || house.place != spot || swingLayer == nil else { return }
        house.place = spot
        // Sideways only, by whole screen pixels: the porch stays exactly as high as the Gremlets standing on it.
        let px = max(1, screens[si].scale)
        let swayX = still ? 0 : (CGFloat(HouseMotion.sway(t, nudge: age, steady: house.steady)) * px).rounded() / px
        let o = screens[si].frame.origin
        let hx = (n.hammock.minX + n.hammock.maxX) / 2 - o.x, hy = n.hammock.y - o.y
        let sx0 = n.swing.minX - o.x, sx1 = n.swing.maxX - o.x, porchY = base.y - 3, seatY = n.swing.y - o.y
        // The plank swing under the porch trails the house (and hangs quieter with somebody sitting on it).
        let calmSeat: Double = standing(n.swing.y, n.swing.minX, n.swing.maxX) ? 0.25 : 1
        let seat = still ? 0 : (CGFloat(HouseMotion.swing(t, nudge: age, lag: 0.7) * calmSeat) * (porchY - seatY) * px).rounded() / px
        let top = n.menuBottom - o.y + 2
        // The net only covers whoever's lying in it; anyone just walking by is in front of it.
        let net: CGFloat = standing(n.hammock.y, n.hammock.minX, n.hammock.maxX) ? 1.15 : -0.012
        if l.hammock.zPosition != net { l.hammock.zPosition = net }
        // Nothing moved since last time: nothing to draw.
        let drawn: [CGFloat] = [base.x, base.y, swayX, seat, hx, hy, top, sx0, seatY]
        guard house.ropeKey != drawn || swingLayer == nil else { return }
        house.ropeKey = drawn
        l.house.position = CGPoint(x: base.x.rounded() + swayX, y: base.y.rounded() - 3)
        l.hammock.position = CGPoint(x: hx.rounded(), y: (hy - 8).rounded())
        // Ropes up to the bottom of the menu bar: two from the ends of the eaves, two for the hammock.
        let path = CGMutablePath()
        let eavesY = base.y - 3 + 12 * 3
        for (x, lean) in [(base.x + 2, 2), (base.x + 46, -2)] as [(CGFloat, CGFloat)] { path.move(to: CGPoint(x: x + swayX, y: eavesY)); path.addLine(to: CGPoint(x: x + lean, y: top)) }
        for x in [n.hammock.minX - o.x + 1, n.hammock.maxX - o.x - 1] { path.move(to: CGPoint(x: x, y: hy + 6)); path.addLine(to: CGPoint(x: x + (x < hx ? -6 : 6), y: top)) }
        l.ropes.path = path
        (l.ropes.sublayers?.first as? CAShapeLayer)?.path = path
        let sw = swingLayer ?? {
            let s = CAShapeLayer(); s.strokeColor = NSColor(red: 0.42, green: 0.30, blue: 0.19, alpha: 1).cgColor
            s.lineWidth = 1.5; s.fillColor = NSColor(red: 0.76, green: 0.54, blue: 0.32, alpha: 1).cgColor; s.zPosition = 1.14
            attach(s, si); popIn(s)
            return s
        }()
        swingLayer = sw
        let swingPath = CGMutablePath()
        for x in [sx0 + 3, sx1 - 3] { swingPath.move(to: CGPoint(x: x + swayX, y: porchY)); swingPath.addLine(to: CGPoint(x: x + seat, y: seatY)) }
        swingPath.addRect(CGRect(x: sx0 + seat, y: seatY - 4, width: sx1 - sx0, height: 4))
        sw.path = swingPath
    }
}

// MARK: The cursor elevator (see Lift.swift)

extension SpectacleRenderer {
    fileprivate func renderLift() {
        guard let l = world.lift, let (si, pt) = local(Vec2(l.deck.minX, l.deck.y)) else {
            if let c = liftLayer { fade(c, to: 0, remove: true); liftLayer = nil }
            return
        }
        let c = liftLayer ?? {
            let c = pixelLayer(); c.anchorPoint = CGPoint(x: 0, y: 1); c.zPosition = 1.05
            c.contents = SkyArt.liftLeaf
            c.bounds = CGRect(x: 0, y: 0, width: CursorLift.width, height: 15)
            popIn(c)
            return c
        }()
        attach(c, si)
        c.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() + 3)
        liftLayer = c
    }
}

// MARK: Full screen (see Compact.swift): only the corner plant and the lift stay out

extension SpectacleRenderer {
    /// Layers that stay visible in full screen.
    var compactKeep: [CALayer] {
        // The hanging house, its swing and the corner branch stay; the corner plant and everything else hide.
        var out: [CALayer] = []
        if let l = notchLayers { out += [l.house, l.hammock, l.ropes] }
        if let s = swingLayer { out.append(s) }
        out += cornerBranchLayers + cornerStumpLayers
        if let l = liftLayer { out.append(l) }
        out += carryLayers.values.map(\.layer)
        out += propLayers.values.map(\.layer)   // an anniversary crown
        return out
    }

    /// Full screen: the hanging house in the top-right corner, the branch in the top-left, the lift.
    func renderCompact() {
        renderNotch()
        renderCornerBranch()
        renderCornerStumps()
        renderLift()
        renderCarried()
    }

    /// The nest hut and the leaf swing hanging on vines from the top of the screen (out of full screen).
    fileprivate func renderTopStructures() {
        var alive = Set<Int>()
        let lit = world.houseLightsOn
        for (s, kind) in world.topStructures {
            guard let (si, pt) = local(Vec2(s.minX, s.y)) else { continue }
            alive.insert(s.ownerID)
            var e = topStructureLayers[s.ownerID] ?? {
                let art = kind == .leafSwing ? pixelLayer() : HouseLayer(); art.anchorPoint = .zero; art.zPosition = kind == .leafSwing ? 1.16 : -0.02
                let ropes = CAShapeLayer(); ropes.strokeColor = NSColor(red: 0.33, green: 0.58, blue: 0.27, alpha: 1).cgColor
                ropes.lineWidth = 2; ropes.fillColor = ropes.strokeColor; ropes.zPosition = -0.015; ropes.actions = ["path": NSNull()]
                popIn(art)
                return (art, ropes, "")
            }()
            attach(e.art, si); attach(e.ropes, si)
            let stage = world.houseStage
            let key = kind == .nestHut ? "nest\(stage)" : kind == .gardenShed ? "shed" : "leaf"
            if e.key != key, let hut = e.art as? HouseLayer {
                hut.show(kind == .gardenShed ? GardenShedArt.picture : NestHutArt.picture(stage: stage))
                e.key = key
            } else if e.key != key {
                let img = TopStructureArt.leafSwing
                e.art.contents = img
                e.art.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                e.key = key
            }
            let k = CGFloat(artScale)
            let own = world.screens.first { s.minX >= $0.minX - 1 && s.minX < $0.maxX }
            let top = CGFloat(own?.maxY ?? s.y + 200) - screens[si].frame.origin.y + 2
            let path = CGMutablePath()
            // Nudged by the pointer: a little swing on the vines. (Only while the hut is home: EcoRenderer.nestSway moves
            // what sits on it by this same sum, and the two have to agree.)
            let age = kind == .nestHut ? (world.notchHomeShowing ? 99 : world.homeNudgeAge) : kind == .gardenShed ? 99 : world.leafNudgeAge
            let sw: CGFloat = age < 3.5 ? CGFloat((kind == .nestHut ? 4 : 7) * exp(-1.2 * age) * sin(age * 7)) : 0
            switch kind {
            case .nestHut:
                // The porch starts at the hut's left edge; the hut hangs from two vines tied round its cap. It doesn't
                // sway on its own (its props are drawn elsewhere, and would come loose): what's on it does.
                let x0 = pt.x - 2 * k
                let hut = e.art as! HouseLayer
                _ = hut.tick(CACurrentMediaTime(), nudge: age, lit: lit, night: world.isNight, smoking: lit || !world.insideNest.isEmpty, occupied: false, still: Motion.reduced)
                let at = CGPoint(x: (x0 + sw).rounded() - CGFloat(NestHutArt.padLeft) * k, y: (pt.y - 2 * k).rounded())
                topStructureLayers[s.ownerID] = e
                guard hut.ropeKey != [at.x, at.y, top] else { continue }
                hut.ropeKey = [at.x, at.y, top]
                hut.position = at
                // The vines, with a leaf every so often; and one down to the lantern's post at the porch's far end.
                for (dx, y, lean) in [(4, 16, -4), (13, 18, 3), (35, 6, 6)] as [(CGFloat, CGFloat, CGFloat)] {
                    let a = CGPoint(x: x0 + sw + (dx + 0.5) * k, y: pt.y + y * k), b = CGPoint(x: x0 + (dx + 0.5) * k + lean, y: top)
                    path.move(to: a); path.addLine(to: b)
                    for (i, d) in stride(from: CGFloat(24), to: b.y - a.y - 4, by: 13).enumerated() {
                        let x = a.x + (b.x - a.x) * d / (b.y - a.y)
                        path.addEllipse(in: CGRect(x: i % 2 == 0 ? x + 1 : x - 5, y: a.y + d, width: 4, height: 2))
                    }
                }
            case .gardenShed:
                // The porch starts at the surface's left edge; two vines to the roof's eaves, one to the porch's end.
                // It never sways (what's on its porch is drawn elsewhere): only its lights and leaves change.
                let shed = e.art as! HouseLayer
                _ = shed.tick(CACurrentMediaTime(), nudge: age, lit: lit, night: world.isNight, smoking: false, occupied: false, still: Motion.reduced)
                let at = CGPoint(x: pt.x.rounded(), y: (pt.y - 2 * k).rounded())
                topStructureLayers[s.ownerID] = e
                guard shed.ropeKey != [at.x, at.y, top] else { continue }
                shed.ropeKey = [at.x, at.y, top]
                shed.position = at
                for (dx, y, lean) in [(3, 13, -4), (12, 13, 4), (43, 0, 6)] as [(CGFloat, CGFloat, CGFloat)] {
                    let a = CGPoint(x: pt.x + (dx + 0.5) * k, y: pt.y + y * k), b = CGPoint(x: pt.x + (dx + 0.5) * k + lean, y: top)
                    path.move(to: a); path.addLine(to: b)
                    for (i, d) in stride(from: CGFloat(24), to: b.y - a.y - 4, by: 13).enumerated() {
                        let x = a.x + (b.x - a.x) * d / (b.y - a.y)
                        path.addEllipse(in: CGRect(x: i % 2 == 0 ? x + 1 : x - 5, y: a.y + d, width: 4, height: 2))
                    }
                }
            case .leafSwing:
                let x0 = pt.x - 4
                // The leaf's edge covers the feet of whoever's on it; anyone just passing is in front of it.
                let on = world.creatures.contains { $0.isGrounded && abs($0.pos.y - s.y) < 2 && $0.pos.x >= s.minX && $0.pos.x <= s.maxX }
                if (e.art.zPosition > 0) != on { e.art.zPosition = on ? 1.16 : -0.012 }
                e.art.position = CGPoint(x: (x0 + sw).rounded(), y: (pt.y - 3 * k).rounded())
                for dx in [CGFloat(2), 31] { path.move(to: CGPoint(x: x0 + sw + dx * k, y: pt.y + 3 * k)); path.addLine(to: CGPoint(x: x0 + dx * k + (dx < 10 ? 8 : -8), y: top)) }
            }
            e.ropes.path = path
            topStructureLayers[s.ownerID] = e
        }
        for (id, e) in topStructureLayers where !alive.contains(id) { fade(e.art, to: 0, remove: true); e.ropes.removeFromSuperlayer(); topStructureLayers[id] = nil }
    }

    /// The mossy stumps in the bottom corners (only out when the top corners are full).
    fileprivate func renderCornerStumps() {
        let stumps = world.cornerStumps
        while cornerStumpLayers.count > stumps.count {
            let l = cornerStumpLayers.removeLast()
            CATransaction.begin(); CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
            let a = CABasicAnimation(keyPath: "transform.scale.y"); a.toValue = 0.01; a.duration = 0.35
            a.fillMode = .forwards; a.isRemovedOnCompletion = false; l.play(a, forKey: "out")
            CATransaction.commit()
        }
        for (i, s) in stumps.enumerated() {
            let fromRight = s.minX > (screens.first?.frame.midX ?? 0)
            let floorY = s.y - World.stumpTop
            guard let (si, pt) = local(Vec2((s.minX + s.maxX) / 2, floorY)) else { continue }
            if i >= cornerStumpLayers.count {
                let l = pixelLayer(); l.contents = PodArt.stump
                l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 1.2
                l.bounds = CGRect(x: 0, y: 0, width: 26 * 3, height: 14 * 3)
                popIn(l)
                cornerStumpLayers.append(l)
            }
            let l = cornerStumpLayers[i]
            attach(l, si)
            // Mushroom side toward the middle of the screen.
            l.setAffineTransform(CGAffineTransform(scaleX: fromRight ? -1 : 1, y: 1))
            l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
        }
    }

    /// After each step of Claude's, the little thing it held up for it (a book, a magnifier, a telescope, a trowel, a
    /// clover for the tests, a list); and an anniversary's flower crown.
    fileprivate func renderHeldProps() {
        var alive = Set<Int>()
        for c in world.creatures where c.homeUntil == nil {
            let crown = world.crowned.contains(c.id)
            var held = world.heldProp(c)
            if held != "clover", world.isOnTextBox(c) { held = nil }   // up there it acts it out with its whole self
            if held != nil, ["dig", "snip", "read", "search", "scope", "note", "sow"].contains(c.workingPose ?? "") { held = nil }   // it's already in its hands
            guard held != nil || crown, let what = held ?? (crown ? "crown" : nil) else { continue }
            // A crown sits on its head; a prop is held up in front.
            guard let (si, pt) = local(c.pos + (what == "crown" ? Vec2(0, c.species.headTop - 3) : Vec2(c.facing * c.size.x * 0.32, c.species.headTop * 0.62))) else { continue }
            alive.insert(c.id)
            var e = propLayers[c.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 1.12; popIn(l); return (l, "") }()
            attach(e.layer, si)
            if e.what != what, let img = what == "crown" ? ToolPropArt.crown : ToolPropArt.image(what) {
                e.layer.contents = img
                let k = what == "crown" ? 2.0 : 2.0
                e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * k, height: Double(img.height) * k)
                if e.what != "" { boing(e.layer, amount: 0.2) }
                e.what = what
            }
            e.layer.setAffineTransform(CGAffineTransform(scaleX: c.facing < 0 ? -1 : 1, y: 1))
            e.layer.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            propLayers[c.id] = e
        }
        for (id, e) in propLayers where !alive.contains(id) { fade(e.layer, to: 0, remove: true); propLayers[id] = nil }
    }

    /// One seedling helper per subagent Claude has out: they hop off along the window's top edge and back (carrying a
    /// leaf on the way back), until each one's part is done.
    fileprivate func renderSeedlings() {
        var alive = Set<String>()
        let t = CACurrentMediaTime()
        for c in world.creatures {
            guard let j = c.job, j.kind == .claude, j.phase == .working, j.helpers > 0, let wid = j.windowID,
                  let top = world.textBoxPerch(for: c) ?? world.surfaces.filter({ $0.ownerID == wid && $0.kind == .windowTop && $0.supports(x: c.pos.x) }).first else { continue }
            for k in 0..<j.helpers {
                let key = "\(c.id)-\(k)"
                alive.insert(key)
                let toRight = k % 2 == 0
                let end = toRight ? top.maxX - 14 : top.minX + 14
                let span = (end - c.pos.x) * (0.55 + 0.4 * Double((k / 2) % 2))
                let phase = t * (0.18 + 0.03 * Double(k)) + Double(k) * 1.7
                let f = 0.5 - 0.5 * cos(phase * 2 * .pi)
                let x = c.pos.x + (toRight ? 20 : -20) + span * f
                let goingBack = sin(phase * 2 * .pi) < 0
                guard let (si, pt) = local(Vec2(x, top.y)) else { continue }
                let l = seedlingLayers[key] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 1.11; popIn(l); return l }()
                attach(l, si)
                let frame = Int(t * 6 + Double(k)) % 2
                l.contents = ToolPropArt.seedling(frame: frame, leaf: goingBack)
                l.bounds = CGRect(x: 0, y: 0, width: 7 * 2.0, height: 9 * 2.0)
                let dir: CGFloat = (goingBack ? -1 : 1) * (toRight ? 1 : -1)
                l.setAffineTransform(CGAffineTransform(scaleX: dir, y: 1))
                l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 1)
                seedlingLayers[key] = l
            }
        }
        for (k, l) in seedlingLayers where !alive.contains(k) { fade(l, to: 0, remove: true); seedlingLayers[k] = nil }
    }

    /// How much room the sign over a Gremlet's head takes up, so its speech bubble can go above it.
    /// (The waiting lantern and the thought cloud take the same place.)
    func signHeight(_ id: Int) -> Double? { summaryLayers[id].map { $0.board.bounds.height + 22 } ?? moodLayers[id].map { $0.layer.bounds.height + 2 } }

    /// Win flags in the moss, the rubber duck, the picnic blanket, a blanket left for you, the summary signs, and the
    /// moss getting windswept after a bad run of tests.
    fileprivate func renderGarden2() {
        var alive = Set<String>()
        func put(_ key: String, _ img: CGImage, at p: Vec2, anchor: CGPoint = CGPoint(x: 0.5, y: 0), scale: Double = artScale, flip: Bool = false) {
            guard let (si, pt) = local(p) else { return }
            alive.insert(key)
            let l = gardenLayers[key] ?? { let l = pixelLayer(); l.zPosition = 1.32; popIn(l); return l }()
            attach(l, si)
            if l.contents == nil || (l.contents as! CGImage) !== img {
                l.contents = img
                l.anchorPoint = anchor
                l.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * scale, height: Double(img.height) * scale)
            }
            l.setAffineTransform(CGAffineTransform(scaleX: flip ? -1 : 1, y: 1))
            l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            gardenLayers[key] = l
        }
        for (i, f) in world.winFlags.enumerated() {
            guard let w = world.windows[f.windowID], world.bedSurface(f.windowID, at: w.minX + f.offset) != nil else { continue }
            put("flag\(i)-\(f.windowID)-\(Int(f.offset))", SproutArt.winFlag(f.tint), at: Vec2(w.minX + f.offset, w.maxY - 2), scale: 2.4)
        }
        for c in world.creatures where world.duckOut(c) {
            put("duck\(c.id)", SproutArt.duck, at: c.pos + Vec2(c.facing * c.size.x * 0.55, 0), scale: 2.4, flip: c.facing > 0)
        }
        if let p = world.picnic { put("picnic", SproutArt.picnic, at: Vec2(p.x, p.y - 2), scale: 2.4) }
        if let b = world.blanket { put("blanket", SproutArt.foldedBlanket, at: Vec2(b.x, b.y - 1), scale: 2.4) }
        for (k, l) in gardenLayers where !alive.contains(k) { fade(l, to: 0, remove: true); gardenLayers[k] = nil }

        // The summary sign, held up over its head.
        var signs = Set<Int>()
        for c in world.creatures {
            guard let text = world.summarySign(c), let (si, pt) = local(c.pos + Vec2(0, c.species.headTop + 24)) else { continue }
            signs.insert(c.id)
            var e = summaryLayers[c.id] ?? {
                let board = CALayer()
                board.backgroundColor = NSColor(red: 0.69, green: 0.48, blue: 0.28, alpha: 1).cgColor
                board.borderColor = NSColor(red: 0.42, green: 0.27, blue: 0.16, alpha: 1).cgColor
                board.borderWidth = 2; board.cornerRadius = 3; board.zPosition = 2.65
                board.anchorPoint = CGPoint(x: 0.5, y: 0)
                let t = CATextLayer()
                t.font = NSFont.systemFont(ofSize: 10, weight: .semibold); t.fontSize = 10
                t.foregroundColor = NSColor(red: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
                t.alignmentMode = .center; t.isWrapped = true; t.truncationMode = .end
                t.contentsScale = 2
                board.addSublayer(t)
                popIn(board)
                return (board, t, "")
            }()
            attach(e.board, si)
            if e.key != text {
                let width = min(180.0, max(70.0, Double(text.count) * 5.6 / 1.6 + 20))
                let lines = Double(text.count) * 5.6 > (width - 12) ? 2.0 : 1.0
                e.board.bounds = CGRect(x: 0, y: 0, width: width, height: 8 + 13 * lines)
                e.text.frame = CGRect(x: 6, y: 3, width: width - 12, height: 13 * lines + 2)
                e.text.string = text
                e.key = text
            }
            e.board.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            summaryLayers[c.id] = e
        }
        for (id, e) in summaryLayers where !signs.contains(id) { fade(e.board, to: 0, remove: true); summaryLayers[id] = nil }

        // A bad run of tests: a few leaves drop off the moss now and then until things pass again.
        let now = CACurrentMediaTime()
        if world.testMood < -0.3, now >= nextMossGust, !world.compact {
            nextMossGust = now + Double.random(in: 2...4)
            let ends = world.mossVines.compactMap { v -> Vec2? in if case .windowSide = v.anchor { return Vec2(v.x, v.top - 6) }; return nil }
            if let a = ends.randomElement(), let (si, pt) = local(a) {
                let dir = Bool.random() ? 1.0 : -1.0
                overlay.burst([Effects.leaf, Effects.leaf2], si: si, at: pt, count: 3, dx: (dir > 0 ? 80...200 : -200 ... -80), dy: -30...20, duration: 1.4, stagger: 0.1)
            }
        }
    }

    /// The launch quest's notice board in the bottom-left corner: the next step on a note, and how far along.
    fileprivate func renderQuestBoard() {
        guard let q = world.questBoard, let spot = world.questBoardSpot, let (si, pt) = local(spot) else {
            if let l = questLayers { fade(l.board, to: 0, remove: true); questLayers = nil }
            return
        }
        var e = questLayers ?? {
            let board = pixelLayer(); board.anchorPoint = CGPoint(x: 0.5, y: 0); board.zPosition = 1.25
            board.contents = QuestArt.board
            board.bounds = CGRect(x: 0, y: 0, width: Double(QuestArt.board.width) * artScale, height: Double(QuestArt.board.height) * artScale)
            let note = CATextLayer()
            note.font = NSFont.systemFont(ofSize: 9, weight: .semibold); note.fontSize = 9
            note.foregroundColor = NSColor(red: 0.29, green: 0.23, blue: 0.16, alpha: 1).cgColor
            note.isWrapped = true; note.alignmentMode = .left; note.contentsScale = 2; note.truncationMode = .end
            note.frame = CGRect(x: 4 * artScale, y: 9 * artScale, width: 32 * artScale - 2, height: 18 * artScale)
            board.addSublayer(note)
            popIn(board)
            return (board, note, "")
        }()
        attach(e.board, si)
        let key = "\(q.next)|\(q.done)|\(q.total)"
        if e.key != key {
            e.note.string = "QUEST \(q.done)/\(q.total)\n\(q.next)"
            e.key = key
        }
        e.board.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 2)
        questLayers = e
    }

    func handle(_ events: [GardenEvent]) {
        for e in events {
            switch e {
            case .flagPlanted(let p, let by):
                if let (si, pt) = local(p) { overlay.burst([Effects.sparkle, Effects.star], si: si, at: pt, count: 4, dx: -12...12, dy: 4...26, duration: 0.8) }
                if Int.random(in: 0..<2) == 0 { overlay.showBubble(["Another one!", "A win for today.", "Flag planted!"].randomElement()!, on: by, seconds: 1.8) }
            case .duckOut(let by):
                overlay.showBubble(["Let's talk it through…", "Okay duck, here's the thing…", "Hmm. Duck time."].randomElement()!, on: by, seconds: 3)
            case .duckCheer(let by):
                overlay.showBubble(["It works!", "Thanks, duck!", "There it is!"].randomElement()!, on: by, seconds: 2.5)
            case .picnicStarted(let p):
                if let (si, pt) = local(p) { overlay.burst([Effects.sparkle, Effects.heart], si: si, at: pt, count: 4, dx: -30...30, dy: 4...30, duration: 1.0) }
                if let c = world.creatures.min(by: { abs($0.pos.x - p.x) + abs($0.pos.y - p.y) < abs($1.pos.x - p.x) + abs($1.pos.y - p.y) }) {
                    overlay.showBubble("Lunchtime! Picnic in the moss.", on: c.id, seconds: 3)
                }
            case .blanketGiven(_, let by):
                overlay.showBubble("It's late… here's a little blanket. Night night.", on: by, seconds: 4)
            case .friendSeed(let by):
                if let by { overlay.showBubble("I brought you a seed from home!", on: by, seconds: 3.5) }
            case .questNag(let by):
                overlay.showBubble(questLine?() ?? "Next step on the board!", on: by, seconds: 9)
            case .questStepDone(let by):
                if let by { overlay.showBubble(["Step done! 🎉", "Another one done!", "Yes! Onward."].randomElement()!, on: by, seconds: 3) }
            case .stretchBreak(let ids):
                for (k, id) in ids.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(k) * 0.4) { [weak self] in
                        self?.overlay.showBubble(["*stretch*", "Break time!", "Ahh."].randomElement()!, on: id, seconds: 1.8)
                    }
                }
            }
        }
    }

    /// The seasons, on their own: now and then a cherry petal (spring), an autumn leaf, or a snowflake (winter) lets
    /// go of a mossy window corner, a corner branch or the hanging house and drifts down. (Summer is calm.)
    fileprivate func renderSeason() {
        let now = CACurrentMediaTime()
        guard now >= nextSeasonDrift, !world.compact else { return }
        let m = world.month
        let spring = [3, 4, 5].contains(m), autumn = [9, 10, 11].contains(m), winter = [12, 1, 2].contains(m)
        guard spring || autumn || winter else { nextSeasonDrift = now + 10; return }
        nextSeasonDrift = now + Double.random(in: autumn ? 1.6...3.5 : 2.2...4.5)
        var anchors: [Vec2] = world.mossVines.compactMap { v in if case .windowSide = v.anchor { return Vec2(v.x, v.top - 4) }; return nil }
        anchors += world.cornerBranches.map { Vec2($0.minX < (world.screens.first.map { $0.minX + $0.w / 2 } ?? 0) ? $0.minX + $0.width * 0.7 : $0.minX + $0.width * 0.3, $0.y + 6) }
        if let n = world.notchHome, world.notchHomeShowing { anchors.append(Vec2(n.houseMinX + 20, n.houseBottom + 40)) }
        guard let a = anchors.randomElement(), let (si, pt) = local(a) else { return }
        let img = spring ? MossArt.petal : autumn ? MossArt.autumnLeaves.randomElement()! : MossArt.snowflake
        overlay.burst([img], si: si, at: pt, count: Int.random(in: 1...2), dx: -60...60, dy: -190 ... -110, duration: 4.2, stagger: 0.5)
    }

    /// Claude's mood, shown by the Gremlet beside its window: a thought cloud while it thinks, a lantern held up
    /// high while it waits for you.
    fileprivate func renderMoods() {
        var alive = Set<Int>()
        let t = CACurrentMediaTime()
        for c in world.creatures where c.homeUntil == nil {
            guard let mood = world.claudeMood(c), let (si, pt) = local(c.pos + Vec2(0, c.species.headTop + 4)) else { continue }
            alive.insert(c.id)
            let key = mood == .waiting ? "lantern" : "thought"
            var e = moodLayers[c.id] ?? {
                let l = pixelLayer(); l.zPosition = 2.7; popIn(l)
                return (l, "")
            }()
            attach(e.layer, si)
            if e.mood != key {
                e.layer.removeAllAnimations()
                e.layer.shadowOpacity = 0
                if mood == .waiting {
                    let img = PropArt.lantern
                    e.layer.contents = img
                    e.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
                    e.layer.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * artScale, height: Double(img.height) * artScale)
                    e.layer.shadowColor = NSColor(red: 1, green: 0.8, blue: 0.35, alpha: 1).cgColor
                    e.layer.shadowOpacity = 0.95; e.layer.shadowRadius = 10; e.layer.shadowOffset = .zero
                    let pulse = CABasicAnimation(keyPath: "shadowRadius"); pulse.fromValue = 6; pulse.toValue = 16
                    pulse.duration = 1.0; pulse.autoreverses = true; pulse.repeatCount = .infinity
                    e.layer.play(pulse, forKey: "pulse")
                } else {
                    e.layer.anchorPoint = CGPoint(x: 0.15, y: 0)
                    e.layer.bounds = CGRect(x: 0, y: 0, width: 17 * 2.0, height: 12 * 2.0)
                }
                e.mood = key
            }
            if mood == .thinking {
                e.layer.contents = MoodArt.thought(dots: Int(t * 2.2) % 4)
                e.layer.position = CGPoint(x: (pt.x + c.facing * 4).rounded(), y: (pt.y + 4 + Motion.wave(t * 1.6) * 1.5).rounded())
            } else {
                // Held up high in both hands, bobbing a little.
                e.layer.position = CGPoint(x: pt.x.rounded(), y: (pt.y - 2 + abs(Motion.wave(t * 2.4)) * 3).rounded())
            }
            moodLayers[c.id] = e
        }
        for (id, e) in moodLayers where !alive.contains(id) { fade(e.layer, to: 0, remove: true); moodLayers[id] = nil }
    }

    /// Fireflies over the moss after dark: a warm dot with a soft glow, blinking on its own rhythm.
    fileprivate func renderFireflies() {
        var alive = Set<Int>()
        let t = CACurrentMediaTime()
        for f in world.fireflies {
            guard let p = world.position(of: f), let (si, pt) = local(p) else { continue }
            alive.insert(f.id)
            let l = fireflyLayers[f.id] ?? {
                let l = CALayer()
                l.bounds = CGRect(x: 0, y: 0, width: 5, height: 5)
                l.cornerRadius = 2.5
                l.backgroundColor = NSColor(red: 0.93, green: 1.0, blue: 0.55, alpha: 1).cgColor
                l.shadowColor = NSColor(red: 0.85, green: 1.0, blue: 0.4, alpha: 1).cgColor
                l.shadowOpacity = 1; l.shadowRadius = 6; l.shadowOffset = .zero
                l.zPosition = 1.35
                l.actions = ["position": NSNull(), "opacity": NSNull()]
                fireflyLayers[f.id] = l
                return l
            }()
            attach(l, si)
            l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded())
            let blink = Motion.reduced ? 0.8 : max(0, sin(t * 1.7 + f.phase))
            l.opacity = Float(0.15 + 0.85 * blink * blink)
        }
        for (id, l) in fireflyLayers where !alive.contains(id) { fade(l, to: 0, remove: true); fireflyLayers[id] = nil }
    }

    fileprivate func renderCornerBranch() {
        let branches = world.cornerBranches
        while cornerBranchLayers.count > branches.count { cornerBranchLayers.removeLast().removeFromSuperlayer() }
        for (i, b) in branches.enumerated() {
            let own = world.screens.first { b.minX >= $0.minX - 1 && b.minX < $0.maxX }
            let fromRight = b.maxX >= (own?.maxX ?? .infinity) - 1 && b.minX > (own?.minX ?? 0) + 1
            guard let (si, pt) = local(Vec2(fromRight ? b.maxX : b.minX, b.y)) else { continue }
            if i >= cornerBranchLayers.count {
                let l = pixelLayer(); l.contents = PodArt.branch
                l.anchorPoint = CGPoint(x: 0, y: 2.0 / 6.0); l.zPosition = 1.2
                popIn(l)
                cornerBranchLayers.append(l)
            }
            let l = cornerBranchLayers[i]
            attach(l, si)
            l.bounds = CGRect(x: 0, y: 0, width: b.width, height: 6 * 5)
            l.setAffineTransform(CGAffineTransform(scaleX: fromRight ? -1 : 1, y: 1))
            l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 1)
        }
    }
}

// MARK: The hut beside Claude's terminal (see Pod.swift)

extension SpectacleRenderer {
    fileprivate func renderPods() {
        var alive = Set<String>()
        let now = CACurrentMediaTime()
        for (n, p) in world.podPlacements.enumerated() {
            guard let (si, tie) = local(p.tie), let (_, edge) = local(Vec2(p.side > 0 ? p.branch.minX : p.branch.maxX, p.branch.y)) else { continue }
            alive.insert(p.project)
            var e = podLayers[p.project] ?? {
                let b = pixelLayer(); b.contents = PodArt.branch; b.bounds = CGRect(x: 0, y: 0, width: 72, height: 18)
                b.anchorPoint = CGPoint(x: 0, y: 2.0 / 6.0); b.zPosition = 1.2
                let pod = pixelLayer(); pod.anchorPoint = CGPoint(x: 0.5, y: 1); pod.zPosition = 1.19
                pod.bounds = CGRect(x: 0, y: 0, width: PodPlacement.podSize.x, height: PodPlacement.podSize.y)
                let rope = CAShapeLayer(); rope.strokeColor = NSColor(red: 0.33, green: 0.58, blue: 0.27, alpha: 1).cgColor
                rope.lineWidth = 2; rope.fillColor = nil; rope.zPosition = 1.18; rope.actions = ["path": NSNull()]
                popIn(b); popIn(pod)
                return (b, pod, rope, "")
            }()
            for l in [e.branch, e.pod, e.rope] as [CALayer] { attach(l, si) }
            let lit = world.claudeWorking || world.isNight
            if e.key != "\(lit)" { e.pod.contents = PodArt.pod(lit: lit); e.key = "\(lit)" }
            // The branch grows out from the window's corner.
            e.branch.setAffineTransform(CGAffineTransform(scaleX: p.side < 0 ? -1 : 1, y: 1))
            e.branch.position = CGPoint(x: edge.x.rounded(), y: (edge.y - 1).rounded())
            // A gentle swing, and a bigger one when the window is dragged.
            let angle = Motion.wave(now * 1.3 + Double(n)) * 0.05 + (windowSway[p.windowID] ?? 0) * 0.9
            let L = PodPlacement.ropeLength
            let top = CGPoint(x: tie.x + CGFloat(sin(angle) * L), y: tie.y - CGFloat(cos(angle) * L))
            e.pod.position = CGPoint(x: top.x.rounded(), y: top.y.rounded())
            e.pod.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(angle)))
            let path = CGMutablePath(); path.move(to: tie); path.addLine(to: top)
            e.rope.path = path
            podLayers[p.project] = e
        }
        for (k, e) in podLayers where !alive.contains(k) {
            fade(e.branch, to: 0, remove: true); fade(e.pod, to: 0, remove: true); e.rope.removeFromSuperlayer(); podLayers[k] = nil
        }
    }
}

// MARK: Things carried overhead on the way to a job

extension SpectacleRenderer {
    fileprivate func renderCarried() {
        // Mowing: clippings fly up behind a Gremlet walking along a mossy window top.
        let now = CACurrentMediaTime()
        for c in world.creatures where c.mowing && c.activity == .walk && now >= nextMowPuff[c.id] ?? 0 {
            nextMowPuff[c.id] = now + 0.22
            if let (si, pt) = local(c.pos + Vec2(-c.facing * c.size.x * 0.3, 2)) {
                overlay.burst([Effects.leaf, Effects.leaf2], si: si, at: pt, count: 1, dx: (c.facing > 0 ? -40 : 10)...(c.facing > 0 ? -10 : 40), dy: 10...36, duration: 0.6)
            }
        }
        var alive = Set<Int>()
        for c in world.creatures {
            // (Watering: the can is in its hand, not over its head.)
            guard let what = c.carrying, c.homeUntil == nil, !(what == "can" && c.workingPose == "water"), let (si, pt) = local(c.pos + Vec2(c.facing * 2, c.species.headTop - 2)) else { continue }
            alive.insert(c.id)
            var e = carryLayers[c.id] ?? { let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = 1.1; popIn(l); return (l, "") }()
            attach(e.layer, si)
            if e.what != what {
                let picked = MossSprout.Kind(rawValue: what)
                let veg = PorchArt.crop(what)
                let img = what == "can" ? PropArt.wateringCan : what == "lantern" ? PropArt.lantern : what == "blanket" ? SproutArt.foldedBlanket : veg ?? picked.map(SproutArt.carried) ?? BonsaiArt.carriedPot
                let k = picked == nil && veg == nil ? 3 : 2
                e.layer.contents = img
                e.layer.bounds = CGRect(x: 0, y: 0, width: img.width * k, height: img.height * k)
                e.what = what
            }
            let bob = c.activity == .walk ? abs(sin(CACurrentMediaTime() * 9 + Double(c.id))) * 2 : 0
            e.layer.setAffineTransform(CGAffineTransform(scaleX: c.facing < 0 ? -1 : 1, y: 1))
            e.layer.position = CGPoint(x: pt.x.rounded(), y: (pt.y + bob).rounded())
            carryLayers[c.id] = e
        }
        for (id, e) in carryLayers where !alive.contains(id) { fade(e.layer, to: 0, remove: true); carryLayers[id] = nil }
    }
}

