import SwiftUI
import GremletsCore

/// Your pinned projects and Claude pages (artifacts and the like). Each one opens with a tap (a page here, a project
/// in Finder on the Mac), and has a box to start a new Claude Code session on it right now. The Mac keeps the list
/// (PinShelf.swift), so it's the same on every phone and survives reinstalling.
struct PinnedSection: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pinned").font(.headline)
                Spacer()
                if model.pinsSupported {
                    Button { adding = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Pin a project or page")
                }
            }
            if !model.pinsSupported {
                Text("Update Gremlets on your Mac to pin projects and Claude pages here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if model.pins.isEmpty {
                Text("Pin the projects and Claude pages you keep coming back to: open them with a tap, or start Claude on something new in one.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { adding = true } label: { Label("Pin Something", systemImage: "pin.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            } else {
                ForEach(model.pins) { PinCard(pin: $0) }
            }
        }
        .sheet(isPresented: $adding) { AddPinSheet().environmentObject(model) }
    }
}

private struct PinCard: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.openURL) private var openURL
    var pin: DeskPin
    @State private var asking = false
    @State private var scheduling = false
    @State private var text = ""
    @FocusState private var typing: Bool

    private var link: URL? { pin.url.flatMap(URL.init(string:)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: pin.kind == .project ? "folder.fill" : "doc.richtext.fill")
                    .font(.title3).foregroundStyle(.tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pin.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    if let link { openURL(link) } else { model.openOnMac(pin) }
                } label: {
                    Image(systemName: pin.kind == .project ? "macbook" : "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(pin.kind == .project ? "Open \(pin.title) on your Mac" : "Open \(pin.title)")
                Button { withAnimation(.snappy) { asking.toggle() }; typing = asking } label: {
                    Image(systemName: "plus.bubble")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Start Claude on \(pin.title)")
            }
            if asking {
                Text(pin.kind == .project ? "A new Claude Code window opens in \(pin.title) on your Mac with this message."
                                          : "A new Claude Code window opens on your Mac with this message and the link.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField(pin.kind == .project ? "Add dark mode to the settings page…" : "Turn this into a one-page summary…",
                              text: $text, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...5)
                        .focused($typing)
                    Button {
                        model.start(pin, text)
                        text = ""; typing = false
                        withAnimation(.snappy) { asking = false }
                    } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Start")
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            if let link {
                Button { UIPasteboard.general.url = link } label: { Label("Copy Link", systemImage: "link") }
            }
            if model.schedulesSupported {
                Button { scheduling = true } label: { Label("Schedule Claude…", systemImage: "clock") }
            }
            Button(role: .destructive) { model.unpin(pin) } label: { Label("Unpin", systemImage: "pin.slash") }
        }
        .sheet(isPresented: $scheduling) { ScheduleSheet(pin: pin).environmentObject(model) }
    }

    private var subtitle: String {
        switch pin.kind {
        case .project: "Project on your Mac"
        case .artifact: link?.host?.replacingOccurrences(of: "www.", with: "") ?? "Link"
        }
    }
}

/// Pin a recent Mac project, or a link (an artifact, or any page).
private struct AddPinSheet: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var title = ""
    @State private var bad = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.pinOffers.isEmpty {
                        Text("Projects show up here after Claude Code has worked in them on your Mac.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(model.pinOffers) { p in
                        Button {
                            model.pin(project: p)
                            dismiss()
                        } label: {
                            HStack {
                                Label(p.title, systemImage: "folder")
                                Spacer()
                                Text(SceneState.ago(p.at)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Recent projects on your Mac") }

                Section {
                    TextField("https://claude.ai/artifact/…", text: $link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Name (optional)", text: $title)
                    PasteButton(payloadType: String.self) { items in
                        if let s = items.first { link = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    Button("Pin Link") {
                        if model.pin(link: link, title: title) { dismiss() } else { bad = true }
                    }
                    .disabled(link.isEmpty)
                } header: {
                    Text("A Claude page or any link")
                } footer: {
                    Text(bad ? "That isn't a web link. It should start with https://."
                             : "Copy an artifact's link from Claude (Share › Copy Link) and paste it here. Claude can pin pages too: ask it to “pin this for my phone”.")
                        .foregroundStyle(bad ? .red : .secondary)
                }
            }
            .navigationTitle("Pin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
