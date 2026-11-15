// Back Office only: left out of public builds (scripts/bundle.sh --public).
#if !PUBLIC_BUILD
import Foundation
import GremletsCore
import SQLite3
import Contacts

/// Texts and calls for the Post Office (generic: anyone with an iPhone and Messages on their Mac). Read-only and
/// private by design: it reads only WHO and WHEN, never a message's text, from the Mac's own Messages and call
/// history databases. macOS guards those behind Full Disk Access, which you grant in System Settings; until then
/// this quietly does nothing and Settings says what's needed. Names come from Contacts if Gremlets may read them,
/// otherwise the number or address is shown.
final class PhoneSource: OfficeSource {
    let id = "phone", every = 20.0
    private let mem = SourceMemory(id: "phone")
    let messages: URL, calls: URL
    /// What Settings shows: "on", or what's missing.
    static var state = "starting"

    init(home: URL) {
        messages = home.appendingPathComponent("Library/Messages/chat.db")
        calls = home.appendingPathComponent("Library/Application Support/CallHistoryDB/CallHistory.storedata")
    }

    var enabled: Bool { UserDefaults.standard.object(forKey: "office.phone") as? Bool ?? true }

    func poll(now: Double) -> [OfficeEvent] {
        guard enabled else { PhoneSource.state = "off"; return [] }
        var out: [OfficeEvent] = []
        var ok = false
        // Texts: new incoming messages since last time (sender and chat name only; the text column is never read).
        if let maxRow = sqliteRows(messages, "SELECT MAX(ROWID) AS m FROM message").first?["m"] as? Double {
            ok = true
            let last = mem.get("msg") as Double? ?? maxRow   // first look: just learn where we are
            let rows = sqliteRows(messages, """
                SELECT m.ROWID AS r, m.date AS d, h.id AS who, c.display_name AS grp FROM message m
                LEFT JOIN handle h ON h.ROWID = m.handle_id
                LEFT JOIN chat_message_join j ON j.message_id = m.ROWID LEFT JOIN chat c ON c.ROWID = j.chat_id
                WHERE m.ROWID > \(Int(last)) AND m.is_from_me = 0 AND m.item_type = 0 ORDER BY m.ROWID LIMIT 8
                """)
            var seen = Set<String>()
            for r in rows {
                let who = name(for: r["who"] as? String)
                let grp = (r["grp"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let title = grp.map { "\(who) in \($0)" } ?? "Text from \(who)"
                guard seen.insert(title).inserted else { continue }   // a burst from one person is one letter
                out.append(OfficeEvent(source: "texts", kind: "mention", title: String(title.prefix(80)), severity: .good, link: nil, at: appleTime(r["d"] as? Double) ?? now))
            }
            mem.set(max(last, rows.compactMap { $0["r"] as? Double }.max() ?? last), "msg")
        }
        // Calls: missed ones (not answered, not made by you).
        if let maxCall = sqliteRows(calls, "SELECT MAX(Z_PK) AS m FROM ZCALLRECORD").first?["m"] as? Double {
            ok = true
            let last = mem.get("call") as Double? ?? maxCall
            let rows = sqliteRows(calls, "SELECT Z_PK AS r, ZADDRESS AS who, ZNAME AS nm, ZDATE AS d FROM ZCALLRECORD WHERE Z_PK > \(Int(last)) AND ZANSWERED = 0 AND ZORIGINATED = 0 ORDER BY Z_PK LIMIT 5")
            for r in rows {
                let who = (r["nm"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? name(for: r["who"] as? String)
                out.append(OfficeEvent(source: "calls", kind: "mention", title: "Missed call from \(who)", severity: .good,
                                       at: (r["d"] as? Double).map { $0 + 978_307_200 } ?? now))
            }
            mem.set(max(last, maxCall), "call")
        }
        PhoneSource.state = ok ? "on" : "needs Full Disk Access"
        return out.map { var e = $0; e.at = min(e.at, now); return e }
    }

    /// Messages keeps time in seconds (older) or nanoseconds (newer) since 2001.
    private func appleTime(_ d: Double?) -> Double? {
        guard let d, d > 0 else { return nil }
        return (d > 1e12 ? d / 1e9 : d) + 978_307_200
    }

    private var names: [String: String] = [:]
    private func name(for handle: String?) -> String {
        guard let handle, !handle.isEmpty else { return "someone" }
        if let n = names[handle] { return n }
        var found: String?
        if CNContactStore.authorizationStatus(for: .contacts) == .authorized {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey] as [CNKeyDescriptor]
            let pred = handle.contains("@") ? CNContact.predicateForContacts(matchingEmailAddress: handle)
                                            : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: handle))
            if let c = try? CNContactStore().unifiedContacts(matching: pred, keysToFetch: keys).first {
                found = [c.nickname.isEmpty ? c.givenName : c.nickname, c.nickname.isEmpty ? c.familyName : ""].filter { !$0.isEmpty }.joined(separator: " ")
            }
        }
        let n = (found?.isEmpty == false ? found! : handle)
        names[handle] = n
        return n
    }
}

/// Rows from a SQLite file, opened read-only (nil columns left out). Empty if it can't be opened (e.g. no access).
func sqliteRows(_ file: URL, _ sql: String) -> [[String: Any]] {
    var h: OpaquePointer?
    guard sqlite3_open_v2("file:\(file.path)?mode=ro", &h, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { sqlite3_close(h); return [] }
    defer { sqlite3_close(h) }
    sqlite3_busy_timeout(h, 1500)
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
#endif
