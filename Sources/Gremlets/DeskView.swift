import SwiftUI
import GremletsCore

// The front page of the Agents window: the one chat you talk to, and beside it everybody there is, by project.

struct DeskView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    var focus: FocusState<AgentsView.Field?>.Binding

    var body: some View {
        if let lead = team.team.lead {
            GeometryReader { g in
                HStack(spacing: 0) {
                    MateChat(m: m, team: team, id: lead.id, focus: focus).id(lead.id).frame(maxWidth: .infinity)
                    Rectangle().fill(Color.edge).frame(width: 1)
                    BoardView(m: m, team: team, lead: lead).frame(width: min(460, max(330, g.size.width * 0.44)))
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
            Text(out.isEmpty ? "\(back) sub-agent\(back == 1 ? "" : "s") back" : "\(out.count) sub-agent\(out.count == 1 ? "" : "s") out" + (back > 0 ? ", \(back) back" : "")).font(rounded(11, .medium)).foregroundColor(.leafDark)
        }.help(subs.prefix(30).map { ($0.back ? "Back: " : "Out: ") + $0.what }.joined(separator: "\n")).accessibilityElement(children: .combine)
    }
}

/// Every project with whoever leads it, their sub-agents and every other chat in it.
struct BoardView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    let lead: Teammate
    /// Projects showing all their chats, and chats showing what their sub-agents do.
    @State private var wide: Set<String> = []
    @State private var opened: Set<String> = []
    @FocusState private var finding: Bool

    private var groups: [AgentBoard.Group] { AgentBoard.groups(m.chats, book: m.book, leads: Set(team.team.mates.filter(\.looksAfter).map(\.chatID)), main: lead.chatID) }

    var body: some View {
        let l = groups, found = m.search.trimmingCharacters(in: .whitespaces).isEmpty ? nil : AgentBoard.list(m.chats, book: m.book, filter: .all, search: m.search, hits: Set(m.chats.filter { m.hits[$0.conversation] != nil }.map(\.id))).filter { $0.id != lead.chatID }
        VStack(alignment: .leading, spacing: 10) {
            levels(l)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.soft).font(.system(size: 11))
                TextField("Find any chat", text: $m.search).textFieldStyle(.plain).focused($finding)
                if !m.search.isEmpty { Button { m.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.soft) }.buttonStyle(.plain).accessibilityLabel("Clear the search") }
            }.padding(.horizontal, 10).frame(height: 29).background(Capsule().fill(.white)).overlay(Capsule().stroke(Color.edge))
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 9) {
                    if let found {
                        if found.isEmpty { Text("No chat mentions that.").foregroundColor(.soft).padding(.top, 6) }
                        VStack(spacing: 0) { ForEach(found.prefix(40)) { c in row(c, hit: m.hits[c.conversation]) } }.modifier(Card())
                    } else if l.isEmpty { Text(m.ready ? "No chats yet. Say what you want done, and the first agent joins." : "Reading your chats…").foregroundColor(.soft).padding(.top, 6) }
                    else { ForEach(l) { card($0) } }
                }.padding(.bottom, 16)
            }
        }.font(rounded(13)).padding(.horizontal, 14).padding(.top, 18).frame(maxHeight: .infinity, alignment: .top).background(Color.white.opacity(0.35))
    }

    /// You, the main chat, whoever leads a project, and their sub-agents: how many are up at each level.
    private func levels(_ l: [AgentBoard.Group]) -> some View {
        let all = l.flatMap(\.everyone), out = all.reduce(0) { $0 + $1.subs.filter { !$0.back }.count }
        let needs = all.filter { $0.state == .needsYou }.count, busy = all.filter { $0.state == .working }.count, done = all.filter { $0.state == .done }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                level("You", needs == 0 ? "Nothing waiting" : "\(needs) waiting", needs > 0 ? .berry : .soft) { m.nextWaiting() }
                chevron
                level("Main chat", team.status[lead.id]?.busy == true ? "Thinking" : "Ready", .leafDark) { m.talkFocus += 1 }
                chevron
                level("Agents", busy == 0 ? "Resting" : "\(busy) working", busy > 0 ? .leafDark : .soft) { m.page = .chats(.state(.working)) }
                chevron
                level("Sub-agents", out == 0 ? "None out" : "\(out) out", out > 0 ? .leafDark : .soft) { opened.formUnion(all.filter { !$0.subs.isEmpty }.map(\.id)) }
            }
            if done > 0 { Button { m.page = .chats(.state(.done)) } label: { Text("\(done) finished since you looked").font(rounded(11.5)).foregroundColor(.soft) }.buttonStyle(.plain) }
        }
    }
    private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundColor(.soft.opacity(0.6)) }
    private func level(_ t: String, _ d: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { VStack(alignment: .leading, spacing: 1) { Text(t).font(rounded(12, .semibold)).foregroundColor(.moss); Text(d).font(rounded(11)).foregroundColor(c) }.lineLimit(1).fixedSize().contentShape(Rectangle()) }.buttonStyle(.plain)
    }

    private struct Card: ViewModifier {
        func body(content: Content) -> some View { content.background(RoundedRectangle(cornerRadius: 12).fill(.white)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.edge)) }
    }

    private func card(_ g: AgentBoard.Group) -> some View {
        // Whoever is up is always there; of the resting ones only the latest, until you ask for the rest.
        let all = wide.contains(g.id), up = g.chats.filter { $0.state != .idle }, resting = g.chats.filter { $0.state == .idle }
        let shown = up + (all ? resting : Array(resting.prefix(g.up > 0 ? 0 : g.lead == nil ? 1 : 0))), more = g.chats.count - shown.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { m.search = ""; m.page = .chats(.project(g.name)) } label: { Text(g.name).font(rounded(13.5, .semibold)).foregroundColor(.moss).lineLimit(1) }.buttonStyle(.plain).help("Every chat in \(g.name)")
                Spacer(minLength: 4)
                if g.folder != nil || g.lead != nil { Button("Tell it") { m.address(g.name) }.buttonStyle(.plain).font(rounded(12, .semibold)).foregroundColor(.leafDark).help("Writes @\(g.name) in the main chat, so it goes straight there.") }
            }.padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 3)
            if let x = g.lead { row(x) }
            ForEach(shown) { row($0) }
            if more > 0 || all && !resting.isEmpty {
                Button { if all { wide.remove(g.id) } else { wide.insert(g.id) } } label: { Text(all ? "Show less" : "\(more) \(shown.isEmpty && g.lead == nil ? "" : "more ")resting").font(rounded(11.5)).foregroundColor(.soft).padding(.horizontal, 12).padding(.vertical, 5).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }.padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .leading).modifier(Card())
    }

    private func row(_ c: AgentChat, hit: String? = nil) -> some View {
        let up = c.state != .idle, note = hit.flatMap { $0.isEmpty ? nil : $0 } ?? (up ? c.note : nil)
        return VStack(alignment: .leading, spacing: 3) {
            Button { m.show(c) } label: {
                HStack(alignment: .top, spacing: 7) {
                    Keeper(chat: c, species: m.keeper(c), size: up ? 32 : 24).frame(width: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(c.title).font(rounded(12.5, up ? .semibold : .regular)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(up ? c.state.title : AgentBoard.age(c.lastActive, now: Date().timeIntervalSince1970)).font(rounded(11, up ? .medium : .regular)).foregroundColor(c.state == .needsYou ? .berry : c.state == .working ? .leafDark : .soft).fixedSize()
                        }
                        if let note { Text(note).font(rounded(11.5)).foregroundColor(.soft).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                    }.padding(.top, up ? 3 : 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !c.subs.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Button { if opened.remove(c.id) == nil { opened.insert(c.id) } } label: { HStack(spacing: 5) { SubRow(subs: c.subs); Image(systemName: opened.contains(c.id) ? "chevron.down" : "chevron.right").font(.system(size: 7, weight: .bold)).foregroundColor(.soft) }.contentShape(Rectangle()) }.buttonStyle(.plain)
                    if opened.contains(c.id) { ForEach(c.subs.prefix(20)) { a in HStack(spacing: 6) { Circle().fill(a.back ? Color.leaf.opacity(0.35) : .leaf).frame(width: 6, height: 6); Text(a.what).font(rounded(11.5)).foregroundColor(a.back ? .soft : .ink).lineLimit(1) } } }
                }.padding(.leading, 47)
            }
        }.padding(.horizontal, 10).padding(.vertical, 4)
        .contextMenu {
            Button("Open") { m.open(c) }
            if c.source != .codex, !c.gone { Button("Tell it something") { m.address(c.title) } }
            if c.state == .working, c.source != .codex { Button("Stop") { m.stop(c) } }
            if c.state == .needsYou || c.state == .done { Button("Mark as handled") { m.handled(c) } }
            Button(m.book.pinned.contains(c.id) ? "Unpin" : "Pin") { m.pin(c) }
            if !c.archived, c.source != .here { Button("Tidy away") { m.tidy(c) } }
        }
    }
}
