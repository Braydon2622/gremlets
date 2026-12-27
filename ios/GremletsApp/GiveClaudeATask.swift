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

struct GremletsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GiveClaudeATask(),
                    phrases: ["Give \(.applicationName) a task", "Queue a task in \(.applicationName)"],
                    shortTitle: "Give Claude a Task", systemImageName: "text.bubble")
        AppShortcut(intent: AskClaude(),
                    phrases: ["Ask \(.applicationName)", "Ask Claude in \(.applicationName)", "Tell Claude in \(.applicationName)",
                              "Ask \(.applicationName) about \(\.$project)", "Start Claude on \(\.$project) in \(.applicationName)"],
                    shortTitle: "Ask Claude", systemImageName: "sparkles")
    }
}
