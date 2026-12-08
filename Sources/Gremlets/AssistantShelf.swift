import Foundation
import GremletsCore

/// Today's briefing and the nudges Claude left for the phone (GremletsCore/DeskAssistant.swift). Claude writes them with
/// the gremlets_brief and gremlets_nudge tools; they ride in the desk note; the phone shows the briefing and turns
/// each nudge into a local reminder (for a time, or for arriving at or leaving a place).
final class AssistantShelf {
    private let d = UserDefaults.standard
    private(set) var brief: DeskBrief?
    private(set) var nudges: [DeskNudge] = []
    var onChange: () -> Void = {}

    init() {
        if let data = d.data(forKey: "assistant.brief"), let b = try? JSONDecoder().decode(DeskBrief.self, from: data) { brief = b }
        if let data = d.data(forKey: "assistant.nudges"), let n = try? JSONDecoder().decode([DeskNudge].self, from: data) { nudges = n }
    }

    private func save() {
        d.set(try? JSONEncoder().encode(brief), forKey: "assistant.brief")
        d.set(try? JSONEncoder().encode(nudges), forKey: "assistant.nudges")
        onChange()
    }

    func setBrief(_ b: DeskBrief) { brief = b; save() }

    /// The briefing, while it's from the last day.
    func currentBrief(now: Double) -> DeskBrief? { brief.flatMap { now - $0.at < 24 * 3600 ? $0 : nil } }

    func add(_ n: DeskNudge) {
        nudges.removeAll { $0.id == n.id || ($0.text == n.text && $0.trigger == n.trigger && $0.place == n.place && $0.at == n.at) }
        nudges.insert(n, at: 0)
        if nudges.count > DeskNudge.keep { nudges.removeLast(nudges.count - DeskNudge.keep) }
        save()
    }

    func remove(_ id: String) {
        guard nudges.contains(where: { $0.id == id }) else { return }
        nudges.removeAll { $0.id == id }
        save()
    }

    /// Time nudges a day past go (from DeskLink.tick).
    func prune(now: Double) {
        guard nudges.contains(where: { $0.stale(now: now) }) else { return }
        nudges.removeAll { $0.stale(now: now) }
        save()
    }
}
