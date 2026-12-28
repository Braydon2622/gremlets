import Foundation
import Security
import WidgetKit
import GremletsCore

/// What the app and the widget share through the App Group: the pairing (room in the group's UserDefaults, secret in
/// the group's Keychain) and the last snapshot that opened, so the widget still has a picture when the network is down.
enum WidgetStore {
    static let group = "group.com.braydonhart.gremlets"
    static let widgetKind = "GremletsWidget"

    private static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }
    private static let roomKey = "widget.room", snapKey = "widget.lastSnapshot", secretAccount = "widget.secret"

    // MARK: Pairing

    static var pairing: WidgetPairing? {
        guard let room = defaults.string(forKey: roomKey), let secret = keychainGet(secretAccount) else { return nil }
        return WidgetPairing(room: room, secret: secret)
    }

    static func save(_ p: WidgetPairing) {
        keychainSet(p.secret, for: secretAccount)
        defaults.set(p.room, forKey: roomKey)
        defaults.removeObject(forKey: snapKey)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func forget() {
        keychainDelete(secretAccount)
        defaults.removeObject(forKey: roomKey)
        defaults.removeObject(forKey: snapKey)
        forgetAIStats()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: The last snapshot

    static var lastSnapshot: WidgetSnapshot? {
        defaults.data(forKey: snapKey).flatMap(WidgetSnapshot.decode)
    }

    static func remember(_ s: WidgetSnapshot) {
        if let d = try? s.encoded() { defaults.set(d, forKey: snapKey) }
    }

    /// Everything the Mac and the PC have posted: the widget's snapshot and both desks. CloudKit first; ntfy.sh too,
    /// for a Mac that hasn't moved over yet (the newer note wins).
    struct Fetched {
        var snapshot: WidgetSnapshot?
        var desk: DeskNote?
        var pcDesk: DeskNote?
        /// Every computer's AI stats (the newest from each, remembered in the App Group).
        var ai: [AIStatsNote] = []
        /// iCloud (or the old relay) answered, whatever it had for us.
        var answered = false
    }

    static func fetchAll(snapshotOnly: Bool = false) async -> Fetched {
        guard let p = pairing else { return Fetched() }
        let names = [p.cloudName(.widget), p.cloudName(.aiStats), p.cloudName(.pcAIStats)]
            + (snapshotOnly ? [] : [p.cloudName(.desk), p.cloudName(.pcDesk)])
        async let cloud = CloudStore.fetch(names)
        async let ntfy = poll(p)
        let (c, n) = await (cloud, ntfy)
        var f = Fetched()
        f.answered = c != nil || n != nil
        let cloudSnap = p.openSnapshot(c?[p.cloudName(.widget)])
        let ntfySnap = n.flatMap { p.latest(inPoll: $0) }
        f.snapshot = [cloudSnap, ntfySnap].compactMap { $0 }.max { $0.at < $1.at }
        if let s = f.snapshot, (lastSnapshot?.at ?? 0) <= s.at { remember(s) }
        f.snapshot = lastSnapshot ?? f.snapshot
        let aiNotes = [p.openAIStats(c?[p.cloudName(.aiStats)]), p.openAIStats(c?[p.cloudName(.pcAIStats)])].compactMap { $0 }
            + (n.map { p.latestAIStats(inPoll: $0) } ?? [])
        remember(aiNotes)
        f.ai = aiStats
        if !snapshotOnly {
            let cloudDesk = p.openDesk(c?[p.cloudName(.desk)])
            let ntfyDesk = n.flatMap { p.latestDesk(inPoll: $0) }
            f.desk = [cloudDesk, ntfyDesk].compactMap { $0 }.max { $0.at < $1.at }
            f.pcDesk = p.openDesk(c?[p.cloudName(.pcDesk)]).flatMap { Date().timeIntervalSince1970 - $0.at < 24 * 3600 ? $0 : nil }
            if let v = f.desk?.via { defaults.set(v, forKey: "mac.via") }
            if let pins = f.desk?.pins, let data = try? JSONEncoder().encode(pins) { defaults.set(data, forKey: "mac.pins") }
        }
        return f
    }

    /// The newest snapshot (remembered for next time), or the last one we had if the network let us down.
    static func fetch() async -> WidgetSnapshot? { await fetchAll(snapshotOnly: true).snapshot }

    /// How the Mac hears the phone: "cloud" or "ntfy" (from its latest desk note), nil before the app has seen one.
    static var macVia: String? { defaults.string(forKey: "mac.via") }

    /// What's pinned on the Mac, as of the last desk note (for Siri's "Ask Gremlets about …").
    static var pins: [DeskPin] { defaults.data(forKey: "mac.pins").flatMap { try? JSONDecoder().decode([DeskPin].self, from: $0) } ?? [] }

    /// A computer's change reviews (diffs), from CloudKit.
    static func fetchReviews(pc: Bool) async -> DeskReviews? {
        guard let p = pairing else { return nil }
        let name = p.cloudName(pc ? .pcReviews : .reviews)
        return p.openReviews(await CloudStore.fetch([name])?[name])
    }

    private static func poll(_ p: WidgetPairing) async -> Data? {
        var req = URLRequest(url: p.pollURL, timeoutInterval: 12)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    // MARK: AI stats ("Strava for AI")

    private static let aiKey = "ai.notes"

    /// The newest AI stats from each computer we've heard from.
    static var aiStats: [AIStatsNote] {
        guard let d = defaults.data(forKey: aiKey), let all = try? JSONDecoder().decode([String: Data].self, from: d) else { return [] }
        return all.values.compactMap(AIStatsNote.decodeRelay).sorted { $0.computer.at > $1.computer.at }
    }

    /// Keeps each computer's newest note (a computer not heard from in 30 days is dropped).
    static func remember(_ notes: [AIStatsNote]) {
        guard !notes.isEmpty else { return }
        var all = (defaults.data(forKey: aiKey).flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) }) ?? [:]
        for n in notes {
            if let have = all[n.computer.id].flatMap(AIStatsNote.decodeRelay), have.computer.at >= n.computer.at { continue }
            if let d = try? n.relayData(maxBytes: .max) { all[n.computer.id] = d }
        }
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        all = all.filter { (AIStatsNote.decodeRelay($0.value)?.computer.at ?? .distantPast) > cutoff }
        if let d = try? JSONEncoder().encode(all) { defaults.set(d, forKey: aiKey) }
    }

    static func forgetAIStats() { defaults.removeObject(forKey: aiKey) }

    // MARK: Keychain (shared with the widget through the App Group)

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Gremlets",
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: group]
    }

    private static func keychainGet(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private static func keychainSet(_ value: String, for account: String) {
        keychainDelete(account)
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        // The widget runs while the phone is locked (Lock Screen widgets), so it must be readable after first unlock.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    private static func keychainDelete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
