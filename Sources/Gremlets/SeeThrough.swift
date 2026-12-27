import AppKit
import GremletsCore

/// Never in the way of the screen. **Round your mouse** there's a clear bubble through any grown tree it's over, so you
/// can see (and click) what's behind it. The hanging houses, and the branches, ledges and platforms at the sides, are
/// small, so **as your mouse comes near** the whole thing goes faint. **While you type** to an AI, the moss opens up over its chat box and nowhere else.
final class SeeThrough {
    /// How far round the pointer it's clear, and trees shorter than this don't need it.
    static let radius: CGFloat = 58, tall: CGFloat = 64

    private var holed: [ObjectIdentifier: (layer: CALayer, mask: CAGradientLayer)] = [:]
    private var cut: [ObjectIdentifier: (layer: CALayer, mask: CALayer)] = [:]
    /// The pointer is over a grown tree right now: clicks belong to what's behind it.
    var overTree: Bool { !holed.isEmpty }
    /// Clear, or gone faint, where the pointer is.
    func isClear(_ l: CALayer) -> Bool { holed[ObjectIdentifier(l)] != nil || isFaint(l) }

    // MARK: The bubble round your mouse

    func look(at p: CGPoint, trees: [CALayer]) {
        // (Hold ⌥ to click the tree itself.)
        let on = !NSEvent.modifierFlags.contains(.option)
        var still = Set<ObjectIdentifier>()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in trees where on && !l.isHidden && l.bounds.height * abs(l.affineTransform().d) >= Self.tall {
            guard let root = l.superlayer else { continue }
            // Opens when the pointer gets to the tree, and stays while its edge still reaches in.
            let id = ObjectIdentifier(l), open = holed[id] != nil
            guard l.frame.insetBy(dx: open ? -Self.radius * 0.4 : 0, dy: open ? -Self.radius * 0.4 : 0).contains(p) else { continue }
            still.insert(id)
            let at = l.convert(p, from: root), b = l.bounds
            let m = holed[id]?.mask ?? {
                let m = CAGradientLayer()
                m.type = .radial
                m.colors = [0, 0, 1].map { NSColor(white: 0, alpha: $0).cgColor }
                m.locations = [0, 0.8, 1]
                m.actions = ["startPoint": NSNull(), "endPoint": NSNull(), "bounds": NSNull(), "position": NSNull()]
                return m
            }()
            m.frame = b
            let start = CGPoint(x: (at.x - b.minX) / b.width, y: (at.y - b.minY) / b.height)
            let end = CGPoint(x: start.x + Self.radius / b.width, y: start.y + Self.radius / b.height)
            m.startPoint = start; m.endPoint = end
            if !open {
                let a = CABasicAnimation(keyPath: "endPoint")
                a.fromValue = CGPoint(x: start.x + 1 / b.width, y: start.y + 1 / b.height); a.toValue = end; a.duration = 0.14
                m.add(a, forKey: "open")
                l.mask = m
                holed[id] = (l, m)
            }
        }
        for (id, h) in holed where !still.contains(id) { if h.layer.mask === h.mask { h.layer.mask = nil }; holed[id] = nil }
        CATransaction.commit()
    }

    // MARK: Houses and platforms, faint while your mouse is near

    /// One house or platform: the parts that say how near you are, and everything that goes faint with them.
    struct Thing { var id: String; var body: [CALayer]; var with: [CALayer] = [] }
    /// How near is near, and how faint it goes.
    static let near: CGFloat = 46, faint: Float = 0.13

    private var faded: [String: [CALayer]] = [:]
    /// Faded things on this screen (root points), for whoever's standing on one.
    private(set) var clearings: [CGRect] = []
    func isFaint(_ l: CALayer?) -> Bool { l.map { x in faded.values.contains { $0.contains { $0 === x } } } ?? false }

    func approach(_ p: CGPoint?, things: [Thing]) {
        let on = !NSEvent.modifierFlags.contains(.option)
        var still = Set<String>()
        clearings = []
        for t in things where on {
            guard let p else { break }
            let open = faded[t.id] != nil, r = Self.near + (open ? 14 : 0)
            let frames = t.body.filter { !$0.isHidden && $0.superlayer != nil }.map(\.frame)
            guard frames.contains(where: { $0.insetBy(dx: -r, dy: -r).contains(p) }) else { continue }
            still.insert(t.id)
            clearings += frames
            let all = t.body + t.with
            for l in all where l.opacity != Self.faint { ease(l, to: Self.faint) }
            for l in faded[t.id] ?? [] where !all.contains(where: { $0 === l }) { ease(l, to: 1) }
            faded[t.id] = all
        }
        for (id, ls) in faded where !still.contains(id) {
            faded[id] = nil
            for l in ls where l.superlayer != nil && l.opacity == Self.faint && !isFaint(l) { ease(l, to: 1) }
        }
    }

    private func ease(_ l: CALayer, to: Float) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = l.presentation()?.opacity ?? l.opacity; a.toValue = to; a.duration = to < 1 ? 0.14 : 0.25
        CATransaction.begin(); CATransaction.setDisableActions(true); l.opacity = to; CATransaction.commit()
        l.add(a, forKey: "near")
    }

    // MARK: The moss over the chat box

    /// `box` in the root layer's points; nil when you're not typing.
    func clear(_ box: CGRect?, moss: [CALayer], root: CALayer?) {
        guard box != nil || !cut.isEmpty else { return }
        var still = Set<ObjectIdentifier>()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let box, let root {
            for l in moss where l.superlayer === root && l.frame.intersects(box) {
                let id = ObjectIdentifier(l); still.insert(id)
                let r = l.convert(box, from: root), b = l.bounds.insetBy(dx: -8, dy: -8)
                let m = cut[id]?.mask ?? {
                    let m = CALayer()
                    let around = CAShapeLayer(); around.fillRule = .evenOdd
                    m.addSublayer(around); m.addSublayer(CALayer())
                    return m
                }()
                guard let around = m.sublayers?.first as? CAShapeLayer, let inside = m.sublayers?.last else { continue }
                m.frame = b
                let hole = r.offsetBy(dx: -b.minX, dy: -b.minY)
                let path = CGMutablePath(); path.addRect(CGRect(origin: .zero, size: b.size)); path.addRect(hole)
                around.frame = CGRect(origin: .zero, size: b.size); around.path = path
                inside.frame = hole; inside.backgroundColor = .black
                if cut[id] == nil {
                    inside.opacity = 0
                    inside.add(Self.fade(1, 0), forKey: "fade")
                    l.mask = m
                    cut[id] = (l, m)
                }
            }
        }
        for (id, c) in cut where !still.contains(id) {
            cut[id] = nil
            guard c.layer.mask === c.mask else { continue }
            // It closes over again.
            c.mask.sublayers?.last?.opacity = 1
            c.mask.sublayers?.last?.add(Self.fade(0, 1), forKey: "fade")
            let l = c.layer, m = c.mask
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                if l.mask === m, self?.cut[id] == nil { l.mask = nil }
            }
        }
        CATransaction.commit()
    }

    private static func fade(_ a: Float, _ b: Float) -> CABasicAnimation {
        let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = a; f.toValue = b; f.duration = 0.15
        return f
    }
}

extension OverlayController {
    /// Every tree on this screen: the grove's, the projects' bonsai and the ones holding up a branch shelf.
    private var trees: [CALayer] { fx.treeLayers + bonsaiFX.treeLayers + shelfTrees }

    func updateSeeThrough() {
        guard let cur = pretendMouse.map({ Vec2($0.x, $0.y) }) ?? world.cursor, let s = screenRefs.first(where: { $0.frame.contains(CGPoint(x: cur.x, y: cur.y)) }) else { seeThrough.look(at: .zero, trees: []); seeThrough.approach(nil, things: []); return }
        let p = CGPoint(x: cur.x - s.frame.minX, y: cur.y - s.frame.minY), now = CACurrentMediaTime()
        // (Pointer still: a look now and then does, for what moves under it.)
        if p == seenThroughAt, now - seenThroughTime < 0.15 { return }
        seenThroughAt = p; seenThroughTime = now
        seeThrough.look(at: p, trees: paused ? [] : trees.filter { $0.superlayer === s.root })
        // (What sits on a house's porch or hangs under it goes with the house it's nearest to.)
        var things = fx.seeThroughThings + (paused ? [] : bonsaiFX.ledgeThings + platformThings)
        let loose = paused ? [] : ecoFX.onTheHouses
        for i in things.indices where things[i].id.hasPrefix("house") {
            guard let art = things[i].body.first else { continue }
            things[i].with += loose.filter { $0.superlayer === art.superlayer && art.frame.insetBy(dx: -20, dy: -34).contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        }
        seeThrough.approach(p, things: things.filter { $0.body.first?.superlayer === s.root })
    }

    /// On a house or platform that's gone faint: whoever stands there goes faint too.
    func isInTheWay(_ c: Creature, _ at: CGPoint) -> Bool {
        World.isNotchOwner(c.groundOwner) && seeThrough.clearings.contains { $0.insetBy(dx: -8, dy: -30).contains(at) }
    }

    func clearMossOverChat() {
        let z = world.chatBoxZone
        let s = z.flatMap { z in screenRefs.first { $0.frame.contains(CGPoint(x: z.x + z.w / 2, y: z.y + z.h / 2)) } }
        let now = CACurrentMediaTime()
        let box = z.flatMap { z in s.map { CGRect(x: z.minX - $0.frame.minX, y: z.minY - $0.frame.minY, width: z.w, height: z.h) } }
        if box == clearedBox, now - clearedTime < 0.1 { return }
        clearedBox = box; clearedTime = now
        seeThrough.clear(box, moss: fx.allMoss, root: s?.root)
    }
}
