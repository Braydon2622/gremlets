#if DEBUG
import AppKit
import GremletsCore

/// Test builds only: plays something out frame by frame (the pointer's part too) and draws a strip of close-ups, so how
/// it moves can be looked at however slow the Mac is. `/film?do=throw&who=loglet&path=/private/tmp/…png`
extension OverlayController {
    func film(_ q: [String: String], prepare: (Creature) -> Void = { _ in }, step: () -> Void) -> String? {
        guard let path = q["path"], path.hasPrefix("/private/tmp/"), let scr = screenRefs.first,
              let c = world.creatures.first(where: { q["who"] == nil || $0.species.id == q["who"] }) else { return nil }
        let act = q["do"] ?? "throw", every = max(1, Int(q["every"] ?? "") ?? 4), n = min(900, Int(q["n"] ?? "") ?? 96)
        let cell = Double(q["cell"] ?? "") ?? 110, follow = q["cam"] != "still"
        prepare(c)
        let start = c.pos, grab = c.pos + Vec2(0, c.size.y * 0.3), speed = Double(q["speed"] ?? "") ?? 1200
        var shots: [CGImage] = [], notes: [String] = [], pointer: Vec2?
        for f in 0..<n {
            let t = Double(f) / 60
            switch act {
            case "carry", "throw":   // up, back and forth, then let go at `speed`
                let p: Vec2
                if f < 12 { p = grab + Vec2(0, t * 500) }
                else if act == "carry" || f < 40 { p = grab + Vec2(sin((t - 0.2) * 7) * 110, 100) }
                else { let k = Double(f - 40) / 60; p = grab + Vec2(sin((40.0 / 60 - 0.2) * 7) * 110 + k * speed * 0.7, 100 + k * speed * 0.7) }
                if f == 0 { send(.leftMouseDown, p, t) }
                if act == "carry" || f < 48 { send(.leftMouseDragged, p, t); pointer = p }
                if act == "throw", f == 48 { send(.leftMouseUp, p, t); pointer = nil }
            case "pet":   // rest on it, then rub from side to side
                let rub = f < 30 ? 0 : sin(Double(f - 30) * 0.35) * 9
                let p = grab + Vec2(rub, -c.size.y * 0.08)
                pointer = p
            case "turn":   // the pointer hops from one side to the other
                pointer = c.pos + Vec2(f / 60 % 2 == 0 ? 90 : -90, 30)
            default: break
            }
            pretendMouse = pointer.map { CGPoint(x: $0.x, y: $0.y) }
            world.cursor = pointer
            if pointer != nil { mouseMoved(); updateClickThrough() }
            world.youAreTyping = q["typing"] == "1"
            step()
            render()
            CATransaction.flush()
            if f % every == 0 {
                let at = follow ? c.pos : start, o = Vec2(at.x - scr.frame.minX - cell / 2, at.y - scr.frame.minY - cell * 0.3)
                if let img = closeUp(scr.root, CGRect(x: o.x, y: o.y, width: cell, height: cell), pointer.map { CGPoint(x: $0.x - scr.frame.minX, y: $0.y - scr.frame.minY) }) { shots.append(img) }
                notes.append(String(format: "%d:%@ x%.0f y%.0f lean%.0f", f, c.animationName, c.pos.x, c.pos.y, c.lean * 180 / .pi))
            }
            Thread.sleep(forTimeInterval: 1.0 / 60)
        }
        if act == "carry", let p = pointer { send(.leftMouseUp, p, Double(n) / 60 + 1) }
        pretendMouse = nil
        let across = 10, side = Int(cell * 2), rows = (shots.count + across - 1) / across
        guard rows > 0, let ctx = CGContext(data: nil, width: across * side, height: rows * side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (i, s) in shots.enumerated() { ctx.draw(s, in: CGRect(x: i % across * side, y: (rows - 1 - i / across) * side, width: side - 2, height: side - 2)) }
        if let img = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)) }
        return notes.joined(separator: "\n")
    }

    /// A real mouse event, through the window and the view it lands on, like one from the system.
    private func send(_ kind: NSEvent.EventType, _ p: Vec2, _ t: Double) {
        guard let w = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first(where: { $0.frame.contains(CGPoint(x: p.x, y: p.y)) }),
              let e = NSEvent.mouseEvent(with: kind, location: w.convertPoint(fromScreen: CGPoint(x: p.x, y: p.y)), modifierFlags: [], timestamp: t,
                                         windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1) else { return }
        w.sendEvent(e)
    }

    private func closeUp(_ root: CALayer, _ r: CGRect, _ pointer: CGPoint?) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(r.width * 2), height: Int(r.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.62, green: 0.69, blue: 0.76, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: r.width * 2, height: r.height * 2))
        ctx.scaleBy(x: 2, y: 2); ctx.translateBy(x: -r.minX, y: -r.minY)
        ctx.interpolationQuality = .none
        // (Only what's in view, in order of depth.)
        for l in (root.sublayers ?? []).enumerated().sorted(by: { ($0.element.zPosition, $0.offset) < ($1.element.zPosition, $1.offset) }).map(\.element) where !l.isHidden && l.frame.insetBy(dx: -60, dy: -60).intersects(r) {
            let p = l.presentation() ?? l
            ctx.saveGState()
            ctx.translateBy(x: p.position.x, y: p.position.y)
            ctx.concatenate(p.affineTransform())
            ctx.translateBy(x: -p.anchorPoint.x * p.bounds.width, y: -p.anchorPoint.y * p.bounds.height)
            ctx.setAlpha(CGFloat(p.opacity))
            p.render(in: ctx)
            ctx.restoreGState()
        }
        if let p = pointer { ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0.4, alpha: 1)); ctx.fillEllipse(in: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)) }
        return ctx.makeImage()
    }
}
#endif
