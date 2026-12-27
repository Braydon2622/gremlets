import AppIntents
import Foundation
import GremletsCore

/// (Apple rejects intent text that names its products, such as "Mac": say "computer".)
/// Hands-free Gremlets, for the car (CarPlay's Siri), a walk with AirPods in, or the Action Button.
///
/// "Hey Siri, answer Claude in Gremlets": Siri reads each thing Claude is waiting on (up to five) and you answer out
/// loud: "allow", "deny", "option two", "commit", or a sentence that goes to Claude as your reply. "Skip" leaves one.
/// It needs the iPhone unlocked first (as the alert buttons do), so nobody else can approve things from your pocket.
struct AnswerClaude: AppIntent {
    static let title: LocalizedStringResource = "Answer Claude"
    static let description = IntentDescription("Reads what Claude is waiting on you for and sends what you say back.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Answer") var answer: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard WidgetStore.pairing != nil else { return .result(dialog: "Pair Gremlets with your computer first.") }
        let waiting = await VoiceDesk.waiting()
        guard !waiting.isEmpty else { return .result(dialog: "Nothing is waiting on you.") }
        let done = try await VoiceDesk.answer(waiting, intro: nil, choose: choose, say: say)
        return .result(dialog: "\(done)")
    }

    private func choose(_ options: [String], _ dialog: String) async throws -> Int {
        try await VoiceDesk.pick(options, dialog) { opts, d in try await requestChoice(between: opts, dialog: d) }
    }

    private func say(_ dialog: String) async throws -> String {
        try await $answer.requestValue(IntentDialog(stringLiteral: dialog))
    }
}

/// "Hey Siri, catch me up in Gremlets": today's briefing (the first time), what Claude finished since you last asked,
/// what's still running and how much is waiting on you, then an offer to go through those out loud.
/// Good as a CarPlay automation: Shortcuts → Automation → CarPlay → Connects → Catch Me Up.
struct CatchMeUp: AppIntent {
    static let title: LocalizedStringResource = "Catch Me Up"
    static let description = IntentDescription("Reads what Claude finished, what it's working on and what's waiting on you.")

    @Parameter(title: "Answer") var answer: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard WidgetStore.pairing != nil else { return .result(dialog: "Pair Gremlets with your computer first.") }
        let f = await WidgetStore.fetchAll()
        let now = Date().timeIntervalSince1970
        let since = VoiceDesk.heard
        let chats = ((f.desk?.recent ?? []) + (f.pcDesk?.recent ?? []))
        let working = f.snapshot.map { s in s.sessions.filter { $0.state == .thinking }.count } ?? 0
        let waiting = VoiceDesk.waiting(f)
        let summary = Spoken.catchUp(brief: f.desk?.brief, chats: chats, working: working, waiting: waiting.count, since: since, now: now)
        VoiceDesk.heard = now
        guard !waiting.isEmpty else { return .result(dialog: "\(summary)") }
        let go = try await choose(["Go through them", "Later"], summary + " Want to go through them now?")
        guard go == 0 else { return .result(dialog: "Okay. They're in Gremlets when you're ready.") }
        let done = try await VoiceDesk.answer(waiting, intro: nil, choose: choose, say: say)
        return .result(dialog: "\(done)")
    }

    private func choose(_ options: [String], _ dialog: String) async throws -> Int {
        try await VoiceDesk.pick(options, dialog) { opts, d in try await requestChoice(between: opts, dialog: d) }
    }

    private func say(_ dialog: String) async throws -> String {
        try await $answer.requestValue(IntentDialog(stringLiteral: dialog))
    }
}

/// "Hey Siri, log Gym in Gremlets": ticks off one of this week's goals.
struct LogGoal: AppIntent {
    static let title: LocalizedStringResource = "Log a Goal"
    static let description = IntentDescription("Ticks off one of your goals for the week.")

    @Parameter(title: "Goal", requestValueDialog: "Which goal?")
    var goal: GoalEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard WidgetStore.pairing != nil else { return .result(dialog: "Pair Gremlets with your computer first.") }
        guard await PhoneSender.send(action: "mark", ask: goal.id) else { return .result(dialog: "I couldn't reach your computer.") }
        let now = Date().timeIntervalSince1970
        guard var g = WidgetStore.goals.first(where: { $0.id == goal.id }) else { return .result(dialog: "Logged \(goal.title).") }
        g.mark(at: now)
        let c = g.count(now: now)
        if c >= g.per { return .result(dialog: "Logged \(g.title). That's all \(g.per) for the week. Nice.") }
        return .result(dialog: "Logged \(g.title). \(c) of \(g.per) this week.")
    }
}

struct GoalEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Goal"
    static let defaultQuery = GoalQuery()
    var id: String
    var title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(_ g: DeskGoal) { id = g.id; title = g.title }
}

struct GoalQuery: EntityStringQuery {
    private var all: [GoalEntity] { WidgetStore.goals.map(GoalEntity.init) }
    func entities(for identifiers: [String]) async throws -> [GoalEntity] { all.filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [GoalEntity] { all }
    func entities(matching string: String) async throws -> [GoalEntity] {
        WidgetStore.goals.filter { DeskWeekMath.find(string, in: [$0]) != nil }.map(GoalEntity.init)
    }
}

/// The shared part: what's waiting, and the back-and-forth for each one.
enum VoiceDesk {
    struct Item { var ask: DeskAsk; var pc: Bool }

    /// The last catch-up, so the next one only reads what's new.
    static var heard: Double {
        get { UserDefaults(suiteName: WidgetStore.group)?.double(forKey: "voice.heard") ?? 0 }
        set { UserDefaults(suiteName: WidgetStore.group)?.set(newValue, forKey: "voice.heard") }
    }

    static func waiting() async -> [Item] { waiting(await WidgetStore.fetchAll()) }

    static func waiting(_ f: WidgetStore.Fetched) -> [Item] {
        let mac = (f.desk?.asks ?? []).map { Item(ask: $0, pc: false) }
        let pc = (f.pcDesk?.asks ?? []).map { Item(ask: $0, pc: true) }
        return (mac + pc).filter(\.ask.needsYou).sorted { $0.ask.at < $1.ask.at }
    }

    /// Siri's choice list for `options`; returns which one was picked.
    static func pick(_ options: [String], _ dialog: String,
                     ask: ([IntentChoiceOption], IntentDialog) async throws -> IntentChoiceOption) async throws -> Int {
        let opts = options.map { IntentChoiceOption(title: LocalizedStringResource(stringLiteral: $0)) }
        let picked = try await ask(opts, IntentDialog(stringLiteral: dialog))
        return opts.firstIndex { $0 == picked } ?? options.count - 1
    }

    /// Goes through up to five, sending each answer as it's given. Returns what Siri says at the end.
    static func answer(_ items: [Item], intro: String?,
                       choose: ([String], String) async throws -> Int,
                       say: (String) async throws -> String) async throws -> String {
        var sent = 0, skipped = 0
        for item in items.prefix(5) {
            let a = item.ask
            let q = Spoken.ask(a, pc: item.pc)
            var action: String?
            var text: String?
            switch a.kind {
            case .permission:
                var opts = ["Allow", "Deny", "Skip"]
                if a.canAlways == true { opts.insert("Always allow", at: 1) }
                let i = try await choose(opts, q)
                action = ["Allow": "allow", "Always allow": "always", "Deny": "deny"][opts[i]]
            case .stuck:
                let i = try await choose(["Stop it", "Keep going", "Skip"], q)
                action = [0: "stop", 1: "keep"][i]
            case .review:
                let i = try await choose(["Commit", "Ask for changes", "Skip"], q)
                if i == 0 { action = "commit" }
                if i == 1 {
                    let t = try await say("What should Claude change?")
                    if !Spoken.isSkip(t) { action = "reply"; text = t }
                }
            case .choice:
                let opts = a.options ?? []
                if opts.isEmpty || opts.count > 5 {
                    let t = try await say(q + " What's your answer?")
                    if !Spoken.isSkip(t) { action = "reply"; text = Spoken.choice(t, options: opts).map { "\($0 + 1)" } ?? t }
                } else {
                    let i = try await choose(opts + ["Something else", "Skip"], q)
                    if i < opts.count { action = "reply"; text = "\(i + 1)" }
                    if i == opts.count {
                        let t = try await say("What should I tell Claude?")
                        if !Spoken.isSkip(t) { action = "reply"; text = t }
                    }
                }
            case .question:
                let t = try await say(q)
                if !Spoken.isSkip(t) { action = "reply"; text = t }
            }
            if let action {
                let ok = await PhoneSender.send(action: action, session: a.session, ask: a.id, text: text, to: item.pc ? "pc" : nil)
                if !ok { return sent == 0 ? "I couldn't reach your computer." : "Sent \(sent), then I lost the connection." }
                sent += 1
            } else {
                skipped += 1
            }
        }
        let left = items.count - min(items.count, 5)
        var end = sent == 0 ? "Nothing sent." : (sent == 1 ? "Sent your answer." : "Sent \(sent) answers.")
        if skipped > 0 { end += " Skipped \(skipped)." }
        if left > 0 { end += " \(left) more are in Gremlets." }
        return end
    }
}
