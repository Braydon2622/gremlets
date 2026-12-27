import Foundation

/// What Siri says for Gremlets: Claude's replies made fit to read aloud, the "catch me up" summary for the drive or a
/// walk with AirPods in, and each thing Claude is waiting on, put as a question you can answer out loud.
public enum Spoken {
    /// Claude's text without Markdown, code or tables, cut at a sentence near `limit` characters.
    public static func make(_ text: String, limit: Int = 600, more: String = " The rest is in Gremlets.") -> String {
        var lines: [String] = []
        var inCode = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inCode.toggle(); continue }
            if inCode || line.isEmpty || line.hasPrefix("|") { continue }
            var l = line
            while let c = l.first, "#>-*•".contains(c) { l = String(l.dropFirst()).trimmingCharacters(in: .whitespaces) }
            // "1. Step" reads fine, but "1)" doesn't.
            if let r = l.range(of: #"^\d+\)\s*"#, options: .regularExpression) { l.removeSubrange(r) }
            // [text](link) → text; bare links and emphasis marks go.
            l = l.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            l = l.replacingOccurrences(of: #"https?://\S+"#, with: "a link", options: .regularExpression)
            for mark in ["**", "__", "`"] { l = l.replacingOccurrences(of: mark, with: "") }
            l = l.trimmingCharacters(in: .whitespaces)
            if !l.isEmpty { lines.append(l) }
        }
        var s = lines.map { l in ".!?:;,".contains(l.last ?? ".") ? l : l + "." }.joined(separator: " ")
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        if s.isEmpty { return "Claude answered. It's in Gremlets." }
        guard s.count > limit else { return s }
        let head = String(s.prefix(limit))
        if let end = head.range(of: #"[.!?](?=[^.!?]*$)"#, options: .regularExpression),
           head.distance(from: head.startIndex, to: end.upperBound) > limit / 3 {
            return String(head[..<end.upperBound]) + more
        }
        return head + "…" + more
    }

    /// "Weather App" or "Weather App on your PC".
    static func place(_ project: String, pc: Bool) -> String {
        let p = project.isEmpty ? "a project" : project
        return pc ? "\(p) on your PC" : p
    }

    /// The question Siri asks for one thing Claude is waiting on.
    public static func ask(_ a: DeskAsk, pc: Bool) -> String {
        let where_ = place(a.project, pc: pc)
        let detail = a.detail.map { make($0, limit: 220, more: "") } ?? ""
        // Mid-sentence, without its own full stop.
        let bare = detail.hasSuffix(".") ? String(detail.dropLast()) : detail
        switch a.kind {
        case .permission:
            let what = a.title.prefix(1).lowercased() + a.title.dropFirst()
            return "In \(where_), Claude wants to \(what)\(bare.isEmpty ? "" : ": \(bare)"). Allow it?"
        case .choice:
            let opts = (a.options ?? []).enumerated().map { "\($0.offset + 1), \($0.element)" }.joined(separator: ". ")
            return "In \(where_), Claude asks: \(detail.isEmpty ? a.title : detail) \(opts.isEmpty ? "" : "Options: \(opts).")"
        case .question:
            return "In \(where_), Claude says: \(detail.isEmpty ? a.title : detail) What should I tell it?"
        case .stuck:
            return "In \(where_), Claude seems stuck\(bare.isEmpty ? "" : ": \(bare)"). Stop it, or let it keep going?"
        case .review:
            return "In \(where_), Claude finished with changes\(bare.isEmpty ? "" : ": \(bare)"). Commit them?"
        }
    }

    /// The catch-up: today's briefing (once), what Claude finished since you last asked, what's running, what waits.
    public static func catchUp(brief: DeskBrief?, chats: [DeskChat], working: Int, waiting: Int, since: Double, now: Double) -> String {
        var parts: [String] = []
        if let b = brief, b.at > since, now - b.at < 18 * 3600 {
            var s = b.headline.isEmpty ? "Your day" : b.headline.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            s += "."
            if !b.top.isEmpty {
                let ordinals = ["First", "Then", "And"]
                s += " " + b.top.enumerated().map { "\(ordinals[min($0.offset, 2)]), \($0.element.trimmingCharacters(in: CharacterSet(charactersIn: ".")))." }.joined(separator: " ")
            }
            parts.append(s)
        }
        let fresh = chats.filter { $0.at > since }.sorted { $0.at > $1.at }
        if fresh.isEmpty {
            parts.append(since > 0 ? "Nothing new from Claude since you last asked." : "Nothing new from Claude.")
        } else {
            parts.append(fresh.count == 1 ? "Claude finished one thing." : "Claude finished \(fresh.count) things.")
            for c in fresh.prefix(3) {
                parts.append("In \(c.project.isEmpty ? "your home folder" : c.project): \(make(c.text, limit: 200, more: ""))")
            }
            if fresh.count > 3 { parts.append("And \(fresh.count - 3) more in the app.") }
        }
        if working > 0 { parts.append(working == 1 ? "One session is still working." : "\(working) sessions are still working.") }
        switch waiting {
        case 0: parts.append("Nothing is waiting on you.")
        case 1: parts.append("One thing is waiting on you.")
        default: parts.append("\(waiting) things are waiting on you.")
        }
        return parts.joined(separator: " ")
    }

    /// Which option was said: "2", "two", "the second one", or (part of) its label. Nil when it's none of them.
    public static func choice(_ said: String, options: [String]) -> Int? {
        let s = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !s.isEmpty else { return nil }
        let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth"]
        let numbers = [["1", "one"], ["2", "two"], ["3", "three"], ["4", "four"], ["5", "five"], ["6", "six"]]
        let tokens = Set(s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        // A label said whole wins over a stray number inside it; "the second one" is the second, not the first.
        if let i = options.firstIndex(where: { $0.lowercased() == s }) { return i }
        if tokens.count <= 4 {
            for (i, w) in ordinals.enumerated() where i < options.count && tokens.contains(w) { return i }
            for (i, w) in numbers.enumerated() where i < options.count && !tokens.isDisjoint(with: w) { return i }
        }
        if let i = options.firstIndex(where: { let o = $0.lowercased(); return o.contains(s) || (s.count > 3 && s.contains(o)) }) { return i }
        return nil
    }

    /// "skip", "later", "never mind": leave this one for now.
    public static func isSkip(_ said: String) -> Bool {
        let s = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return ["skip", "skip it", "later", "not now", "never mind", "nevermind", "pass", "next"].contains(s)
    }
}
