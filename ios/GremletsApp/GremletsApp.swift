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
        let show = UNNotificationAction(identifier: "show", title: "Show on Mac", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: "CLAUDE", actions: [show], intentIdentifiers: [])])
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
        if response.actionIdentifier == "show", let s = response.notification.request.content.userInfo["session"] as? String {
            await PhoneSender.send(action: "show", session: s)
        }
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

    func refresh() async {
        guard pairing != nil else { return }
        loading = true
        snapshot = await WidgetStore.fetch()
        loading = false
        await checkAlerts()
        if alerts == .notDetermined { await turnOnAlerts() }
        await PhoneSender.update()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
