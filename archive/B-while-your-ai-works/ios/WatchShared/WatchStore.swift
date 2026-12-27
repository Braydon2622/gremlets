import Foundation
import GremletsCore

/// Where the watch keeps the pairing and the last summary (shared with its complication).
enum WatchStore {
    static let group = "group.com.braydonhart.gremlets"
    static var d: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    static var pairing: WidgetPairing? {
        guard let room = d.string(forKey: "watch.room"), let secret = d.string(forKey: "watch.secret") else { return nil }
        return WidgetPairing(room: room, secret: secret)
    }

    static func save(room: String, secret: String) {
        d.set(room, forKey: "watch.room"); d.set(secret, forKey: "watch.secret")
    }

    struct Summary: Codable {
        var waiting: Int; var working: Int; var top: String?; var at: Double
        /// Today's briefing, for the Today complication (nil when there's none from the last day).
        var headline: String?
        var priorities: [String]?
        var briefAt: Double?
    }

    static var summary: Summary? { d.data(forKey: "watch.summary").flatMap { try? JSONDecoder().decode(Summary.self, from: $0) } }
    static func remember(_ s: Summary) { if let data = try? JSONEncoder().encode(s) { d.set(data, forKey: "watch.summary") } }

    /// Fetches both desks and the widget snapshot; also used by the complication.
    struct Fetched {
        var asks: [WatchAsk]
        var snapshot: WidgetSnapshot?
        var brief: DeskBrief?
        /// Claude's latest replies, newest first (the Mac's and the PC's).
        var recent: [DeskChat]
    }

    static func fetch() async -> Fetched? {
        guard let p = pairing else { return nil }
        guard let recs = await CloudStore.fetch([p.cloudName(.desk), p.cloudName(.pcDesk), p.cloudName(.widget)]) else { return nil }
        let macDesk = p.openDesk(recs[p.cloudName(.desk)])
        let mac = macDesk?.asks.map { WatchAsk(ask: $0, pc: false) } ?? []
        let pcDesk = p.openDesk(recs[p.cloudName(.pcDesk)]).flatMap { Date().timeIntervalSince1970 - $0.at < 24 * 3600 ? $0 : nil }
        let pc = pcDesk?.asks.map { WatchAsk(ask: $0, pc: true) } ?? []
        let snap = p.openSnapshot(recs[p.cloudName(.widget)])
        // A plain "Claude is done" note needs nothing from you, so the watch and its complication leave it out.
        let asks = (mac + pc).filter { $0.ask.needsYou }.sorted { $0.ask.at < $1.ask.at }
        let working = snap?.sessions.filter { $0.state == .thinking }.count ?? 0
        let now = Date().timeIntervalSince1970
        let brief = macDesk?.brief.flatMap { now - $0.at < 18 * 3600 ? $0 : nil }
        remember(Summary(waiting: asks.count, working: working, top: asks.first?.ask.project, at: now,
                         headline: brief?.headline, priorities: brief?.top, briefAt: brief?.at))
        let recent = ((macDesk?.recent ?? []) + (pcDesk?.recent ?? [])).sorted { $0.at > $1.at }
        return Fetched(asks: asks, snapshot: snap, brief: brief, recent: recent)
    }
}

struct WatchAsk: Identifiable, Equatable {
    var ask: DeskAsk
    var pc: Bool
    var id: String { ask.id }
}

