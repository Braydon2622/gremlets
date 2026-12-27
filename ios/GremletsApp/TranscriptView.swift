import SwiftUI
import GremletsCore

/// A whole Claude conversation: what you asked, what Claude said and ran, the files it changed, and the diff.
/// The Mac reads it from the session's transcript when you open this, and sends it sealed through iCloud.
struct TranscriptView: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    var ref: TranscriptRef
    /// Goes to the main chat with this one's name filled in.
    var tell: (() -> Void)?
    @State private var transcript: DeskTranscript?
    @State private var problem: String?
    @State private var loading = true
    @State private var tab = Tab.chat
    @State private var showTools = true

    enum Tab: String, CaseIterable { case chat = "Chat", files = "Files", diff = "Diff" }

    var body: some View {
        NavigationStack {
            Group {
                if let t = transcript {
                    VStack(spacing: 0) {
                        Picker("Show", selection: $tab) {
                            ForEach(ref.board ? [.chat, .files] : Tab.allCases, id: \.self) { Text(label($0, t)).tag($0) }
                        }
                        .pickerStyle(.segmented).padding([.horizontal, .top])
                        switch tab {
                        case .chat: chat(t)
                        case .files: files(t)
                        case .diff: diff(t)
                        }
                    }
                } else if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Asking your Mac for the conversation…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("Couldn't get it", systemImage: "icloud.slash")
                    } description: {
                        Text(problem ?? "Try again in a moment.")
                    } actions: {
                        Button("Try Again") { Task { await load() } }
                    }
                }
            }
            .navigationTitle(ref.board ? ref.project : transcript?.project ?? ref.project)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if let tell { ToolbarItem(placement: .bottomBar) { Button("Tell It Something", systemImage: "text.bubble") { dismiss(); tell() }.labelStyle(.titleAndIcon) } }
                if tab == .chat, transcript != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showTools.toggle() } label: {
                            Image(systemName: showTools ? "hammer.fill" : "hammer")
                        }
                        .accessibilityLabel(showTools ? "Hide what Claude ran" : "Show what Claude ran")
                    }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true; problem = nil
        let (t, p) = await model.transcript(ref.session, board: ref.board)
        transcript = t; problem = p; loading = false
    }

    private func label(_ tab: Tab, _ t: DeskTranscript) -> String {
        switch tab {
        case .chat: "Chat"
        case .files: t.files.isEmpty ? "Files" : "Files (\(t.files.count))"
        case .diff: "Diff"
        }
    }

    // MARK: Chat

    private func chat(_ t: DeskTranscript) -> some View {
        let entries = showTools ? t.entries : t.entries.filter { $0.role != .tool }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if t.skipped > 0 {
                        Text("\(t.skipped) earlier messages are on your Mac.").font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(Array(entries.enumerated()), id: \.offset) { i, e in
                        EntryRow(entry: e).id(i)
                    }
                }
                .padding()
            }
            .onAppear { proxy.scrollTo(entries.count - 1, anchor: .bottom) }
        }
    }

    // MARK: Files

    private func files(_ t: DeskTranscript) -> some View {
        Group {
            if t.files.isEmpty {
                ContentUnavailableView("No files changed", systemImage: "doc", description: Text("Claude didn't edit or write any files in this conversation."))
            } else {
                List(t.files.reversed(), id: \.self) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((f as NSString).lastPathComponent).font(.body.weight(.semibold))
                        let dir = (f as NSString).deletingLastPathComponent
                        if !dir.isEmpty { Text(dir).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head) }
                    }
                    .contextMenu { Button("Copy Path", systemImage: "doc.on.doc") { UIPasteboard.general.string = f } }
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: Diff

    private func diff(_ t: DeskTranscript) -> some View {
        Group {
            if let d = t.diff, !d.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Text("Everything not yet committed in \(t.project), right now.").font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(DeskReview.split(d).enumerated()), id: \.offset) { _, f in
                            FileDiff(path: f.path, lines: f.lines, file: nil)
                        }
                    }
                    .padding()
                }
            } else {
                ContentUnavailableView("Nothing uncommitted", systemImage: "checkmark.circle",
                                       description: Text("The project has no changes since its last commit, or it isn't a git repository."))
            }
        }
    }
}

private struct EntryRow: View {
    var entry: DeskTranscript.Entry
    @State private var open = false

    var body: some View {
        switch entry.role {
        case .you:
            HStack {
                Spacer(minLength: 40)
                Text(entry.text).textSelection(.enabled)
                    .padding(10)
                    .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        case .claude:
            VStack(alignment: .leading, spacing: 4) {
                Text(markdown(open || entry.text.count < 900 ? entry.text : String(entry.text.prefix(900)) + "…"))
                    .textSelection(.enabled)
                if entry.text.count >= 900 {
                    Button(open ? "Show less" : "Show all") { open.toggle() }.font(.caption.weight(.semibold))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        case .tool:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: icon).font(.caption2).foregroundStyle(.secondary).frame(width: 14)
                Text(entry.tool ?? "Tool").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(entry.text).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(open ? nil : 2)
                    .onTapGesture { open.toggle() }
            }
            .padding(.horizontal, 6)
        }
    }

    private var icon: String {
        switch entry.tool {
        case "Bash": "terminal"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "pencil"
        case "Read": "doc.text"
        case "Grep", "Glob": "magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        case "Task", "Agent": "person.2"
        default: "wrench"
        }
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
