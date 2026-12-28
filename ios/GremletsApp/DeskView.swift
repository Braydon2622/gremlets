import SwiftUI
import GremletsCore

/// The remote desk in the app, top to bottom: what Claude needs you to approve or answer, anything urgent, your
/// reminders, the computers on your network, your recent chats, a box to give Claude the next task, what you pinned
/// and scheduled, the jobs running under `gremlet watch`, the overnight report and how much of Claude's limit is left.
struct DeskSections: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var showFinished = false

    var body: some View { desk }

    private var desk: some View {
        VStack(alignment: .leading, spacing: 22) {
            NeedsYouSection()
            HeadsUpSection()
            if let b = model.desk?.brief, b.isToday(now: Date().timeIntervalSince1970) { TodayCard(brief: b) }
            NudgesSection()
            NetworkSection()
            RecentChats()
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
            PinnedSection()
            ScheduledSection()
            if let o = model.desk?.overnight { OvernightCard(report: o) }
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
    @AppStorage("home.chatsSort") private var sort = ChatSort.recent
    @State private var showAll = false
    static let first = 8

    enum ChatSort: String, CaseIterable { case recent, tokens }

    var body: some View {
        let chats = sort == .tokens
            ? model.chats.sorted { ($0.chat.tokens ?? 0, $0.chat.at) > ($1.chat.tokens ?? 0, $1.chat.at) }
            : model.chats
        let waiting = model.waitingAsks.count
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy) { collapsed.toggle() } } label: {
                HStack(spacing: 6) {
                    Text("Recent chats").font(.headline)
                    if !chats.isEmpty { Text("\(chats.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                    Spacer()
                    if waiting > 0 {
                        Label("\(waiting) waiting above", systemImage: "hand.raised.fill")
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
                if chats.count > 1 {
                    Picker("Sort chats", selection: $sort) {
                        Text("Recent").tag(ChatSort.recent)
                        Text("Most tokens").tag(ChatSort.tokens)
                    }
                    .pickerStyle(.segmented)
                }
                if chats.isEmpty {
                    Text("Nothing yet. Each time Claude finishes a reply on your computer, it shows up here so you can answer it.")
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

/// A Claude session's latest reply, with a box to answer it. The answer goes straight in when the session is
/// listening (it stopped and you haven't touched the computer since); otherwise it starts when the session next stops.
/// The reply box opens with "Reply" (it's already open when Claude asked you something).
private struct ChatCard: View {
    @EnvironmentObject private var model: PhoneModel
    var item: MachineChat
    var chat: DeskChat { item.chat }
    @State private var reply = ""
    @State private var sent: String?
    @State private var replying = false
    @State private var whole: TranscriptRef?
    @FocusState private var typing: Bool

    var body: some View {
        let listening = model.isListening(item)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(chat.title, systemImage: chat.asking == true ? "questionmark.bubble.fill" : "bubble.left.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer()
                Text(SceneState.ago(chat.at)).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Label(chat.title == chat.project ? (item.pc ? "On your PC" : "On your Mac") : "\(chat.project) · \(item.pc ? "PC" : "Mac")",
                      systemImage: item.pc ? "pc" : "desktopcomputer")
                    .labelStyle(.titleAndIcon)
                Spacer()
                if let t = chat.tokens, t > 0 {
                    Label("\(flexNumber(t)) tokens", systemImage: "bolt.fill").labelStyle(.titleAndIcon)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            DetailText(text: chat.text, code: false, foldAt: 4)
            if let sent {
                Label(sent, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.secondary)
            }
            if !(replying || chat.asking == true) {
                HStack {
                    Button { replying = true; typing = true } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                    Spacer()
                    if !item.pc {
                        Button { whole = TranscriptRef(session: chat.session, project: chat.project) } label: {
                            Label("Whole chat", systemImage: "text.bubble")
                        }
                    }
                }
                .font(.subheadline.weight(.semibold))
            } else {
            Label(listening ? "Listening. Your reply goes straight in." : "Your reply starts when this session next stops.",
                  systemImage: listening ? "dot.radiowaves.left.and.right" : "clock")
                .font(.caption).foregroundStyle(listening ? .green : .secondary)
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
                    .accessibilityLabel("Send reply")
            }
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onChange(of: chat.at) { sent = nil; replying = false }
        .sheet(item: $whole) { TranscriptView(ref: $0).environmentObject(model) }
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

// MARK: - The top of the Claude tab: what needs you, what's urgent, and your computers

/// Approvals and questions from Claude on every computer, oldest first. Always shown, so "nothing needs you" is an
/// answer too.
struct NeedsYouSection: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        let asks = model.waitingAsks
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Needs you", systemImage: asks.isEmpty ? "checkmark.seal.fill" : "hand.raised.fill")
                    .font(.headline).foregroundStyle(asks.isEmpty ? Color.green : Color.orange)
                Spacer()
                if !asks.isEmpty {
                    Text("\(asks.count)").font(.subheadline.weight(.heavy).monospacedDigit())
                        .padding(.horizontal, 9).padding(.vertical, 2)
                        .background(Color.orange, in: Capsule()).foregroundStyle(.white)
                }
            }
            if asks.isEmpty {
                Text(model.devices.contains { $0.kind != .phone && $0.working }
                     ? "Nothing to approve. Claude is working; anything it needs from you shows up here and on your Lock Screen."
                     : "Nothing to approve. When Claude asks for permission or has a question, it shows up here and on your Lock Screen.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(asks) { AskCard(item: $0) }
            }
        }
    }
}

/// One thing that wants your attention soon.
struct HeadsUpItem: Identifiable {
    var id: String
    var icon: String
    var tint: Color
    var title: String
    var detail: String?
}

extension PhoneModel {
    /// The online window: every computer checks in at least every 30 minutes while Gremlets runs on it.
    static let onlineWindow: Double = 40 * 60

    /// Urgent things, worst first: Claude's limit, failed jobs, a computer that went quiet mid-work, reminders that
    /// went off, and alerts that can't reach you.
    var headsUp: [HeadsUpItem] {
        let now = Date().timeIntervalSince1970
        var out: [HeadsUpItem] = []
        if let u = desk?.usage, now - u.at < 6 * 3600 {
            if let f = u.fiveHour, f >= 80 {
                let resets = u.fiveHourResets.map { "Resets at \(Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened))." }
                out.append(.init(id: "limit5", icon: "gauge.with.needle.fill", tint: f >= 95 ? .red : .orange,
                                 title: "Claude's 5-hour limit is \(Int(f))% used", detail: resets))
            } else if let r = u.runsOutAt, r > now {
                out.append(.init(id: "pace", icon: "gauge.with.needle", tint: .orange,
                                 title: "At this pace Claude's limit runs out around \(Date(timeIntervalSince1970: r).formatted(date: .omitted, time: .shortened))"))
            }
            if let w = u.week, w >= 85 {
                out.append(.init(id: "limitW", icon: "calendar.badge.exclamationmark", tint: .orange, title: "This week's limit is \(Int(w))% used",
                                 detail: u.weekResets.map { "Resets \(Date(timeIntervalSince1970: $0).formatted(.dateTime.weekday(.wide).hour().minute()))." }))
            }
        }
        for j in (desk?.jobs ?? []) where j.state == .failed && now - (j.ended ?? j.started) < 12 * 3600 {
            out.append(.init(id: "job-\(j.id)", icon: "xmark.octagon.fill", tint: .red, title: "\(j.name) failed",
                             detail: j.tail.map { DeskText.clip($0, 140) }))
        }
        for d in devices where d.kind != .phone && !d.online && d.sessions > 0 {
            out.append(.init(id: "quiet-\(d.id)", icon: "wifi.slash", tint: .orange, title: "\(d.name) went quiet while Claude was working",
                             detail: d.seen.map { "Last heard from \(SceneState.ago($0)). It may be asleep, offline, or Gremlets was closed." }))
        }
        let keeper = NudgeKeeper.shared
        for n in keeper.all where keeper.fired.contains(n.id) || (n.trigger == .time && (n.at ?? .infinity) <= now) {
            out.append(.init(id: "nudge-\(n.id)", icon: "bell.badge.fill", tint: .purple, title: n.text,
                             detail: n.detail ?? n.line(now: now)))
        }
        if !demo, pairing != nil {
            if alerts == .denied {
                out.append(.init(id: "alertsOff", icon: "bell.slash.fill", tint: .red, title: "Notifications are off",
                                 detail: "Claude's approvals can't reach your Lock Screen. Turn them on under Alerts below."))
            }
        }
        return out
    }

    /// Every computer on your network, then this iPhone. A computer is "on" when it checked in within the last 40
    /// minutes (Gremlets sends AI stats at least every 30, the Mac's desk and widget more often).
    var devices: [NetworkDevice] {
        let now = Date().timeIntervalSince1970
        let macSeen = max(desk?.at ?? 0, snapshot?.at ?? 0)
        let pcSeen = pcDesk?.at ?? 0
        let macSessions = desk?.sessions.count ?? snapshot?.sessions.filter { $0.state != .done }.count ?? 0
        let pcSessions = pcDesk?.sessions.count ?? 0
        var out: [NetworkDevice] = []
        var macTaken = false, pcTaken = false
        for c in ai.computers.sorted(by: { $0.at > $1.at }) {
            let pc = c.model.lowercased().contains("windows")
            var seen = c.at.timeIntervalSince1970
            var sessions = 0
            if pc, !pcTaken, pcSeen > 0 { pcTaken = true; seen = max(seen, pcSeen); sessions = pcSessions }
            if !pc, !macTaken, macSeen > 0 { macTaken = true; seen = max(seen, macSeen); sessions = macSessions }
            out.append(NetworkDevice(id: c.id, name: c.name, kind: pc ? .pc : .mac, model: c.model, seen: seen, sessions: sessions,
                                     tokensToday: c.aiTokensToday, now: now))
        }
        if !macTaken, macSeen > 0 {
            out.append(NetworkDevice(id: "mac", name: "Your Mac", kind: .mac, model: nil, seen: macSeen, sessions: macSessions, tokensToday: nil, now: now))
        }
        if !pcTaken, pcSeen > 0 {
            out.append(NetworkDevice(id: "pc", name: "Your PC", kind: .pc, model: nil, seen: pcSeen, sessions: pcSessions, tokensToday: nil, now: now))
        }
        for i in out.indices { out[i].link = link }
        out.append(NetworkDevice(id: "phone", name: UIDevice.current.name == "iPhone" ? "This iPhone" : UIDevice.current.name,
                                 kind: .phone, model: nil, seen: now, sessions: 0, tokensToday: nil, now: now))
        return out
    }
}

/// A computer (or this phone) on your Gremlets network.
struct NetworkDevice: Identifiable {
    enum Kind { case mac, pc, phone }
    var id: String
    var name: String
    var kind: Kind
    var model: String?
    var seen: Double?
    /// Claude Code sessions open on it, as of its last check-in.
    var sessions: Int
    var tokensToday: Int?
    var now: Double
    /// This iPhone is still asking, or got no answer: what it shows is only the last thing it heard.
    var link = PhoneModel.Link.fine

    var online: Bool { kind == .phone || (seen.map { now - $0 < PhoneModel.onlineWindow } ?? false) }
    var working: Bool { online && sessions > 0 }

    var icon: String {
        switch kind {
        case .phone: "iphone"
        case .pc: "pc"
        case .mac: (model ?? "").localizedCaseInsensitiveContains("book") ? "laptopcomputer" : "desktopcomputer"
        }
    }

    var status: String {
        if kind == .phone { return "On · you're holding it" }
        guard let s = seen else { return "Not heard from yet" }
        if !online {
            switch link {
            case .checking: return "Checking… last heard \(SceneState.ago(s))"
            case .lost: return "Can't tell: this iPhone can't reach iCloud. Last heard \(SceneState.ago(s))"
            case .fine: return "Not heard from since \(SceneState.ago(s)). If it's on, link it again."
            }
        }
        var parts = ["On"]
        parts.append(sessions > 0 ? "Claude working in \(sessions) session\(sessions == 1 ? "" : "s")" : "Claude idle")
        if let t = tokensToday, t > 0 { parts.append("\(flexNumber(t)) tokens today") }
        return parts.joined(separator: " · ")
    }
}

/// Urgent things first, then your reminders (Claude's and yours) and today's briefing.
struct HeadsUpSection: View {
    @EnvironmentObject private var model: PhoneModel
    @ObservedObject private var keeper = NudgeKeeper.shared

    var body: some View {
        let items = model.headsUp
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Heads-up", systemImage: items.isEmpty ? "bell" : "bell.badge.fill")
                    .font(.headline).foregroundStyle(items.isEmpty ? Color.secondary : Color.red)
                Spacer()
                if !items.isEmpty { Text("\(items.count)").font(.subheadline.weight(.heavy).monospacedDigit()).foregroundStyle(.red) }
            }
            if items.isEmpty {
                Text("Nothing urgent. Claude's limits, failed jobs, a computer dropping off mid-task and reminders that go off show up here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(items) { i in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: i.icon).font(.title3).foregroundStyle(i.tint).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i.title).font(.subheadline.weight(.semibold))
                            if let d = i.detail { Text(d).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(i.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }
}

/// Every computer linked to this iPhone, on or off, and how to add another.
struct NetworkSection: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        let devices = model.devices
        let computers = devices.filter { $0.kind != .phone }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Your network", systemImage: "point.3.connected.trianglepath.dotted").font(.headline)
                Spacer()
                Text(computers.isEmpty ? "No computers yet"
                     : "\(computers.filter(\.online).count) of \(computers.count) computer\(computers.count == 1 ? "" : "s") on")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach(devices) { d in
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: d.icon).font(.title3).frame(width: 34, height: 34)
                            .foregroundStyle(d.online ? Color.primary : Color.secondary)
                        Circle().fill(d.working ? Color.orange : (d.online ? Color.green : Color.gray.opacity(0.6)))
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(d.status).font(.caption).foregroundStyle(d.online ? .secondary : .tertiary).lineLimit(3)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
            if let p = model.pairing, !model.demo { AddComputerButton(code: p.code) }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
