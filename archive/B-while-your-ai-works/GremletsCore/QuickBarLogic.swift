import Foundation

/// The parts of the quick bar (double-tap ⌘) that don't need a screen: noticing the double tap, building what
/// Claude is asked, and reading what it answers.

/// Two quick taps of ⌘ on its own (no other key in between, not held). Fed every modifier change and key press.
public struct DoubleTapDetector: Sendable {
    /// The longest a single tap may be held, and the longest gap between the two taps.
    public var hold: Double = 0.35
    public var gap: Double = 0.4

    private var downAt: Double?
    private var lastTap: Double?
    private var dirty = false

    public init() {}

    public enum Input: Sendable { case commandDown, commandUp, otherModifier, key }

    /// Returns true on the second tap.
    public mutating func feed(_ input: Input, at t: Double) -> Bool {
        switch input {
        case .commandDown:
            downAt = t; dirty = false
        case .otherModifier, .key:
            // ⌘C, ⌘⇧4 and the like are shortcuts, not taps.
            dirty = true; lastTap = nil
        case .commandUp:
            defer { downAt = nil }
            guard let d = downAt, !dirty, t - d <= hold else { lastTap = nil; return false }
            if let last = lastTap, t - last <= gap + hold {
                lastTap = nil
                return true
            }
            lastTap = t
        }
        return false
    }
}

/// What's on screen when the quick bar opens: read by the app (Accessibility and text recognition), sent along only
/// when you ask something.
public struct ScreenContext: Equatable, Sendable {
    public var app: String
    public var window: String?
    /// Text you had selected.
    public var selection: String?
    /// The text field you were typing in (a reply you started).
    public var field: String?
    /// Lines read off the front window, top to bottom.
    public var screen: String?
    /// The file or folder the window shows (a document, a Terminal's folder, a VS Code file), from AXDocument.
    public var path: String?
    /// The page a browser window shows.
    public var url: String?
    /// A picture of the window, saved to a file (JPEG).
    public var image: String?

    public init(app: String, window: String? = nil, selection: String? = nil, field: String? = nil, screen: String? = nil) {
        self.app = app; self.window = window; self.selection = selection; self.field = field; self.screen = screen
    }

    public static let screenLimit = 6000, selectionLimit = 4000, fieldLimit = 2000

    public var isEmpty: Bool { (selection ?? "").isEmpty && (field ?? "").isEmpty && (screen ?? "").isEmpty }

    /// "Mail: Re: Project inquiry".
    public var label: String {
        guard let w = window?.trimmingCharacters(in: .whitespaces), !w.isEmpty, w != app else { return app }
        return "\(app): \(DeskText.clip(w, 60))"
    }

    /// The block Claude reads.
    public var prompt: String {
        var out = "The user is in \(app)"
        if let w = window, !w.isEmpty { out += ", window \"\(DeskText.clip(w, 120))\"" }
        out += "."
        if let s = selection, !s.isEmpty { out += "\n\n<selected_text>\n\(DeskText.clip(s, Self.selectionLimit))\n</selected_text>" }
        if let f = field, !f.isEmpty { out += "\n\n<what_they_are_typing>\n\(DeskText.clip(f, Self.fieldLimit))\n</what_they_are_typing>" }
        if let s = screen, !s.isEmpty { out += "\n\n<screen_text>\n\(DeskText.clip(s, Self.screenLimit))\n</screen_text>" }
        return out
    }
}

/// The one-tap actions under the box.
public enum QuickAction: String, CaseIterable, Sendable {
    case reply, summarize, explain, polish

    public var title: String {
        switch self {
        case .reply: "Draft a reply"
        case .summarize: "Summarize"
        case .explain: "Explain"
        case .polish: "Fix my writing"
        }
    }

    public var symbol: String {
        switch self {
        case .reply: "arrowshape.turn.up.left"
        case .summarize: "text.alignleft"
        case .explain: "lightbulb"
        case .polish: "pencil.line"
        }
    }

    /// What Claude is told to do (with the screen context and anything typed in the box as extra direction).
    public func instruction(extra: String) -> String {
        let more = extra.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: String
        switch self {
        case .reply:
            base = "Write the reply the user should send to the latest message on screen (an email, chat or comment). "
                + "Match the tone of the conversation, keep it short, write it as the user in first person, and use real names and details from the screen. "
                + "If they started typing a reply, finish and improve that one instead. Output only the reply text, ready to paste: no subject line, no notes."
        case .summarize:
            base = "Summarize what's on screen (or the selected text) in 3 to 5 short bullet points, then one line on anything the user needs to do. Plain text."
        case .explain:
            base = "Explain the selected text (or what's on screen) simply, in a few short sentences, as if to a smart friend who isn't an expert."
        case .polish:
            base = "Rewrite the selected text (or what the user is typing) so it's clear, friendly and correct. Keep their meaning and voice. Output only the rewritten text."
        }
        return more.isEmpty ? base : base + "\n\nThe user added: \(more)"
    }
}

/// What Claude answered in the quick bar: words to show, or something for the app to do.
public enum QuickResult: Equatable, Sendable {
    case answer(String)
    case remind(text: String, detail: String?, when: String?, place: String?, leaving: Bool)
    case goal(name: String, times: Int)
    case focus(minutes: Int)
    case claude(project: String, prompt: String)
    case sidekick(task: String)

    /// Reads the router's JSON (it may be wrapped in a code fence or prose); anything else is taken as a plain answer.
    public static func parse(_ raw: String) -> QuickResult {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = (o["do"] as? String)?.lowercased() else {
            return .answer(text)
        }
        func s(_ k: String) -> String? {
            guard let v = o[k] as? String else { return nil }
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        func n(_ k: String) -> Int? { (o[k] as? Int) ?? (o[k] as? Double).map { Int($0) } ?? s(k).flatMap { Int($0) } }
        switch kind {
        case "remind":
            guard let t = s("text") else { break }
            return .remind(text: t, detail: s("detail"), when: s("when"), place: s("place"), leaving: (o["leaving"] as? Bool) ?? false)
        case "goal":
            guard let g = s("goal") else { break }
            return .goal(name: g, times: min(max(n("times") ?? 1, 1), 7))
        case "focus":
            return .focus(minutes: min(max(n("minutes") ?? 25, 1), 180))
        case "claude":
            guard let p = s("prompt") else { break }
            return .claude(project: s("project") ?? "home", prompt: p)
        case "sidekick":
            guard let t = s("task") else { break }
            return .sidekick(task: t)
        case "answer":
            if let t = s("text") { return .answer(t) }
        default:
            break
        }
        return .answer(s("text") ?? text)
    }

    /// The system prompt for a free-form request: answer it, or pick one of the app's actions.
    public static func routerPrompt(goals: [String], projects: [String], now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE yyyy-MM-dd HH:mm"
        let goalList = goals.isEmpty ? "(none set)" : goals.map { "\"\($0)\"" }.joined(separator: ", ")
        let projectList = (["home"] + projects).map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        You are the Gremlets quick bar: the user double-tapped Command on their Mac and typed a request. You may get \
        what's on their screen. Reply with exactly ONE JSON object and nothing else, one of:
        {"do":"answer","text":"..."}  Answer, draft or explain. Plain text the user can paste: no Markdown headings, \
        no preamble, short unless they ask for long.
        {"do":"remind","text":"...","detail":"...","when":"...","place":"...","leaving":false}  A reminder on their \
        iPhone. Give when (local time like 2026-12-09T17:30, 17:30 or tomorrow 9:00) OR place (home, work, "a grocery \
        store", an address). detail holds a list or details.
        {"do":"goal","goal":"...","times":1}  They did one of their weekly goals: \(goalList).
        {"do":"focus","minutes":25}  Start a focus session.
        {"do":"claude","project":"...","prompt":"..."}  Coding or long work: start a Claude Code session in one of \
        these folders: \(projectList). Write the prompt as a clear task.
        {"do":"sidekick","task":"..."}  They want something done in apps on this Mac (make a spreadsheet, fill in a \
        form, organize files, set something up). A Gremlet operates the Mac for them while they watch.
        It is \(f.string(from: now)).
        """
    }
}
