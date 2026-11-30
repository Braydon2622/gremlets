import SwiftUI
import GremletsCore

/// The remote desk in the app: what Claude is waiting on you for, a box to give it the next task, the jobs running
/// under `gremlet watch`, the overnight report and how much of Claude's usage limit is left.
struct DeskSections: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var showFinished = false

    var body: some View { desk }

    private var desk: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let o = model.desk?.overnight { OvernightCard(report: o) }
            if !model.waitingAsks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Waiting on you").font(.headline)
                    ForEach(model.waitingAsks) { AskCard(item: $0) }
                }
            }
            if !model.chats.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recent chats").font(.headline)
                    ForEach(model.chats) { ChatCard(item: $0) }
                }
            } else if model.waitingAsks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recent chats").font(.headline)
                    Text("Nothing yet. Each time Claude finishes a reply on your computer, it shows up here so you can answer it.")
                        .font(.subheadline).foregroundStyle(.secondary)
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

/// A Claude session's latest reply, with a box to answer it. The answer goes straight in when the session is
/// listening (it stopped and you haven't touched the computer since); otherwise it starts when the session next stops.
private struct ChatCard: View {
    @EnvironmentObject private var model: PhoneModel
    var item: MachineChat
    var chat: DeskChat { item.chat }
    @State private var reply = ""
    @State private var sent: String?
    @FocusState private var typing: Bool

    var body: some View {
        let listening = model.isListening(item)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(item.pc ? "\(chat.project) · PC" : chat.project,
                      systemImage: chat.asking == true ? "questionmark.bubble.fill" : "bubble.left.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(SceneState.ago(chat.at)).font(.caption).foregroundStyle(.secondary)
            }
            DetailText(text: chat.text, code: false)
            Label(listening ? "Listening. Your reply goes straight in." : "Your reply starts when this session next stops.",
                  systemImage: listening ? "dot.radiowaves.left.and.right" : "clock")
                .font(.caption).foregroundStyle(listening ? .green : .secondary)
            if let sent {
                Label(sent, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                TextField(chat.asking == true ? "Your answer…" : "Reply to Claude…", text: $reply, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .focused($typing)
                Button {
                    model.queue(reply, session: chat.session, pc: item.pc)
                    sent = "Sent: \(DeskText.clip(reply, 60))"
                    reply = ""
                    typing = false
                } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onChange(of: chat.at) { sent = nil }
    }
}

/// What Claude said or wants to run. Long messages start folded at 10 lines; "Show all" opens the whole text.
private struct DetailText: View {
    var text: String
    var code: Bool
    @State private var open = false

    private var long: Bool { text.count > 600 || text.components(separatedBy: "\n").count > 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(code ? .system(.footnote, design: .monospaced) : .callout)
                .lineLimit(long && !open ? 10 : nil)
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
