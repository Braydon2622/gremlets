import Foundation
import GremletsCore

/// Reads what Claude and Codex keep on this Mac (never writes to it) and turns it into one list of conversations
/// (GremletsCore/AgentBoard.swift). It also keeps its own copy of the words, so a conversation can still be found and
/// read after Claude cleans it up (it does that after about a month). The copies stay in Gremlets' folder on this Mac,
/// readable only by you. Everything here runs on `queue`.
final class AgentFeed {
    struct Kept: Codable, Equatable { var path: String; var read: UInt64; var changed: Double; var facts: AgentFileFacts }
    struct Peek: Equatable {
        var entries: [DeskTranscript.Entry] = []
        var files: [String] = []
    }

    let queue = DispatchQueue(label: "gremlets.agents", qos: .utility)
    private let home: URL
    let folder: URL
    private var index: [String: Kept] = [:]
    /// Read, but not on disk yet: words and how far they go are written together, every other minute, not at every line.
    private var unsaved: [String: Data] = [:], dirty = false, savedAt = 0.0
    /// For whoever is busy: when their files last changed, and whether a command or a helper is running. (On `queue`.)
    struct Pulse: Equatable { var moved = 0.0, tool = false }
    private(set) var pulse: [String: Pulse] = [:]
    private var fromApp: [String: (changed: Double, value: (chat: AgentChat, turnEnded: Double, focused: Double, asks: Bool)?)] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        folder = home.appendingPathComponent("Library/Application Support/Gremlets/Agents")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let i = Salvage.file(SavedMap<Kept>.self, folder.appendingPathComponent("index.json")) { index = i.items }
    }

    /// Keep a copy of the words.
    static var keeps: Bool {
        get { UserDefaults.standard.object(forKey: "agents.keep") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "agents.keep") }
    }

    private func children(_ path: String) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: home.appendingPathComponent(path), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }
    private static func stat(_ u: URL) -> (size: UInt64, changed: Double)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path) else { return nil }
        return ((a[.size] as? NSNumber)?.uint64Value ?? 0, (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }

    // MARK: The list

    /// `waiting`: conversations a hook says are stopped at a prompt. `seen`: when you last dealt with each chat here.
    /// `finished`: busy only because a hook holds them for a reply from the phone.
    func scan(waiting: Set<String>, finished: Set<String> = [], seen: [String: Double], now: Double = Date().timeIntervalSince1970) -> [AgentChat] {
        var running: [String: AgentProcess] = [:]
        for f in children(".claude/sessions") where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f), let p = AgentProcess.parse(d), kill(p.pid, 0) == 0 || errno == EPERM else { continue }
            for k in [p.host, p.conversation].compactMap({ $0 }) where (running[k]?.updated ?? -1) < p.updated { running[k] = p }
        }
        var out: [AgentChat] = [], known = Set<String>(), files = Set<String>(); pulse = [:]
        for a in children("Library/Application Support/Claude/claude-code-sessions") {
            for b in (try? FileManager.default.contentsOfDirectory(at: a, includingPropertiesForKeys: nil)) ?? [] {
                for f in (try? FileManager.default.contentsOfDirectory(at: b, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
                    guard let s = Self.stat(f) else { continue }
                    files.insert(f.path)
                    if fromApp[f.path]?.changed != s.changed { fromApp[f.path] = (s.changed, (try? Data(contentsOf: f)).flatMap(AgentChat.fromApp)) }
                    guard let v = fromApp[f.path]?.value else { continue }
                    var c = v.chat
                    let p = running[c.id] ?? running[c.conversation]
                    if let p { known.insert(p.conversation); c.live = true }
                    known.insert(c.conversation)
                    let k = index[c.conversation]
                    c.branch = k?.facts.branch; c.pullRequest = k?.facts.pullRequest
                    let busy = p?.busy == true && !finished.contains(p?.conversation ?? c.conversation)
                    c.state = AgentBoard.state(busy: busy, waiting: (p?.waiting ?? false) || (busy && waiting.contains(c.conversation)), asks: v.asks,
                                               turnEnded: v.turnEnded, focused: v.focused, seen: seen[c.id] ?? 0, now: now)
                    if c.live, c.state == .working || c.state == .needsYou { c.subs = subs(c.conversation, now: now) }
                    if c.state == .working { feel(c) }
                    if c.state == .working { c.note = k?.facts.last.map(\.text).flatMap(Self.line) ?? c.note }
                    out.append(c)
                }
            }
        }
        fromApp = fromApp.filter { files.contains($0.key) }

        // Claude in a terminal, and conversations the app no longer lists.
        for (id, k) in index where !known.contains(id) && !k.facts.automated && k.facts.turns > 0 {
            let p = running[id]
            var c = AgentChat(id: id, conversation: id, source: k.facts.inApp ? .app : .terminal, title: k.facts.title ?? p?.name ?? k.facts.firstWords ?? "Untitled chat",
                              folder: k.facts.folder ?? "", note: k.facts.last.map(\.text).flatMap(Self.line), lastActive: k.facts.last?.at ?? k.changed)
            c.live = p != nil; c.turns = k.facts.turns; c.model = k.facts.model; c.branch = k.facts.branch; c.pullRequest = k.facts.pullRequest
            c.gone = !FileManager.default.fileExists(atPath: k.path)
            c.archived = c.gone || k.facts.inApp
            let asks = k.facts.last.map { !$0.you && DeskText.question($0.text) != nil } ?? false
            let fresh = p != nil || now - c.lastActive < 86400
            let busy = p?.busy == true && !finished.contains(id)
            c.state = AgentBoard.state(busy: busy, waiting: (p?.waiting ?? false) || (busy && waiting.contains(id)), asks: asks,
                                       turnEnded: fresh ? c.lastActive : 0, focused: 0, seen: seen[id] ?? 0, now: now)
            if busy { c.subs = subs(id, now: now); feel(c) }
            out.append(c)
        }
        // Codex's own list (a chat can be on it more than once: the last line is the latest).
        if let s = try? String(contentsOf: home.appendingPathComponent(".codex/session_index.jsonl"), encoding: .utf8) {
            var codex: [String: AgentChat] = [:]
            for l in s.split(separator: "\n") { if let c = AgentChat.fromCodex(String(l)) { codex[c.id] = c } }
            out += codex.values
        }
        return out
    }

    private func feel(_ c: AgentChat) {
        guard let k = index[c.conversation] else { return }
        var x = Pulse(moved: Self.stat(URL(fileURLWithPath: k.path))?.changed ?? k.changed)
        x.moved = max(x.moved, helpers[c.conversation] ?? 0)
        if let h = FileHandle(forReadingAtPath: k.path) {
            defer { try? h.close() }
            let end = (try? h.seekToEnd()) ?? 0; try? h.seek(toOffset: end > 65_536 ? end - 65_536 : 0)
            x.tool = AgentTranscript.midTool((try? h.readToEnd()) ?? Data())
        }
        if c.subs.contains(where: { !$0.back }) { x.tool = true }
        pulse[c.id] = x
    }
    private var helpers: [String: Double] = [:]
    /// The sub-agents a running chat has out, and the ones that came back in the last half hour. Claude keeps a note
    /// and a conversation for each beside the chat's own file.
    private func subs(_ id: String, now: Double) -> [SubAgent] {
        guard let k = index[id] else { return [] }
        let dir = URL(fileURLWithPath: (k.path as NSString).deletingPathExtension + "/subagents")
        var out: [(SubAgent, Double)] = []
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasSuffix(".meta.json") {
            let name = String(f.lastPathComponent.dropLast(10))
            guard let s = Self.stat(dir.appendingPathComponent(name + ".jsonl")) ?? Self.stat(f), now - s.changed < 1800, let d = try? Data(contentsOf: f), let a = SubAgent.parse(d, id: name) else { continue }
            out.append((a, s.changed))
        }
        helpers[id] = out.map(\.1).max()
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func line(_ s: String) -> String? {
        let t = s.replacingOccurrences(of: #"[*`#]+"#, with: "", options: .regularExpression).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? nil : String(t.prefix(300))
    }

    // MARK: The words

    /// Reads what's new in every Claude conversation. The first time that's everything; afterwards a few lines.
    /// Returns whether anything was read.
    @discardableResult
    func catchUp() -> Bool {
        var changed = false
        var logs: [AgentTranscript.Log] = []
        for dir in children(".claude/projects") {
            for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "jsonl" {
                if let s = Self.stat(f) { logs.append(.init(id: f.deletingPathExtension().lastPathComponent, path: f.path, size: s.size, changed: s.changed)) }
            }
        }
        for l in AgentTranscript.current(logs) where index[l.id]?.read != l.size || index[l.id]?.path != l.path {
            if read(URL(fileURLWithPath: l.path), id: l.id, size: l.size, modified: l.changed) { changed = true }
        }
        dirty = dirty || changed
        let now = Date().timeIntervalSince1970
        if dirty, now - savedAt > 120 || unsaved.values.reduce(0, { $0 + $1.count }) > 4 << 20 { flush() }
        return changed
    }
    /// Writes down what was read. Should Gremlets be killed before this, it reads those lines again: nothing is lost or doubled.
    func flush() {
        guard dirty else { return }
        for (id, d) in unsaved {
            let u = words(id)
            if let h = try? FileHandle(forWritingTo: u) { _ = try? h.seekToEnd(); try? h.write(contentsOf: d); try? h.close() } else { write(d, to: u) }
        }
        unsaved = [:]; dirty = false; savedAt = Date().timeIntervalSince1970
        if let d = try? JSONEncoder().encode(index) { write(d, to: folder.appendingPathComponent("index.json")) }
    }

    private func words(_ id: String) -> URL { folder.appendingPathComponent(id + ".words") }

    private func read(_ f: URL, id: String, size: UInt64, modified: Double) -> Bool {
        var k = index[id] ?? Kept(path: f.path, read: 0, changed: modified, facts: AgentFileFacts())
        // Another file than before: go on where we were if it's a copy with more in it, else read it from the start.
        if k.read > size || (k.path != f.path && !AgentTranscript.goesOn(k.path, f.path, at: k.read)) { k.read = 0; k.facts = AgentFileFacts(); unsaved[id] = nil; try? FileManager.default.removeItem(at: words(id)) }
        k.path = f.path; k.changed = modified
        guard let h = try? FileHandle(forReadingFrom: f) else { return false }
        defer { try? h.close() }
        let start = k.read
        var chunk = 8 << 20
        while k.read < size {
            let more: Bool = autoreleasepool {
                guard (try? h.seek(toOffset: k.read)) != nil, let d = try? h.read(upToCount: chunk), !d.isEmpty else { return false }
                guard let nl = d.lastIndex(of: 10) else {
                    // One line longer than the chunk: take a bigger bite, unless it's still being written.
                    if k.read + UInt64(d.count) >= size { return false }
                    chunk *= 2
                    return true
                }
                let whole = d.prefix(through: nl)
                let said = AgentTranscript.read(whole, into: &k.facts)
                if Self.keeps { append(said, to: id) }
                k.read += UInt64(whole.count)
                chunk = 8 << 20
                return true
            }
            if !more { break }
        }
        let moved = index[id]?.path != k.path
        index[id] = k
        return k.read != start || moved
    }

    private func append(_ said: [AgentTranscript.Said], to id: String) {
        guard !said.isEmpty else { return }
        let e = JSONEncoder(); e.outputFormatting = .withoutEscapingSlashes
        var d = Data()
        for s in said { if let l = try? e.encode(s) { d.append(l); d.append(10) } }
        unsaved[id, default: Data()].append(d)
    }

    /// Only you can read it.
    private func write(_ d: Data, to u: URL) {
        if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        if let h = try? FileHandle(forWritingTo: u) { try? h.truncate(atOffset: 0); try? h.write(contentsOf: d); try? h.close() }
    }

    /// Deletes the copies (Claude's own files aren't touched) and starts over without them.
    func forgetWords() {
        unsaved = [:]
        for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "words" { try? FileManager.default.removeItem(at: u) }
        index = index.filter { FileManager.default.fileExists(atPath: $0.value.path) }
        if let d = try? JSONEncoder().encode(index) { write(d, to: folder.appendingPathComponent("index.json")) }
    }
    /// Reads everything again from the start (after turning the copies back on).
    func startOver() { unsaved = [:]; for k in index.keys { index[k]?.read = 0; index[k]?.facts = AgentFileFacts(); try? FileManager.default.removeItem(at: words(k)) } }

    /// Conversations that say every word you typed, with the first place they do.
    func find(_ search: String) -> [String: String] {
        let want = search.lowercased().split(whereSeparator: \.isWhitespace).map { Array($0.utf8) }
        guard !want.isEmpty else { return [:] }
        flush()
        var out: [String: String] = [:]
        for id in index.keys {
            autoreleasepool {
                guard let d = try? Data(contentsOf: words(id), options: .mappedIfSafe) else { return }
                // ASCII letters to lower case, everything else as it is.
                let low = d.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
                var first: Int?
                for w in want {
                    let at = low.withUnsafeBytes { r in memmem(r.baseAddress!, r.count, w, w.count).map { UnsafeRawPointer($0) - r.baseAddress! } }
                    guard let at else { return }
                    first = first ?? at
                }
                guard let at = first else { return }
                let a = d[..<at].lastIndex(of: 10).map { $0 + 1 } ?? 0, b = d[at...].firstIndex(of: 10) ?? d.count
                if let s = try? JSONDecoder().decode(AgentTranscript.Said.self, from: d[a..<b]) {
                    let t = Self.line(String(s.text.prefix(6000))) ?? "", word = String(decoding: want[0], as: UTF8.self)
                    let r = s.text.range(of: word, options: .caseInsensitive)
                    let from = r.map { s.text.index($0.lowerBound, offsetBy: -40, limitedBy: s.text.startIndex) ?? s.text.startIndex }
                    let bit = from.flatMap { Self.line(String(s.text[$0...].prefix(160))) } ?? t
                    out[id] = (s.you ? "You: " : "") + (from == s.text.startIndex || from == nil ? "" : "…") + bit
                } else { out[id] = "" }
            }
        }
        return out
    }

    /// The last part of a conversation: from Claude's file if it's there, else from the copy.
    func peek(_ id: String, keep: Int = 60) -> Peek {
        if let k = index[id], let h = FileHandle(forReadingAtPath: k.path) {
            defer { try? h.close() }
            let end = (try? h.seekToEnd()) ?? 0
            for size in [600_000, 6_000_000] as [UInt64] {
                try? h.seek(toOffset: end > size ? end - size : 0)
                let t = DeskTranscript.parse((try? h.readToEnd()) ?? Data(), session: id, project: "", now: 0).transcript
                // (A chat waking up writes a lot that isn't talk, so look further back until there's some of each.)
                let said = t.entries.filter { $0.role != .tool }
                if (said.count >= 6 && said.contains { $0.role == .you }) || end <= size || (size > 1_000_000 && !said.isEmpty) { return Peek(entries: Array(t.entries.suffix(keep)), files: t.files) }
            }
        }
        guard let d = try? Data(contentsOf: words(id)) + (unsaved[id] ?? Data()) else { return Peek() }
        let l = d.split(separator: 10).suffix(60).compactMap { try? JSONDecoder().decode(AgentTranscript.Said.self, from: $0) }
        return Peek(entries: l.map { .init(role: $0.you ? .you : .claude, text: $0.text, at: $0.at) })
    }

    // MARK: The project folder

    struct Git: Equatable { var branch: String?; var changed = 0; var ahead = 0; var repo = false }
    static func git(_ folder: String) -> Git {
        guard !folder.isEmpty, FileManager.default.fileExists(atPath: folder), FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/git") || FileManager.default.fileExists(atPath: "/Applications/Xcode.app") else { return Git() }
        return run(["-C", folder, "--no-optional-locks", "status", "--porcelain=v1", "--branch"]).map(parse(git:)) ?? Git()
    }
    /// What a command says, or nil if it fails.
    static func run(_ arguments: [String], tool: String = "/usr/bin/git") -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = arguments
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return p.terminationStatus == 0 ? out : nil
    }
    /// "## main...origin/main [ahead 2]" and a line for each changed file.
    static func parse(git out: String) -> Git {
        let l = out.split(separator: "\n")
        guard let top = l.first, top.hasPrefix("## ") else { return Git() }
        var g = Git(); g.repo = true; g.changed = l.count - 1
        let name = top.dropFirst(3).components(separatedBy: "...")[0].components(separatedBy: " [")[0]
        g.branch = name.replacingOccurrences(of: "No commits yet on ", with: "")
        if let r = top.range(of: "ahead ") { g.ahead = Int(top[r.upperBound...].prefix { $0.isNumber }) ?? 0 }
        return g
    }
}
