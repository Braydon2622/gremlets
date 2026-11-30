import SwiftUI
import WidgetKit
import UserNotifications
import ActivityKit
import GremletsCore
import Combine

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
        WatchLink.shared.start()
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
        let to = info["to"] as? String   // "pc" for the PC's asks
        switch response.actionIdentifier {
        case "show":
            if let session { await PhoneSender.send(action: "show", session: session, to: to) }
        case "allow", "always", "deny", "stop", "keep", "commit", "discard":
            guard let ask else { return }
            await PhoneSender.send(action: response.actionIdentifier, session: session, ask: ask, to: to)
        case "reply":
            guard let text = (response as? UNTextInputNotificationResponse)?.userText else { return }
            if let ask {
                await PhoneSender.send(action: "reply", session: session, ask: ask, text: text, to: to)
            } else {
                // A reply to a plain "Claude is done" alert: it becomes the next task for that session.
                await PhoneSender.send(action: "queue", session: session, text: text, to: to)
            }
        default:
            // Tapped the alert itself (or "See the Changes"): the app opens on the desk, with the review up.
            if response.notification.request.content.categoryIdentifier == "REVIEW", let ask {
                await MainActor.run { PhoneModel.showReview.send(ReviewRef(ask: ask, pc: to == "pc")) }
            }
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
        let commit = UNNotificationAction(identifier: "commit", title: "Commit", options: [.authenticationRequired])
        let changes = UNTextInputNotificationAction(identifier: "reply", title: "Ask for Changes", options: [.authenticationRequired],
                                                    textInputButtonTitle: "Send", textInputPlaceholder: "Change…")
        let discard = UNNotificationAction(identifier: "discard", title: "Discard (Stash)", options: [.destructive, .authenticationRequired])
        let review = UNNotificationAction(identifier: "open", title: "See the Changes", options: [.foreground])
        return [
            UNNotificationCategory(identifier: "CLAUDE", actions: [next, show], intentIdentifiers: []),
            UNNotificationCategory(identifier: "APPROVE", actions: [allow, deny, reply], intentIdentifiers: []),
            UNNotificationCategory(identifier: "APPROVE_ALWAYS", actions: [allow, always, deny], intentIdentifiers: []),
            UNNotificationCategory(identifier: "REPLY", actions: [reply, show], intentIdentifiers: []),
            UNNotificationCategory(identifier: "STUCK", actions: [stop, keep], intentIdentifiers: []),
            UNNotificationCategory(identifier: "REVIEW", actions: [review, commit, changes, discard], intentIdentifiers: []),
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

    var state: SceneState { demo ? .live(snapshot ?? Demo.snapshot()) : SceneState(pairing: pairing, snapshot: snapshot, now: .now) }

    /// The demo: sample sessions, questions and a diff, with nothing sent anywhere.
    @Published private(set) var demo = false
    /// Paired, or trying the demo: either way the desk shows.
    var connected: Bool { pairing != nil || demo }

    func startDemo() {
        demo = true
        snapshot = Demo.snapshot()
        desk = Demo.desk()
        pcDesk = Demo.pcDesk()
        answered = []
        message = nil
    }

    func endDemo() {
        demo = false
        snapshot = WidgetStore.lastSnapshot
        desk = nil; pcDesk = nil; answered = []
        message = nil
    }

    /// A scanned `gremlets://widget?room=…#k=…` link (or `gremlets://open` from tapping the widget).
    func open(_ url: URL) {
        guard url.host == "widget" else { Task { await refresh() }; return }
        pair(url.absoluteString)
    }

    func pair(_ text: String) {
        if demo { endDemo() }
        guard let p = WidgetPairing(link: text) else {
            message = "That doesn't look like a Gremlets widget code. On the Mac: Gremlets menu → Add iPhone Widget."
            return
        }
        WidgetStore.save(p)
        PhoneSender.paired()
        pairing = p
        snapshot = nil
        message = "Paired with your Mac."
        WatchLink.shared.sync()
        Task {
            await turnOnAlerts()
            await PhoneSender.send()
            await refresh()
        }
    }

    func unpair() {
        WidgetStore.forget()
        WatchLink.shared.sync()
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

    /// Which review to show (from an alert's "See the Changes", or a tap on the card).
    static let showReview = PassthroughSubject<ReviewRef, Never>()
    @Published var review: ReviewRef?
    private var subs: Set<AnyCancellable> = []

    init() {
        Self.showReview.receive(on: RunLoop.main).sink { [weak self] in self?.review = $0 }.store(in: &subs)
        #if DEBUG
        // Simulator checks: `simctl launch … -GremletsDemo YES` opens straight into the demo.
        if UserDefaults.standard.bool(forKey: "GremletsDemo") { startDemo() }
        #endif
    }

    /// The Mac's desk and the PC's (nil until the PC helper has posted one).
    @Published private(set) var desk: DeskNote?
    @Published private(set) var pcDesk: DeskNote?
    /// Asks answered here, hidden until the computer's next note drops them.
    @Published private(set) var answered: Set<String> = []

    /// Everything waiting on you, from both computers, oldest first.
    var openAsks: [MachineAsk] {
        let mac = (desk?.asks ?? []).map { MachineAsk(ask: $0, pc: false) }
        let pc = (pcDesk?.asks ?? []).map { MachineAsk(ask: $0, pc: true) }
        return (mac + pc).filter { !answered.contains($0.ask.id) }.sorted { $0.ask.at < $1.ask.at }
    }

    /// The asks that need an answer or an approval, oldest first.
    var waitingAsks: [MachineAsk] { openAsks.filter { $0.ask.needsYou } }
    /// Plain "Claude is done" notes, newest first: nothing to decide, only a place to give the next step.
    var finishedAsks: [MachineAsk] {
        let inChats = Set(chats.map(\.id))
        return Array(openAsks.filter { !$0.ask.needsYou && !inChats.contains(MachineChat.id($0.ask.session, pc: $0.pc)) }.reversed())
    }

    /// Each Claude session's latest reply from both computers, newest first. A session whose question is already
    /// under "Waiting on you" isn't repeated here.
    var chats: [MachineChat] {
        let asked = Set(waitingAsks.filter { $0.ask.kind == .question }.map { MachineChat.id($0.ask.session, pc: $0.pc) })
        let all = (desk?.recent ?? []).map { MachineChat(chat: $0, pc: false) } + (pcDesk?.recent ?? []).map { MachineChat(chat: $0, pc: true) }
        return all.filter { !asked.contains($0.id) }.sorted { $0.chat.at > $1.chat.at }
    }

    /// That session is sitting at a stop listening for the phone, so a reply goes straight in.
    func isListening(_ c: MachineChat) -> Bool { ((c.pc ? pcDesk : desk)?.listening ?? []).contains(c.chat.session) }

    func answer(_ a: MachineAsk, _ action: String, text: String? = nil) {
        answered.insert(a.ask.id)
        if demo { message = Demo.reply(to: action); return }
        Task {
            if !(await PhoneSender.send(action: action, session: a.ask.session, ask: a.ask.id, text: text, to: a.pc ? "pc" : nil)) {
                answered.remove(a.ask.id)
                message = "Couldn't reach your \(a.pc ? "PC" : "Mac"). Check the internet connection."
            }
        }
    }

    /// Gives Claude a task: it starts the next time that session (or any, with nil) stops.
    func queue(_ text: String, session: String?, pc: Bool = false) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if demo { message = "Queued. With a real \(pc ? "PC" : "Mac"), Claude starts on it as soon as it finishes what it's doing."; return }
        Task {
            let ok = await PhoneSender.send(action: "queue", session: session, text: t, to: pc ? "pc" : nil)
            let d = pc ? pcDesk : desk
            let now = session.map { d?.listening.contains($0) == true } ?? !(d?.listening.isEmpty ?? true)
            message = ok ? (now ? "Sent. Claude is starting on it." : "Queued. Claude starts on it as soon as it finishes what it's doing.")
                         : "Couldn't reach the relay. Check the internet connection."
            try? await Task.sleep(for: .seconds(4))
            await refreshDesk()
        }
    }

    func unqueue(_ q: DeskQueued, pc: Bool = false) {
        if demo { return }
        Task { await PhoneSender.send(action: "unqueue", ask: q.id, to: pc ? "pc" : nil); try? await Task.sleep(for: .seconds(4)); await refreshDesk() }
    }

    func stop(session: String, pc: Bool = false) {
        if demo { message = "Stopped. With a real \(pc ? "PC" : "Mac"), that session stops before its next step."; return }
        Task {
            let ok = await PhoneSender.send(action: "stop", session: session, to: pc ? "pc" : nil)
            message = ok ? "Asked your \(pc ? "PC" : "Mac") to stop that session before its next step." : "Couldn't reach the relay."
        }
    }

    private func take(_ f: WidgetStore.Fetched) {
        if let d = f.desk { desk = d }
        pcDesk = f.pcDesk
        answered = answered.intersection(Set(openIDs))
    }

    private var openIDs: [String] { (desk?.asks ?? []).map(\.id) + (pcDesk?.asks ?? []).map(\.id) }

    func refreshDesk() async {
        guard pairing != nil, !demo else { return }
        take(await WidgetStore.fetchAll())
    }

    func refresh() async {
        guard pairing != nil, !demo else { return }
        loading = true
        let f = await WidgetStore.fetchAll()
        snapshot = f.snapshot
        take(f)
        loading = false
        await LiveTokens.endStale(snapshot: snapshot, desk: desk)
        await checkAlerts()
        if alerts == .notDetermined { await turnOnAlerts() }
        await PhoneSender.update()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// An ask, and which computer it came from.
struct MachineAsk: Identifiable, Equatable {
    var ask: DeskAsk
    var pc: Bool
    var id: String { ask.id }
}

/// A Claude session's latest reply, and which computer it's on.
struct MachineChat: Identifiable, Equatable {
    var chat: DeskChat
    var pc: Bool
    var id: String { Self.id(chat.session, pc: pc) }
    static func id(_ session: String, pc: Bool) -> String { (pc ? "pc-" : "mac-") + session }
}

struct ReviewRef: Identifiable, Equatable {
    var ask: String
    var pc: Bool
    var id: String { ask }
}