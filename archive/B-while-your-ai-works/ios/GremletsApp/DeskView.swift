import SwiftUI
import GremletsCore

/// The remote desk in the app, top to bottom: your recent chats with Claude, what you pinned, then what Claude is
/// waiting on you for, a box to give it the next task, the jobs running under `gremlet watch`, the overnight report
/// and how much of Claude's usage limit is left.
struct DeskSections: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var showFinished = false

    var body: some View { desk }

    private var desk: some View {
        VStack(alignment: .leading, spacing: 20) {
            TasksSection()
            if let b = model.desk?.brief, b.isToday(now: Date().timeIntervalSince1970) { TodayCard(brief: b) }
            OpenSessionsSection()
            RecentChats()
            ScheduledSection()
            PinnedSection()
            NudgesSection()
            GoalsSection()
            if let o = model.desk?.overnight { OvernightCard(report: o) }
            if !model.waitingAsks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Waiting on you").font(.headline)
                    ForEach(model.waitingAsks) { AskCard(item: $0) }
                }
            }
            if !model.finishedAsks.isEmpty {
                // Plain "Claude is done" notes: nothing to decide, so they stay folded until asked for.
                DisclosureGroup(isExpanded: $showFinished) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(model.finishedAsks) { AskCard(item: $0) }
                    }
                    .padding(.top, 10)
                } label: {
                    Text("Finished (\(model.finishedAsks.count))").font(.headline).foregroundStyle(.primary)
                }
            }
            TaskBox()
            if model.pcDesk != nil { TaskBox(pc: true) }
            if let jobs = model.desk?.jobs, !jobs.isEmpty { JobsList(jobs: jobs) }
            if let u = model.desk?.usage, u.fiveHour != nil { UsageRow(usage: u) }
        }
        .sheet(item: $model.review) { ReviewView(ref: $0).environmentObject(model) }
    }
}

private struct AskCard: View {
    @EnvironmentObject private var model: PhoneModel
    var item: MachineAsk
    var ask: DeskAsk { item.ask }
    @State private var reply = ""
    @State private var confirmDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(ask.title, systemImage: icon).font(.subheadline.weight(.semibold))
                Spacer()
                Text(item.pc ? "\(ask.project) · PC" : ask.project).font(.caption).foregroundStyle(.secondary)
            }
            if let d = ask.detail { DetailText(text: d, code: ask.kind == .permission) }
            Text("Asked \(SceneState.ago(ask.at))").font(.caption2).foregroundStyle(.tertiary)
            switch ask.kind {
            case .permission:
                HStack {
                    Button("Allow") { model.answer(item, "allow") }.buttonStyle(.borderedProminent)
                    if ask.canAlways == true { Button("Always Allow") { model.answer(item, "always") }.buttonStyle(.bordered) }
                    Spacer()
                    Button("Deny", role: .destructive) { model.answer(item, "deny") }.buttonStyle(.bordered)
                }
                replyField(placeholder: "Or tell it what to do instead…")
            case .choice:
                ForEach(Array((ask.options ?? []).enumerated()), id: \.offset) { i, o in
                    Button { model.answer(item, "reply", text: o) } label: {
                        Text("\(i + 1). \(o)").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
                replyField(placeholder: "Or type your own answer…")
            case .question:
                replyField(placeholder: ask.title == "Claude asks" ? "Your answer…" : "What next?")
            case .stuck:
                HStack {
                    Button("Stop It", role: .destructive) { model.answer(item, "stop") }.buttonStyle(.borderedProminent)
                    Button("Let It Keep Going") { model.answer(item, "keep") }.buttonStyle(.bordered)
                }
            case .review:
                Button { model.review = ReviewRef(ask: ask.id, pc: item.pc) } label: {
                    Label("See the changes", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                HStack {
                    Button("Commit") { model.answer(item, "commit") }.buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Discard", role: .destructive) { confirmDiscard = true }.buttonStyle(.bordered)
                }
                .confirmationDialog("Discard Claude's changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Discard (git stash)", role: .destructive) { model.answer(item, "discard") }
                } message: {
                    Text("They're put away with git stash on your \(item.pc ? "PC" : "Mac"), so `git stash pop` brings them back.")
                }
                replyField(placeholder: "Or ask for changes…")
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var icon: String {
        switch ask.kind {
        case .permission: "hand.raised.fill"
        case .question: ask.title == "Claude asks" ? "questionmark.bubble.fill" : "checkmark.bubble.fill"
        case .choice: "list.bullet.circle.fill"
        case .stuck: "arrow.triangle.2.circlepath"
        case .review: "doc.badge.ellipsis"
        }
    }

    private func replyField(placeholder: String) -> some View {
        HStack {
            TextField(placeholder, text: $reply, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
            Button { model.answer(item, "reply", text: reply); reply = "" } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                .disabled(reply.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}

/// Your recent chats with Claude, newest first: the first 8, then "Show more" for the rest. The whole section folds
/// away with the chevron (remembered between launches).
private struct RecentChats: View {
    @EnvironmentObject private var model: PhoneModel
    @AppStorage("home.chatsCollapsed") private var collapsed = false
    @State private var showAll = false
    static let first = 8

    var body: some View {
        let chats = model.chats
        let waiting = model.waitingAsks.count
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy) { collapsed.toggle() } } label: {
                HStack(spacing: 6) {
                    Text("Recent chats").font(.headline)
                    if !chats.isEmpty { Text("\(chats.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                    Spacer()
                    if waiting > 0 {
                        Label("\(waiting) waiting below", systemImage: "hand.raised.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    }
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(collapsed ? -90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "Recent chats, collapsed" : "Recent chats")
            .accessibilityHint(collapsed ? "Shows your recent chats" : "Hides your recent chats")
            if !collapsed {
                if chats.isEmpty {
                    Text("Nothing yet. Each time Claude finishes a reply in one of your chats, it shows up here, named after what you asked.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(showAll ? chats : Array(chats.prefix(Self.first))) { ChatCard(item: $0) }
                    if chats.count > Self.first {
                        Button { withAnimation(.snappy) { showAll.toggle() } } label: {
                            Label(showAll ? "Show fewer" : "Show \(chats.count - Self.first) more",
                                  systemImage: showAll ? "chevron.up" : "chevron.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

/// "Weather App · PC · asked you" under a chat's title.
struct ChatPlace: View {
    var project: String
    var pc: Bool
    var note: String?
    var body: some View {
        HStack(spacing: 5) {
            Text(project).lineLimit(1)
            if pc {
                Text("PC").font(.caption2.weight(.bold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            } else {
                Text("Mac").font(.caption2.weight(.bold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            }
            if let note { Text("· " + note).foregroundStyle(.orange) }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    /// A steady colour per project, so the same project always looks the same.
    static func tint(_ project: String) -> Color {
        let palette: [Color] = [.blue, .purple, .teal, .orange, .pink, .indigo, .green, .mint, .cyan, .brown]
        return palette[Int(DeskText.fnv(project) % UInt64(palette.count))]
    }
}

/// A Claude session's latest reply, with a box to answer it. The answer goes straight in when the session is
/// listening (it stopped and you haven't touched the computer since); otherwise it starts when the session next stops.
/// The reply box opens with "Reply" (it's already open when Claude asked you something).
struct ChatCard: View {
    @EnvironmentObject private var model: PhoneModel
    var item: MachineChat
    var chat: DeskChat { item.chat }
    @State private var reply = ""
    @State private var sent: String?
    @State private var replying = false
    @State private var whole: TranscriptRef?
    @State private var open = false
    @FocusState private var typing: Bool

    /// A steady colour per project, so the same project always looks the same.
    private var tint: Color { ChatPlace.tint(chat.project) }
    private var asking: Bool { chat.asking == true }
    private var long: Bool { chat.text.count > 320 || chat.text.components(separatedBy: "\n").count > 6 }

    var body: some View {
        let listening = model.isListening(item)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(String(chat.project.prefix(1)).uppercased())
                    .font(.subheadline.weight(.heavy)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    ChatPlace(project: chat.project, pc: item.pc, note: asking ? "asked you" : nil)
                }
                Spacer()
                Text(SceneState.ago(chat.at)).font(.caption).foregroundStyle(.tertiary)
            }
            Text(Self.styled(chat.text))
                .font(.callout)
                .lineSpacing(2)
                .lineLimit(long && !open ? 6 : nil)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if long {
                Button(open ? "Show less" : "Show all") { withAnimation(.snappy) { open.toggle() } }
                    .font(.footnote.weight(.semibold))
            }
            if let sent {
                Label(sent, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            }
            if !(replying || asking) {
                HStack(spacing: 8) {
                    Button { replying = true; typing = true } label: {
                        Label("Reply", systemImage: "arrowshape.turn.up.left.fill").font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                    if !item.pc {
                        Button { whole = TranscriptRef(session: chat.session, project: chat.project) } label: {
                            Label("Whole chat", systemImage: "text.bubble").font(.subheadline)
                        }
                        .buttonStyle(.borderless).controlSize(.small)
                    }
                    Spacer()
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(asking ? "Your answer…" : "Reply to Claude…", text: $reply, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($typing)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.quaternary))
                    Button {
                        model.queue(reply, session: chat.session, pc: item.pc)
                        sent = "Sent: \(DeskText.clip(reply, 60))"
                        reply = ""
                        typing = false
                        replying = false
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)).symbolRenderingMode(.hierarchical)
                    }
                    .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send reply")
                }
                Label(listening ? "Listening: your reply goes straight in" : "Goes in when this session next stops",
                      systemImage: listening ? "dot.radiowaves.left.and.right" : "clock")
                    .font(.caption2).foregroundStyle(listening ? .green : .secondary)
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(tint.opacity(0.8)).frame(width: 3).padding(.vertical, 18)
        }
        .onChange(of: chat.at) { _ in sent = nil; replying = false }
        .sheet(item: $whole) { TranscriptView(ref: $0).environmentObject(model) }
    }

    /// Claude's Markdown, lightly: **bold**, `code` and links show as such; list dashes become bullets.
    static func styled(_ text: String) -> AttributedString {
        let bullets = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- ") || t.hasPrefix("* ") { return "•  " + t.dropFirst(2) }
            if t.hasPrefix("#") { return "**" + t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) + "**" }
            return String(line)
        }.joined(separator: "\n")
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: bullets, options: opts)) ?? AttributedString(text)
    }
}

/// What Claude said or wants to run. Long messages start folded (at 10 lines, or `foldAt`); "Show all" opens the
/// whole text.
private struct DetailText: View {
    var text: String
    var code: Bool
    var foldAt = 10
    @State private var open = false

    private var long: Bool { text.count > foldAt * 60 || text.components(separatedBy: "\n").count > foldAt }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(code ? .system(.footnote, design: .monospaced) : .callout)
                .lineLimit(long && !open ? foldAt : nil)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if long {
                Button(open ? "Show less" : "Show all") { withAnimation { open.toggle() } }
                    .font(.footnote.weight(.semibold))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// "Give Claude a task": it starts the moment that session stops (right away if it's sitting at a stop).
private struct TaskBox: View {
    @EnvironmentObject private var model: PhoneModel
    var pc = false
    @State private var text = ""
    @State private var target = ""

    var body: some View {
        let desk = pc ? model.pcDesk : model.desk
        let sessions = (desk?.sessions ?? [:]).sorted { $0.key < $1.key }
        VStack(alignment: .leading, spacing: 8) {
            Text(pc ? "Give Claude a task on your PC" : "Give Claude a task").font(.headline)
            Text(sessions.isEmpty ? "Claude isn't running on the \(pc ? "PC" : "Mac") right now. A task you queue starts in the next session that stops."
                                  : "It starts as soon as Claude finishes what it's doing. Or ask Siri: “Give Gremlets a task.”")
                .font(.subheadline).foregroundStyle(.secondary)
            TextField("Run the tests and fix what fails…", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
            HStack {
                if !sessions.isEmpty {
                    Picker("For", selection: $target) {
                        Text("Whichever finishes first").tag("")
                        ForEach(sessions, id: \.key) { id, project in
                            Text(project + ((desk?.listening.contains(id) ?? false) ? " (ready)" : "")).tag(id)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Spacer()
                Button("Send") { model.queue(text, session: target.isEmpty ? nil : target, pc: pc); text = "" }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ForEach(desk?.queue ?? [], id: \.id) { q in
                HStack(alignment: .top) {
                    Image(systemName: "clock").foregroundStyle(.secondary)
                    Text(q.text).font(.callout).lineLimit(3)
                    Spacer()
                    Button(role: .destructive) { model.unqueue(q, pc: pc) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                }
            }
            if !sessions.isEmpty {
                DisclosureGroup("Stop a session") {
                    ForEach(sessions, id: \.key) { id, project in
                        HStack {
                            Text(project)
                            Spacer()
                            Button("Stop", role: .destructive) { model.stop(session: id, pc: pc) }.buttonStyle(.bordered)
                        }
                    }
                }
                .font(.subheadline)
            }
        }
    }
}

private struct JobsList: View {
    var jobs: [DeskJob]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Jobs").font(.headline)
            ForEach(jobs.reversed(), id: \.id) { j in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: j.state == .running ? "hammer.fill" : (j.state == .done ? "checkmark.circle.fill" : "xmark.octagon.fill"))
                            .foregroundStyle(j.state == .failed ? .red : (j.state == .done ? .green : .orange))
                        Text(j.name).font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer()
                        if j.state == .running {
                            Text(Date(timeIntervalSince1970: j.started), style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        } else {
                            Text(DeskText.duration(j.seconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if j.state == .running, let p = j.pct { ProgressView(value: Double(p), total: 100) }
                    if let t = j.tail {
                        Text(t).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).lineLimit(4)
                    }
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Text("Follow any long command from the Mac's Terminal: gremlet watch npm run build")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }
}

private struct OvernightCard: View {
    var report: DeskOvernight
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Overnight", systemImage: "moon.stars.fill").font(.headline).foregroundStyle(.white)
            Text(report.headline).font(.title3.weight(.semibold)).foregroundStyle(.white)
            ForEach(report.lines, id: \.self) { l in
                Text(l).font(.callout).foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.30), Color(red: 0.32, green: 0.22, blue: 0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct UsageRow: View {
    var usage: DeskUsage
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Claude's limit").font(.headline)
            if let f = usage.fiveHour {
                ProgressView(value: min(f, 100), total: 100) {
                    HStack {
                        Text("5-hour window: \(Int(f))% used")
                        Spacer()
                        if let r = usage.fiveHourResets { Text("resets \(Date(timeIntervalSince1970: r), style: .time)") }
                    }
                    .font(.caption)
                }
                .tint(f >= 80 ? .red : (f >= 60 ? .orange : .green))
            }
            if let w = usage.week {
                Text("This week: \(Int(w))% used").font(.caption).foregroundStyle(.secondary)
            }
            if let out = usage.runsOutAt {
                Label("At this pace it runs out around \(Date(timeIntervalSince1970: out).formatted(date: .omitted, time: .shortened)).", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
