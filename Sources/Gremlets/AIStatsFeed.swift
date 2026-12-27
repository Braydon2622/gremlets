import AppKit
import GremletsCore

/// "Strava for AI", Mac side: counts what every AI on this Mac did (AIUsageScanner, off the main thread), shows it on
/// Home, and sends the numbers (`AIStatsNote`, counts only, never prompt text) to the paired iPhone on the widget's
/// sealed channel. The first scan reads every old log (about half a minute); after that a scan only reads what's new.
final class AIStatsFeed {
    static var stateURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/ai-usage.json")
    }
    /// How often the logs are read.
    static let scanEvery: Double = 120
    /// Posting: with iCloud, after a change at most every 2 minutes and a heartbeat every 15. Through ntfy.sh (a
    /// daily quota shared with the widget and the remote) at most every 20 minutes, with a heartbeat every 30.
    static let cloudGap: Double = 120, cloudHeartbeat: Double = 15 * 60
    static let ntfyGap: Double = 20 * 60, ntfyHeartbeat: Double = 30 * 60

    var pairing: () -> WidgetPairing? = { nil }
    /// True when this Mac only joined an iPhone's room for its stats (another Mac is the paired one): post through
    /// ntfy.sh, never the paired Mac's iCloud record.
    var joinedOnly: () -> Bool = { false }
    var onChange: () -> Void = {}

    /// The numbers as of the last scan (main thread).
    private(set) var book = AIUsageBook()
    private(set) var skippedCompressed = 0
    private(set) var scanned = false
    private(set) var scanning = false

    private let queue = DispatchQueue(label: "gremlets.aiusage", qos: .utility)
    /// Only touched on `queue`.
    private var scanner: AIUsageScanner?
    private var timer: Timer?
    private var sentBook: AIUsageBook?
    private var sentAt: Double = 0

    func start() {
        scan()
        timer = Timer.scheduledTimer(withTimeInterval: Self.scanEvery, repeats: true) { [weak self] _ in self?.scan() }
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        queue.async { [weak self] in
            guard let self else { return }
            let s = self.scanner ?? AIUsageScanner(stateURL: Self.stateURL)
            self.scanner = s
            let changed = s.scan()
            let book = s.book, skipped = s.state.skippedCompressed
            DispatchQueue.main.async {
                self.scanning = false
                let first = !self.scanned
                self.scanned = true
                self.book = book
                self.skippedCompressed = skipped
                if changed || first { self.onChange() }
                self.offer()
            }
        }
    }

    /// Reads a ChatGPT, Claude.ai, Grok or Google Gemini export; `done` gets a line for the user.
    func importExport(_ url: URL, done: @escaping (_ ok: Bool, _ message: String) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let s = self.scanner ?? AIUsageScanner(stateURL: Self.stateURL)
            self.scanner = s
            let result: (Bool, String)
            do {
                let r = try s.importExport(url)
                result = (true, "\(r.conversations) \(r.source.name) conversations, \(r.prompts) prompts. They're in your AI stats now (earlier \(r.source.name) numbers were replaced).")
            } catch AIUsageScanner.ImportError.unknownFormat {
                result = (false, "That isn't a ChatGPT, Claude.ai, Grok or Google Gemini export. Pick the .zip you downloaded, or the JSON inside it.")
            } catch AIUsageScanner.ImportError.needsJSON {
                result = (false, "That Google Takeout is in HTML. Export again with My Activity set to JSON (Takeout → My Activity → Multiple formats → JSON), then import that zip.")
            } catch AIUsageScanner.ImportError.empty {
                result = (false, "The export has no messages in it.")
            } catch {
                result = (false, "Couldn't read that file. Pick the .zip you downloaded, or the JSON inside it.")
            }
            let book = s.book
            DispatchQueue.main.async {
                self.book = book
                self.onChange()
                self.offer(force: true)
                done(result.0, result.1)
            }
        }
    }

    // MARK: To the iPhone

    /// Posts when the numbers changed (or the heartbeat is due), within the relay's limits.
    func offer(force: Bool = false) {
        guard scanned, let p = pairing() else { return }
        let now = Date().timeIntervalSince1970
        let cloud = CloudRelay.shared.ready && !joinedOnly()
        let gap = now - sentAt
        let (minGap, heartbeat) = cloud ? (Self.cloudGap, Self.cloudHeartbeat) : (Self.ntfyGap, Self.ntfyHeartbeat)
        let changed = sentBook != book
        guard force || gap >= heartbeat || (changed && gap >= minGap) else { return }
        let note = AIStatsNote.make(book: book, computer: ComputerStats.snapshot(book: book))
        guard let sealed = try? p.seal(note) else { return }
        let book = self.book
        if cloud {
            sentAt = now; sentBook = book
            CloudRelay.shared.save(p.cloudName(.aiStats), data: Data(sealed.utf8)) { [weak self] ok in
                if !ok { self?.sentAt = now - heartbeat + 60 }   // try again in a minute
            }
            return
        }
        guard let url = URL(string: "\(WidgetPairing.relay)/\(p.topic)") else { return }
        // Kept in ntfy's cache for the phone to poll; never pushed anywhere.
        guard RelayBudget.post(Data(sealed.utf8), to: url, urgent: false) else { return }
        sentAt = now; sentBook = book
    }

    /// Forget what was sent (a new pairing): the next offer goes out at once.
    func resetSent() { sentAt = 0; sentBook = nil }

    // MARK: For Home and the menu

    var today: AIDay { book.day(AIUsageBook.dayKey(Date())) }
    var lifetime: AIDay { book.total() }
    var streak: Int { book.streak() }
}
