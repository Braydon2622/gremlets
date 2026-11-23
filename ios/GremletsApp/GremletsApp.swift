import SwiftUI
import WidgetKit
import UserNotifications
import ActivityKit
import GremletsCore

/// The iPhone app: pairs with the Mac (scan the QR code from the Gremlets menu → Add iPhone Widget, or paste the
/// code), turns on alerts, and previews the widget. The Mac does the rest with pushes: alerts when Claude needs you,
/// the Live Activity while Claude works, and widget redraws.
@main
struct GremletsApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = PhoneModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onOpenURL { model.open($0) }
        }
    }
}

/// Push plumbing. iOS also launches the app in the background (no window) when the Mac starts a Live Activity, so
/// the token watchers start here rather than in a view.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(DeskAlerts.categories)
        if WidgetStore.pairing != nil { application.registerForRemoteNotifications() }
        LiveTokens.watch()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        let hex = token.hexString
        Task { await PhoneSender.update(device: hex) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("Gremlets: no push token: %@", error.localizedDescription)
    }

    // Show alerts even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let session = info["session"] as? String
        let ask = info["ask"] as? String
        switch response.actionIdentifier {
        case "show":
            if let session { await PhoneSender.send(action: "show", session: session) }
        case "allow", "always", "deny", "stop", "keep":
            guard let ask else { return }
            await PhoneSender.send(action: response.actionIdentifier, session: session, ask: ask)
        case "reply":
            guard let text = (response as? UNTextInputNotificationResponse)?.userText else { return }
            if let ask {
                await PhoneSender.send(action: "reply", session: session, ask: ask, text: text)
            } else {
                // A reply to a plain "Claude is done" alert: it becomes the next task for that session.
                await PhoneSender.send(action: "queue", session: session, text: text)
            }
        default:
            break   // tapped the alert itself: the app opens on the desk
        }
    }
}

/// The alert buttons. Anything that lets Claude act (Allow, Always, a reply, Stop) needs the phone unlocked first.
enum DeskAlerts {
    static var categories: Set<UNNotificationCategory> {
        let show = UNNotificationAction(identifier: "show", title: "Show on Mac", options: [])
        let allow = UNNotificationAction(identifier: "allow", title: "Allow", options: [.authenticationRequired])
        let always = UNNotificationAction(identifier: "always", title: "Always Allow", options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: "deny", title: "Deny", options: [.destructive])
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [.authenticationRequired],
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Tell Claude…")
        let next = UNTextInputNotificationAction(identifier: "reply", title: "Give It a Next Step", options: [.authenticationRequired],
                                                 textInputButtonTitle: "Send", textInputPlaceholder: "Next, …")
        let stop = UNNotificationAction(identifier: "stop", title: "Stop It", options: [.destructive, .authenticationRequired])
        let keep = UNNotificationAction(identifier: "keep", title: "Let It Keep Going", options: [])
        return [
            UNNotificationCategory(identifier: "CLAUDE", actions: [next, show], intentIdentifiers: []),
            UNNotificationCategory(identifier: "APPROVE", actions: [allow, deny, reply], intentIdentifiers: []),
            UNNotificationCategory(identifier: "APPROVE_ALWAYS", actions: [allow, always, deny], intentIdentifiers: []),
            UNNotificationCategory(identifier: "REPLY", actions: [reply, show], intentIdentifiers: []),
            UNNotificationCategory(identifier: "STUCK", actions: [stop, keep], intentIdentifiers: []),
            UNNotificationCategory(identifier: "JOB", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "MORNING", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "USAGE", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "RECAP", actions: [], intentIdentifiers: []),
        ]
    }
}

/// Live Activity tokens: the one that lets the Mac start an activity, and each running activity's own one.
enum LiveTokens {
    private static var started = false

    static func watch() {
        guard !started else { return }
        started = true
        Task {
            for await t in ActivityKit.Activity<ClaudeActivityAttributes>.pushToStartTokenUpdates { await PhoneSender.update(start: t.hexString) }
        }
        Task {
            for await a in ActivityKit.Activity<ClaudeActivityAttributes>.activityUpdates { watch(a) }
        }
        // Ones that started before the app was launched.
        for a in ActivityKit.Activity<ClaudeActivityAttributes>.activities { watch(a) }
    }

    /// The Mac couldn't reach a Live Activity (its token never arrived) and the picture says nothing is running any
    /// more: end it here, so a finished job doesn't sit on the Lock Screen counting up.
    static func endStale(snapshot: WidgetSnapshot?, desk: DeskNote?) async {
        let now = Date().timeIntervalSince1970
        guard let snapshot, now - snapshot.at < 10 * 60 else { return }
        let claudeBusy = snapshot.sessions.contains { $0.state != .done }
        let jobsBusy = desk?.jobs.contains { $0.state == .running } ?? false
        guard !claudeBusy, !jobsBusy else { return }
        for a in ActivityKit.Activity<ClaudeActivityAttributes>.activities where a.activityState == .active {
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func watch(_ a: ActivityKit.Activity<ClaudeActivityAttributes>) {
        Task {
            for await t in a.pushTokenUpdates { await PhoneSender.update(activity: t.hexString) }
        }
        Task {
            for await s in a.activityStateUpdates where s == .dismissed {
                await PhoneSender.send(action: "ended")
            }
        }
    }
}

@MainActor
final class PhoneModel: ObservableObject {
    @Published private(set) var pairing: WidgetPairing? = WidgetStore.pairing
    @Published private(set) var snapshot: WidgetSnapshot? = WidgetStore.lastSnapshot
    @Published private(set) var loading = false
    @Published private(set) var alerts: UNAuthorizationStatus = .notDetermined
    @Published var message: String?

    var state: SceneState { SceneState(pairing: pairing, snapshot: snapshot, now: .now) }

    /// A scanned `gremlets://widget?room=…#k=…` link (or `gremlets://open` from tapping the widget).
    func open(_ url: URL) {
        guard url.host == "widget" else { Task { await refresh() }; return }
        pair(url.absoluteString)
    }

    func pair(_ text: String) {
        guard let p = WidgetPairing(link: text) else {
            message = "That doesn't look like a Gremlets widget code. On the Mac: Gremlets menu → Add iPhone Widget."
            return
        }
        WidgetStore.save(p)
        PhoneSender.paired()
        pairing = p
        snapshot = nil
        message = "Paired with your Mac."
        Task {
            await turnOnAlerts()
            await PhoneSender.send()
            await refresh()
        }
    }

    func unpair() {
        WidgetStore.forget()
        pairing = nil
        snapshot = nil
        message = nil
    }

    /// Asks for permission (once; after that iOS answers by itself) and registers for pushes.
    func turnOnAlerts() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        alerts = await center.notificationSettings().authorizationStatus
        UIApplication.shared.registerForRemoteNotifications()
    }

    func checkAlerts() async {
        alerts = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func sendTest() {
        message = "Asked your Mac for a test alert. It should arrive within about 10 seconds."
        Task {
            await PhoneSender.send()
            if !(await PhoneSender.send(action: "test")) { message = "Couldn't reach the relay. Check the internet connection." }
        }
    }

    // MARK: The remote desk

    @Published private(set) var desk: DeskNote?
    /// Asks answered here, hidden until the Mac's next note drops them.
    @Published private(set) var answered: Set<String> = []

    var openAsks: [DeskAsk] { (desk?.asks ?? []).filter { !answered.contains($0.id) } }

    func answer(_ a: DeskAsk, _ action: String, text: String? = nil) {
        answered.insert(a.id)
        Task {
            if !(await PhoneSender.send(action: action, session: a.session, ask: a.id, text: text)) {
                answered.remove(a.id)
                message = "Couldn't reach the relay. Check the internet connection."
            }
        }
    }

    /// Gives Claude a task: it starts the next time that session (or any, with nil) stops.
    func queue(_ text: String, session: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Task {
            let ok = await PhoneSender.send(action: "queue", session: session, text: t)
            let now = session.map { desk?.listening.contains($0) == true } ?? !(desk?.listening.isEmpty ?? true)
            message = ok ? (now ? "Sent. Claude is starting on it." : "Queued. Claude starts on it as soon as it finishes what it's doing.")
                         : "Couldn't reach the relay. Check the internet connection."
            try? await Task.sleep(for: .seconds(4))
            await refreshDesk()
        }
    }

    func unqueue(_ q: DeskQueued) {
        Task { await PhoneSender.send(action: "unqueue", ask: q.id); try? await Task.sleep(for: .seconds(4)); await refreshDesk() }
    }

    func stop(session: String) {
        Task {
            let ok = await PhoneSender.send(action: "stop", session: session)
            message = ok ? "Asked the Mac to stop that session before its next step." : "Couldn't reach the relay."
        }
    }

    func refreshDesk() async {
        guard pairing != nil else { return }
        if let d = await WidgetStore.fetchDesk() {
            desk = d
            answered = answered.intersection(Set(d.asks.map(\.id)))
        }
    }

    func refresh() async {
        guard pairing != nil else { return }
        loading = true
        async let snap = WidgetStore.fetch()
        async let deskNote = WidgetStore.fetchDesk()
        snapshot = await snap
        if let d = await deskNote { desk = d; answered = answered.intersection(Set(d.asks.map(\.id))) }
        loading = false
        await LiveTokens.endStale(snapshot: snapshot, desk: desk)
        await checkAlerts()
        if alerts == .notDetermined { await turnOnAlerts() }
        await PhoneSender.update()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
