import AppKit
import CoreImage
import GremletsCore

/// The Mac half of the iPhone widget (ios/, see WidgetNote.swift). Pairing makes a private room and secret; the
/// secret goes into the Keychain and leaves this Mac only inside the QR code. While paired, the Mac posts a sealed
/// snapshot to ntfy when the scene changes (at most once a minute) and every 15 minutes as a heartbeat, so the widget
/// can tell a quiet Mac from a sleeping one.
final class WidgetLink {
    private let roomKey = "widget.room", secretKey = "widget.secret"
    private let doneDayKey = "widget.doneDay", doneCountKey = "widget.doneCount"
    // Every post counts against the relay's daily quota (RelayBudget.swift). Alerts, the Live Activity and widget
    // redraws go through Apple's pushes, so the widget note can be unhurried.
    static let minGap: Double = 15 * 60
    static let forcedGap: Double = 4 * 60
    static let heartbeat: Double = 30 * 60

    private(set) var pairing: WidgetPairing?
    private var lastSent: WidgetSnapshot?
    private var lastSentAt: Double = 0

    init() {
        if let room = UserDefaults.standard.string(forKey: roomKey), let s = Secrets.get(secretKey) {
            pairing = WidgetPairing(room: room, secret: s)
        }
    }

    var isPaired: Bool { pairing != nil }

    /// Makes a new pairing (replacing any old one, which unpairs that phone).
    func pair() {
        let p = WidgetPairing.new()
        guard Secrets.set(p.secret, for: secretKey) else { return }
        UserDefaults.standard.set(p.room, forKey: roomKey)
        pairing = p
        lastSent = nil; lastSentAt = 0
    }

    /// Takes the iPhone's own code as this Mac's pairing (the phone made it; see WidgetPairing.mainLink).
    func adopt(_ p: WidgetPairing) {
        guard Secrets.set(p.secret, for: secretKey) else { return }
        UserDefaults.standard.set(p.room, forKey: roomKey)
        pairing = p
        lastSent = nil; lastSentAt = 0
    }

    func unpair() {
        Secrets.delete(secretKey)
        UserDefaults.standard.removeObject(forKey: roomKey)
        pairing = nil; lastSent = nil
    }

    // MARK: Claude tasks finished today

    var doneToday: Int {
        UserDefaults.standard.string(forKey: doneDayKey) == Self.today ? UserDefaults.standard.integer(forKey: doneCountKey) : 0
    }

    func countDone() {
        UserDefaults.standard.set(doneToday + 1, forKey: doneCountKey)
        UserDefaults.standard.set(Self.today, forKey: doneDayKey)
    }

    private static var today: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date())
    }

    // MARK: Snapshot

    static func doing(_ c: Creature) -> WidgetSnapshot.Doing {
        if c.isAsleep || c.isDozingAtWork { return .sleeping }
        if let job = c.job { return job.kind == .claude ? .working : .gardening }
        switch c.activity {
        case .dance, .run, .special, .react, .pet, .wave, .follow: return .playing
        default: return .wandering
        }
    }

    /// Posts `snap` if it shows something new, or the heartbeat is due. A Claude change (`claude`) goes out after
    /// 30 seconds instead of 10 minutes, so "Claude needs you" reaches the phone on its next redraw. Anything held
    /// back goes out on a later call (the app offers a snapshot every second).
    func offer(_ snap: WidgetSnapshot, claude: Bool = false, sent: @escaping () -> Void = {}) {
        guard let pairing else { return }
        let now = snap.at
        let claudeChanged = lastSent.map { snap.sessions != $0.sessions || snap.doneToday != $0.doneToday } ?? true
        let changed = lastSent.map { !snap.sameScene(as: $0) } ?? true
        let gap = now - lastSentAt
        let cloud = CloudRelay.shared.ready
        // CloudKit has no daily quota: post much more readily there.
        let (minGap, forcedGap, heartbeat) = cloud ? (60.0, 20.0, 10 * 60.0) : (Self.minGap, Self.forcedGap, Self.heartbeat)
        let due = gap >= heartbeat || (claudeChanged && gap >= forcedGap) || (changed && gap >= minGap) || lastSent == nil
        guard due || (claude && gap >= forcedGap) else { return }
        guard let body = try? pairing.seal(snap), let url = URL(string: "\(WidgetPairing.relay)/\(pairing.topic)") else { return }
        if cloud {
            lastSent = snap; lastSentAt = now
            CloudRelay.shared.save(pairing.cloudName(.widget), data: Data(body.utf8)) { [weak self] ok in
                if ok { sent() } else { self?.lastSentAt = now - heartbeat + 60 }   // try again in a minute
            }
            return
        }
        // Keep the note in ntfy's cache, but never push it anywhere (the widget polls).
        guard RelayBudget.post(Data(body.utf8), to: url, urgent: false, done: { ok in if ok { sent() } }) else { return }
        lastSent = snap; lastSentAt = now
    }

    // MARK: Pairing page (served on 127.0.0.1 only)

    /// A QR code for `text`, as base64 PNG.
    static func qrPNG(_ text: String) -> String? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.base64EncodedString()
    }

    func pairPage() -> String {
        guard let p = pairing else {
            return "<p style='font-family:-apple-system'>Pick “Add iPhone Widget…” in the Gremlets menu first.</p>"
        }
        let qr = Self.qrPNG(p.url).map { "<img alt='QR code' src='data:image/png;base64,\($0)'>" } ?? ""
        return """
        <!doctype html><meta charset="utf-8"><title>Gremlets widget</title>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          body { font: 16px/1.5 -apple-system, system-ui, sans-serif; background: #f3f6ef; color: #1f2a22; margin: 0; display: grid; place-items: center; min-height: 100vh; }
          main { max-width: 480px; padding: 24px; text-align: center; }
          img { width: 240px; height: 240px; image-rendering: pixelated; background: #fff; padding: 12px; border-radius: 12px; margin: 16px 0; }
          p, li { color: #5c6b5f; margin: 8px 0; } ol { text-align: left; }
          code { font-size: 0.8rem; word-break: break-all; background: #e7eee3; padding: 4px 6px; border-radius: 4px; }
        </style>
        <main>
          <h1>Gremlets on your iPhone</h1>
          \(qr)
          <ol>
            <li>Install the Gremlets app on your iPhone.</li>
            <li>Point the iPhone Camera at this code and tap the link. (Or paste the code below into the app.)</li>
            <li>Long-press your Home Screen or Lock Screen → Edit → Add Widget → Gremlets.</li>
          </ol>
          <p>Code: <code>\(p.code)</code></p>
          <p style="font-size: .85rem">Every half hour or so, and when something changes, the Mac posts which Gremlets are out, what they're doing and what Claude is up to to ntfy.sh, a free public relay, sealed with a key that only lives in this code. Project names are sent only if Show Project Names is on. Remove the widget link from the menu any time.</p>
        </main>
        """
    }
}
