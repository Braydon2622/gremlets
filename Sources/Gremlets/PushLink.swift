import AppKit
import CryptoKit
import GremletsCore

/// Pushes to the paired iPhone, straight from this Mac to Apple (no server of ours in between): alerts when Claude
/// needs you or finishes, the Live Activity on the Lock Screen and in the Dynamic Island while Claude works, and a
/// nudge that makes the Home Screen widget redraw now instead of in 15 minutes.
///
/// Apple only takes pushes signed with the developer's push key (an APNs `.p8` key from developer.apple.com). It
/// lives in ~/Library/Application Support/Gremlets/Push/ and never leaves this Mac; without it everything else in
/// Gremlets works as before and the phone just isn't buzzed.
///
/// The phone's tokens (where to send) come back through the pairing's sealed ntfy channel (`PhoneNote`).
final class PushLink {
    static let appID = "com.braydonhart.gremlets.ios"
    static let defaultTeam = "3X47URKK6N"
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/Push")
    }

    /// Tells the app to bring a session's window forward ("Show on Mac" on the phone), or to say something.
    var onShowSession: (String) -> Void = { _ in }
    var onChange: () -> Void = {}
    /// Answers, queued tasks and stop requests for the remote desk (DeskLink.swift).
    var onDesk: (PhoneNote) -> Void = { _ in }
    /// A session has its own question out on the phone: skip the plain "needs you / done" alert for it.
    var hasOpenAsk: (String) -> Bool = { _ in false }
    /// Check the phone's channel every couple of seconds (while an answer is awaited) instead of every eight.
    var fastPoll: () -> Bool = { false }
    private var lastPoll: Double = 0

    private let d = UserDefaults.standard
    private var pairing: () -> WidgetPairing?
    private var timer: Timer?
    private var polling = false

    init(pairing: @escaping () -> WidgetPairing?) {
        self.pairing = pairing
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.putCardAway()
            if self.fastPoll() || Date().timeIntervalSince1970 - self.lastPoll >= 8 { self.poll() }
        }
        timer?.tolerance = 0.5
        poll()
    }

    // MARK: Settings and status

    /// Buzz the phone even while you're using this Mac (off: only when the Mac has been idle a couple of minutes).
    var alertsWhileHere: Bool {
        get { d.bool(forKey: "push.alertsWhileHere") }
        set { d.set(newValue, forKey: "push.alertsWhileHere") }
    }
    /// Alerts for finished tasks too (waiting-for-you alerts are always on).
    var doneAlerts: Bool {
        get { d.object(forKey: "push.doneAlerts") as? Bool ?? true }
        set { d.set(newValue, forKey: "push.doneAlerts") }
    }

    var hasKey: Bool { signer() != nil }
    var phoneKnown: Bool { deviceToken != nil }
    var lastError: String? { d.string(forKey: "push.lastError") }

    private var deviceToken: String? { d.string(forKey: "push.device") }
    private var startToken: String? { d.string(forKey: "push.start") }
    private var activityToken: String? { d.string(forKey: "push.activity") }
    private var widgetToken: String? { d.string(forKey: "push.widget") }
    /// When the Live Activity we started began (they last at most 8 hours), 0 if none.
    private var activitySince: Double {
        get { d.double(forKey: "push.activitySince") }
        set { d.set(newValue, forKey: "push.activitySince") }
    }

    func forgetPhone() {
        for k in ["push.device", "push.start", "push.activity", "push.widget", "push.activitySince", "push.doneAt", "push.endedAt", "push.lastID", "push.env"] { d.removeObject(forKey: k) }
        lastLive = nil
    }

    // MARK: Claude changed

    private var lastLive: LiveClaude?
    private var lastAlerted: [String: TerrariumStatus.State] = [:]

    /// A session changed state. `live` is the whole picture after the change; `summary` is Claude's own first line
    /// for a finished task (only passed when project names are shown).
    func claudeChanged(session id: String, project: String, state: TerrariumStatus.State?, live: LiveClaude, summary: String?) {
        guard pairing() != nil, deviceToken != nil || startToken != nil else { return }
        let away = alertsWhileHere || SystemSignals.idleSeconds() > 120
        var alert: (title: String, body: String)?
        if let state, lastAlerted[id] != state {
            lastAlerted[id] = state
            switch state {
            case .waiting: alert = ("Claude needs you", "\(project) is waiting for your answer.")
            case .done where doneAlerts: alert = ("Claude is done", summary.map { "\(project): \($0)" } ?? "\(project) finished.")
            default: break
            }
        }
        if state == nil { lastAlerted[id] = nil }
        if !away || hasOpenAsk(id) { alert = nil }
        deliver(live, alert: alert, session: id, urgent: state == .waiting)
    }

    /// The Live Activity changed for another reason (a `gremlet watch` job), maybe with an alert.
    func liveChanged(_ live: LiveClaude, alert: (title: String, body: String)?) {
        guard pairing() != nil, deviceToken != nil || startToken != nil else { return }
        deliver(live, alert: alert, session: nil, urgent: false, category: "JOB")
    }

    private func deliver(_ live: LiveClaude, alert: (title: String, body: String)?, session: String?, urgent: Bool, category: String? = nil) {
        updateActivity(live, alert: alert)
        // With a Live Activity up, its own alert does the buzzing; otherwise a normal notification.
        if let alert, activityToken == nil || activitySince == 0 {
            sendAlert(title: alert.title, body: alert.body, session: session, urgent: urgent, category: category)
        }
    }

    /// The widget's note just went out to ntfy: ask the widget to redraw.
    func widgetNoteSent() {
        guard let t = widgetToken else { return }
        send(token: t, topic: "\(Self.appID).push-type.widgets", type: "widgets", priority: 10,
             payload: ["aps": ["content-changed": true]])
    }

    // MARK: Live Activity

    private func updateActivity(_ live: LiveClaude, alert: (title: String, body: String)?) {
        let now = Date().timeIntervalSince1970
        if activitySince > 0 && now - activitySince > 7.5 * 3600 { endCard() }   // (a new one takes over)
        defer { lastLive = live }
        // Its token never came back (the phone couldn't reach the relay): we can't update or end that one, so stop
        // waiting on it once there's nothing left to show. (The app ends it on the phone the next time it opens.)
        if activitySince > 0, activityToken == nil, !live.active, now - activitySince > 120 { activitySince = 0 }
        let running = activitySince > 0

        if live.active && !running {
            // Start one on the phone, from here (push-to-start).
            guard let t = startToken else { return }
            activitySince = now; doneAt = 0
            d.removeObject(forKey: "push.activity")   // the new one's token arrives from the phone shortly
            let top = live.top
            let title = alert?.title ?? (live.headline == .waiting ? "Claude needs you" : "Claude is working")
            var aps: [String: Any] = [
                "timestamp": Int(now), "event": "start", "content-state": live.json(),
                // If the Mac loses touch with it, iOS marks it out of date after a while instead of trusting it forever.
                "stale-date": Int(now + 3 * 3600),
                "attributes-type": "ClaudeActivityAttributes", "attributes": ["started": Int(now)],
                "alert": ["title": title, "body": top?.project ?? "Claude"],
            ]
            if alert != nil { aps["sound"] = "default" }
            send(token: t, topic: "\(Self.appID).push-type.liveactivity", type: "liveactivity", priority: 10, payload: ["aps": aps])
            return
        }
        if running { doneAt = live.active ? 0 : (doneAt > 0 ? doneAt : now) }
        guard running, let t = activityToken else { return }   // no token yet: the next change carries the state
        if live == lastLive && alert == nil { return }
        // Everything done is only an update too: the same card carries on if work starts again soon (`putCardAway`),
        // so there's never a pile of finished ones next to a new one.
        var aps: [String: Any] = ["timestamp": Int(now), "event": "update", "content-state": live.json()]
        if let alert { aps["alert"] = ["title": alert.title, "body": alert.body, "sound": "default"] }
        send(token: t, topic: "\(Self.appID).push-type.liveactivity", type: "liveactivity",
             priority: alert != nil || !live.active ? 10 : 5, payload: ["aps": aps])
    }

    /// When everything was done (0 while something's going on), and when we last took a card down.
    private var doneAt: Double {
        get { d.double(forKey: "push.doneAt") }
        set { if newValue != doneAt { d.set(newValue, forKey: "push.doneAt") } }
    }
    static let cardStays: Double = 10 * 60

    /// Everything's been done for a while: the summary has been seen, take the card down.
    private func putCardAway() {
        if activitySince > 0, doneAt > 0, Date().timeIntervalSince1970 - doneAt > Self.cardStays { endCard() }
    }

    private func endCard() {
        let now = Date().timeIntervalSince1970
        if let t = activityToken {
            var aps: [String: Any] = ["timestamp": Int(now), "event": "end", "dismissal-date": Int(now)]
            if let live = lastLive { aps["content-state"] = live.json() }
            send(token: t, topic: "\(Self.appID).push-type.liveactivity", type: "liveactivity", priority: 10, payload: ["aps": aps])
        }
        activitySince = 0; doneAt = 0; d.removeObject(forKey: "push.activity"); d.set(now, forKey: "push.endedAt")
    }

    /// The phone told us the Live Activity's token: catch it up with the latest state.
    private func activityTokenArrived() {
        guard let live = lastLive, activitySince > 0, let t = activityToken else { return }
        let now = Date().timeIntervalSince1970
        send(token: t, topic: "\(Self.appID).push-type.liveactivity", type: "liveactivity", priority: 5,
             payload: ["aps": ["timestamp": Int(now), "event": "update", "content-state": live.json()]])
    }

    // MARK: Alerts

    // MARK: Evening recap

    /// A recap of the day at 9 PM (when Claude did something today).
    var recapOn: Bool {
        get { d.object(forKey: "push.recap") as? Bool ?? true }
        set { d.set(newValue, forKey: "push.recap") }
    }
    static let recapHour = 21

    /// Called every second or so with today's numbers; sends the recap once a day.
    /// The evening summary: what got done today, plus `extra` lines (scheduled runs, usage left).
    func maybeRecap(_ s: StatsSummary?, extra: [String] = []) {
        guard recapOn, let s, s.tasks > 0 || !extra.isEmpty, d.string(forKey: "push.recapDay") != s.day,
              Calendar.current.component(.hour, from: Date()) >= Self.recapHour, deviceToken != nil, hasKey else { return }
        d.set(s.day, forKey: "push.recapDay")
        let body = ([s.tasks > 0 ? s.recapLine : nil] + extra.map { Optional($0) }).compactMap { $0 }.joined(separator: "\n")
        sendAlert(title: "Today with Claude", body: body, session: nil, urgent: false, category: "RECAP")
    }

    func sendAlert(title: String, body: String, session: String?, urgent: Bool, category: String? = nil,
                   extra: [String: Any] = [:], collapse: String? = nil) {
        guard let t = deviceToken else { return }
        var aps: [String: Any] = ["alert": ["title": title, "body": body], "sound": "default", "thread-id": "claude",
                                  "interruption-level": urgent ? "time-sensitive" : "active"]
        if let c = category ?? (session != nil ? "CLAUDE" : nil) { aps["category"] = c }
        // "wake": the app also wakes in the background to act on it (a new nudge sets its reminder up).
        if extra["wake"] as? Bool == true { aps["content-available"] = 1 }
        var payload: [String: Any] = ["aps": aps]
        if let session { payload["session"] = session }
        for (k, v) in extra where k != "wake" { payload[k] = v }
        send(token: t, topic: Self.appID, type: "alert", priority: 10, payload: payload, collapse: collapse ?? session)
    }

    /// A remote-desk alert (with Allow / Deny, Reply or Stop buttons, by category).
    func sendDesk(title: String, body: String, category: String, urgent: Bool, extra: [String: Any], collapse: String?) {
        sendAlert(title: title, body: body, session: extra["session"] as? String, urgent: urgent, category: category,
                  extra: extra, collapse: collapse)
    }

    func sendTest() {
        sendAlert(title: "Gremlets", body: "Alerts from your Mac are working.", session: nil, urgent: false)
    }

    // MARK: Phone notes (tokens and taps)

    private var seenTaps: [String] = []
    private var cloudPolling = false
    private var lastNtfyPoll: Double = 0

    private func poll() {
        guard let p = pairing() else { return }
        let now = Date().timeIntervalSince1970
        lastPoll = now
        if CloudRelay.shared.ready {
            pollCloud(p)
            // ntfy stays on as the fallback (a phone without iCloud, or an older app), checked less often.
            guard now - lastNtfyPoll >= 30 else { return }
        }
        lastNtfyPoll = now
        guard !polling, let url = URL(string: "\(WidgetPairing.relay)/\(p.phoneTopic)/json?poll=1&since=\(d.string(forKey: "push.lastID") ?? "24h")") else { return }
        polling = true
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.polling = false
                guard let data, (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
                let (notes, last) = p.phoneNotes(inPoll: data)
                if let last { self.d.set(last, forKey: "push.lastID") }
                for n in notes { self.take(n) }
            }
        }.resume()
    }

    /// The phone's and the watch's CloudKit inboxes: whatever came in since we last looked.
    private func pollCloud(_ p: WidgetPairing) {
        guard !cloudPolling else { return }
        let envs = CloudRelay.shared.envs
        guard !envs.isEmpty else { return }
        cloudPolling = true
        var left = envs.count
        let slots: [CloudBox.Slot] = [.phone, .watch]
        // Each environment has its own inboxes (a phone with an Xcode build writes to Development, one from the
        // App Store to Production): read them all, keeping our place in each.
        for env in envs {
            CloudRelay.shared.fetch(slots.map { p.cloudName($0) }, in: env) { [weak self] recs in
                guard let self else { return }
                left -= 1
                if left == 0 { self.cloudPolling = false }
                guard let recs else { return }
                for slot in slots {
                    let k = env.name == "development" ? "cloud.seen.\(slot.rawValue)" : "cloud.seen.\(env.name).\(slot.rawValue)"
                    let first = self.d.object(forKey: k) == nil
                    let (notes, seq) = p.phoneNotes(inbox: recs[p.cloudName(slot)], after: self.d.integer(forKey: k))
                    if seq != self.d.integer(forKey: k) || first { self.d.set(seq, forKey: k) }
                    for n in notes { self.take(n) }
                }
            }
        }
    }

    private func take(_ n: PhoneNote) {
        // Old notes (from before a restart) only update tokens; their taps are stale.
        let fresh = Date().timeIntervalSince1970 - n.at < 120
        var changed = false
        func set(_ v: String?, _ k: String) { if let v, !v.isEmpty, d.string(forKey: k) != v { d.set(v, forKey: k); changed = true } }
        set(n.device, "push.device"); set(n.start, "push.start"); set(n.widget, "push.widget")
        let hadActivity = activityToken
        set(n.activity, "push.activity")
        if activityToken != hadActivity && activityToken != nil { activityTokenArrived() }
        if changed { onChange() }
        guard fresh, n.isFor("mac") else { return }
        // The same tap can arrive through both relays: act on it once.
        let tap = "\(n.at)|\(n.action ?? "")|\(n.ask ?? "")"
        guard !seenTaps.contains(tap) else { return }
        seenTaps.append(tap); if seenTaps.count > 50 { seenTaps.removeFirst() }
        switch n.action {
        case "show": if let s = n.session { onShowSession(s) }
        case "test": sendTest()
        case "ended":
            // Only the card that's up counts: an old one going away must not make us start another. (Phones before
            // 1.2 don't say which it was: then, not if it's likely the one we took down ourselves.)
            if let gone = n.session { guard gone == activityToken else { break } }
            else if Date().timeIntervalSince1970 - d.double(forKey: "push.endedAt") < 25 * 60 { break }
            activitySince = 0; doneAt = 0; d.removeObject(forKey: "push.activity")
        case .some: onDesk(n)
        default: break
        }
    }

    // MARK: Talking to Apple

    private struct Signer { let key: P256.Signing.PrivateKey; let keyID: String; let team: String }
    private var cachedSigner: (Signer, Date)?
    private var jwt: (String, Double)?

    /// The push key from the Push folder: `AuthKey_<KEYID>.p8` (the name Apple downloads it with). An optional
    /// `team.txt` beside it overrides the team ID.
    private func signer() -> Signer? {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              let file = files.filter({ $0.lastPathComponent.hasPrefix("AuthKey_") && $0.pathExtension == "p8" })
                .max(by: { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast) ?? .distantPast
                           < (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast) ?? .distantPast })
        else { return nil }
        let mod = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if let (s, m) = cachedSigner, m == mod { return s }
        guard let pem = try? String(contentsOf: file, encoding: .utf8),
              let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) else { return nil }
        let keyID = String(file.deletingPathExtension().lastPathComponent.dropFirst("AuthKey_".count))
        let team = (try? String(contentsOf: Self.folder.appendingPathComponent("team.txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? Self.defaultTeam
        let s = Signer(key: key, keyID: keyID, team: team.isEmpty ? Self.defaultTeam : team)
        cachedSigner = (s, mod); jwt = nil
        return s
    }

    /// Apple wants a fresh token at most every 20 minutes and no older than an hour.
    private func bearer() -> String? {
        let now = Date().timeIntervalSince1970
        if let (t, at) = jwt, now - at < 40 * 60 { return t }
        guard let s = signer() else { return nil }
        func b64(_ d: Data) -> String {
            d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let header = b64(try! JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": s.keyID], options: [.sortedKeys]))
        let claims = b64(try! JSONSerialization.data(withJSONObject: ["iss": s.team, "iat": Int(now)], options: [.sortedKeys]))
        let input = "\(header).\(claims)"
        guard let sig = try? s.key.signature(for: Data(input.utf8)) else { return nil }
        let t = "\(input).\(b64(sig.rawRepresentation))"
        jwt = (t, now)
        return t
    }

    /// Development builds (from Xcode) get pushes from Apple's sandbox, App Store / TestFlight builds from production.
    /// We don't know which the phone has, so try the one that worked last, and the other if Apple says "wrong place".
    private func send(token: String, topic: String, type: String, priority: Int, payload: [String: Any], collapse: String? = nil, retry: Bool = true) {
        guard let auth = bearer(), let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let env = d.string(forKey: "push.env") ?? "sandbox"
        let host = env == "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com"
        guard let url = URL(string: "https://\(host)/3/device/\(token)") else { return }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("bearer \(auth)", forHTTPHeaderField: "authorization")
        req.setValue(topic, forHTTPHeaderField: "apns-topic")
        req.setValue(type, forHTTPHeaderField: "apns-push-type")
        req.setValue(String(priority), forHTTPHeaderField: "apns-priority")
        if let collapse { req.setValue(String(collapse.prefix(64)), forHTTPHeaderField: "apns-collapse-id") }
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let reason = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["reason"] as? String
            DispatchQueue.main.async {
                guard let self else { return }
                if code == 200 { self.d.removeObject(forKey: "push.lastError"); return }
                if retry && code == 400 && reason == "BadDeviceToken" {
                    self.d.set(env == "production" ? "sandbox" : "production", forKey: "push.env")
                    self.send(token: token, topic: topic, type: type, priority: priority, payload: payload, collapse: collapse, retry: false)
                    return
                }
                if code == 403 && (reason == "ExpiredProviderToken" || reason == "InvalidProviderToken") { self.jwt = nil }
                if code == 410 || reason == "BadDeviceToken" || reason == "Unregistered" {
                    // That token is dead (app reinstalled, Live Activity gone): stop using it.
                    for k in ["push.device", "push.start", "push.activity", "push.widget"] where self.d.string(forKey: k) == token { self.d.removeObject(forKey: k) }
                    if type == "liveactivity" { self.activitySince = 0 }
                }
                let msg = "\(type): \(reason ?? err?.localizedDescription ?? "HTTP \(code)")"
                self.d.set(msg, forKey: "push.lastError")
                NSLog("Gremlets push failed: %@", msg)
            }
        }.resume()
    }
}
