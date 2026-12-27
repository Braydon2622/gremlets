import Foundation

// MARK: - Claude on a schedule: "every weekday at 8, run the tests in Weather App and tell me what broke".
// Set from the phone, kept and run by the Mac (it opens a Claude Code window on the pinned project, like Start does).

public struct DeskSchedule: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// The pin it runs on (a project, or an artifact link), and its name for showing.
    public var pin: String
    public var title: String
    /// Claude's first message.
    public var message: String
    public var hour: Int
    public var minute: Int
    /// Weekdays it repeats on, 1 = Sunday ... 7 = Saturday (Calendar's numbering). Empty: once, at the next `hour:minute`.
    public var days: [Int]
    public var created: Double
    /// The last time it ran, and whether Claude started.
    public var last: Double?
    public var lastOK: Bool?

    public static let keep = 20
    public static let messageLimit = 2000
    /// A run missed by more than this (the Mac was asleep or off) is skipped, not run late.
    public static let lateBy: Double = 2 * 3600

    public init(id: String, pin: String, title: String, message: String, hour: Int, minute: Int, days: [Int], created: Double) {
        self.id = id; self.pin = pin; self.title = title
        self.message = String(message.prefix(Self.messageLimit))
        self.hour = min(max(hour, 0), 23); self.minute = min(max(minute, 0), 59)
        self.days = Array(Set(days.filter { (1...7).contains($0) })).sorted()
        self.created = created
    }

    public var once: Bool { days.isEmpty }

    /// The first time it's due after `t` (Unix seconds).
    public func next(after t: Double, calendar: Calendar = .current) -> Double? {
        let start = Date(timeIntervalSince1970: t)
        var c = DateComponents(); c.hour = hour; c.minute = minute; c.second = 0
        if once {
            return calendar.nextDate(after: start, matching: c, matchingPolicy: .nextTime)?.timeIntervalSince1970
        }
        return days.compactMap { d -> Double? in
            var dc = c; dc.weekday = d
            return calendar.nextDate(after: start, matching: dc, matchingPolicy: .nextTime)?.timeIntervalSince1970
        }.min()
    }

    /// When it's next due: after its last run, or after it was made.
    public func due(calendar: Calendar = .current) -> Double? {
        if once, last != nil { return nil }
        return next(after: last ?? created, calendar: calendar)
    }

    /// "Weekdays at 8:00", "Every day at 21:30", "Once at 7:15", "Mon, Wed at 9:00".
    public func when(calendar: Calendar = .current) -> String {
        let time = String(format: "%d:%02d", hour, minute)
        if once { return "Once at \(time)" }
        if days.count == 7 { return "Every day at \(time)" }
        if days == [2, 3, 4, 5, 6] { return "Weekdays at \(time)" }
        if days == [1, 7] { return "Weekends at \(time)" }
        let names = calendar.shortWeekdaySymbols
        return days.map { names[$0 - 1] }.joined(separator: ", ") + " at \(time)"
    }

    /// The phone sends the time and days as one short string: "08:00 23456" (days as digits; none for once).
    public static func parse(when s: String) -> (hour: Int, minute: Int, days: [Int])? {
        let parts = s.split(separator: " ")
        guard let hm = parts.first?.split(separator: ":"), hm.count == 2,
              let h = Int(hm[0]), let m = Int(hm[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        let days = parts.count > 1 ? parts[1].compactMap { Int(String($0)) }.filter { (1...7).contains($0) } : []
        return (h, m, days)
    }

    public static func format(hour: Int, minute: Int, days: [Int]) -> String {
        String(format: "%02d:%02d", hour, minute) + (days.isEmpty ? "" : " " + days.sorted().map(String.init).joined())
    }
}
