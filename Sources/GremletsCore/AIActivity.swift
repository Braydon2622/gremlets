import Foundation
#if canImport(SQLite3)
import SQLite3
#endif

/// Which AIs besides Claude Code are in the middle of something right now, read from the files they keep on this Mac.
/// (Claude Code says so itself, through its hooks.) Only whether a turn is running is read, never what it's about.
///
/// - Codex, the app and the command line: its own database lists each turn with a start and, once it's over, an end.
/// - Gemini CLI: rewrites its chat file as it answers, so a file changed in the last few seconds means it's busy.
public enum AIActivity {
    public struct Busy: Equatable, Hashable, Sendable {
        /// "Codex" or "Gemini".
        public let ai: String
        public let session: String
        /// Typed in a terminal, and in which folder (to find the right window).
        public var inTerminal = false
        public var folder: String?
        public init(ai: String, session: String, inTerminal: Bool = false, folder: String? = nil) {
            self.ai = ai; self.session = session; self.inTerminal = inTerminal; self.folder = folder
        }
    }

    /// Nil when it couldn't tell just now (a busy database): whatever was true before still is.
    public static func busy(home: URL, now: Date = Date()) -> [Busy]? {
        guard let c = codex(home.appendingPathComponent(".codex"), now) else { return nil }
        return c + gemini(home.appendingPathComponent(".gemini/tmp"), now)
    }

    /// A turn left open by a crash would look busy for ever: only turns from the last three hours count, and only
    /// while the database is still being written to.
    static func codex(_ dir: URL, _ now: Date) -> [Busy]? {
        #if canImport(SQLite3)
        let fm = FileManager.default
        func changed(_ u: URL) -> Date { (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast }
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        func newest(_ prefix: String) -> URL? {
            names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".sqlite") }.map { dir.appendingPathComponent($0) }.max { changed($0) < changed($1) }
        }
        guard let file = newest("thread_history_") else { return [] }
        let touched = max(changed(file), changed(URL(fileURLWithPath: file.path + "-wal")))
        guard now.timeIntervalSince(touched) < 20 * 60 else { return [] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT DISTINCT thread_id FROM thread_turns WHERE completed_at IS NULL AND started_at > ? LIMIT 6", -1, &st, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, Int64(now.timeIntervalSince1970) - 3 * 3600)
        var out: [Busy] = []
        var step = sqlite3_step(st)
        while step == SQLITE_ROW {
            if let t = sqlite3_column_text(st, 0) { out.append(Busy(ai: "Codex", session: String(cString: t))) }
            step = sqlite3_step(st)
        }
        guard step == SQLITE_DONE else { return nil }
        guard !out.isEmpty, let threads = newest("state_") else { return out }
        // Where each one was started, and leaving out the helpers a turn sends off by itself.
        var info: OpaquePointer?
        guard sqlite3_open_v2(threads.path, &info, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(info); return out }
        defer { sqlite3_close(info) }
        sqlite3_busy_timeout(info, 100)
        return out.compactMap { b in
            var q: OpaquePointer?
            guard sqlite3_prepare_v2(info, "SELECT source, cwd FROM threads WHERE id = ?", -1, &q, nil) == SQLITE_OK else { return b }
            defer { sqlite3_finalize(q) }
            sqlite3_bind_text(q, 1, (b.session as NSString).utf8String, -1, nil)
            guard sqlite3_step(q) == SQLITE_ROW, let s = sqlite3_column_text(q, 0) else { return b }
            let source = String(cString: s)
            if source.hasPrefix("{") { return nil }
            return Busy(ai: b.ai, session: b.session, inTerminal: ["cli", "exec"].contains(source), folder: sqlite3_column_text(q, 1).map { String(cString: $0) })
        }
        #else
        return []
        #endif
    }

    static func gemini(_ dir: URL, _ now: Date) -> [Busy] {
        let fm = FileManager.default
        var out: [Busy] = []
        for project in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).prefix(40) {
            let chats = dir.appendingPathComponent(project).appendingPathComponent("chats")
            for f in (try? fm.contentsOfDirectory(atPath: chats.path)) ?? [] where f.hasPrefix("session-") {
                guard let at = try? fm.attributesOfItem(atPath: chats.appendingPathComponent(f).path)[.modificationDate] as? Date,
                      now.timeIntervalSince(at) < 15 else { continue }
                out.append(Busy(ai: "Gemini", session: f, inTerminal: true))
            }
        }
        return out
    }

    /// Whether a Claude Code conversation file ends with you stopping Claude (Esc). No hook says so. `tail` is the last
    /// stretch of the file; its first line may be cut in half.
    public static func endsInterrupted(_ tail: String) -> Bool {
        for line in tail.split(separator: "\n").reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = o["type"] as? String, type == "user" || type == "assistant", o["isSidechain"] as? Bool != true else { continue }
            guard type == "user", let m = o["message"] as? [String: Any] else { return false }
            if let s = m["content"] as? String { return s.hasPrefix("[Request interrupted by user") }
            return (m["content"] as? [[String: Any]] ?? []).contains { ($0["text"] as? String)?.hasPrefix("[Request interrupted by user") == true }
        }
        return false
    }
}
