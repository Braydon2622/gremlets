import SwiftUI
import GremletsCore

struct ContentView: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var code = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    WidgetPreview(state: model.pairing == nil ? .live(.sample) : model.state)
                    if model.pairing == nil { pairSection } else { pairedSection }
                    if let m = model.message {
                        Text(m).font(.footnote).foregroundStyle(.secondary)
                    }
                    howTo
                    SpeciesGrid()
                }
                .padding()
            }
            .navigationTitle("Gremlets")
            .refreshable { await model.refresh() }
        }
        .task { await model.refresh() }
        .onChange(of: phase) { _, p in if p == .active { Task { await model.refresh() } } }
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
        }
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

    private var statusLine: String {
        guard let s = model.snapshot else { return "Paired · waiting for the Mac" }
        return "Paired · updated \(SceneState.ago(s.at))"
    }

    private var howTo: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Add the widget").font(.headline)
            Text("Touch and hold the Home Screen or Lock Screen, tap **Edit**, then **Add Widget**, and pick **Gremlets**. iOS refreshes widgets every 15 minutes or so; open this app to refresh now.")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("Notes come through ntfy.sh, a free public relay, sealed with a key that only your Mac and this iPhone have. Project names appear only if you turn on Show Project Names on the Mac.")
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
            .background(SkyBackground(time: SkyTime(.now)))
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
