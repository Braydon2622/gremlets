// Renders the widgets to PNGs on a Mac, for looking at designs without a phone (ios/scripts/render-previews.sh).
// The Home Screen sizes are the real widget views; the Lock Screen options are drawn here as mock-ups in the
// Lock Screen's look (one colour, on the wallpaper).
import SwiftUI
import AppKit
import GremletsCore

@main
struct Previews {
    static let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/gpreviews"

    static func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    static func snap(at d: Date, sessions: [WidgetSnapshot.Session], weather: String?, temp: Double? = 6, done: Int = 3) -> SceneState {
        var s = WidgetSnapshot(at: d.timeIntervalSince1970,
                               gremlets: [.init(species: "antlerstrider2", name: "Antlerstrider", doing: .working),
                                          .init(species: "bonsaiback2", name: "Bonsaiback", doing: .playing),
                                          .init(species: "bouldergolem2", name: "Boulder Golem", doing: .sleeping),
                                          .init(species: "cairnling2", name: "Cairnling", doing: .wandering)],
                               sessions: sessions, doneToday: done)
        s.weather = weather; s.tempC = temp
        return .live(s)
    }

    @MainActor
    static func save<V: View>(_ v: V, _ name: String, _ size: CGSize, scale: CGFloat = 3) {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = scale
        guard let cg = r.cgImage else { print("no image for \(name)"); return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    }

    @MainActor
    static func main() {
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let small = CGSize(width: 170, height: 170), medium = CGSize(width: 364, height: 170), large = CGSize(width: 364, height: 382)
        let moments: [(String, Date, [WidgetSnapshot.Session], String?)] = {
            let noon = date(11, 23, 12, 40), dusk = date(11, 23, 17, 50), night = date(12, 21, 22, 30), rain = date(11, 23, 15, 10)
            return [
                ("1-day-working", noon, [.init(project: "Gremlets", state: .thinking, id: "s1", since: noon.timeIntervalSince1970 - 754)], "clear"),
                ("2-sunset-needs-you", dusk, [.init(project: "Hearthside", state: .waiting, id: "s2", since: dusk.timeIntervalSince1970 - 95),
                                              .init(project: "Gremlets", state: .thinking, id: "s1", since: dusk.timeIntervalSince1970 - 1800)], "clear"),
                ("3-winter-night", night, [], "clear"),
                ("4-rain", rain, [.init(project: "Code Sea", state: .done, id: "s3", since: rain.timeIntervalSince1970 - 300)], "rain"),
            ]
        }()
        for (name, d, sessions, weather) in moments {
            let st = snap(at: d, sessions: sessions, weather: weather)
            func card<V: View>(_ size: Backdrop.Size, _ v: V) -> some View {
                ZStack { SceneBackdrop(state: st, date: d, size: size); v }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .environment(\.colorScheme, .light)
            }
            save(card(.small, SmallScene(state: st, date: d)), "\(name)-small", small)
            save(card(.medium, MediumScene(state: st, date: d)), "\(name)-medium", medium)
            save(card(.large, LargeScene(state: st, date: d)), "\(name)-large", large)
        }
        // Lock Screen options.
        let now = date(11, 23, 14, 5)
        save(LockMock(option: 1, now: now), "lock-option-1-buddy", CGSize(width: 390, height: 300))
        save(LockMock(option: 2, now: now), "lock-option-2-control", CGSize(width: 390, height: 300))
        // App Store screenshots.
        try? FileManager.default.createDirectory(atPath: "\(out)/appstore", withIntermediateDirectories: true)
        let noon = date(11, 23, 12, 40), eve = date(11, 23, 21, 10)
        let rn = Date().timeIntervalSince1970   // the timers count from "now", so they read 12:34, not hours
        let day = snap(at: noon, sessions: [.init(project: "Gremlets", state: .thinking, id: "s1", since: rn - 754),
                                            .init(project: "Hearthside", state: .waiting, id: "s2", since: rn - 95)], weather: "clear")
        let night = snap(at: eve, sessions: [.init(project: "Code Sea", state: .thinking, id: "s3", since: rn - 1300)], weather: "clear")
        StoreShots.render(save: { v, n, s in save(v, n, s) }, state: day, date: noon, night: night, nightDate: eve)
        StoreShots.renderPad(save: { v, n, s in save(v, n, s) }, state: day, date: noon, night: night, nightDate: eve)
        StoreShots.renderPlus(save: { v, n, s in save(v, n, s) })
        StoreShots.renderWatch(save: { v, n, s in save(v, n, s, scale: 2) })
        print("previews in \(out)")
    }
}

/// The Lock Screen, mocked: a dim wallpaper, the clock, and the widget row in one colour.
struct LockMock: View {
    var option: Int
    var now: Date
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.20, green: 0.24, blue: 0.40), Color(red: 0.45, green: 0.30, blue: 0.36)], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 6) {
                Text("Monday, November 23").font(.system(size: 17, weight: .semibold)).opacity(0.85)
                Text("2:05").font(.system(size: 84, weight: .bold, design: .rounded))
                HStack(spacing: 14) {
                    if option == 1 { BuddyCircle(); BuddyRect() } else { ControlCircle(); ControlRect() }
                }
                .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(.top, 26)
        }
    }
}

// MARK: Option 1 — "Pixel buddy": your Gremlet on the Lock Screen, its pose telling you what Claude is doing.

/// A Gremlet frame in the Lock Screen's one-colour style (light parts bright, dark parts see-through).
struct LockSprite: View {
    var species: String
    var doing: WidgetSnapshot.Doing
    var body: some View {
        if let cg = SpriteBook.frame(species, tag: SpriteBook.tag(for: doing)) {
            Image(decorative: cg, scale: 1).resizable().interpolation(.none)
                .grayscale(1).brightness(0.3).contrast(1.3)
                .aspectRatio(1, contentMode: .fit)
        }
    }
}

struct BuddyCircle: View {
    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.14))
            Circle().trim(from: 0, to: 0.62).stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)).padding(3)
            LockSprite(species: "bonsaiback2", doing: .working).padding(11)
        }
        .frame(width: 72, height: 72)
    }
}

struct BuddyRect: View {
    var body: some View {
        HStack(spacing: 8) {
            LockSprite(species: "bonsaiback2", doing: .working).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text("12:34").font(.system(size: 19, weight: .heavy, design: .rounded).monospacedDigit())
                Text("Working · Gremlets").font(.system(size: 11.5, weight: .semibold)).lineLimit(1).opacity(0.85)
                // Today, hour by hour: lit where Claude was at work.
                HStack(spacing: 1.5) {
                    ForEach(0..<24, id: \.self) { h in
                        let worked = [9, 10, 11, 13, 14].contains(h)
                        RoundedRectangle(cornerRadius: 1).fill(.white.opacity(worked ? 0.95 : 0.25)).frame(width: 3.2, height: worked ? 7 : 3)
                    }
                }
                .frame(height: 8, alignment: .bottom)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(width: 172, height: 72)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.14)))
    }
}

// MARK: Option 2 — "Mission control": every session at a glance, the one that needs you first.

struct ControlCircle: View {
    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.14))
            ForEach(0..<3, id: \.self) { i in
                Circle().trim(from: Double(i) / 3 + 0.03, to: Double(i + 1) / 3 - 0.03)
                    .stroke(.white.opacity(i == 0 ? 1 : 0.45), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(4)
            }
            Text("1").font(.system(size: 24, weight: .heavy, design: .rounded))
        }
        .frame(width: 72, height: 72)
    }
}

struct ControlRect: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("Needs you", systemImage: "exclamationmark.circle.fill").font(.system(size: 12, weight: .semibold)).opacity(0.8)
            HStack(alignment: .firstTextBaseline) {
                Text("Hearthside").font(.system(size: 16, weight: .heavy))
                Spacer(minLength: 2)
                Text("1:35").font(.system(size: 16, weight: .heavy).monospacedDigit())
            }
            Text("+2 more").font(.system(size: 12, weight: .semibold)).opacity(0.7)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(width: 172, height: 72, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.14)))
    }
}