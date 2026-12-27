import Foundation

/// What the garden's working towards, and who looks after what: plain facts for Home and the trees' name tags.
extension World {
    /// The next things due to grow, nearest first, from what the garden really has saved up (never more than `limit`).
    public func comingUp(limit: Int = 2) -> [String] {
        func n(_ k: Int, _ one: String, _ many: String? = nil) -> String { "\(k) more \(k == 1 ? one : many ?? one + "s")" }
        var out: [String] = []
        // The corner plant closest to growing (a task is one spark for each of them).
        let growing = grove.plants.filter { $0.level < 5 && ![.sunberry, .leafpile, .puffball].contains($0.kind) }
        if let p = growing.min(by: { $0.sparksToGrow < $1.sparksToGrow }) {
            out.append("\(p.kind.name): \(n(max(1, Int(p.sparksToGrow.rounded(.up))), "task")) to grow")
        }
        if let at = grove.nextUnlock, let k = Grove.order.first(where: { k in !grove.plants.contains { $0.kind == k } }) {
            out.append("\(k.name): \(n(at - grove.tasks, "task")) until it's planted")
        }
        if let h = nextHouseStage { out.append("The house: \(n(h.sessions, "AI session")) until it gets \(h.gets)") }
        // Something small that's always on the go: the next bud in the moss.
        if !mossThirsty, !compact, let s = sprouts.filter({ !$0.ripe && $0.day == nil }).max(by: { $0.growth < $1.growth }) {
            out.append("In the moss: \(s.kind.what) in \(untilOpen(s))")
        }
        return Array(out.prefix(limit))
    }

    private func untilOpen(_ s: MossSprout) -> String {
        let minutes = max(1, Int(((1 - s.growth) / sproutRate / 60).rounded(.up)))
        return "about \(minutes) minute\(minutes == 1 ? "" : "s")"
    }

    /// The day's flower and how far along it is, in one line (so nothing else on Home can say otherwise).
    public var dayFlowerLine: String {
        let name = "Flower of the day: \(dayFlower.name)"
        if dayFlower.open { return name + ", open in the moss now" }
        guard !mossThirsty, !compact, let s = sprouts.first(where: { $0.kind == .dayFlower }) else { return name }
        return name + ", opens in \(untilOpen(s))"
    }

    /// What the hanging house gets next, and the AI sessions still to go if nobody lifts a finger (chores at home count too).
    var nextHouseStage: (gets: String, sessions: Int)? {
        let i = houseStage
        guard i < World.houseStages.count else { return nil }
        return (World.houseStages[i].gets, max(1, Int((World.houseStages[i].at - housePoints).rounded(.up))))
    }

    // MARK: Who looks after which tree

    /// Somebody watered or pruned a project's tree.
    func lookedAfter(_ project: String, by c: Creature) {
        let k = "\(c.species.id)|\(project)"
        var t = treeCare[k] ?? TreeCare(times: 0, days: 0, lastDay: -1)
        t.times += 1
        if t.lastDay != today { t.days += 1; t.lastDay = today }
        treeCare[k] = t
    }

    /// Who looks after this tree most, once somebody has more than once: their species id, and on how many days.
    public func carer(of project: String) -> (species: String, days: Int)? {
        let mine = treeCare.filter { $0.key.hasSuffix("|" + project) && $0.key.prefix { $0 != "|" }.count + 1 + project.count == $0.key.count }
        guard let best = mine.max(by: { ($0.value.days, $0.value.times, $1.key) < ($1.value.days, $1.value.times, $0.key) }), best.value.times >= 2 else { return nil }
        return (String(best.key.prefix { $0 != "|" }), best.value.days)
    }

    /// What was saved: only sensible entries.
    public func loadTreeCare(_ m: [String: TreeCare]) {
        treeCare = m.filter { $0.key.contains("|") && $0.value.times > 0 && $0.value.days > 0 && $0.value.days <= $0.value.times }
    }
}

/// How often one Gremlet has seen to one tree, and on how many different days.
public struct TreeCare: Codable, Equatable, Sendable {
    public var times: Int, days: Int, lastDay: Int
    public init(times: Int, days: Int, lastDay: Int) { self.times = times; self.days = days; self.lastDay = lastDay }
}

extension GrovePlant {
    /// Sparks still to go to the next level (0 when it's fully grown).
    var sparksToGrow: Double { level < 5 ? max(0, GrovePlant.thresholds[level - 1] * kind.cost - sparks) : 0 }
}

extension MossSprout.Kind {
    var what: String {
        switch self {
        case .daisy: return "a daisy opens"
        case .mushroom: return "a mushroom is ready"
        case .berries: return "berries are ripe"
        case .dandelion: return "a dandelion clock is ready"
        case .friendBloom: return "a star flower opens"
        case .dayFlower: return "today's flower opens"
        }
    }
}
