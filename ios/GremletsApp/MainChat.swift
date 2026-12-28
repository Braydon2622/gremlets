import SwiftUI
import GremletsCore

/// The main chat and the board from the Mac's Agents window (BoardNote). While this page is open the phone tells the
/// Mac so, and the Mac keeps the page fresh; closed, nothing is sent either way.
@MainActor
final class BoardStore: ObservableObject {
    @Published private(set) var note: BoardNote?
    @Published private(set) var sending: [BoardSending] = []
    /// Questions answered here, hidden until the Mac's next note drops them.
    @Published private(set) var answered: Set<String> = []
    @Published private(set) var problem: String?
    /// The Mac has answered since you opened the page.
    @Published private(set) var fresh = false
    @Published var draft = ""
    private(set) var demo = false
    private var lookedAt = 0.0, toldAt = 0.0, heardAt = 0.0
    private var now: Double { Date().timeIntervalSince1970 }

    /// Cards you've dealt with, by what they said, until the Mac's page shows it (or a minute has gone by without).
    @Published private(set) var dealt: [String: Double] = [:]
    private func key(_ c: BoardNote.Card) -> String { c.id + "|" + c.mark }
    var cards: [BoardNote.Card] { (note?.cards ?? []).filter { dealt[key($0)] == nil } }
    /// Everything that needs you: what holds somebody up right now first.
    var needs: [Need] { asks.map(Need.ask) + cards.filter { $0.kind == "waiting" }.map(Need.card) + cards.filter { $0.kind == "stuck" }.map(Need.card) }
    enum Need: Identifiable {
        case ask(BoardNote.Ask), card(BoardNote.Card)
        var id: String { switch self { case .ask(let a): a.id; case .card(let c): c.id + c.mark } }
    }

    var asks: [BoardNote.Ask] { (note?.asks ?? []).filter { !answered.contains($0.id) } }

    // The trip to the Mac and back.
    private func post(_ action: String, session: String? = nil, ask: String? = nil, text: String? = nil, title: String? = nil, cloudOnly: Bool = false) async -> Bool {
        #if DEBUG
        if let d = Self.bridge {
            let o = ["action": action, "session": session, "ask": ask, "text": text, "title": title].compactMapValues { $0 }
            return (try? JSONEncoder().encode(o).write(to: d.appendingPathComponent("phone-\(Int(now * 1000))-\(UUID().uuidString).json"), options: .atomic)) != nil
        }
        #endif
        return await PhoneSender.send(action: action, session: session, ask: ask, text: text, title: title, cloudOnly: cloudOnly)
    }
    /// The Mac's latest note, and whether it could be asked for at all.
    private func fetch(_ p: WidgetPairing?) async -> (BoardNote?, Bool) {
        #if DEBUG
        if let d = Self.bridge { return ((try? Data(contentsOf: d.appendingPathComponent("board.json"))).flatMap(BoardNote.decode), true) }
        #endif
        guard let p else { return (nil, false) }
        let name = p.cloudName(.board), got = await CloudStore.fetch([name])
        return (p.openBoard(got?[name]), got != nil)
    }
    #if DEBUG
    /// Simulator checks: a folder that stands in for iCloud, with a test copy of the Mac app at the other end.
    static let bridge = ProcessInfo.processInfo.environment["GREMLETS_BRIDGE"].map { URL(fileURLWithPath: $0) }
    #endif
    private var bridged: Bool {
        #if DEBUG
        return Self.bridge != nil
        #else
        return false
        #endif
    }

    func setDemo(_ on: Bool) {
        guard !bridged, on != demo else { return }
        demo = on; sending = []; answered = []; dealt = [:]; problem = nil; draft = ""
        note = on ? Demo.board() : nil; fresh = on
    }
    func forget() { note = nil; sending = []; answered = []; dealt = [:]; fresh = false; problem = nil }

    /// Runs for as long as the page is in front of you.
    func look() async {
        let p = WidgetStore.pairing
        guard !demo, p != nil || bridged else { return }
        lookedAt = now; toldAt = 0; fresh = false
        if !bridged, !(await CloudStore.canWrite()) {
            problem = "The main chat goes through iCloud. Sign in to iCloud in this iPhone's Settings to use it."
            return
        }
        while !Task.isCancelled {
            if now - toldAt > 40 {
                toldAt = now
                Task { if !(await post("board", cloudOnly: true)) { toldAt = now - 32 } }
            }
            let (n, reached) = await fetch(p)
            guard !Task.isCancelled, !demo else { return }
            take(n, reached: reached)
            try? await Task.sleep(for: .seconds(note?.busy == true || !sending.isEmpty || (note?.working ?? 0) > 0 ? 2 : 3.5))
        }
    }

    private func take(_ n: BoardNote?, reached: Bool) {
        if let n, n.at > (note?.at ?? 0) || note == nil {
            if n != note { note = n }
            // (Its clock may be a little behind this one.)
            if n.at > lookedAt - 60 { heardAt = now; if !fresh { fresh = true } }
            let left = BoardSending.left(sending, in: n)
            if left != sending { sending = left }
            answered.formIntersection(n.asks.map(\.id))
            let there = Set((n.cards ?? []).map(key)); if dealt.keys.contains(where: { !there.contains($0) }) { dealt = dealt.filter { there.contains($0.key) } }
        }
        // Still there after a minute: it didn't take, so you get it back.
        if dealt.values.contains(where: { now - $0 > 60 }) { dealt = dealt.filter { now - $0.value <= 60 } }
        // The Mac lets go of anything older than two minutes, so by now it won't come through late and be done twice.
        for i in sending.indices where !sending[i].failed && now - sending[i].at > 130 { sending[i].failed = true }
        let p: String?
        if !reached { p = "Can't reach iCloud. Check the internet connection." }
        else if note?.off == true { p = "Answering from the iPhone is switched off on your Mac. Turn it on in the Gremlets menu, under iPhone." }
        else if now - max(heardAt, lookedAt) > 75 || (!fresh && now - lookedAt > 30) {
            if fresh { fresh = false }
            p = WidgetStore.macVia == "ntfy" ? "Your Mac isn't linked through iCloud, which the main chat needs."
                : "Your Mac isn't answering. It needs to be awake, with the newest Gremlets open."
        } else { p = nil }
        if p != problem { problem = p }
    }

    // MARK: What you do

    func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        draft = ""
        if demo { Demo.told(t, self); return }
        deliver(BoardSending(id: UUID().uuidString, text: t, at: now))
    }
    func again(_ s: BoardSending) { drop(s); deliver(BoardSending(id: UUID().uuidString, text: s.text, at: now)) }
    func drop(_ s: BoardSending) { sending.removeAll { $0.id == s.id } }
    private func deliver(_ s: BoardSending) {
        sending.append(s)
        Task {
            guard !(await post("main", text: s.text)) else { return }
            if let i = sending.firstIndex(where: { $0.id == s.id }) { sending[i].failed = true }
        }
    }

    func answer(_ a: BoardNote.Ask, _ how: String, _ text: String? = nil) {
        answered.insert(a.id)
        if demo { Demo.answered(a, how, text, self); return }
        Task {
            guard !(await post("team", session: a.key, ask: a.id, text: text, title: how)) else { return }
            answered.remove(a.id); problem = "That didn't get through. Try again."
        }
    }
    /// `how`: answer, again or dismiss.
    func deal(_ c: BoardNote.Card, _ how: String, _ text: String? = nil) {
        dealt[key(c)] = now
        if demo { Demo.dealt(c, how, text, self); return }
        Task {
            guard !(await post("card", session: c.mark, ask: c.id, text: text, title: how)) else { return }
            dealt[key(c)] = nil; problem = "That didn't get through. Try again."
        }
    }
    func stop(_ id: String) {
        if demo { edit { n in if id == "main" { n.busy = false; n.typing = nil }; for g in n.groups.indices { for r in n.groups[g].rows.indices where n.groups[g].rows[r].id == id { n.groups[g].rows[r].state = "idle"; n.groups[g].rows[r].subs = [] } } }; return }
        Task { if !(await post("teamstop", session: id)) { problem = "That didn't get through. Try again." } }
    }
    /// The demo's own changes.
    func edit(_ f: (inout BoardNote) -> Void) { guard demo, var n = note else { return }; f(&n); note = n }
}

/// You talk to one chat; it hands the work to your agents. "Board" shows all of them.
struct MainChatView: View {
    @EnvironmentObject private var model: PhoneModel
    @EnvironmentObject private var board: BoardStore
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase
    /// This tab is the one showing.
    var showing: Bool
    var openClaude: () -> Void
    @State private var page = Self.startPage
    @State private var reading: TranscriptRef?
    @FocusState private var typing: Bool
    @ObservedObject private var voice = VoiceInput.shared

    enum Page: String, CaseIterable { case chat = "Chat", board = "Board" }

    var body: some View {
        NavigationStack {
            Group {
                if !model.connected { notSetUp }
                else if width == .regular {
                    HStack(spacing: 0) { chat; Divider(); BoardPage(reading: $reading, tell: tell).frame(maxWidth: 420) }
                } else if page == .chat { chat } else { BoardPage(reading: $reading, tell: tell) }
            }
            .navigationTitle("Main chat").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.connected, width != .regular {
                    ToolbarItem(placement: .principal) {
                        Picker("Show", selection: $page) { ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).frame(width: 190)
                    }
                }
                if board.note?.busy == true, page == .chat || width == .regular {
                    ToolbarItem(placement: .primaryAction) { Button { board.stop("main") } label: { Image(systemName: "stop.circle") }.accessibilityLabel("Stop the main chat") }
                }
            }
            .sheet(item: $reading) { r in
                let row = board.note?.rows.first { $0.id == r.session }
                TranscriptView(ref: r, tell: row?.tell == true ? { tell(r.project) } : nil).environmentObject(model)
            }
        }
        .tint(.atWork)
        .onChange(of: phase) { _, p in if p != .active { voice.stop() } }
        .onChange(of: showing) { _, s in if !s { voice.stop() } }
        .task(id: "\(showing)\(phase == .active)\(model.pairing?.room ?? "")\(model.demo)") {
            board.setDemo(model.demo)
            if showing, phase == .active { await board.look() }
        }
        .onChange(of: model.pairing) { board.forget() }
    }

    private func tell(_ name: String) { board.draft = "@\(name) "; page = .chat; typing = true }

    private var notSetUp: some View {
        ContentUnavailableView {
            Label("One chat for everything", systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text("Say what you want done. The main chat on your Mac hands it to your agents, and what they need from you comes back here.")
        } actions: {
            Button("Connect Your Mac") { openClaude() }.buttonStyle(.borderedProminent)
            Button("Try the Demo") { model.startDemo() }.buttonStyle(.bordered)
        }
    }

    // MARK: The chat

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let n = board.note, n.off != true {
                        if n.said.isEmpty, board.sending.isEmpty { hello(n) }
                        ForEach(n.said) { SaidRow(said: $0, main: n, tell: tell) }
                        ForEach(board.sending) { SendingRow(s: $0) }
                        if n.busy { Working(note: n) }
                        NeedDeck()
                    } else if board.problem == nil {
                        ProgressView("Asking your Mac…").frame(maxWidth: .infinity).padding(.top, 120)
                    }
                    Color.clear.frame(height: 1).id("end")
                }.padding(.horizontal).padding(.top, 10)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .sizeChanges)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: last) { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) } }
            .safeAreaInset(edge: .top, spacing: 0) { notices }
            .safeAreaInset(edge: .bottom, spacing: 0) { if board.note?.off != true { composer } }
        }
    }
    /// What makes the chat scroll to its end.
    private var last: [String] { [board.note?.said.last?.id ?? "", board.sending.last?.id ?? "", board.needs.first?.id ?? "", "\(board.note?.busy == true)", "\((board.note?.typing?.count ?? 0) / 80)"] }

    /// Something in the way, and chats elsewhere that wait for you.
    @ViewBuilder private var notices: some View {
        let others = model.waitingAsks.filter { a in !board.asks.contains { $0.detail != nil && $0.detail == a.ask.detail } }.count
        VStack(spacing: 0) {
            if let p = board.problem {
                Label(p, systemImage: "wifi.exclamationmark").font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.vertical, 9)
            }
            if others > 0, board.note?.cards == nil {
                Button(action: openClaude) {
                    HStack { Label(others == 1 ? "Another chat needs you" : "\(others) other chats need you", systemImage: "hand.raised.fill"); Spacer(); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
                        .font(.footnote.weight(.semibold)).padding(.horizontal).padding(.vertical, 10).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.asking)
            }
        }.background(.bar)
    }

    private func hello(_ n: BoardNote) -> some View {
        VStack(spacing: 10) {
            GremletSprite(species: SpriteBook.standIn(for: n.face ?? "kindlet")).frame(width: 84, height: 84)
            Text("What do you want done?").font(.title3.weight(.semibold))
            Text("Say it in your own words. It goes to the right agents, and you only hear back when something is done or needs you.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.top, 90)
    }

    private var composer: some View {
        let empty = board.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, hearing = voice.listening("phone.main")
        return VStack(alignment: .leading, spacing: 8) {
            if !names.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) { ForEach(names, id: \.self) { n in Button("@" + n) { board.draft = "@\(n) " }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small).lineLimit(1) } }.padding(.horizontal)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("What do you want done?", text: $board.draft, axis: .vertical).lineLimit(1...7).focused($typing)
                    .padding(.horizontal, 14).padding(.vertical, 9).background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                // Speak instead of typing: the words go into the box, to check before you send.
                Button { typing = false; voice.toggle("phone.main", text: board.draft) { board.draft = $0 } } label: {
                    Image(systemName: hearing ? "stop.circle.fill" : "mic.circle.fill").font(.system(size: 34)).foregroundStyle(hearing ? .red : .secondary)
                        .symbolEffect(.pulse, isActive: hearing)
                }.accessibilityLabel(hearing ? "Stop listening" : "Speak your message")
                Button { voice.stop(); board.send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)) }.disabled(empty).accessibilityLabel("Send")
            }.padding(.horizontal)
            if hearing { Text("Listening… your words go into the box.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 22) }
            else if let p = voice.problem { Text(p).font(.footnote).foregroundStyle(.orange).padding(.horizontal, 22) }
        }.padding(.vertical, 8).background(.bar)
    }
    /// While you write "@…": who that could be.
    private var names: [String] {
        guard board.draft.hasPrefix("@"), let n = board.note else { return [] }
        let s = board.draft.dropFirst().lowercased(), all = n.groups.filter(\.tell).map(\.name) + n.rows.filter(\.tell).map(\.name)
        guard !all.contains(where: { s.hasPrefix($0.lowercased() + " ") }) else { return [] }
        var seen = Set<String>()
        return Array(all.filter { (s.isEmpty || $0.lowercased().contains(s)) && seen.insert($0.lowercased()).inserted }.prefix(12))
    }

    private static var startPage: Page {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "GremletsPage") == "board" { return .board }
        #endif
        return .chat
    }
}

extension Color {
    /// Something waits for your answer.
    static let asking = lit((0.76, 0.28, 0.10), (1.0, 0.60, 0.38))
    /// Somebody is at work.
    static let atWork = lit((0.13, 0.46, 0.26), (0.48, 0.82, 0.55))
    /// Dark enough to read on a light page, light enough on a dark one.
    private static func lit(_ l: (CGFloat, CGFloat, CGFloat), _ d: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: UIColor { t in let c = t.userInterfaceStyle == .dark ? d : l; return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1) })
    }
}

/// A Gremlet, or a leaf where the phone doesn't know whose it is.
private struct Face: View {
    var id: String?
    var state = "idle"
    var size: CGFloat = 36
    var body: some View {
        Group {
            if let id { GremletSprite(species: SpriteBook.standIn(for: id), doing: state == "working" ? .working : state == "needsYou" ? .playing : .wandering) }
            else { Image(systemName: "leaf.fill").foregroundStyle(.tertiary) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Who it is, and the project it's on.
private struct Named: View {
    var name: String
    var about: String?
    var says = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name + says).font(.subheadline.weight(.semibold))
            if let about { Text(about).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// How a chat is doing, in words.
private func stateName(_ s: String?) -> String? { switch s { case "needsYou": "Needs you"; case "working": "Working"; case "done": "Finished"; default: nil } }
private func stateColor(_ s: String?) -> Color { switch s { case "needsYou": .asking; case "working": .atWork; default: .secondary } }

/// Sub-agents: a dot each, and how many are back.
private struct Dots: View {
    var subs: [BoardNote.Sub]
    var body: some View {
        let out = subs.filter { !$0.back }.count, back = subs.count - out
        HStack(spacing: 5) {
            HStack(spacing: 3) { ForEach(0..<min(subs.count, 12), id: \.self) { i in Circle().fill(Color.atWork.opacity(i < out ? 1 : 0.35)).frame(width: 7, height: 7) } }
            Text(out == 0 ? "\(back) sub-agent\(back == 1 ? "" : "s") back" : "\(out) sub-agent\(out == 1 ? "" : "s") out" + (back > 0 ? ", \(back) back" : ""))
                .font(.caption.weight(.medium)).foregroundStyle(Color.atWork)
        }.accessibilityElement(children: .combine)
    }
}

/// An agent's words, with its code set apart. Long ones open up.
private struct ChatWords: View {
    var text: String
    @State private var open = false
    var body: some View {
        let long = text.count > 1400, t = long && !open ? String(text.prefix(1100)) + "…" : text
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(t.components(separatedBy: "```").enumerated()), id: \.offset) { i, s in
                if i % 2 == 1 {
                    // (The first line after ``` names the language.)
                    let code = s.firstIndex(of: "\n").map { String(s[s.index(after: $0)...]) } ?? s
                    ScrollView(.horizontal, showsIndicators: false) { Text(code.trimmingCharacters(in: .newlines)).font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding(10) }
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(Self.markdown(s.trimmingCharacters(in: .newlines))).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            if long { Button(open ? "Show less" : "Show all") { open.toggle() }.font(.caption.weight(.semibold)) }
        }
    }
    static func markdown(_ s: String) -> AttributedString {
        let l = s.components(separatedBy: "\n").map { l -> String in
            let t = l.drop { $0 == " " }
            if t.hasPrefix("#") { return "**" + t.drop { $0 == "#" || $0 == " " }.replacingOccurrences(of: "**", with: "") + "**" }
            return t.hasPrefix("- ") || t.hasPrefix("* ") ? String(l.prefix(l.count - t.count)) + "• " + t.dropFirst(2) : l
        }.joined(separator: "\n")
        return (try? AttributedString(markdown: l, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

private struct SaidRow: View {
    var said: BoardNote.Said
    var main: BoardNote
    var tell: (String) -> Void

    var body: some View {
        switch said.who {
        case .you: Yours(text: said.text)
        case .note: Text(said.text).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        case .agent:
            VStack(alignment: .leading, spacing: 8) {
                if let from = said.from {
                    HStack(alignment: .top, spacing: 9) {
                        Face(id: said.face, size: 44)
                        VStack(alignment: .leading, spacing: 6) {
                            Named(name: from, about: said.about)
                            ChatWords(text: said.text)
                            Button("Answer \(from)") { tell(from) }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small).lineLimit(1)
                        }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.atWork.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if !said.text.isEmpty {
                    HStack(alignment: .top, spacing: 9) { Face(id: main.face, size: 44); ChatWords(text: said.text).padding(.top, 11); Spacer(minLength: 0) }
                }
                ForEach(Array((said.given ?? []).enumerated()), id: \.offset) { _, g in handed(g) }
            }
        }
    }

    private func handed(_ g: BoardNote.Given) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Face(id: g.face, state: g.state ?? "idle", size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Named(name: g.name, about: g.about, says: " has this")
                    Spacer(minLength: 6)
                    if g.state == "working" || g.state == "needsYou" { Text(stateName(g.state) ?? "").font(.caption.weight(.medium)).foregroundStyle(stateColor(g.state)).fixedSize() }
                }
                Text(g.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                if let n = g.out { Dots(subs: Array(repeating: .init(what: ""), count: n)) }
            }
        }.padding(12).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.quaternary))
    }
}

private struct Yours: View {
    var text: String
    var body: some View {
        HStack {
            Spacer(minLength: 44)
            Text(text).textSelection(.enabled).padding(.horizontal, 13).padding(.vertical, 9)
                .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
    }
}

private struct SendingRow: View {
    @EnvironmentObject private var board: BoardStore
    var s: BoardSending
    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Yours(text: s.text).opacity(s.failed ? 1 : 0.6)
            if s.failed {
                HStack(spacing: 12) {
                    Text("Your Mac didn't get this.").foregroundStyle(Color.asking)
                    Button("Send Again") { board.again(s) }
                    Button("Remove") { board.drop(s) }.foregroundStyle(.secondary)
                }.font(.caption.weight(.medium))
            } else { Text("Sending…").font(.caption).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The main chat in the middle of something.
private struct Working: View {
    var note: BoardNote
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Face(id: note.face, state: "working", size: 44)
            VStack(alignment: .leading, spacing: 6) {
                if let t = note.typing { ChatWords(text: t) }
                else { HStack(spacing: 7) { ProgressView().controlSize(.small); Text(note.doing ?? "Thinking…").font(.subheadline).foregroundStyle(.secondary).lineLimit(2) } }
                if !note.subs.isEmpty { Dots(subs: note.subs) }
            }.padding(.top, 11)
            Spacer(minLength: 0)
        }
    }
}

/// An agent can't go on without you.
struct BoardAskCard: View {
    @EnvironmentObject private var board: BoardStore
    var ask: BoardNote.Ask
    @State private var picks: [String: Set<String>] = [:]
    @State private var own = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Face(id: ask.face, state: "needsYou", size: 40)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(ask.name) needs you" + (ask.about.map { " · " + $0 } ?? "")).font(.caption.weight(.semibold)).foregroundStyle(Color.asking)
                    Text(ask.title).font(.subheadline.weight(.semibold))
                }
            }
            if ask.questions.isEmpty { permission } else { questions }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.asking.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private var permission: some View {
        if let i = ask.picture.flatMap(UIImage.init(data:)) {
            Image(uiImage: i).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 280, alignment: .leading).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("The picture it wants to look at")
        }
        if let d = ask.detail {
            if ask.plan { ChatWords(text: d) }
            else {
                Text(d).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { choices }
            VStack(alignment: .leading, spacing: 8) { choices }
        }.buttonBorderShape(.capsule).lineLimit(1)
        reply("Or say what you'd rather") { board.answer(ask, "deny", trimmed) }
    }

    @ViewBuilder private var choices: some View {
        Button(ask.plan ? "Go Ahead" : "Allow") { board.answer(ask, "allow") }.buttonStyle(.borderedProminent).foregroundStyle(Color(uiColor: .systemBackground))
        if ask.always { Button("Always in This Chat") { board.answer(ask, "always") }.buttonStyle(.bordered) }
        Button("No") { board.answer(ask, "deny", trimmed.isEmpty ? nil : trimmed) }.buttonStyle(.bordered).tint(.secondary)
    }

    @ViewBuilder private var questions: some View {
        ForEach(Array(ask.questions.enumerated()), id: \.offset) { _, q in
            VStack(alignment: .leading, spacing: 7) {
                if q.text != ask.title { Text(q.text).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                ForEach(q.options, id: \.self) { o in
                    let on = picks[q.text]?.contains(o) == true
                    Button {
                        if q.many { if on { picks[q.text]?.remove(o) } else { picks[q.text, default: []].insert(o) } }
                        else { picks[q.text] = [o]; if ask.questions.count == 1 { send() } }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: on ? (q.many ? "checkmark.square.fill" : "largecircle.fill.circle") : q.many ? "square" : "circle").foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            Text(o).multilineTextAlignment(.leading); Spacer(minLength: 0)
                        }.font(.subheadline).padding(.horizontal, 12).frame(minHeight: 44).background(.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        if ask.questions.count > 1 || ask.questions.contains(where: \.many) {
            Button("Answer", action: send).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(!ready)
        }
        reply("Or your own answer", send)
    }

    private var trimmed: String { own.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func reply(_ hint: String, _ go: @escaping () -> Void) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(hint, text: $own, axis: .vertical).lineLimit(1...4).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 8)
                .background(.background, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            if !trimmed.isEmpty { Button(action: go) { Image(systemName: "arrow.up.circle.fill").font(.title) }.accessibilityLabel("Send this answer") }
        }
    }
    private var ready: Bool { !trimmed.isEmpty || ask.questions.allSatisfy { picks[$0.text]?.isEmpty == false } }
    private func send() {
        guard ready else { return }
        // Whatever you didn't pick gets your own words.
        board.answer(ask, "choose", BoardNote.picks(Dictionary(ask.questions.map { q in
            (q.text, picks[q.text].flatMap { p in p.isEmpty ? nil : q.options.filter(p.contains).joined(separator: ", ") } ?? trimmed)
        }, uniquingKeysWith: { a, _ in a })))
    }
}

/// What needs you, one at a time.
struct NeedDeck: View {
    @EnvironmentObject private var board: BoardStore
    @State private var at: String?
    var body: some View {
        let l = board.needs
        if let i = l.firstIndex(where: { $0.id == at }) ?? l.indices.first {
            VStack(alignment: .leading, spacing: 8) {
                if l.count > 1 {
                    HStack(spacing: 2) {
                        Text("\(i + 1) of \(l.count) need you").font(.footnote.weight(.semibold)).foregroundStyle(Color.asking).monospacedDigit()
                        Spacer()
                        turn("chevron.left", "The one before") { at = l[(i + l.count - 1) % l.count].id }
                        turn("chevron.right", "The next one") { at = l[(i + 1) % l.count].id }
                    }
                }
                switch l[i] {
                case .ask(let a): BoardAskCard(ask: a).id(a.id)
                case .card(let c): JobCard(card: c).id(c.id + c.mark)
                }
            }
        }
    }
    private func turn(_ i: String, _ t: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: i).font(.subheadline.weight(.semibold)).frame(width: 44, height: 36).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.tint).accessibilityLabel(t)
    }
}

/// A job that asks something in words, or one that stopped.
private struct JobCard: View {
    @EnvironmentObject private var board: BoardStore
    var card: BoardNote.Card
    @State private var own = ""
    private var trimmed: String { own.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let stuck = card.kind == "stuck", line = card.line ?? (stuck ? "It stopped." : "It's waiting for you.")
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Face(id: card.face, state: "needsYou", size: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Text(card.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text((stuck ? "Stopped " : "Asked ") + SceneState.ago(card.at)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Menu { Button(stuck ? "Drop This Job" : "Mark as Handled", systemImage: "checkmark") { board.deal(card, "dismiss") } } label: { Image(systemName: "ellipsis").frame(width: 40, height: 40).contentShape(Rectangle()) }.accessibilityLabel("More for \(card.title)")
            }
            Text(ChatWords.markdown(line)).font(line.count > 160 ? .body : .title3.weight(.semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if stuck {
                if let u = card.until { Text("It goes on by itself after \(Date(timeIntervalSince1970: u).formatted(date: .omitted, time: .shortened)).").font(.footnote).foregroundStyle(.secondary) }
                HStack(spacing: 8) { big(card.until == nil ? "Carry On" : "Try Now", true) { board.deal(card, "again") }; big("Drop It", false) { board.deal(card, "dismiss") } }
            } else if card.canAnswer {
                if let h = card.hint {
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Answer \u{201C}\(h)\u{201D}") { board.deal(card, "answer", h) }.buttonStyle(.bordered).buttonBorderShape(.capsule).lineLimit(2)
                        if let b = card.because { Text("You said: \u{201C}\(b)\u{201D}").font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }
                if card.yesNo { HStack(spacing: 8) { big("Yes", true) { board.deal(card, "answer", "Yes") }; big("No", false) { board.deal(card, "answer", "No") } } }
                HStack(alignment: .bottom, spacing: 6) {
                    TextField(card.yesNo ? "Or write your answer" : "Your answer", text: $own, axis: .vertical).lineLimit(1...4).padding(.horizontal, 13).padding(.vertical, 10)
                        .background(.background, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    if !trimmed.isEmpty { Button { board.deal(card, "answer", trimmed) } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)) }.accessibilityLabel("Send this answer") }
                }
            } else { Text("Answer this one on your Mac.").font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.asking.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    private func big(_ t: String, _ first: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(t).font(.headline).frame(maxWidth: .infinity, minHeight: 48).foregroundStyle(first ? Color(uiColor: .systemBackground) : .primary)
                .background(first ? AnyShapeStyle(Color.atWork) : AnyShapeStyle(.background), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// The jobs that don't need you, a line each.
private struct JobLines: View {
    @EnvironmentObject private var board: BoardStore
    @Binding var reading: TranscriptRef?
    var body: some View {
        let l = board.cards, busy = l.filter { $0.kind == "working" || $0.kind == "sending" }, done = l.filter { $0.kind == "finished" }
        if !busy.isEmpty { part("Working") { ForEach(busy) { line($0) } } }
        if !done.isEmpty { part("Finished") { ForEach(done.prefix(6)) { line($0) } } }
    }
    private func part<C: View>(_ t: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.headline); rows() }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func line(_ c: BoardNote.Card) -> some View {
        HStack(spacing: 10) {
            Face(id: c.face, state: c.kind == "finished" ? "idle" : "working", size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(c.kind == "sending" ? "On its way" : (c.line ?? c.who).split(whereSeparator: \.isNewline).joined(separator: " ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if c.kind == "finished" { Button { board.deal(c, "dismiss") } label: { Image(systemName: "checkmark").font(.footnote.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear \(c.title)") }
        }.frame(minHeight: 48).accessibilityElement(children: .combine)
    }
}

/// Every project with who looks after it, the other chats in it, and whoever they've sent out.
private struct BoardPage: View {
    @EnvironmentObject private var board: BoardStore
    @Binding var reading: TranscriptRef?
    var tell: (String) -> Void
    @State private var search = ""
    @State private var wide: Set<String> = []
    @State private var opened: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let p = board.problem { Label(p, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary) }
                if let n = board.note, n.off != true {
                    levels(n)
                    NeedDeck()
                    if search.isEmpty { JobLines(reading: $reading) }
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Find any chat", text: $search).autocorrectionDisabled()
                        if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Clear the search") }
                    }.padding(.horizontal, 12).padding(.vertical, 9).background(.background.secondary, in: Capsule())
                    let l = n.found(search)
                    if l.isEmpty { Text(search.isEmpty ? "No chats yet. Say what you want done, and the first agent joins." : "No chat mentions that.").foregroundStyle(.secondary).padding(.top, 6) }
                    ForEach(l) { card($0) }
                } else if board.problem == nil { ProgressView("Asking your Mac…").frame(maxWidth: .infinity).padding(.top, 120) }
            }.padding()
        }.scrollDismissesKeyboard(.interactively)
    }

    private func levels(_ n: BoardNote) -> some View {
        HStack(alignment: .top, spacing: 6) {
            level("You", n.needs == 0 ? "All clear" : "\(n.needs) waiting", n.needs > 0 ? .asking : .secondary); arrow
            level("Main chat", n.busy ? "Thinking" : "Ready", n.busy ? .atWork : .secondary); arrow
            level("Agents", n.working == 0 ? "Resting" : "\(n.working) working", n.working > 0 ? .atWork : .secondary); arrow
            level("Sub-agents", n.out == 0 ? "None out" : "\(n.out) out", n.out > 0 ? .atWork : .secondary)
        }.frame(maxWidth: .infinity).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private var arrow: some View { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary).padding(.top, 5).accessibilityHidden(true) }
    private func level(_ t: String, _ d: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(t).font(.footnote.weight(.semibold)); Text(d).font(.caption).foregroundStyle(c) }
            .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func card(_ g: BoardNote.Group) -> some View {
        // Whoever is up is always there; of the resting ones only the latest, until you ask for the rest.
        let all = !search.isEmpty || wide.contains(g.id), first = g.rows.filter { $0.state != "idle" || $0.leads }
        let rest = g.rows.filter { $0.state == "idle" && !$0.leads }, shown = first + (all ? rest : Array(rest.prefix(first.isEmpty ? 1 : 0))), more = g.rows.count - shown.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(g.name).font(.headline).lineLimit(1)
                Spacer()
                if g.tell { Button("Tell it") { tell(g.name) }.font(.subheadline.weight(.semibold)).frame(minHeight: 32) }
            }.padding(.horizontal, 14).padding(.top, 9)
            ForEach(shown) { row($0) }
            if search.isEmpty, more > 0 || all {
                Button { if all { wide.remove(g.id) } else { wide.insert(g.id) } } label: {
                    Text(all ? "Show less" : "\(more) \(shown.isEmpty ? "" : "more ")resting").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 14).frame(minHeight: 36).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if all, g.more > 0 { Text("\(g.more) older on your Mac").font(.caption).foregroundStyle(.tertiary).padding(.horizontal, 14).padding(.bottom, 4) }
        }.padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func row(_ r: BoardNote.Row) -> some View {
        let up = r.state != "idle"
        return VStack(alignment: .leading, spacing: 4) {
            Button { reading = TranscriptRef(session: r.id, project: r.name, board: true) } label: {
                HStack(alignment: .top, spacing: 9) {
                    Face(id: r.face, state: r.state, size: up ? 46 : 34).frame(width: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(r.name).font(.subheadline.weight(up ? .semibold : .regular)).lineLimit(1)
                            Spacer(minLength: 6)
                            if let s = stateName(r.state) { Text(s).font(.caption.weight(.medium)).foregroundStyle(stateColor(r.state)).fixedSize() }
                            else { Text(SceneState.ago(r.at)).font(.caption).foregroundStyle(.secondary).fixedSize() }
                        }
                        if up, let note = r.note { Text(note).font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading) }
                        if let p = r.place { Text(p).font(.caption2).foregroundStyle(.tertiary) }
                    }.padding(.top, up ? 5 : 7)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !r.subs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Button { if opened.remove(r.id) == nil { opened.insert(r.id) } } label: {
                        HStack(spacing: 6) { Dots(subs: r.subs); Image(systemName: opened.contains(r.id) ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary) }.frame(minHeight: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if opened.contains(r.id) {
                        ForEach(Array(r.subs.enumerated()), id: \.offset) { _, s in
                            HStack(spacing: 7) { Circle().fill(Color.atWork.opacity(s.back ? 0.35 : 1)).frame(width: 7, height: 7); Text(s.what).font(.footnote).foregroundStyle(s.back ? .secondary : .primary).lineLimit(1) }
                        }
                    }
                }.padding(.leading, 55)
            }
        }.padding(.horizontal, 14).padding(.vertical, 6)
            .contextMenu {
                if r.tell { Button("Tell It Something", systemImage: "text.bubble") { tell(r.name) } }
                if r.state == "working", r.tell { Button("Stop", systemImage: "stop.circle", role: .destructive) { board.stop(r.id) } }
            }
    }
}
