import Foundation

// MARK: - A whole Claude conversation, for the phone: what you asked, what Claude said and ran, the files it touched,
// and the diff. The Mac builds it from the session's transcript (JSONL) when the phone asks, seals it, and saves it in
// its own iCloud record (it's far too big for an ntfy note).

public struct DeskTranscript: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public enum Role: String, Codable, Sendable { case you, claude, tool }
        public var role: Role
        public var text: String
        /// For `.tool`: the tool's name (Bash, Edit, Write...).
        public var tool: String?
        public var at: Double?
        /// How Claude's message ended: "end_turn" when it was finished, "tool_use" when it went on to do something, or
        /// "error:" and the kind when it's Claude Code saying that something went wrong.
        public var end: String?
        public init(role: Role, text: String, tool: String? = nil, at: Double? = nil, end: String? = nil) {
            self.role = role; self.text = text; self.tool = tool; self.at = at; self.end = end
        }
    }

    /// The board's short session id ("s3"), so the phone knows it got the one it asked for.
    public var session: String
    public var project: String
    public var at: Double
    public var entries: [Entry]
    /// Files Claude edited or wrote, newest last, as paths inside the project where it can.
    public var files: [String]
    /// `git diff HEAD` in the project, clipped.
    public var diff: String?
    /// Older entries left out to fit.
    public var skipped: Int

    public init(session: String, project: String, at: Double, entries: [Entry], files: [String], diff: String? = nil, skipped: Int = 0) {
        self.session = session; self.project = project; self.at = at; self.entries = entries
        self.files = files; self.diff = diff; self.skipped = skipped
    }

    public static let keepEntries = 300
    public static let entryChars = 4000
    public static let diffChars = 120_000

    /// Reads a Claude Code transcript (one JSON object per line). Skips Claude's private thinking, tool results and
    /// anything it can't read; keeps the newest `keepEntries`.
    public static func parse(_ data: Data, session: String, project: String, now: Double) -> (transcript: DeskTranscript, cwd: String?) {
        var entries: [Entry] = []
        var files: [String] = []
        var cwd: String?
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            if let c = o["cwd"] as? String, !c.isEmpty { cwd = c }
            let type = o["type"] as? String
            // What you said while Claude was busy, handed over between two steps.
            if type == "attachment", let a = o["attachment"] as? [String: Any], a["type"] as? String == "queued_command", a["isMeta"] as? Bool != true, (a["origin"] as? [String: Any])?["kind"] as? String == "human" {
                let words = a["prompt"] as? String ?? (a["prompt"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
                if let t = words.flatMap(userText) { entries.append(.init(role: .you, text: clip(t), at: (o["timestamp"] as? String).flatMap { iso.date(from: $0)?.timeIntervalSince1970 })) }
                continue
            }
            // Written by an agent or by the app, not by you.
            if type == "user", let k = (o["origin"] as? [String: Any])?["kind"] as? String, k != "human" { continue }
            guard type == "user" || type == "assistant", o["isMeta"] as? Bool != true, o["isCompactSummary"] as? Bool != true,
                  let msg = o["message"] as? [String: Any] else { continue }
            let at = (o["timestamp"] as? String).flatMap { iso.date(from: $0)?.timeIntervalSince1970 }
            let end = type == "assistant" ? o["isApiErrorMessage"] as? Bool == true ? "error:" + (o["error"] as? String ?? "unknown") : msg["stop_reason"] as? String : nil
            if let s = msg["content"] as? String {
                if type == "user", let t = userText(s) { entries.append(.init(role: .you, text: clip(t), at: at)) }
                else if type == "assistant", !s.isEmpty { entries.append(.init(role: .claude, text: clip(s), at: at, end: end)) }
                continue
            }
            for b in msg["content"] as? [[String: Any]] ?? [] {
                switch b["type"] as? String {
                case "text":
                    guard let t = b["text"] as? String else { continue }
                    if type == "user" { if let t = userText(t) { entries.append(.init(role: .you, text: clip(t), at: at)) } }
                    else if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { entries.append(.init(role: .claude, text: clip(t), at: at, end: end)) }
                case "tool_use" where type == "assistant":
                    let name = b["name"] as? String ?? "Tool"
                    let input = b["input"] as? [String: Any] ?? [:]
                    if ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(name),
                       let f = (input["file_path"] ?? input["notebook_path"]) as? String {
                        files.removeAll { $0 == f }; files.append(f)
                    }
                    entries.append(.init(role: .tool, text: clip(describe(name, input), 600), tool: name, at: at, end: end))
                default: continue
                }
            }
        }
        let skipped = max(0, entries.count - keepEntries)
        if let c = cwd { files = files.map { $0.hasPrefix(c + "/") ? String($0.dropFirst(c.count + 1)) : $0 } }
        let t = DeskTranscript(session: session, project: project, at: now, entries: Array(entries.suffix(keepEntries)),
                               files: Array(files.suffix(60)), skipped: skipped)
        return (t, cwd)
    }

    /// What you typed, minus the wrappers Claude Code puts around commands, hooks and pasted output.
    static func userText(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.hasPrefix("<local-command") || t.hasPrefix("<system-reminder>") || t.hasPrefix("<task-notification>") || t.hasPrefix("Caveat:")
            || t.hasPrefix("[Request interrupted") { return nil }
        if t.hasPrefix("<command-name>") {
            // A slash command: show it as typed.
            if let r = t.range(of: "<command-name>"), let e = t.range(of: "</command-name>") { return String(t[r.upperBound..<e.lowerBound]) }
            return nil
        }
        return t
    }

    /// One line for a tool call: the command, the file, the search.
    static func describe(_ name: String, _ input: [String: Any]) -> String {
        func s(_ k: String) -> String? { (input[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        switch name {
        case "Bash": return s("command") ?? "Ran a command"
        case "Edit", "MultiEdit", "Write", "Read": return s("file_path") ?? name
        case "NotebookEdit": return s("notebook_path") ?? name
        case "Grep", "Glob": return s("pattern") ?? name
        case "WebFetch": return s("url") ?? name
        case "WebSearch": return s("query") ?? name
        case "Task", "Agent": return s("description") ?? "A helper"
        default: return s("description") ?? s("command") ?? s("file_path") ?? s("query") ?? ""
        }
    }

    static func clip(_ s: String, _ n: Int = entryChars) -> String {
        s.count > n ? String(s.prefix(n)) + "…" : s
    }

    public static func clipDiff(_ s: String) -> String {
        s.utf8.count > diffChars ? String(decoding: Array(s.utf8.prefix(diffChars)), as: UTF8.self) + "\n… (more on the Mac)" : s
    }
}

extension WidgetPairing {
    public func seal(_ t: DeskTranscript) throws -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try NoteSeal.seal(try e.encode(t), key: key, room: room)
    }

    public func openTranscript(_ data: Data?) -> DeskTranscript? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return try? JSONDecoder().decode(DeskTranscript.self, from: plain)
    }
}

/// A picture shared to Gremlets on the phone (a screenshot, a photo), on its way to Claude on the Mac. The phone seals
/// it into its own iCloud record; the phone note that starts Claude names its id ("image:<id>" in `title`).
public struct SharedImage: Codable, Equatable, Sendable {
    public var id: String
    public var jpeg: Data
    public init(id: String, jpeg: Data) { self.id = id; self.jpeg = jpeg }
    /// Leaves room for sealing (base64) under CloudKit's 1 MB record cap.
    public static let maxBytes = 650_000
}

extension WidgetPairing {
    public func seal(_ i: SharedImage) throws -> String {
        try NoteSeal.seal(try JSONEncoder().encode(i), key: key, room: room)
    }

    public func openImage(_ data: Data?) -> SharedImage? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return try? JSONDecoder().decode(SharedImage.self, from: plain)
    }
}
