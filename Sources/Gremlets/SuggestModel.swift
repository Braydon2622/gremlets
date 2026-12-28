import Foundation
import GremletsCore

/// Finds a suggested answer for a question that waits for you, one at a time, with the smallest model and no tools at
/// all. It runs on your Claude plan, once per question, and only while the hub is in front of you.
final class SuggestModel: ObservableObject {
    @Published private(set) var found: [String: Suggestion] = [:]
    /// On unless you turn it off; answering by itself is off unless you turn it on.
    @Published var on = UserDefaults.standard.object(forKey: "hub.suggest") as? Bool ?? true { didSet { UserDefaults.standard.set(on, forKey: "hub.suggest") } }
    @Published var answers = UserDefaults.standard.bool(forKey: "hub.answers") { didSet { UserDefaults.standard.set(answers, forKey: "hub.answers") } }
    /// Found one, and you've said it may answer: (question's key, what).
    var may: (String, Suggestion) -> Void = { _, _ in }
    private var tried = Set<String>(), busy = false, today = "", count = 0
    static let mostADay = 40
    let folder: URL
    init(folder: URL) { self.folder = folder }

    static func key(_ chat: String, _ question: String) -> String { chat + "|" + Suggest.core(question) }
    func forget(_ key: String) { found[key] = nil }

    func look(_ key: String, question: String, about: String, words: @escaping () -> [String], on queue: DispatchQueue) {
        let day = ISO8601DateFormatter().string(from: Date()).prefix(10); if day != today { today = String(day); count = 0 }
        guard on, !busy, !tried.contains(key), count < Self.mostADay else { return }
        busy = true; tried.insert(key)
        queue.async { [folder] in
            let w = Suggest.words(words())
            guard !w.isEmpty else { DispatchQueue.main.async { self.busy = false }; return }
            DispatchQueue.main.async { self.count += 1 }
            DispatchQueue.global(qos: .utility).async {
                let r = Self.run(Suggest.ask(question, about: about, words: w), in: folder), s = r.flatMap { Suggest.parse($0, question: question, words: w) }
                DispatchQueue.main.async { self.busy = false; if let s { self.found[key] = s; if self.answers { self.may(key, s) } } }
            }
        }
    }

    private static func run(_ text: String, in folder: URL) -> String? {
        let p = Process(), input = Pipe(), output = Pipe()
        var command = #"path+=("$HOME/.local/bin" /opt/homebrew/bin /usr/local/bin); unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN; exec claude "$@""#
#if DEBUG
        if let fake = ProcessInfo.processInfo.environment["GREMLETS_FAKE_CLAUDE"] { command = "exec /usr/bin/python3 \(PinShelf.quote(fake)) \"$@\"" }
#endif
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", command, "claude", "-p", "--model", "haiku", "--tools", "", "--strict-mcp-config", "--disable-slash-commands", "--setting-sources", "", "--no-session-persistence", "--output-format", "text", "--system-prompt", Suggest.brief]
        p.currentDirectoryURL = folder
        p.environment = LiveAgent.environment().merging(["GREMLETS_QUIET": "1"]) { _, b in b }
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) { if p.isRunning { p.terminate() } }
        try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8)); try? input.fileHandleForWriting.close()
        let d = (try? output.fileHandleForReading.readToEnd()) ?? Data(); p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}
