import Foundation
import CryptoKit

/// The iPhone widget (docs/plans/TERRARIUM.md, Phase 2). The Mac posts a small sealed `widget` note to its own ntfy
/// channel whenever something worth a glance changes (and every 15 minutes as a heartbeat). The widget wakes on the
/// schedule iOS gives it, asks ntfy for the last few hours of notes, opens the newest one and draws it.
///
/// ntfy keeps notes for about 12 hours, so the widget always has something to show even if the Mac went to sleep;
/// a note older than `WidgetSnapshot.staleAfter` is drawn as "the Gremlets are asleep on the Mac".
///
/// Same sealing as the Terrarium (`NoteSeal`): AES-GCM with a key from a pairing secret that only travels inside
/// the QR code, bound to the room. Only Gremlet species, what they're doing, and Claude's states pass through the relay.
/// Project names go out only when "Show project names" is on.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public enum Doing: String, Codable, Sendable, CaseIterable {
        case sleeping, working, gardening, playing, wandering
        public var label: String {
            switch self {
            case .sleeping: "napping"
            case .working: "helping Claude"
            case .gardening: "gardening"
            case .playing: "playing"
            case .wandering: "wandering"
            }
        }
    }
    public struct Gremlet: Codable, Equatable, Sendable {
        public var species: String
        public var name: String
        public var doing: Doing
        public init(species: String, name: String, doing: Doing) { self.species = species; self.name = name; self.doing = doing }
    }
    public struct Session: Codable, Equatable, Sendable {
        public var project: String
        public var state: TerrariumStatus.State
        /// The board's short id ("s3"), so a tap on the widget can name the session. Nil in notes from older Macs.
        public var id: String?
        /// When it entered this state (Unix seconds), for the widget's live timers.
        public var since: Double?
        public init(project: String, state: TerrariumStatus.State, id: String? = nil, since: Double? = nil) {
            self.project = project; self.state = state; self.id = id; self.since = since
        }
    }

    /// A note older than this means the Mac stopped posting (asleep, quit, offline).
    /// (The Mac posts at least every 30 minutes; this allows for one missed beat.)
    public static let staleAfter: Double = 75 * 60
    /// At most this many Gremlets go in a note (the large widget shows four).
    public static let maxGremlets = 4

    public var type = "widget"
    /// Unix seconds, when the Mac made it.
    public var at: Double
    public var gremlets: [Gremlet]
    public var sessions: [Session]
    /// Claude tasks finished since midnight on the Mac.
    public var doneToday: Int
    /// Whether the Mac has its push key (nil from older Macs), so the phone can explain a test alert that never came.
    public var pushReady: Bool?
    /// Claude's numbers, today and all time (ClaudeStats.swift).
    public var stats: StatsSummary?
    /// The weather at the Mac (a `Sky` name) and the temperature, when Gremlets has a city set.
    public var weather: String?
    public var tempC: Double?

    public init(at: Double, gremlets: [Gremlet], sessions: [Session], doneToday: Int) {
        self.at = at
        self.gremlets = Array(gremlets.prefix(Self.maxGremlets))
        self.sessions = Array(sessions.prefix(6))
        self.doneToday = max(0, doneToday)
    }

    /// The same picture, ignoring when it was made (so the Mac only posts when something visible changed).
    public func sameScene(as o: WidgetSnapshot) -> Bool {
        gremlets == o.gremlets && sessions == o.sessions && doneToday == o.doneToday && pushReady == o.pushReady && stats == o.stats && weather == o.weather && tempC == o.tempC
    }

    public func isStale(now: Double) -> Bool { now - at > Self.staleAfter }

    /// Claude's headline state: waiting beats thinking beats done (waiting is the one that needs you).
    public var claude: TerrariumStatus.State? {
        if sessions.contains(where: { $0.state == .waiting }) { return .waiting }
        if sessions.contains(where: { $0.state == .thinking }) { return .thinking }
        return sessions.isEmpty ? nil : .done
    }

    /// The project waiting for you, if any (the widget shows its sign).
    public var waitingOn: String? { sessions.first { $0.state == .waiting }?.project }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }

    public static func decode(_ data: Data) -> WidgetSnapshot? {
        guard let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data), s.type == "widget" else { return nil }
        return s
    }
}

/// What the iPhone needs to find and open the Mac's notes: a room (the ntfy channel) and the pairing secret.
/// It travels as `gremlets://widget?room=<room>#k=<secret>` (the QR code; the iPhone Camera opens it in the app)
/// or as the code `<room>-<secret>` for pasting.
public struct WidgetPairing: Equatable, Sendable {
    public var room: String
    public var secret: String

    public init(room: String, secret: String) { self.room = room; self.secret = secret }

    public static let relay = "https://ntfy.sh"
    public var topic: String { "gremlets-widget-\(room)" }
    public var key: SymmetricKey { NoteSeal.key(secret: secret, room: room) }
    public var url: String { "gremlets://widget?room=\(room)#k=\(secret)" }
    public var code: String { "\(room)-\(secret)" }
    /// The code an iPhone hands its first computer: a Mac that isn't linked yet takes it as its own pairing (stats,
    /// Claude's approvals, chats, the widget), not just a stats feed. Older apps and Windows read it as the plain code.
    public var mainLink: String { "gremlets://widget?room=\(room)&main=1#k=\(secret)" }
    public static func isMain(_ text: String) -> Bool { text.contains("gremlets://widget") && text.contains("main=1") }
    /// Where to get Gremlets for a Mac or a Windows PC.
    public static let downloadPage = "https://github.com/Braydon2622/gremlets/releases/latest"

    /// Reads a scanned link or a pasted code. Nil if it isn't one.
    public init?(link text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func clean(_ s: Substring) -> String { String(s.filter { $0.isLetter || $0.isNumber }) }
        var room = "", secret = ""
        if t.hasPrefix("gremlets://") {
            guard let comps = URLComponents(string: t) else { return nil }
            room = clean(Substring(comps.queryItems?.first { $0.name == "room" }?.value ?? ""))
            let frag = comps.fragment ?? ""
            if frag.hasPrefix("k=") { secret = clean(frag.dropFirst(2)) }
        } else {
            let parts = t.split(separator: "-", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            room = clean(parts[0]); secret = clean(parts[1])
        }
        guard (8...24).contains(room.count), (16...64).contains(secret.count) else { return nil }
        self.room = room.lowercased(); self.secret = secret
    }

    public static func new() -> WidgetPairing {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        var rng = SystemRandomNumberGenerator()
        let room = String((0..<12).map { _ in alphabet[Int(rng.next() % UInt64(alphabet.count))] })
        return WidgetPairing(room: room, secret: NoteSeal.newSecret())
    }

    /// Seals a snapshot for the relay.
    public func seal(_ s: WidgetSnapshot) throws -> String {
        try NoteSeal.seal(try s.encoded(), key: key, room: room)
    }

    /// The URL that returns the channel's cached notes as JSON lines, without holding a connection open.
    public var pollURL: URL { URL(string: "\(Self.relay)/\(topic)/json?poll=1&since=12h")! }

    /// The newest snapshot in an ntfy poll response (one JSON object per line). Notes that aren't ours, don't open
    /// with this key, or aren't snapshots are skipped.
    public func latest(inPoll body: Data) -> WidgetSnapshot? {
        guard let text = String(data: body, encoding: .utf8) else { return nil }
        let key = self.key
        var best: WidgetSnapshot?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let d = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  msg["event"] as? String == "message", let env = msg["message"] as? String,
                  let plain = NoteSeal.open(env, key: key, room: room),
                  let snap = WidgetSnapshot.decode(plain) else { continue }
            if best == nil || snap.at > best!.at { best = snap }
        }
        return best
    }
}
