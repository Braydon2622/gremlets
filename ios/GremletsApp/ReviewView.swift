import SwiftUI
import GremletsCore

/// Claude's changes, before they ship: the files, the diff file by file, whether the tests passed, and Commit /
/// Ask for changes / Discard. The diff comes from the computer's reviews record on CloudKit.
struct ReviewView: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    var ref: ReviewRef
    @State private var review: DeskReview?
    @State private var loading = true
    @State private var reply = ""
    @State private var confirmDiscard = false

    private var item: MachineAsk? { model.openAsks.first { $0.ask.id == ref.ask } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let r = review {
                        header(r)
                        ForEach(Array(r.perFile.enumerated()), id: \.offset) { _, f in
                            FileDiff(path: f.path, lines: f.lines, file: r.files.first { $0.path == f.path })
                        }
                        if r.truncated {
                            Text("The diff is cut short here; the rest is on your \(ref.pc ? "PC" : "Mac").").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if loading {
                        ProgressView("Getting the changes…").frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        ContentUnavailableView("No diff here", systemImage: "icloud.slash",
                                               description: Text("The changes are only sent through iCloud. You can still commit or discard from here."))
                    }
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom) { if item != nil { actions } }
            .navigationTitle(review?.project ?? "Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        if model.demo { review = Demo.review; loading = false; return }
        for _ in 0..<3 {
            if let r = await WidgetStore.fetchReviews(pc: ref.pc)?.review(ref.ask) { review = r; break }
            try? await Task.sleep(for: .seconds(2))
        }
        loading = false
    }

    private func header(_ r: DeskReview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("+\(r.added)").foregroundStyle(.green)
                Text("−\(r.removed)").foregroundStyle(.red)
                Text("\(r.files.count) file\(r.files.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                if let b = r.branch, !b.isEmpty { Label(b, systemImage: "arrow.triangle.branch").foregroundStyle(.secondary) }
            }
            .font(.subheadline.monospacedDigit().weight(.medium))
            if let t = r.tests {
                Label(t == "passed" ? "Tests passed" : "Tests failed", systemImage: t == "passed" ? "checkmark.seal.fill" : "xmark.seal.fill")
                    .foregroundStyle(t == "passed" ? .green : .red).font(.subheadline.weight(.semibold))
                if let c = r.testCommand { Text(c).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary) }
            } else {
                Label("No tests run this time", systemImage: "questionmark.circle").foregroundStyle(.secondary).font(.subheadline)
            }
            if let s = r.summary, !s.isEmpty {
                Text(s).font(.callout).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Ask for changes…", text: $reply, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...3)
                Button { if let i = item { model.answer(i, "reply", text: reply); dismiss() } } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(reply.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack {
                Button { if let i = item { model.answer(i, "commit"); dismiss() } } label: {
                    Label("Commit", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button(role: .destructive) { confirmDiscard = true } label: {
                    Label("Discard", systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.bar)
        .confirmationDialog("Discard Claude's changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard (git stash)", role: .destructive) { if let i = item { model.answer(i, "discard"); dismiss() } }
        } message: {
            Text("They're put away with git stash, so `git stash pop` brings them back.")
        }
    }
}

/// One file's part of the diff, collapsed past 80 lines.
private struct FileDiff: View {
    var path: String
    var lines: [Substring]
    var file: DeskReview.File?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(file?.status ?? "M").font(.caption.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 20, height: 20).background(color, in: RoundedRectangle(cornerRadius: 4))
                Text(path).font(.system(.footnote, design: .monospaced).weight(.semibold)).lineLimit(2).truncationMode(.head)
                Spacer()
                if let f = file { Text("+\(f.added) −\(f.removed)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            .padding(8)
            let shown = expanded ? lines[...] : lines.prefix(80)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, l in
                        Text(l.isEmpty ? " " : String(l))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(l.hasPrefix("@@") ? Color.blue : .primary)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(l.hasPrefix("+") && !l.hasPrefix("+++") ? Color.green.opacity(0.15)
                                        : (l.hasPrefix("-") && !l.hasPrefix("---") ? Color.red.opacity(0.15) : .clear))
                    }
                }
            }
            if lines.count > 80 && !expanded {
                Button("Show all \(lines.count) lines") { expanded = true }.font(.caption).padding(8)
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var color: Color {
        switch file?.status {
        case "A": .green
        case "D": .red
        case "R": .purple
        default: .orange
        }
    }
}
