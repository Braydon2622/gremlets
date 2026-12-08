import SwiftUI
import WidgetKit
import GremletsCore

/// What a widget (or the app's preview) draws.
enum SceneState: Equatable {
    /// No Mac paired yet.
    case unpaired
    /// Paired, but nothing has arrived yet (or the Mac stopped posting a while ago: `last` is the last picture).
    case asleep(last: WidgetSnapshot?)
    case live(WidgetSnapshot)

    init(pairing: WidgetPairing?, snapshot: WidgetSnapshot?, now: Date) {
        guard pairing != nil else { self = .unpaired; return }
        guard let s = snapshot, !s.isStale(now: now.timeIntervalSince1970) else { self = .asleep(last: snapshot); return }
        self = .live(s)
    }

    /// Who to draw: the live Gremlets, the last ones seen (asleep), or Cairnling waiting to be paired.
    var gremlets: [WidgetSnapshot.Gremlet] {
        switch self {
        case .live(let s):
            return s.gremlets.isEmpty ? [] : s.gremlets
        case .asleep(let last):
            let g = last?.gremlets ?? []
            return (g.isEmpty ? [.init(species: "cairnling2", name: "Cairnling", doing: .sleeping)] : g).map { .init(species: $0.species, name: $0.name, doing: .sleeping) }
        case .unpaired:
            return [.init(species: "cairnling2", name: "Cairnling", doing: .sleeping)]
        }
    }

    var snapshot: WidgetSnapshot? { if case .live(let s) = self { s } else { nil } }

    /// One line on what's going on, for the smaller sizes.
    var headline: String {
        switch self {
        case .unpaired: return "Open Gremlets to pair"
        case .asleep: return "Asleep on the Mac"
        case .live(let s):
            switch s.claude {
            case .waiting: return "Claude needs you"
            case .thinking: return "Claude is thinking"
            case .done: return "Claude is done"
            case nil: return s.gremlets.first.map { "\($0.name) is \($0.doing.label)" } ?? "Nobody's out"
            }
        }
    }

    var detail: String? {
        switch self {
        case .unpaired: return "Gremlets menu → Add iPhone Widget"
        case .asleep(let last): return last.map { "Last seen \(Self.ago($0.at))" }
        case .live(let s):
            if let p = s.waitingOn { return p }
            if s.doneToday > 0 { return "\(s.doneToday) done today" }
            return s.gremlets.isEmpty ? nil : "\(s.gremlets.count) out on the Mac"
        }
    }

    static func ago(_ t: Double) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: Date(timeIntervalSince1970: t), relativeTo: Date())
    }
}

extension WidgetSnapshot {
    /// The widget gallery's (and the app's) example picture.
    static var sample: WidgetSnapshot {
        let now = Date().timeIntervalSince1970
        return WidgetSnapshot(at: now,
                              gremlets: [.init(species: "antlerstrider2", name: "Antlerstrider", doing: .working),
                                         .init(species: "bonsaiback2", name: "Bonsaiback", doing: .playing),
                                         .init(species: "cairnling2", name: "Cairnling", doing: .wandering),
                                         .init(species: "bouldergolem2", name: "Boulder Golem", doing: .sleeping)],
                              sessions: [.init(project: "My project", state: .thinking, id: "s1", since: now - 754)],
                              doneToday: 2)
    }
}

extension SceneState {
    /// Claude's sessions, most urgent first: waiting (longest first), then working (longest first), then done (newest first).
    var sessions: [WidgetSnapshot.Session] {
        guard let s = snapshot else { return [] }
        func rank(_ x: WidgetSnapshot.Session) -> Int { x.state == .waiting ? 0 : (x.state == .thinking ? 1 : 2) }
        return s.sessions.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            return rank(a) == 2 ? (a.since ?? 0) > (b.since ?? 0) : (a.since ?? 0) < (b.since ?? 0)
        }
    }
    /// The session the widget leads with, if one is live.
    var top: WidgetSnapshot.Session? { sessions.first.flatMap { $0.state == .done ? nil : $0 } }
    var lead: WidgetSnapshot.Gremlet? { gremlets.first }
    var doneToday: Int { snapshot?.doneToday ?? 0 }
    var mood: TerrariumStatus.State? { snapshot?.claude }
    /// The big words.
    var title: String {
        switch self {
        case .unpaired: return "Not paired"
        case .asleep: return "Mac asleep"
        case .live(let s):
            switch s.claude {
            case .waiting: return "Needs you"
            case .thinking: return "Working"
            case .done: return "All done"
            case nil: return "Mac is on"
            }
        }
    }
    /// The line under the title when no Claude session is live.
    var emptyLine: String {
        switch self {
        case .live: return doneToday > 0 ? "No Claude sessions now · \(doneToday) done today" : "No Claude sessions on the Mac"
        default: return detail ?? ""
        }
    }
    var symbol: String {
        switch mood {
        case .waiting: "bell.fill"
        case .thinking: "hammer.fill"
        case .done: "checkmark.circle.fill"
        case nil: self == .unpaired ? "link" : (snapshot == nil ? "moon.zzz.fill" : "leaf.fill")
        }
    }
}

extension TerrariumStatus.State {
    var word: String {
        switch self { case .thinking: "working"; case .waiting: "needs you"; case .done: "done" }
    }
    var tint: Color {
        switch self {
        case .thinking: Color(red: 0.45, green: 0.56, blue: 0.95)
        case .waiting: Color(red: 0.98, green: 0.55, blue: 0.22)
        case .done: Color(red: 0.30, green: 0.72, blue: 0.42)
        }
    }
}

// MARK: Pieces

struct ClaudeBadge: View {
    var state: TerrariumStatus.State?
    var compact = false
    var body: some View {
        if let state {
            HStack(spacing: 4) {
                Image(systemName: symbol(state))
                if !compact { Text(label(state)).lineLimit(1) }
            }
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(fill(state)))
            .foregroundStyle(.white)
        }
    }
    func symbol(_ s: TerrariumStatus.State) -> String {
        switch s { case .thinking: "hammer.fill"; case .waiting: "bell.fill"; case .done: "checkmark" }
    }
    func label(_ s: TerrariumStatus.State) -> String {
        switch s { case .thinking: "Working"; case .waiting: "Needs you"; case .done: "Done" }
    }
    func fill(_ s: TerrariumStatus.State) -> Color { s.tint }
}

/// A live clock counting up from `since` (widgets tick these every second by themselves).
struct SinceTimer: View {
    var since: Double?
    var alignment: TextAlignment = .trailing
    var body: some View {
        if let since {
            Text(Date(timeIntervalSince1970: since), style: .timer)
                .monospacedDigit()
                .multilineTextAlignment(alignment)
        }
    }
}

/// The "bring it forward on the Mac" button.
struct ShowButton: View {
    var id: String
    var label = false
    var body: some View {
        Button(intent: ShowOnMac(session: id)) {
            HStack(spacing: 3) {
                Image(systemName: "laptopcomputer")
                if label { Text("Show") }
            }
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, label ? 9 : 7).padding(.vertical, 5)
            .background(Capsule().fill(Color(red: 0.98, green: 0.55, blue: 0.22)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

/// A frosted card that reads on any sky.
struct GlassCard: ViewModifier {
    var dark: Bool
    var radius: CGFloat = 12
    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(dark ? Color.black.opacity(0.38) : Color.white.opacity(0.62))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(dark ? 0.16 : 0.8), lineWidth: 0.7)))
    }
}
extension View {
    func glass(_ dark: Bool, radius: CGFloat = 12) -> some View { modifier(GlassCard(dark: dark, radius: radius)) }
    /// A soft halo so text stays readable over the landscape.
    func legible(_ dark: Bool) -> some View { shadow(color: (dark ? Color.black : Color.white).opacity(0.45), radius: 2, y: 0.5) }
}

/// One Claude session: its state, project, how long it's been that way, and a Show button while it's live.
struct SessionRow: View {
    var session: WidgetSnapshot.Session
    var dark: Bool
    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2).fill(session.state.tint).frame(width: 4, height: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.project).font(.caption.weight(.bold)).lineLimit(1)
                Text(session.state.word).font(.caption2.weight(.medium)).opacity(0.7)
            }
            Spacer(minLength: 4)
            if session.state != .done {
                SinceTimer(since: session.since).font(.callout.weight(.bold)).frame(maxWidth: 62, alignment: .trailing)
                if let id = session.id { ShowButton(id: id) }
            } else {
                Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(session.state.tint)
            }
        }
        .foregroundStyle(dark ? Color.white : Color(red: 0.08, green: 0.12, blue: 0.10))
        .padding(.leading, 6).padding(.trailing, 6).padding(.vertical, 5)
        .glass(dark, radius: 11)
    }
}

/// A Gremlet standing with its feet on the ground line, with a soft shadow under it.
struct StandingGremlet: View {
    var gremlet: WidgetSnapshot.Gremlet
    var size: CGFloat
    var flipped = false
    var body: some View {
        ZStack(alignment: .bottom) {
            Ellipse().fill(.black.opacity(0.22)).frame(width: size * 0.62, height: size * 0.12).offset(y: -size * 0.02)
            GremletSprite(species: gremlet.species, doing: gremlet.doing, flipped: flipped)
                .frame(width: size, height: size)
            if gremlet.doing == .sleeping {
                Text("z").font(.system(size: size * 0.24, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: size, height: size, alignment: .topTrailing)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Stands Gremlets on the ground line at the given spots (0...1 across).
struct GremletCrew: View {
    var gremlets: [WidgetSnapshot.Gremlet]
    var spots: [CGFloat]
    var groundY: CGFloat
    var size: CGFloat
    var width: CGFloat
    var body: some View {
        ForEach(Array(zip(gremlets, spots).enumerated()), id: \.offset) { i, pair in
            StandingGremlet(gremlet: pair.0, size: size, flipped: pair.1 > 0.5 && i % 2 == 1)
                .position(x: pair.1 * width, y: groundY - size * 0.42)
        }
    }
}

/// The widget's background: the landscape for this size, with the cottage showing Claude's mood.
struct SceneBackdrop: View {
    var state: SceneState
    var date: Date
    var size: Backdrop.Size
    var body: some View {
        Diorama(date: date, mood: state.mood, ground: Backdrop.ground(size), cottageAt: Backdrop.cottage(size),
                pixel: size == .small ? 3.5 : 4, weather: state.weather, kind: size)
    }
}

// MARK: Home Screen sizes

struct SmallScene: View {
    var state: SceneState
    var date: Date
    var body: some View {
        let sky = Scenery(date: date, weather: state.weather)
        GeometryReader { g in
            let groundY = g.size.height * (1 - Backdrop.ground(.small))
            ZStack(alignment: .topLeading) {
                if let lead = state.lead {
                    GremletCrew(gremlets: [lead], spots: [0.3], groundY: groundY, size: g.size.height * 0.30, width: g.size.width)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        Image(systemName: state.symbol).font(.caption.weight(.heavy))
                            .foregroundStyle(state.mood?.tint ?? sky.ink)
                        Text(state.title).font(.caption.weight(.heavy)).lineLimit(1)
                        Spacer(minLength: 0)
                        if let top = state.top, top.state == .waiting, let id = top.id { ShowButton(id: id) }
                    }
                    if let top = state.top {
                        SinceTimer(since: top.since, alignment: .leading)
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .minimumScaleFactor(0.7).lineLimit(1)
                            .padding(.top, 2)
                        Text(top.project).font(.caption.weight(.bold)).lineLimit(1).opacity(0.85)
                    } else {
                        Text(state.emptyLine).font(.caption.weight(.semibold)).lineLimit(2).opacity(0.85).padding(.top, 4)
                    }
                }
                .foregroundStyle(sky.ink)
                .legible(sky.isDark)
                .padding(12)
            }
        }
    }
}

struct MediumScene: View {
    var state: SceneState
    var date: Date
    /// Something Claude is waiting on, answered with a tap (the widget only).
    var ask: LiveClaude.Item? = nil
    var body: some View {
        let sky = Scenery(date: date, weather: state.weather)
        let others = Array(state.sessions.filter { $0.id != state.top?.id || state.top == nil }.prefix(state.top == nil ? 2 : 1))
        GeometryReader { g in
            let groundY = g.size.height * (1 - Backdrop.ground(.medium))
            ZStack(alignment: .topLeading) {
                GremletCrew(gremlets: Array(state.gremlets.prefix(3)), spots: [0.62, 0.71, 0.54],
                            groundY: groundY, size: g.size.height * 0.27, width: g.size.width)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: state.symbol).foregroundStyle(state.mood?.tint ?? sky.ink)
                        Text(state.title).lineLimit(1)
                        if state.doneToday > 0 {
                            Text("· \(state.doneToday) done today").opacity(0.7).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        WeatherTag(state: state, date: date)
                    }
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(sky.ink).legible(sky.isDark)
                    if let top = state.top {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            SinceTimer(since: top.since, alignment: .leading)
                                .font(.system(size: 32, weight: .heavy, design: .rounded))
                                .lineLimit(1).fixedSize()
                            Text(top.project).font(.subheadline.weight(.bold)).lineLimit(1)
                            if top.state == .waiting, let id = top.id { ShowButton(id: id, label: true) }
                        }
                        .foregroundStyle(sky.ink).legible(sky.isDark)
                    } else {
                        Text(state.snapshot == nil ? state.emptyLine : "No Claude sessions on the Mac")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(sky.ink).legible(sky.isDark)
                    }
                    Spacer(minLength: 0)
                    #if os(iOS)
                    if let ask, let a = ask.ask {
                        Text("\(ask.project): \(a.title)").font(.caption.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(sky.ink).legible(sky.isDark)
                        AskButtons(item: ask, compact: true).frame(maxWidth: g.size.width * 0.7)
                    } else {
                        ForEach(Array(others.enumerated()), id: \.offset) { _, s in
                            SessionRow(session: s, dark: true).frame(maxWidth: g.size.width * 0.62)
                        }
                    }
                    #else
                    ForEach(Array(others.enumerated()), id: \.offset) { _, s in
                        SessionRow(session: s, dark: true).frame(maxWidth: g.size.width * 0.62)
                    }
                    #endif
                }
                .padding(12)
            }
        }
    }
}

struct LargeScene: View {
    var state: SceneState
    var date: Date
    var body: some View {
        let sky = Scenery(date: date, weather: state.weather)
        let list = Array(state.sessions.prefix(3))
        GeometryReader { g in
            let groundY = g.size.height * (1 - Backdrop.ground(.large))
            ZStack(alignment: .topLeading) {
                GremletCrew(gremlets: Array(state.gremlets.prefix(4)), spots: [0.09, 0.22, 0.35, 0.48],
                            groundY: groundY, size: g.size.width * 0.15, width: g.size.width)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: state.symbol).foregroundStyle(state.mood?.tint ?? sky.ink)
                        Text(state.title)
                        Spacer(minLength: 0)
                        WeatherTag(state: state, date: date)
                    }
                    .font(.subheadline.weight(.heavy))
                    if let top = state.top {
                        SinceTimer(since: top.since, alignment: .leading)
                            .font(.system(size: 44, weight: .heavy, design: .rounded)).lineLimit(1)
                        Text(top.project).font(.headline).lineLimit(1).opacity(0.9)
                    } else {
                        Text(state.emptyLine).font(.headline).padding(.top, 4)
                    }
                }
                .foregroundStyle(sky.ink).legible(sky.isDark)
                .padding(16)
                // The board: on the ground, under the Gremlets.
                VStack(alignment: .leading, spacing: 5) {
                    if list.isEmpty {
                        HStack {
                            Image(systemName: "moon.stars.fill")
                            Text(state.snapshot == nil ? state.emptyLine : "No Claude sessions right now").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.vertical, 6)
                    }
                    ForEach(Array(list.enumerated()), id: \.offset) { _, s in SessionRow(session: s, dark: true) }
                    if state.doneToday > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "flag.fill").foregroundStyle(TerrariumStatus.State.done.tint)
                            Text("\(state.doneToday) finished today")
                        }
                        .font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(10)
                .frame(width: g.size.width - 24, alignment: .topLeading)
                .glass(true, radius: 16)
                .position(x: g.size.width / 2, y: groundY + (g.size.height - groundY) / 2 + 6)
            }
        }
    }
}

#if os(iOS)
// MARK: Lock Screen sizes

/// One line of Mission Control: a session on the Mac, or something on the PC.
struct MissionRow: Identifiable {
    var id: String
    var name: String
    var state: TerrariumStatus.State
    var since: Double?
    var pc: Bool
}

extension SceneState {
    /// Everything Claude is doing, on both computers: what needs you first, then what's working, then what's done.
    func missions(pc: DeskNote?) -> [MissionRow] {
        var rows = sessions.map { MissionRow(id: $0.id ?? $0.project, name: $0.project, state: $0.state, since: $0.since, pc: false) }
        if let pc {
            let asking = Set(pc.asks.map(\.session))
            rows += pc.asks.map { MissionRow(id: "pc-\($0.id)", name: $0.project, state: $0.needsYou ? .waiting : .done, since: $0.at, pc: true) }
            rows += pc.sessions.filter { !asking.contains($0.key) }.sorted { $0.key < $1.key }
                .map { MissionRow(id: "pc-\($0.key)", name: $0.value, state: .thinking, since: nil, pc: true) }
        }
        func rank(_ s: TerrariumStatus.State) -> Int { s == .waiting ? 0 : (s == .thinking ? 1 : 2) }
        return rows.sorted { rank($0.state) != rank($1.state) ? rank($0.state) < rank($1.state) : ($0.since ?? .infinity) < ($1.since ?? .infinity) }
    }
}

/// Circle: one segment per session (bright where it needs you), and one number in the middle.
struct CircularScene: View {
    var state: SceneState
    var pc: DeskNote? = nil
    var body: some View {
        let rows = Array(state.missions(pc: pc).filter { $0.state != .done }.prefix(6))
        let waiting = rows.filter { $0.state == .waiting }.count
        ZStack {
            AccessoryWidgetBackground()
            if !rows.isEmpty {
                let n = Double(rows.count), gap = rows.count > 1 ? 0.03 : 0
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    Circle().trim(from: Double(i) / n + gap, to: Double(i + 1) / n - gap)
                        .stroke(.white.opacity(r.state == .waiting ? 1 : 0.45), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(4)
                }
            }
            if rows.isEmpty {
                Image(systemName: "checkmark").font(.system(size: 20, weight: .heavy))
            } else {
                Text("\(waiting > 0 ? waiting : rows.count)").font(.system(size: 24, weight: .heavy, design: .rounded))
            }
        }
        .widgetAccentable()
    }
}

/// Rectangle: the one thing that matters most, big, with its timer; a quiet "+2 more" if there's more.
struct RectangularScene: View {
    var state: SceneState
    var pc: DeskNote? = nil
    var ask: LiveClaude.Item? = nil
    var body: some View {
        let rows = state.missions(pc: pc).filter { $0.state != .done }
        VStack(alignment: .leading, spacing: 1) {
            if let ask, let a = ask.ask {
                // Claude is waiting: say on what, and answer it right here.
                Text(ask.project).font(.system(size: 12, weight: .heavy)).lineLimit(1).widgetAccentable()
                Text(a.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).opacity(0.8)
                AskButtons(item: ask, compact: true)
            } else if let top = rows.first {
                Label(top.state == .waiting ? "Needs you" : "Working",
                      systemImage: top.state == .waiting ? "exclamationmark.circle.fill" : "circle.dotted")
                    .font(.system(size: 12, weight: .semibold)).opacity(0.8)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(top.name + (top.pc ? " · PC" : "")).font(.system(size: 16, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    if let since = top.since {
                        Text(Date(timeIntervalSince1970: since), style: .timer)
                            .font(.system(size: 16, weight: .heavy).monospacedDigit())
                            .multilineTextAlignment(.trailing).frame(maxWidth: 64, alignment: .trailing)
                    }
                }
                .widgetAccentable()
                if rows.count > 1 { Text("+\(rows.count - 1) more").font(.system(size: 12, weight: .semibold)).opacity(0.7) }
            } else {
                Label("All quiet", systemImage: "checkmark.circle").font(.system(size: 16, weight: .heavy)).widgetAccentable()
                if state.doneToday > 0 { Text("\(state.doneToday) done today").font(.system(size: 12, weight: .semibold)).opacity(0.7) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct InlineScene: View {
    var state: SceneState
    var body: some View {
        if let top = state.top, let since = top.since {
            Label {
                Text("\(top.project) ") + Text(Date(timeIntervalSince1970: since), style: .timer)
            } icon: { Image(systemName: state.symbol) }
        } else {
            Label(state.top == nil ? state.emptyLine : state.headline, systemImage: state.symbol)
        }
    }
}
#endif
