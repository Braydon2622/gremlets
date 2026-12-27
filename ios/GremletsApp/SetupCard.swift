import SwiftUI
import GremletsCore

/// First run, until a computer checks in: three steps. Get Gremlets on your computer, copy this iPhone's code, paste
/// it into Gremlets there. The same for a Mac and a Windows PC.
struct SetupCard: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var copied = false
    @State private var showExports = false
    @State private var pasteOpen = false
    @State private var code = ""

    private var download: URL { URL(string: WidgetPairing.downloadPage)! }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set up in 3 steps").font(.title3.weight(.heavy))
            Text("Your stats are counted on your computer, where the AI tools run. Gremlets there sends them to this iPhone.")
                .font(.subheadline).foregroundStyle(.secondary)

            step(1, "Get Gremlets on your computer", "For a Mac or a Windows PC. Free. It lives in the menu bar (Mac) or the tray (Windows).") {
                HStack {
                    Link(destination: download) { Label("Download Page", systemImage: "arrow.down.circle.fill") }
                        .buttonStyle(.borderedProminent)
                    ShareLink(item: download, subject: Text("Gremlets for your computer"),
                              message: Text("Open this on your computer to download Gremlets.")) {
                        Label("Send to Computer", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
            }

            step(2, "Copy your code", "It's the key that links your computer to this iPhone. Only send it to yourself.") {
                HStack {
                    Button {
                        UIPasteboard.general.string = model.makeCode()
                        copied = true
                    } label: { Label(copied ? "Copied" : "Copy Code", systemImage: copied ? "checkmark" : "doc.on.doc") }
                        .buttonStyle(.borderedProminent)
                    if model.pairing != nil {
                        ShareLink(item: model.makeCode()) { Label("Send Code", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.bordered)
                    }
                }
            }

            step(3, "Paste it on your computer", "**Mac:** click the Gremlets icon in the menu bar → **Connect iPhone…** (Universal Clipboard already put the code there).\n**Windows:** send the code to yourself, copy it, then right-click the Gremlets icon in the tray → **AI Stats and iPhone → Connect iPhone…**") {
                if copied || model.pairing != nil {
                    Label("Waiting for your computer…", systemImage: "hourglass").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("What gets counted").font(.subheadline.weight(.semibold))
                Text("**Automatically:** Claude Code, Codex, Gemini CLI, and local models (Ollama, LM Studio).\n**From your history:** ChatGPT, Claude.ai, Grok and Google Gemini don't keep usage on your computer, so you import their chat export into Gremlets there (a one-time snapshot; import again to update).")
                    .font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("How to get a chat export", isExpanded: $showExports) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("**ChatGPT:** Settings › Data controls › Export data. The email has a .zip.")
                        Text("**Claude.ai:** Settings › Privacy › Export data.")
                        Text("**Grok:** grok.com › Settings › Data › Download your data.")
                        Text("**Google Gemini:** takeout.google.com › select only My Activity (Gemini Apps), JSON.")
                        Text("Then on the Mac: Gremlets menu › AI Today › Import Chat Export…")
                    }
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 4)
                }
                .font(.footnote.weight(.semibold))
            }

            if model.pairing == nil {
                DisclosureGroup("Already have a code from your Mac?", isExpanded: $pasteOpen) {
                    HStack {
                        TextField("Paste the code", text: $code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced)).textFieldStyle(.roundedBorder)
                        Button("Connect") { model.pair(code) }.buttonStyle(.bordered).disabled(code.isEmpty)
                    }
                    .padding(.top, 4)
                }
                .font(.footnote.weight(.semibold))
                Button { model.startDemo() } label: {
                    Label("Just looking? Try the Demo", systemImage: "play.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func step<C: View>(_ n: Int, _ title: String, _ detail: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline.weight(.heavy)).foregroundStyle(.white)
                .frame(width: 28, height: 28).background(Circle().fill(.tint))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                content()
            }
        }
    }
}
