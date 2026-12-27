import Foundation
import GremletsCore

/// Today's briefing and the nudges Claude left for the phone (GremletsCore/DeskAssistant.swift). Claude writes them with
/// the gremlets_brief and gremlets_nudge tools; they ride in the desk note; the phone shows the briefing and turns
/// each nudge into a local reminder (for a time, or for arriving at or leaving a place).
final class AssistantShelf {
    private let d = UserDefaults.standard
    private(set) var brief: DeskBrief?
    private(set) var nudges: [DeskNudge] = []
    /// Weekly goals (set on the phone) and the last weekly review (gremlets_week).
    private(set) var goals: [DeskGoal] = []
    private(set) var week: DeskWeekReview?
    var onChange: () -> Void = {}

    init() {
        if let data = d.data(forKey: "assistant.brief"), let b = try? JSONDecoder().decode(DeskBrief.self, from: data) { brief = b }
        if let data = d.data(forKey: "assistant.nudges"), let n = try? JSONDecoder().decode([DeskNudge].self, from: data) { nudges = n }
        if let data = d.data(forKey: "assistant.goals"), let g = try? JSONDecoder().decode([DeskGoal].self, from: data) { goals = g }
        if let data = d.data(forKey: "assistant.week"), let w = try? JSONDecoder().decode(DeskWeekReview.self, from: data) { week = w }
    }

    private func save() {
        d.set(try? JSONEncoder().encode(brief), forKey: "assistant.brief")
        d.set(try? JSONEncoder().encode(nudges), forKey: "assistant.nudges")
        d.set(try? JSONEncoder().encode(goals), forKey: "assistant.goals")
        d.set(try? JSONEncoder().encode(week), forKey: "assistant.week")
        onChange()
    }

    // MARK: Goals

    /// Adds a goal, or changes one (same id): its title, times a week and how Claude can tell. Ticks are kept.
    func setGoal(id: String, title: String, per: Int, how: String?, now: Double) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if let i = goals.firstIndex(where: { $0.id == id }) {
            let old = goals[i]
            goals[i] = DeskGoal(id: id, title: t, per: per, how: how, marks: old.marks, note: old.note, created: old.created)
        } else {
            guard goals.count < DeskGoal.keep else { return }
            goals.append(DeskGoal(id: id, title: t, per: per, how: how, created: now))
        }
        save()
    }

    func removeGoal(_ id: String) {
        guard goals.contains(where: { $0.id == id }) else { return }
        goals.removeAll { $0.id == id }
        save()
    }

    /// Ticks a goal off (`n` times), with Claude's note if it has one. Returns the goal after.
    @discardableResult
    func mark(_ id: String, times n: Int = 1, note: String? = nil, at: Double) -> DeskGoal? {
        guard let i = goals.firstIndex(where: { $0.id == id }) else { return nil }
        if n > 0 { goals[i].mark(n, at: at) }
        if let note, !note.isEmpty { goals[i].note = DeskText.clip(note, DeskGoal.noteLimit) }
        save()
        return goals[i]
    }

    func unmark(_ id: String, now: Double) {
        guard let i = goals.firstIndex(where: { $0.id == id }) else { return }
        goals[i].unmark(now: now)
        save()
    }

    func setWeek(_ w: DeskWeekReview) { week = w; save() }

    /// The review, while it's from the last week.
    func currentWeek(now: Double) -> DeskWeekReview? { week.flatMap { $0.current(now: now) ? $0 : nil } }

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
