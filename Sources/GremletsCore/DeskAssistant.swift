import Foundation

// MARK: - The phone as a personal assistant: a morning briefing Claude writes, and nudges it (or you) leave for a
// time or a place. Claude makes both with the gremlets MCP tools (scripts/gremlets-mcp.py); the Mac keeps them and
// sends them in its desk note; the phone shows the briefing and turns nudges into local reminders.

/// "Today": a headline, your top three, what to get ready, and what you could skip.
public struct DeskBrief: Codable, Equatable, Sendable {
    public var at: Double
    public var headline: String
    public var top: [String]
    public var prep: [String]
    public var skip: [String]

    public static let itemLimit = 140
    public static let headlineLimit = 120

    public init(at: Double, headline: String, top: [String], prep: [String] = [], skip: [String] = []) {
        self.at = at
        self.headline = String(headline.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.headlineLimit))
        func fit(_ l: [String], _ n: Int) -> [String] {
            Array(l.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.itemLimit)) }.filter { !$0.isEmpty }.prefix(n))
        }
        self.top = fit(top, 3); self.prep = fit(prep, 4); self.skip = fit(skip, 3)
    }

    public var isEmpty: Bool { headline.isEmpty && top.isEmpty && prep.isEmpty && skip.isEmpty }

    /// A list Claude sent as one string: one item per line (or split on " | "), bullets and numbers dropped.
    public static func items(_ s: String?) -> [String] {
        guard let s, !s.isEmpty else { return [] }
        let parts = s.contains("\n") ? s.components(separatedBy: .newlines) : s.components(separatedBy: " | ")
        return parts.map { line -> String in
            var t = Substring(line.trimmingCharacters(in: .whitespaces))
            while let c = t.first, "-•*·".contains(c) { t = t.dropFirst().drop { $0 == " " } }
            // "1. ", "2) "
            if let dot = t.firstIndex(where: { $0 == "." || $0 == ")" }), t[..<dot].allSatisfy(\.isNumber), !t[..<dot].isEmpty {
                t = t[t.index(after: dot)...].drop { $0 == " " }
            }
            return String(t)
        }.filter { !$0.isEmpty }
    }

    /// Written today (the phone shows it at the top of Home until the day ends).
    public func isToday(now: Double, calendar: Calendar = .current) -> Bool {
        calendar.isDate(Date(timeIntervalSince1970: at), inSameDayAs: Date(timeIntervalSince1970: now))
    }

    /// The Lock Screen alert's text: the three priorities, numbered.
    public var alertBody: String {
        let lines = top.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return lines.isEmpty ? (prep.first ?? "Your day is ready in Gremlets.") : lines.joined(separator: "\n")
    }

    func fitted(compact: Bool) -> DeskBrief {
        guard compact else { return self }
        var b = self
        b.headline = DeskText.clip(headline, 80)
        b.top = top.map { DeskText.clip($0, 70) }
        b.prep = Array(prep.prefix(2)).map { DeskText.clip($0, 60) }
        b.skip = Array(skip.prefix(1)).map { DeskText.clip($0, 60) }
        return b
    }
}

/// A reminder for a time ("at 17:30"), or for arriving at or leaving a place ("when you get to a grocery store").
/// The phone delivers it with a local notification (UNLocationNotificationTrigger for places), so it works with the
/// Mac asleep.
public struct DeskNudge: Codable, Equatable, Identifiable, Sendable {
    public enum Trigger: String, Codable, Sendable { case time, arrive, leave }

    public var id: String
    public var text: String
    /// More to show when it fires: a shopping list, the number to call.
    public var detail: String?
    public var trigger: Trigger
    public var at: Double?
    /// A name ("home", "work", "a grocery store") or an address.
    public var place: String?
    public var created: Double

    public static let keep = 20
    public static let textLimit = 120
    public static let detailLimit = 1500

    public init(id: String, text: String, detail: String? = nil, trigger: Trigger, at: Double? = nil, place: String? = nil, created: Double) {
        self.id = id
        self.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.textLimit))
        self.detail = detail.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.detailLimit)) }.flatMap { $0.isEmpty ? nil : $0 }
        self.trigger = trigger; self.at = at
        self.place = place.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) }.flatMap { $0.isEmpty ? nil : $0 }
        self.created = created
    }

    /// From the MCP tool's fields. A place wins over a time; with neither (or a time that's passed) it's nil.
    public static func make(id: String, text: String, detail: String?, when: String?, place: String?, leaving: Bool,
                            now: Double, calendar: Calendar = .current) -> DeskNudge? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let place, !place.trimmingCharacters(in: .whitespaces).isEmpty {
            return DeskNudge(id: id, text: t, detail: detail, trigger: leaving ? .leave : .arrive, place: place, created: now)
        }
        guard let at = time(when, now: now, calendar: calendar), at > now - 60 else { return nil }
        return DeskNudge(id: id, text: t, detail: detail, trigger: .time, at: at, created: now)
    }

    /// "2026-12-08T17:30" (local, seconds and a time zone optional), "17:30" (the next one), "tomorrow 9:00", or Unix seconds.
    public static func time(_ s: String?, now: Double, calendar: Calendar = .current) -> Double? {
        guard let raw = s?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        var s = raw.lowercased()
        if let n = Double(s), n > 1_000_000_000 { return n }
        let iso = ISO8601DateFormatter()
        for o: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = o
            if let d = iso.date(from: raw.uppercased()) { return d.timeIntervalSince1970 }
        }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar; f.timeZone = calendar.timeZone
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            f.dateFormat = fmt
            if let d = f.date(from: raw.uppercased()) { return d.timeIntervalSince1970 }
        }
        var tomorrow = false
        if s.hasPrefix("tomorrow") { tomorrow = true; s = String(s.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
        if s.hasPrefix("at ") { s = String(s.dropFirst(3)) }
        var pm = false, am = false
        if s.hasSuffix("pm") { pm = true; s = String(s.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        else if s.hasSuffix("am") { am = true; s = String(s.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        let hm = s.split(separator: ":").map { Int($0) }
        guard (1...2).contains(hm.count), let h0 = hm[0], (0...23).contains(h0) else { return nil }
        let m = hm.count == 2 ? hm[1] : 0
        guard let m, (0...59).contains(m) else { return nil }
        var h = h0
        if pm && h < 12 { h += 12 }
        if am && h == 12 { h = 0 }
        let start = Date(timeIntervalSince1970: now)
        var c = DateComponents(); c.hour = h; c.minute = m; c.second = 0
        guard var d = calendar.nextDate(after: start, matching: c, matchingPolicy: .nextTime) else { return nil }
        if tomorrow, calendar.isDate(d, inSameDayAs: start) { d = calendar.date(byAdding: .day, value: 1, to: d) ?? d }
        return d.timeIntervalSince1970
    }

    /// "Today at 17:30", "Tomorrow at 9:00", "Fri 12 Dec at 8:00", "When you get to a grocery store", "When you leave work".
    public func line(now: Double, calendar: Calendar = .current) -> String {
        switch trigger {
        case .arrive: return "When you get to \(place ?? "the place")"
        case .leave: return "When you leave \(place ?? "the place")"
        case .time:
            guard let at else { return "Some time" }
            let d = Date(timeIntervalSince1970: at), n = Date(timeIntervalSince1970: now)
            let time = String(format: "%d:%02d", calendar.component(.hour, from: d), calendar.component(.minute, from: d))
            if calendar.isDate(d, inSameDayAs: n) { return "Today at \(time)" }
            if let t = calendar.date(byAdding: .day, value: 1, to: n), calendar.isDate(d, inSameDayAs: t) { return "Tomorrow at \(time)" }
            let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "EEE d MMM"
            return "\(f.string(from: d)) at \(time)"
        }
    }

    /// A time nudge a day past its time is done with.
    public func stale(now: Double) -> Bool { trigger == .time && (at ?? now) < now - 24 * 3600 }

    func fitted(compact: Bool) -> DeskNudge {
        guard compact else { return self }
        var n = self
        n.text = DeskText.clip(text, 60)
        n.detail = detail.map { DeskText.clip($0, 100) }
        n.place = place.map { DeskText.clip($0, 40) }
        return n
    }
}
