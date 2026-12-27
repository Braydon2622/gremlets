import AppIntents
import GremletsCore

/// (Apple rejects intent text that names its products, such as "Mac": say "computer".)
/// "Hey Siri, give Gremlets a task." Siri asks what, and the task goes to the Mac: Claude starts on it the next time
/// it stops (right away if it's sitting idle waiting for the phone).
struct GiveClaudeATask: AppIntent {
    static let title: LocalizedStringResource = "Give Claude a Task"
    static let description = IntentDescription("Sends a task to Claude Code on your computer. It starts as soon as Claude finishes what it's doing.")

    @Parameter(title: "Task", requestValueDialog: "What should Claude do next?")
    var task: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard WidgetStore.pairing != nil else {
            return .result(dialog: "Pair Gremlets with your computer first.")
        }
        let ok = await PhoneSender.send(action: "queue", text: task)
        return .result(dialog: ok ? "Sent. Claude starts on it as soon as it's free." : "I couldn't reach your computer.")
    }
}

/// "Hey Siri, hand off to Gremlets": a task a Gremlet does in its own copy of your last project, back for review.
struct HandOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Hand Off to a Gremlet"
    static let description = IntentDescription("A Gremlet does it on your computer in its own copy of the project, then it comes back for you to review and ship.")

    @Parameter(title: "Task", requestValueDialog: "What should your Gremlet do?")
    var task: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard WidgetStore.pairing != nil else { return .result(dialog: "Pair Gremlets with your computer first.") }
        let ok = await PhoneSender.send(action: "handoff", text: task)
        return .result(dialog: ok ? "Handed off. You'll get a note when it's ready to review." : "I couldn't reach your computer.")
    }
}

struct GremletsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: HandOffIntent(),
                    phrases: ["Hand off to \(.applicationName)", "Tell \(.applicationName) to fix something", "Give a \(.applicationName) a job"],
                    shortTitle: "Hand Off", systemImageName: "arrow.up.forward.circle")
        AppShortcut(intent: GiveClaudeATask(),
                    phrases: ["Give \(.applicationName) a task", "Queue a task in \(.applicationName)"],
                    shortTitle: "Give Claude a Task", systemImageName: "text.bubble")
        AppShortcut(intent: AskClaude(),
                    phrases: ["Ask \(.applicationName)", "Ask Claude in \(.applicationName)", "Tell Claude in \(.applicationName)",
                              "Ask \(.applicationName) about \(\.$project)", "Start Claude on \(\.$project) in \(.applicationName)"],
                    shortTitle: "Ask Claude", systemImageName: "questionmark.bubble")
        AppShortcut(intent: AnswerClaude(),
                    phrases: ["Answer Claude in \(.applicationName)", "Reply to Claude in \(.applicationName)",
                              "What does Claude need in \(.applicationName)"],
                    shortTitle: "Answer Claude", systemImageName: "hand.raised")
        AppShortcut(intent: CatchMeUp(),
                    phrases: ["Catch me up in \(.applicationName)", "What did Claude do in \(.applicationName)",
                              "\(.applicationName) catch me up"],
                    shortTitle: "Catch Me Up", systemImageName: "car")
        AppShortcut(intent: LogGoal(),
                    phrases: ["Log \(\.$goal) in \(.applicationName)", "Tick off \(\.$goal) in \(.applicationName)",
                              "Log a goal in \(.applicationName)"],
                    shortTitle: "Log a Goal", systemImageName: "checkmark.circle")
    }
}
