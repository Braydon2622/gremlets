// Back Office only: left out of public builds (scripts/bundle.sh --public).
#if !PUBLIC_BUILD
import AppKit
import GremletsCore

/// "Open the Back Office": the building big and live in its own window, with today at a glance and the latest events
/// underneath, so everything the crew and the feeds are doing reads as one place. Updates a few times a second while
/// it's open, nothing while it's closed.
final class OfficeWindow: NSObject, NSWindowDelegate {
    private let office: Office
    private let scene: () -> OfficeScene
    private var window: NSWindow?
    private var art: CALayer?
    private var summary: NSTextField?
    private var feed: NSTextField?
    private var timer: Timer?
    private var lastFeed = ""

    init(office: Office, scene: @escaping () -> OfficeScene) { self.office = office; self.scene = scene }

    func show() {
        if window == nil {
            let k = 5.0
            let artW = Double(OfficeArt.width) * k, artH = Double(OfficeArt.height) * k
            let H = 640.0
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: artW + 300, height: H), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Back Office"
            w.isReleasedWhenClosed = false
            w.delegate = self
            let root = NSView(frame: w.contentRect(forFrameRect: w.frame))
            root.wantsLayer = true
            root.layer?.backgroundColor = NSColor(red: 0.93, green: 0.95, blue: 0.97, alpha: 1).cgColor
            let host = NSView(frame: NSRect(x: 20, y: (H - artH) / 2, width: artW, height: artH))
            host.wantsLayer = true
            let l = CALayer(); l.frame = host.bounds; l.magnificationFilter = .nearest; l.actions = ["contents": NSNull()]
            host.layer?.addSublayer(l)
            art = l
            root.addSubview(host)
            let sum = NSTextField(wrappingLabelWithString: "")
            sum.frame = NSRect(x: artW + 36, y: H - 330, width: 250, height: 316)
            sum.font = .systemFont(ofSize: 12); sum.textColor = NSColor(red: 0.2, green: 0.25, blue: 0.22, alpha: 1)
            root.addSubview(sum); summary = sum
            let fd = NSTextField(wrappingLabelWithString: "")
            fd.frame = NSRect(x: artW + 36, y: 20, width: 250, height: H - 360)
            fd.font = .systemFont(ofSize: 11); fd.textColor = NSColor(red: 0.35, green: 0.38, blue: 0.36, alpha: 1)
            root.addSubview(fd); feed = fd
            w.contentView = root
            w.center()
            window = w
        }
        tick()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 8, repeats: true) { [weak self] _ in self?.tick() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        office.readLetters()
    }

    func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil }

    private func tick() {
        guard let window, window.isVisible || timer == nil else { timer?.invalidate(); timer = nil; return }
        art?.contents = OfficeArt.building(scene())
        let now = Date().timeIntervalSince1970
        let r = office.report(now: now)
        func money(_ v: Double) -> String { (v < 0 ? "-" : "") + String(format: "$%.2f", abs(v)) }
        var lines = ["Today in the Back Office", ""]
        if office.liveRooms.contains(.workshop) { lines.append("🛠 Workshop: \(office.workersAtDesks) at their desks · \(r.claudeDone) task\(r.claudeDone == 1 ? "" : "s") done") }
        if office.liveRooms.contains(.railroad) { lines.append("🚂 Railroad: \(r.sales) sale\(r.sales == 1 ? "" : "s") · \(money(r.salesTotal))" + (office.signalOn(now: now) ? " · 🔴 a listing needs a look" : "")) }
        if office.liveRooms.contains(.aquarium) { lines.append("🐟 Aquarium: \(r.bots) bot\(r.bots == 1 ? "" : "s") · \(money(r.pnl))" + (r.botTrouble > 0 ? " · \(r.botTrouble) paused or erroring" : "")) }
        if office.liveRooms.contains(.postOffice) { lines.append("🕊 Post Office: \(office.letters.count) letter\(office.letters.count == 1 ? "" : "s")") }
        if office.liveRooms.contains(.board) {
            lines.append("📌 Notice Board: \(r.reminders) reminder\(r.reminders == 1 ? "" : "s") · \(r.updates) update\(r.updates == 1 ? "" : "s")")
            for n in office.notes.suffix(5).reversed() { lines.append("   " + (n.reminder ? "• " : "✦ ") + n.title) }
        }
        if office.liveRooms.contains(.farm) { lines.append("🌻 Rooftop Farm: \(r.farmTrades) trade\(r.farmTrades == 1 ? "" : "s") · \(money(r.farmPnl))" + (office.farmHealthy ? "" : " · 🚧 needs a look")) }
        if office.liveRooms.contains(.factory) { lines.append("🏭 Factory: \(r.runs) run\(r.runs == 1 ? "" : "s")" + (r.runsFailed > 0 ? " · \(r.runsFailed) failed" : "")) }
        summary?.stringValue = lines.joined(separator: "\n")
        let f = DateFormatter(); f.dateFormat = "h:mm a"
        let recent = office.log.suffix(14).reversed().map { e in
            "\(f.string(from: Date(timeIntervalSince1970: e.at)))  \(e.title)" + (e.detail.map { " · \($0)" } ?? "")
        }
        let text = recent.isEmpty ? "No events yet. Scripts report to the door (see Settings), or try the demo: gremlet office demo." : "Latest\n" + recent.joined(separator: "\n")
        if text != lastFeed { feed?.stringValue = text; lastFeed = text }
    }
}

/// The daily report card (6pm): the building as it stands and today's numbers, saved to Pictures › Gremlets ›
/// Back Office like the session recap cards.
enum OfficeReportCard {
    static func make(_ office: Office, scene: OfficeScene, now: Double = Date().timeIntervalSince1970) -> URL? {
        let W = 1200, H = 675
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(red: 0.93, green: 0.96, blue: 0.99, alpha: 1), CGColor(red: 0.99, green: 0.94, blue: 0.86, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: H), end: .zero, options: [])
        ctx.setFillColor(CGColor(red: 0.42, green: 0.70, blue: 0.32, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: 60))
        ctx.interpolationQuality = .none
        let img = OfficeArt.building(scene)
        let k = 6.0
        ctx.draw(img, in: CGRect(x: 40, y: 60, width: Double(img.width) * k, height: Double(img.height) * k))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let ink = NSColor(red: 0.18, green: 0.2, blue: 0.24, alpha: 1)
        let df = DateFormatter(); df.dateStyle = .full
        NSAttributedString(string: "Today in the Back Office", attributes: [.font: NSFont.systemFont(ofSize: 30, weight: .heavy), .foregroundColor: ink]).draw(at: NSPoint(x: 790, y: H - 80))
        NSAttributedString(string: df.string(from: Date(timeIntervalSince1970: now)), attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: ink.withAlphaComponent(0.6)]).draw(at: NSPoint(x: 802, y: H - 108))
        let r = office.report(now: now)
        func money(_ v: Double) -> String { (v < 0 ? "-" : "") + String(format: "$%.2f", abs(v)) }
        let rows: [(String, String)] = [
            ("Claude tasks finished", "\(r.claudeDone)"),
            ("Sales", "\(r.sales) · \(money(r.salesTotal))"),
            ("Bot P&L", r.bots == 0 ? "—" : money(r.pnl)),
            ("Messages", "\(r.messages)"),
            ("Farm", r.farmTrades == 0 ? "—" : "\(r.farmTrades) trade\(r.farmTrades == 1 ? "" : "s") · \(money(r.farmPnl))"),
            ("Workflow runs", r.runs == 0 ? "—" : "\(r.runs)" + (r.runsFailed > 0 ? " (\(r.runsFailed) failed)" : "")),
        ]
        var y = Double(H) - 170
        for (a, b) in rows {
            NSAttributedString(string: a, attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: ink.withAlphaComponent(0.65)]).draw(at: NSPoint(x: 802, y: y))
            NSAttributedString(string: b, attributes: [.font: NSFont.systemFont(ofSize: 28, weight: .bold), .foregroundColor: ink]).draw(at: NSPoint(x: 802, y: y - 34))
            y -= 82
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let out = ctx.makeImage() else { return nil }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Gremlets/Back Office", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let url = dir.appendingPathComponent("Back Office \(f.string(from: Date(timeIntervalSince1970: now))).png")
        guard let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil else { return nil }
        return url
    }
}
#endif
