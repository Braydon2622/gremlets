import Foundation

/// The Back Office (docs/plans/BACK-OFFICE.md): everything Braydon's agents and accounts are doing, as one little
/// pixel building on the Mac. Each source is a room; real events become small animations. Step 1 is the event model,
/// the local door (a 127.0.0.1 listener, in the app), Settings, and the building with only the Workshop room
/// (Claude Code, from ClaudeBuddy). Read-only everywhere: the office only ever *shows* things.
///
/// One event shape for every source:
///   { "source": "claude", "kind": "done", "title": "…", "detail": "…", "amount": 12.5,
///     "severity": "info|good|warn|urgent", "link": "https://…", "at": 1731300000 }
public struct OfficeEvent: Codable, Equatable, Sendable {
    public enum Severity: String, Codable, Sendable, CaseIterable { case info, good, warn, urgent }
    public var source: String
    public var kind: String
    public var title: String
    public var detail: String?
    public var amount: Double?
    public var severity: Severity
    public var link: String?
    /// Unix seconds.
    public var at: Double

    public init(source: String, kind: String, title: String, detail: String? = nil, amount: Double? = nil,
                severity: Severity = .info, link: String? = nil, at: Double) {
        self.source = source; self.kind = kind; self.title = title; self.detail = detail; self.amount = amount
        self.severity = severity; self.link = link; self.at = at
    }

    public enum ParseError: Error, Equatable { case notJSON, missing(String), bad(String) }

    /// Reads an event a script POSTed to the door: checks the fields, trims anything long, keeps only http(s) links,
    /// and stamps the time if it didn't say.
    public static func parse(_ data: Data, now: Double) throws -> OfficeEvent {
        guard data.count <= 8192, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ParseError.notJSON }
        func text(_ k: String, _ max: Int) -> String? {
            guard let s = o[k] as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline || k == "detail" }
            return t.isEmpty ? nil : String(t.prefix(max))
        }
        guard let source = text("source", 24)?.lowercased() else { throw ParseError.missing("source") }
        guard source.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { throw ParseError.bad("source") }
        guard let title = text("title", 80) else { throw ParseError.missing("title") }
        let kind = text("kind", 32)?.lowercased() ?? "event"
        var severity = Severity.info
        if let s = o["severity"] { guard let v = (s as? String).flatMap(Severity.init) else { throw ParseError.bad("severity") }; severity = v }
        var amount: Double?
        if let a = o["amount"] { guard let n = a as? NSNumber, n.doubleValue.isFinite else { throw ParseError.bad("amount") }; amount = n.doubleValue }
        var link = text("link", 300)
        if let l = link, !(l.hasPrefix("https://") || l.hasPrefix("http://")) { link = nil }
        var at = now
        if let a = (o["at"] as? NSNumber)?.doubleValue, a.isFinite, abs(a - now) < 7 * 86_400 { at = a }
        return OfficeEvent(source: source, kind: kind, title: title, detail: text("detail", 280), amount: amount, severity: severity, link: link, at: at)
    }

    public func json() -> [String: Any] {
        var o: [String: Any] = ["source": source, "kind": kind, "title": title, "severity": severity.rawValue, "at": at]
        if let detail { o["detail"] = detail }
        if let amount { o["amount"] = amount }
        if let link { o["link"] = link }
        return o
    }
}

/// The building's rooms, each optional (switched on in Settings). Step 1 builds the Workshop; the rest come next.
public enum OfficeRoom: String, CaseIterable, Sendable, Codable {
    case workshop, railroad, aquarium, postOffice, factory, board, farm

#if PUBLIC_BUILD
    public var title: String { rawValue }
    public var blurb: String { "" }
    public var built: Bool { true }
    public var howTo: String { "" }
    public static func room(for source: String) -> OfficeRoom? { OfficeRoom(rawValue: source) }
#else
    public var title: String {
        switch self {
        case .workshop: return "Workshop"
        case .railroad: return "Amazon Railroad"
        case .aquarium: return "Crypto Aquarium"
        case .postOffice: return "Post Office"
        case .factory: return "Factory"
        case .board: return "Notice Board"
        case .farm: return "Rooftop Farm"
        }
    }

    public var blurb: String {
        switch self {
        case .workshop: return "Claude Code: workers at their desks while it thinks, a lantern at the door when it needs you, a flag on the roof when it's done."
        case .railroad: return "The Azoki Market store: a train car rolls in for every sale."
        case .aquarium: return "The trading bots, as fish (read-only)."
        case .postOffice: return "Texts, missed calls and Discord mentions, carried in by a pigeon (who it's from, never what it says)."
        case .factory: return "n8n runs, as crates on a conveyor."
        case .board: return "Your projects and pinned Claude pages: updates and reminders, pinned to a cork board."
        case .farm: return "The futures farm (Lucid): a car laps the rooftop track for every trade, green or red."
        }
    }

    /// Built so far (all of them; the Railroad and the Aquarium still need connecting to Braydon's own projects).
    public var built: Bool { true }

    /// How a script reports to this room through the door (shown in Settings).
    public var howTo: String {
        switch self {
        case .workshop: return "Automatic: ClaudeBuddy reports Claude Code. Scripts can add {\"source\":\"claude\",\"title\":\"…\"}."
        case .railroad: return #"{"source":"amazon","kind":"sale","title":"Pixel mug","amount":12.5}  · kind "return" rolls a car back out · kind "problem" sets the signal red"#
        case .aquarium: return #"{"source":"crypto","kind":"position","title":"BTC bot","amount":-3.2,"detail":"size 0.4"}  · kinds "paused", "resumed", "error", "ok", "closed""#
        case .postOffice: return #"{"source":"discord","kind":"mention","title":"Sam in #general","detail":"first line only"}  (text kept 24 hours)"#
        case .factory: return #"{"source":"n8n","kind":"run","title":"Nightly sync","severity":"good"}  · severity "urgent" for a failed run"#
        case .board: return #"Automatic for your projects' STATUS.md. {"source":"board","kind":"reminder","title":"…","link":"https://…"} · kind "updated" (48 h) · kind "cleared" takes it down"#
        case .farm: return #"From the back-office-sync skill (the farm's records live in a Claude page). {"source":"farm","kind":"trade","title":"Lucid 0001 · Long 1 MNQ","amount":-120.5} · kind "health" with severity warn when it needs a look"#
        }
    }

    /// Which room an event's source belongs to.
    public static func room(for source: String) -> OfficeRoom? {
        switch source {
        case "claude", "workshop": return .workshop
        case "amazon", "railroad", "azoki": return .railroad
        case "crypto", "aquarium", "bot", "trading": return .aquarium
        case "discord", "postoffice", "texts", "messages", "calls", "phone", "mail": return .postOffice
        case "n8n", "factory": return .factory
        case "board", "projects", "artifacts", "reminder": return .board
        case "farm", "lucid", "futures": return .farm
        default: return nil
        }
    }
#endif
}

/// What the building does about an event (the renderer acts it out).
public enum OfficeReaction: Equatable, Sendable {
    /// info: a small animation in the room.
    case animate(OfficeRoom?, OfficeEvent)
    /// good: the animation, and a sparkle on the room.
    case sparkle(OfficeRoom?, OfficeEvent)
    /// warn: the room's lantern lights.
    case lantern(OfficeRoom?, OfficeEvent)
    /// urgent: a Gremlet walks to the edge of the screen holding a sign (and maybe a macOS notification).
    case urgent(OfficeRoom?, OfficeEvent)

    public var event: OfficeEvent {
        switch self { case .animate(_, let e), .sparkle(_, let e), .lantern(_, let e), .urgent(_, let e): return e }
    }
}

public final class Office {
    public static let keepSeconds = 7 * 86_400.0
    /// Message text (Discord) is kept no longer than this.
    public static let textSeconds = 86_400.0
    /// A lit lantern goes out by itself after this (unless something keeps it lit).
    public static let lanternSeconds = 20 * 60.0
    /// The flag stays on the roof this long after Claude finishes.
    public static let flagSeconds = 30 * 60.0

    public private(set) var log: [OfficeEvent] = []
    public var rooms: Set<OfficeRoom> = Set(OfficeRoom.allCases)
    /// Rooms that have ever had something to show (kept by the app past the week's log). The office is modular: a
    /// room stays a quiet, curtained window until its first event, so the building fits whatever you actually use.
    /// The Workshop (Claude Code) is always open.
    public var everSeen: Set<OfficeRoom> = [.workshop]
    public var liveRooms: Set<OfficeRoom> { rooms.intersection(everSeen.union([.workshop])) }

    /// The Workshop: what each Claude session is doing.
    private var claude: [String: (state: TerrariumStatus.State, project: String, since: Double)] = [:]
    /// When each room's lantern was lit (a warn), and its last sparkle.
    public private(set) var lanternLit: [OfficeRoom: Double] = [:]
    public private(set) var lastDone: Double?

    // The other rooms' state (what the building shows).
    public struct Fish: Equatable, Sendable {
        public var name: String
        /// Today's profit or loss.
        public var pnl: Double
        /// From "size 0.4" in the detail, else from the P&L.
        public var size: Double
        public var paused = false
        public var error = false
        public var at: Double
    }
    public struct Letter: Equatable, Sendable { public var from: String; public var line: String?; public var at: Double; public var read = false; public var link: String? = nil }
    /// Train cars still to roll in (+1 a sale) or out (-1 a return), for the renderer; cargo on the platform today.
    public private(set) var trains: [Int] = []
    public private(set) var signalRed: Double?
    public private(set) var fish: [String: Fish] = [:]
    public private(set) var letters: [Letter] = []
    /// Crates still to go down the conveyor (true: it went fine).
    public private(set) var crates: [Bool] = []
    /// The Notice Board: reminders (until cleared, at most two weeks) and updates (two days), one per title.
    public struct Note: Equatable, Sendable {
        public var title: String
        public var detail: String?
        public var link: String?
        public var reminder: Bool
        public var at: Double
    }
    public private(set) var notes: [Note] = []
    public var reminders: [Note] { notes.filter(\.reminder) }
    /// The Farm Racetrack: laps still to run (each trade's P&L), and the farm's last health word.
    public private(set) var laps: [Double] = []
    public private(set) var farmHealthy = true
    /// Milestones already celebrated (fireworks), "yyyy-MM-dd name".
    private var celebrated: Set<String> = []
    /// The bots' combined P&L when each day began (the first reading of the day), for the bad-day rain.
    private var botsDay: (day: Double, start: Double)?

    public init() {}

    /// The renderer takes the next train car / crate to animate.
    public func nextTrain() -> Int? { trains.isEmpty ? nil : trains.removeFirst() }
    public func nextCrate() -> Bool? { crates.isEmpty ? nil : crates.removeFirst() }
    public func nextLap() -> Double? { laps.isEmpty ? nil : laps.removeFirst() }
    public var unreadLetters: Int { letters.filter { !$0.read }.count }
    public func readLetters() { for i in letters.indices { letters[i].read = true } }
    public func signalOn(now: Double) -> Bool { signalRed.map { now - $0 < 2 * 3600 } ?? false }

    /// The rooms' own bookkeeping for an event.
    private func track(_ e: OfficeEvent, room: OfficeRoom?, now: Double) {
        switch room {
        case .railroad:
            if e.kind == "sale" { trains.append(1); signalRed = nil }
            if e.kind == "return" { trains.append(-1) }
            if e.kind == "problem" { signalRed = now }
            if trains.count > 8 { trains.removeFirst(trains.count - 8) }
        case .aquarium:
            let dayStart = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: e.at)).timeIntervalSince1970
            // (With no bots known yet, e.g. a first look, the day starts from this reading instead: no rain from nothing.)
            let fresh = botsDay?.day != dayStart && fish.isEmpty
            if botsDay?.day != dayStart, !fresh { botsDay = (dayStart, fish.values.reduce(0) { $0 + $1.pnl }) }
            defer { if fresh { botsDay = (dayStart, fish.values.reduce(0) { $0 + $1.pnl }) } }
            let name = String(e.title.prefix(24))
            var f = fish[name] ?? Fish(name: name, pnl: 0, size: 1, at: now)
            switch e.kind {
            case "closed": fish[name] = nil; return
            case "paused": f.paused = true
            case "resumed": f.paused = false
            case "error": f.error = true
            case "ok": f.error = false
            case "position", "pnl":
                if let a = e.amount { f.pnl = a }
                if let d = e.detail, let r = d.range(of: #"size\s*([0-9.]+)"#, options: .regularExpression),
                   let v = Double(d[r].split(whereSeparator: { $0 == " " || $0 == "\t" }).last ?? "") { f.size = v }
                else if let a = e.amount { f.size = max(0.5, min(3, abs(a) / 10 + 0.5)) }
            default:
                guard fish[name] != nil else { return }   // a trade or a note: news, not a new fish
            }
            f.at = now
            fish[name] = f
            if fish.count > 8, let oldest = fish.min(by: { $0.value.at < $1.value.at })?.key { fish[oldest] = nil }
        case .postOffice:
            letters.append(Letter(from: String(e.title.prefix(40)), line: e.detail.map { String($0.split(separator: "\n").first ?? "").prefix(80) }.map(String.init), at: e.at, link: e.link))
            if letters.count > 10 { letters.removeFirst(letters.count - 10) }
        case .factory:
            crates.append(e.severity != .urgent && e.severity != .warn)
            if crates.count > 8 { crates.removeFirst(crates.count - 8) }
        case .board:
            let key = e.title.trimmingCharacters(in: .whitespaces)
            if e.kind == "cleared" || e.kind == "done" { notes.removeAll { $0.title.trimmingCharacters(in: .whitespaces) == key }; return }
            let n = Note(title: e.title, detail: e.detail, link: e.link, reminder: e.kind == "reminder", at: e.at)
            if let i = notes.firstIndex(where: { $0.title == e.title }) { notes[i] = n } else { notes.append(n) }
            if notes.count > 24 { notes.removeFirst(notes.count - 24) }
        case .farm:
            if e.kind == "trade" || e.kind == "test" { laps.append(e.amount ?? 0); if laps.count > 6 { laps.removeFirst(laps.count - 6) } }
            if e.kind == "health" { farmHealthy = e.severity == .good || e.severity == .info }
        default: break
        }
    }

    /// Today in the Back Office (Settings, the window, the 6pm report card, the iPad).
    public struct Report: Equatable, Sendable {
        public var sales = 0, returns = 0, salesTotal = 0.0
        public var pnl = 0.0, bots = 0, botTrouble = 0
        public var messages = 0
        public var claudeDone = 0
        public var runs = 0, runsFailed = 0
        public var reminders = 0, updates = 0
        public var farmTrades = 0, farmPnl = 0.0
        public var events = 0
    }

    public func report(now: Double, calendar: Calendar = .current) -> Report {
        var r = Report()
        for e in day(of: now, calendar: calendar) {
            r.events += 1
            switch OfficeRoom.room(for: e.source) {
            case .railroad:
                if e.kind == "sale" { r.sales += 1; r.salesTotal += e.amount ?? 0 }
                if e.kind == "return" { r.returns += 1; r.salesTotal -= e.amount ?? 0 }
            case .postOffice: r.messages += 1
            case .workshop: if e.kind == "done" { r.claudeDone += 1 }
            case .factory: r.runs += 1; if e.severity == .urgent || e.severity == .warn { r.runsFailed += 1 }
            case .farm: if e.kind == "trade" { r.farmTrades += 1; r.farmPnl += e.amount ?? 0 }
            default: break
            }
        }
        r.bots = fish.count
        r.pnl = fish.values.reduce(0) { $0 + $1.pnl }
        r.botTrouble = fish.values.filter { $0.error || $0.paused }.count
        r.reminders = notes.filter(\.reminder).count
        r.updates = notes.filter { !$0.reminder }.count
        return r
    }

    // MARK: Events

    /// An event arrives (from the door, a source adapter, or Claude). Nil if its room is switched off.
    @discardableResult
    public func receive(_ e: OfficeEvent, now: Double) -> OfficeReaction? {
        let room = OfficeRoom.room(for: e.source)
        if let room, !rooms.contains(room) { return nil }
        if let room { everSeen.insert(room) }
        log.append(e)
        prune(now: now)
        track(e, room: room, now: now)
        switch e.severity {
        case .info: return .animate(room, e)
        case .good: return .sparkle(room, e)
        case .warn:
            if let room { lanternLit[room] = now }
            return .lantern(room, e)
        case .urgent:
            if let room { lanternLit[room] = now }
            return .urgent(room, e)
        }
    }

    /// Drops what's older than a week, and message text older than a day.
    public func prune(now: Double) {
        log.removeAll { now - $0.at > Office.keepSeconds }
        for i in log.indices where log[i].source == "discord" && now - log[i].at > Office.textSeconds && log[i].detail != nil {
            log[i].detail = nil
        }
        letters.removeAll { now - $0.at > Office.textSeconds }
        notes.removeAll { now - $0.at > ($0.reminder ? 14 : 2) * 86_400 }
        for (r, t) in lanternLit where now - t > Office.lanternSeconds { lanternLit[r] = nil }
    }

    public func lanternOn(_ room: OfficeRoom, now: Double) -> Bool {
        if room == .workshop, claude.values.contains(where: { $0.state == .waiting }) { return true }
        return lanternLit[room].map { now - $0 <= Office.lanternSeconds } ?? false
    }

    /// Put the lantern out (it's been seen to).
    public func douse(_ room: OfficeRoom) { lanternLit[room] = nil }

    // MARK: The Workshop (Claude Code)

    /// A Claude session changed state (from ClaudeBuddy): the Workshop's desks, lantern and flag follow, and changes
    /// go in the log as Claude events.
    @discardableResult
    public func claudeState(session: String, project: String, state: TerrariumStatus.State?, now: Double) -> OfficeReaction? {
        guard rooms.contains(.workshop) else { claude = [:]; return nil }
        guard let state else { claude[session] = nil; return nil }
        if claude[session]?.state == state { return nil }
        claude[session] = (state, project, now)
        switch state {
        case .thinking:
            return nil   // the desks fill up; not worth a log line each time
        case .waiting:
            return receive(OfficeEvent(source: "claude", kind: "waiting", title: "\(project): Claude needs you", severity: .warn, at: now), now: now)
        case .done:
            lastDone = now
            return receive(OfficeEvent(source: "claude", kind: "done", title: "\(project): Claude is done", severity: .good, at: now), now: now)
        }
    }

    /// Workers at their desks (Claude sessions thinking right now).
    public var workersAtDesks: Int { claude.values.filter { $0.state == .thinking }.count }
    public func flagUp(now: Double) -> Bool { lastDone.map { now - $0 < Office.flagSeconds } ?? false }

    // MARK: The log on disk (one JSON object per line)

    public func encodedLog() -> Data {
        var out = Data()
        for e in log { if let d = try? JSONSerialization.data(withJSONObject: e.json(), options: [.sortedKeys]) { out += d; out += Data([0x0A]) } }
        return out
    }

    /// Loads the saved week (replacing whatever's in memory) and rebuilds the rooms from it: the fish, the letters,
    /// the signal. (No trains or crates to animate for old news.)
    public func loadLog(_ data: Data, now: Double) {
        log = data.split(separator: 0x0A).compactMap { try? OfficeEvent.parse(Data($0), now: now) }
        fish = [:]; letters = []; notes = []; signalRed = nil; lanternLit = [:]; claude = [:]; lastDone = nil; farmHealthy = true; botsDay = nil
        for e in log { let r = OfficeRoom.room(for: e.source); if let r { everSeen.insert(r) }; track(e, room: r, now: e.at) }
        trains = []; crates = []; laps = []
        prune(now: now)
        _ = milestones(now: now)   // already reached before a restart: no fireworks again
    }

    /// Today's events (for the Settings window, and later the daily report card).
    public func today(now: Double, calendar: Calendar = .current) -> [OfficeEvent] { day(of: now, calendar: calendar) }

    /// The events of the day `at` falls in (yesterday's for the morning standup).
    public func day(of at: Double, calendar: Calendar = .current) -> [OfficeEvent] {
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: at))
        let end = (calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)).timeIntervalSince1970
        return log.filter { $0.at >= start.timeIntervalSince1970 && $0.at < end }
    }

    // MARK: Bad days (a rain cloud over the building)

    /// How far the bots may slip in a day before it rains.
    public static let rainSlip = 15.0

    /// A red day: the farm's trades are down today, or the bots have slipped more than $15 since the day began.
    public func badDay(now: Double, calendar: Calendar = .current) -> Bool {
        let r = report(now: now, calendar: calendar)
        if rooms.contains(.farm), r.farmTrades > 0, r.farmPnl < 0 { return true }
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        if rooms.contains(.aquarium), let b = botsDay, b.day == today, r.pnl < b.start - Office.rainSlip { return true }
        return false
    }

    // MARK: Milestones (fireworks over the building)

    /// The store's best kind of day starts here.
    public static let storeDayGoal = 25.0

#if PUBLIC_BUILD
    public func milestones(now: Double, calendar: Calendar = .current) -> [String] { [] }
    public func standup(now: Double, calendar: Calendar = .current) -> String? { nil }
#else
    /// Milestones reached today that haven't been celebrated yet (each once a day): the store taking $25, the farm
    /// closing the day green. Returns what to say; marks them celebrated.
    public func milestones(now: Double, calendar: Calendar = .current) -> [String] {
        let r = report(now: now, calendar: calendar)
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: Date(timeIntervalSince1970: now))
        var out: [String] = []
        func reach(_ name: String, _ yes: Bool, _ say: String) {
            guard yes, !celebrated.contains("\(day) \(name)") else { return }
            celebrated.insert("\(day) \(name)"); out.append(say)
        }
        if rooms.contains(.railroad) { reach("store", r.salesTotal >= Office.storeDayGoal, String(format: "The store took $%.2f today 🎆", r.salesTotal)) }
        if rooms.contains(.farm) { reach("farm", r.farmTrades > 0 && r.farmPnl > 0, String(format: "The farm is green today: +$%.2f 🏁", r.farmPnl)) }
        celebrated = celebrated.filter { $0.hasPrefix(day) }
        return out
    }

    /// The morning standup postcard: yesterday in the Back Office, in one line (nil if nothing happened).
    public func standup(now: Double, calendar: Calendar = .current) -> String? {
        guard let y = calendar.date(byAdding: .day, value: -1, to: Date(timeIntervalSince1970: now))?.timeIntervalSince1970,
              !day(of: y, calendar: calendar).isEmpty else { return nil }
        let r = report(now: y, calendar: calendar)
        func money(_ v: Double) -> String { (v < 0 ? "-" : "+") + String(format: "$%.2f", abs(v)) }
        var parts: [String] = []
        if r.claudeDone > 0 { parts.append("\(r.claudeDone) Claude task\(r.claudeDone == 1 ? "" : "s")") }
        if rooms.contains(.railroad) { parts.append(r.sales == 0 ? "no sales" : "\(r.sales) sale\(r.sales == 1 ? "" : "s") \(money(r.salesTotal))") }
        if rooms.contains(.farm), r.farmTrades > 0 { parts.append("farm \(money(r.farmPnl))") }
        if r.messages > 0 { parts.append("\(r.messages) letter\(r.messages == 1 ? "" : "s")") }
        if r.runs > 0 { parts.append("\(r.runs) run\(r.runs == 1 ? "" : "s")" + (r.runsFailed > 0 ? " (\(r.runsFailed) failed)" : "")) }
        let waiting = reminders.count
        if waiting > 0 { parts.append("\(waiting) reminder\(waiting == 1 ? "" : "s") waiting") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
#endif

    // MARK: Demo (`--office-demo`): fake events, so it can be filmed without real data.

    public static var demoCount: Int { demoEvents(now: 0).count }
    public static func demoEvent(_ n: Int, now: Double) -> OfficeEvent {
        let all = demoEvents(now: now)
        return all[((n % all.count) + all.count) % all.count]
    }

#if PUBLIC_BUILD
    static func demoEvents(now: Double) -> [OfficeEvent] {
        [OfficeEvent(source: "demo", kind: "ping", title: "A script said hello", severity: .info, at: now)]
    }
#else
    static func demoEvents(now: Double) -> [OfficeEvent] {
        let all: [OfficeEvent] = [
            OfficeEvent(source: "amazon", kind: "sale", title: "Pixel mug", amount: 14.99, severity: .good, at: now),
            OfficeEvent(source: "crypto", kind: "position", title: "Trend bot", detail: "size 1.2", amount: 4.2, severity: .good, at: now),
            OfficeEvent(source: "discord", kind: "mention", title: "Sam in #builds", detail: "the new terrarium looks amazing", at: now),
            OfficeEvent(source: "n8n", kind: "run", title: "Nightly sync", severity: .good, at: now),
            OfficeEvent(source: "amazon", kind: "sale", title: "Sticker pack", amount: 6.5, severity: .good, at: now),
            OfficeEvent(source: "crypto", kind: "position", title: "Grid bot", detail: "size 0.6", amount: -1.8, severity: .info, at: now),
            OfficeEvent(source: "n8n", kind: "run", title: "Lead import", detail: "Demo: failed once", severity: .urgent, at: now),
            OfficeEvent(source: "crypto", kind: "paused", title: "Grid bot", severity: .info, at: now),
            OfficeEvent(source: "amazon", kind: "return", title: "Sticker pack", amount: 6.5, severity: .info, at: now),
            OfficeEvent(source: "claude", kind: "done", title: "Gremlets: Claude is done", severity: .good, at: now),
            OfficeEvent(source: "claude", kind: "note", title: "Tests passing", detail: "217 tests, all green", severity: .info, at: now),
            OfficeEvent(source: "claude", kind: "waiting", title: "PhotoToPart: Claude needs you", severity: .warn, at: now),
            OfficeEvent(source: "demo", kind: "ping", title: "A script said hello", severity: .info, at: now),
            OfficeEvent(source: "farm", kind: "trade", title: "Lucid 0001 · Long 1 MNQ", detail: "Demo: target", amount: 96, severity: .good, at: now),
            OfficeEvent(source: "farm", kind: "trade", title: "Lucid 0001 · Long 1 MNQ", detail: "Demo: stop", amount: -54, severity: .info, at: now),
            OfficeEvent(source: "claude", kind: "error", title: "Build failed twice", detail: "Demo only", severity: .urgent, at: now),
        ]
        return all
    }
#endif
}
