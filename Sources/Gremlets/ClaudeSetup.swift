import Foundation

/// One click from the menu instead of a script: puts the hook (`gremlet-phone-gate`, bundled in the app) in
/// ~/Library/Application Support/Gremlets/bin and adds Claude Code's four hooks to ~/.claude/settings.json, keeping a
/// backup of the old file beside it. Undo takes them out again. The same hooks scripts/install-phone-remote adds.
enum ClaudeSetup {
    static var bin: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/bin")
    }
    static var gate: URL { bin.appendingPathComponent("gremlet-phone-gate") }
    static var settings: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json") }

    /// The gate inside the app (Contents/Resources), or the repo's when running from a checkout.
    private static var bundledGate: URL? {
        if let u = Bundle.main.url(forResource: "gremlet-phone-gate", withExtension: nil) { return u }
        let repo = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("DesktopPets/scripts/gremlet-phone-gate")
        return FileManager.default.fileExists(atPath: repo.path) ? repo : nil
    }

    /// Claude Code's settings already run our gate (from here, or from the script install).
    static var installed: Bool {
        guard let s = try? String(contentsOf: settings, encoding: .utf8) else { return false }
        return s.contains("gremlet-phone-gate")
    }

    enum Problem: LocalizedError {
        case noGate, badSettings
        var errorDescription: String? {
            switch self {
            case .noGate: "The hook script isn't inside this copy of Gremlets."
            case .badSettings: "~/.claude/settings.json isn't valid JSON, so it was left alone."
            }
        }
    }

    static func install() throws {
        guard let src = bundledGate else { throw Problem.noGate }
        let fm = FileManager.default
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try? fm.removeItem(at: gate)
        try fm.copyItem(at: src, to: gate)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gate.path)
        try edit { hooks in
            let cmd = "\"\(gate.path)\""
            func entry(_ matcher: String?, _ command: String, _ timeout: Int) -> [String: Any] {
                var e: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": timeout]]]
                if let matcher { e["matcher"] = matcher }
                return e
            }
            hooks["PermissionRequest", default: []].append(entry(nil, cmd, 3600))
            hooks["Stop", default: []].append(entry(nil, cmd, 43200))
            hooks["PreToolUse", default: []].append(entry("AskUserQuestion", cmd, 3600))
            hooks["PreToolUse", default: []].append(entry("*", cmd + " halt", 5))
        }
    }

    static func remove() throws { try edit { _ in } }

    /// Reads the settings, drops every hook entry of ours, lets `add` put new ones in, writes it back (with a backup).
    private static func edit(_ add: (inout [String: [[String: Any]]]) -> Void) throws {
        let fm = FileManager.default
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: settings), !data.isEmpty {
            guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem.badSettings }
            root = o
            try? data.write(to: settings.deletingLastPathComponent()
                .appendingPathComponent("settings.json.before-gremlets-\(Int(Date().timeIntervalSince1970))"))
        }
        var hooks: [String: [[String: Any]]] = [:]
        for (event, v) in (root["hooks"] as? [String: Any] ?? [:]) {
            let kept = (v as? [[String: Any]] ?? []).filter { e in
                !((e["hooks"] as? [[String: Any]]) ?? []).contains { ($0["command"] as? String ?? "").contains("gremlet-phone-gate") }
            }
            if !kept.isEmpty { hooks[event] = kept }
        }
        add(&hooks)
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try out.write(to: settings, options: .atomic)
    }
}
