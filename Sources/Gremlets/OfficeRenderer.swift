import AppKit
import GremletsCore

/// The Back Office building (BACK-OFFICE.md), standing on the floor in the bottom-right corner of the main screen.
/// Step 1 has one room, the Workshop: little workers at their desks while Claude thinks, the lantern by the door lit
/// when it needs you (or a source sent a warning), a flag on the roof once it's done. Events show as a small card
/// over the roof for a few seconds; good ones sparkle; info ones puff from the chimney. Hidden in full screen.
final class OfficeRenderer {
    unowned let overlay: OverlayController
    let world: World
    let office: Office
    var visible: () -> Bool = { true }
    private var layer: CALayer?
    private var glow: CAGradientLayer?
    private var card: CALayer?
    private var cardUntil = 0.0
    private var key = ""

    init(overlay: OverlayController, world: World, office: Office) { self.overlay = overlay; self.world = world; self.office = office }

    /// Where it stands (global): the bottom-left of the building.
    var spot: Vec2? {
        guard let s = world.screens.first, !world.compact else { return nil }
        return Vec2(s.maxX - 100, s.minY)
    }
    static let k = 2.0

    private func local(_ p: Vec2) -> (Int, CGPoint)? {
        let refs = overlay.screenRefs
        guard !refs.isEmpty else { return nil }
        let si = overlay.screenIndexFor(p)
        let o = refs[si].frame.origin
        return (si, CGPoint(x: p.x - o.x, y: p.y - o.y))
    }

    private func attach(_ l: CALayer, _ si: Int) {
        let refs = overlay.screenRefs
        guard si < refs.count else { return }
        if l.superlayer !== refs[si].root { l.removeFromSuperlayer(); refs[si].root.addSublayer(l) }
        l.contentsScale = refs[si].scale
    }

    func render() {
        let now = Date().timeIntervalSince1970
        guard visible(), let p = spot, let (si, pt) = local(p) else {
            layer?.removeFromSuperlayer(); layer = nil; glow?.removeFromSuperlayer(); glow = nil; card?.removeFromSuperlayer(); card = nil
            return
        }
        let l = layer ?? {
            let l = CALayer(); l.magnificationFilter = .nearest; l.anchorPoint = .zero; l.zPosition = 1.31   // in front of the floor moss
            l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
            return l
        }()
        attach(l, si)
        let workers = min(3, office.workersAtDesks), lit = office.lanternOn(.workshop, now: now), flag = office.flagUp(now: now)
        let frame = workers > 0 ? Int(CACurrentMediaTime() * 2.5) % 2 : 0
        let k = "\(workers)\(lit)\(flag)\(frame)\(world.isNight)"
        if k != key {
            let img = OfficeArt.building(workers: workers, lantern: lit, flag: flag, frame: frame, night: world.isNight)
            l.contents = img
            l.bounds = CGRect(x: 0, y: 0, width: Double(img.width) * Self.k, height: Double(img.height) * Self.k)
            key = k
        }
        l.position = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 2)
        layer = l
        // The lantern's glow.
        let g = glow ?? {
            let g = CAGradientLayer(); g.type = .radial; g.zPosition = 1.305
            g.colors = [NSColor(red: 1, green: 0.82, blue: 0.42, alpha: 0.5).cgColor, NSColor(red: 1, green: 0.75, blue: 0.3, alpha: 0).cgColor]
            g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
            g.bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
            g.actions = ["position": NSNull(), "opacity": NSNull(), "hidden": NSNull()]
            return g
        }()
        attach(g, si)
        g.isHidden = !lit
        g.position = CGPoint(x: pt.x + 30 * Self.k, y: pt.y + 10 * Self.k)
        g.opacity = Float(0.8 + 0.2 * sin(CACurrentMediaTime() * 5))
        glow = g
        if let c = card {
            attach(c, si)
            let half = c.bounds.width / 2, sw = overlay.screenRefs[si].frame.width
            c.position = CGPoint(x: min(max(pt.x + 17 * Self.k, half + 6), sw - half - 6), y: pt.y + 34 * Self.k)
            if CACurrentMediaTime() > cardUntil { c.removeFromSuperlayer(); card = nil }
        }
    }

    /// Acts out what the office decided about an event.
    func show(_ r: OfficeReaction) {
        guard visible(), let p = spot, let (si, pt) = local(p) else { return }
        let e = r.event
        switch r {
        case .animate:
            overlay.burst([Effects.dust], si: si, at: CGPoint(x: pt.x + 7 * Self.k, y: pt.y + 28 * Self.k), count: 3, dx: -4...10, dy: 14...30, duration: 1.6, stagger: 0.25)
        case .sparkle:
            overlay.burst([Effects.sparkle, Effects.smallStar], si: si, at: CGPoint(x: pt.x + 17 * Self.k, y: pt.y + 22 * Self.k), count: 6, dx: -30...30, dy: 4...30, duration: 1.0, stagger: 0.08)
        case .lantern, .urgent:
            overlay.burst([Effects.sparkle], si: si, at: CGPoint(x: pt.x + 30 * Self.k, y: pt.y + 10 * Self.k), count: 2, dx: -6...6, dy: 0...10, duration: 0.8)
        }
        showCard(e, si: si)
    }

    /// A small paper card over the roof with the event's title, for a few seconds.
    private func showCard(_ e: OfficeEvent, si: Int) {
        card?.removeFromSuperlayer()
        let scale = overlay.screenRefs[si].scale
        guard let img = OfficeArt.card(e, scale: scale) else { return }
        let c = CALayer(); c.zPosition = 1.6; c.anchorPoint = CGPoint(x: 0.5, y: 0)
        c.contents = img
        c.bounds = CGRect(x: 0, y: 0, width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        c.actions = ["position": NSNull()]
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.25
        c.add(a, forKey: "in")
        card = c
        cardUntil = CACurrentMediaTime() + (e.severity == .info ? 4 : 7)
    }
}

enum OfficeArt {
    private static var cache: [String: CGImage] = [:]

    /// The building (34 × 30 px): moss roof with a chimney and a flagpole, the Workshop window with three desks, the
    /// door with its lantern.
    static func building(workers: Int, lantern: Bool, flag: Bool, frame: Int, night: Bool) -> CGImage {
        let key = "b\(workers)\(lantern)\(flag)\(frame)\(night)"
        if let c = cache[key] { return c }
        var cv = PixelCanvas(34, 30)
        // Walls and a stone footing.
        cv.rect(2, 0, 30, 19, 0xB8875A)
        for y in stride(from: 3, to: 19, by: 4) { cv.rect(2, y, 30, 1, 0xA5764C) }
        cv.rect(2, 0, 30, 2, 0x8A7A68)
        // The moss roof, a clay chimney and the flagpole.
        cv.rect(15, 19, 2, 1, 0xB8875A)
        for (i, y) in (19...25).enumerated() { cv.rect(1 + i, y, 32 - 2 * i, 1, i == 0 ? 0x4C8A3A : (i % 2 == 0 ? 0x6CC04A : 0x7FCB5A)) }
        cv.rect(6, 22, 3, 6, 0xB0603A); cv.rect(6, 27, 3, 1, 0x8A4A2E)
        cv.rect(27, 25, 1, 5, 0x6B4428)
        if flag { cv.rect(28, 26, 4, 3, 0x5FAF4A); cv.set(28, 28, 0x9BDB6E); cv.set(31, 26, 0x4C8A3A) }
        // The Workshop window: three desks, a worker at each while Claude thinks.
        let glass: UInt32 = night ? 0xFFD36B : (workers > 0 ? 0xF2E3B0 : 0x5A6A88)
        cv.rect(4, 5, 17, 12, 0x6B4428)
        cv.rect(5, 6, 15, 10, glass)
        for (i, x) in [6, 11, 16].enumerated() {
            if i < workers {
                let bob = (frame + i) % 2
                cv.rect(x, 9 + bob, 3, 3, 0x8BD66A); cv.set(x + 1, 12 + bob, 0x5E9E46)
                cv.set(x, 10 + bob, 0x2A1A10); cv.set(x + 2, 10 + bob, 0x2A1A10)
            }
            cv.rect(x - 1, 7, 5, 2, 0x8A5A35); cv.set(x + 3, 9, 0xF6EFDF)   // the desk, a page on it
        }
        // The door, a small sign over it, and the lantern on its bracket.
        cv.rect(23, 2, 6, 10, 0x6B4428); cv.rect(24, 3, 4, 8, 0x8A5A35); cv.set(27, 6, 0xE0B04A)
        cv.rect(22, 13, 8, 3, 0xC9A15A); cv.rect(23, 14, 6, 1, 0x8A5A35)
        cv.rect(30, 12, 2, 1, 0x3A2A1C); cv.set(30, 11, 0x3A2A1C)
        cv.rect(29, 8, 3, 3, lantern ? 0xFFC845 : 0x8A7A58); cv.set(30, 9, lantern ? 0xFFF0B8 : 0x9A8A68)
        cv.outline(0.7)
        let img = cv.image
        cache[key] = img
        return img
    }

    /// A small paper card: a coloured dot for the severity, the title, and the detail or amount underneath.
    static func card(_ e: OfficeEvent, scale: CGFloat) -> CGImage? {
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold), small = NSFont.systemFont(ofSize: 10)
        let sub = e.detail ?? e.amount.map { String(format: "%.2f", $0) }
        let tw = (e.title as NSString).size(withAttributes: [.font: font]).width
        let sw = sub.map { ($0 as NSString).size(withAttributes: [.font: small]).width } ?? 0
        let w = min(260, max(tw, sw) + 30), h: CGFloat = sub == nil ? 24 : 38
        guard let ctx = CGContext(data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let r = CGRect(x: 1, y: 1, width: w - 2, height: h - 2)
        ctx.setFillColor(NSColor(red: 0.96, green: 0.93, blue: 0.86, alpha: 0.96).cgColor)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil)); ctx.fillPath()
        ctx.setStrokeColor(NSColor(red: 0.79, green: 0.63, blue: 0.35, alpha: 1).cgColor); ctx.setLineWidth(1.2)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil)); ctx.strokePath()
        let dot: NSColor = [.info: NSColor(red: 0.55, green: 0.62, blue: 0.75, alpha: 1), .good: NSColor(red: 0.37, green: 0.69, blue: 0.29, alpha: 1),
                            .warn: NSColor(red: 0.95, green: 0.70, blue: 0.20, alpha: 1), .urgent: NSColor(red: 0.88, green: 0.30, blue: 0.25, alpha: 1)][e.severity]!
        ctx.setFillColor(dot.cgColor); ctx.fillEllipse(in: CGRect(x: 8, y: h - 16, width: 7, height: 7))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let ink = NSColor(red: 0.29, green: 0.20, blue: 0.13, alpha: 1)
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: e.title, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: p]).draw(in: CGRect(x: 20, y: h - 19, width: w - 26, height: 15))
        if let sub { NSAttributedString(string: sub, attributes: [.font: small, .foregroundColor: ink.withAlphaComponent(0.7), .paragraphStyle: p]).draw(in: CGRect(x: 20, y: 5, width: w - 26, height: 14)) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
