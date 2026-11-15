// Back Office only: left out of public builds (scripts/bundle.sh --public).
#if !PUBLIC_BUILD
import Foundation
import GremletsCore
import SQLite3

/// The Back Office's pull adapters (BACK-OFFICE.md: "pull adapters only where a push isn't possible, each in its own
/// small file behind a common OfficeSource protocol"). They read Braydon's existing projects where they already keep
/// their records, and only ever READ: nothing here writes to those folders, places a trade or touches a listing.
///
/// - AmazonSource: the Azoki Market store (~/Desktop/amazon listings/system/data: sales.json, orders.csv).
/// - CryptoSource: the crypto bot (~/Documents/crypto-bot/state/snapshot.json, the same file its own aquarium reads).
/// - PredictionSource: PredictionBot (~/PredictionBot/data.db, opened read-only).
/// - ProjectsSource: every project's STATUS.md (updates, and the "Needs from Braydon" items as reminders).
protocol OfficeSource: AnyObject {
    var id: String { get }
    /// Seconds between looks.
    var every: Double { get }
    /// Runs off the main thread; returns what's new since last time.
    func poll(now: Double) -> [OfficeEvent]
}

/// Remembers what each source has already reported (UserDefaults, per source).
struct SourceMemory {
    let id: String
    func get<T>(_ k: String) -> T? { UserDefaults.standard.object(forKey: "office.src.\(id).\(k)") as? T }
    func set(_ v: Any?, _ k: String) { UserDefaults.standard.set(v, forKey: "office.src.\(id).\(k)") }
}

let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
func isoTime(_ s: String?) -> Double? {
    guard let s else { return nil }
    if let d = iso.date(from: s) { return d.timeIntervalSince1970 }
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s)?.timeIntervalSince1970
}
func money(_ v: Double) -> String { (v < 0 ? "-" : "") + String(format: "$%.2f", abs(v)) }

// MARK: - Amazon Railroad

final class AmazonSource: OfficeSource {
    let id = "amazon", every = 120.0
    let dir: URL
    private let mem = SourceMemory(id: "amazon")
    init(dir: URL) { self.dir = dir }

    func poll(now: Double) -> [OfficeEvent] {
        var out: [OfficeEvent] = []
        // Sales: each new order is a car rolling in. (The first look just learns what's already there.)
        let first = (mem.get("seen") as [String]?) == nil
        var seen = Set((mem.get("seen") as [String]?) ?? [])
        var prices: [String: Double] = [:]
        if let d = try? Data(contentsOf: dir.appendingPathComponent("sales.json")), let sales = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for s in sales {
                guard let order = s["order"] as? String else { continue }
                let title = (s["title"] as? String) ?? "An order"
                let price = (s["price"] as? NSNumber)?.doubleValue ?? 0
                if let po = s["printify_order"] as? String { prices[po] = price }
                guard !seen.contains(order) else { continue }
                seen.insert(order)
                if first { continue }
                let profit = (s["profit"] as? NSNumber)?.doubleValue
                out.append(OfficeEvent(source: "amazon", kind: "sale", title: String(title.prefix(60)), detail: profit.map { "profit \(money($0))" },
                                       amount: price, severity: .good, at: isoTime(s["at"] as? String).map { min(now, $0) } ?? now))
            }
            mem.set(Array(seen), "seen")
        }
        // Orders: a status change to cancelled/refunded rolls a car back out; on hold or failed sets the signal red.
        if let text = try? String(contentsOf: dir.appendingPathComponent("orders.csv"), encoding: .utf8) {
            var statuses = (mem.get("status") as [String: String]?) ?? [:]
            let rows = text.split(separator: "\n").dropFirst().map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
            for r in rows where r.count >= 5 {
                let id = r[0], status = r[2].lowercased(), slug = r[4]
                defer { statuses[id] = status }
                guard let was = statuses[id], was != status, !first else { continue }
                let name = slug.replacingOccurrences(of: "_", with: " ").capitalized
                if status.contains("cancel") || status.contains("refund") || status.contains("return") {
                    out.append(OfficeEvent(source: "amazon", kind: "return", title: name, detail: "order \(status)", amount: prices[id], severity: .info, at: now))
                } else if status.contains("hold") || status.contains("issue") || status.contains("fail") {
                    out.append(OfficeEvent(source: "amazon", kind: "problem", title: "Order on hold: \(name)", detail: "Printify says \(status)", severity: .warn, at: now))
                } else {
                    out.append(OfficeEvent(source: "amazon", kind: "order", title: name, detail: "now \(status)", severity: status.contains("deliver") ? .good : .info, at: now))
                }
            }
            mem.set(statuses, "status")
        }
        return out
    }
}

// MARK: - Crypto Aquarium

final class CryptoSource: OfficeSource {
    let id = "crypto", every = 60.0
    let snapshot: URL
    private let mem = SourceMemory(id: "crypto")
    init(snapshot: URL) { self.snapshot = snapshot }

    private static let sleeve = ["whale": "🐋", "school": "🐟", "hunters": "🦈", "hunter": "🦈"]

    func poll(now: Double) -> [OfficeEvent] {
        var out: [OfficeEvent] = []
        guard let d = try? Data(contentsOf: snapshot), let s = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        let beat = isoTime(s["heartbeat"] as? String) ?? 0
        let stale = now - beat > 20 * 60
        var known = Set((mem.get("fish") as [String]?) ?? [])
        var lastPnl = (mem.get("pnl") as [String: Double]?) ?? [:]
        var current: [String] = []
        for p in (s["positions"] as? [[String: Any]]) ?? [] {
            let sym = ((p["symbol"] as? String) ?? "?").replacingOccurrences(of: "-USD", with: "")
            let name = "\(CryptoSource.sleeve[(p["sleeve"] as? String) ?? ""] ?? "🐠") \(sym)"
            current.append(name)
            func num(_ k: String) -> Double { (p[k] as? NSNumber)?.doubleValue ?? 0 }
            let pnl = (num("price") - num("entry")) * num("qty")
            let size = max(0.5, min(3, num("value") / 150))
            let moved = abs(pnl - (lastPnl[name] ?? .infinity)) >= max(0.5, num("value") * 0.02)
            if !known.contains(name) || moved {
                out.append(OfficeEvent(source: "crypto", kind: "position", title: name, detail: String(format: "size %.2f · %@ open", size, money(num("value"))),
                                       amount: (pnl * 100).rounded() / 100, severity: .info, at: now))
                lastPnl[name] = pnl
            }
        }
        for gone in known.subtracting(current) { out.append(OfficeEvent(source: "crypto", kind: "closed", title: gone, severity: .info, at: now)); lastPnl[gone] = nil }
        known = Set(current)
        // Paused or halted by the bot itself, or not reporting at all: the fish get sleepy / the water murky.
        let paused = (s["paused"] as? Bool ?? false) || (s["halted"] as? Bool ?? false)
        if paused != (mem.get("paused") as Bool? ?? false) {
            for f in current { out.append(OfficeEvent(source: "crypto", kind: paused ? "paused" : "resumed", title: f, detail: (s["pause_reason"] as? String), severity: .info, at: now)) }
            mem.set(paused, "paused")
        }
        if stale != (mem.get("stale") as Bool? ?? false) {
            for f in current { out.append(OfficeEvent(source: "crypto", kind: stale ? "error" : "ok", title: f, detail: stale ? "the crypto bot stopped reporting" : nil, severity: stale ? .warn : .info, at: now)) }
            mem.set(stale, "stale")
        }
        // New trades, as news.
        let lastTrade = mem.get("lastTrade") as Double? ?? now - 3600
        var newest = lastTrade
        for t in ((s["trades"] as? [[String: Any]]) ?? []).prefix(10) {
            guard let at = isoTime(t["time"] as? String), at > lastTrade else { continue }
            newest = max(newest, at)
            let side = (t["side"] as? String) == "sell" ? "Sold" : "Bought"
            let sym = ((t["symbol"] as? String) ?? "").replacingOccurrences(of: "-USD", with: "")
            let pnl = (t["pnl"] as? NSNumber)?.doubleValue ?? 0
            out.append(OfficeEvent(source: "crypto", kind: "trade", title: "\(side) \(sym)", detail: (t["reason"] as? String).map { String($0.prefix(80)) },
                                   amount: (t["usd"] as? NSNumber)?.doubleValue, severity: side == "Sold" && pnl > 0 ? .good : .info, at: min(at, now)))
        }
        mem.set(newest, "lastTrade")
        mem.set(Array(known), "fish"); mem.set(lastPnl, "pnl")
        return out
    }
}

// MARK: - PredictionBot (its own fish)

final class PredictionSource: OfficeSource {
    let id = "prediction", every = 120.0
    let db: URL
    private let mem = SourceMemory(id: "prediction")
    static let fish = "🎯 Prediction bot"
    init(db: URL) { self.db = db }

    private func rows(_ sql: String) -> [[String: Any]] {
        var h: OpaquePointer?
        guard sqlite3_open_v2(db.path, &h, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(h); return [] }
        defer { sqlite3_close(h) }
        sqlite3_busy_timeout(h, 2000)
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        var out: [[String: Any]] = []
        while sqlite3_step(st) == SQLITE_ROW {
            var r: [String: Any] = [:]
            for i in 0..<sqlite3_column_count(st) {
                let name = String(cString: sqlite3_column_name(st, i))
                switch sqlite3_column_type(st, i) {
                case SQLITE_INTEGER, SQLITE_FLOAT: r[name] = sqlite3_column_double(st, i)
                case SQLITE_TEXT: r[name] = String(cString: sqlite3_column_text(st, i))
                default: break
                }
            }
            out.append(r)
        }
        return out
    }

    func poll(now: Double) -> [OfficeEvent] {
        guard FileManager.default.fileExists(atPath: db.path) else { return [] }
        var out: [OfficeEvent] = []
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let last = mem.get("settled") as Double? ?? now
        var newest = last
        for r in rows("SELECT title, status, pnl, settled_at FROM positions WHERE settled_at > \(last) ORDER BY settled_at LIMIT 6") {
            let at = r["settled_at"] as? Double ?? now
            newest = max(newest, at)
            let won = (r["status"] as? String) == "won"
            out.append(OfficeEvent(source: "crypto", kind: "trade", title: "\(won ? "Won" : "Lost"): \(String(((r["title"] as? String) ?? "a bet").prefix(48)))",
                                   detail: "PredictionBot (paper)", amount: r["pnl"] as? Double, severity: won ? .good : .info, at: min(at, now)))
        }
        mem.set(newest, "settled")
        let today = rows("SELECT COALESCE(SUM(pnl),0) AS p FROM positions WHERE settled_at >= \(day)").first?["p"] as? Double ?? 0
        let open = rows("SELECT COUNT(*) AS n FROM positions WHERE status='open'").first?["n"] as? Double ?? 0
        let recent = rows("SELECT COUNT(*) AS n FROM positions WHERE opened_at >= \(now - 86_400)").first?["n"] as? Double ?? 0
        if abs(today - (mem.get("today") as Double? ?? .infinity)) > 0.01 || (mem.get("open") as Double?) != open {
            out.append(OfficeEvent(source: "crypto", kind: "position", title: PredictionSource.fish, detail: String(format: "size %.1f · %.0f open", max(0.6, min(3, open / 4 + 0.6)), open),
                                   amount: (today * 100).rounded() / 100, severity: .info, at: now))
            mem.set(today, "today"); mem.set(open, "open")
        }
        // Sleepy when it hasn't bet all day (its skill gate holds it back); murky when it isn't running.
        let paused = recent == 0
        if paused != (mem.get("paused") as Bool? ?? false) { out.append(OfficeEvent(source: "crypto", kind: paused ? "paused" : "resumed", title: PredictionSource.fish, severity: .info, at: now)); mem.set(paused, "paused") }
        let wal = (try? FileManager.default.attributesOfItem(atPath: db.path + "-wal")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? now
        let down = now - wal > 3 * 3600
        if down != (mem.get("down") as Bool? ?? false) { out.append(OfficeEvent(source: "crypto", kind: down ? "error" : "ok", title: PredictionSource.fish, detail: down ? "PredictionBot hasn't written anything for 3 hours" : nil, severity: down ? .warn : .info, at: now)); mem.set(down, "down") }
        return out
    }
}

// MARK: - Projects (STATUS.md)

final class ProjectsSource: OfficeSource {
    let id = "projects", every = 300.0
    private let mem = SourceMemory(id: "projects")
    private let roots: [URL]
    init(roots: [URL]) { self.roots = roots }

    /// Each project's STATUS.md: folders right inside home, Documents and Desktop.
    func files() -> [(name: String, url: URL)] {
        var out: [(String, URL)] = []
        for root in roots {
            for d in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                let f = d.appendingPathComponent("STATUS.md")
                guard FileManager.default.fileExists(atPath: f.path), !ProjectsSource.ignored.contains(d.lastPathComponent) else { continue }
                out.append((ProjectsSource.name(f) ?? d.lastPathComponent, f))
            }
        }
        return out
    }

    /// Projects left off the board (PhotoToPart was scrapped on Nov 5); `defaults write … office.projects.ignore`.
    static var ignored: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "office.projects.ignore") ?? ["PhotoToPart"]) }

    static func name(_ f: URL) -> String? {
        guard let first = (try? String(contentsOf: f, encoding: .utf8))?.split(separator: "\n").first, first.hasPrefix("# ") else { return nil }
        var t = first.dropFirst(2).trimmingCharacters(in: .whitespaces)
        for p in ["Status: ", "Status:"] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        if let r = t.range(of: ": status", options: .caseInsensitive) { t = String(t[..<r.lowerBound]) }
        return String(t.prefix(32))
    }

    /// The items under the newest heading that's waiting on Braydon ("Needs from Braydon", "Waiting on Braydon", …),
    /// leaving out ones already ticked off (✅, ~~struck~~, "done").
    static func asks(_ text: String) -> [String] {
        var sections: [[String]] = [], inside = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let h = line.lowercased()
                inside = h.contains("braydon") && (h.contains("need") || h.contains("waiting") || h.contains("blocked") || h.contains("ask") || h.contains("to do") || h.contains("todo"))
                if inside { sections.append([]) }
                continue
            }
            guard inside else { continue }
            var item = line
            if item.hasPrefix("- ") || item.hasPrefix("* ") { item = String(item.dropFirst(2)) }
            else if let r = item.range(of: #"^\d+[.)] "#, options: .regularExpression) { item = String(item[r.upperBound...]) }
            else { continue }
            let lower = item.lowercased()
            if item.hasPrefix("~~") || item.hasPrefix("✅") || item.hasPrefix("✔") || item.hasPrefix("[x]") || lower.hasPrefix("done") || lower.contains("(done") { continue }
            item = item.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            sections[sections.count - 1].append(item)
        }
        return sections.last ?? []
    }

    func poll(now: Double) -> [OfficeEvent] {
        var out: [OfficeEvent] = []
        var mtimes = (mem.get("mtime") as [String: Double]?) ?? [:]
        var asked = (mem.get("asks") as [String: [String]]?) ?? [:]
        let first = (mem.get("mtime") as [String: Double]?) == nil
        for (name, f) in files() {
            let m = (try? FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            guard m != mtimes[f.path] else { continue }
            let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            if mtimes[f.path] != nil {
                let heading = text.split(separator: "\n").last { $0.hasPrefix("## ") }.map { String($0.dropFirst(3).prefix(90)) }
                out.append(OfficeEvent(source: "board", kind: "updated", title: "\(name) updated", detail: heading, severity: .info, at: now))
            }
            mtimes[f.path] = m
            // Reminders: what it's waiting on you for (new ones pinned, finished ones taken down).
            let items = ProjectsSource.asks(text).map { ("\(name): " + String($0.prefix(70))).trimmingCharacters(in: .whitespaces) }
            let before = Set(asked[f.path] ?? [])
            for item in items where !before.contains(item) {
                out.append(OfficeEvent(source: "board", kind: "reminder", title: item, detail: "from \(name)'s STATUS.md", severity: first ? .info : .warn, at: now))
            }
            for gone in before.subtracting(items) { out.append(OfficeEvent(source: "board", kind: "cleared", title: gone, at: now)) }
            asked[f.path] = items
        }
        mem.set(mtimes, "mtime"); mem.set(asked, "asks")
        return out
    }
}

/// Runs the pull adapters on a timer, off the main thread, and hands their events to the office.
final class OfficeFeeds {
    private var sources: [OfficeSource] = []
    private var due: [String: Double] = [:]
    private var timer: Timer?
    private let queue = DispatchQueue(label: "gremlets.office.feeds", qos: .utility)
    private var busy = false
    var ingest: (OfficeEvent) -> Void = { _ in }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        sources = [
            AmazonSource(dir: home.appendingPathComponent("Desktop/amazon listings/system/data")),
            CryptoSource(snapshot: home.appendingPathComponent("Documents/crypto-bot/state/snapshot.json")),
            PredictionSource(db: home.appendingPathComponent("PredictionBot/data.db")),
            ProjectsSource(roots: [home, home.appendingPathComponent("Documents"), home.appendingPathComponent("Desktop")]),
            PhoneSource(home: home),
        ]
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.tick() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.tick() }
    }
    func stop() { timer?.invalidate(); timer = nil }

    /// `gremlet office sync`: look at everything now.
    func now() { due = [:]; tick() }

    private func tick() {
        guard !busy else { return }
        let now = Date().timeIntervalSince1970
        let ready = sources.filter { (due[$0.id] ?? 0) <= now }
        guard !ready.isEmpty else { return }
        for s in ready { due[s.id] = now + s.every }
        busy = true
        queue.async { [weak self] in
            let events = ready.flatMap { $0.poll(now: now) }
            DispatchQueue.main.async {
                self?.busy = false
                for e in events { self?.ingest(e) }
            }
        }
    }
}
#endif
