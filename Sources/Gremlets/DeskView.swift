import SwiftUI
import GremletsCore

// The hub, the front page of the Gremlets window: the one thing that needs you now on top, the one chat you talk to
// under it, and beside them a line for everything else that's moving. Nothing is on it twice, and nothing that's
// resting is on it at all (that's what All chats is for).

struct DeskView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    var focus: FocusState<AgentsView.Field?>.Binding

    var body: some View {
        if let lead = team.team.lead {
            GeometryReader { g in
                HStack(spacing: 0) {
                    MateChat(m: m, team: team, id: lead.id, focus: focus).id(lead.id).frame(maxWidth: .infinity)
                    HubBoard(m: m, team: team).frame(width: min(340, max(250, g.size.width * 0.31)))
                }
            }
        } else { Color.clear }
    }
}

/// Who a chat has sent out: a dot each, and how many are back.
struct SubRow: View {
    let subs: [SubAgent]
    var body: some View {
        let out = subs.filter { !$0.back }, back = subs.count - out.count
        HStack(spacing: 5) {
            HStack(spacing: 2.5) { ForEach(subs.sorted { !$0.back && $1.back }.prefix(14)) { a in Circle().fill(a.back ? Color.leaf.opacity(0.35) : .leaf).frame(width: 6, height: 6) } }
            Text(out.isEmpty ? "\(back) helper\(back == 1 ? "" : "s") back" : "\(out.count) helper\(out.count == 1 ? "" : "s") out" + (back > 0 ? ", \(back) back" : "")).font(rounded(12, .medium)).foregroundColor(.leafDark)
        }.help(subs.prefix(30).map { ($0.back ? "Back: " : "Out: ") + $0.what }.joined(separator: "\n")).accessibilityElement(children: .combine)
    }
}

/// One thing that needs you: a question with buttons, a question in words, or something that stopped.
enum Need: Identifiable {
    case ask(AgentChat, LiveAsk), desk(AgentChat, DeskAsk), card(HubCard)
    var id: String { switch self { case .ask(_, let a): return a.id; case .desk(_, let a): return a.id; case .card(let c): return c.id } }
    var chat: String { switch self { case .ask(let c, _), .desk(let c, _): return c.id; case .card(let c): return c.chat } }
    var title: String { switch self { case .ask(let c, _), .desk(let c, _): return c.title; case .card(let c): return c.title } }
    var short: String {
        switch self { case .ask(_, let a): return a.questions.first?.text ?? a.title; case .desk(_, let a): return a.title; case .card(let c): return c.line ?? c.status }
    }
}

extension AgentsModel {
    /// Everything that needs you, what holds somebody up right now first.
    var needsYouNow: [Need] {
        let lead = team.team.lead?.chatID
        let mine = chats.compactMap { c -> Need? in guard c.source == .here, c.id != lead, let a = team.status[String(c.id.dropFirst(5))]?.asks.first else { return nil }; return .ask(c, a) }
        let others = chats.compactMap { c in asks[c.conversation].map { Need.desk(c, $0) } }
        return mine + others + cards.filter { ($0.kind == .waiting || $0.kind == .stuck) && !isAsking($0) }.map(Need.card)
    }
    /// The same cards for the iPhone, where permission questions have cards of their own.
    var phoneCards: [HubCard] { cards.filter { !isAsking($0) } }
    func step(_ n: Int) {
        let l = needsYouNow; guard !l.isEmpty else { return }
        let i = l.firstIndex { $0.id == need } ?? 0; need = l[(i + n + l.count) % l.count].id
    }
}

/// The one thing to decide now, big enough to see from across the room, and answered right there.
struct FocusCard: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    @ObservedObject var hints: SuggestModel
    @State private var own = ""
    @State private var whole = false
    @FocusState private var typing: Bool

    var body: some View {
        let l = m.needsYouNow
        if let i = l.firstIndex(where: { $0.id == m.need }) ?? l.indices.first {
            let n = l[i], c = m.chats.first { $0.id == n.chat }
            HStack(alignment: .top, spacing: 18) {
                if let c { Keeper(chat: c, species: m.keeper(c), size: 76).frame(width: 84).padding(.top, 2) }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Button { if let c { m.show(c) } } label: { Text(about(n, c)).font(rounded(12.5)).foregroundColor(.soft).lineLimit(1).contentShape(Rectangle()) }.buttonStyle(.plain).help("Open this chat")
                        Spacer(minLength: 8)
                        if l.count > 1 {
                            Text("\(i + 1) of \(l.count)").font(rounded(12.5, .medium)).foregroundColor(.soft).monospacedDigit()
                            turn("chevron.left", "The one before", "[") { m.step(-1) }; turn("chevron.right", "The next one", "]") { m.step(1) }
                        }
                    }
                    switch n {
                    case .ask(let c, let a): AskCard(team: team, key: String(c.id.dropFirst(5)), ask: a, big: true)
                    case .desk(_, let a): DeskAskCard(m: m, ask: a, big: true)
                    case .card(let k): plain(k, c)
                    }
                }
            }
            .padding(18).background(RoundedRectangle(cornerRadius: 18).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.berry.opacity(0.45)))
            .id(n.id).onChange(of: n.id) { _ in own = ""; whole = false }.accessibilityElement(children: .contain)
        }
    }

    private func turn(_ icon: String, _ help: String, _ key: KeyEquivalent, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundColor(.moss).frame(width: 26, height: 24).background(RoundedRectangle(cornerRadius: 7).fill(Color.mint)) }.buttonStyle(.plain).help(help).accessibilityLabel(help).keyboardShortcut(key, modifiers: .command)
    }
    private func about(_ n: Need, _ c: AgentChat?) -> String {
        guard case .card(let k) = n else { return [c?.title, c?.project].compactMap { $0 }.joined(separator: ", ") }
        let who = k.errand == nil || k.who == k.title ? [k.title, k.project] : [k.title, k.who]
        return who.joined(separator: ", ") + (k.kind == .stuck ? ", stopped " : ", asked ") + AgentBoard.ago(k.at, now: Date().timeIntervalSince1970)
    }

    @ViewBuilder private func plain(_ k: HubCard, _ c: AgentChat?) -> some View {
        let all = m.errand(k)?.result, q = k.line ?? (k.kind == .stuck ? "It stopped." : "It's waiting for you.")
        Text(q).font(rounded(q.count > 150 ? 15 : 19, .semibold)).foregroundColor(.ink).lineLimit(6).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        if let all, k.kind == .waiting, all.count > q.count + 40 {
            if whole { ScrollView { Words(text: all).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true) }
            Button(whole ? "Just the question" : "Read all of it") { whole.toggle() }.buttonStyle(.plain).font(rounded(12.5, .medium)).foregroundColor(.leafDark)
        }
        if k.kind == .stuck {
            if let u = m.errand(k)?.pausedUntil { Text("It goes on by itself after \(Date(timeIntervalSince1970: u).formatted(date: .omitted, time: .shortened)).").font(rounded(13)).foregroundColor(.soft) }
            HStack(spacing: 8) {
                Button(m.errand(k)?.pausedUntil == nil ? "Carry on" : "Try now") { m.again(k) }.buttonStyle(Big(primary: true)).frame(maxWidth: 170)
                if let c, c.source == .app { Button("Open the chat") { m.open(c) }.buttonStyle(Big()).frame(maxWidth: 150) }
                Button("Drop it") { m.dismiss(k) }.buttonStyle(Big()).frame(maxWidth: 110)
                Spacer(minLength: 0)
            }
        } else if c?.source != .codex {
            if let s = m.hint(k) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button("Answer \u{201C}\(s.answer)\u{201D}") { m.answer(k, s.answer) }.buttonStyle(Pill(primary: true)).lineLimit(1)
                    Text("You said: \u{201C}\(s.because)\u{201D}").font(rounded(12.5)).foregroundColor(.soft).lineLimit(2)
                    Spacer(minLength: 0)
                    Button { m.hints.forget(SuggestModel.key(k.chat, k.line ?? "")) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(.soft) }.buttonStyle(.plain).help("Not that").accessibilityLabel("Not that")
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                if Hub.yesNo(k.line) {
                    Button("Yes") { m.answer(k, "Yes") }.buttonStyle(Big(primary: true)).frame(width: 92)
                    Button("No") { m.answer(k, "No") }.buttonStyle(Big()).frame(width: 78)
                }
                TextField(Hub.yesNo(k.line) ? "Or write your answer" : "Your answer", text: $own, axis: .vertical).textFieldStyle(.plain).font(rounded(14)).lineLimit(1...5).focused($typing).onSubmit { send(k) }
                    .padding(.horizontal, 12).padding(.vertical, 10).background(RoundedRectangle(cornerRadius: 10).fill(Color.paper)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.edge))
                if !own.isEmpty || !Hub.yesNo(k.line) { Button("Send") { send(k) }.buttonStyle(Big(primary: true)).frame(width: 78).disabled(own.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                Menu {
                    if let c { Button("Open the chat") { m.open(c) } }
                    Button(k.errand == nil ? "Mark as handled" : "Drop this job") { m.dismiss(k) }
                } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)) }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.soft).fixedSize().padding(.bottom, 11).accessibilityLabel("More for \(k.title)")
            }
        } else if let c { Button("Open the chat") { m.open(c) }.buttonStyle(Big(primary: true)).frame(maxWidth: 170) }
    }
    private func send(_ k: HubCard) { let t = own.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }; own = ""; m.answer(k, t) }
}

/// Everything else that's moving, one quiet line each.
struct HubBoard: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    @State private var allDone = false

    var body: some View {
        let l = m.cards, busy = l.filter { $0.kind == .working || $0.kind == .sending }, done = l.filter { $0.kind == .finished }
        let need = m.needsYouNow, now = need.first { $0.id == m.need }?.id ?? need.first?.id, later = need.filter { $0.id != now }
        let next = m.book.plans.filter { ($0.lane == .now || $0.lane == .next) && $0.chat == nil }
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                if need.isEmpty, busy.isEmpty, next.isEmpty, done.isEmpty { quiet }
                if !later.isEmpty { part("Also needs you") { ForEach(later) { n in
                    BoardRow(m: m, chat: n.chat, title: n.title, line: n.short, loud: true) { m.need = n.id }
                } } }
                if !busy.isEmpty { part("Working") { ForEach(busy) { k in BoardRow(m: m, chat: k.chat, title: k.title, line: doing(k), card: k) { open(k) } } } }
                if !next.isEmpty { part("Up next") { ForEach(next.prefix(6)) { p in
                    HStack(spacing: 10) {
                        Text(p.text).font(rounded(13.5)).foregroundColor(.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button("Start") { m.start(p) }.buttonStyle(Pill()).help("Your main chat hands it to the right agent.")
                    }.padding(.vertical, 7)
                } } }
                if !done.isEmpty {
                    part("Finished", clear: true) {
                        ForEach(allDone ? done : Array(done.prefix(5))) { k in BoardRow(m: m, chat: k.chat, title: k.title, line: k.line ?? "", card: k) { open(k) } }
                        if done.count > 5 { Button(allDone ? "Show fewer" : "\(done.count - 5) more") { allDone.toggle() }.buttonStyle(.plain).font(rounded(12.5, .medium)).foregroundColor(.leafDark).padding(.top, 6) }
                    }
                }
            }.padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 20)
        }.frame(maxHeight: .infinity, alignment: .top).background(Color.side)
    }

    private func open(_ k: HubCard) { if let c = m.chats.first(where: { $0.id == k.chat }) { m.show(c) } }
    private func doing(_ k: HubCard) -> String {
        if let q = k.quiet { return "No sign of life for \(Int(q / 60)) min. Gremlets keeps an eye on it." }
        if k.kind == .sending { return m.outbox.first { $0.chat == k.chat }?.where(now: Date().timeIntervalSince1970) ?? "Handed over after the step it's on" }
        return k.line.flatMap { $0.isEmpty ? nil : $0 } ?? "Started \(AgentBoard.ago(k.at, now: Date().timeIntervalSince1970))"
    }
    private func part<C: View>(_ t: String, clear: Bool = false, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(t).font(rounded(13, .semibold)).foregroundColor(.moss); Spacer(); if clear { Button("Clear") { m.clearFinished() }.buttonStyle(.plain).font(rounded(12.5, .medium)).foregroundColor(.leafDark).help("Takes them off the hub. The chats stay as they are.") } }.padding(.bottom, 2)
            rows()
        }
    }
    private var quiet: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(m.ready ? "Nobody is working" : "Reading your chats…").font(rounded(15, .semibold)).foregroundColor(.moss)
            if m.ready { Text("Say what you want done. Each job shows up here until its answer is back.").font(rounded(13)).foregroundColor(.soft).fixedSize(horizontal: false, vertical: true) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BoardRow: View {
    @ObservedObject var m: AgentsModel
    let chat: String, title: String, line: String
    var card: HubCard? = nil
    var loud = false
    let go: () -> Void
    @State private var over = false
    var body: some View {
        let c = m.chats.first { $0.id == chat }
        HStack(spacing: 4) {
            Button(action: go) {
                HStack(alignment: .center, spacing: 9) {
                    if let c { Keeper(chat: c, species: m.keeper(c), size: 32) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(rounded(13.5, .medium)).foregroundColor(.ink).lineLimit(1)
                        Text(line.split(whereSeparator: \.isNewline).joined(separator: " ")).font(rounded(12)).foregroundColor(loud || card?.quiet != nil ? .berry : .soft).lineLimit(1)
                        if let c, !c.subs.isEmpty, card?.kind == .working { SubRow(subs: c.subs).padding(.top, 2) }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(title + "\n" + DeskText.clip(line, 400))
            if let k = card { menu(k, c).opacity(over ? 1 : 0.001) }
        }.padding(.vertical, 6).padding(.horizontal, 6).background(RoundedRectangle(cornerRadius: 9).fill(over ? Color.mint.opacity(0.6) : .clear)).padding(.horizontal, -6).onHover { over = $0 }
    }
    private func menu(_ k: HubCard, _ c: AgentChat?) -> some View {
        Menu {
            if let c { Button("Open the chat") { m.open(c) }; if c.source != .codex, !c.gone { Button("Tell it something") { m.address(c.title) } } }
            if let c, c.state == .working, c.source != .codex { Button("Stop") { m.stop(c) } }
            Button(k.kind == .finished ? "Clear" : "Drop this job") { m.dismiss(k) }.disabled(k.errand == nil && k.kind == .working)
        } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundColor(.soft) }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.soft).fixedSize().accessibilityLabel("More for \(k.title)")
    }
}

/// The white (or dark) plate things lie on.
struct Plate: ViewModifier {
    var on = false
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 14).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? Color.berry.opacity(0.55) : .edge))
    }
}

/// A button you can't miss.
struct Big: ButtonStyle {
    var primary = false, narrow = false
    var height: CGFloat = 38
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(rounded(14, .semibold)).lineLimit(1).frame(maxWidth: narrow ? 42 : .infinity).frame(height: height)
            .foregroundColor(primary ? .white : .moss).background(RoundedRectangle(cornerRadius: 10).fill(primary ? Color.go : .mint))
            .opacity(on ? c.isPressed ? 0.75 : 1 : 0.45).contentShape(RoundedRectangle(cornerRadius: 10))
    }
}
