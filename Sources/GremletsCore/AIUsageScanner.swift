import Foundation

/// Reads the AI tools' logs on this computer into an `AIUsageBook`, a little at a time: it remembers how far it got
/// in every file, so a scan only reads what was added since the last one. Chat exports (ChatGPT, Claude.ai) come in by
/// `importExport`. Everything stays on this computer; only the counts travel (as an `AIStatsNote`).
public final class AIUsageScanner {
    public struct State: Codable, Equatable {
        public var book = AIUsageBook()
        /// File path → bytes already read.
        public var offsets: [String: UInt64] = [:]
        /// File path → the last assistant message id (Claude Code repeats it across lines).
        public var lastIDs: [String: String] = [:]
        /// File path → the model a Codex session was on.
        public var models: [String: String] = [:]
        /// Compressed Codex logs skipped because no `zstd` was found (install it with Homebrew to count them).
        public var skippedCompressed = 0
        public var lastScan: Date?
        public var imported: [String: Date] = [:]
        /// The counting rules the book was made with (AIUsageBook.rules); older books are counted again.
        public var rules: Int?
        public init() { rules = AIUsageBook.rules }
    }

    public private(set) var state: State
    let home: URL
    let stateURL: URL?

    #if os(macOS)
    public static var defaultHome: URL { FileManager.default.homeDirectoryForCurrentUser }
    #else
    public static var defaultHome: URL { URL(fileURLWithPath: NSHomeDirectory()) }
    #endif

    public init(home: URL = AIUsageScanner.defaultHome, stateURL: URL?) {
        self.home = home
        self.stateURL = stateURL
        if let u = stateURL, let s = Salvage.file(State.self, u) {
            state = s
            if (s.rules ?? 1) < AIUsageBook.rules { state.recount() }
        } else {
            state = State()
        }
    }

    public var book: AIUsageBook { state.book }

    public func save() {
        guard let u = stateURL, let d = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: u, options: .atomic)
    }

    /// Reads everything new. Returns true when something was counted.
    @discardableResult
    public func scan(now: Date = Date()) -> Bool {
        let before = state.book
        scanClaudeCode()
        scanCodex()
        scanOllama()
        scanGeminiCLI()
        scanLMStudio()
        state.lastScan = now
        let changed = state.book != before
        if changed { save() }
        return changed
    }

    // MARK: Claude Code

    func scanClaudeCode() {
        let root = home.appendingPathComponent(".claude/projects")
        var known: [String: String]?
        for f in files(under: root, ending: ".jsonl") {
            // A project's folder moved: Claude goes on in a copy of the log. What the first one said is counted already.
            if state.offsets[f.path] == nil {
                if known == nil { known = state.offsets.keys.filter { $0.contains("/.claude/projects/") }.reduce(into: [:]) { m, p in let n = (p as NSString).lastPathComponent; if state.offsets[p]! > m[n].map({ state.offsets[$0]! }) ?? 0 { m[n] = p } } }
                if let old = known?[f.lastPathComponent], let at = state.offsets[old], fileSize(f) >= at, AgentTranscript.goesOn(old, f.path, at: at) { state.offsets[f.path] = at; state.lastIDs[f.path] = state.lastIDs[old] }
            }
            let lines = newLines(f)
            if lines.isEmpty { continue }
            var last = state.lastIDs[f.path]
            // Each file is its own session (subagents get their own files, with their own clock).
            let session = f.deletingPathExtension().lastPathComponent
            state.book.add(AIUsageReaders.claudeCode(lines: lines, session: session, lastID: &last))
            state.lastIDs[f.path] = last
        }
    }

    // MARK: Codex

    func scanCodex() {
        let root = home.appendingPathComponent(".codex/sessions")
        for f in files(under: root, ending: ".jsonl") {
            let lines = newLines(f)
            if lines.isEmpty { continue }
            var model = state.models[f.path]
            state.book.add(AIUsageReaders.codex(lines: lines, session: f.deletingPathExtension().lastPathComponent, model: &model))
            state.models[f.path] = model
        }
        var skipped: Set<String> = []
        for f in files(under: root, ending: ".jsonl.zst") {
            let size = fileSize(f)
            if state.offsets[f.path] == size { continue }
            guard let text = Self.unzstd(f) else { skipped.insert(f.path); continue }
            state.offsets[f.path] = size
            var model: String?
            let lines = text.split(separator: "\n")
            let session = f.deletingPathExtension().deletingPathExtension().lastPathComponent
            state.book.add(AIUsageReaders.codex(lines: lines, session: session, model: &model))
        }
        state.skippedCompressed = skipped.count - scanCodexDB(only: skipped)
    }

    /// Counts the threads whose compressed logs couldn't be opened from Codex's own database. Returns how many it covered.
    func scanCodexDB(only paths: Set<String>) -> Int {
        #if os(macOS)
        guard !paths.isEmpty else { return 0 }
        let dir = home.appendingPathComponent(".codex")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        func newest(_ prefix: String) -> URL? {
            names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".sqlite") }
                .max { $0.compare($1, options: .numeric) == .orderedAscending }.map { dir.appendingPathComponent($0) }
        }
        guard let stateDB = newest("state_"), let historyDB = newest("thread_history_") else { return 0 }
        func rows(_ db: URL, _ sql: String) -> [[String: Any]] {
            guard let d = Self.run("/usr/bin/sqlite3", ["-readonly", "-json", db.path, sql]), !d.isEmpty,
                  let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
            return a
        }
        // Codex compresses a log after the thread ends (and may move it): match by the thread id at the end of its name.
        let wanted = Set(paths.map { String(URL(fileURLWithPath: $0).deletingPathExtension().deletingPathExtension().lastPathComponent.suffix(36)) })
        let threads = rows(stateDB, "select id, model, tokens_used, source from threads")
            .filter { wanted.contains($0["id"] as? String ?? "") }
            .compactMap { r -> CodexDB.Thread? in
                guard let id = r["id"] as? String else { return nil }
                return CodexDB.Thread(id: id, model: r["model"] as? String, tokens: AIUsageReaders.int(r["tokens_used"]),
                                      subagent: (r["source"] as? String ?? "").hasPrefix("{"))
            }
        guard !threads.isEmpty else { return 0 }
        let ids = Set(threads.map(\.id))
        let turns = rows(historyDB, "select thread_id, started_at, completed_at, duration_ms from thread_turns where started_at is not null")
            .compactMap { r -> CodexDB.Turn? in
                guard let t = r["thread_id"] as? String, ids.contains(t) else { return nil }
                let done = r["completed_at"].flatMap { $0 is NSNull ? nil : AIUsageReaders.int($0) }
                return CodexDB.Turn(thread: t, started: Date(timeIntervalSince1970: Double(AIUsageReaders.int(r["started_at"]))),
                                    completed: done.map { Date(timeIntervalSince1970: Double($0)) },
                                    seconds: Double(AIUsageReaders.int(r["duration_ms"])) / 1000)
            }
        var counted = state.offsets.filter { $0.key.hasPrefix("codexdb|") }
            .reduce(into: [String: UInt64]()) { $0[String($1.key.dropFirst(8))] = $1.value }
        state.book.add(CodexDB.events(threads: threads, turns: turns, counted: &counted))
        for (k, v) in counted { state.offsets["codexdb|" + k] = v }
        return threads.count
        #else
        return 0
        #endif
    }

    /// Decompresses a .zst file with the `zstd` tool, when one is installed (macOS has no zstd decoder built in).
    static func unzstd(_ f: URL) -> String? {
        #if os(macOS)
        let tool = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let tool else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["-dc", f.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
        #else
        return nil
        #endif
    }

    // MARK: Ollama

    func scanOllama() {
        let f = home.appendingPathComponent(".ollama/logs/server.log")
        guard FileManager.default.fileExists(atPath: f.path) else { return }
        let lines = newLines(f)
        if !lines.isEmpty { state.book.add(AIUsageReaders.ollama(lines: lines)) }
    }

    // MARK: Files rewritten whole (Gemini CLI, LM Studio): `offsets` holds how many messages were counted

    func scanGeminiCLI() {
        let root = home.appendingPathComponent(".gemini/tmp")
        for f in files(under: root, ending: ".json") where f.path.contains("/chats/") {
            rescanWhole(f) { data, skip in
                let r = AIUsageReaders.geminiCLI(data, session: f.deletingPathExtension().lastPathComponent, skip: skip)
                return (r.events, r.messages)
            }
        }
    }

    func scanLMStudio() {
        for root in [home.appendingPathComponent(".lmstudio/conversations"), home.appendingPathComponent(".cache/lm-studio/conversations")] {
            for f in files(under: root, ending: ".json") {
                let mod = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                rescanWhole(f) { data, skip in
                    let r = AIUsageReaders.lmStudio(data, session: f.deletingPathExtension().lastPathComponent, skip: skip, fallback: mod)
                    return (r.events, r.found)
                }
            }
        }
    }

    /// Reads a file again when its size changed, counting only the messages past the ones already counted.
    private func rescanWhole(_ f: URL, read: (Data, Int) -> ([AIEvent], Int)) {
        let size = fileSize(f)
        let key = f.path + "#size"
        guard state.offsets[key] != size, let data = try? Data(contentsOf: f) else { return }
        let skip = Int(state.offsets[f.path] ?? 0)
        let (events, count) = read(data, skip)
        if count < skip { state.offsets[f.path] = UInt64(count); state.offsets[key] = size; return }   // shrank: wait for new ones
        state.book.add(events.sorted { $0.at < $1.at })
        state.offsets[f.path] = UInt64(count)
        state.offsets[key] = size
    }

    // MARK: Chat exports

    public enum ImportError: Error, Equatable { case unreadable, unknownFormat, empty, needsJSON }

    /// Imports a chat export: ChatGPT, Claude.ai, Grok or Google Gemini (Takeout), as the .zip you download or the
    /// JSON inside it. The export holds the whole history, so that tool's earlier numbers are replaced.
    @discardableResult
    public func importExport(_ url: URL, now: Date = Date()) throws -> (source: AISource, conversations: Int, prompts: Int) {
        guard let data = Self.exportJSON(url) else {
            if Self.zipHas(url, "MyActivity.html") { throw ImportError.needsJSON }
            throw ImportError.unreadable
        }
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { throw ImportError.unknownFormat }
        let list = raw as? [[String: Any]] ?? []
        let source: AISource
        let events: [AIEvent]
        var conversations = list.count
        if list.contains(where: { $0["mapping"] != nil }) {
            source = .chatgpt; events = AIUsageReaders.chatGPTExport(data)
        } else if list.contains(where: { $0["chat_messages"] != nil }) {
            source = .claudeChat; events = AIUsageReaders.claudeExport(data)
        } else if let convs = (raw as? [String: Any])?["conversations"] as? [[String: Any]], convs.contains(where: { $0["responses"] != nil }) {
            source = .grok; events = AIUsageReaders.grokExport(data); conversations = convs.count
        } else if list.contains(where: { ($0["title"] as? String)?.hasPrefix("Prompted") == true }) {
            source = .gemini; events = AIUsageReaders.geminiTakeout(data)
            conversations = Set(events.map(\.session)).count
        } else {
            throw ImportError.unknownFormat
        }
        guard !events.isEmpty else { throw ImportError.empty }
        state.book.clear(source)
        state.book.add(events.sorted { $0.at < $1.at })
        state.imported[source.rawValue] = now
        save()
        let prompts = events.filter { if case .prompt = $0.kind { return true }; return false }.count
        return (source, conversations, prompts)
    }

    /// The export's JSON: the file itself, or from the zip ChatGPT's / Claude's conversations.json, Grok's backend
    /// JSON, or Takeout's Gemini Apps MyActivity.json.
    static func exportJSON(_ url: URL) -> Data? {
        if url.pathExtension.lowercased() != "zip" { return try? Data(contentsOf: url) }
        #if os(macOS)
        guard let names = run("/usr/bin/unzip", ["-Z1", url.path]).map({ String(decoding: $0, as: UTF8.self).split(separator: "\n").map(String.init) })
        else { return nil }
        let pick = names.first { $0 == "conversations.json" || $0.hasSuffix("/conversations.json") }
            ?? names.first { $0.lowercased().contains("grok") && $0.hasSuffix(".json") }
            ?? names.first { ($0.contains("Gemini Apps/") || $0.contains("Gemini/")) && $0.hasSuffix("MyActivity.json") }
        guard let pick, let data = run("/usr/bin/unzip", ["-p", url.path, pick]), !data.isEmpty else { return nil }
        return data
        #else
        return nil
        #endif
    }

    static func zipHas(_ url: URL, _ suffix: String) -> Bool {
        #if os(macOS)
        guard url.pathExtension.lowercased() == "zip", let d = run("/usr/bin/unzip", ["-Z1", url.path]) else { return false }
        return String(decoding: d, as: UTF8.self).split(separator: "\n").contains { $0.contains("Gemini") && $0.hasSuffix(suffix) }
        #else
        return false
        #endif
    }

    #if os(macOS)
    static func run(_ tool: String, _ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }
    #endif

    // MARK: Files

    func files(under root: URL, ending: String) -> [URL] {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for case let u as URL in e where u.lastPathComponent.hasSuffix(ending) {
            if ending == ".jsonl" && u.lastPathComponent.hasSuffix(".jsonl.zst") { continue }
            out.append(u)
        }
        return out.sorted { $0.path < $1.path }
    }

    func fileSize(_ f: URL) -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// Whole lines added since the last read (a half-written last line waits for the next scan).
    func newLines(_ f: URL) -> [Substring] {
        let size = fileSize(f)
        var from = state.offsets[f.path] ?? 0
        if size < from { from = 0 }          // rewritten: start over (events already counted are skipped by time)
        guard size > from, let h = try? FileHandle(forReadingFrom: f) else { return [] }
        defer { try? h.close() }
        try? h.seek(toOffset: from)
        guard let data = try? h.readToEnd(), let lastNL = data.lastIndex(of: 0x0A) else { return [] }
        let chunk = data[data.startIndex...lastNL]
        state.offsets[f.path] = from + UInt64(chunk.count)
        return String(decoding: chunk, as: UTF8.self).split(separator: "\n")
    }
}

extension AIUsageScanner.State {
    /// Forgets what was read from the logs on this computer so the next scan counts them again with the current
    /// rules. Imported chat exports (ChatGPT, Claude.ai) are kept: their files may be gone.
    mutating func recount() {
        for (k, tools) in book.days {
            let kept = tools.filter { $0.key.imported }
            book.days[k] = kept.isEmpty ? nil : kept
        }
        book.tails = [:]
        offsets = [:]; lastIDs = [:]; models = [:]; skippedCompressed = 0
        rules = AIUsageBook.rules
    }
}
