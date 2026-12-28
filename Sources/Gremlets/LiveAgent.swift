import Foundation
import GremletsCore

/// One running Claude that the window talks to directly: a line of JSON each way (GremletsCore/Team.swift knows what
/// they mean). It uses the Claude Code you already have and the sign-in it already has.
final class LiveAgent {
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let writing = DispatchQueue(label: "gremlets.live.write")
    private var rest = Data(), trouble = Data()
    /// On the main thread.
    var on: ([LiveEvent]) -> Void = { _ in }
    var ended: (String) -> Void = { _ in }
    var lastUsed = Date().timeIntervalSince1970
    /// When anything last came from it, or was sent to it.
    private(set) var heard = Date().timeIntervalSince1970
    var pid: Int32 { process.processIdentifier }

    /// Your Mac's settings, minus anything that would make Claude bill an API key or think it's inside another Claude.
    static func environment(_ e: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var e = e.filter { !$0.key.hasPrefix("ANTHROPIC_") && !$0.key.hasPrefix("CLAUDE") }
        e["GREMLETS_INSIDE"] = "1"
        return e
    }

    /// `quiet`: the desktop and the phone don't hear about it (a room's every turn would set off a small party).
    func start(folder: String, arguments: [String], quiet: Bool = false) -> Bool {
        var command = #"path+=("$HOME/.local/bin" /opt/homebrew/bin /usr/local/bin); unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN; exec claude "$@""#
#if DEBUG
        if let fake = ProcessInfo.processInfo.environment["GREMLETS_FAKE_CLAUDE"] { command = "exec /usr/bin/python3 \(PinShelf.quote(fake)) \"$@\"" }
#endif
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command, "claude"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.environment = Self.environment().merging(quiet ? ["GREMLETS_QUIET": "1"] : [:]) { _, b in b }
        process.standardInput = input; process.standardOutput = output; process.standardError = errors
        // Writing to one that has just quit is an error, not a crash.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            self?.took(d)
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { guard let self else { return }; self.trouble = (self.trouble + d).suffix(4000) }
        }
        process.terminationHandler = { [weak self] _ in
            // The last lines may still be on their way.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { guard let self else { return }; self.ended(String(decoding: self.trouble, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        return (try? process.run()) != nil
    }

    /// On the reading thread only.
    private func took(_ d: Data) {
        rest.append(d)
        DispatchQueue.main.async { [weak self] in self?.heard = Date().timeIntervalSince1970 }
        var events: [LiveEvent] = []
        while let nl = rest.firstIndex(of: 10) {
            events += LiveLine.parse(rest[rest.startIndex..<nl])
            rest = Data(rest[rest.index(after: nl)...])
        }
        if !events.isEmpty { DispatchQueue.main.async { [weak self] in self?.lastUsed = Date().timeIntervalSince1970; self?.on(events) } }
    }

    func send(_ d: Data) {
        heard = Date().timeIntervalSince1970
        lastUsed = Date().timeIntervalSince1970
        writing.async { [input] in try? input.fileHandleForWriting.write(contentsOf: d) }
    }
    /// Nothing more to say: it finishes and quits.
    func close() { writing.async { [input] in try? input.fileHandleForWriting.close() } }
    func quit() { if process.isRunning { process.terminate() } }
}
