import AppKit
import GremletsCore

/// A day-by-day log of what Claude and the Gremlets got done (tasks, edits, buildings, gems), and the garden journal
/// page that shows it: open from the menu (Open Garden Journal) or at http://127.0.0.1:47920/journal. The log also
/// feeds the morning greeting ("Yesterday you finished 9 Claude tasks…").
final class DayLog {
    struct Day: Codable {
        var tasks = 0; var edits = 0; var houses = 0; var gems = 0; var minutes = 0.0
        /// Edits per project that day (optional so older logs still decode).
        var projects: [String: Int]?
        /// The garden that day, for the scrapbook (optional so older logs still decode): things picked from the moss,
        /// fireflies caught, tufts of moss planted, daisies put in the house's window box.
        var daisies: Int?, mushrooms: Int?, berries: Int?, dandelions: Int?, fireflies: Int?, tufts: Int?, boxed: Int?
        /// Anniversaries that day ("Kindlet: 30 days together").
        var anniversaries: [String]?
        /// Around the hanging home (optional so older logs still decode): vegetables picked, birds that dropped by,
        /// suppers on the porch, lanterns set out on the moss.
        var harvests: Int?, birds: Int?, suppers: Int?, lanterns: Int?
    }
    private let key = "daylog.v1"
    private(set) var days: [String: Day] = [:]

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let v = try? JSONDecoder().decode([String: Day].self, from: d) { days = v }
    }

    func add(_ change: (inout Day) -> Void, on date: Date = Date()) {
        var d = days[DayLog.key(date)] ?? Day()
        change(&d)
        days[DayLog.key(date)] = d
        // Keep three months.
        if days.count > 100, let oldest = days.keys.sorted().first { days[oldest] = nil }
        if let data = try? JSONEncoder().encode(days) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func key(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    subscript(date: Date) -> Day { days[DayLog.key(date)] ?? Day() }

    /// The last `n` days, oldest first.
    func recent(_ n: Int) -> [(date: Date, day: Day)] {
        (0..<n).reversed().compactMap { back in
            guard let d = Calendar.current.date(byAdding: .day, value: -back, to: Date()) else { return nil }
            return (d, self[d])
        }
    }

    /// Days in a row (ending today or yesterday) with at least one Claude task.
    var streak: Int {
        var n = 0
        var d = Date()
        if self[d].tasks == 0 { d = Calendar.current.date(byAdding: .day, value: -1, to: d) ?? d }
        while self[d].tasks > 0 { n += 1; d = Calendar.current.date(byAdding: .day, value: -1, to: d) ?? d; if n > 400 { break } }
        return n
    }

    /// The morning postcard: yesterday in a line, Claude's work and the Gremlets' both ("9 Claude tasks · 3 picked
    /// from the patch · 2 bird visits · 4 fireflies").
    var yesterdayCard: String? {
        guard let y = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return nil }
        let d = self[y]
        func n(_ v: Int?, _ one: String, _ many: String) -> String? { guard let v, v > 0 else { return nil }; return "\(v) \(v == 1 ? one : many)" }
        let parts = [n(d.tasks, "Claude task", "Claude tasks"), n(d.edits, "edit", "edits"), n(d.harvests, "picked from the patch", "picked from the patch"),
                     n(d.birds, "bird visit", "bird visits"), n(d.fireflies, "firefly", "fireflies"), n(d.suppers, "porch supper", "porch suppers"),
                     n(d.lanterns, "lantern lit", "lanterns lit"), n(d.tufts, "tuft of moss", "tufts of moss")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// One line for the morning: what yesterday added up to.
    var yesterdayLine: String? {
        guard let y = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return nil }
        let d = self[y]
        guard d.tasks > 0 || d.edits > 0 else { return nil }
        var parts: [String] = []
        if d.tasks > 0 { parts.append("\(d.tasks) Claude task\(d.tasks == 1 ? "" : "s")") }
        if d.edits > 0 { parts.append("\(d.edits) edit\(d.edits == 1 ? "" : "s")") }
        if d.houses > 0 { parts.append("\(d.houses) new building\(d.houses == 1 ? "" : "s")") }
        if d.gems > 0 { parts.append("\(d.gems) gem\(d.gems == 1 ? "" : "s")") }
        return "Yesterday: " + parts.joined(separator: ", ") + "."
    }
}

enum Journal {
    static func pngDataURI(_ img: CGImage) -> String {
        let rep = NSBitmapImageRep(cgImage: img)
        guard let png = rep.representation(using: .png, properties: [:]) else { return "" }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
