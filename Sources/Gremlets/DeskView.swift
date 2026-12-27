import ServiceManagement
import SwiftUI
import GremletsCore

// The front page of the Agents window: the lead you talk to, with everything that's going on beside it. Before there's
// a team, the page that sets one up.

struct DeskView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    var focus: FocusState<AgentsView.Field?>.Binding

    var body: some View {
        if let lead = team.team.lead {
            HStack(spacing: 0) {
                MateChat(m: m, team: team, id: lead.id, focus: focus).id(lead.id)
                Rectangle().fill(Color.edge).frame(width: 1)
                NowPanel(m: m, team: team, lead: lead).frame(width: 312)
            }
        } else { SetupView(m: m, team: team) }
    }
}

// MARK: Setting up

struct SetupView: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    @State private var picked: Set<String>?
    @State private var more: [String] = []
    @State private var trust = Teammate.Trust.ask
    @State private var login = false

    private var found: [AgentBoard.Project] { m.orphans }
    /// The ones you've used lately are ticked.
    private var chosen: Set<String> { picked ?? Set(found.filter { Date().timeIntervalSince1970 - $0.latest < 30 * 86400 }.prefix(8).compactMap(\.folder)) }

    var body: some View {
        let on = chosen, l = found
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Let's make your team").font(rounded(26, .semibold)).foregroundColor(.moss)
                    Text("You talk to one lead. It hands the work to the agent who looks after that project, and tells you how it went.").font(rounded(14)).foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Your projects").font(rounded(14, .semibold)).foregroundColor(.moss)
                        Spacer()
                        if !l.isEmpty { Button(on.count >= l.count ? "None" : "All") { picked = on.count >= l.count ? Set(more) : Set(l.compactMap(\.folder) + more) }.buttonStyle(.plain).font(rounded(12, .medium)).foregroundColor(.leafDark) }
                    }
                    VStack(spacing: 0) {
                        if l.isEmpty, more.isEmpty { Text(!team.team.mates.isEmpty ? "Everyone on your team is still here. This brings back a lead." : m.ready ? "None found yet. Add a folder to start with." : "Looking for them…").foregroundColor(.soft).padding(14).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(l, id: \.name) { p in row(p.folder ?? "", p.name, "\(p.count) chat\(p.count == 1 ? "" : "s") · \(ago(p.latest))", on) }
                        ForEach(more, id: \.self) { f in row(f, (f as NSString).lastPathComponent, (f as NSString).abbreviatingWithTildeInPath, on) }
                    }.background(RoundedRectangle(cornerRadius: 12).fill(.white)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.edge))
                    Button("Add a folder…") {
                        for f in AgentsModel.chooseFolders() { if !l.contains(where: { $0.folder == f }), !more.contains(f) { more.append(f) }; picked = chosen.union([f]) }
                    }.buttonStyle(Pill())
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("What they may do on their own").font(rounded(14, .semibold)).foregroundColor(.moss)
                    TrustPicker(trust: $trust)
                }
                Toggle("Open Gremlets when I log in", isOn: Binding(get: { login }, set: { v in
                    try? v ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    login = SMAppService.mainApp.status == .enabled
                })).toggleStyle(.checkbox).tint(.leaf)
                HStack(spacing: 12) {
                    Button { m.setUp(Array(on), trust: trust) } label: { Text(on.isEmpty ? "Start with just the lead" : "Start with \(on.count) project\(on.count == 1 ? "" : "s")").padding(.horizontal, 8) }.buttonStyle(Pill(primary: true)).keyboardShortcut(.return, modifiers: .command)
                    Text("Uses your Claude plan, and only when you ask for something.").font(rounded(12)).foregroundColor(.soft)
                }
            }.font(rounded(13)).frame(maxWidth: 560, alignment: .leading).padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 30).frame(maxWidth: .infinity)
                .onAppear { login = SMAppService.mainApp.status == .enabled }
        }
    }

    private func ago(_ t: Double) -> String { let a = AgentBoard.age(t, now: Date().timeIntervalSince1970); return a == "now" ? "just now" : a + " ago" }

    private func row(_ folder: String, _ name: String, _ detail: String, _ on: Set<String>) -> some View {
        Button { picked = on.symmetricDifference([folder]) } label: {
            HStack(spacing: 10) {
                Image(systemName: on.contains(folder) ? "checkmark.square.fill" : "square").font(.system(size: 15)).foregroundColor(on.contains(folder) ? .leafDark : .soft)
                Text(name).font(rounded(13.5, .medium)).lineLimit(1)
                Spacer(minLength: 8)
                Text(detail).font(rounded(12)).foregroundColor(.soft).lineLimit(1).truncationMode(.middle)
            }.padding(.horizontal, 13).frame(height: 36).contentShape(Rectangle())
        }.buttonStyle(.plain).help(folder).accessibilityAddTraits(on.contains(folder) ? .isSelected : [])
    }
}

// MARK: What's going on

/// Who needs you (answered right here), who's working, what's finished and what's next.
struct NowPanel: View {
    @ObservedObject var m: AgentsModel
    @ObservedObject var team: TeamModel
    let lead: Teammate

    var body: some View {
        let l = AgentBoard.list(m.chats, book: m.book, filter: .all).filter { $0.id != lead.chatID }
        let needs = l.filter { $0.state == .needsYou }, busy = l.filter { $0.state == .working }, done = l.filter { $0.state == .done }
        let next = m.book.plans.filter { $0.lane == .now || $0.lane == .next }.sorted { $0.lane.rawValue < $1.lane.rawValue }
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                if needs.isEmpty, busy.isEmpty, done.isEmpty, next.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("All quiet").font(rounded(15, .semibold)).foregroundColor(.moss)
                        Text("Whoever needs you, is working or has finished shows up here.").foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !needs.isEmpty { part("Needs you", .berry, needs, most: 5, filter: .needsYou) { need($0) } }
                if !busy.isEmpty { part("Working", .leaf, busy, most: 5, filter: .working) { row($0) } }
                if !done.isEmpty { part("Finished", AgentChat.State.done.color, done, most: 4, filter: .done) { row($0) } }
                if !next.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        title("Tasks", nil, next.count) { m.page = .plan }
                        ForEach(next.prefix(4)) { p in
                            HStack(alignment: .top, spacing: 8) {
                                Text(p.text).font(rounded(12.5)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                if p.lane == .next { Button("Start") { m.start(p) }.buttonStyle(.plain).font(rounded(12, .semibold)).foregroundColor(.leafDark).help("\(lead.name) gives it to whoever it's for.") }
                                else { Text("Now").font(rounded(11)).foregroundColor(.soft) }
                            }.padding(10).background(RoundedRectangle(cornerRadius: 11).fill(.white)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.edge))
                        }
                    }
                }
            }.font(rounded(13)).padding(.horizontal, 14).padding(.top, 24).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Color.white.opacity(0.35))
    }

    private func title(_ t: String, _ dot: Color?, _ n: Int, _ all: @escaping () -> Void) -> some View {
        Button(action: all) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                Text(t).font(rounded(13, .semibold)).foregroundColor(.moss); Text("\(n)").font(rounded(12)).foregroundColor(.soft)
                Spacer(); Text("See all").font(rounded(11)).foregroundColor(.soft)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func part<R: View>(_ t: String, _ c: Color, _ l: [AgentChat], most: Int, filter: AgentChat.State, @ViewBuilder _ each: @escaping (AgentChat) -> R) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            title(t, c, l.count) { m.page = .chats(.state(filter)) }
            ForEach(l.prefix(most)) { each($0) }
        }
    }

    private func row(_ c: AgentChat) -> some View {
        Button { m.show(c) } label: { face(c, lines: 2).padding(9).background(RoundedRectangle(cornerRadius: 11).fill(.white)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.edge)) }.buttonStyle(.plain)
    }
    private func face(_ c: AgentChat, lines: Int) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Keeper(chat: c, species: m.keeper(c), size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).font(rounded(13, .semibold)).lineLimit(1)
                if lines > 0, let n = c.note { Text(n).font(rounded(12)).foregroundColor(.soft).lineLimit(lines).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                Text(c.project + (c.source.label.map { c.source == .here ? "" : " · " + $0 } ?? " · Claude app")).font(rounded(11)).foregroundColor(.soft).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
    /// Your own agents' questions are answered on the spot; anyone else's open where they are.
    @ViewBuilder private func need(_ c: AgentChat) -> some View {
        if c.source == .here, let a = team.status[String(c.id.dropFirst(5))]?.asks.first {
            VStack(alignment: .leading, spacing: 0) {
                Button { m.show(c) } label: { face(c, lines: 0).padding(9) }.buttonStyle(.plain)
                AskCard(team: team, key: String(c.id.dropFirst(5)), ask: a, narrow: true).id(a.id)
            }.background(RoundedRectangle(cornerRadius: 13).fill(.white)).overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.edge))
        } else { row(c) }
    }
}
