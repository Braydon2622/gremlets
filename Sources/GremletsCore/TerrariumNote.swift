import Foundation
import CryptoKit

/// What each Claude Code session is doing (thinking / waiting / done) and the last few changes, for the iPhone's
/// widgets, Live Activity and remote (and the Claude buddy, the stats).
/// Project names go out only when "Show project names" is on; otherwise "Project 1", "Project 2"…
/// (`NoteSeal`, which seals the notes, is in NoteSeal.swift.)
public struct TerrariumStatus: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable, CaseIterable { case thinking, waiting, done }
    public struct Session: Codable, Equatable, Sendable {
        /// A short id for the session (not Claude's own session id).
        public var id: String
        public var project: String
        public var state: State
        /// When it entered this state (Unix seconds). Not in the Terrarium's note (`json()`), only for the phone.
        public var since: Double?
    }
    public struct Event: Codable, Equatable, Sendable {
        public var project: String
        public var state: State
        /// Unix seconds.
        public var at: Double
    }
    public var type = "status"
    public var sessions: [Session]
    /// The last few changes, oldest first.
    public var recent: [Event]

    public init(sessions: [Session], recent: [Event]) { self.sessions = sessions; self.recent = recent }

    public func json() -> [String: Any] {
        ["type": type,
         "sessions": sessions.map { ["id": $0.id, "project": $0.project, "state": $0.state.rawValue] },
         "recent": recent.map { ["project": $0.project, "state": $0.state.rawValue, "at": ($0.at * 10).rounded() / 10] }]
    }

    /// Reads a status note back (what the iPad does; used by the tests to check the round trip).
    public init?(json o: [String: Any]) {
        guard o["type"] as? String == "status", let ss = o["sessions"] as? [[String: Any]], let rs = o["recent"] as? [[String: Any]] else { return nil }
        sessions = ss.compactMap { s in
            guard let id = s["id"] as? String, let p = s["project"] as? String, let st = (s["state"] as? String).flatMap(State.init) else { return nil }
            return Session(id: id, project: p, state: st)
        }
        recent = rs.compactMap { e in
            guard let p = e["project"] as? String, let st = (e["state"] as? String).flatMap(State.init) else { return nil }
            return Event(project: p, state: st, at: (e["at"] as? NSNumber)?.doubleValue ?? 0)
        }
    }
}

public final class TerrariumBoard {
    public static let recentMax = 5
    /// A finished session stays on the board (its flag in the moss) this long.
    public static let doneLinger = 30.0 * 60

    private struct Live { var id: String; var project: String; var state: TerrariumStatus.State; var since: Double }
    private var live: [String: Live] = [:]
    private var order: [String] = []
    private var recent: [TerrariumStatus.Event] = []
    /// Project name → its number for "Project N" (kept by the app so the numbers stay put between launches).
    public var aliases: [String: Int] = [:]

    public init() {}

    /// A session changed state (`state` nil: it ended). Returns whether anything changed.
    @discardableResult
    public func record(session key: String, project: String, state: TerrariumStatus.State?, at now: Double) -> Bool {
        if aliases[project] == nil { aliases[project] = (aliases.values.max() ?? 0) + 1 }
        guard let state else {
            guard live[key] != nil else { return false }
            live[key] = nil; order.removeAll { $0 == key }
            return true
        }
        if let l = live[key], l.state == state, l.project == project { return false }
        if live[key] == nil { order.append(key) }
        live[key] = Live(id: live[key]?.id ?? Self.shortID(key), project: project, state: state, since: now)
        recent.append(TerrariumStatus.Event(project: project, state: state, at: now))
        if recent.count > TerrariumBoard.recentMax { recent.removeFirst(recent.count - TerrariumBoard.recentMax) }
        return true
    }

    /// Drops sessions that finished a while ago. Returns whether anything went.
    @discardableResult
    public func prune(now: Double) -> Bool {
        let gone = live.filter { $0.value.state == .done && now - $0.value.since > TerrariumBoard.doneLinger }.map(\.key)
        for k in gone { live[k] = nil; order.removeAll { $0 == k } }
        return !gone.isEmpty
    }

    /// A session's short id, made from its key so it stays the same when the session drops off the board and comes
    /// back, and across launches (a counter gave one chat a new id each time, so the phone showed it again and again).
    public static func shortID(_ key: String) -> String {
        "s" + String(key.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
    }

    /// The short id the phone knows a session by, and back.
    public func id(forKey key: String) -> String? { live[key]?.id }
    /// Sessions stopped until you say something.
    public var waiting: [String] { live.filter { $0.value.state == .waiting }.map(\.key) }
    public func key(forID id: String) -> String? { live.first { $0.value.id == id }?.key }

    public func name(_ project: String, showNames: Bool) -> String {
        showNames ? String(project.prefix(32)) : "Project \(aliases[project] ?? 1)"
    }

    public func snapshot(showNames: Bool) -> TerrariumStatus {
        TerrariumStatus(sessions: order.compactMap { live[$0] }.map { .init(id: $0.id, project: name($0.project, showNames: showNames), state: $0.state, since: $0.since) },
                        recent: recent.map { .init(project: name($0.project, showNames: showNames), state: $0.state, at: $0.at) })
    }
}
