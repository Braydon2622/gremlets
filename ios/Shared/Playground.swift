import SwiftUI
import WidgetKit
import AppIntents
import GremletsCore

// The widget's toy box. A widget can't run a live animation, so the Gremlets move the way widgets can: the timeline
// holds a new spot for every Gremlet each minute, and WidgetKit glides them between spots. Tapping is done with
// App Intents (buttons that run in the widget itself, iOS 17 / macOS 14): poke a Gremlet and it hops, shows a heart
// and scampers somewhere new; tap the berry and everyone who's awake runs over to share it.

/// What you've done to the Gremlets, kept in the App Group so the widget (and every widget size) sees it.
struct Play: Codable, Equatable, Sendable {
    struct Poke: Codable, Equatable, Sendable { var slot: Int; var at: Double }
    struct Berry: Codable, Equatable, Sendable { var x: Double; var at: Double }
    /// How many times each Gremlet has been poked: it changes where that one wanders next.
    var pokes: [Int: Int] = [:]
    var lastPoke: Poke?
    var berry: Berry?
}

enum PlayStore {
    #if os(macOS)
    static let suite = MacWidget.group
    #else
    static let suite = "group.com.braydonhart.gremlets"
    #endif
    private static let key = "widget.play"
    private static var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }

    static var play: Play {
        guard let d = defaults.data(forKey: key), let p = try? JSONDecoder().decode(Play.self, from: d) else { return Play() }
        return p
    }

    static func update(_ change: (inout Play) -> Void) {
        var p = play
        change(&p)
        if let d = try? JSONEncoder().encode(p) { defaults.set(d, forKey: key) }
    }
}

// MARK: Buttons

struct PokeGremlet: AppIntent {
    static let title: LocalizedStringResource = "Poke a Gremlet"
    static let isDiscoverable = false

    @Parameter(title: "Gremlet") var slot: Int

    init() {}
    init(slot: Int) { self.slot = slot }

    func perform() async throws -> some IntentResult {
        let now = Date().timeIntervalSince1970
        PlayStore.update { p in
            p.pokes[slot, default: 0] += 1
            p.lastPoke = .init(slot: slot, at: now)
        }
        return .result()
    }
}

struct DropBerry: AppIntent {
    static let title: LocalizedStringResource = "Drop a berry"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        let now = Date().timeIntervalSince1970
        PlayStore.update { p in
            // Land somewhere different from last time, so they have to run for it.
            var x = Double.random(in: 0.18...0.82)
            if let last = p.berry?.x, abs(last - x) < 0.2 { x = last > 0.5 ? x * 0.6 : min(0.82, x + 0.3) }
            p.berry = .init(x: x, at: now)
        }
        return .result()
    }
}

// MARK: Where everyone is

enum Wander {
    /// A berry lasts this long before it's all eaten.
    static let berryLasts: Double = 150
    /// A poke shows its hop and heart this long.
    static let pokeLasts: Double = 5

    struct Pose: Equatable {
        var x: CGFloat
        var faceLeft: Bool
        var doing: WidgetSnapshot.Doing
        var step: Int
        var hop: Bool
        var heart: Bool
        var eating: Bool
    }

    static func berryOut(_ play: Play, at date: Date) -> Play.Berry? {
        guard let b = play.berry else { return nil }
        let age = date.timeIntervalSince1970 - b.at
        return age >= 0 && age < berryLasts ? b : nil
    }

    /// `reach` is one Gremlet's width as a share of the field, so they crowd the berry without standing on each other.
    static func pose(_ g: WidgetSnapshot.Gremlet, slot: Int, of count: Int, at date: Date, play: Play,
                     reach: CGFloat = 0.1) -> Pose {
        let t = date.timeIntervalSince1970
        let minute = Int(floor(t / 60))
        let pokes = play.pokes[slot] ?? 0
        let n = CGFloat(max(count, 1))
        let lane = (CGFloat(slot) + 0.5) / n
        // How far from home each kind of Gremlet strays: wanderers and players roam, helpers stay near their desk.
        let roam: CGFloat
        switch g.doing {
        case .sleeping: roam = 0
        case .working, .gardening: roam = 0.45 / n
        case .playing, .wandering: roam = min(0.42, 1.3 / n)
        }
        func spot(_ m: Int) -> CGFloat {
            clamp(lane + (unit(m, slot, pokes) - 0.5) * 2 * roam)
        }
        let here = spot(minute), before = spot(minute - 1)
        var pose = Pose(x: here, faceLeft: here < before, doing: g.doing,
                        step: (minute + slot) & 3, hop: false, heart: false, eating: false)

        if g.doing != .sleeping, let b = berryOut(play, at: date) {
            // Everyone who's awake crowds round the berry, facing it.
            let side: CGFloat = slot % 2 == 0 ? -1 : 1
            let ring = (CGFloat(slot / 2) + 0.75) * reach
            pose.x = clamp(CGFloat(b.x) + side * ring)
            pose.faceLeft = side > 0
            pose.eating = true
            pose.doing = .gardening
        }
        if let p = play.lastPoke, p.slot == slot, t - p.at >= 0, t - p.at < pokeLasts {
            pose.hop = true
            pose.heart = true
            pose.doing = .playing
        }
        return pose
    }

    /// When the picture should change next: every minute for the next half hour, plus the end of a poke or a berry.
    static func moments(after now: Date, play: Play) -> [Date] {
        let t = now.timeIntervalSince1970
        var out: [Date] = []
        let first = (floor(t / 60) + 1) * 60
        for i in 0..<30 { out.append(Date(timeIntervalSince1970: first + Double(i) * 60)) }
        if let p = play.lastPoke, p.at + pokeLasts > t { out.append(Date(timeIntervalSince1970: p.at + pokeLasts)) }
        if let b = play.berry, b.at + berryLasts > t { out.append(Date(timeIntervalSince1970: b.at + berryLasts)) }
        return out
    }

    private static func clamp(_ x: CGFloat) -> CGFloat { min(0.9, max(0.1, x)) }

    /// A steady pseudo-random number in 0..<1 for the same inputs (so every redraw agrees on where everyone is).
    private static func unit(_ a: Int, _ b: Int, _ c: Int) -> CGFloat {
        var z = UInt64(bitPattern: Int64(a)) &* 0x9E3779B97F4A7C15
        z ^= UInt64(bitPattern: Int64(b)) &* 0xBF58476D1CE4E5B9
        z ^= UInt64(bitPattern: Int64(c)) &* 0x94D049BB133111EB
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return CGFloat(z % 10_000) / 10_000
    }
}

// MARK: Drawing

/// The strip of moss the Gremlets roam: each one is a button you can poke.
struct Playfield: View {
    var gremlets: [WidgetSnapshot.Gremlet]
    var date: Date
    var play: Play
    var size: CGFloat

    var body: some View {
        GeometryReader { g in
            ZStack {
                if let b = Wander.berryOut(play, at: date) {
                    BerryView(size: size * 0.32)
                        .position(x: CGFloat(b.x) * g.size.width, y: g.size.height - size * 0.14)
                        .transition(.scale.combined(with: .opacity))
                }
                ForEach(Array(gremlets.enumerated()), id: \.offset) { i, gr in
                    let p = Wander.pose(gr, slot: i, of: gremlets.count, at: date, play: play,
                                        reach: size * 0.85 / max(g.size.width, 1))
                    Button(intent: PokeGremlet(slot: i)) {
                        GremletToy(pose: p, species: gr.species, size: size)
                    }
                    .buttonStyle(.plain)
                    .position(x: p.x * g.size.width, y: g.size.height - size / 2 - (p.hop ? size * 0.32 : 0))
                    .animation(.smooth(duration: 1.6), value: p)
                }
            }
        }
    }
}

struct GremletToy: View {
    var pose: Wander.Pose
    var species: String
    var size: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            GremletSprite(species: species, doing: pose.doing, step: pose.step, flipped: pose.faceLeft)
                .frame(width: size, height: size)
            if pose.heart {
                Image(systemName: "heart.fill")
                    .font(.system(size: size * 0.28, weight: .bold))
                    .foregroundStyle(Color(red: 0.95, green: 0.38, blue: 0.52))
                    .offset(y: -size * 0.22)
                    .transition(.scale.combined(with: .opacity))
            } else if pose.doing == .sleeping {
                Text("z").font(.system(size: size * 0.22, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(x: -size * 0.05, y: size * 0.1)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
    }
}

/// A little pixel-ish berry with a leaf.
struct BerryView: View {
    var size: CGFloat
    var body: some View {
        ZStack(alignment: .top) {
            Circle().fill(Color(red: 0.86, green: 0.22, blue: 0.33))
                .overlay(Circle().fill(.white.opacity(0.55)).frame(width: size * 0.22).offset(x: -size * 0.16, y: -size * 0.16))
                .frame(width: size, height: size)
            Capsule().fill(Color(red: 0.30, green: 0.62, blue: 0.30))
                .frame(width: size * 0.5, height: size * 0.22)
                .rotationEffect(.degrees(-25))
                .offset(x: size * 0.14, y: -size * 0.12)
        }
        .frame(width: size, height: size)
    }
}

/// The berry button in the corner of the bigger sizes.
struct BerryButton: View {
    var body: some View {
        Button(intent: DropBerry()) {
            BerryView(size: 13)
                .padding(6)
                .background(Circle().fill(.white.opacity(0.35)))
        }
        .buttonStyle(.plain)
    }
}
