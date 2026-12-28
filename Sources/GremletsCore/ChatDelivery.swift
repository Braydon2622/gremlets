import Foundation

// MARK: - Your words, on their way to a chat in the Claude app. Gremlets never makes a copy of a chat: what you type
// goes into the chat's own text box (Sources/Gremlets/ClaudeBox.swift does that), so Claude has it from you and both
// apps show the same conversation. Nothing here touches the screen, so all of it can be tested.

/// Something you said that hasn't reached its chat yet.
public struct Outgoing: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// The Claude app's id for the chat.
    public var chat: String
    public var text: String
    public var at: Double
    /// Why it didn't go. It waits for you then, instead of being tried again and again.
    public var held: String?
    /// The job it belongs to.
    public var job: String?
    /// When it was typed and Return was pressed. It stays on the list until the chat itself shows it.
    public var sent: Double?
    /// How often it was tried, and when it may be tried again: only as long as nothing had been typed yet.
    public var tries: Int?, after: Double?
    public init(id: String = UUID().uuidString, chat: String, text: String, at: Double, job: String? = nil) { self.id = id; self.chat = chat; self.text = text; self.at = at; self.job = job }

    /// When the chat got it, for how long the job took: sent again hours later, it starts then. (The chat's record can
    /// be a few seconds older than our note that Return was pressed.)
    public var begun: Double { sent.map { max(at, $0 - 10) } ?? at }
    /// Where it is on its way, in words.
    public func `where`(now: Double) -> String {
        if sent != nil { return "It's in Claude. The chat gets to it next." }
        if let a = after, a > now { return "Claude was still opening the chat. Tries again in \(max(1, Int(a - now))) s." }
        return "Goes in as soon as you stop typing for a moment"
    }
    /// Waiting to be typed, and it may go now.
    public func ready(_ now: Double) -> Bool { held == nil && sent == nil && (after ?? 0) <= now }
    /// Claude's page wasn't there (yet): nothing was typed, so it's safe to try again, a little later each time.
    public mutating func missed(_ why: String, now: Double) {
        let n = (tries ?? 0) + 1; tries = n
        if n > Self.waits.count { held = why; after = nil } else { after = now + Self.waits[n - 1] }
    }
    public static let waits = [15.0, 45, 120, 300]
    /// Return was pressed a while ago and the chat still doesn't have it.
    public func lost(chatBusy: Bool, now: Double) -> Bool { !chatBusy && sent.map { now - $0 > 90 } ?? false }
    public static let notThere = "Claude hasn't taken it. Open the chat: it may be asking you something first, like whether you trust the folder."
}

public enum ChatDelivery {
    public enum Piece: Equatable, Sendable { case words(String), newLine }

    /// The text as key presses: at most `most` UTF-16 units each (what one key event can carry), never through the middle
    /// of a character. A new line is a key of its own, since a plain Return would send what's there so far.
    public static func pieces(_ text: String, most: Int = 18) -> [Piece] {
        var out: [Piece] = [], run = ""
        func flush() { if !run.isEmpty { out.append(.words(run)); run = "" } }
        for c in text {
            if c.isNewline { flush(); out.append(.newLine); continue }
            let s = c == "\t" ? "    " : String(c)
            if run.utf16.count + s.utf16.count > most { flush() }
            run += s
        }
        flush()
        return out
    }

    /// How a message starts that the main chat handed on, so the chat knows it's you by way of Gremlets.
    public static let note = "(Passed on by my Gremlets main chat, an AI, from what I asked it.) "
    /// The message itself. Told directly or handed on by the main chat, it's the same job.
    static func bare(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines), n = note.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix(n) ? String(t.dropFirst(n.count)) : t
    }

    /// The same words? The box may turn "- " into a bullet or a straight quote into a curly one, so letters and digits
    /// count and a list's own numbers don't have to be there.
    public static func same(_ typed: String, _ box: String) -> Bool {
        func letters(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { CharacterSet.letters.contains($0) })) }
        func plain(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        let typed = bare(typed), box = bare(box), a = letters(typed), b = letters(box)
        return a.isEmpty ? plain(typed) == plain(box) : a == b
    }

    /// What's in the box already is this very message, left there from an earlier try (Claude had asked something first,
    /// like whether you trust the folder). Every word, number and sign has to match: anything else is yours and stays.
    public static func leftover(_ text: String, _ box: String) -> Bool {
        func plain(_ s: String) -> String {
            let quotes: [Character: Character] = ["\u{2018}": "'", "\u{2019}": "'", "\u{201C}": "\"", "\u{201D}": "\""]
            return String(s.compactMap { c in c.isWhitespace || c == "\u{200B}" || c == "\u{FEFF}" ? nil : quotes[c] ?? c })
        }
        let a = plain(bare(text))
        return !a.isEmpty && a == plain(bare(box))
    }

    /// What's in the way, with its first words, so you know which chat's box it is about and whether you still want it.
    public static func inTheWay(_ box: String) -> String {
        let one = box.split(whereSeparator: { $0.isWhitespace || $0 == "\u{200B}" || $0 == "\u{FEFF}" }).joined(separator: " ")
        return "That chat's text box already has \u{201C}\(DeskText.clip(one, 70))\u{201D} in it. Send or clear it, then carry on."
    }

    /// It's in the conversation: you said these words there, no earlier than `since`.
    public static func landed(_ text: String, in entries: [DeskTranscript.Entry], since: Double) -> Bool {
        entries.contains { e in e.role == .you && (e.at ?? 0) >= since - 2 && (same(text, e.text) || e.text.hasSuffix("…") && same(String(bare(text).prefix(200)), String(bare(e.text).prefix(200)))) }
    }

    /// What a chat has to say about one thing you asked it.
    public enum Reading: Equatable, Sendable {
        /// Finished, with this.
        case answer(String)
        /// It said something, went on to do something, and then stopped without finishing.
        case partway
        /// Claude itself couldn't go on: a limit, no sign-in, trouble on the server.
        case trouble(kind: String, String)
        /// Nothing yet.
        case nothing
    }
    /// Claude's answer to `words`, or, if they can't be found, to what was said after `since`. Only this message's own
    /// answer counts, not one to something you said later, and only once Claude had really finished.
    public static func reading(_ words: String?, in entries: [DeskTranscript.Entry], since: Double) -> Reading {
        var l = entries[...]
        if let w = words, let i = entries.lastIndex(where: { landed(w, in: [$0], since: since) }) { l = entries[(i + 1)...] } else { l = entries.filter { ($0.at ?? 0) > since }[...] }
        func done(_ e: DeskTranscript.Entry) -> Bool { e.role == .claude && !e.text.isEmpty && (e.end == "end_turn" || e.end == "stop_sequence") }
        // Up to what you said next. When that came in the middle of it, one answer covers both.
        if words != nil, let next = l.firstIndex(where: { $0.role == .you }), let a = l[..<next].last(where: done) { return .answer(a.text) }
        guard let last = l.last(where: { $0.role != .you }) else { return .nothing }
        if let e = last.end, e.hasPrefix("error:") { return .trouble(kind: String(e.dropFirst(6)), last.text) }
        if done(last) { return .answer(last.text) }
        // (Records without a word on how they ended: older ones, and Gremlets' own copy.)
        if last.role == .claude, last.end == nil, !last.text.isEmpty { return .answer(last.text) }
        return .partway
    }
    /// You said something there after `t`: a question was answered in Claude itself, or it was told to go on.
    public static func saidSince(_ t: Double, in entries: [DeskTranscript.Entry]) -> DeskTranscript.Entry? { entries.last { $0.role == .you && ($0.at ?? 0) > t } }
}
