#if os(iOS)
import Foundation
import GremletsCore

/// The phone's notes to the Mac (`PhoneNote`): where to send pushes, and taps like "Show on Mac". Used by the app,
/// the widget (its push token) and the Live Activity's buttons. The tokens are kept in the App Group so every note
/// carries the latest of each, whichever part of the app sends it.
enum PhoneSender {
    private static var d: UserDefaults { UserDefaults(suiteName: WidgetStore.group) ?? .standard }

    /// Stores any new tokens and tells the Mac if something changed (or it hasn't heard from us in a while).
    @discardableResult
    static func update(device: String? = nil, start: String? = nil, activity: String? = nil, widget: String? = nil) async -> Bool {
        var changed = false
        for (k, v) in [("phone.device", device), ("phone.start", start), ("phone.activity", activity), ("phone.widget", widget)] {
            if let v, !v.isEmpty, d.string(forKey: k) != v { d.set(v, forKey: k); changed = true }
        }
        // A note that didn't get through (no signal, or the relay's daily quota) is retried on the next call.
        if changed { d.set(true, forKey: "phone.unsent") }
        guard d.bool(forKey: "phone.unsent") || Date().timeIntervalSince1970 - d.double(forKey: "phone.sentAt") > 6 * 3600 else { return true }
        return await send()
    }

    /// Posts a note with every token we have, plus `action` ("show", "test", "ended"). `to` is "pc" for the PC's asks.
    /// It goes into our CloudKit inbox when the Mac reads CloudKit (the PC only does), else to ntfy.sh. Notes that
    /// only carry tokens go both ways, so either computer, on either relay, knows where to push.
    @discardableResult
    static func send(action: String? = nil, session: String? = nil, ask: String? = nil, text: String? = nil, to: String? = nil, title: String? = nil, when: String? = nil, cloudOnly: Bool = false) async -> Bool {
        guard let p = WidgetStore.pairing else { return false }
        let now = Date().timeIntervalSince1970
        let n = PhoneNote(at: now, device: d.string(forKey: "phone.device"), start: d.string(forKey: "phone.start"),
                          activity: d.string(forKey: "phone.activity"), widget: d.string(forKey: "phone.widget"),
                          action: action, session: session, ask: ask, text: text, to: to, title: title, when: when)
        guard let body = try? p.seal(n) else { return false }
        let pc = to == "pc"
        var ok = false
        // iCloud first, always (a Mac on iCloud reads it; one still on ntfy gets the ntfy copy below if this fails).
        do {
            ok = await CloudStore.append(body, to: p.cloudName(.phone))
            if cloudOnly { return ok }   // (not worth one of ntfy's few messages a day)
            if pc || (ok && action != nil && WidgetStore.macVia != "ntfy") {
                if ok { d.set(now, forKey: "phone.sentAt"); d.set(false, forKey: "phone.unsent") }
                return ok
            }
        }
        let viaNtfy = await post(body, p)
        if ok || viaNtfy { d.set(now, forKey: "phone.sentAt"); d.set(false, forKey: "phone.unsent") }
        return ok || viaNtfy
    }

    private static func post(_ body: String, _ p: WidgetPairing) async -> Bool {
        guard let url = URL(string: "\(WidgetPairing.relay)/\(p.phoneTopic)") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.httpBody = Data(body.utf8)
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        req.setValue("no", forHTTPHeaderField: "X-Firebase")
        // Every note carries all the tokens, so any one that gets through settles them.
        return ((try? await URLSession.shared.data(for: req))?.1 as? HTTPURLResponse)?.statusCode == 200
    }

    /// After pairing with a (new) Mac: forget that we already told the old one.
    static func paired() { d.removeObject(forKey: "phone.sentAt") }
}
#endif
