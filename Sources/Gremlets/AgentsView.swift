import SwiftUI
import GremletsCore

extension Color {
    /// By day and by night: the window follows the Mac, or what you chose for it.
    private static func both(_ day: NSColor, _ night: Int, _ alpha: CGFloat = 1) -> Color {
        let n = NSColor(srgbRed: CGFloat(night >> 16 & 255) / 255, green: CGFloat(night >> 8 & 255) / 255, blue: CGFloat(night & 255) / 255, alpha: alpha)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? n : day })
    }
    static let paper = both(Leafy.paper, 0x161A15), card = both(.white, 0x20261E), side = both(NSColor.white.withAlphaComponent(0.45), 0x11140F)
    static let moss = both(Leafy.moss, 0xCDE5BF), leaf = both(Leafy.leaf, 0x7DBB5A), leafDark = both(Leafy.leafDark, 0x9DD180), mint = both(Leafy.mint, 0x2C3828)
    static let ink = both(Leafy.ink, 0xE8EDE3), soft = both(NSColor(srgbRed: 0.40, green: 0.445, blue: 0.375, alpha: 1), 0xA0AB98), berry = both(NSColor(srgbRed: 0.77, green: 0.27, blue: 0.31, alpha: 1), 0xF28B90)
    static let edge = both(Leafy.moss.withAlphaComponent(0.13), 0xCDE5BF, 0.12)
    /// Behind white words, in both.
    static let go = both(Leafy.leafDark, 0x4A8437), alarm = Color(red: 0.77, green: 0.27, blue: 0.31)
    /// Names on the grass, and dusk over it.
    static let sign = both(NSColor(srgbRed: 0.13, green: 0.25, blue: 0.09, alpha: 1), 0xEAF5E2), dusk = both(.clear, 0x0B1410, 0.55)
}
func rounded(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w, design: .rounded) }

extension AgentChat.State {
    var color: Color {
        switch self { case .needsYou: return .berry; case .working: return .leaf; case .done: return Color(red: 0.88, green: 0.66, blue: 0.20); case .idle: return Color.soft.opacity(0.55) }
    }
}

/// What a Gremlet does while its agent is in a state.
enum AgentMood {
    static let chores = ["water", "dig", "snip", "sow", "read", "note", "search", "tap"]
    /// What it does, in order, over and over: (move, seconds).
    static func sequence(_ s: AgentChat.State, seed: Int, fresh: Bool) -> [(String, Double)] {
        switch s {
        case .needsYou: return [("wave", 11), ("alert", 4)]
        // It moves on to another chore now and then.
        case .working: return (0..<chores.count).map { (chores[(seed + $0) % chores.count], 12) }
        case .done: return fresh ? [("cheer", 6), ("sit", 8)] : [("sit", 22), ("clap", 4)]
        case .idle: return []
        }
    }
    /// The frames of a sequence, as pictures and when each one starts.
    static func film(_ sp: LoadedSpecies, _ seq: [(String, Double)]) -> (pictures: [CGImage], times: [Double], length: Double) {
        var pics: [CGImage] = [], at: [Double] = [], t = 0.0
        for (name, seconds) in seq {
            guard let a = sp.info.animations[name] ?? sp.info.animations["idle"], a.totalDuration > 0 else { continue }
            for _ in 0..<max(1, Int((seconds / a.totalDuration).rounded())) {
                for (f, d) in zip(a.frames, a.durations) { pics.append(sp.frames[f]); at.append(t); t += d }
            }
        }
        return (pics, at, t)
    }

    /// Where the body is in its frame (from the idle pose), so big and small species stand equally tall.
    private static var bodies: [String: CGRect] = [:]
    static func body(_ sp: LoadedSpecies) -> CGRect {
        if let b = bodies[sp.info.id] { return b }
        let w = sp.info.frameWidth, h = sp.info.frameHeight, f = sp.info.animations["idle"]?.frames.first ?? 0
        var x0 = w, x1 = 0, y0 = h, y1 = 0
        if sp.info.masks.indices.contains(f), sp.info.masks[f].count == w * h {
            for y in 0..<h { for x in 0..<w where sp.info.masks[f][y * w + x] { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) } }
        }
        let b = x1 > x0 ? CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : CGRect(x: 0, y: 0, width: w, height: h)
        bodies[sp.info.id] = b
        return b
    }
    /// The whole frame's place, with the feet at `foot` and the body fitting `box` (in half-point steps, so pixels stay even).
    static func place(_ sp: LoadedSpecies, foot: CGPoint, box: CGSize) -> CGRect {
        let b = body(sp), fit = min(box.height / b.height, box.width / b.width)
        // Whole and half pixels stay crisp; anything smaller than life just fits.
        let k = fit < 1 ? fit : (fit * 2).rounded(.down) / 2
        return CGRect(x: ((foot.x - b.midX * k) * 2).rounded() / 2, y: ((foot.y - b.maxY * k) * 2).rounded() / 2, width: CGFloat(sp.info.frameWidth) * k, height: CGFloat(sp.info.frameHeight) * k)
    }

    static func seed(_ id: String) -> Int { id.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFFFF } }

    static func frame(_ sp: LoadedSpecies, _ name: String, _ time: Double) -> CGImage? {
        guard let a = sp.info.animations[name] ?? sp.info.animations["idle"], a.totalDuration > 0 else { return sp.frames.first }
        var t = time.truncatingRemainder(dividingBy: a.totalDuration)
        for (i, d) in a.durations.enumerated() { if t < d { return sp.frames[a.frames[i]] }; t -= d }
        return a.frames.last.map { sp.frames[$0] }
    }
}

/// One agent's Gremlet, acting out how it's going. The window server plays the frames, so a whole crowd costs the app
/// nothing. Sleeping ones are still.
struct Keeper: NSViewRepresentable {
    let chat: AgentChat
    let species: LoadedSpecies?
    var size: CGFloat = 40
    func makeNSView(context: Context) -> SpriteView { SpriteView() }
    func updateNSView(_ v: SpriteView, context: Context) {
        guard let sp = species else { return }
        v.show(sp, chat.state, seed: AgentMood.seed(chat.id), fresh: Date().timeIntervalSince1970 - chat.lastActive < 90, box: CGSize(width: size, height: size - 5))
    }
    func sizeThatFits(_ p: ProposedViewSize, nsView: SpriteView, context: Context) -> CGSize? { CGSize(width: size + 8, height: size) }
}

final class SpriteView: NSView {
    private let sprite = CALayer()
    private var species: LoadedSpecies?
    private var box = CGSize.zero
    private var showing = ""
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.masksToBounds = false
        sprite.magnificationFilter = .nearest; sprite.minificationFilter = .trilinear
        layer?.addSublayer(sprite)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ sp: LoadedSpecies, _ state: AgentChat.State, seed: Int, fresh: Bool, box: CGSize) {
        let key = "\(sp.info.id) \(state) \(fresh) \(box)"
        guard key != showing else { return }
        showing = key; species = sp; self.box = box
        sprite.removeAllAnimations()
        let film = AgentMood.film(sp, AgentMood.sequence(state, seed: seed, fresh: fresh))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sprite.contents = film.pictures.first ?? sp.info.animations["sleep"]?.frames.first.map { sp.frames[$0] } ?? sp.frames.first
        CATransaction.commit()
        if film.pictures.count > 1 {
            let a = CAKeyframeAnimation(keyPath: "contents")
            a.values = film.pictures; a.keyTimes = (film.times + [film.length]).map { NSNumber(value: $0 / film.length) }
            a.calculationMode = .discrete; a.duration = film.length; a.repeatCount = .infinity
            a.timeOffset = Double(seed % 50) / 10; a.isRemovedOnCompletion = false
            sprite.add(a, forKey: "film")
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        guard let sp = species else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sprite.frame = AgentMood.place(sp, foot: CGPoint(x: bounds.midX, y: bounds.maxY - 3), box: box)
        CATransaction.commit()
    }
}

struct AgentsView: View {
    @ObservedObject var m: AgentsModel
    @FocusState private var focus: Field?
    enum Field { case search, reply, prompt, palette, plan, talk }
    @State private var gathering = false
    @State private var picked: Set<String> = []
    @State private var roomName = ""
    @State private var planText = ""
    @State private var showTools = false
    @AppStorage("agents.more") private var showMore = false

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar.frame(width: 196)
                Rectangle().fill(Color.edge).frame(width: 1)
                switch m.page {
                case .home: DeskView(m: m, team: m.team, focus: $focus)
                case .mate(let id): MateChat(m: m, team: m.team, id: id, focus: $focus).id(id)
                case .room(let id): RoomView(m: m, team: m.team, id: id, focus: $focus).id(id)
                case .playbooks: PlaybooksView(m: m, team: m.team)
                case .lessons: LessonsView(m: m, team: m.team)
                case .copies: CopiesView(m: m)
                case .running: RunningView(m: m)
                case .chats, .plan:
                    VStack(spacing: 12) {
                        top
                        if m.page == .plan { plan } else { clearing; list }
                    }.padding(.horizontal, 16).padding(.top, 14)
                }
                if m.isList, let c = m.current {
                    Rectangle().fill(Color.edge).frame(width: 1)
                    if c.source == .here { MateChat(m: m, team: m.team, id: String(c.id.dropFirst(5)), focus: $focus).id(c.id).frame(width: 400) } else { detail(c).frame(width: 340) }
                }
            }
            if m.draft != nil { shade { m.draft = nil }; newAgent }
            if m.palette != nil { shade { m.palette = nil }; palette }
            if let t = m.toast {
                VStack { if m.isList { Spacer() }; Text(t).font(rounded(12, .medium)).foregroundColor(.white).padding(.horizontal, 16).padding(.vertical, 9).background(Capsule().fill(Color.go)).padding(m.isList ? .bottom : .top, 18); if !m.isList { Spacer() } }
                    .transition(.opacity).allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .background(Color.paper).foregroundColor(.ink).font(rounded(13))
        .onChange(of: m.talkFocus) { _ in DispatchQueue.main.async { focus = .talk } }
        .onChange(of: m.searchFocus) { _ in focus = .search }
        .onChange(of: m.palette == nil) { closed in focus = closed ? nil : .palette }
        .onChange(of: m.draft == nil) { closed in focus = closed ? nil : .prompt }
    }

    private func shade(_ close: @escaping () -> Void) -> some View { Color.ink.opacity(0.18).onTapGesture(perform: close) }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(decorative: Leafy.sprout.image, scale: 1).resizable().interpolation(.none).frame(width: 26, height: 26)
                Text("Gremlets").font(rounded(18, .semibold)).foregroundColor(.moss)
            }.padding(.leading, 10).padding(.top, 34).padding(.bottom, 10)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    item("Hub", nil, .home, m.cards.filter { $0.kind == .waiting || $0.kind == .stuck }.count, icon: "bubble.left.and.text.bubble.right")
                    item("Tasks", nil, .plan, m.book.plans.filter { $0.lane != .done }.count + m.errands.filter(\.isOpen).count, icon: "checklist")
                    item("All chats", nil, .chats(.all), m.count(.all), icon: "tray.full")
                    Button { withAnimation(.easeOut(duration: 0.15)) { showMore.toggle() } } label: {
                        HStack(spacing: 5) { heading("More"); Image(systemName: showMore ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold)).foregroundColor(.soft).padding(.top, 11); Spacer() }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if showMore {
                    HStack {
                        heading("Agents"); Spacer()
                        Menu {
                            Button("Add a project…") { m.addProjects() }
                            let n = m.orphans.count
                            if n > 0 { Button("One for each project without anyone (\(min(n, 12)))") { m.makeTeam() } }
                            Button("New agent…") { m.newAgent() }
                            if m.team.team.mates.count > 1 { Button("New room…") { picked = []; roomName = ""; gathering = true } }
                        } label: { Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundColor(.leafDark) }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.leafDark).fixedSize().padding(.trailing, 8).padding(.top, 12).accessibilityLabel("Add to the team")
                    }.popover(isPresented: $gathering, arrowEdge: .trailing) { gather }
                    ForEach(m.team.team.mates.filter { $0.leads != true }) { x in mate(x) }
                    ForEach(m.team.team.rooms) { r in item(r.name, m.team.speaking(r) != nil ? .leaf : nil, .room(r.id), 0, icon: "bubble.left.and.bubble.right") }
                        heading("Projects")
                        ForEach(AgentBoard.projects(m.chats, book: m.book), id: \.name) { p in item(p.name, p.needs > 0 ? .berry : nil, .chats(.project(p.name)), p.count, icon: "folder") }
                        heading("Lists")
                        item("Needs you", AgentChat.State.needsYou.color, .chats(.state(.needsYou)), m.needs)
                        item("Working", AgentChat.State.working.color, .chats(.state(.working)), m.count(.state(.working)))
                        item("Finished", AgentChat.State.done.color, .chats(.state(.done)), m.count(.state(.done)))
                        item("Pinned", nil, .chats(.pinned), m.count(.pinned))
                        item("Playbooks", nil, .playbooks, m.team.team.jobs.filter { $0.state != .done }.count)
                        item("Lessons", nil, .lessons, m.team.team.lessons.count)
                        item("Running now", nil, .running, 0)
                        item("Project copies", nil, .copies, 0)
                        item("Tidied away", nil, .chats(.tidied), m.count(.tidied))
                    }
                }
            }
            if let l = m.limits, l.fiveHour != nil || l.week != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if let f = l.fiveHour { gauge("This session", f) }
                    if let w = l.week { gauge("This week", w) }
                }.padding(10)
            }
        }.padding(.horizontal, 8).padding(.bottom, 8).frame(maxHeight: .infinity, alignment: .top).background(Color.side)
    }

    private func gauge(_ t: String, _ v: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(t); Spacer(); Text("\(Int(v))% used") }.font(rounded(10)).foregroundColor(.soft)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.mint); Capsule().fill(v > 85 ? Color.berry : Color.leaf).frame(width: g.size.width * min(1, v / 100)) } }.frame(height: 5)
        }
    }

    private func heading(_ t: String) -> some View { Text(t).font(rounded(11, .semibold)).foregroundColor(.soft).padding(.leading, 12).padding(.top, 13).padding(.bottom, 2) }

    /// Someone on the team, with their Gremlet.
    private func mate(_ x: Teammate) -> some View {
        let on = m.page == .mate(x.id), c = m.chat(mate: x.id)
        return Button { m.page = .mate(x.id); focus = .talk } label: {
            HStack(spacing: 5) {
                if let c { Keeper(chat: c, species: m.keeper(mate: x.id), size: 29).frame(width: 32) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(x.name).font(rounded(13, on ? .semibold : .regular)).lineLimit(1)
                    Text(AgentProject.name(x.folder)).font(rounded(10)).foregroundColor(.soft).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let c, c.state != .idle { Circle().fill(c.state.color).frame(width: 7, height: 7).accessibilityLabel(c.state.title) }
            }.foregroundColor(on ? .moss : .ink).padding(.leading, x.helps == nil ? 5 : 17).padding(.trailing, 10).frame(height: 36).background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.mint : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var gather: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Who should talk it through?").font(rounded(14, .semibold)).foregroundColor(.moss)
            ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach(m.team.team.mates) { x in Toggle("\(x.name), \(AgentProject.name(x.folder))", isOn: Binding(get: { picked.contains(x.id) }, set: { if $0 { picked.insert(x.id) } else { picked.remove(x.id) } })).toggleStyle(.checkbox) } } }.frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
            TextField("What it's about", text: $roomName).textFieldStyle(.roundedBorder)
            HStack { Spacer(); Button("Open the room") { gathering = false; m.openRoom(m.team.team.mates.map(\.id).filter(picked.contains), name: roomName.trimmingCharacters(in: .whitespaces)); focus = .talk }.buttonStyle(Pill(primary: true)).disabled(picked.count < 2) }
        }.font(rounded(13)).padding(16).frame(width: 280).background(Color.paper).foregroundColor(.ink)
    }

    private func item(_ t: String, _ dot: Color?, _ p: AgentsModel.Page, _ n: Int, icon: String? = nil) -> some View {
        let on = m.page == p
        return Button { m.page = p; if p == .home { m.talkFocus += 1 } } label: {
            HStack(spacing: 7) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                if let icon { Image(systemName: icon).font(.system(size: 11)).foregroundColor(on ? .moss : .soft).frame(width: 16) }
                Text(t).font(rounded(13, on ? .semibold : .regular)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if n > 0 { Text("\(n)").font(rounded(11, .medium)).foregroundColor(p == .chats(.state(.needsYou)) || p == .home ? .berry : .soft).monospacedDigit() }
            }
            .foregroundColor(on ? .moss : .ink).padding(.horizontal, 10).frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.mint : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    // MARK: Top

    private var top: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.soft).font(.system(size: 12))
                TextField("Search every conversation", text: $m.search).textFieldStyle(.plain).focused($focus, equals: .search).onSubmit { focus = nil }
                if !m.search.isEmpty { Button { m.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.soft) }.buttonStyle(.plain).accessibilityLabel("Clear the search") }
            }.padding(.horizontal, 11).frame(height: 32).background(Capsule().fill(Color.card)).overlay(Capsule().stroke(Color.edge))
            Button("Round up") { m.roundUp() }.buttonStyle(Pill()).help("Your main chat says where everyone stands and what needs you first.")
            Button("New agent") { m.newAgent() }.buttonStyle(Pill(primary: true))
            Button { showTools.toggle() } label: { Image(systemName: "ellipsis") }.buttonStyle(Pill()).accessibilityLabel("Keys and copies")
                .popover(isPresented: $showTools, arrowEdge: .bottom) { tools }
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keys").font(rounded(13, .semibold)).foregroundColor(.moss)
            ForEach([("⌃⌥A", "Open this window from anywhere"), ("⌘1 ⌘2 ⌘3", "Hub, needs you, tasks"), ("⌘K", "Jump to anything"), ("↑ ↓ or J K", "Move through the list"), ("1 – 9", "Pick one"), ("Return", "Open the conversation"),
                     ("W", "Next one that needs you"), ("N", "New agent"), ("/", "Search"), ("P", "Pin"), ("H", "Mark as handled"), ("T", "Tidy away")], id: \.0) { k, t in
                HStack { Text(k).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundColor(.moss).frame(width: 82, alignment: .leading); Text(t).font(rounded(12)) }
            }
            Divider()
            Picker("Look", selection: $m.look) { Text("Same as the Mac").tag("auto"); Text("Light").tag("light"); Text("Dark").tag("dark") }.pickerStyle(.menu).font(rounded(12)).tint(.moss)
            Divider()
            Toggle("Keep my own copy of conversations", isOn: Binding(get: { m.keeps }, set: { m.keeps = $0 })).font(rounded(12)).toggleStyle(.switch).controlSize(.mini).tint(.leaf)
            Text("Claude deletes old conversations after about a month. The copies stay on this Mac, readable only by you.").font(rounded(11)).foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
            Button("Delete the copies…") { showTools = false; m.deleteCopies() }.buttonStyle(.plain).font(rounded(11)).foregroundColor(.berry)
        }.padding(16).frame(width: 300).background(Color.paper).foregroundColor(.ink)
    }

    // MARK: The clearing: everyone at once

    /// Whoever is up and about, then the most recent sleepers.
    private var cast: [AgentChat] { Array(AgentBoard.list(m.chats, book: m.book, filter: .all).filter { $0.id != m.team.team.lead?.chatID }.prefix(9)) }

    private var clearing: some View {
        let l = cast
        return ZStack {
            Canvas { ctx, size in Clearing.scenery(&ctx, size) }
            Color.dusk
            HStack(spacing: 0) { ForEach(l) { c in stand(c) } }
        }
        .modifier(Clearing(height: 118))
    }

    /// One Gremlet's spot in the clearing.
    private func stand(_ c: AgentChat) -> some View {
        let on = m.selected == c.id
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            Keeper(chat: c, species: m.keeper(c), size: 60)
                .background(alignment: .bottom) { Ellipse().fill(on ? Color.white.opacity(0.75) : Color.moss.opacity(0.18)).frame(width: on ? 50 : 32, height: on ? 11 : 6).offset(y: on ? 2 : 0) }
                .overlay(alignment: .topTrailing) {
                    if c.state == .needsYou { Text("!").font(rounded(12, .bold)).foregroundColor(.white).frame(width: 17, height: 17).background(RoundedRectangle(cornerRadius: 6).fill(Color.alarm)).offset(x: -2, y: -10) }
                }
            Text(c.title).font(rounded(10, on ? .bold : .medium)).foregroundColor(Color.sign).lineLimit(1).padding(.horizontal, 5).frame(height: 23)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
        .onTapGesture(count: 2) { m.open(c) }.onTapGesture { m.search = ""; if !m.shown.contains(c) { m.page = .chats(.all) }; m.selected = c.id }
        .help("\(m.keeper(c)?.info.name ?? "") · \(c.title)").accessibilityElement(children: .ignore).accessibilityLabel("\(c.title), \(c.state.title)").accessibilityAddTraits(.isButton)
    }

    // MARK: The list

    @ViewBuilder private var list: some View {
        let l = m.shown
        if l.isEmpty { empty }
        else {
            ScrollViewReader { r in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(l.enumerated()), id: \.element.id) { i, c in
                            if i == 0 || l[i - 1].state != c.state { header(c.state, l.filter { $0.state == c.state }.count).padding(.top, i == 0 ? 0 : 9) }
                            row(c, i).id(c.id)
                        }
                    }.padding(.bottom, 16)
                }.onChange(of: m.selected) { id in if let id { withAnimation(.easeOut(duration: 0.15)) { r.scrollTo(id) } } }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(decorative: Leafy.sprout.image, scale: 1).resizable().interpolation(.none).frame(width: 56, height: 56)
            Text(!m.ready ? "Reading your conversations…" : !m.search.isEmpty ? "No conversation mentions that." : m.filter == .state(.needsYou) ? "Nobody needs you." : "Nothing here yet.").font(rounded(15, .semibold)).foregroundColor(.moss)
            if m.ready, m.chats.isEmpty { Text("Start one with New agent, or use Claude as you always do. Every conversation shows up here with its own Gremlet.").multilineTextAlignment(.center).foregroundColor(.soft).frame(width: 300) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ s: AgentChat.State, _ n: Int) -> some View {
        HStack(spacing: 6) { Circle().fill(s.color).frame(width: 7, height: 7); Text(s.title).font(rounded(12, .semibold)).foregroundColor(.moss); Text("\(n)").font(rounded(11)).foregroundColor(.soft) }.padding(.leading, 4)
    }

    private func row(_ c: AgentChat, _ i: Int) -> some View {
        let on = m.selected == c.id
        let hit = m.hits[c.conversation].flatMap { $0.isEmpty ? nil : $0 }
        return HStack(spacing: 10) {
            Keeper(chat: c, species: m.keeper(c), size: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if m.book.pinned.contains(c.id) || c.starred { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundColor(.leafDark).accessibilityLabel("Pinned") }
                    Text(c.title).font(rounded(13.5, .semibold)).lineLimit(1)
                }
                if let n = hit ?? c.note { Text(n).font(rounded(12)).foregroundColor(c.state == .needsYou && hit == nil ? .ink : .soft).lineLimit(c.state == .needsYou ? 2 : 1).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 6) {
                    Text(c.project)
                    if let w = AgentProject.copy(c.folder) { Text("· copy: \(w)") } else if let b = c.branch, b != "main", b != "master" { Text("· \(b)") }
                    if let w = c.source.label { Text("· \(w)") }
                    if c.pullRequest != nil { Text("· pull request") }
                }.font(rounded(11)).foregroundColor(.soft).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 4) {
                Text(AgentBoard.age(c.lastActive, now: Date().timeIntervalSince1970)).font(rounded(11)).foregroundColor(.soft).monospacedDigit()
                if i < 9 { Text("\(i + 1)").font(rounded(10, .medium)).foregroundColor(.soft.opacity(0.7)) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11).fill(on ? Color.mint : .card))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(on ? Color.leaf.opacity(0.6) : .edge))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { m.open(c) }.onTapGesture { focus = nil; m.selected = c.id }
        .contextMenu {
            Button("Open") { m.open(c) }
            Button(m.book.pinned.contains(c.id) ? "Unpin" : "Pin") { m.pin(c) }
            if c.state == .needsYou || c.state == .done { Button("Mark as handled") { m.handled(c) } }
            if !c.archived { Button(m.isTidied(c) ? "Bring back" : "Tidy away") { m.tidy(c) } }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    // MARK: One agent

    private func detail(_ c: AgentChat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Keeper(chat: c, species: m.keeper(c), size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.title).font(rounded(16, .semibold)).foregroundColor(.moss).fixedSize(horizontal: false, vertical: true).lineLimit(3)
                    Text(sentence(c)).font(rounded(12)).foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.top, 20)
            if let a = m.asks[c.conversation] { DeskAskCard(m: m, ask: a) }
            else if c.state == .needsYou, let n = c.note {
                Text(n).font(rounded(12.5)).textSelection(.enabled).padding(11).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 11).fill(Color.berry.opacity(0.10)))
            }
            HStack(spacing: 6) {
                Button(c.source == .terminal && !c.live ? "Resume" : "Open") { m.open(c) }.buttonStyle(Pill(primary: true)).disabled(c.gone)
                if c.state == .needsYou || c.state == .done { Button("Handled") { m.handled(c) }.buttonStyle(Pill()) }
                if c.state == .working, c.source != .codex { Button("Stop") { m.stop(c) }.buttonStyle(Pill()).help("It stops before its next step.") }
                Menu {
                    Button("Put it on the plan") { m.addPlan(c.title, chat: c) }
                    if c.projectFolder != nil { Button("Show the folder") { m.reveal(c) } }
                    if c.pullRequest != nil { Button("Open the pull request") { m.openPullRequest(c) } }
                    Divider()
                    Button(m.book.pinned.contains(c.id) ? "Unpin" : "Pin") { m.pin(c) }
                    if !c.archived { Button(m.isTidied(c) ? "Bring back" : "Tidy away") { m.tidy(c) } }
                } label: { Text("More").font(rounded(12, .semibold)).foregroundColor(.moss) }.menuStyle(.borderlessButton).tint(.moss).fixedSize().padding(.leading, 6)
            }
            facts(c)
            Rectangle().fill(Color.edge).frame(height: 1)
            conversation(c)
            if c.source != .codex, !c.gone { replyBox(c) }
        }.padding(.horizontal, 14).padding(.bottom, 14).frame(maxHeight: .infinity, alignment: .top)
    }

    private func sentence(_ c: AgentChat) -> String {
        let who = m.keeper(c)?.info.name ?? "A Gremlet", age = AgentBoard.age(c.lastActive, now: Date().timeIntervalSince1970), ago = age == "now" ? "just now" : age + " ago"
        if c.gone { return "\(who) kept this one. Claude has cleaned up the original." }
        switch c.state {
        case .needsYou: return "\(who) is waving: it's waiting on you, since \(ago)."
        case .working: return "\(who) is on it right now."
        case .done: return "\(who) finished \(ago). You haven't looked yet."
        case .idle: return "\(who) is napping. Last active \(ago)."
        }
    }

    private func facts(_ c: AgentChat) -> some View {
        var f: [String] = [c.project]
        if let b = m.git.branch ?? c.branch { f.append(b) }
        if m.git.changed > 0 { f.append("\(m.git.changed) unsaved change\(m.git.changed == 1 ? "" : "s")") }
        if m.git.ahead > 0 { f.append("\(m.git.ahead) commit\(m.git.ahead == 1 ? "" : "s") not pushed") }
        if let x = c.model { f.append(x.replacingOccurrences(of: "claude-", with: "")) }
        if let t = c.turns, t > 0 { f.append("\(t) turn\(t == 1 ? "" : "s")") }
        return Text(f.joined(separator: "  ·  ")).font(rounded(11)).foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func conversation(_ c: AgentChat) -> some View {
        if c.source == .codex { Text("Codex keeps its conversations compressed, so they can only be read in Codex.").font(rounded(12)).foregroundColor(.soft); Spacer() }
        else if let p = m.peek {
            if p.entries.isEmpty { Text("Nothing has been said yet.").font(rounded(12)).foregroundColor(.soft); Spacer() }
            else {
                ScrollViewReader { r in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(p.entries.enumerated()), id: \.offset) { i, e in said(e, in: c.folder).id(i) }
                        }
                    }.onAppear { r.scrollTo(p.entries.count - 1, anchor: .bottom) }.onChange(of: p.entries.count) { n in r.scrollTo(n - 1, anchor: .bottom) }
                }.id(c.id)
            }
        } else { Spacer() }
    }

    @ViewBuilder private func said(_ e: DeskTranscript.Entry, in folder: String) -> some View {
        switch e.role {
        case .tool: Text("\(e.tool ?? "Tool"): \(e.text.replacingOccurrences(of: folder + "/", with: ""))").font(.system(size: 10.5, design: .monospaced)).foregroundColor(.soft).lineLimit(1).truncationMode(.middle)
        case .you: Text(e.text).font(rounded(12)).textSelection(.enabled).lineLimit(14).padding(.horizontal, 10).padding(.vertical, 7).background(RoundedRectangle(cornerRadius: 11).fill(Color.mint)).padding(.leading, 34).frame(maxWidth: .infinity, alignment: .trailing)
        case .claude: Text((try? AttributedString(markdown: e.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(e.text)).font(rounded(12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func replyBox(_ c: AgentChat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(m.left(c), id: \.id) { q in
                HStack(spacing: 6) { Text("Waiting to be handed over: \(q.text)").font(rounded(11)).foregroundColor(.leafDark).lineLimit(2); Spacer(); Button("Take back") { m.takeBack(q) }.buttonStyle(.plain).font(rounded(11)).foregroundColor(.berry) }
            }
            ForEach(m.outgoing(c)) { o in
                VStack(alignment: .leading, spacing: 4) {
                    Text((o.held == nil ? "On its way: " : "Not sent: ") + o.text).font(rounded(11)).foregroundColor(.leafDark).lineLimit(2)
                    if let w = o.held { Text(w).font(rounded(11)).foregroundColor(.berry).fixedSize(horizontal: false, vertical: true) }
                    HStack(spacing: 10) { if o.held != nil { Button("Try again") { m.go(o) } }; Button("Take back") { m.takeBack(o) } }.buttonStyle(.plain).font(rounded(11, .semibold)).foregroundColor(.leafDark)
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                TextField(c.state == .working && !m.mayType ? "Leave a message for when it's done" : "Message this chat", text: $m.reply, axis: .vertical).textFieldStyle(.plain).lineLimit(1...5).focused($focus, equals: .reply).onSubmit { m.send(c) }
                    .padding(.horizontal, 11).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 14).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.edge))
                Button(c.state == .working && !m.mayType ? "Leave" : "Send") { m.send(c) }.buttonStyle(Pill(primary: true)).disabled(m.reply.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if c.source == .app {
                if m.mayType { Text("Goes straight into this chat in the Claude app.").font(rounded(10.5)).foregroundColor(.soft) }
                else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Let Gremlets type into Claude, and Send does it all. Until then you paste it there.").foregroundColor(.soft).fixedSize(horizontal: false, vertical: true)
                        Button("Turn on") { ClaudeBox.ask() }.buttonStyle(.plain).foregroundColor(.leafDark)
                    }.font(rounded(10.5))
                }
            }
        }
    }

    // MARK: The plan

    private var plan: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("Something to do", text: $planText).textFieldStyle(.plain).focused($focus, equals: .plan).onSubmit { m.addPlan(planText); planText = "" }
                    .padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(Color.card)).overlay(Capsule().stroke(Color.edge))
                Button("Add") { m.addPlan(planText); planText = "" }.buttonStyle(Pill())
            }
            HStack(alignment: .top, spacing: 12) {
                ForEach(AgentBook.Plan.Lane.allCases, id: \.self) { lane in
                    let l = m.book.plans.filter { $0.lane == lane }, jobs = lane == .now ? m.errands.filter(\.isOpen) : lane == .done ? Array(m.errands.filter { !$0.isOpen }.suffix(20)) : []
                    VStack(alignment: .leading, spacing: 7) {
                        HStack { Text(lane.title).font(rounded(13, .semibold)).foregroundColor(.moss); Text(l.isEmpty && jobs.isEmpty ? "" : "\(l.count + jobs.count)").font(rounded(11)).foregroundColor(.soft) }
                        ScrollView { VStack(spacing: 7) { ForEach(jobs.reversed()) { job($0) }; ForEach(l) { card($0) } } }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            if !m.schedules.isEmpty {
                Text("On a schedule").font(rounded(13, .semibold)).foregroundColor(.moss)
                ForEach(m.schedules) { s in
                    HStack { Text(s.when()).foregroundColor(.leafDark); Text(s.message).lineLimit(1); Spacer(); Text(s.title).foregroundColor(.soft); Button("Remove") { m.unschedule(s) }.buttonStyle(.plain).foregroundColor(.berry) }.font(rounded(12))
                }
            }
        }.padding(.bottom, 16).frame(maxHeight: .infinity, alignment: .top)
    }

    /// A job somebody has, or had.
    private func job(_ e: Errand) -> some View {
        let c = m.chats.first { $0.id == e.chat }, state = c?.state == .needsYou && e.state == .working ? "Waits for you" : [.sending: "On its way", .working: "Working", .asks: "Waits for you", .stuck: "Stopped", .done: "Finished"][e.state] ?? ""
        return Button { if let c { m.show(c) } } label: {
            HStack(alignment: .top, spacing: 8) {
                if let c { Keeper(chat: c, species: m.keeper(c), size: 30) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.title).font(rounded(13, .semibold)).foregroundColor(.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(c?.title ?? e.name).font(rounded(11.5)).foregroundColor(.soft).lineLimit(1)
                    Text(state).font(rounded(11.5, .medium)).foregroundColor(state == "Waits for you" || e.state == .stuck ? .berry : e.isOpen ? .leafDark : .soft)
                }
                Spacer(minLength: 0)
            }.padding(10).background(RoundedRectangle(cornerRadius: 11).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.edge)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(e.text)
    }

    private func card(_ p: AgentBook.Plan) -> some View {
        let c = p.chat.flatMap { id in m.chats.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                if let c { Keeper(chat: c, species: m.keeper(c), size: 30) }
                Text(p.text).font(rounded(12.5)).fixedSize(horizontal: false, vertical: true).strikethrough(p.lane == .done, color: .soft)
            }
            if let f = p.folder { Text((f as NSString).lastPathComponent).font(rounded(11)).foregroundColor(.soft) }
            HStack(spacing: 10) {
                if p.lane.rawValue > 0 { Button { m.shift(p, -1) } label: { Image(systemName: "arrow.left") }.accessibilityLabel("Sooner") }
                if p.lane != .done { Button { m.shift(p, 1) } label: { Image(systemName: "arrow.right") }.accessibilityLabel("Further along") }
                if c != nil { Button("Go to it") { m.go(to: p) } } else if p.lane != .done { Button("Start") { m.start(p) } }
                Spacer()
                Button { m.remove(p) } label: { Image(systemName: "xmark") }.foregroundColor(.soft).accessibilityLabel("Remove")
            }.buttonStyle(.plain).font(rounded(11, .medium)).foregroundColor(.leafDark)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 11).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.edge))
    }

    // MARK: New agent

    private var newAgent: some View {
        let d = Binding(get: { m.draft ?? .init() }, set: { if m.draft != nil { m.draft = $0 } })
        let folders = m.folders + (m.folders.contains(d.wrappedValue.folder) || d.wrappedValue.folder == FileManager.default.homeDirectoryForCurrentUser.path ? [] : [d.wrappedValue.folder])
        return VStack(alignment: .leading, spacing: 13) {
            Text("New agent").font(rounded(18, .semibold)).foregroundColor(.moss)
            HStack {
                Picker("Works in", selection: d.folder) {
                    Text("Home folder").tag(FileManager.default.homeDirectoryForCurrentUser.path)
                    ForEach(folders, id: \.self) { Text(($0 as NSString).lastPathComponent).tag($0) }
                }.frame(maxWidth: 300)
                Button("Other folder…") {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Choose"
                    if p.runModal() == .OK, let u = p.url { m.draft?.folder = u.path }
                }.buttonStyle(Pill())
            }
            if !d.wrappedValue.later, !d.wrappedValue.terminal {
                HStack(spacing: 8) { TextField("Name (or leave it to the Gremlet)", text: d.name).frame(width: 215); TextField("Its job, if it has one", text: d.job) }.textFieldStyle(.roundedBorder)
            }
            TextEditor(text: d.prompt).font(rounded(13)).scrollContentBackground(.hidden).focused($focus, equals: .prompt).padding(8).frame(height: 84)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.card)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.edge)).accessibilityLabel("What it should do")
            VStack(alignment: .leading, spacing: 4) {
                Text("Your prompts, most used first").font(rounded(11, .semibold)).foregroundColor(.soft)
                ForEach(m.prompts.prefix(4)) { p in
                    HStack { Button(p.text) { m.draft?.prompt = p.text }.buttonStyle(.plain).lineLimit(1); Spacer(); Button { m.forget(p) } label: { Image(systemName: "xmark").font(.system(size: 9)) }.buttonStyle(.plain).foregroundColor(.soft).accessibilityLabel("Forget this prompt") }.font(rounded(12)).foregroundColor(.leafDark)
                }
            }
            if AgentsModel.isRepo(d.wrappedValue.folder), !d.wrappedValue.later {
                Toggle("Give it its own copy of the project, so it can't get in another agent's way", isOn: d.ownCopy).toggleStyle(.checkbox).tint(.leaf)
            }
            if !d.wrappedValue.later, !d.wrappedValue.terminal { TrustPicker(trust: d.trust); ModelPicker(model: d.model) }
            HStack(spacing: 10) {
                Picker("", selection: d.later) { Text("Start now").tag(false); Text("On a schedule").tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
                if d.wrappedValue.later {
                    DatePicker("", selection: d.time, displayedComponents: .hourAndMinute).labelsHidden()
                    Picker("", selection: d.days) { Text("Once").tag([Int]()); Text("Every day").tag([1, 2, 3, 4, 5, 6, 7]); Text("Weekdays").tag([2, 3, 4, 5, 6]) }.labelsHidden().frame(width: 110)
                } else { Toggle("Use Terminal instead", isOn: d.terminal).toggleStyle(.checkbox).tint(.leaf) }
            }
            HStack { Spacer(); Button("Cancel") { m.draft = nil }.buttonStyle(Pill()); Button(d.wrappedValue.later ? "Schedule" : "Start") { m.start() }.buttonStyle(Pill(primary: true)).keyboardShortcut(.return, modifiers: .command) }
        }.padding(20).frame(width: 500).background(RoundedRectangle(cornerRadius: 18).fill(Color.paper).shadow(color: .ink.opacity(0.22), radius: 24, y: 8))
    }

    // MARK: ⌘K

    private var palette: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Go to a conversation, a project, or do something", text: Binding(get: { m.palette ?? "" }, set: { if m.palette != nil { m.palette = $0; m.palettePick = 0 } }))
                .textFieldStyle(.plain).font(rounded(16)).focused($focus, equals: .palette).onSubmit { m.runPick() }.padding(16)
            Rectangle().fill(Color.edge).frame(height: 1)
            VStack(spacing: 2) {
                ForEach(Array(m.commands.enumerated()), id: \.element.id) { i, c in
                    HStack(spacing: 9) {
                        if let chat = c.chat { Keeper(chat: chat, species: m.keeper(chat), size: 26) }
                        Text(c.title).lineLimit(1); Spacer(); Text(c.detail).font(rounded(11)).foregroundColor(.soft).lineLimit(1)
                    }.padding(.horizontal, 10).frame(height: 34).background(RoundedRectangle(cornerRadius: 8).fill(i == m.palettePick ? Color.mint : .clear)).contentShape(Rectangle())
                        .onTapGesture { m.palettePick = i; m.runPick() }
                }
            }.padding(8)
        }.frame(width: 540).background(RoundedRectangle(cornerRadius: 18).fill(Color.paper).shadow(color: .ink.opacity(0.22), radius: 24, y: 8)).frame(maxHeight: .infinity, alignment: .top).padding(.top, 90)
    }
}

/// Something a chat outside this window is stopped at, with your buttons.
struct DeskAskCard: View {
    @ObservedObject var m: AgentsModel
    let ask: DeskAsk
    /// On the hub: one question at a time, with buttons you can't miss.
    var big = false
    var body: some View {
        let a = ask
        return VStack(alignment: .leading, spacing: 8) {
            Text(a.title).font(rounded(big ? 16 : 13, .semibold)).fixedSize(horizontal: false, vertical: true)
            if let d = a.detail { ScrollView { Text(d).font(a.kind == .permission ? .system(size: big ? 12 : 11, design: .monospaced) : rounded(big ? 13 : 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 110).fixedSize(horizontal: false, vertical: true) }
            if a.kind == .permission {
                if big {
                    HStack(spacing: 8) { Button("Yes, this once") { m.answer(a, "allow") }.buttonStyle(Big(primary: true, height: 44)); Button("No") { m.answer(a, "deny") }.buttonStyle(Big(height: 44)) }
                } else {
                HStack(spacing: 6) {
                    Button("Allow once") { m.answer(a, "allow") }.buttonStyle(Pill(primary: true))
                    Button("Deny") { m.answer(a, "deny") }.buttonStyle(Pill())
                }
                }
            } else { ForEach(a.options ?? [], id: \.self) { o in Button(o) { m.answer(a, "reply", text: o) }.buttonStyle(Pill()) } }
            Button("Answer in Claude instead") { m.handBack(a) }.buttonStyle(.plain).font(rounded(11)).foregroundColor(.soft)
        }.padding(big ? 0 : 11).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 11).fill(Color.berry.opacity(big ? 0 : 0.10)))
    }
}

struct Pill: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(rounded(12, .semibold)).lineLimit(1).padding(.horizontal, 13).frame(height: 30)
            .foregroundColor(primary ? .white : .moss).background(Capsule().fill(primary ? Color.go : Color.mint)).opacity(on ? c.isPressed ? 0.75 : 1 : 0.45).contentShape(Capsule())
    }
}

/// The bit of meadow they stand in.
struct Clearing: ViewModifier {
    let height: CGFloat
    func body(content: Content) -> some View {
        content
            .frame(height: height)
            .background(LinearGradient(colors: [Color(red: 0.90, green: 0.955, blue: 0.93), Color(red: 0.955, green: 0.975, blue: 0.90)], startPoint: .top, endPoint: .bottom).overlay(Color.dusk))
            .clipShape(RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.edge))
    }
    static func scenery(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let ground = size.height - 32
        // Far trees, then the grass, in 2-point pixels like the Gremlets themselves.
        for i in 0..<9 {
            let s: CGFloat = i % 2 == 0 ? 42 : 34, x = size.width * (CGFloat(i) + 0.35) / 9
            var c = ctx; c.opacity = 0.32
            c.draw(Image(decorative: Leafy.tree.image, scale: 1).interpolation(.none), in: CGRect(x: x, y: ground - s + 5, width: s, height: s))
        }
        ctx.fill(Path(CGRect(x: 0, y: ground, width: size.width, height: 32)), with: .color(Color(red: 0.60, green: 0.79, blue: 0.43)))
        ctx.fill(Path(CGRect(x: 0, y: ground + 8, width: size.width, height: 24)), with: .color(Color(red: 0.52, green: 0.72, blue: 0.36)))
        var tufts = Path()
        for i in 0..<Int(size.width / 11) { let h = CGFloat([2, 4, 6, 4][i % 4]); tufts.addRect(CGRect(x: CGFloat(i) * 11 + CGFloat(i * 7 % 5), y: ground - h, width: 2, height: h)) }
        ctx.fill(tufts, with: .color(Color(red: 0.60, green: 0.79, blue: 0.43)))
    }
}
