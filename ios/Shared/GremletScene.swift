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
    var play = Play()
    var body: some View {
        let time = SkyTime(date)
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                MossGround(night: time == .night).frame(height: g.size.height * 0.24)
                VStack(spacing: 0) {
                    HStack {
                        ClaudeBadge(state: state.snapshot?.claude)
                        Spacer(minLength: 0)
                        BerryButton()
                    }
                    Spacer(minLength: 0)
                    let size = g.size.height * 0.4
                    Playfield(gremlets: Array(state.gremlets.prefix(2)), date: date, play: play, size: size)
                        .frame(height: size * 1.4)
                        .padding(.bottom, g.size.height * 0.12)
                }
                .padding(10)
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.headline).font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct MediumScene: View {
    var state: SceneState
    var date: Date
    var play = Play()
    var body: some View {
        let time = SkyTime(date)
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                MossGround(night: time == .night).frame(height: g.size.height * 0.26)
                HStack(alignment: .top) {
                    BerryButton()
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 4) {
                        ClaudeBadge(state: state.snapshot?.claude)
                        Text(state.headline).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                        if let d = state.detail { Text(d).font(.caption).lineLimit(1).opacity(0.8) }
                    }
                    .foregroundStyle(time.ink)
                }
                .padding(12)
                .frame(maxHeight: .infinity, alignment: .top)
                let size = min(g.size.height * 0.38, g.size.width * 0.16)
                Playfield(gremlets: Array(state.gremlets.prefix(4)), date: date, play: play, size: size)
                    .frame(height: size * 1.4)
                    .padding(.horizontal, 6)
                    .padding(.bottom, g.size.height * 0.12)
            }
        }
    }
}

struct LargeScene: View {
    var state: SceneState
    var date: Date
    var play = Play()
    var body: some View {
        let time = SkyTime(date)
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                MossGround(night: time == .night).frame(height: g.size.height * 0.2)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Gremlets").font(.headline.weight(.heavy))
                        BerryButton()
                        Spacer()
                        ClaudeBadge(state: state.snapshot?.claude)
                    }
                    .foregroundStyle(time.ink)
                    Text(state.headline).font(.title3.weight(.bold)).foregroundStyle(time.ink)
                    if let s = state.snapshot, !s.sessions.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(s.sessions.prefix(4).enumerated()), id: \.offset) { _, se in
                                HStack(spacing: 6) {
                                    ClaudeBadge(state: se.state, compact: true)
                                    Text(se.project).font(.caption).lineLimit(1)
                                }
                            }
                            if s.doneToday > 0 { Text("\(s.doneToday) finished today").font(.caption2).opacity(0.75) }
                        }
                        .foregroundStyle(time.ink)
                    } else if let d = state.detail {
                        Text(d).font(.caption).foregroundStyle(time.ink.opacity(0.8))
                    }
                    Spacer(minLength: 0)
                    let size = min(g.size.width * 0.18, g.size.height * 0.22)
                    Playfield(gremlets: Array(state.gremlets.prefix(4)), date: date, play: play, size: size)
                        .frame(height: size * 1.4)
                        .padding(.bottom, g.size.height * 0.06)
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(state.gremlets.prefix(4).enumerated()), id: \.offset) { _, gr in
                            Text("\(gr.name) · \(gr.doing.label)").font(.caption2.weight(.semibold))
                        }
                    }
                    .foregroundStyle(.white)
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
                if let d = state.detail { Text(d).font(.caption).lineLimit(1) }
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
