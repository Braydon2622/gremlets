import Foundation
import WatchConnectivity
import GremletsCore

/// Hands the pairing (room and secret) to the Apple Watch app, so it can read the desks and answer on its own.
/// The secret stays between this phone and your watch (WatchConnectivity is end-to-end between them).
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends the current pairing (call after pairing or unpairing).
    func sync() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled else { return }
        let ctx: [String: Any] = WidgetStore.pairing.map { ["room": $0.room, "secret": $0.secret] } ?? [:]
        try? WCSession.default.updateApplicationContext(ctx)
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { sync() }
    func sessionWatchStateDidChange(_ session: WCSession) { sync() }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}
