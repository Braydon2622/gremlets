import SwiftUI
import GremletsCore

// The team's pages in the Agents window: talking to an agent, rooms, playbooks, lessons, project copies and what's
// running. TeamModel.swift does the work.

private let column: CGFloat = 720

/// Text an agent wrote: headings, lists and code, without the marks.
struct Words: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(text.components(separatedBy: "```").enumerated()), id: \.offset) { i, part in
                if i % 2 == 1 {
                    let code = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(String(code.count > 1 ? code[1] : code[0]).trimmingCharacters(in: .newlines)).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).padding(10)
                    }.background(RoundedRectangle(cornerRadius: 9).fill(Color.ink.opacity(0.055)))
                } else {
                    let t = part.trimmingCharacters(in: .newlines)
                    if !t.isEmpty { Text(Self.plain(t)).font(rounded(13.5)).lineSpacing(2.5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
    }
    static func plain(_ s: String) -> AttributedString {
        let t = s.components(separatedBy: "\n").map { l -> String in
            let x = l.drop { $0 == " " }, pad = String(l.prefix(l.count - x.count))
            if x.hasPrefix("#") { let h = x.drop { $0 == "#" || $0 == " " }; return h.isEmpty ? "" : "**\(h.replacingOccurrences(of: "**", with: ""))**" }
            if x.hasPrefix("- ") || x.hasPrefix("* ") { return pad + "•  " + x.dropFirst(2) }
            return l
        }.joined(separator: "\n")
        return (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// Something an agent wants to do, or asks, with your buttons.
struct AskCard: View {
    @ObservedObject var team: TeamModel
    let key: String
    let ask: LiveAsk
    /// In the side panel: what you'd rather goes under the buttons.
    var narrow = false
    /// On the hub: buttons you can't miss, on the card that's already there.
    var big = false
    @State private var picks: [String: Set<String>] = [:]
    @State private var own = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ask.title).font(rounded(big ? 16 : 14, .semibold)).fixedSize(horizontal: false, vertical: true)
            if ask.questions.isEmpty {
                if let p = ask.picture, let i = NSImage(contentsOfFile: p) {
                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: p)) } label: { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: narrow ? 260 : 460, maxHeight: narrow ? 170 : 300, alignment: .leading).clipShape(RoundedRectangle(cornerRadius: 10)) }
                        .buttonStyle(.plain).help("Open it").accessibilityLabel("Picture: \((p as NSString).lastPathComponent)")
                }
                if let d = ask.detail {
                    ScrollView { Group { if ask.tool == "ExitPlanMode" { Words(text: d) } else { Text(d).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled) } }.frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: narrow ? 130 : 240).fixedSize(horizontal: false, vertical: true)
                }
                if big {
                    HStack(spacing: 8) {
                        Button(ask.tool == "ExitPlanMode" ? "Yes, go ahead" : "Yes, this once") { team.allow(key, ask) }.buttonStyle(Big(primary: true, height: 44))
                        Button("No") { team.deny(key, ask, why: own) }.buttonStyle(Big(height: 44))
                    }
                    HStack(spacing: 12) {
                        TextField("Or say what you'd rather", text: $own).textFieldStyle(.plain).font(rounded(13)).onSubmit { if !own.isEmpty { team.deny(key, ask, why: own) } }
                        if ask.canKeep { Button("Yes, for this whole chat") { team.allow(key, ask, forNow: true) }.buttonStyle(.plain).font(rounded(12.5, .medium)).foregroundColor(.leafDark).fixedSize().help("It stops asking about this kind of thing until this chat ends.") }
                    }
                } else {
                (narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9)) : AnyLayout(HStackLayout(spacing: 7))) {
                    HStack(spacing: 6) {
                    Button(narrow && ask.tool != "ExitPlanMode" ? "Allow" : ask.tool == "ExitPlanMode" ? "Go ahead" : "Allow once") { team.allow(key, ask) }.buttonStyle(Pill(primary: true))
                    if ask.canKeep { Button(narrow ? "Always here" : "Allow for this chat") { team.allow(key, ask, forNow: true) }.buttonStyle(Pill()).help("It stops asking about this kind of thing until this chat ends.") }
                    Button("No") { team.deny(key, ask, why: own) }.buttonStyle(Pill())
                    }
                    TextField("Or say what you'd rather", text: $own).textFieldStyle(.plain).font(rounded(12.5)).onSubmit { if !own.isEmpty { team.deny(key, ask, why: own) } }
                }
                }
                if ask.tool != "ExitPlanMode", let m = team.team[key], m.leads != true, m.trust != .auto {
                    Button("Asked too often? Put \(m.name) on Auto") { team.trust(key, .auto) }.buttonStyle(.plain).font(rounded(12, .semibold)).foregroundColor(.moss).help(Teammate.Trust.auto.explained + " This question still needs your answer.")
                }
            } else {
                ForEach(Array(ask.questions.enumerated()), id: \.offset) { _, q in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(q.text).font(rounded(13)).fixedSize(horizontal: false, vertical: true)
                        ForEach(q.options, id: \.self) { o in
                            let on = picks[q.text]?.contains(o) == true
                            Button {
                                if q.many { if on { picks[q.text]?.remove(o) } else { picks[q.text, default: []].insert(o) } } else { picks[q.text] = [o]; if ask.questions.count == 1 { send() } }
                            } label: {
                                HStack(spacing: 8) { Image(systemName: on ? (q.many ? "checkmark.square.fill" : "largecircle.fill.circle") : q.many ? "square" : "circle").foregroundColor(on ? .leafDark : .soft); Text(o).multilineTextAlignment(.leading); Spacer(minLength: 0) }
                                    .font(rounded(13)).padding(.horizontal, 11).padding(.vertical, 7).background(RoundedRectangle(cornerRadius: 9).fill(on ? Color.mint : .card)).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing: 7) {
                    TextField("Or your own answer", text: $own).textFieldStyle(.plain).font(rounded(12.5)).onSubmit(send)
                    Button("Answer", action: send).buttonStyle(Pill(primary: true)).disabled(!ready)
                }
            }
        }.padding(big ? 0 : 14).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 13).fill(Color.berry.opacity(big ? 0 : narrow ? 0.07 : 0.10)))
    }
    private var ready: Bool { !own.trimmingCharacters(in: .whitespaces).isEmpty || ask.questions.allSatisfy { picks[$0.text]?.isEmpty == false } }
    private func send() {
        guard ready else { return }
        let mine = own.trimmingCharacters(in: .whitespaces)
        team.choose(key, ask, Dictionary(ask.questions.map { q in (q.text, picks[q.text].flatMap { $0.isEmpty ? nil : q.options.filter($0.contains).joined(separator: ", ") } ?? mine) }, uniquingKeysWith: { a, _ in a }))
    }
}

/// The box you write in.
struct Composer: View {
    @ObservedObject var team: TeamModel
    let key: String
    let hint: String
    var focus: FocusState<AgentsView.Field?>.Binding
    var send: (String) -> Void
    var extra: (label: String, help: String, run: (String) -> Void)?
    @ObservedObject private var voice = VoiceInput.shared

    var body: some View {
        let t = Binding(get: { team.draft[key] ?? "" }, set: { team.draft[key] = $0 }), empty = t.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hearing = voice.listening("mac." + key)
        return VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .bottom, spacing: 7) {
            TextField(hint, text: t, axis: .vertical).textFieldStyle(.plain).font(rounded(13.5)).lineLimit(1...9).focused(focus, equals: .talk).onSubmit { go(t, send) }
                .padding(.horizontal, 13).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 16).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.edge))
                .dropDestination(for: URL.self) { urls, _ in
                    // A file you drop in goes along as its path: Claude can open it from there.
                    let p = urls.filter(\.isFileURL).map(\.path).joined(separator: "\n")
                    if !p.isEmpty { t.wrappedValue += (t.wrappedValue.isEmpty ? "" : "\n") + p + "\n" }
                    return !p.isEmpty
                }
            if let extra { Button(extra.label) { go(t, extra.run) }.buttonStyle(Pill()).disabled(empty).help(extra.help).padding(.bottom, 3) }
            // Speak instead of typing: the words go into the box, to check before Send.
            Button { voice.toggle("mac." + key, text: t.wrappedValue) { t.wrappedValue = $0 } } label: {
                Image(systemName: hearing ? "stop.circle.fill" : "mic.fill").font(.system(size: 14, weight: .semibold)).frame(width: 18, height: 18)
                    .foregroundStyle(hearing ? Color.red : Color.primary)
            }.buttonStyle(Pill()).padding(.bottom, 3)
                .help(hearing ? "Stop listening (it also stops when you pause)" : "Speak your message")
                .accessibilityLabel(hearing ? "Stop listening" : "Speak your message")
            Button("Send") { go(t, send) }.buttonStyle(Pill(primary: true)).disabled(empty).padding(.bottom, 3)
        }
            if hearing { Text("Listening… your words go into the box.").font(rounded(11.5)).foregroundStyle(.secondary).padding(.leading, 13) }
            else if let p = voice.problem { Text(p).font(rounded(11.5)).foregroundStyle(.orange).padding(.leading, 13) }
        }
    }
    private func go(_ t: Binding<String>, _ f: (String) -> Void) {
        let s = t.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if voice.listening("mac." + key) { voice.stop() }
        t.wrappedValue = ""; f(s)
    }
}

/// Talking to one teammate.
struct MateChat: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    let id: String
    var focus: FocusState<AgentsView.Field?>.Binding
    @State private var editing = false
    @State private var open: Set<String> = []
    @State private var timing = false
    @State private var note = ""

    var body: some View {
        if let mate = team.team[id] {
            let s = team.status[id] ?? .init(), leads = mate.leads == true
            VStack(spacing: 0) {
                head(mate, s).padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)
                if leads { FocusCard(m: m, team: team, hints: m.hints).frame(maxWidth: column).padding(.horizontal, 20).padding(.bottom, 12) }
                Rectangle().fill(Color.edge).frame(height: 1)
                talk(mate, s)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(s.asks) { AskCard(team: team, key: id, ask: $0) }
                    if let j = team.job(waitingWith: id), !s.busy { jobCard(j) }
                    Composer(team: team, key: id, hint: leads ? "Say what you want done, or @ a project or chat" : s.busy ? "Add something. \(mate.name) reads it between steps." : "Message \(mate.name)", focus: focus, send: { leads ? m.tellLead($0) : m.tell(mate: id, $0) },
                             extra: s.busy && !leads ? ("Send a helper", "Someone new takes this one now, with their own copy of the project, while \(mate.name) carries on.", { m.helper(for: id, $0) }) : nil)
                }.frame(maxWidth: column).padding(.horizontal, 20).padding(.vertical, 14)
            }.id(id).onAppear { team.load(id) }
        } else { Color.clear }
    }

    private func head(_ mate: Teammate, _ s: TeamModel.Status) -> some View {
        HStack(spacing: 12) {
            if let c = m.chat(mate: id) { Keeper(chat: c, species: m.keeper(mate: id), size: mate.leads == true ? 40 : 58) }
            VStack(alignment: .leading, spacing: 2) {
                Text(mate.leads == true ? Hub.headline(m.cards) : mate.name).font(rounded(mate.leads == true ? 21 : 18, .semibold)).foregroundColor(.moss).lineLimit(1).minimumScaleFactor(0.8)
                if mate.leads != true { Text([AgentProject.name(mate.folder) + (mate.workFolder.flatMap(AgentProject.copy).map { ", its own copy (\($0))" } ?? ""), mate.job].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(rounded(12)).foregroundColor(.soft).lineLimit(1).help(mate.job) }
                if !s.subs.isEmpty { SubRow(subs: s.subs) }
                if s.key { Text("Running on an API key, so this is billed apart from your Claude plan.").font(rounded(11, .medium)).foregroundColor(.berry) }
            }
            Spacer(minLength: 8)
            if s.busy { Button("Stop") { team.stop(id) }.buttonStyle(Pill()) }
            if mate.leads != true { Button(mate.trust.title) { editing = true }.buttonStyle(Pill()).help(mate.trust.explained) }
            Menu {
                Button("Name, job and settings…") { editing = true }
                if mate.leads == true {
                    Menu("What everyone may do alone") { ForEach(Teammate.Trust.allCases, id: \.self) { t in Button((team.team.newTrust ?? .ask) == t ? "✓ \(t.title)" : t.title) { m.trustAll(t) }.help(t.explained) } }
                    Menu("Small questions") {
                        Toggle("Suggest an answer from what I've said", isOn: Binding(get: { m.hints.on }, set: { m.hints.on = $0; m.objectWillChange.send() }))
                        Toggle("Answer them for me", isOn: Binding(get: { m.hints.answers }, set: { m.hints.answers = $0; m.objectWillChange.send() })).disabled(!m.hints.on)
                        Text("Never about publishing, paying, deleting, messaging people or permissions.")
                    }
                }
                Button("Send it something at a set time…") { timing = true }
                Button("Start fresh") { team.startFresh(id) }.disabled(s.busy)
                Button("Show the folder") { NSWorkspace.shared.open(URL(fileURLWithPath: mate.workFolder ?? mate.folder)) }
                Divider()
                Button("Let \(mate.name) go…") { m.letGo(mate) }
            } label: { Text("More").font(rounded(12, .semibold)).foregroundColor(.moss) }.menuStyle(.borderlessButton).tint(.moss).fixedSize()
        }
        .popover(isPresented: $editing, arrowEdge: .bottom) { MateSettings(m: m, team: team, mate: mate) { editing = false } }
        .popover(isPresented: $timing, arrowEdge: .bottom) { TimerForm(team: team, mate: mate) { timing = false } }
    }

    /// Steps in a row fold into one line.
    private enum Piece: Identifiable { case line(TeamModel.Line), steps(String, [TeamModel.Line])
        var id: String { switch self { case .line(let l): return l.id; case .steps(let i, _): return i } } }
    private var pieces: [Piece] {
        var out: [Piece] = []
        for l in team.talk(id).suffix(200) {
            if l.who == .tool { if case .steps(let i, let s)? = out.last { out[out.count - 1] = .steps(i, s + [l]) } else { out.append(.steps(l.id, [l])) } } else { out.append(.line(l)) }
        }
        return out
    }

    private func talk(_ mate: Teammate, _ s: TeamModel.Status) -> some View {
        let p = pieces
        return ScrollViewReader { r in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 13) {
                    if p.isEmpty { hello(mate) }
                    ForEach(p) { x in
                        switch x {
                        case .line(let l): line(l, mate)
                        case .steps(let i, let l): steps(i, l, now: s.busy && i == p.last?.id)
                        }
                    }
                    if !s.typing.isEmpty { Words(text: s.typing) }
                    else if s.busy, s.asks.isEmpty { Text(s.doing.isEmpty ? "\(mate.name) is thinking…" : "\(mate.name) is working…").font(rounded(12)).foregroundColor(.soft) }
                    Color.clear.frame(height: 1).id("end")
                }.frame(maxWidth: column, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 18).frame(maxWidth: .infinity)
            }
            .onAppear { r.scrollTo("end", anchor: .bottom); DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { r.scrollTo("end", anchor: .bottom) } }
            .onChange(of: team.talk(id).count) { _ in r.scrollTo("end", anchor: .bottom) }.onChange(of: tail(mate)) { _ in DispatchQueue.main.async { r.scrollTo("end", anchor: .bottom) } }.onChange(of: s.typing.count / 120) { _ in r.scrollTo("end", anchor: .bottom) }
        }
    }

    /// What changes the height at the bottom: questions waiting, and sub-agents going out.
    private func tail(_ mate: Teammate) -> Int {
        mate.leads != true ? team.status[id]?.asks.count ?? 0 : m.asks.count + team.status.values.reduce(0) { $0 + $1.asks.count * 100 + ($1.subs.isEmpty ? 0 : 1) }
    }

    private func hello(_ mate: Teammate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(mate.leads == true ? "Hi, I'm \(mate.name). What should we get done?" : "Say hello to \(mate.name).").font(rounded(16, .semibold)).foregroundColor(.moss)
            if mate.leads == true {
                Text("Write it the way you'd tell a person, as vague as you like. I split it up and hand it to an agent for each project, and they send out helpers to do the work. Answers and questions come back here, so this is the only chat you need.").foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
                ForEach(["Where does everything stand?", "What needs me first?", "What should I work on today, and why?"], id: \.self) { t in Button(t) { m.tellLead(t) }.buttonStyle(.plain).foregroundColor(.leafDark) }
            } else {
            Text("\(mate.trust.explained) It uses your Claude plan, and only when you write to it.").foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
            ForEach(m.prompts.prefix(3)) { p in Button(p.text) { team.send(p.text, to: id) }.buttonStyle(.plain).foregroundColor(.leafDark).multilineTextAlignment(.leading) }
            }
        }.font(rounded(13)).padding(.top, 20)
    }

    @ViewBuilder private func line(_ l: TeamModel.Line, _ mate: Teammate) -> some View {
        switch l.who {
        case .you: Text(l.text).font(rounded(13.5)).lineSpacing(2).textSelection(.enabled).padding(.horizontal, 13).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 14).fill(Color.mint)).padding(.leading, 70).frame(maxWidth: .infinity, alignment: .trailing)
        case .note: Text(l.text).font(rounded(12)).foregroundColor(.soft).frame(maxWidth: .infinity)
        case .tool: EmptyView()
        case .agent where l.from != nil: answer(l)
        case .agent:
            VStack(alignment: .leading, spacing: 9) {
                if !l.text.isEmpty { Words(text: l.text) }
                ForEach(Array((l.given ?? []).enumerated()), id: \.offset) { _, g in given(g, now: isLatest(l, g)) }
                ForEach(l.pictures ?? [], id: \.self) { p in
                    if let i = NSImage(contentsOfFile: p) {
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: p)) } label: { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 460, maxHeight: 300, alignment: .leading).clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.edge)) }
                            .buttonStyle(.plain).accessibilityLabel("Picture: \((p as NSString).lastPathComponent)")
                    }
                }
                if let t = l.lesson {
                    offer("Remember this from now on?", t) {
                        if mate.leads != true { Button("For \(AgentProject.name(mate.folder))") { team.keepLesson(id, l, everyone: false) }.buttonStyle(Pill(primary: true)) }
                        Button("For everyone") { team.keepLesson(id, l, everyone: true) }.buttonStyle(Pill())
                        Button("No") { team.clear(id, l) { $0.lesson = nil } }.buttonStyle(Pill())
                    }
                }
                ForEach(Array((l.hands ?? []).enumerated()), id: \.offset) { _, h in
                    offer("Hand this to \(h.name)?", h.text) {
                        Button("Hand it over") { team.hand(id, l, h) }.buttonStyle(Pill(primary: true))
                        Button("No") { team.clear(id, l) { $0.hands?.removeAll { $0 == h } } }.buttonStyle(Pill())
                    }
                }
            }
            .contextMenu {
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(l.text, forType: .string) }
                Button(team.reading == l.id ? "Stop reading" : "Read it to me") { team.readAloud(l) }
            }
        }
    }
    /// Work the lead passed on, with how it's going.
    private func isLatest(_ l: TeamModel.Line, _ g: TeamModel.Line.Given) -> Bool {
        team.talk(id).last { x in g.chat == nil && x.from == g.mate || x.given?.contains { $0.mate == g.mate && $0.chat == g.chat } == true }?.id == l.id
    }
    /// `now`: it's the last thing they were given, so how they're doing is about this.
    private func given(_ g: TeamModel.Line.Given, now: Bool) -> some View {
        let x = team.team[g.mate], real = m.original(g.mate), c = g.chat.map { id in m.chats.first { $0.id == id } } ?? m.chat(mate: g.mate) ?? real, who = g.chat == nil && real == nil ? x?.name ?? "Someone who left" : c?.title ?? "A chat that's gone"
        let how = c.map { c in m.left(c).contains { $0.text.hasSuffix(g.text) } ? "gets this when it's done with this step" : m.outgoing(c).contains { $0.text.hasSuffix(g.text) } ? "gets this as soon as it can be sent" : "has this" } ?? "has this"
        return Button { if let c { m.show(c) } } label: {
            HStack(alignment: .top, spacing: 9) {
                if let c { Keeper(chat: c, species: m.keeper(c), size: 34) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(g.title.map { "\($0): \(who) \(how == "has this" ? "has it" : how)" } ?? "\(who) \(how)").lineLimit(2).multilineTextAlignment(.leading).font(rounded(12.5, .semibold)).foregroundColor(.moss); if now, let c, c.state == .working || c.state == .needsYou { Text(c.state.title).font(rounded(11, .medium)).foregroundColor(c.state == .needsYou ? .berry : .leafDark) } }
                    Text(g.text).font(rounded(12.5)).foregroundColor(.soft).lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if now, let c, !c.subs.isEmpty { SubRow(subs: c.subs) }
                }
                Spacer(minLength: 0)
            }.padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.edge)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    /// A teammate's answer, brought back to the lead's chat.
    private func answer(_ l: TeamModel.Line) -> some View {
        let who = l.from ?? "", x = team.team[who], c = m.chat(mate: who) ?? m.original(who) ?? m.chats.first { $0.id == who }, name = x?.name ?? c?.title
        return HStack(alignment: .top, spacing: 9) {
            if let c { Keeper(chat: c, species: m.keeper(c), size: 34) }
            VStack(alignment: .leading, spacing: 7) {
                Text(name.map { "\($0) · \(c?.project ?? x.map { AgentProject.name($0.folder) } ?? "")" } ?? "Someone who left").font(rounded(12.5, .semibold)).foregroundColor(.moss)
                Words(text: l.text)
                if let c { HStack(spacing: 7) { Button("Answer") { m.address(name ?? "") }.buttonStyle(Pill()); Button("See its chat") { m.show(c) }.buttonStyle(.plain).font(rounded(12)).foregroundColor(.leafDark) } }
            }
            Spacer(minLength: 0)
        }.padding(12).background(RoundedRectangle(cornerRadius: 12).fill(Color.mint.opacity(0.55)))
    }
    private func offer<B: View>(_ title: String, _ text: String, @ViewBuilder _ buttons: () -> B) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(rounded(12, .semibold)).foregroundColor(.moss); Text(text).font(rounded(13)).fixedSize(horizontal: false, vertical: true); HStack(spacing: 7) { buttons() } }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.edge))
    }
    private func steps(_ i: String, _ l: [TeamModel.Line], now: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { if open.remove(i) == nil { open.insert(i) } } label: {
                HStack(spacing: 6) { Image(systemName: open.contains(i) ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold)); Text(now ? l.last!.text : "\(l.count) step\(l.count == 1 ? "" : "s")").lineLimit(1).truncationMode(.middle) }.foregroundColor(.soft).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open.contains(i) { ForEach(l) { Text($0.text).lineLimit(2).textSelection(.enabled).padding(.leading, 15) }.foregroundColor(.soft) }
        }.font(.system(size: 11, design: .monospaced))
    }

    private func jobCard(_ j: TeamJob) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(j.state == .stuck ? "Stuck on step \(j.step + 1) of \(j.steps.count): \(j.text)" : "Step \(j.step + 1) of \(j.steps.count) is done: \(j.text)").font(rounded(14, .semibold))
            HStack(spacing: 7) {
                if j.state == .yourOK { Button(j.step + 1 == j.steps.count ? "All good" : "Go on") { team.approve(j) }.buttonStyle(Pill(primary: true)) }
                Button(note.isEmpty ? "Try this step again" : "Change that") { team.again(j, note); note = "" }.buttonStyle(Pill(primary: j.state == .stuck))
                TextField("What should be different", text: $note).textFieldStyle(.plain).font(rounded(12.5)).onSubmit { if !note.isEmpty { team.again(j, note); note = "" } }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 13).fill(Color.berry.opacity(0.10)))
    }
}

struct TrustPicker: View {
    @Binding var trust: Teammate.Trust
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker("", selection: $trust) { ForEach(Teammate.Trust.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            Text(trust.explained).font(rounded(11.5)).foregroundColor(.soft)
        }
    }
}
struct ModelPicker: View {
    @Binding var model: String
    var body: some View {
        Picker("Model", selection: $model) { Text("Claude's own choice").tag(""); Text("Opus").tag("opus"); Text("Sonnet").tag("sonnet"); Text("Haiku").tag("haiku") }.frame(maxWidth: 260)
    }
}

private struct MateSettings: View {
    let m: AgentsModel
    let team: TeamModel
    @State var mate: Teammate
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            TextField("Name", text: $mate.name).textFieldStyle(.roundedBorder)
            if mate.leads != true {
                TextField("Its job", text: $mate.job, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
                TrustPicker(trust: $mate.trust)
            } else { Text("The lead can read, but never changes a file or runs anything itself.").font(rounded(12)).foregroundColor(.soft) }
            ModelPicker(model: $mate.model)
            if mate.conversation == nil, AgentsModel.isRepo(mate.folder) { Toggle("Works in its own copy of the project", isOn: $mate.ownCopy).toggleStyle(.checkbox) }
            HStack { Spacer(); Button("Cancel", action: done).buttonStyle(Pill()); Button("Save") {
                let new = mate, name = new.name.trimmingCharacters(in: .whitespaces)
                team.change { t in t[new.id]?.job = new.job; t[new.id]?.trust = new.trust; t[new.id]?.model = new.model; t[new.id]?.ownCopy = new.ownCopy
                    if !name.isEmpty, name != t[new.id]?.name { let n = t.free(name); t[new.id]?.name = n } }
                if team.status[new.id]?.busy == true { m.say("That counts from its next conversation turn after it rests.") } else { team.restart(new.id) }
                done()
            }.buttonStyle(Pill(primary: true)) }
        }.font(rounded(13)).padding(18).frame(width: 390).background(Color.paper).foregroundColor(.ink)
    }
}

private struct TimerForm: View {
    @ObservedObject var team: TeamModel
    let mate: Teammate
    let done: () -> Void
    @State private var text = ""
    @State private var time = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var days = [2, 3, 4, 5, 6]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(team.team.timers.filter { $0.mate == mate.id }) { t in
                HStack { Text(t.when).foregroundColor(.leafDark); Text(t.text).lineLimit(1); Spacer(); Button("Remove") { team.change { $0.timers.removeAll { $0.id == t.id } } }.buttonStyle(.plain).foregroundColor(.berry) }.font(rounded(12))
            }
            TextField("What \(mate.name) should do", text: $text, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
            HStack {
                DatePicker("", selection: $time, displayedComponents: .hourAndMinute).labelsHidden()
                Picker("", selection: $days) { Text("Once").tag([Int]()); Text("Every day").tag([1, 2, 3, 4, 5, 6, 7]); Text("Weekdays").tag([2, 3, 4, 5, 6]) }.labelsHidden().frame(width: 120)
                Spacer()
                Button("Set") {
                    let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                    team.change { $0.timers.append(TeamTimer(mate: mate.id, text: text.trimmingCharacters(in: .whitespacesAndNewlines), hour: c.hour ?? 8, minute: c.minute ?? 0, days: days, at: Date().timeIntervalSince1970)) }; done()
                }.buttonStyle(Pill(primary: true)).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Your Mac has to be awake, with Gremlets open. If it asks for something, it waits for you.").font(rounded(11.5)).foregroundColor(.soft)
        }.font(rounded(13)).padding(18).frame(width: 400).background(Color.paper).foregroundColor(.ink)
    }
}

/// Several of them talking something through.
struct RoomView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    let id: String
    var focus: FocusState<AgentsView.Field?>.Binding

    var body: some View {
        if let r = team.room(id) {
            let who = team.speaking(r)
            VStack(spacing: 0) {
                HStack {
                    Text(r.name).font(rounded(18, .semibold)).foregroundColor(.moss).lineLimit(1)
                    Spacer()
                    if who != nil { Button("Stop") { team.hush(id) }.buttonStyle(Pill()) }
                    Menu {
                        ForEach(team.team.mates.filter { !r.members.contains($0.id) }) { x in Button("Bring in \(x.name)") { change { $0.members.append(x.id) } } }
                        if r.members.count > 2 { Divider(); ForEach(r.members, id: \.self) { x in Button("Send \(team.team[x]?.name ?? "?") out") { change { $0.members.removeAll { $0 == x }; $0.queue.removeAll { $0 == x } } } } }
                        Divider()
                        Button("Close the room") { m.page = .chats(.all); team.closeRoom(id) }
                    } label: { Text("More").font(rounded(12, .semibold)).foregroundColor(.moss) }.menuStyle(.borderlessButton).tint(.moss).fixedSize()
                }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 10)
                ZStack {
                    Canvas { ctx, size in Clearing.scenery(&ctx, size) }
                    HStack(spacing: 0) { ForEach(r.members, id: \.self) { stand($0, who, r) } }.padding(.horizontal, 30)
                }.modifier(Clearing(height: 132)).padding(.horizontal, 20)
                talk(r, who)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(r.members, id: \.self) { x in ForEach(team.status[TeamModel.key(id, x)]?.asks ?? []) { AskCard(team: team, key: TeamModel.key(id, x), ask: $0) } }
                    Composer(team: team, key: id, hint: "Say something to everyone, or @name to ask one", focus: focus, send: { team.tell(id, $0) }, extra: nil)
                }.frame(maxWidth: column).padding(.horizontal, 20).padding(.vertical, 14)
            }.id(id)
        } else { Color.clear }
    }
    private func change(_ f: @escaping (inout Room) -> Void) { team.change { t in if let i = t.rooms.firstIndex(where: { $0.id == id }) { f(&t.rooms[i]) } } }

    private func stand(_ x: String, _ who: String?, _ r: Room) -> some View {
        let asks = team.status[TeamModel.key(id, x)]?.asks.isEmpty == false
        // The one talking waves its arms about; the others sit and listen.
        var c = AgentChat(id: "room-" + x, conversation: x, source: .here, title: "", folder: "", state: asks ? .needsYou : who == x ? .working : .done, lastActive: r.outcome != nil ? Date().timeIntervalSince1970 : 0)
        c.live = who == x
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if who == x { Text("…").font(rounded(15, .bold)).foregroundColor(.moss).frame(width: 30, height: 18).background(Capsule().fill(Color.card)) }
            Keeper(chat: c, species: m.keeper(mate: x), size: 64)
            Text(team.team[x]?.name ?? "").font(rounded(11, who == x ? .bold : .medium)).foregroundColor(Color.sign).lineLimit(1).frame(height: 24)
        }.frame(maxWidth: .infinity)
    }

    private func talk(_ r: Room, _ who: String?) -> some View {
        ScrollViewReader { s in
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if r.said.isEmpty { Text("They answer in turn, and hear each other. They only talk here: nobody changes a file. Each message of yours sets off at most \(Room.most(r.members.count)) replies, then they wait for you.").font(rounded(13)).foregroundColor(.soft).fixedSize(horizontal: false, vertical: true) }
                    ForEach(Array(r.said.enumerated()), id: \.offset) { _, x in
                        if x.who.isEmpty { Text(x.text).font(rounded(13.5)).textSelection(.enabled).padding(.horizontal, 13).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 14).fill(Color.mint)).padding(.leading, 70).frame(maxWidth: .infinity, alignment: .trailing) }
                        else if x.who == "!" { Text(x.text).font(rounded(12)).foregroundColor(.berry) }
                        else { VStack(alignment: .leading, spacing: 4) { Text(team.team[x.who]?.name ?? "Someone who left").font(rounded(12, .semibold)).foregroundColor(.leafDark); Words(text: x.text) } }
                    }
                    if let w = who { let st = team.status[TeamModel.key(id, w)] ?? .init()
                        VStack(alignment: .leading, spacing: 4) { Text(team.team[w]?.name ?? "").font(rounded(12, .semibold)).foregroundColor(.leafDark); if st.typing.isEmpty { Text(st.doing.isEmpty ? "Thinking…" : "Looking something up…").foregroundColor(.soft) } else { Words(text: st.typing) } } }
                    if let o = r.outcome {
                        HStack(alignment: .top, spacing: 8) { Image(systemName: "checkmark.seal.fill").foregroundColor(.leafDark); VStack(alignment: .leading, spacing: 2) { Text("Decided").font(rounded(12, .semibold)).foregroundColor(.moss); Text(o).textSelection(.enabled) }; Spacer(); Button("Put it on the plan") { m.addPlan(o); m.say("It's on the plan, under Next.") }.buttonStyle(Pill()) }
                            .padding(13).background(RoundedRectangle(cornerRadius: 13).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.leaf.opacity(0.5)))
                    }
                    Color.clear.frame(height: 1).id("end")
                }.font(rounded(13)).frame(maxWidth: column, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: .infinity)
            }.onAppear { s.scrollTo("end", anchor: .bottom) }.onChange(of: r.said.count) { _ in s.scrollTo("end", anchor: .bottom) }
        }
    }
}

/// Jobs that go step by step.
struct PlaybooksView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    @State private var text = ""
    @State private var book = ""
    @State private var mate = ""
    @State private var edit: Playbook?

    var body: some View {
        let mates = team.team.mates.filter { $0.helps == nil }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageTitle("Playbooks", "A job goes through the same steps every time, and stops for your OK where you want it to.")
                if mates.isEmpty { Text("You need someone on the team first. Press + beside Team.").foregroundColor(.soft) }
                else {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("What needs doing", text: $text, axis: .vertical).textFieldStyle(.plain).font(rounded(14)).lineLimit(1...5)
                        HStack {
                            Picker("Playbook", selection: $book) { ForEach(team.team.books) { Text($0.name).tag($0.id) } }.fixedSize()
                            Picker("Goes to", selection: $mate) { ForEach(mates) { Text($0.name).tag($0.id) } }.fixedSize()
                            Spacer()
                            Button("Start") { if let b = team.team.books.first(where: { $0.id == book }) { team.startJob(text, b, mate); text = "" } }.buttonStyle(Pill(primary: true)).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }.padding(14).modifier(Card())
                }
                ForEach(team.team.jobs) { job($0) }
                HStack { Text("The steps").font(rounded(14, .semibold)).foregroundColor(.moss); Spacer(); Button("New playbook") { edit = Playbook(name: "", steps: [.init("")]) }.buttonStyle(Pill()) }.padding(.top, 6)
                ForEach(team.team.books) { b in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack { Text(b.name).font(rounded(14, .semibold)); Spacer(); Button("Change") { edit = b }.buttonStyle(.plain).foregroundColor(.leafDark) }
                        ForEach(Array(b.steps.enumerated()), id: \.element.id) { i, s in
                            HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\(i + 1)").foregroundColor(.soft).monospacedDigit(); Text(s.text).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 10); Text([s.owner.flatMap { team.team[$0]?.name }, s.yourOK ? "your OK" : nil].compactMap { $0 }.joined(separator: ", ")).foregroundColor(.leafDark) }.font(rounded(12.5))
                        }
                    }.padding(14).modifier(Card())
                }
            }.font(rounded(13)).frame(maxWidth: column, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }
        .onAppear { if book.isEmpty { book = team.team.books.first?.id ?? "" }; if mate.isEmpty { mate = mates.first?.id ?? "" } }
        .sheet(item: $edit) { b in PlaybookForm(team: team, book: b, isNew: !team.team.books.contains { $0.id == b.id }) { edit = nil } }
    }

    private func job(_ j: TeamJob) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if let c = m.chat(mate: j.state == .done ? j.mate : j.owner) { Keeper(chat: c, species: m.keeper(c), size: 34) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(j.text).font(rounded(14, .semibold)).lineLimit(2)
                    Text(j.state == .done ? "Done" : "\(team.team[j.owner]?.name ?? "Nobody") · step \(j.step + 1) of \(j.steps.count)\(j.state == .yourOK ? " · waiting for your OK" : j.state == .stuck ? " · stuck" : "")").font(rounded(12)).foregroundColor(j.state == .yourOK || j.state == .stuck ? .berry : .soft)
                }
                Spacer()
                if j.state == .yourOK { Button(j.step + 1 == j.steps.count ? "All good" : "Go on") { team.approve(j) }.buttonStyle(Pill(primary: true)) }
                if j.state != .done, team.team[j.owner] != nil { Button("See it") { m.page = .mate(j.owner) }.buttonStyle(Pill()) }
                Button { if j.state == .working { team.stop(j.owner) }; team.change { $0.jobs.removeAll { $0.id == j.id } } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundColor(.soft).accessibilityLabel("Remove this job")
            }
            HStack(spacing: 4) { ForEach(0..<j.steps.count, id: \.self) { i in Capsule().fill(i < j.step || j.state == .done ? Color.leaf : i == j.step ? (j.state == .working ? Color.leaf.opacity(0.5) : .berry) : .mint).frame(height: 5) } }
        }.padding(14).modifier(Card())
    }
}

private struct PlaybookForm: View {
    @ObservedObject var team: TeamModel
    @State var book: Playbook
    let isNew: Bool
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name", text: $book.name).textFieldStyle(.roundedBorder).font(rounded(15))
            ScrollView {
                VStack(spacing: 9) {
                    ForEach($book.steps) { $s in
                        HStack(alignment: .top) {
                            TextField("What happens in this step", text: $s.text, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                            Picker("", selection: $s.owner) { Text("Whoever has it").tag(String?.none); ForEach(team.team.mates.filter { $0.helps == nil }) { Text($0.name).tag(String?.some($0.id)) } }.labelsHidden().frame(width: 130)
                            Toggle("Your OK", isOn: $s.yourOK).toggleStyle(.checkbox)
                            Button { book.steps.removeAll { $0.id == s.id } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundColor(.soft).accessibilityLabel("Remove this step")
                        }
                    }
                }
            }.frame(maxHeight: 300)
            HStack {
                Button("Add a step") { book.steps.append(.init("")) }.buttonStyle(Pill())
                if !isNew { Button("Delete playbook") { let id = book.id; team.change { $0.books.removeAll { $0.id == id } }; done() }.buttonStyle(.plain).foregroundColor(.berry) }
                Spacer()
                Button("Cancel", action: done).buttonStyle(Pill())
                Button("Save") {
                    var b = book; b.steps.removeAll { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }
                    team.change { t in if let i = t.books.firstIndex(where: { $0.id == b.id }) { t.books[i] = b } else { t.books.append(b) } }; done()
                }.buttonStyle(Pill(primary: true)).disabled(book.name.trimmingCharacters(in: .whitespaces).isEmpty || book.steps.allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).isEmpty })
            }
        }.font(rounded(13)).padding(20).frame(width: 640).background(Color.paper).foregroundColor(.ink)
    }
}

/// What every agent knows about you.
struct LessonsView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    @State private var about = ""
    @State private var text = ""
    @State private var project = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageTitle("Lessons", "Say it once. Everyone on the team reads this before they start.")
                Text("How you like things").font(rounded(14, .semibold)).foregroundColor(.moss)
                TextEditor(text: $about).font(rounded(13)).scrollContentBackground(.hidden).padding(9).frame(height: 96).modifier(Card()).accessibilityLabel("How you like things")
                if about != team.team.about { Button("Save") { let a = about; team.change { $0.about = a }; m.say("Everyone knows now.") }.buttonStyle(Pill(primary: true)) }
                Text("Things they had to learn").font(rounded(14, .semibold)).foregroundColor(.moss)
                HStack {
                    TextField("Never…, always…", text: $text).textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(Color.card)).overlay(Capsule().stroke(Color.edge)).onSubmit(add)
                    Picker("", selection: $project) { Text("Everyone").tag(""); ForEach(Set(team.team.mates.map { AgentProject.name($0.folder) }).sorted(), id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 150)
                    Button("Add", action: add).buttonStyle(Pill())
                }
                if team.team.lessons.isEmpty { Text("Nothing yet. When you correct one of them, it offers to remember, and you decide who else should know.").foregroundColor(.soft).fixedSize(horizontal: false, vertical: true) }
                ForEach(team.team.lessons.reversed()) { l in
                    HStack(alignment: .firstTextBaseline) { Text(l.text).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 12); Text(l.project ?? "Everyone").foregroundColor(.soft); Button("Forget") { team.change { $0.lessons.removeAll { $0.id == l.id } } }.buttonStyle(.plain).foregroundColor(.berry) }.padding(12).modifier(Card())
                }
            }.font(rounded(13)).frame(maxWidth: column, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }.onAppear { about = team.team.about }
    }
    private func add() { guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }; team.teach(text, project: project.isEmpty ? nil : project); text = "" }
}

/// Copies of your projects that agents made, and which are safe to clear.
struct CopiesView: View {
    @ObservedObject var m: AgentsModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PageTitle("Project copies", "Agents work in copies so they don't get in each other's way. The ones with nothing new in them can go.")
                if let l = m.copies {
                    if l.isEmpty { Text("No copies. Every project is just itself.").foregroundColor(.soft) }
                    ForEach(l) { c in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.project + "  ·  " + ((c.path as NSString).lastPathComponent)).font(rounded(13.5, .semibold)).lineLimit(1)
                                Text([c.changed > 0 ? "\(c.changed) unsaved change\(c.changed == 1 ? "" : "s")" : nil, c.extra > 0 ? "\(c.extra) commit\(c.extra == 1 ? "" : "s") not in the project" : nil, c.changed + c.extra == 0 ? "Nothing new in it" : nil, c.who, c.used > 0 ? AgentBoard.age(c.used, now: Date().timeIntervalSince1970) : nil].compactMap { $0 }.joined(separator: "  ·  "))
                                    .font(rounded(12)).foregroundColor(c.changed + c.extra > 0 ? .leafDark : .soft).lineLimit(1)
                            }
                            Spacer()
                            Button("Show") { NSWorkspace.shared.open(URL(fileURLWithPath: c.path)) }.buttonStyle(Pill())
                            if c.changed + c.extra == 0 { Button("Remove…") { m.remove(c) }.buttonStyle(Pill()) }
                        }.padding(12).modifier(Card())
                    }
                } else { Text("Looking…").foregroundColor(.soft) }
            }.font(rounded(13)).frame(maxWidth: column, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }
    }
}

/// Every AI program open on this Mac, and what it costs the Mac.
struct RunningView: View {
    @ObservedObject var m: AgentsModel
    private let every = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let l = m.running ?? [], gb = l.map(\.memory).reduce(0, +) / 1024
                PageTitle("Running now", m.running == nil ? "Looking…" : l.isEmpty ? "No agent is open on this Mac." : "\(l.count) open, using \(String(format: "%.1f", gb)) GB of memory.")
                ForEach(l) { r in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) { Text(r.title).font(rounded(13.5, .semibold)).lineLimit(1); Text(r.place).font(rounded(12)).foregroundColor(.soft) }
                        Spacer()
                        Text("\(Int(r.cpu))% CPU").foregroundColor(r.cpu > 50 ? .berry : .soft).monospacedDigit(); Text("\(Int(r.memory)) MB").foregroundColor(.soft).monospacedDigit().frame(width: 74, alignment: .trailing)
                        if let id = r.chat, let c = m.chats.first(where: { $0.id == id }) { Button("Go to it") { m.open(c) }.buttonStyle(Pill()) }
                    }.padding(12).modifier(Card())
                }
            }.font(rounded(13)).frame(maxWidth: column, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }.onReceive(every) { _ in if m.isOpen { m.lookAtRunning() } }
    }
}

struct PageTitle: View {
    let title: String, text: String
    init(_ title: String, _ text: String) { self.title = title; self.text = text }
    var body: some View { VStack(alignment: .leading, spacing: 4) { Text(title).font(rounded(22, .semibold)).foregroundColor(.moss); Text(text).foregroundColor(.soft).fixedSize(horizontal: false, vertical: true) }.padding(.top, 6) }
}
struct Card: ViewModifier {
    func body(content: Content) -> some View { content.frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 13).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.edge)) }
}
