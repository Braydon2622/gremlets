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
    public init(id: String = UUID().uuidString, chat: String, text: String, at: Double) { self.id = id; self.chat = chat; self.text = text; self.at = at }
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

    /// The same words? The box may turn "- " into a bullet or a straight quote into a curly one, so letters and digits
    /// count and a list's own numbers don't have to be there.
    public static func same(_ typed: String, _ box: String) -> Bool {
        func letters(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { CharacterSet.letters.contains($0) })) }
        func plain(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        let a = letters(typed), b = letters(box)
        return a.isEmpty ? plain(typed) == plain(box) : a == b
    }

    /// It's in the conversation: you said these words there, no earlier than `since`.
    public static func landed(_ text: String, in entries: [DeskTranscript.Entry], since: Double) -> Bool {
        entries.contains { e in e.role == .you && (e.at ?? 0) >= since - 2 && (same(text, e.text) || e.text.hasSuffix("…") && same(String(text.prefix(200)), String(e.text.prefix(200)))) }
    }

    /// What Claude answered after `since`: the last thing it said.
    public static func answer(in entries: [DeskTranscript.Entry], since: Double) -> String? {
        entries.last { $0.role == .claude && ($0.at ?? 0) > since && !$0.text.isEmpty }?.text
    }
}
