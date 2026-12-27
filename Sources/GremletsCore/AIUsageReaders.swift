import Foundation

/// Turns each AI tool's own logs into `AIEvent`s. Pure functions over lines / JSON, so they're testable and run anywhere.
public enum AIUsageReaders {

    static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static let iso = ISO8601DateFormatter()
    static func date(_ s: Any?) -> Date? {
        if let s = s as? String { return isoFrac.date(from: s) ?? iso.date(from: s) }
        if let n = s as? Double { return Date(timeIntervalSince1970: n) }
        if let n = s as? Int { return Date(timeIntervalSince1970: Double(n)) }
        return nil
    }
    public static func words(_ s: String) -> Int {
        s.split { $0.isWhitespace || $0.isNewline }.count
    }
    static func int(_ any: Any?) -> Int { (any as? Int) ?? (any as? Double).map { Int($0) } ?? 0 }

    // MARK: Claude Code (~/.claude/projects/<project>/<session>.jsonl, subagents in <session>/subagents/)

    /// Claude Code writes one JSON object per line. Assistant messages are split over several lines (one per content
    /// block) that repeat the same message id and usage: tokens are counted once per id (`lastID` carries the last
    /// id across reads of the same file).
    public static func claudeCode(lines: [Substring], session: String, lastID: inout String?) -> [AIEvent] {
        var out: [AIEvent] = []
        for line in lines {
            guard line.contains("\"type\":\"user\"") || line.contains("\"type\":\"assistant\""),
                  let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["type"] as? String, let at = date(obj["timestamp"]),
                  let msg = obj["message"] as? [String: Any] else { continue }
            if type == "user" {
                if obj["isMeta"] as? Bool == true || obj["isSidechain"] as? Bool == true { continue }
                if let origin = obj["turnOrigin"] as? String, origin != "human" { continue }
                var text = ""
                if let s = msg["content"] as? String { text = s }
                else if let parts = msg["content"] as? [[String: Any]] {
                    if parts.contains(where: { $0["type"] as? String == "tool_result" }) {
                        // A tool finished: Claude is still mid-turn. A step for working time, nothing else.
                        out.append(AIEvent(source: .claudeCode, at: at, session: session,
                                           kind: .reply(input: 0, output: 0, cached: 0, words: 0, model: nil)))
                        continue
                    }
                    text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
                }
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty || t.hasPrefix("<") || t.hasPrefix("Caveat:") { continue }
                out.append(AIEvent(source: .claudeCode, at: at, session: session, kind: .prompt(words: words(t))))
            } else {
                let model = msg["model"] as? String
                if model == "<synthetic>" { continue }
                let id = msg["id"] as? String
                var i = 0, o = 0, c = 0
                if id == nil || id != lastID, let u = msg["usage"] as? [String: Any] {
                    i = int(u["input_tokens"]) + int(u["cache_creation_input_tokens"])
                    o = int(u["output_tokens"])
                    c = int(u["cache_read_input_tokens"])
                }
                lastID = id
                let parts = msg["content"] as? [[String: Any]] ?? []
                let text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
                out.append(AIEvent(source: .claudeCode, at: at, session: session,
                                   kind: .reply(input: i, output: o, cached: c, words: words(text), model: model)))
            }
        }
        return out
    }

    /// Tokens one Claude Code chat has used (input + output, cached reads left out, as Stats counts them): its
    /// transcript plus its subagents' (`<session>/subagents/*.jsonl` beside it).
    public static func claudeCodeTokens(transcript path: String) -> Int {
        var t = ChatTokens(); return t.count(transcript: path)
    }

    // MARK: Codex (~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl, newer ones zstd-compressed .jsonl.zst)

    /// `model` carries the model across reads (it's announced once per turn in turn_context).
    public static func codex(lines: [Substring], session: String, model: inout String?) -> [AIEvent] {
        var out: [AIEvent] = []
        for line in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let at = date(obj["timestamp"]), let p = obj["payload"] as? [String: Any] else { continue }
            let type = obj["type"] as? String, pt = p["type"] as? String
            if type == "turn_context", let m = p["model"] as? String { model = m; continue }
            guard type == "event_msg" else { continue }
            switch pt {
            case "user_message":
                let t = (p["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(AIEvent(source: .codex, at: at, session: session, kind: .prompt(words: words(t)))) }
            case "agent_message":
                let t = p["message"] as? String ?? ""
                out.append(AIEvent(source: .codex, at: at, session: session,
                                   kind: .reply(input: 0, output: 0, cached: 0, words: words(t), model: model)))
            case "token_count":
                guard let info = p["info"] as? [String: Any], let u = info["last_token_usage"] as? [String: Any] else { continue }
                let cached = int(u["cached_input_tokens"])
                let input = max(0, int(u["input_tokens"]) - cached)
                let output = int(u["output_tokens"]) + int(u["reasoning_output_tokens"])
                out.append(AIEvent(source: .codex, at: at, session: session,
                                   kind: .reply(input: input, output: output, cached: cached, words: 0, model: model)))
            case "exec_command_end", "patch_apply_end", "mcp_tool_call_end":
                // A tool finished mid-turn: a step for working time only.
                out.append(AIEvent(source: .codex, at: at, session: session,
                                   kind: .reply(input: 0, output: 0, cached: 0, words: 0, model: model)))
            default: break
            }
        }
        return out
    }

    // MARK: Chat exports (whole history each time: clear the source before adding)

    /// ChatGPT: Settings → Data controls → Export; `conversations.json` in the zip. No token counts in it, so tokens
    /// are estimated at four characters each (what you typed and what came back; not the hidden context).
    public static func chatGPTExport(_ data: Data) -> [AIEvent] {
        guard let convs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var out: [AIEvent] = []
        for (n, conv) in convs.enumerated() {
            let session = conv["id"] as? String ?? conv["conversation_id"] as? String ?? "chat\(n)"
            guard let mapping = conv["mapping"] as? [String: Any] else { continue }
            var msgs: [AIEvent] = []
            for case let node as [String: Any] in mapping.values {
                guard let m = node["message"] as? [String: Any], let at = date(m["create_time"]),
                      let role = (m["author"] as? [String: Any])?["role"] as? String,
                      let content = m["content"] as? [String: Any] else { continue }
                let text = ((content["parts"] as? [Any]) ?? []).compactMap { $0 as? String }.joined(separator: " ")
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { continue }
                let model = (m["metadata"] as? [String: Any])?["model_slug"] as? String
                if role == "user" {
                    msgs.append(AIEvent(source: .chatgpt, at: at, session: session, kind: .prompt(words: words(t))))
                } else if role == "assistant" {
                    msgs.append(AIEvent(source: .chatgpt, at: at, session: session,
                                        kind: .reply(input: 0, output: t.count / 4, cached: 0, words: words(t), model: model)))
                }
            }
            out += estimateInput(msgs.sorted { $0.at < $1.at })
        }
        return out
    }

    /// Claude.ai: Settings → Privacy → Export data; `conversations.json` in the zip.
    public static func claudeExport(_ data: Data) -> [AIEvent] {
        guard let convs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var out: [AIEvent] = []
        for (n, conv) in convs.enumerated() {
            let session = conv["uuid"] as? String ?? "chat\(n)"
            var msgs: [AIEvent] = []
            for m in conv["chat_messages"] as? [[String: Any]] ?? [] {
                guard let at = date(m["created_at"]), let sender = m["sender"] as? String else { continue }
                var text = m["text"] as? String ?? ""
                if text.isEmpty, let parts = m["content"] as? [[String: Any]] {
                    text = parts.compactMap { $0["text"] as? String }.joined(separator: " ")
                }
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { continue }
                if sender == "human" {
                    msgs.append(AIEvent(source: .claudeChat, at: at, session: session, kind: .prompt(words: words(t))))
                } else {
                    msgs.append(AIEvent(source: .claudeChat, at: at, session: session,
                                        kind: .reply(input: 0, output: t.count / 4, cached: 0, words: words(t), model: nil)))
                }
            }
            out += estimateInput(msgs.sorted { $0.at < $1.at })
        }
        return out
    }

    /// Grok: accounts.x.ai → Download your data; the backend JSON in the zip (`…grok-backend.json`):
    /// `{"conversations":[{"conversation":{"id":…},"responses":[{"response":{"message","sender","create_time","model"}}]}]}`.
    /// No token counts, so they're estimated like ChatGPT's.
    public static func grokExport(_ data: Data) -> [AIEvent] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let convs = root["conversations"] as? [[String: Any]] else { return [] }
        var out: [AIEvent] = []
        for (n, conv) in convs.enumerated() {
            let meta = conv["conversation"] as? [String: Any] ?? conv
            let session = meta["id"] as? String ?? meta["conversation_id"] as? String ?? "grok\(n)"
            var msgs: [AIEvent] = []
            for r in conv["responses"] as? [[String: Any]] ?? [] {
                let m = r["response"] as? [String: Any] ?? r
                guard let at = looseDate(m["create_time"] ?? m["created_at"]),
                      let text = (m["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
                let sender = (m["sender"] as? String ?? "").lowercased()
                if sender == "human" || sender == "user" {
                    msgs.append(AIEvent(source: .grok, at: at, session: session, kind: .prompt(words: words(text))))
                } else {
                    msgs.append(AIEvent(source: .grok, at: at, session: session,
                                        kind: .reply(input: 0, output: text.count / 4, cached: 0, words: words(text), model: m["model"] as? String)))
                }
            }
            out += estimateInput(msgs.sorted { $0.at < $1.at })
        }
        return out
    }

    /// Google Gemini: Google Takeout → My Activity → Gemini Apps, in JSON (`MyActivity.json`). Each entry is one
    /// prompt ("Prompted …") with the answer as HTML. Takeout has no conversation ids, so each day counts as one chat.
    public static func geminiTakeout(_ data: Data, calendar: Calendar = .current) -> [AIEvent] {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var days: [String: [AIEvent]] = [:]
        for it in items {
            let header = (it["header"] as? String ?? "") + ((it["products"] as? [String])?.joined(separator: " ") ?? "")
            guard header.contains("Gemini") || header.contains("Bard"), let title = it["title"] as? String,
                  title.hasPrefix("Prompted"), let at = looseDate(it["time"]) else { continue }
            let prompt = String(title.dropFirst("Prompted".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            let html = ((it["safeHtmlItem"] as? [[String: Any]]) ?? []).compactMap { $0["html"] as? String }.joined(separator: " ")
            let answer = stripTags(html)
            let session = "gemini-" + AIUsageBook.dayKey(at, calendar: calendar)
            days[session, default: []].append(AIEvent(source: .gemini, at: at, session: session, kind: .prompt(words: words(prompt))))
            if !answer.isEmpty {
                days[session, default: []].append(AIEvent(source: .gemini, at: at.addingTimeInterval(1), session: session,
                                                          kind: .reply(input: 0, output: answer.count / 4, cached: 0, words: words(answer), model: nil)))
            }
        }
        return days.values.flatMap { estimateInput($0.sorted { $0.at < $1.at }) }
    }

    static func stripTags(_ html: String) -> String {
        var t = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.split { $0.isWhitespace }.joined(separator: " ")
    }

    /// Dates the way exports write them: ISO text, seconds or milliseconds, or MongoDB's {"$date": …}.
    static func looseDate(_ any: Any?) -> Date? {
        if let d = any as? [String: Any] { return looseDate(d["$date"] ?? d["$numberLong"]) }
        if let s = any as? String {
            if let d = date(s) { return d }
            if let n = Double(s) { return looseDate(n) }
            return nil
        }
        if let n = (any as? Double) ?? (any as? Int).map(Double.init) {
            return Date(timeIntervalSince1970: n > 100_000_000_000 ? n / 1000 : n)
        }
        return nil
    }

    // MARK: Gemini CLI (~/.gemini/tmp/<project>/chats/session-*.json, rewritten whole as the chat goes on)

    /// `{"sessionId","messages":[{"type":"user"|"gemini","timestamp","content","model","tokens":{"input","output",
    /// "cached","thoughts","tool","total"}}]}`. Returns the events for messages after the first `skip`, and how many
    /// messages the file has. Gemini counts cached tokens inside input, so they're taken out of it here.
    public static func geminiCLI(_ data: Data, session fallback: String, skip: Int) -> (events: [AIEvent], messages: Int) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msgs = root["messages"] as? [[String: Any]] else { return ([], skip) }
        let session = root["sessionId"] as? String ?? fallback
        var out: [AIEvent] = []
        for m in msgs.dropFirst(skip) {
            guard let at = looseDate(m["timestamp"]) else { continue }
            var text = m["content"] as? String ?? ""
            if text.isEmpty, let parts = m["content"] as? [[String: Any]] { text = parts.compactMap { $0["text"] as? String }.joined(separator: " ") }
            switch (m["type"] as? String ?? "").lowercased() {
            case "user":
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty || t.hasPrefix("/") { continue }
                out.append(AIEvent(source: .geminiCLI, at: at, session: session, kind: .prompt(words: words(t))))
            case "gemini", "model", "assistant":
                let tk = m["tokens"] as? [String: Any] ?? [:]
                let cached = int(tk["cached"])
                let input = max(0, int(tk["input"]) - cached) + int(tk["tool"])
                let output = int(tk["output"]) + int(tk["thoughts"])
                out.append(AIEvent(source: .geminiCLI, at: at, session: session,
                                   kind: .reply(input: input, output: output, cached: cached, words: words(text), model: m["model"] as? String)))
            default: continue
            }
        }
        return (out, msgs.count)
    }

    // MARK: LM Studio (~/.lmstudio/conversations/*.conversation.json, rewritten whole)

    /// LM Studio keeps each chat as JSON. Its replies carry generation stats somewhere inside (the shape has moved
    /// between versions), so this looks for any object with prompt / predicted token counts and counts each one
    /// once. Times come from the stats when they have one, else the conversation's, else `fallback`.
    public static func lmStudio(_ data: Data, session: String, skip: Int, fallback: Date) -> (events: [AIEvent], found: Int) {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return ([], skip) }
        let base = looseDate((root as? [String: Any])?["createdAt"]) ?? fallback
        var stats: [[String: Any]] = []
        func walk(_ x: Any) {
            if let d = x as? [String: Any] {
                if d["predictedTokensCount"] != nil || d["completion_tokens"] != nil || d["promptTokensCount"] != nil { stats.append(d) }
                for v in d.values { walk(v) }
            } else if let a = x as? [Any] { for v in a { walk(v) } }
        }
        walk(root)
        var out: [AIEvent] = []
        for (i, st) in stats.enumerated() where i >= skip {
            let at = looseDate(st["createdAt"] ?? st["timestamp"]) ?? (i == 0 ? base : fallback)
            let input = int(st["promptTokensCount"] ?? st["prompt_tokens"])
            let output = int(st["predictedTokensCount"] ?? st["completion_tokens"])
            out.append(AIEvent(source: .ollama, at: at, session: "lmstudio-" + session, kind: .prompt(words: 0)))
            out.append(AIEvent(source: .ollama, at: at, session: "lmstudio-" + session,
                               kind: .reply(input: input, output: output, cached: 0, words: 0, model: st["modelIdentifier"] as? String)))
        }
        return (out, stats.count)
    }

    /// Exports have no token counts: each reply's input is estimated as the conversation so far (that's what the
    /// model reads every turn), at about 1.3 tokens a word.
    static func estimateInput(_ evs: [AIEvent]) -> [AIEvent] {
        var soFar = 0
        return evs.map { e in
            var e = e
            switch e.kind {
            case .prompt(let w): soFar += Int(Double(w) * 1.3)
            case .reply(_, let o, let c, let w, let m):
                e.kind = .reply(input: soFar, output: o, cached: c, words: w, model: m)
                soFar += o
            case .compute: break
            }
            return e
        }
    }

    // MARK: Local models (Ollama's server log: ~/.ollama/logs/server.log)

    /// Ollama logs every request as a GIN line:
    /// `[GIN] 2026/12/15 - 10:22:33 | 200 |  2.345678s |  127.0.0.1 | POST  "/api/chat"`.
    /// Each chat or generate request counts as one prompt plus its time as compute.
    public static func ollama(lines: [Substring], calendar: Calendar = .current) -> [AIEvent] {
        var out: [AIEvent] = []
        for line in lines where line.hasPrefix("[GIN]") {
            let f = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count >= 5, f[1] == "200" else { continue }
            let route = f[4]
            guard ["/api/chat", "/api/generate", "/v1/chat/completions", "/v1/completions"].contains(where: route.contains) else { continue }
            let stamp = f[0].replacingOccurrences(of: "[GIN]", with: "").trimmingCharacters(in: .whitespaces)
            let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.calendar = calendar
            df.timeZone = calendar.timeZone; df.dateFormat = "yyyy/MM/dd - HH:mm:ss"
            guard let at = df.date(from: stamp) else { continue }
            let secs = goDuration(f[2])
            out.append(AIEvent(source: .ollama, at: at, session: "ollama", kind: .prompt(words: 0)))
            out.append(AIEvent(source: .ollama, at: at, session: "ollama", kind: .compute(seconds: secs)))
        }
        return out
    }

    /// Go's duration text: "2.345678s", "812.5ms", "40µs", "1m2.5s", "1h0m3s".
    public static func goDuration(_ s: String) -> Double {
        var total = 0.0, num = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch.isNumber || ch == "." { num.append(ch); i = s.index(after: i); continue }
            var unit = String(ch); i = s.index(after: i)
            if i < s.endIndex, s[i] == "s", "mµun".contains(ch) { unit.append("s"); i = s.index(after: i) }
            let v = Double(num) ?? 0; num = ""
            switch unit {
            case "h": total += v * 3600
            case "m": total += v * 60
            case "s": total += v
            case "ms": total += v / 1000
            case "µs", "us": total += v / 1_000_000
            case "ns": total += v / 1_000_000_000
            default: break
            }
        }
        return total
    }
}

/// Counts a Claude Code chat's tokens and remembers how far it read each file, so the next count after Claude stops
/// reads only the new lines (a long chat's transcript runs to 100+ MB).
public struct ChatTokens: Sendable {
    private struct Spot: Sendable { var offset: UInt64 = 0; var tokens = 0; var lastID: String? }
    private var files: [String: Spot] = [:]

    public init() {}

    public mutating func count(transcript path: String) -> Int {
        var paths = [path]
        let sub = URL(fileURLWithPath: String(path.dropLast(".jsonl".count))).appendingPathComponent("subagents")
        if path.hasSuffix(".jsonl"), let more = try? FileManager.default.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil) {
            paths += more.filter { $0.pathExtension == "jsonl" }.map(\.path)
        }
        return paths.reduce(0) { $0 + read($1) }
    }

    private mutating func read(_ path: String) -> Int {
        var spot = files[path] ?? Spot()
        guard let h = FileHandle(forReadingAtPath: path) else { return spot.tokens }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < spot.offset { spot = Spot() }   // rewritten: start over
        try? h.seek(toOffset: spot.offset)
        guard let data = try? h.readToEnd(), let nl = data.lastIndex(of: 10) else { files[path] = spot; return spot.tokens }
        let whole = data[data.startIndex...nl]   // complete lines only; a half-written last line waits
        if let text = String(data: whole, encoding: .utf8) {
            for e in AIUsageReaders.claudeCode(lines: text.split(separator: "\n"), session: "", lastID: &spot.lastID) {
                if case .reply(let i, let o, _, _, _) = e.kind { spot.tokens += i + o }
            }
        }
        spot.offset += UInt64(whole.count)
        files[path] = spot
        return spot.tokens
    }
}

// MARK: Codex's own database (~/.codex/state_*.sqlite + thread_history_*.sqlite)

/// Newer Codex compresses its logs with zstd, which macOS can't open. Its database still keeps each thread's token
/// total and each turn's start and length, so those count instead: one prompt per turn you started, the turn's
/// length as working time, and the thread's tokens spread over its turns by how long each ran.
public enum CodexDB {
    public struct Thread: Equatable, Sendable {
        public var id: String, model: String?, tokens: Int, subagent: Bool
        public init(id: String, model: String?, tokens: Int, subagent: Bool) {
            self.id = id; self.model = model; self.tokens = tokens; self.subagent = subagent
        }
    }
    public struct Turn: Equatable, Sendable {
        public var thread: String, started: Date, completed: Date?, seconds: Double
        public init(thread: String, started: Date, completed: Date?, seconds: Double) {
            self.thread = thread; self.started = started; self.completed = completed; self.seconds = seconds
        }
    }

    /// `counted` remembers, per thread, how many turns and tokens were counted already ("id#turns", "id#tokens").
    public static func events(threads: [Thread], turns: [Turn], counted: inout [String: UInt64]) -> [AIEvent] {
        var out: [AIEvent] = []
        let byThread = Dictionary(grouping: turns, by: \.thread)
        for t in threads {
            let all = (byThread[t.id] ?? []).sorted { $0.started < $1.started }
            // Only finished turns, up to the first one still running.
            let done = Array(all.prefix { $0.completed != nil })
            let had = Int(counted[t.id + "#turns"] ?? 0)
            guard done.count > had else { continue }
            let fresh = done[had...]
            let tokens = max(0, t.tokens - Int(counted[t.id + "#tokens"] ?? 0))
            let weight = fresh.reduce(0) { $0 + max(1, $1.seconds) }
            var given = 0
            for (n, turn) in fresh.enumerated() {
                let share = n == fresh.count - 1 ? tokens - given : Int(Double(tokens) * max(1, turn.seconds) / weight)
                given += share
                if !t.subagent { out.append(AIEvent(source: .codex, at: turn.started, session: t.id, kind: .prompt(words: 0))) }
                if turn.seconds > 0 { out.append(AIEvent(source: .codex, at: turn.started, session: t.id, kind: .compute(seconds: turn.seconds))) }
                out.append(AIEvent(source: .codex, at: max(turn.completed!, turn.started), session: t.id,
                                   kind: .reply(input: share, output: 0, cached: 0, words: 1, model: t.model)))
            }
            counted[t.id + "#turns"] = UInt64(done.count)
            counted[t.id + "#tokens"] = UInt64(max(t.tokens, Int(counted[t.id + "#tokens"] ?? 0)))
        }
        return out
    }
}
