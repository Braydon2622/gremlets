import SwiftUI
import GremletsCore

/// App Store screenshots (6.9" iPhone, 1320 × 2868): a headline over the real widgets, and the app's screens drawn in
/// the same style. Rendered by render-previews.sh into <out>/appstore/.
enum StoreShots {
    static let size = CGSize(width: 402, height: 874)   // × 3 = 1206 × 2622, the 6.3" size App Store Connect asks for

    @MainActor
    static func render(save: (AnyView, String, CGSize) -> Void, state: SceneState, date: Date, night: SceneState, nightDate: Date) {
        save(AnyView(Shot(title: "Answer Claude\nfrom anywhere", subtitle: "Allow, deny or reply right from the alert.") { ApproveMock() }), "appstore/1-approve", size)
        save(AnyView(Shot(title: "Review the diff,\nthen commit", subtitle: "Every file, every line, and whether the tests passed.") { ReviewMock() }), "appstore/2-review", size)
        save(AnyView(Shot(title: "A little world on\nyour Home Screen", subtitle: "Your Gremlets, their mossy house, and Claude's timer.") {
            VStack(spacing: 18) {
                widget(.large, LargeScene(state: state, date: date), state: state, date: date, CGSize(width: 364, height: 382))
                widget(.medium, MediumScene(state: night, date: nightDate), state: night, date: nightDate, CGSize(width: 364, height: 170))
            }
        }), "appstore/3-widgets", size)
        save(AnyView(Shot(title: "Every session,\none glance", subtitle: "Your Mac and your PC on the Lock Screen and your watch.") { LockShot() }), "appstore/4-lock", size)
    }

    /// iPad 13" (2064 × 2752; render-previews.sh trims the last pixel row to size): the same four, centred in a
    /// wider frame.
    static let padSize = CGSize(width: 688, height: 918)

    @MainActor
    static func renderPad(save: (AnyView, String, CGSize) -> Void, state: SceneState, date: Date, night: SceneState, nightDate: Date) {
        func pad<V: View>(_ t: String, _ s: String, _ v: V) -> AnyView {
            AnyView(Shot(title: t, subtitle: s, titleSize: 52) { v.frame(maxWidth: 520) })
        }
        save(pad("Answer Claude from anywhere", "Allow, deny or reply right from the alert.", ApproveMock()), "appstore/ipad-1-approve", padSize)
        save(pad("Review the diff, then commit", "Every file, every line, and whether the tests passed.", ReviewMock()), "appstore/ipad-2-review", padSize)
        save(pad("A little world on your Home Screen", "Your Gremlets, their mossy house, and Claude's timer.", VStack(spacing: 18) {
            widget(.large, LargeScene(state: state, date: date), state: state, date: date, CGSize(width: 364, height: 382))
            widget(.medium, MediumScene(state: night, date: nightDate), state: night, date: nightDate, CGSize(width: 364, height: 170))
        }), "appstore/ipad-3-widgets", padSize)
        save(pad("Every session, one glance", "Your Mac and your PC on the Lock Screen and your watch.", LockShot()), "appstore/ipad-4-lock", padSize)
    }

    /// The subscription review screenshot: the app's Plus card (GremletsApp/Plus.swift) with both prices.
    @MainActor
    static func renderPlus(save: (AnyView, String, CGSize) -> Void) {
        save(AnyView(PlusShot()), "appstore/plus-review", size)
    }

    /// Apple Watch Ultra (422 × 514): the watch app's three screens.
    static let watchSize = CGSize(width: 211, height: 257)

    @MainActor
    static func renderWatch(save: (AnyView, String, CGSize) -> Void) {
        save(AnyView(WatchScreen(title: "Claude") {
            WatchRow(title: "Run a command?", sub: "Gremlets")
            WatchRow(title: "Review Claude's changes", sub: "Hearthside · PC")
            WatchRow(title: "Which database should I use?", sub: "Code Sea")
        }), "appstore/watch-1-list", watchSize)
        save(AnyView(WatchScreen(title: "Mac") {
            Text("Run a command?").font(.system(size: 15, weight: .semibold))
            Text("npm test -- --coverage").font(.system(size: 12)).foregroundStyle(.secondary)
            WatchButton(title: "Allow", fill: Color(red: 0.25, green: 0.6, blue: 0.3))
            WatchButton(title: "Deny", fill: Color.white.opacity(0.14), ink: Color(red: 1, green: 0.42, blue: 0.4))
            WatchButton(title: "Reply", fill: Color.white.opacity(0.14))
        }), "appstore/watch-2-allow", watchSize)
        save(AnyView(WatchScreen(title: "PC") {
            Text("Review Claude's changes").font(.system(size: 15, weight: .semibold))
            Text("3 files · +42 −9 · tests passed").font(.system(size: 12)).foregroundStyle(.secondary)
            WatchButton(title: "Commit", fill: Color(red: 0.25, green: 0.6, blue: 0.3))
            WatchButton(title: "Discard (stash)", fill: Color.white.opacity(0.14), ink: Color(red: 1, green: 0.42, blue: 0.4))
            WatchButton(title: "Ask for changes", fill: Color.white.opacity(0.14))
        }), "appstore/watch-3-review", watchSize)
    }

    @MainActor
    static func widget<V: View>(_ k: Backdrop.Size, _ v: V, state: SceneState, date: Date, _ s: CGSize) -> some View {
        ZStack { SceneBackdrop(state: state, date: date, size: k); v }
            .frame(width: s.width, height: s.height)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            .environment(\.colorScheme, .light)
    }
}

/// The frame every screenshot shares: deep green to dusk, a big headline, the content below.
struct Shot<Content: View>: View {
    var title: String
    var subtitle: String
    var titleSize: CGFloat = 40
    @ViewBuilder var content: Content
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.07, green: 0.20, blue: 0.16), Color(red: 0.13, green: 0.15, blue: 0.30), Color(red: 0.36, green: 0.22, blue: 0.32)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 12) {
                Text(title).font(.system(size: titleSize, weight: .heavy, design: .rounded)).multilineTextAlignment(.center).lineSpacing(-2)
                Text(subtitle).font(.system(size: 18, weight: .medium)).multilineTextAlignment(.center).opacity(0.75).padding(.horizontal, 30)
                Spacer().frame(height: 14)
                content
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.top, 70)
        }
    }
}

/// A notification card in the iOS style.
struct AlertCard: View {
    var app = "GREMLETS"
    var title: String
    var bodyText: String
    var buttons: [String]
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                AppIconImage().frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(app).font(.system(size: 12, weight: .semibold)).opacity(0.6); Spacer(); Text("now").font(.system(size: 12)).opacity(0.6) }
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(bodyText).font(.system(size: 15)).opacity(0.9).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            ForEach(buttons, id: \.self) { b in
                Divider().overlay(Color.white.opacity(0.15))
                Text(b).font(.system(size: 17, weight: b == buttons.first ? .semibold : .regular))
                    .foregroundStyle(b.hasPrefix("Deny") || b.hasPrefix("Discard") ? Color(red: 1, green: 0.42, blue: 0.4) : .white)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        }
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.16)))
        .padding(.horizontal, 22)
    }
}

struct ApproveMock: View {
    var body: some View {
        VStack(spacing: 16) {
            AlertCard(title: "Gremlets: Run a command?", bodyText: "npm test -- --coverage", buttons: ["Allow", "Deny", "Reply"])
            AlertCard(title: "Hearthside: Claude asks", bodyText: "Should the save button stay disabled until the form is valid?", buttons: [])
            HStack {
                Text("Yes, and show what's missing").font(.system(size: 16))
                Spacer()
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 28)).foregroundStyle(Color(red: 0.45, green: 0.8, blue: 0.4))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Capsule().fill(.white.opacity(0.16)))
            .padding(.horizontal, 22)
            AlertCard(title: "Gremlets: Claude is done", bodyText: "Tests pass. Ready for your review.", buttons: [])
        }
    }
}

struct ReviewMock: View {
    let lines: [(String, Int)] = [("@@ -12,7 +12,9 @@ func save()", 0), ("   guard form.isValid else {", 0), ("-      return", -1), ("+      showError(form.firstProblem)", 1),
                                  ("+      return", 1), ("   }", 0), ("-  store.write(form)", -1), ("+  try await store.write(form)", 1), ("+  toast(\"Saved\")", 1)]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("+42").foregroundStyle(.green); Text("−9").foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45)); Text("3 files").opacity(0.7)
                Spacer()
                Label("Tests passed", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
            }
            .font(.system(size: 16, weight: .semibold).monospacedDigit())
            VStack(alignment: .leading, spacing: 0) {
                Text("SaveForm.swift").font(.system(size: 14, weight: .bold, design: .monospaced)).padding(10)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l.0).font(.system(size: 13, design: .monospaced)).padding(.horizontal, 10).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(l.1 > 0 ? Color.green.opacity(0.22) : (l.1 < 0 ? Color.red.opacity(0.22) : .clear))
                }
            }
            .padding(.bottom, 8)
            .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.35)))
            HStack(spacing: 10) {
                Text("Commit").font(.system(size: 17, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color(red: 0.25, green: 0.6, blue: 0.3)))
                Text("Discard").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color(red: 1, green: 0.5, blue: 0.5))
                    .frame(maxWidth: .infinity).padding(.vertical, 13).background(RoundedRectangle(cornerRadius: 13).fill(.white.opacity(0.12)))
            }
            Text("Ask for changes…").opacity(0.55).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.25)))
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.1)))
        .padding(.horizontal, 22)
    }
}

struct LockShot: View {
    var body: some View {
        VStack(spacing: 6) {
            Text("Monday, November 24").font(.system(size: 18, weight: .semibold)).opacity(0.85)
            Text("2:05").font(.system(size: 96, weight: .bold, design: .rounded))
            HStack(spacing: 14) { ControlCircle(); ControlRect() }.padding(.top, 6)
            AlertCard(title: "Hearthside (PC): review Claude's changes", bodyText: "3 files · +42 −9 · tests passed", buttons: ["Commit", "Ask for Changes", "Discard (Stash)"])
                .padding(.top, 24)
        }
    }
}

/// The iPhone app's desk without Plus: the Plus card as PlusCard draws it, in iOS's light grouped look.
struct PlusShot: View {
    let tint = Color(red: 0.0, green: 0.48, blue: 1.0)
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("9:41").font(.system(size: 17, weight: .semibold)); Spacer() }.padding(.top, 16).padding(.horizontal, 12)
            Text("Desk").font(.system(size: 34, weight: .bold)).padding(.top, 20)
            VStack(alignment: .leading, spacing: 12) {
                Label("Gremlets Plus", systemImage: "sparkles").font(.system(size: 20, weight: .bold))
                VStack(alignment: .leading, spacing: 8) {
                    feature("hand.raised.fill", "Allow, deny and answer Claude from your phone while you're away")
                    feature("doc.text.magnifyingglass", "Review Claude's changes, then commit, ask for changes or discard")
                    feature("text.badge.plus", "Queue the next task, or ask Siri to")
                    feature("applewatch", "Answer from your Apple Watch")
                    feature("pc", "Claude on your Windows PC too")
                }
                price("Gremlets Plus Monthly", "$2.99 / month")
                price("Gremlets Plus Yearly", "$29.99 / year")
                Text("Restore Purchase").font(.system(size: 13)).foregroundStyle(tint)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white))
            Spacer()
        }
        .padding(.horizontal, 16)
        .foregroundStyle(.black)
        .background(Color(red: 0.95, green: 0.95, blue: 0.97))
        .environment(\.colorScheme, .light)
    }
    func feature(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 22)
            Text(text).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
        }
    }
    func price(_ name: String, _ p: String) -> some View {
        HStack { Text(name); Spacer(); Text(p) }
            .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Capsule().fill(tint))
    }
}

/// A watchOS screen: black, the title and clock on top, content below (as GremletsWatch/WatchApp.swift lays it out).
struct WatchScreen<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color(red: 0.45, green: 0.8, blue: 0.4))
                Spacer()
                Text("2:05").font(.system(size: 16, weight: .semibold))
            }
            .padding(.bottom, 2)
            content
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }
}

struct WatchRow: View {
    var title: String
    var sub: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
            Text(sub).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.14)))
    }
}

struct WatchButton: View {
    var title: String
    var fill: Color
    var ink: Color = .white
    var body: some View {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(ink)
            .frame(maxWidth: .infinity).padding(.vertical, 9)
            .background(Capsule().fill(fill))
    }
}

/// The real app icon (the Moss Peeker), from the asset catalog.
struct AppIconImage: View {
    var body: some View {
        if let img = NSImage(contentsOfFile: "ios/GremletsApp/Assets.xcassets/AppIcon.appiconset/icon-1024.png") {
            Image(nsImage: img).resizable().interpolation(.high)
        } else {
            Color.green
        }
    }
}