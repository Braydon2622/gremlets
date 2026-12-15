import Foundation

/// The heart of Gremlets: your Gremlets share one dream they are building together, and the only thing that moves
/// it forward is you doing your own real work, whatever kind it is. Writing, coding, drawing, studying: it all goes
/// into the same dream.
///
/// The rules that matter:
/// - **Counts only.** The Workshop is fed how many seconds you were active, how many keys and clicks happened and
///   which app was in front. It never sees which keys, what you typed, a window title or anything on screen.
/// - **Only in apps you pick.** Time in an app that isn't matched to a craft is not counted at all.
/// - **No punishment.** Nothing here ever goes down. A day off costs nothing; the dream waits where you left it.
/// - **Rest is part of it.** After a long stretch the Gremlet asks for a break, and a break counts as a good thing.
public enum Calling: String, CaseIterable, Codable, Sendable {
    case writing, coding, drawing, studying, music, numbers, making

    public var title: String {
        switch self {
        case .writing: return "Writing"
        case .coding: return "Coding"
        case .drawing: return "Drawing"
        case .studying: return "Studying"
        case .music: return "Music"
        case .numbers: return "Spreadsheets"
        case .making: return "Making"
        }
    }

    /// Reading and thinking leave long gaps between clicks, so a studying session tolerates a longer quiet spell.
    public var quietAllowed: Double { self == .studying ? 180 : self == .drawing ? 90 : 60 }

    /// Apps matched out of the box, by the start of the bundle identifier. You can change any of them.
    static let defaults: [(String, Calling)] = [
        ("com.apple.iWork.Pages", .writing), ("com.microsoft.Word", .writing), ("com.literatureandlatte.scrivener", .writing),
        ("com.ulyssesapp", .writing), ("pro.writer", .writing), ("md.obsidian", .writing), ("com.apple.Notes", .writing),
        ("com.apple.TextEdit", .writing), ("net.shinyfrog.bear", .writing), ("com.google.docs", .writing),
        ("com.apple.dt.Xcode", .coding), ("com.microsoft.VSCode", .coding), ("com.todesktop.230313mzl4w4u92", .coding),
        ("com.jetbrains", .coding), ("dev.zed.Zed", .coding), ("com.sublimetext", .coding), ("com.apple.Terminal", .coding),
        ("com.googlecode.iterm2", .coding), ("com.mitchellh.ghostty", .coding), ("dev.warp.Warp", .coding),
        ("com.adobe.Photoshop", .drawing), ("com.adobe.illustrator", .drawing), ("com.figma.Desktop", .drawing),
        ("com.seriflabs.affinity", .drawing), ("org.krita", .drawing), ("com.aseprite", .drawing), ("org.blender", .drawing),
        ("com.celsys.clipstudiopaint", .drawing), ("com.bohemiancoding.sketch3", .drawing), ("com.pixelmatorteam", .drawing),
        ("com.apple.iBooksX", .studying), ("net.ankiweb", .studying), ("com.apple.Preview", .studying), ("com.amazon.Kindle", .studying),
        ("com.readdle.PDFExpert", .studying), ("notion.id", .studying), ("com.goodnotesapp", .studying),
        ("com.apple.logic10", .music), ("com.apple.garageband", .music), ("com.ableton.live", .music),
        ("com.image-line.flstudio", .music), ("com.avid.ProTools", .music), ("com.cockos.reaper", .music), ("com.makemusic", .music),
        ("com.apple.iWork.Numbers", .numbers), ("com.microsoft.Excel", .numbers), ("com.google.sheets", .numbers),
        ("com.apple.FinalCut", .making), ("com.apple.iMovieApp", .making), ("com.adobe.PremierePro", .making),
        ("com.blackmagic-design.DaVinciResolve", .making), ("com.unity3d", .making), ("com.epicgames", .making),
        ("com.apple.iWork.Keynote", .making), ("com.microsoft.Powerpoint", .making), ("org.godotengine", .making),
    ]

    public static func byDefault(bundleID: String) -> Calling? {
        let id = bundleID.lowercased()
        return defaults.first { id.hasPrefix($0.0.lowercased()) }?.1
    }
}

/// The one dream the Gremlets build together, in order; after the last they start over, bigger.
public enum Dream {
    public static let titles = ["A little bridge", "A treehouse", "A lighthouse", "A hot air balloon", "A floating island"]
    public static let steps = ["the plans", "gathering materials", "the foundation", "the frame", "the tricky part",
                               "the finishing touches", "a coat of paint", "the big reveal"]
}

/// One day of your work. Seconds per craft, and how many keys and clicks happened. That is all that is kept.
public struct WorkDay: Codable, Equatable, Sendable {
    public var day: String
    public var seconds: [String: Double] = [:]
    public var keys = 0
    public var clicks = 0
    public var rests = 0
    public init(day: String) { self.day = day }
    public var total: Double { seconds.values.reduce(0, +) }
    public var minutes: Int { Int(total / 60) }
}

public struct FinishedDream: Codable, Equatable, Sendable {
    public var title: String
    public var day: String
}

public enum WorkshopEvent: Equatable, Sendable {
    /// You settled into a craft: its Gremlet gets to work too.
    case began(Calling)
    /// You've been away from it for a while (or switched to something uncounted): it puts its tools down.
    case paused(Calling)
    /// The dream moved on a step ("the foundation is done").
    case step(dream: String, step: String, number: Int)
    case dreamFinished(title: String)
    case goalReached(minutes: Int)
    /// A long stretch without a break.
    case restSuggested(minutesWorked: Int)
    case restOver
}

/// What the Mac tells the Workshop about the last moment. Nothing in here can identify what you were doing beyond
/// which app was in front.
public struct WorkSample: Sendable {
    public var day: String
    public var now: Double
    public var dt: Double
    public var bundleID: String?
    /// Seconds since any key, click or scroll.
    public var idle: Double
    public var keys: Int
    public var clicks: Int
    public init(day: String, now: Double, dt: Double, bundleID: String?, idle: Double, keys: Int = 0, clicks: Int = 0) {
        self.day = day; self.now = now; self.dt = dt; self.bundleID = bundleID; self.idle = idle; self.keys = keys; self.clicks = clicks
    }
}

public struct Workshop: Codable, Equatable, Sendable {
    /// Seconds of your work a dream step takes: short at first so the first one lands in minutes, then steady.
    public static let stepSeconds: [Double] = [5, 10, 15, 20, 25, 30, 35, 40].map { $0 * 60 }
    public static let dreamSeconds = stepSeconds.reduce(0, +)
    public static let daysKept = 60
    /// Settled in for this long before the Gremlet starts (so a glance at an app doesn't count as a session).
    public static let settle = 8.0
    /// Away from it this long and the Gremlet puts its tools down.
    public static let drift = 150.0

    /// Your own app choices: bundle id → craft, or "" for "never count this app".
    public var apps: [String: String] = [:]
    /// Seconds of your work put into the dream, ever, all crafts together. Only goes up.
    public var effort = 0.0
    public var finished: [FinishedDream] = []
    public var today = WorkDay(day: "")
    public var history: [WorkDay] = []
    public var goalMinutes = 60
    public var restEvery = 50
    public var restMinutes = 5
    /// Counting switched off by you.
    public var off = false

    // The session in progress (not worth saving precisely, but harmless).
    public var current: Calling?
    var settling: Calling?
    var settledFor = 0.0
    var awayFor = 0.0
    public var sinceRest = 0.0
    var restAsked = false
    public var restUntil: Double?
    var goalDay = ""
    var countedDay = ""
    /// Days you've shown up, ever. A count, never a streak: a missed day breaks nothing.
    public var daysWorked = 0

    public init() {}

    // MARK: Apps and crew

    public func calling(for bundleID: String?) -> Calling? {
        guard let id = bundleID, !id.isEmpty else { return nil }
        if let mine = apps[id] { return Calling(rawValue: mine) }
        return Calling.byDefault(bundleID: id)
    }

    /// Match an app to a craft, or pass nil to never count it.
    public mutating func set(app bundleID: String, to calling: Calling?) { apps[bundleID] = calling?.rawValue ?? "" }

    // MARK: Dreams

    public struct Progress: Equatable, Sendable {
        public var dream: String
        /// Steps done in this dream (0...8).
        public var stepsDone: Int
        /// The step being worked on now, and how far through it (0..<1).
        public var step: String
        public var fraction: Double
        public var dreamsFinished: Int
        public var minutesToNext: Int
    }

    public var progress: Progress {
        let done = Int(effort / Self.dreamSeconds)
        var left = effort - Double(done) * Self.dreamSeconds
        var i = 0
        while i < Self.stepSeconds.count - 1 && left >= Self.stepSeconds[i] { left -= Self.stepSeconds[i]; i += 1 }
        let lap = done / Dream.titles.count
        let name = Dream.titles[done % Dream.titles.count] + (lap > 0 ? " (bigger, round \(lap + 1))" : "")
        return Progress(dream: name, stepsDone: i, step: Dream.steps[i], fraction: min(left / Self.stepSeconds[i], 0.999),
                        dreamsFinished: done, minutesToNext: max(1, Int(((Self.stepSeconds[i] - left) / 60).rounded(.up))))
    }

    // MARK: The clock

    public var resting: Bool { restUntil != nil }

    public mutating func startRest(now: Double) {
        restUntil = now + Double(restMinutes) * 60
        restAsked = false
    }

    /// Feed it the last moment; it says what happened.
    public mutating func feed(_ s: WorkSample) -> [WorkshopEvent] {
        var out: [WorkshopEvent] = []
        if today.day != s.day {
            if !today.day.isEmpty && today.total > 0 { history.append(today) }
            if history.count > Self.daysKept { history.removeFirst(history.count - Self.daysKept) }
            today = WorkDay(day: s.day)
        }
        let dt = min(max(s.dt, 0), 5)

        if let until = restUntil {
            if s.now >= until {
                restUntil = nil; sinceRest = 0; restAsked = false; today.rests += 1
                out.append(.restOver)
            }
            return out
        }
        // A real pause away from the keyboard is a rest too, whether or not you pressed anything.
        if s.idle >= Double(restMinutes) * 60, sinceRest > 0 { sinceRest = 0; restAsked = false }

        let here = off ? nil : calling(for: s.bundleID)
        let active = here.map { s.idle < $0.quietAllowed } ?? false

        if let c = here, active {
            awayFor = 0
            if current != c {
                if settling != c { settling = c; settledFor = 0 }
                settledFor += dt
                if settledFor >= Self.settle {
                    if let old = current { out.append(.paused(old)) }
                    current = c; settling = nil
                    out.append(.began(c))
                }
            }
        } else {
            settling = nil; settledFor = 0
            if let c = current {
                awayFor += dt
                if awayFor >= Self.drift { current = nil; awayFor = 0; out.append(.paused(c)) }
            }
        }

        guard let c = current, here == c, active else { return out }
        let before = progress
        effort += dt
        today.seconds[c.rawValue, default: 0] += dt
        today.keys += max(0, s.keys)
        today.clicks += max(0, s.clicks)
        sinceRest += dt
        if countedDay != s.day, today.total >= 60 { countedDay = s.day; daysWorked += 1 }
        let after = progress
        if after.dreamsFinished > before.dreamsFinished {
            finished.append(FinishedDream(title: before.dream, day: s.day))
            out.append(.dreamFinished(title: before.dream))
        } else if after.stepsDone > before.stepsDone {
            out.append(.step(dream: after.dream, step: Dream.steps[before.stepsDone], number: after.stepsDone))
        }
        if goalDay != s.day, today.total >= Double(goalMinutes) * 60 {
            goalDay = s.day
            out.append(.goalReached(minutes: goalMinutes))
        }
        if !restAsked, restEvery > 0, sinceRest >= Double(restEvery) * 60 {
            restAsked = true
            out.append(.restSuggested(minutesWorked: Int(sinceRest / 60)))
        }
        return out
    }

    // MARK: Looking back

    /// Exactly what is stored about you, in words, for the "what Gremlets counts" panel.
    public var ledger: [String] {
        ["Minutes of work per craft, per day (\(history.count + 1) day\(history.isEmpty ? "" : "s") kept, \(Self.daysKept) at most)",
         "How many keys were pressed today: \(today.keys). Never which keys.",
         "How many clicks today: \(today.clicks). Never where.",
         "Which of your apps count for which craft (\(apps.count) chosen by you)",
         "Nothing else. No words, no window titles, no screenshots, and nothing leaves this Mac."]
    }
}
