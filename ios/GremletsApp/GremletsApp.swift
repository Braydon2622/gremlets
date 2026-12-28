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
    @StateObject private var board = BoardStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(board)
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
#if DEBUG
        if let n = UserDefaults.standard.object(forKey: "bots") { LiveTokens.sample(Int("\(n)") ?? 3) }   // launch with: -bots 5
#endif
        WatchLink.shared.start()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        let hex = token.hexString
        Task { await PhoneSender.update(device: hex) }
    }

    /// A push that wakes the app (the Mac set a reminder): fetch it and set it up on the phone right away.
    nonisolated func application(_ application: UIApplication, didReceiveRemoteNotification info: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard info["nudge"] != nil else { return .noData }
        let f = await WidgetStore.fetchAll()
        guard let d = f.desk else { return .failed }
        await NudgeKeeper.shared.take(mac: d.nudges ?? [])
        return .newData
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
        case "nudgedone":
            if let id = info["nudge"] as? String { await NudgeKeeper.shared.done(id) }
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
            UNNotificationCategory(identifier: "NUDGESET", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "NUDGE", actions: [UNNotificationAction(identifier: "nudgedone", title: "Done", options: [])],
                                   intentIdentifiers: []),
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
            for await a in ActivityKit.Activity<ClaudeActivityAttributes>.activityUpdates { await take(a) }
        }
        // Ones that started before the app was launched.
        Task { for a in ActivityKit.Activity<ClaudeActivityAttributes>.activities { await take(a) } }
    }

    /// The one card that's up. There's only ever one, with every bot on it: the newest; older ones go.
    @MainActor private static var current: ActivityKit.Activity<ClaudeActivityAttributes>?

    @MainActor private static func take(_ a: ActivityKit.Activity<ClaudeActivityAttributes>) async {
        guard a.id != current?.id, a.activityState != .dismissed else { return }
        if let c = current, c.activityState == .active, c.attributes.started > a.attributes.started {
            await a.end(nil, dismissalPolicy: .immediate); return
        }
        current = a
        watch(a)
        for old in ActivityKit.Activity<ClaudeActivityAttributes>.activities where old.id != a.id && old.attributes.started <= a.attributes.started {
            await old.end(nil, dismissalPolicy: .immediate)
        }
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

#if DEBUG
    /// A sample card (nothing sent anywhere), to see how it looks with `n` bots; 10 more (13: three bots) and the first one asks something.
    static func sample(_ m: Int) {
        let n = m > 10 ? 10 - m : m
        let now = Date().timeIntervalSince1970, names = ["Website", "Game", "Garden app", "Notes", "Shop", "Weather"], g = ["kindlet", "lilypip", "snipleaf", "zipwing", "alpocco", "beaconbit"]
        let ask = LiveClaude.Ask(id: "a", kind: "permission", title: "Run a command: npm test")
        let items = (0..<abs(n)).map { i in
            LiveClaude.Item(id: "s\(i)", project: names[i % 6], state: n < 0 && i == 0 ? .waiting : .thinking, since: now - Double(200 * (i + 1)), ask: n < 0 && i == 0 ? ask : nil, gremlet: g[i % 6])
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))   // (only allowed once the app is in front)
            do { _ = try ActivityKit.Activity.request(attributes: ClaudeActivityAttributes(started: now), content: .init(state: LiveClaude(sessions: items, doneToday: 9, lead: "kindlet"), staleDate: nil)) } catch { print("sample card: \(error)") }
        }
    }
#endif

    private static func watch(_ a: ActivityKit.Activity<ClaudeActivityAttributes>) {
        Task {
            for await t in a.pushTokenUpdates where await current?.id == a.id { await PhoneSender.update(activity: t.hexString) }
        }
        Task {
            for await s in a.activityStateUpdates where s == .dismissed {
                guard await current?.id == a.id else { return }   // an old one: the Mac has moved on
                await PhoneSender.send(action: "ended", session: a.pushToken?.hexString)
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

    /// Every computer's AI stats (the Stats tab), newest first.
    @Published private(set) var aiNotes: [AIStatsNote] = WidgetStore.aiStats
    var ai: AISummary { AISummary.combine(aiNotes) }

    func startDemo() {
        demo = true
        snapshot = Demo.snapshot()
        aiNotes = AISample.notes()
        desk = Demo.desk()
        NudgeKeeper.shared.demo(desk?.nudges ?? [])
        pcDesk = Demo.pcDesk()
        answered = []
        message = nil
    }

    func endDemo() {
        demo = false
        snapshot = WidgetStore.lastSnapshot
        aiNotes = WidgetStore.aiStats
        desk = nil; pcDesk = nil; answered = []
        NudgeKeeper.shared.endDemo()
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
            message = "That doesn't look like a Gremlets code. Tap Copy Code instead, then paste it into Gremlets on your computer."
            return
        }
        WidgetStore.save(p)
        PhoneSender.paired()
        pairing = p
        snapshot = nil
        message = "Connected to your Mac."
        WatchLink.shared.sync()
        Task {
            await turnOnAlerts()
            await PhoneSender.send()
            await refresh()
        }
    }

    /// No computer yet: this iPhone makes the code itself, and the first computer you paste it into joins it
    /// (a Mac takes it as its own pairing; a Windows PC sends its stats). Returns what to copy.
    @discardableResult
    func makeCode() -> String {
        if demo { endDemo() }
        if pairing == nil {
            let p = WidgetPairing.new()
            WidgetStore.save(p)
            PhoneSender.paired()
            pairing = p
            snapshot = nil
            WatchLink.shared.sync()
            Task { await turnOnAlerts(); await PhoneSender.send() }
        }
        guard let p = pairing else { return "" }
        return hasComputer ? p.code : p.mainLink
    }

    /// A computer has checked in (the Mac's widget note or any AI stats).
    var hasComputer: Bool { snapshot != nil || !aiNotes.isEmpty }

    func unpair() {
        WidgetStore.forget()
        WatchLink.shared.sync()
        pairing = nil
        snapshot = nil
        aiNotes = []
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

    // MARK: Pins (the Mac keeps them: PinShelf.swift)

    /// What you pinned, newest first, and recent Mac projects you could pin.
    var pins: [DeskPin] { (desk?.pins ?? []).filter { !unpinned.contains($0.id) } }
    var pinOffers: [DeskPin] { (desk?.projects ?? []).filter { !pinnedHere.contains($0.id) } }
    /// Changes made here, shown until the Mac's next note has them.
    @Published private(set) var unpinned: Set<String> = []
    @Published private(set) var pinnedHere: Set<String> = []
    /// The Mac knows about pins (an older Mac sends none).
    var pinsSupported: Bool { demo || desk?.pins != nil }

    func pin(project p: DeskPin) {
        pinnedHere.insert(p.id)
        if demo { desk?.pins = [DeskPin(id: p.id, kind: .project, title: p.title, at: Date().timeIntervalSince1970)] + (desk?.pins ?? []); return }
        Task { await sendPinAction("pin", ask: p.id) }
    }

    /// Pins a pasted link. Returns false if it isn't an https link.
    @discardableResult
    func pin(link: String, title: String) -> Bool {
        guard let url = DeskPin.link(link) else { return false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if demo {
            let p = DeskPin(id: DeskPin.id(link: url.absoluteString), kind: .artifact, title: name.isEmpty ? DeskPin.title(for: url) : name,
                            url: url.absoluteString, at: Date().timeIntervalSince1970)
            desk?.pins = [p] + (desk?.pins ?? []).filter { $0.id != p.id }
            return true
        }
        Task { await sendPinAction("pin", text: url.absoluteString, title: name.isEmpty ? nil : name) }
        return true
    }

    func unpin(_ p: DeskPin) {
        unpinned.insert(p.id)
        if demo { desk?.pins?.removeAll { $0.id == p.id }; return }
        Task { await sendPinAction("unpin", ask: p.id) }
    }

    /// A project opens on the Mac (Finder); a link opens here (UIApplication, in the view).
    func openOnMac(_ p: DeskPin) {
        if demo { message = "With a real Mac, \(p.title) opens in Finder there."; return }
        Task {
            let ok = await PhoneSender.send(action: "openpin", ask: p.id)
            message = ok ? "Opening \(p.title) on your Mac." : "Couldn't reach your Mac."
        }
    }

    /// Starts a new Claude Code session on a pin, with `text` as its first message.
    func start(_ p: DeskPin, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if demo { message = "Started. With a real Mac, a new Claude Code window opens \(p.kind == .project ? "in \(p.title)" : "about \(p.title)") and gets to work."; return }
        Task {
            let ok = await PhoneSender.send(action: "start", ask: p.id, text: t)
            message = ok ? "Starting Claude on \(p.title). Its replies show up under Recent chats." : "Couldn't reach your Mac. Check the internet connection."
        }
    }

    // MARK: Claude on a schedule

    var schedules: [DeskSchedule] { (desk?.schedules ?? []).filter { !unscheduled.contains($0.id) } }
    var schedulesSupported: Bool { demo || desk?.schedules != nil }
    @Published private(set) var unscheduled: Set<String> = []

    func schedule(_ p: DeskPin, message text: String, hour: Int, minute: Int, days: [Int]) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let s = DeskSchedule(id: "demo-\(Int(Date().timeIntervalSince1970))", pin: p.id, title: p.title, message: t,
                             hour: hour, minute: minute, days: days, created: Date().timeIntervalSince1970)
        if demo { desk?.schedules = [s] + (desk?.schedules ?? []); message = "Scheduled: \(s.when()) on \(p.title)."; return }
        Task {
            let ok = await PhoneSender.send(action: "schedule", ask: p.id, text: t, title: p.id == DeskPin.home ? p.title : nil,
                                            when: DeskSchedule.format(hour: hour, minute: minute, days: days))
            message = ok ? "Scheduled: \(s.when()) on \(p.title). Your Mac runs it (it needs to be awake)." : "Couldn't reach your Mac. Check the internet connection."
            if ok { try? await Task.sleep(for: .seconds(4)); await refreshDesk() }
        }
    }

    func unschedule(_ s: DeskSchedule) {
        unscheduled.insert(s.id)
        if demo { desk?.schedules?.removeAll { $0.id == s.id }; return }
        Task {
            if !(await PhoneSender.send(action: "unschedule", ask: s.id)) { unscheduled.remove(s.id); message = "Couldn't reach your Mac." }
        }
    }

    func runNow(_ s: DeskSchedule) {
        if demo { message = "With a real Mac, Claude starts on \(s.title) right away."; return }
        Task {
            let ok = await PhoneSender.send(action: "runnow", ask: s.id)
            message = ok ? "Starting \(s.title) now. Its replies show up under Recent chats." : "Couldn't reach your Mac."
        }
    }

    // MARK: Whole conversations

    /// Asks the Mac for a session's whole conversation and waits (up to ~30 s) for it to land in iCloud.
    /// Nil when it didn't come; the error says why.
    func transcript(_ session: String, board: Bool = false) async -> (DeskTranscript?, String?) {
        #if DEBUG
        if board, let d = BoardStore.bridge {
            try? JSONEncoder().encode(["action": "read", "session": session]).write(to: d.appendingPathComponent("phone-\(UUID().uuidString).json"), options: .atomic)
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(1))
                if let t = (try? Data(contentsOf: d.appendingPathComponent("transcript.json"))).flatMap({ try? JSONDecoder().decode(DeskTranscript.self, from: $0) }), t.session == session { return (t, nil) }
            }
            return (nil, "Nothing came over the bridge.")
        }
        #endif
        if demo { try? await Task.sleep(for: .seconds(0.6)); return (Demo.transcript(session: session), nil) }
        guard let p = pairing else { return (nil, "Pair with your Mac first.") }
        if WidgetStore.macVia == "ntfy" { return (nil, "Whole conversations come through iCloud. Turn on iCloud in Gremlets on your Mac (Settings → iPhone).") }
        let asked = Date().timeIntervalSince1970
        guard await PhoneSender.send(action: board ? "read" : "transcript", session: session) else { return (nil, "Couldn't reach your Mac. Check the internet connection.") }
        let name = p.cloudName(.transcript)
        for i in 0..<15 {
            try? await Task.sleep(for: .seconds(i == 0 ? 3 : 2))
            if let t = p.openTranscript(await CloudStore.fetch([name])?[name]), t.session == session, t.at >= asked - 5 {
                return t.entries.isEmpty && t.project.isEmpty ? (nil, "Your Mac doesn't have this conversation (it may be from before this update).") : (t, nil)
            }
        }
        return (nil, "Your Mac didn't answer. Is it awake, with Gremlets open?")
    }

    private func sendPinAction(_ action: String, ask: String? = nil, text: String? = nil, title: String? = nil) async {
        if !(await PhoneSender.send(action: action, ask: ask, text: text, title: title)) {
            message = "Couldn't reach your Mac. Check the internet connection."
            unpinned = []; pinnedHere = []
            return
        }
        try? await Task.sleep(for: .seconds(4))
        await refreshDesk()
    }

    /// Whether what's on screen is what the computers say now.
    enum Link { case checking, fine, lost }
    @Published private(set) var link = Link.checking

    private func take(_ f: WidgetStore.Fetched) {
        link = f.answered ? .fine : .lost
        if let d = f.desk {
            if d.pins != desk?.pins { GremletsShortcuts.updateAppShortcutParameters() }
            desk = d
            Task { await NudgeKeeper.shared.take(mac: d.nudges ?? []) }
            // The Mac has caught up with what was pinned or unpinned here.
            unscheduled = unscheduled.intersection(Set((d.schedules ?? []).map(\.id)))
            let onMac = Set((d.pins ?? []).map(\.id))
            unpinned = unpinned.intersection(onMac)
            pinnedHere = pinnedHere.subtracting(onMac)
        }
        pcDesk = f.pcDesk
        if !f.ai.isEmpty { aiNotes = f.ai }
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

/// A conversation to open in full (TranscriptView).
struct TranscriptRef: Identifiable, Equatable {
    var session: String
    var project: String
    /// From the board: `session` is the chat's own id there.
    var board = false
    var id: String { session }
}

struct ReviewRef: Identifiable, Equatable {
    var ask: String
    var pc: Bool
    var id: String { ask }
}