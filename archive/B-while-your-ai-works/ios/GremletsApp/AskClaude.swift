import AppIntents
import GremletsCore

/// (Apple rejects intent text that names its products, such as "Mac": say "computer".)
/// "Hey Siri, ask Gremlets." Siri asks what, and a new Claude Code session starts on the computer with it (in your
/// home folder, or in a pinned project: "Hey Siri, ask Gremlets about Weather App"). If Claude answers within about
/// 20 seconds Siri reads the answer; otherwise the answer comes as a notification you can reply to.
/// Also on the Action Button: Settings → Action Button → Shortcut → Gremlets → Ask Claude.
struct AskClaude: AppIntent {
    static let title: LocalizedStringResource = "Ask Claude"
    static let description = IntentDescription("Starts a new Claude Code session on your computer with what you say, and reads you the answer when it's quick.")

    @Parameter(title: "Request", requestValueDialog: "What should Claude do?")
    var request: String

    @Parameter(title: "Project")
    var project: PinEntity?

    static var parameterSummary: some ParameterSummary { Summary("Ask Claude \(\.$request) in \(\.$project)") }

    /// How long Siri waits for a quick answer before handing it to a notification.
    static let wait: Double = 20

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard WidgetStore.pairing != nil else { return .result(dialog: "Pair Gremlets with your computer first.") }
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .result(dialog: "I didn't catch that.") }
        let origin = "siri-" + String(UInt64.random(in: 0..<UInt64(1) << 40), radix: 36)
        let sent = await PhoneSender.send(action: "start", session: origin, ask: project?.id ?? DeskPin.home, text: text)
        guard sent else { return .result(dialog: "I couldn't reach your computer.") }
        let deadline = Date().addingTimeInterval(Self.wait)
        try? await Task.sleep(for: .seconds(6))
        while Date() < deadline {
            if let c = await WidgetStore.fetchAll().desk?.recent?.first(where: { $0.origin == origin }) {
                return .result(dialog: "\(Spoken.make(c.text))")
            }
            try? await Task.sleep(for: .seconds(3))
        }
        let place = project.map { " in \($0.title)" } ?? ""
        return .result(dialog: "Claude's on it\(place). I'll let you know when it answers.")
    }
}

/// A pinned project or page, for "Ask Gremlets about Weather App".
struct PinEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
    static let defaultQuery = PinQuery()
    var id: String
    var title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ p: DeskPin) { id = p.id; title = p.title }
}

struct PinQuery: EntityStringQuery {
    private var all: [PinEntity] { WidgetStore.pins.map(PinEntity.init) }
    func entities(for identifiers: [String]) async throws -> [PinEntity] { all.filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [PinEntity] { all }
    func entities(matching string: String) async throws -> [PinEntity] {
        let s = string.lowercased()
        return all.filter { $0.title.lowercased().contains(s) || s.contains($0.title.lowercased()) }
    }
}
