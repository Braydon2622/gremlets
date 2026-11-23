import Foundation

/// ntfy.sh, the free relay behind the phone widget, the remote desk, the screen bridge and the phone portal, takes
/// about 250 messages a day from one internet address. That's shared by everything at home on the same connection,
/// including the iPhone's own answers ("Allow", "Reply"), so the Mac keeps well under it: a token bucket that refills
/// `perDay` posts over 24 hours, with the last `reserve` kept for posts that matter right now (a question for you).
/// When the relay says no (HTTP 429), the Mac stops posting for a while.
enum RelayBudget {
    static let perDay: Double = 150
    static let reserve: Double = 40
    private static let d = UserDefaults.standard
    private static let tokensKey = "relay.tokens", atKey = "relay.at", blockedKey = "relay.blockedUntil", sentKey = "relay.sent"

    private static func refill(_ now: Double) -> Double {
        let last = d.object(forKey: atKey) as? Double ?? now
        let had = d.object(forKey: tokensKey) as? Double ?? perDay
        let t = min(perDay, had + max(0, now - last) * perDay / 86400)
        d.set(t, forKey: tokensKey); d.set(now, forKey: atKey)
        return t
    }

    /// Whether a post may go now (and takes one if so). `urgent`: something you're waiting on.
    static func take(urgent: Bool) -> Bool {
        let now = Date().timeIntervalSince1970
        if d.double(forKey: blockedKey) > now { return false }
        let t = refill(now)
        guard t >= (urgent ? 1 : reserve + 1) else { return false }
        d.set(t - 1, forKey: tokensKey)
        d.set(d.integer(forKey: sentKey) + 1, forKey: sentKey)
        return true
    }

    /// Call with a post's HTTP status: a 429 means the relay's daily quota for this address is used up.
    static func result(_ status: Int) {
        guard status == 429 else { return }
        let now = Date().timeIntervalSince1970
        d.set(now + 45 * 60, forKey: blockedKey)
        // Afterwards: questions for you may try again at once, everything else once the bucket refills a little.
        d.set(reserve, forKey: tokensKey); d.set(now, forKey: atKey)
        NSLog("Gremlets: ntfy.sh says the daily message quota is used up; holding posts for 45 minutes")
    }

    /// For the menu: the relay turned us away recently.
    static var limited: Bool { d.double(forKey: blockedKey) > Date().timeIntervalSince1970 }

    /// Posts a note to a relay topic if the budget allows. Returns false if it was held back.
    @discardableResult
    static func post(_ body: Data, to url: URL, urgent: Bool, firebase: Bool = false, done: ((Bool) -> Void)? = nil) -> Bool {
        guard take(urgent: urgent) else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        if !firebase { req.setValue("no", forHTTPHeaderField: "X-Firebase") }
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                result(code)
                done?(code == 200)
            }
        }.resume()
        return true
    }
}
