import UIKit
import SwiftUI
import UniformTypeIdentifiers
import GremletsCore

/// "Gremlets" in the share sheet: send a link, some text or a picture from any app to Claude on your Mac. Start a new
/// Claude Code session with it (on a pinned project, or on its own), or pin a link for later.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(items: (extensionContext?.inputItems as? [NSExtensionItem]) ?? [])
        model.finish = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: ShareView().environmentObject(model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    @Published var link: URL?
    @Published var text: String?
    @Published var image: UIImage?
    @Published var pins: [DeskPin] = []
    @Published var target = DeskPin.home
    /// A Gremlet does it as a task in its own copy of the project, and it comes back for review (pictures of a bug start this way).
    @Published var asTask = false
    @Published var message = ""
    @Published var sending = false
    @Published var problem: String?
    @Published var done: String?
    var finish: () -> Void = {}

    private let items: [NSExtensionItem]
    init(items: [NSExtensionItem]) { self.items = items }

    var paired: Bool { WidgetStore.pairing != nil }

    func load() async {
        for item in items {
            for p in item.attachments ?? [] {
                if link == nil, p.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !u.isFileURL {
                    link = u
                } else if image == nil, p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    let any = try? await p.loadItem(forTypeIdentifier: UTType.image.identifier)
                    if let i = any as? UIImage { image = i }
                    else if let u = any as? URL, let d = try? Data(contentsOf: u) { image = UIImage(data: d) }
                    else if let d = any as? Data { image = UIImage(data: d) }
                } else if text == nil, p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let t = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    // Some apps share a link as text.
                    if link == nil, let u = URL(string: t.trimmingCharacters(in: .whitespacesAndNewlines)), u.scheme?.hasPrefix("http") == true { link = u }
                    else { text = t }
                }
            }
            if text == nil, let t = item.attributedContentText?.string, !t.isEmpty, t != link?.absoluteString { text = t }
        }
        guard paired else { return }
        pins = (await WidgetStore.fetchAll().desk?.pins ?? [])
        // A screenshot is most often a bug to fix.
        if image != nil && link == nil { asTask = true }
    }

    /// Starts Claude on the chosen pin (or on its own) with your message and what was shared.
    func send() {
        let note = message.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [note.isEmpty ? (image != nil ? "Take a look at this picture." : "Take a look at this.") : note]
        if let link { parts.append(link.absoluteString) }
        if let text, !text.isEmpty { parts.append("\"\"\"\n" + String(text.prefix(3500)) + "\n\"\"\"") }
        let body = parts.joined(separator: "\n\n")
        sending = true; problem = nil
        Task {
            var title: String?
            if let image {
                guard let p = WidgetStore.pairing, let jpeg = Self.jpeg(image) else { return fail("Couldn't read the picture.") }
                let id = UUID().uuidString.prefix(12).lowercased()
                guard let sealed = try? p.seal(SharedImage(id: String(id), jpeg: jpeg)),
                      await CloudStore.put(sealed, to: p.cloudName(.image)) else {
                    return fail("Pictures go through iCloud. Sign in to iCloud on this iPhone and try again.")
                }
                title = "image:\(id)"
            }
            let ok = asTask
                ? await PhoneSender.send(action: "handoff", ask: target == DeskPin.home ? nil : target, text: body, when: title)
                : await PhoneSender.send(action: "start", ask: target, text: body, title: title)
            guard ok else { return fail("Couldn't reach your Mac. Check the internet connection.") }
            let name = target == DeskPin.home ? "your Mac" : pins.first { $0.id == target }?.title ?? "your Mac"
            done = asTask ? "Handed off. A Gremlet's on it; it comes back for you to review." : "Sent. Claude is starting on \(name)."
            try? await Task.sleep(for: .seconds(1.2))
            finish()
        }
    }

    func pinLink() {
        guard let link else { return }
        sending = true; problem = nil
        Task {
            guard await PhoneSender.send(action: "pin", text: link.absoluteString, title: DeskPin.title(for: link)) else {
                return fail("Couldn't reach your Mac. Check the internet connection.")
            }
            done = "Pinned."
            try? await Task.sleep(for: .seconds(1))
            finish()
        }
    }

    private func fail(_ s: String) { problem = s; sending = false }

    /// A JPEG small enough for one iCloud record: at most 2000 px across, quality stepping down until it fits.
    static func jpeg(_ image: UIImage) -> Data? {
        var img = image
        let side = max(image.size.width, image.size.height)
        if side > 2000 {
            let s = 2000 / side
            let size = CGSize(width: image.size.width * s, height: image.size.height * s)
            img = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }
        for q in [0.8, 0.6, 0.45, 0.3] as [CGFloat] {
            if let d = img.jpegData(compressionQuality: q), d.count <= SharedImage.maxBytes { return d }
        }
        let size = CGSize(width: img.size.width / 2, height: img.size.height / 2)
        let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        return small.jpegData(compressionQuality: 0.5).flatMap { $0.count <= SharedImage.maxBytes ? $0 : nil }
    }
}

struct ShareView: View {
    @EnvironmentObject private var model: ShareModel
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            Form {
                if !model.paired {
                    Section {
                        Text("Open Gremlets and pair it with your Mac first. Then you can send anything here to Claude.")
                    }
                } else {
                    Section("Shared") { preview }
                    Section {
                        TextField(model.image != nil ? "What should Claude do with this picture?" : "What should Claude do with this?",
                                  text: $model.message, axis: .vertical)
                            .lineLimit(2...6).focused($typing)
                        Toggle("Hand to a Gremlet to fix and review", isOn: $model.asTask)
                        Picker("On", selection: $model.target) {
                            Label(model.asTask ? "The last project" : "A new chat", systemImage: "plus.bubble").tag(DeskPin.home)
                            ForEach(model.pins) { p in
                                Label(p.title, systemImage: p.kind == .project ? "folder" : "doc.richtext").tag(p.id)
                            }
                        }
                    } header: { Text("Tell Claude") } footer: {
                        Text(model.asTask ? "A Gremlet works on it in its own copy of the project and comes back with proof. Swipe right to ship."
                             : "A new Claude Code window opens on your Mac with this. Its replies show up in Gremlets.")
                    }
                    if let problem = model.problem {
                        Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    }
                    if let done = model.done {
                        Section { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                    if model.link != nil && model.image == nil {
                        Section {
                            Button { model.pinLink() } label: { Label("Just Pin This Link", systemImage: "pin") }
                                .disabled(model.sending)
                        }
                    }
                }
            }
            .navigationTitle("Send to Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.finish() } }
                if model.paired {
                    ToolbarItem(placement: .confirmationAction) {
                        if model.sending && model.done == nil && model.problem == nil { ProgressView() }
                        else { Button("Send") { model.send() }.disabled(model.sending) }
                    }
                }
            }
            .onAppear { typing = true }
        }
    }

    @ViewBuilder private var preview: some View {
        if let i = model.image {
            Image(uiImage: i).resizable().scaledToFit().frame(maxHeight: 160).clipShape(RoundedRectangle(cornerRadius: 8))
        }
        if let l = model.link {
            Label(l.host ?? l.absoluteString, systemImage: "link").lineLimit(1)
        }
        if let t = model.text {
            Text(t).font(.callout).lineLimit(5).foregroundStyle(.secondary)
        }
        if model.image == nil && model.link == nil && model.text == nil {
            Text("Nothing to send").foregroundStyle(.secondary)
        }
    }
}
