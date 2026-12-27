import Foundation

/// Runs Claude Code headless (`claude -p`) for the quick bar and Sidekick, on the user's own Claude plan.
///
/// Each run starts in an empty folder under Application Support with only project settings (there are none there),
/// so the user's hooks don't fire: no Gremlet walks to a Terminal, and the phone doesn't get "Claude answered". It has
/// no built-in tools (no shell, no file edits); Sidekick adds only its own MCP tools.
final class ClaudeRunner {
    struct Failure: Error, CustomStringConvertible { let description: String }

    /// Where `claude` lives (the native installer's ~/.local/bin first, then Homebrew and npm's usual places).
    static var binary: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let spots = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                     "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude"]
        return spots.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var workFolder: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gremlets/Claude", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private var process: Process?
    var isRunning: Bool { process?.isRunning ?? false }

    /// Stops the run (its completion gets a "stopped" failure).
    func stop() {
        guard let p = process, p.isRunning else { return }
        p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    }

    /// One question, one answer (the text of `result`).
    func ask(_ prompt: String, system: String, model: String = "sonnet", timeout: Double = 90,
              done: @escaping (Result<String, Failure>) -> Void) {
        let args = ["-p", "--output-format", "json", "--model", model, "--tools", "", "--strict-mcp-config",
                    "--setting-sources", "project", "--no-session-persistence", "--system-prompt", system]
        var out = Data()
        run(args, stdin: prompt, env: [:], timeout: timeout, line: { out.append($0); out.append(10) }) { status, err in
            if let err { done(.failure(err)); return }
            guard let o = try? JSONSerialization.jsonObject(with: out) as? [String: Any] else {
                done(.failure(Failure(description: status == 0 ? "Claude's answer didn't come through." : Self.hint(String(data: out, encoding: .utf8) ?? ""))))
                return
            }
            if (o["is_error"] as? Bool) == true {
                done(.failure(Failure(description: Self.hint((o["result"] as? String) ?? "Claude couldn't answer."))))
                return
            }
            done(.success((o["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    /// A longer run whose events arrive as stream-json lines (Sidekick). `event` gets each decoded line.
    func stream(_ args: [String], stdin: String, env: [String: String], timeout: Double, cwd: URL? = nil,
                event: @escaping ([String: Any]) -> Void, done: @escaping (Int32, Failure?) -> Void) {
        run(args + ["--output-format", "stream-json", "--verbose"], stdin: stdin, env: env, timeout: timeout, cwd: cwd, line: { data in
            if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { DispatchQueue.main.async { event(o) } }
        }, done: done)
    }

    private func run(_ args: [String], stdin: String, env: [String: String], timeout: Double, cwd: URL? = nil,
                     line: @escaping (Data) -> Void, done: @escaping (Int32, Failure?) -> Void) {
        guard let bin = Self.binary else {
            done(-1, Failure(description: "Claude Code isn't installed. Get it at claude.com/claude-code, then sign in once in Terminal."))
            return
        }
        stop()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        p.currentDirectoryURL = cwd ?? Self.workFolder
        var e = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        e["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        e["GREMLETS_QUIET"] = "1"
        for (k, v) in env { e[k] = v }
        p.environment = e
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = errors
        var buffer = Data()
        let lock = NSLock()
        output.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { return }
            lock.lock(); buffer.append(chunk)
            var lines: [Data] = []
            while let nl = buffer.firstIndex(of: 10) {
                lines.append(buffer.subdata(in: buffer.startIndex..<nl))
                buffer.removeSubrange(buffer.startIndex...nl)
            }
            lock.unlock()
            for l in lines where !l.isEmpty { line(l) }
        }
        var timedOut = false
        p.terminationHandler = { proc in
            output.fileHandleForReading.readabilityHandler = nil
            let rest = output.fileHandleForReading.readDataToEndOfFile()
            lock.lock(); buffer.append(rest); let tail = buffer; buffer.removeAll(); lock.unlock()
            for l in tail.split(separator: 10) where !l.isEmpty { line(Data(l)) }
            let err = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let status = proc.terminationStatus
            DispatchQueue.main.async {
                if timedOut { done(status, Failure(description: "Claude took too long, so I stopped it.")); return }
                if proc.terminationReason == .uncaughtSignal { done(status, Failure(description: "Stopped.")); return }
                if status != 0, !err.isEmpty, tail.isEmpty { done(status, Failure(description: Self.hint(err))); return }
                done(status, nil)
            }
        }
        do { try p.run() } catch {
            done(-1, Failure(description: "Couldn't start Claude Code: \(error.localizedDescription)"))
            return
        }
        process = p
        input.fileHandleForWriting.write(stdin.data(using: .utf8) ?? Data())
        try? input.fileHandleForWriting.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak p] in
            guard let p, p.isRunning else { return }
            timedOut = true
            p.terminate()
        }
    }

    /// Turns Claude Code's errors into something to do about them.
    static func hint(_ raw: String) -> String {
        let s = raw.lowercased()
        if s.contains("login") || s.contains("log in") || s.contains("authenticat") || s.contains("api key") {
            return "Claude Code isn't signed in. Open Terminal, run claude, and sign in once."
        }
        if s.contains("rate limit") || s.contains("usage limit") || s.contains("limit reached") {
            return "You've hit your Claude usage limit for now. It resets soon."
        }
        if s.contains("network") || s.contains("enotfound") || s.contains("offline") {
            return "Couldn't reach Claude. Check the internet connection."
        }
        let line = raw.split(separator: "\n").first.map(String.init) ?? raw
        return line.isEmpty ? "Claude couldn't answer." : String(line.prefix(200))
    }
}
