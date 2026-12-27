import SwiftUI
import GremletsCore

/// Three tabs: the main chat with the board, Stats ("Strava for AI"), and Claude (the remote, alerts, pairing and the widget).
struct RootView: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var board: BoardStore
    @State private var tab = Self.startTab

    var body: some View {
        TabView(selection: $tab) {
            MainChatView(showing: tab == "chat") { tab = "claude" }
                .tabItem { Label("Chat", systemImage: "bubble.left.and.bubble.right.fill") }
                .badge(board.asks.count)
                .tag("chat")
            StatsView()
                .tabItem { Label("Stats", systemImage: "chart.bar.xaxis") }
                .tag("stats")
            ContentView()
                .tabItem { Label("Claude", systemImage: "leaf.fill") }
                .badge(model.waitingAsks.count)
                .tag("claude")
        }
        .task { await model.refresh() }
        .task {
            // While the app is open, keep the desk current (questions come and go quickly).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard phase == .active else { continue }
                // Set up but no computer yet: look for it often, so "Waiting for your computer…" turns over by itself.
                if model.pairing != nil, !model.hasComputer, !model.demo { await model.refresh() } else { await model.refreshDesk() }
            }
        }
        .onChange(of: phase) { _, p in if p == .active { Task { await model.refresh() } } }
    }

    /// Simulator checks: `simctl launch … -GremletsTab claude` opens on that tab.
    private static var startTab: String {
        #if DEBUG
        if let t = UserDefaults.standard.string(forKey: "GremletsTab") { return t }
        #endif
        return WidgetStore.pairing == nil ? "stats" : "chat"
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var code = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if model.demo { demoBanner }
                    if let m = model.message, !model.demo {
                        Label(m, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.connected { DeskSections() }
                    if model.pairing != nil, !model.demo, model.state.stats != nil { recapSection }
                    if model.hasComputer || model.demo { WidgetPreview(state: model.state) }
                    if model.demo { EmptyView() } else if !model.hasComputer { SetupCard() } else { pairedSection; alertsSection }
                    howTo
                    SpeciesGrid()
                }
                .padding()
            }
            .navigationTitle("Gremlets")
            .refreshable { await model.refresh() }
            // The keyboard closes when you scroll the page or tap Done.
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
        }
    }

    private var pairSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pair with your Mac").font(.headline)
            Text("On your Mac, open the Gremlets menu and pick **Add iPhone Widget…**. Point this iPhone's Camera at the code and tap the link. Or paste the code here:")
                .font(.subheadline).foregroundStyle(.secondary)
            HStack {
                TextField("room-secret", text: $code)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                Button("Pair") { model.pair(code) }
                    .buttonStyle(.borderedProminent)
                    .disabled(code.isEmpty)
            }
            PasteButton(payloadType: String.self) { items in
                if let s = items.first { code = s; model.pair(s) }
            }
            Divider().padding(.vertical, 4)
            Text("No Mac handy? See how it works with a sample Mac and PC.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { model.startDemo() } label: {
                Label("Try the Demo", systemImage: "play.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private var demoBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 4) {
                Text("Demo").font(.headline)
                Text("A sample Mac and PC with Claude Code waiting on you. Answer, review and commit: nothing is sent anywhere.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let m = model.message {
                    Label(m, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium)).foregroundStyle(.green)
                }
                Button("End Demo") { model.endDemo() }.font(.subheadline.weight(.semibold))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var pairedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(statusLine, systemImage: "link").font(.subheadline)
                Spacer()
                if model.loading { ProgressView() }
            }
            HStack {
                Button("Refresh") { Task { await model.refresh() } }
                Spacer()
                Button("Unpair", role: .destructive) { model.unpair() }
            }
            .buttonStyle(.bordered)
        }
    }

    /// Today's recap card, and a button to share it as a picture.
    private var recapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            RecapCard(state: model.state)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
            if let image = recapImage {
                ShareLink(item: image, preview: SharePreview("Today with Claude", image: image)) {
                    Label("Share Today's Recap", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @MainActor private var recapImage: Image? {
        let r = ImageRenderer(content: RecapCard(state: model.state).frame(width: 360).padding(12).background(Color.black))
        r.scale = 3
        return r.uiImage.map { Image(uiImage: $0) }
    }

    private var alertsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Alerts").font(.headline)
            switch model.alerts {
            case .authorized, .provisional, .ephemeral:
                Text("When you're away from the Mac, Claude's permission prompts and questions come here: **Allow**, **Deny** or **Reply** right from the alert, and Claude carries on. Progress shows on the Lock Screen and in the Dynamic Island while it works.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if model.snapshot?.pushReady == false {
                    Label("Lock Screen alerts from your Mac aren't available in this version yet. Open Gremlets to see what Claude needs.", systemImage: "bell.badge")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Button("Send a Test Alert") { model.sendTest() }.buttonStyle(.bordered)
            case .denied:
                Text("Notifications are off for Gremlets, so it can't tell you when Claude needs you.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            default:
                Button("Turn On Alerts") { Task { await model.turnOnAlerts() } }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var statusLine: String {
        guard let s = model.snapshot else { return "Connected" }
        return "Paired · updated \(SceneState.ago(s.at))"
    }

    private var howTo: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Add the widget").font(.headline)
            Text("Touch and hold the Home Screen or Lock Screen, tap **Edit**, then **Add Widget**, and pick **Gremlets**. Your Mac updates it within seconds of a change.")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("Notes come through iCloud (or ntfy.sh, a free public relay, until the Mac moves over), sealed with a key that only your computers, this iPhone and your watch have. Project names appear only if you turn on Show Project Names on the Mac.")
                .font(.footnote).foregroundStyle(.tertiary)
        }
    }
}

/// The medium widget, drawn in the app.
struct WidgetPreview: View {
    var state: SceneState
    var body: some View {
        MediumScene(state: state, date: .now)
            .frame(height: 158)
            .background(SceneBackdrop(state: state, date: .now, size: .medium))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    }
}

/// Every species, for saying hello.
struct SpeciesGrid: View {
    private let ids = SpriteBook.speciesIDs
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Meet the Gremlets").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], spacing: 12) {
                ForEach(ids, id: \.self) { id in
                    VStack(spacing: 2) {
                        GremletSprite(species: id).frame(width: 56, height: 56)
                        Text(SpriteBook.name(of: id)).font(.caption2).lineLimit(1)
                    }
                }
            }
        }
    }
}
