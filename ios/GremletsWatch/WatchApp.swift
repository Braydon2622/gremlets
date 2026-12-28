import SwiftUI
import WatchConnectivity
import WidgetKit
import GremletsCore

/// Gremlets on the Apple Watch: what Claude is waiting on you for, on the Mac and the PC, with Allow / Deny,
/// a dictated reply, and Commit / Discard for finished work. The iPhone hands over the pairing (WatchLink.swift);
/// answers go into the watch's own CloudKit inbox (`pw-<room>`), which both computers read.
@main
struct GremletsWatchApp: App {
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WatchHome().environmentObject(model)
                .task { await model.refresh() }
                .onChange(of: phase) { _, p in if p == .active { Task { await model.refresh() } } }
        }
    }
}

@MainActor
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var paired = WatchStore.pairing != nil
    @Published private(set) var asks: [WatchAsk] = []
    @Published private(set) var snapshot: WidgetSnapshot?
    @Published private(set) var answered: Set<String> = []
    @Published var message: String?
    @Published private(set) var loading = false

    override init() {
        super.init()
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
    }

    var open: [WatchAsk] { asks.filter { !answered.contains($0.id) } }

    func refresh() async {
        guard paired else { return }
        loading = true
        if let r = await WatchStore.fetch() {
            asks = r.asks; snapshot = r.snapshot
            answered = answered.intersection(Set(r.asks.map(\.id)))
            WidgetCenter.shared.reloadAllTimelines()
        }
        loading = false
    }

    func answer(_ a: WatchAsk, _ action: String, text: String? = nil) {
        guard let p = WatchStore.pairing else { return }
        answered.insert(a.id)
        let n = PhoneNote(at: Date().timeIntervalSince1970, action: action, session: a.ask.session, ask: a.id, text: text, to: a.pc ? "pc" : nil)
        Task {
            guard let sealed = try? p.seal(n), await CloudStore.append(sealed, to: p.cloudName(.watch)) else {
                answered.remove(a.id)
                message = "Couldn't send. Is the watch signed in to iCloud and online?"
                return
            }
            message = nil
            try? await Task.sleep(for: .seconds(5))
            await refresh()
        }
    }

    /// Something said to the main chat on the Mac, the same way the iPhone's Chat tab sends it ("main", BoardLink.swift).
    func tellMain(_ text: String) async -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let p = WatchStore.pairing else { return false }
        let n = PhoneNote(at: Date().timeIntervalSince1970, action: "main", text: String(t.prefix(20_000)))
        guard let sealed = try? p.seal(n), await CloudStore.append(sealed, to: p.cloudName(.watch)) else {
            message = "Couldn't send. Is the watch signed in to iCloud and online?"
            return false
        }
        message = nil
        return true
    }

    // The iPhone sends the pairing (room and secret) through WatchConnectivity.
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        Task { @MainActor in self.take(ctx) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) {
        Task { @MainActor in self.take(ctx) }
    }

    private func take(_ ctx: [String: Any]) {
        guard let room = ctx["room"] as? String, let secret = ctx["secret"] as? String else { return }
        if WatchStore.pairing?.room != room || WatchStore.pairing?.secret != secret {
            WatchStore.save(room: room, secret: secret)
            paired = true
            Task { await refresh() }
        }
    }
}

struct WatchHome: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        NavigationStack {
            List {
                if !model.paired {
                    Text("Open Gremlets on your iPhone to pair this watch.").font(.footnote)
                } else {
                    TalkToMain()
                }
                if model.paired && model.open.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Nothing waiting", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        if let s = model.snapshot {
                            let working = s.sessions.filter { $0.state == .thinking }.count
                            Text(working > 0 ? "Claude is working on \(working) thing\(working == 1 ? "" : "s")." : "Claude is idle.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } else if model.paired {
                    ForEach(model.open) { a in
                        NavigationLink { AskDetail(item: a) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.ask.title).font(.headline).lineLimit(2)
                                Text(a.pc ? "\(a.ask.project) · PC" : a.ask.project).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let m = model.message { Text(m).font(.footnote).foregroundStyle(.orange) }
            }
            .navigationTitle("Claude")
            .refreshable { await model.refresh() }
        }
    }
}

/// Speak to the main chat: the watch's own dictation turns it into words, you see them, then Send.
struct TalkToMain: View {
    @EnvironmentObject private var model: WatchModel
    @State private var said = ""
    @State private var state = Sent.none
    enum Sent { case none, sending, sent }

    var body: some View {
        if said.isEmpty {
            TextFieldLink(prompt: Text("What do you want done?")) {
                Label(state == .sent ? "Sent. Say more" : "Talk to the main chat", systemImage: "mic.fill").font(.headline)
            } onSubmit: { said = $0.trimmingCharacters(in: .whitespacesAndNewlines); state = .none }
            .foregroundStyle(.green)
            .accessibilityLabel("Speak a message to the main chat")
            if state == .sent { Text("The answer shows on your Mac and in the iPhone's Chat tab.").font(.footnote).foregroundStyle(.secondary) }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("“\(said)”").font(.body)
                Button(state == .sending ? "Sending…" : "Send") {
                    state = .sending
                    Task { if await model.tellMain(said) { said = ""; state = .sent } else { state = .none } }
                }.buttonStyle(.borderedProminent).tint(.green).disabled(state == .sending)
                TextFieldLink("Say It Again", prompt: Text("What do you want done?")) { said = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                Button("Cancel", role: .cancel) { said = "" }
            }
        }
    }
}

struct AskDetail: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.dismiss) private var dismiss
    var item: WatchAsk
    @State private var reply = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.ask.title).font(.headline)
                if let d = item.ask.detail { Text(d).font(.footnote).foregroundStyle(.secondary) }
                switch item.ask.kind {
                case .permission:
                    button("Allow", "allow", prominent: true)
                    if item.ask.canAlways == true { button("Always Allow", "always") }
                    button("Deny", "deny", role: .destructive)
                case .review:
                    button("Commit", "commit", prominent: true)
                    button("Discard (stash)", "discard", role: .destructive)
                case .choice:
                    ForEach(Array((item.ask.options ?? []).enumerated()), id: \.offset) { i, o in
                        Button("\(i + 1). \(o)") { model.answer(item, "reply", text: o); dismiss() }
                    }
                case .stuck:
                    button("Stop It", "stop", role: .destructive)
                    button("Keep Going", "keep")
                case .question:
                    EmptyView()
                }
                if item.ask.kind != .stuck {
                    TextField(item.ask.kind == .review ? "Ask for changes" : "Reply", text: $reply)
                        .onSubmit { send() }
                    if !reply.isEmpty { Button("Send") { send() }.buttonStyle(.borderedProminent) }
                }
            }
        }
        .navigationTitle(item.pc ? "PC" : "Mac")
    }

    private func send() {
        let t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        model.answer(item, "reply", text: t)
        dismiss()
    }

    private func button(_ title: String, _ action: String, prominent: Bool = false, role: ButtonRole? = nil) -> some View {
        Button(title, role: role) { model.answer(item, action); dismiss() }
            .buttonStyle(prominent ? AnyPrimitiveButtonStyle(.borderedProminent) : AnyPrimitiveButtonStyle(.bordered))
    }
}

/// Lets one helper pick a button style.
struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ s: S) { make = { AnyView(s.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
