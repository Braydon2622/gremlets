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
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: The last snapshot

    static var lastSnapshot: WidgetSnapshot? {
        defaults.data(forKey: snapKey).flatMap(WidgetSnapshot.decode)
    }

    static func remember(_ s: WidgetSnapshot) {
        if let d = try? s.encoded() { defaults.set(d, forKey: snapKey) }
    }

    /// Asks ntfy for the Mac's recent notes and returns the newest snapshot (remembered for next time), or the last
    /// one we had if the network or the relay let us down.
    static func fetch() async -> WidgetSnapshot? {
        guard let p = pairing else { return nil }
        var req = URLRequest(url: p.pollURL, timeoutInterval: 12)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let snap = p.latest(inPoll: data) {
            if (lastSnapshot?.at ?? 0) <= snap.at { remember(snap) }
            return lastSnapshot ?? snap
        }
        return lastSnapshot
    }

    /// The Mac's latest desk note (questions waiting, queued tasks, jobs, the overnight report), for the app.
    static func fetchDesk() async -> DeskNote? {
        guard let p = pairing else { return nil }
        var req = URLRequest(url: p.pollURL, timeoutInterval: 12)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return p.latestDesk(inPoll: data)
    }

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
