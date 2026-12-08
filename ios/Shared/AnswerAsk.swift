#if os(iOS)
import AppIntents
import SwiftUI
import Foundation
import GremletsCore

/// Answer Claude from the Lock Screen: the Allow / Deny / quick-reply buttons on the Live Activity and the Lock Screen
/// widget. Runs in the widget's process without opening the app, and sends the Mac the same sealed note the app does.
struct AnswerAsk: LiveActivityIntent {
    static let title: LocalizedStringResource = "Answer Session"   // (no product names in intent text)
    static let isDiscoverable = false

    @Parameter(title: "Session") var session: String
    @Parameter(title: "Ask") var ask: String
    /// allow, always, deny, reply, stop, keep, commit
    @Parameter(title: "Answer") var action: String
    @Parameter(title: "Text") var text: String?

    init() {}
    init(session: String, ask: String, action: String, text: String? = nil) {
        self.session = session; self.ask = ask; self.action = action; self.text = text
    }

    func perform() async throws -> some IntentResult {
        await PhoneSender.send(action: action, session: session, ask: ask, text: text)
        return .result()
    }
}

/// The quick replies offered where there's no keyboard (a stopped session or a question).
enum QuickReply {
    static let options = ["Yes, go ahead", "Keep going"]
}

/// One-tap answers for what a session is waiting on: Allow / Deny for a tool, the first choices of a question, a quick
/// "go ahead" for a stopped session, Stop / Keep going for a loop. Anything else (a review) gets "Show on Mac".
struct AskButtons: View {
    var item: LiveClaude.Item
    /// Smaller, for the Lock Screen widget.
    var compact = false
    var body: some View {
        if let a = item.ask {
            HStack(spacing: 6) {
                switch a.kind {
                case "permission":
                    answer("Allow", "allow", prominent: true)
                    if a.always == true { answer("Always", "always") }
                    answer("Deny", "deny", destructive: true)
                case "choice":
                    ForEach(Array((a.options ?? []).enumerated()), id: \.offset) { i, o in
                        answer(o, "reply", text: "\(i + 1)", prominent: i == 0)
                    }
                case "question":
                    ForEach(QuickReply.options, id: \.self) { r in answer(r, "reply", text: r, prominent: r == QuickReply.options.first) }
                case "stuck":
                    answer("Stop", "stop", destructive: true)
                    answer("Keep going", "keep")
                default:
                    ShowButton(id: item.id, label: true)
                }
            }
            .font(compact ? .system(size: 11, weight: .semibold) : .caption.weight(.semibold))
        }
    }

    private func answer(_ label: String, _ action: String, text: String? = nil, prominent: Bool = false, destructive: Bool = false) -> some View {
        Button(intent: AnswerAsk(session: item.id, ask: item.ask?.id ?? "", action: action, text: text)) {
            Text(label).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(destructive ? Color(red: 0.85, green: 0.35, blue: 0.32) : (prominent ? Color(red: 0.98, green: 0.62, blue: 0.30) : .white.opacity(0.25)))
    }
}

extension LiveClaude.Item {
    /// The Mac's oldest open ask, as a Live Activity row (for the widgets, which read the desk note).
    static func oldestAsk(in desk: DeskNote?) -> LiveClaude.Item? {
        guard let a = desk?.asks.filter({ $0.kind != .review }).min(by: { $0.at < $1.at }) else { return nil }
        return .init(id: a.session, project: a.project, state: .waiting, since: a.at, ask: LiveClaude.Ask(a))
    }
}
#endif
