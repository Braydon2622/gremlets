import Foundation
import GremletsCore

/// Claude on a schedule (DeskSchedule): set from the phone, run here. When one is due it starts Claude Code on its pin
/// the same way the phone's Start does (PinShelf.start: a Terminal window in the project's folder), so its replies
/// reach the phone's Recent chats and its questions reach Waiting on you.
///
/// The Mac has to be awake: a run missed by more than two hours (asleep, off) is skipped, and it says so on the phone.
final class ClaudeSchedule {
    private let d = UserDefaults.standard
    private(set) var all: [DeskSchedule] = []
    /// Runs started today (for the evening summary): schedule title → started.
    private(set) var today: [(title: String, ok: Bool, at: Double)] = []
    private var lastCheck: Double = 0

    var start: (_ pin: String, _ message: String) -> Bool = { _, _ in false }
    var ran: (_ s: DeskSchedule, _ ok: Bool) -> Void = { _, _ in }
    var onChange: () -> Void = {}

    init() {
        if let data = d.data(forKey: "schedules.v1"), let s = try? JSONDecoder().decode([DeskSchedule].self, from: data) { all = s }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(all) { d.set(data, forKey: "schedules.v1") }
        onChange()
    }

    @discardableResult
    func add(pin: String, title: String, message: String, when: String, now: Double = Date().timeIntervalSince1970) -> DeskSchedule? {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let w = DeskSchedule.parse(when: when) else { return nil }
        let s = DeskSchedule(id: "s-" + String(UInt64(now * 1000), radix: 36), pin: pin, title: title, message: text,
                             hour: w.hour, minute: w.minute, days: w.days, created: now)
        all.insert(s, at: 0)
        if all.count > DeskSchedule.keep { all.removeLast(all.count - DeskSchedule.keep) }
        save()
        return s
    }

    func remove(_ id: String) {
        guard all.contains(where: { $0.id == id }) else { return }
        all.removeAll { $0.id == id }
        save()
    }

    /// A pin went away: so do its schedules.
    func forget(pin: String) {
        guard all.contains(where: { $0.pin == pin }) else { return }
        all.removeAll { $0.pin == pin }
        save()
    }

    func runNow(_ id: String) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        run(i, now: Date().timeIntervalSince1970)
        save()
    }

    /// Every second from DeskLink.tick; really checks every 20 s.
    func tick(_ now: Double) {
        guard now - lastCheck >= 20 else { return }
        lastCheck = now
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        today.removeAll { $0.at < day }
        var changed = false
        for i in all.indices {
            guard let due = all[i].due(), due <= now else { continue }
            if now - due > DeskSchedule.lateBy {
                // Missed (the Mac was asleep): skip to the next one, and don't count it as a run.
                all[i].last = now; all[i].lastOK = false
                changed = true
                continue
            }
            run(i, now: now)
            changed = true
        }
        // One-off schedules that have run go a day later (the phone shows how it went meanwhile).
        let before = all.count
        all.removeAll { $0.once && ($0.last ?? now) < now - 24 * 3600 }
        if changed || all.count != before { save() }
    }

    private func run(_ i: Int, now: Double) {
        let ok = start(all[i].pin, all[i].message)
        all[i].last = now; all[i].lastOK = ok
        today.append((all[i].title, ok, now))
        ran(all[i], ok)
    }

    /// For the evening summary: "2 scheduled runs (Weather App, Notes)".
    var todayLine: String? {
        guard !today.isEmpty else { return nil }
        let names = Array(Set(today.map(\.title))).sorted()
        return "\(today.count) scheduled run\(today.count == 1 ? "" : "s") (\(DeskText.list(names)))"
    }
}
