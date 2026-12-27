import Foundation

/// What you seem to be doing on the Mac, from the app in front and what's making sound. Only app identities and
/// "is it playing audio" are looked at: never window titles, page contents or what you type.
public enum MacActivity: String, CaseIterable, Sendable {
    case claude, coding, music, video, design, writing, chatting, email, browsing, numbers, gaming, idle

    static let apps: [(MacActivity, [String])] = [
        (.claude, ["com.anthropic.claudefordesktop", "com.anthropic.claude"]),
        (.coding, ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "dev.zed.Zed",
                   "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.jetbrains", "com.sublimetext"]),
        (.music, ["com.apple.Music", "com.spotify.client", "com.tidal.desktop", "com.deezer.deezer-desktop", "com.apple.podcasts"]),
        (.video, ["com.apple.TV", "com.colliderli.iina", "org.videolan.vlc", "com.apple.QuickTimePlayerX", "com.netflix", "tv.twitch"]),
        (.design, ["com.figma.Desktop", "com.adobe", "com.aseprite", "com.bohemiancoding.sketch3", "com.pixelmatorteam", "com.seriflabs", "com.canva"]),
        (.writing, ["com.apple.Notes", "com.apple.iWork.Pages", "com.microsoft.Word", "notion.id", "md.obsidian", "com.apple.TextEdit", "com.ulyssesapp", "net.shinyfrog.bear"]),
        (.chatting, ["com.apple.MobileSMS", "com.hnc.Discord", "com.tinyspeck.slackmacgap", "ru.keepcoder.Telegram", "net.whatsapp.WhatsApp", "com.facebook.archon"]),
        (.email, ["com.apple.mail", "com.readdle.smartemail", "com.microsoft.Outlook", "com.superhuman"]),
        (.numbers, ["com.apple.iWork.Numbers", "com.microsoft.Excel", "com.apple.iWork.Keynote", "com.microsoft.Powerpoint"]),
        (.gaming, ["com.valvesoftware.steam", "com.blizzard", "com.epicgames", "com.mojang", "com.riotgames"]),
        (.browsing, ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "org.mozilla.firefox", "com.brave.Browser",
                     "com.microsoft.edgemac", "com.operasoftware", "com.vivaldi"]),
    ]

    /// Which activity an app belongs to (prefix match on its bundle ID, so families like com.adobe.* all count).
    public static func of(bundleID: String?) -> MacActivity? {
        guard let id = bundleID?.lowercased() else { return nil }
        return apps.first { $0.1.contains { id.hasPrefix($0.lowercased()) } }?.0
    }

    /// The whole picture: music playing anywhere wins over a quiet app in front, a browser that's playing sound is
    /// probably a video, and a long time without a key or a click is "away".
    public static func classify(front bundleID: String?, frontPlayingAudio: Bool, musicPlaying: Bool, idleSeconds: Double) -> MacActivity? {
        if idleSeconds > 600 { return .idle }
        let app = of(bundleID: bundleID)
        if app == .browsing, frontPlayingAudio { return .video }
        if app == .video || app == .gaming { return app }
        if musicPlaying, app != .claude, app != .coding { return .music }   // coding to music still reads as coding
        return app
    }
}

/// The Gremlets' little comments on what you're up to: cute, short, never nagging. `Chatter` decides when to say
/// something (not too often, a while after you settle into something new) and picks a line it hasn't just said.
public struct Chatter: Sendable {
    public static let lines: [MacActivity: [String]] = [
        .claude: ["You ask, it types, I garden. Good system.", "Tell it I said please.", "I'm helping. It's subtle.", "Big plans? I brought a small shovel."],
        .coding: ["I found a beetle in there. A nice one.", "I'll watch the brackets. You do the rest.", "Lots of typing. Very little mowing.", "Save often. I do, with acorns."],
        .music: ["Good one. My foot's going.", "I know this one. I don't, but I will.", "Bit louder? The moss likes bass.", "Don't look. I'm dancing."],
        .video: ["What are we watching? Shove over.", "Don't tell me how it ends.", "Is that one the baddie?", "I'll be quiet. Mostly."],
        .design: ["That corner's nice. Keep that corner.", "More green. I always say more green.", "Bit to the left. No, you're right.", "Could you draw me taller?"],
        .writing: ["I'll sit still while you think.", "Good word, that one.", "Start in the middle. I always do.", "Put a snail in it."],
        .chatting: ["Say hello from the moss.", "Is it about me? It can be about me.", "Take your time. I'll weed.", "Tell them about the garden."],
        .email: ["Letters! I only ever get leaves.", "Short ones get answered first.", "Anything for me? No? Fine.", "One less than before. That's progress."],
        .browsing: ["What are we looking for?", "That's a lot of tabs. I'm not judging.", "Find anything good?", "Go back one. That was interesting."],
        .numbers: ["So many little boxes. Very tidy.", "I can count to eleven. Ask me.", "Carry the one. I'll carry a leaf.", "Do the green ones mean good?"],
        .gaming: ["Left! Your other left!", "I'd have jumped. I always jump.", "Can I watch? I'm already watching.", "You had that one."],
        .idle: ["Gone for a bit? I'll mind the place.", "Your chair's still warm. I checked.", "Quiet, isn't it. I like it quiet.", "I'll be here. I'm always here."],
    ]

    /// Never two comments closer than this; a new activity has to last this long before we notice it; and with nothing
    /// new, a comment now and then.
    public var minGap = 6.0 * 60, settle = 90.0, steadyGap = 14.0 * 60
    public private(set) var lastSaid = -1e9
    private var current: MacActivity?
    private var since = 0.0
    private var commented: MacActivity?
    private var recent: [String] = []

    public init() {}

    /// Called every so often with what you're doing; returns a line when it's time to say one.
    public mutating func update(_ activity: MacActivity?, now: Double, roll: Double = Double.random(in: 0...1)) -> String? {
        if activity != current { current = activity; since = now }
        guard let a = activity, now - since >= settle, now - lastSaid >= minGap else { return nil }
        let fresh = a != commented
        // Something new: say so. The same thing for a long while: now and then (a roll keeps it from feeling clockwork).
        guard fresh || (now - lastSaid >= steadyGap && roll < 0.5) else { return nil }
        let pool = Self.lines[a] ?? []
        let choices = pool.filter { !recent.contains($0) }
        guard let line = (choices.isEmpty ? pool : choices).randomElement() else { return nil }
        recent.append(line); if recent.count > 8 { recent.removeFirst() }
        commented = a
        lastSaid = now
        return line
    }
}
