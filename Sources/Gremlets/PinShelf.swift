import AppKit
import GremletsCore

/// What's pinned on the phone's home screen (DeskPin): projects on this Mac and Claude pages (artifacts and the like).
///
/// - Projects: every Claude Code session tells us its folder (the hook's `cwd`, which stays on this Mac). The most
///   recent ones are offered to the phone for pinning; only an id and the folder's name go out.
/// - Links: pasted or shared on the phone, or pinned by Claude itself (the `gremlets_pin` MCP tool).
/// - "Start": a message from the phone opens a new Terminal window running `claude "<message>"` in the project's
///   folder (for a link, in your home folder, with the link in the message). Its prompts and replies then reach the
///   phone like any other session's.
final class PinShelf {
    private struct Folder: Codable { var path: String; var name: String; var at: Double }

    /// The pin id for "no project, just start Claude" (in the home folder).
    static let home = DeskPin.home

    private let d = UserDefaults.standard
    private var folders: [String: Folder] = [:]   // id → folder
    private(set) var pins: [DeskPin] = []
    var onChange: () -> Void = {}

    init() {
        if let f = d.savedMap(Folder.self, "pins.folders") { folders = f }
        if let p = d.savedList(DeskPin.self, "pins.v1") { pins = p }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(folders) { d.set(data, forKey: "pins.folders") }
        if let data = try? JSONEncoder().encode(pins) { d.set(data, forKey: "pins.v1") }
        onChange()
    }

    /// A Claude Code session is working in `path`.
    func saw(folder path: String, at now: Double = Date().timeIntervalSince1970) {
        var isDir: ObjCBool = false
        let path = (path as NSString).standardizingPath
        guard path.hasPrefix("/"), path != NSHomeDirectory(), FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return }
        let id = DeskPin.id(folder: path)
        let fresh = folders[id] == nil || now - (folders[id]?.at ?? 0) > 3600
        folders[id] = Folder(path: path, name: String((path as NSString).lastPathComponent.prefix(60)), at: now)
        // Keep the 40 most recent.
        if folders.count > 40 {
            for (k, _) in folders.sorted(by: { $0.value.at > $1.value.at }).dropFirst(40) where !pins.contains(where: { $0.id == k }) { folders[k] = nil }
        }
        if fresh { save() } else if let data = try? JSONEncoder().encode(folders) { d.set(data, forKey: "pins.folders") }
    }

    /// Recent projects that aren't pinned yet, newest first.
    var offers: [DeskPin] {
        let pinned = Set(pins.map(\.id))
        return folders.filter { !pinned.contains($0.key) }.sorted { $0.value.at > $1.value.at }.prefix(DeskPin.offer)
            .map { DeskPin(id: $0.key, kind: .project, title: $0.value.name, at: $0.value.at) }
    }

    @discardableResult
    func pin(project id: String) -> Bool {
        guard let f = folders[id], !pins.contains(where: { $0.id == id }) else { return false }
        pins.insert(DeskPin(id: id, kind: .project, title: f.name, at: Date().timeIntervalSince1970), at: 0)
        trim(); save()
        return true
    }

    /// Pins a link (an artifact or any https page). Pinning it again just renames it and moves it to the top.
    @discardableResult
    func pin(link text: String, title: String?) -> DeskPin? {
        guard let url = DeskPin.link(text) else { return nil }
        let id = DeskPin.id(link: url.absoluteString)
        let name = SpeechText.clean(title).map { String($0.prefix(80)) } ?? pins.first { $0.id == id }?.title ?? DeskPin.title(for: url)
        pins.removeAll { $0.id == id }
        let p = DeskPin(id: id, kind: .artifact, title: name, url: url.absoluteString, at: Date().timeIntervalSince1970)
        pins.insert(p, at: 0)
        trim(); save()
        return p
    }

    func unpin(_ id: String) {
        guard pins.contains(where: { $0.id == id }) else { return }
        pins.removeAll { $0.id == id }
        save()
    }

    private func trim() { if pins.count > DeskPin.keep { pins.removeLast(pins.count - DeskPin.keep) } }

    /// Opens a pinned project's folder on the Mac (Finder), or a link in the browser.
    func open(_ id: String) {
        if let f = folders[id] { NSWorkspace.shared.open(URL(fileURLWithPath: f.path)) }
        else if let u = pins.first(where: { $0.id == id })?.url.flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) }
    }

    // MARK: Starting Claude

    /// The prompt and folder for a new session on pin `id`, or nil if it's unknown (or its folder is gone).
    func plan(start id: String, message: String) -> (folder: String, prompt: String)? {
        let text = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        // Not about any project: a new session in your home folder (Send to Claude from the share sheet).
        if id == Self.home { return text.isEmpty ? nil : (NSHomeDirectory(), text) }
        guard !text.isEmpty, let pin = pins.first(where: { $0.id == id }) ?? offers.first(where: { $0.id == id }) else { return nil }
        switch pin.kind {
        case .project:
            guard let f = folders[id], FileManager.default.fileExists(atPath: f.path) else { return nil }
            return (f.path, text)
        case .artifact:
            guard let url = pin.url else { return nil }
            return (NSHomeDirectory(), "\(text)\n\nThis is about \"\(pin.title)\": \(url)")
        }
    }

    /// Opens a new Terminal window running Claude Code in `folder` with `prompt`. Returns whether it launched.
    @discardableResult
    func start(_ id: String, message: String, origin: String? = nil) -> Bool {
        guard let (folder, prompt) = plan(start: id, message: message) else { return false }
        guard Self.launch(PinShelf.launcher(folder: folder, prompt: prompt, origin: origin)) else { return false }
        if let i = pins.firstIndex(where: { $0.id == id }) { pins[i].at = Date().timeIntervalSince1970; save() }
        return true
    }

    /// Opens a new Terminal window running `script`.
    static func launch(_ script: String) -> Bool {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/Start")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Yesterday's launchers go.
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, Date().timeIntervalSince(m) > 86400 {
                try? FileManager.default.removeItem(at: f)
            }
        }
        let file = dir.appendingPathComponent("claude-\(UUID().uuidString.prefix(8)).command")
        guard (try? script.write(to: file, atomically: true, encoding: .utf8)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
#if DEBUG
        // The test copy only writes the script.
        if ProcessInfo.processInfo.environment["GREMLETS_FAKE_CLAUDE"] != nil { return true }
#endif
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return false }
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    /// The same, for any `claude` command line (resume, a copy, its own worktree). `arguments` are quoted here.
    static func launch(folder: String, claude arguments: [String]) -> Bool {
        launch("""
        #!/bin/zsh -l
        # Started from the Gremlets app.
        cd \(quote(folder)) || exit 1
        clear
        exec claude \(arguments.map(quote).joined(separator: " "))

        """)
    }

    /// The Terminal script: a login shell (so `claude` is on the PATH), in the folder, with the prompt single-quoted.
    static func launcher(folder: String, prompt: String, origin: String? = nil) -> String {
        // The hooks pass GREMLETS_ORIGIN on, so the reply finds its way back to whoever asked (Siri, on the phone).
        let tag = origin.map { $0.filter { $0.isLetter || $0.isNumber || $0 == "-" } }.flatMap { $0.isEmpty ? nil : "export GREMLETS_ORIGIN=\($0)\n" } ?? ""
        return """
        #!/bin/zsh -l
        # Started from the Gremlets app on your iPhone.
        \(tag)cd \(quote(folder)) || exit 1
        clear
        exec claude \(quote(prompt))

        """
    }

    /// Single quotes for zsh: nothing inside is expanded.
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
