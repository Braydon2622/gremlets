import SwiftUI
import GremletsCore

/// "Claude Code": the sessions open on the Mac and the PC right now, named after what you asked. A tap opens the
/// latest reply with a box to answer it.
struct OpenSessionsSection: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var open: MachineChat?

    var body: some View {
        let sessions = model.openSessions
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Claude Code").font(.headline)
                if !sessions.isEmpty { Text("\(sessions.count) open").font(.subheadline).foregroundStyle(.secondary) }
            }
            if sessions.isEmpty {
                Text("No sessions open right now. When Claude Code is running on your Mac or PC, it shows up here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(sessions.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Divider().padding(.leading, 52) }
                        Button { open = s.chat } label: { row(s) }
                            .buttonStyle(.plain)
                            .disabled(s.chat == nil)
                    }
                }
                .padding(.vertical, 4)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .sheet(item: $open) { c in
            NavigationStack {
                ScrollView { ChatCard(item: c).padding() }
                    .navigationTitle(c.chat.title).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { open = nil } } }
            }
            .environmentObject(model)
            .presentationDetents([.medium, .large])
        }
    }

    private func row(_ s: OpenSession) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ChatPlace.tint(s.project).gradient)
                Image(systemName: "terminal.fill").font(.footnote.weight(.bold)).foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                ChatPlace(project: s.project, pc: s.pc)
            }
            Spacer(minLength: 8)
            status(s)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func status(_ s: OpenSession) -> some View {
        if s.listening {
            pill("Your turn", .green)
        } else if let c = s.chat, Date().timeIntervalSince1970 - c.chat.at < 90 {
            pill("Just replied", .blue)
        } else if s.chat == nil {
            pill("Working", .purple)
        } else {
            Text(SceneState.ago(s.chat?.chat.at ?? 0)).font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func pill(_ text: String, _ c: Color) -> some View {
        Text(text).font(.caption2.weight(.bold)).foregroundStyle(c)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(c.opacity(0.14), in: Capsule())
    }
}

/// One scheduled task (the same prompt run again and again): what it is, how often it ran, its latest result, and
/// the earlier results folded away.
struct ScheduledRunCard: View {
    var run: ScheduledRun
    @State private var expanded = false

    var body: some View {
        let latest = run.latest
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ChatPlace.tint(latest.chat.project).gradient)
                    Image(systemName: "clock.arrow.circlepath").font(.footnote.weight(.bold)).foregroundStyle(.white)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(latest.chat.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    ChatPlace(project: latest.chat.project, pc: latest.pc)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(SceneState.ago(latest.chat.at)).font(.caption).foregroundStyle(.tertiary)
                    if let every = Self.every(run.runs.map(\.chat.at)) {
                        Text(every).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
            }
            Text(ChatCard.styled(latest.chat.text)).font(.callout)
                .lineLimit(expanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if run.runs.count > 1 || latest.chat.text.count > 160 {
                Button(expanded ? "Show less" : "Show all and \(run.runs.count - 1) earlier run\(run.runs.count == 2 ? "" : "s")") {
                    withAnimation(.snappy) { expanded.toggle() }
                }
                .font(.footnote.weight(.semibold))
            }
            if expanded {
                ForEach(run.runs.dropFirst()) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SceneState.ago(r.chat.at)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text(ChatCard.styled(r.chat.text)).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 2) }
                }
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// "Every hour", "Every day"… from the gaps between runs.
    static func every(_ ats: [Double]) -> String? {
        let s = ats.sorted()
        guard s.count > 1 else { return nil }
        let gaps = zip(s.dropFirst(), s).map { $0 - $1 }.sorted()
        let g = gaps[gaps.count / 2]
        switch g {
        case ..<(20 * 60): return "Every few minutes"
        case ..<(45 * 60): return "Every \(Int((g / 60 / 5).rounded()) * 5) min"
        case ..<(90 * 60): return "Every hour"
        case ..<(20 * 3600): return "Every \(Int((g / 3600).rounded())) hours"
        case ..<(36 * 3600): return "Every day"
        default: return "\(s.count) runs"
        }
    }
}
