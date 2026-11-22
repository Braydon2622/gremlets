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

    /// Who to draw: the live Gremlets, the last ones seen (asleep), or Kindlet waiting to be paired.
    var gremlets: [WidgetSnapshot.Gremlet] {
        switch self {
        case .live(let s):
            return s.gremlets.isEmpty ? [] : s.gremlets
        case .asleep(let last):
            let g = last?.gremlets ?? []
            return (g.isEmpty ? [.init(species: "kindlet", name: "Kindlet", doing: .sleeping)] : g).map { .init(species: $0.species, name: $0.name, doing: .sleeping) }
        case .unpaired:
            return [.init(species: "kindlet", name: "Kindlet", doing: .sleeping)]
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
        WidgetSnapshot(at: Date().timeIntervalSince1970,
                       gremlets: [.init(species: "kindlet", name: "Kindlet", doing: .working),
                                  .init(species: "flurrie", name: "Flurrie", doing: .playing),
                                  .init(species: "dandelet", name: "Dandelet", doing: .wandering),
                                  .init(species: "mossfawn", name: "Mossfawn", doing: .sleeping)],
                       sessions: [.init(project: "Project 1", state: .thinking)],
                       doneToday: 2)
    }
}

// MARK: Sky and moss

/// Time of day on the phone's clock, the same day / dusk / night idea as the Terrarium.
enum SkyTime {
    case dawn, day, dusk, night
    init(_ date: Date) {
        let h = Calendar.current.component(.hour, from: date)
        switch h {
        case 6..<8: self = .dawn
        case 8..<18: self = .day
        case 18..<20: self = .dusk
        default: self = .night
        }
    }
    var colors: [Color] {
        switch self {
        case .dawn: [Color(red: 0.99, green: 0.84, blue: 0.74), Color(red: 0.98, green: 0.95, blue: 0.86)]
        case .day: [Color(red: 0.69, green: 0.86, blue: 0.95), Color(red: 0.95, green: 0.97, blue: 0.90)]
        case .dusk: [Color(red: 0.55, green: 0.47, blue: 0.70), Color(red: 0.98, green: 0.72, blue: 0.60)]
        case .night: [Color(red: 0.09, green: 0.11, blue: 0.24), Color(red: 0.20, green: 0.20, blue: 0.38)]
        }
    }
    var ink: Color { self == .night || self == .dusk ? .white : Color(red: 0.12, green: 0.17, blue: 0.13) }
}

struct SkyBackground: View {
    var time: SkyTime
    var body: some View {
        ZStack {
            LinearGradient(colors: time.colors, startPoint: .top, endPoint: .bottom)
            if time == .night {
                // A few fixed stars (fixed so the widget doesn't shimmer between redraws).
                GeometryReader { g in
                    ForEach(0..<14, id: \.self) { i in
                        let x = CGFloat((i * 73) % 100) / 100, y = CGFloat((i * 37) % 55) / 100
                        Rectangle().fill(.white.opacity(i % 3 == 0 ? 0.9 : 0.5))
                            .frame(width: i % 4 == 0 ? 3 : 2, height: i % 4 == 0 ? 3 : 2)
                            .position(x: x * g.size.width, y: y * g.size.height)
                    }
                }
            }
        }
    }
}

/// The mossy ground the Gremlets stand on, with little pixel tufts along the top.
struct MossGround: View {
    var night: Bool
    var body: some View {
        GeometryReader { g in
            let top = night ? Color(red: 0.22, green: 0.40, blue: 0.27) : Color(red: 0.47, green: 0.71, blue: 0.38)
            let deep = night ? Color(red: 0.13, green: 0.25, blue: 0.18) : Color(red: 0.33, green: 0.55, blue: 0.29)
            ZStack(alignment: .top) {
                LinearGradient(colors: [top, deep], startPoint: .top, endPoint: .bottom)
                HStack(spacing: 0) {
                    ForEach(0..<Int(g.size.width / 6), id: \.self) { i in
                        Rectangle().fill(top).frame(width: 6, height: i % 3 == 0 ? 4 : (i % 2 == 0 ? 2 : 0))
                    }
                }
                .offset(y: -3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: Claude badge

struct ClaudeBadge: View {
    var state: TerrariumStatus.State?
    var compact = false
    var body: some View {
        if let state {
            HStack(spacing: 4) {
                Image(systemName: symbol(state))
                if !compact { Text(label(state)).lineLimit(1) }
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(fill(state)))
            .foregroundStyle(.white)
        }
    }
    func symbol(_ s: TerrariumStatus.State) -> String {
        switch s { case .thinking: "ellipsis.bubble.fill"; case .waiting: "bell.fill"; case .done: "flag.fill" }
    }
    func label(_ s: TerrariumStatus.State) -> String {
        switch s { case .thinking: "Thinking"; case .waiting: "Needs you"; case .done: "Done" }
    }
    func fill(_ s: TerrariumStatus.State) -> Color {
        switch s {
        case .thinking: Color(red: 0.36, green: 0.45, blue: 0.70)
        case .waiting: Color(red: 0.86, green: 0.47, blue: 0.20)
        case .done: Color(red: 0.25, green: 0.56, blue: 0.33)
        }
    }
}

// MARK: Home Screen sizes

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
    var lead: WidgetSnapshot.Gremlet? { gremlets.first }
    /// The line under the title when no Claude session is on the board.
    var emptyLine: String {
        if case .live = self { return "Nothing running on the Mac" }
        return detail ?? ""
    }
    var doneToday: Int { snapshot?.doneToday ?? 0 }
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
            case nil: return "All quiet"
            }
        }
    }
}

extension TerrariumStatus.State {
    var word: String {
        switch self { case .thinking: "working"; case .waiting: "needs you"; case .done: "done" }
    }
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
    var ink: Color = .white
    var body: some View {
        Button(intent: ShowOnMac(session: id)) {
            HStack(spacing: 3) {
                Image(systemName: "laptopcomputer")
                if label { Text("Show") }
            }
            .font(.caption2.weight(.bold))
            .padding(.horizontal, label ? 8 : 6).padding(.vertical, 4)
            .background(Capsule().fill(Color(red: 0.86, green: 0.47, blue: 0.20)))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

/// One Claude session: its state, project, how long it's been that way, and a Show button while it's live.
struct SessionRow: View {
    var session: WidgetSnapshot.Session
    var ink: Color
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(ClaudeBadge(state: session.state).fill(session.state)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.project).font(.caption.weight(.semibold)).lineLimit(1)
                Text(session.state.word).font(.caption2).opacity(0.7)
            }
            Spacer(minLength: 4)
            if session.state != .done {
                SinceTimer(since: session.since).font(.caption.weight(.semibold)).frame(maxWidth: 54, alignment: .trailing)
            }
            if session.state != .done, let id = session.id { ShowButton(id: id) }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(ink == .white ? Color.black.opacity(0.22) : Color.white.opacity(0.55)))
    }
}

/// A row of Gremlets standing on the moss.
struct GremletRow: View {
    var gremlets: [WidgetSnapshot.Gremlet]
    var size: CGFloat
    var body: some View {
        HStack(alignment: .bottom, spacing: size * 0.05) {
            ForEach(Array(gremlets.enumerated()), id: \.offset) { i, g in
                ZStack(alignment: .topTrailing) {
                    GremletSprite(species: g.species, doing: g.doing, flipped: i % 2 == 1)
                        .frame(width: size, height: size)
                    if g.doing == .sleeping {
                        Text("z").font(.system(size: size * 0.22, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85)).offset(x: -size * 0.05, y: size * 0.12)
                    }
                }
            }
        }
    }
}

struct SmallScene: View {
    var state: SceneState
    var date: Date
    var body: some View {
        let time = SkyTime(date)
        let top = state.sessions.first
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                MossGround(night: time == .night).frame(height: g.size.height * 0.24)
                VStack(alignment: .leading, spacing: 1) {
                    Spacer(minLength: 0)
                    Text(state.title).font(.title3.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    if let top {
                        Text(top.project).font(.caption.weight(.semibold)).lineLimit(1)
                        if top.state != .done { SinceTimer(since: top.since, alignment: .leading).font(.caption.weight(.medium)) }
                    } else {
                        Text(state.emptyLine).font(.caption).lineLimit(2).opacity(0.8)
                    }
                    Spacer(minLength: g.size.height * 0.26)
                }
                .foregroundStyle(time.ink)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                HStack(alignment: .bottom) {
                    if let top, top.state == .waiting, let id = top.id { ShowButton(id: id, label: true) }
                    Spacer(minLength: 0)
                    if let lead = state.lead {
                        GremletSprite(species: lead.species, doing: lead.doing).frame(width: g.size.height * 0.34, height: g.size.height * 0.34)
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
        }
    }
}

struct MediumScene: View {
    var state: SceneState
    var date: Date
    var body: some View {
        let time = SkyTime(date)
        let sessions = state.sessions
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                MossGround(night: time == .night).frame(height: g.size.height * 0.24)
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(state.title).font(.headline.weight(.heavy)).lineLimit(1)
                            ClaudeBadge(state: state.snapshot?.claude, compact: true)
                        }
                        .foregroundStyle(time.ink)
                        if sessions.isEmpty {
                            Text(state.emptyLine).font(.caption).lineLimit(2)
                                .foregroundStyle(time.ink.opacity(0.8))
                        }
                        ForEach(Array(sessions.prefix(3).enumerated()), id: \.offset) { _, s in
                            SessionRow(session: s, ink: time.ink)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: 2) {
                        Spacer(minLength: 0)
                        if let lead = state.lead {
                            GremletSprite(species: lead.species, doing: lead.doing).frame(width: 54, height: 54)
                        }
                        if state.doneToday > 0 {
                            Text("\(state.doneToday) done today").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .frame(width: 72)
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
        let time = SkyTime(date)
        let sessions = state.sessions
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                MossGround(night: time == .night).frame(height: g.size.height * 0.2)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(state.title).font(.title3.weight(.heavy))
                        Spacer()
                        ClaudeBadge(state: state.snapshot?.claude)
                    }
                    .foregroundStyle(time.ink)
                    if sessions.isEmpty {
                        Text(state.emptyLine).font(.caption).foregroundStyle(time.ink.opacity(0.8))
                    }
                    ForEach(Array(sessions.prefix(5).enumerated()), id: \.offset) { _, s in
                        SessionRow(session: s, ink: time.ink)
                    }
                    if state.doneToday > 0 {
                        Text("\(state.doneToday) finished today").font(.caption2.weight(.semibold)).foregroundStyle(time.ink.opacity(0.75))
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        Spacer(minLength: 0)
                        GremletRow(gremlets: Array(state.gremlets.prefix(4)), size: min(g.size.width * 0.15, g.size.height * 0.15))
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, g.size.height * 0.07)
                }
                .padding(14)
            }
        }
    }
}

// MARK: Lock Screen sizes

struct CircularScene: View {
    var state: SceneState
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            GremletSprite(species: state.gremlets.first?.species ?? "kindlet", doing: state.gremlets.first?.doing ?? .sleeping)
                .padding(5)
            if let c = state.snapshot?.claude {
                Image(systemName: ClaudeBadge(state: c).symbol(c))
                    .font(.system(size: 11, weight: .bold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .widgetAccentable()
            }
        }
    }
}

struct RectangularScene: View {
    var state: SceneState
    var body: some View {
        HStack(spacing: 6) {
            GremletSprite(species: state.gremlets.first?.species ?? "kindlet", doing: state.gremlets.first?.doing ?? .sleeping)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text(state.headline).font(.headline).lineLimit(1).minimumScaleFactor(0.7).widgetAccentable()
                if let top = state.sessions.first, top.state != .done, let since = top.since {
                    HStack(spacing: 3) {
                        Text(top.project).lineLimit(1)
                        Text(Date(timeIntervalSince1970: since), style: .timer).monospacedDigit()
                    }
                    .font(.caption)
                } else if let d = state.detail { Text(d).font(.caption).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
    }
}

struct InlineScene: View {
    var state: SceneState
    var body: some View {
        if let c = state.snapshot?.claude {
            Label(state.headline, systemImage: ClaudeBadge(state: c).symbol(c))
        } else {
            Label(state.headline, systemImage: "leaf.fill")
        }
    }
}
