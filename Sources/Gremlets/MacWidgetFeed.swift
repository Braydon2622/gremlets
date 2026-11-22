import Foundation
import WidgetKit
import GremletsCore

/// Feeds the Mac desktop widget (macwidget/). The widget lives on this same Mac, so there is no pairing and no
/// network: the latest `WidgetSnapshot` is written into the App Group folder the widget reads, and WidgetKit is asked
/// to redraw when something visible changed. Claude changes (needs you / thinking / done) redraw within 20 seconds;
/// everything else at most every 5 minutes, so the system's redraw budget lasts the whole day.
final class MacWidgetFeed {
    static let claudeGap: Double = 20
    static let sceneGap: Double = 5 * 60
    /// The file is rewritten at least this often, so the widget can tell a running Gremlets from a quit one
    /// (it draws them asleep after `WidgetSnapshot.staleAfter`).
    static let heartbeat: Double = 5 * 60

    private var written: WidgetSnapshot?
    private var writtenAt: Double = 0
    private var reloadedAt: Double = 0
    private var pending = false, urgent = false

    private lazy var url: URL? = {
        let fm = FileManager.default
        let dir = fm.containerURL(forSecurityApplicationGroupIdentifier: MacWidget.group)
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/\(MacWidget.group)")
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) } catch { return nil }
        return dir.appendingPathComponent(MacWidget.file)
    }()

    private var lastShowAt: Double = 0

    /// A "show this session" click on the desktop widget, if there's a new one (the widget writes `MacWidget.showFile`
    /// into the shared folder; it can't reach other apps' windows itself).
    func takeShowRequest() -> String? {
        guard let dir = url?.deletingLastPathComponent(),
              let d = try? Data(contentsOf: dir.appendingPathComponent(MacWidget.showFile)),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let id = o["session"] as? String, let at = (o["at"] as? NSNumber)?.doubleValue, at > lastShowAt else { return nil }
        lastShowAt = at
        return Date().timeIntervalSince1970 - at < 30 ? id : nil
    }

    /// Called with a fresh snapshot whenever the app has one (about once a second, and on every Claude change).
    func offer(_ snap: WidgetSnapshot, claude: Bool = false) {
        let now = snap.at
        let claudeChanged = written.map { snap.sessions != $0.sessions || snap.doneToday != $0.doneToday } ?? true
        let changed = written.map { !snap.sameScene(as: $0) } ?? true
        if claudeChanged || (changed && now - writtenAt >= 10) || now - writtenAt >= Self.heartbeat {
            guard let url, let data = try? snap.encoded(), (try? data.write(to: url, options: .atomic)) != nil else { return }
            if changed { pending = true }
            if claudeChanged || claude { urgent = true }
            written = snap; writtenAt = now
        }
        guard pending else { return }
        if now - reloadedAt >= (urgent ? Self.claudeGap : Self.sceneGap) {
            reloadedAt = now; pending = false; urgent = false
            WidgetCenter.shared.reloadTimelines(ofKind: MacWidget.kind)
        }
    }
}
