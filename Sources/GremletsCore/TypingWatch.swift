import Foundation

/// How sure we are that you're writing in an AI's window.
public enum TypingStage: Equatable, Sendable {
    /// A key or two (a shortcut, say): whatever is over the text goes see-through, but nobody gets up for it.
    case glance
    /// Writing: the helper hops aside.
    case writing
    /// Stopped mid-message, or looking something up in another app. Everything shows again, but the helper stays off
    /// the text box: there's a half-written message in it.
    case paused
}

/// Works out whether you're typing to an AI from how many keys have been pressed (never which ones).
public struct TypingWatch: Sendable {
    public private(set) var window: Int?
    public private(set) var stage = TypingStage.glance
    /// Keys pressed in this message so far: how far up the text box may have grown.
    public private(set) var keys = 0
    private var recent: [(at: Double, count: UInt32)] = [], lastKey = -1e9, sentAt: Double?, front: Int?

    static let quiet = 7.0, draft = 60.0, draftKeys = 12
    public init() {}

    /// The AI in this window got a message. (Another chat may have started by itself, so if you carry on typing it
    /// wasn't yours: see `update`.)
    public mutating func sent(_ now: Double) { if window != nil { sentAt = now } }

    /// Called a few times a second with the system's count of key presses and the AI window in front, if one is.
    public mutating func update(_ now: Double, count: UInt32, front id: Int?) {
        // Keys pressed in the app you just came from don't count here.
        if id != front { front = id; recent = [] }
        let new = recent.last.map { Int(count &- $0.count) } ?? 0
        recent.append((now, count))
        recent.removeAll { now - $0.at > 1.6 }
        if let id, id == window, new > 0 { lastKey = now; keys += new }

        if let s = sentAt, now - s >= 0.7 {
            sentAt = nil
            if lastKey <= s + 0.25 { clear(); return }
        }
        // The first key in an AI's window: make way at once (nobody gets up for it until there are a few).
        if let id, id != window || stage == .paused, let first = recent.first, count &- first.count >= 1 {
            if id != window { window = id; keys = Int(count &- first.count) }
            lastKey = now; stage = keys >= 4 ? .writing : .glance
            return
        }
        guard window != nil else { return }
        if stage == .glance, keys >= 4 { stage = .writing }
        let idle = now - lastKey
        if id == window, idle <= Self.quiet { return }
        if keys < Self.draftKeys || idle > Self.draft { clear() } else { stage = .paused }
    }

    private mutating func clear() { window = nil; stage = .glance; keys = 0; sentAt = nil; recent = [] }
}
