import Foundation

/// Every project you work on with Claude grows a bonsai.
///
/// The tree is rooted on that project's terminal window while a Claude session is running there, and rests on a
/// bracket shelf up the side of the screen (the nursery) in between. It is grown entirely from the work:
///
/// | Claude | The tree |
/// |---|---|
/// | a new session | a new branch (up to seven; after that the tree thickens instead) |
/// | a file edit | a leaf: the foliage pad on that session's branch fills out |
/// | a finished task | a flower on that pad |
/// | tests pass | a golden fruit |
/// | time | the trunk thickens, moss gathers on the pot, lichen on old bark |
///
/// The species and the style (upright, informal, windswept, cascade) come from the project's name, so the same
/// project always grows the same kind of tree, and it changes with the seasons: maples turn red in autumn, cherries
/// blossom in spring, the deciduous ones stand bare under snow in winter.
public enum BonsaiSpecies: String, CaseIterable, Codable, Sendable {
    case pine, maple, cherry, juniper, wisteria, olive

    public var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// Loses its leaves in winter.
    public var deciduous: Bool { [.maple, .cherry, .wisteria].contains(self) }
}

public enum BonsaiForm: String, CaseIterable, Codable, Sendable {
    case upright, informal, windswept, cascade

    public var name: String {
        switch self {
        case .upright: return "formal upright"
        case .informal: return "informal upright"
        case .windswept: return "windswept"
        case .cascade: return "cascade"
        }
    }
}

public struct BonsaiBranch: Codable, Equatable, Sendable {
    /// Which side of the trunk it grows out of (+1 right, -1 left).
    public var side: Double
    public var edits = 0
    public var blooms = 0
    public var fruit = 0
    public init(side: Double) { self.side = side }
}

public struct Bonsai: Codable, Equatable, Sendable {
    public var project: String
    public var seed: UInt64
    public var species: BonsaiSpecies
    public var form: BonsaiForm
    /// Pot style (0...3).
    public var pot: Int
    public var branches: [BonsaiBranch] = []
    public var sessions = 0
    public var minutes = 0.0
    /// Seconds since 1970.
    public var firstSeen: Double
    public var lastSeen: Double
    /// The Claude session growing it right now, and which branch that session is on.
    public var currentSession: String?
    public var currentBranch: Int?

    public static let maxBranches = 12

    enum CodingKeys: String, CodingKey { case project, seed, species, form, pot, branches, sessions, minutes, firstSeen, lastSeen, currentSession, currentBranch, milestones, repoCommits, repoSince }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        project = try c.decode(String.self, forKey: .project)
        seed = try c.decode(UInt64.self, forKey: .seed)
        // A kind this version doesn't know: the one the project's name grows, so the tree itself is never lost.
        species = try c.salvage(BonsaiSpecies.self, .species, or: Bonsai.species(seed))
        form = try c.salvage(BonsaiForm.self, .form, or: Bonsai.form(seed))
        pot = try c.decode(Int.self, forKey: .pot)
        branches = try c.decodeIfPresent(SavedList<BonsaiBranch>.self, forKey: .branches)?.items ?? []
        sessions = try c.decodeIfPresent(Int.self, forKey: .sessions) ?? 0
        minutes = try c.decodeIfPresent(Double.self, forKey: .minutes) ?? 0
        firstSeen = try c.decodeIfPresent(Double.self, forKey: .firstSeen) ?? 0
        lastSeen = try c.decodeIfPresent(Double.self, forKey: .lastSeen) ?? 0
        currentSession = try c.decodeIfPresent(String.self, forKey: .currentSession)
        currentBranch = try c.decodeIfPresent(Int.self, forKey: .currentBranch)
        milestones = try c.decodeIfPresent([String].self, forKey: .milestones) ?? []
        repoCommits = try c.decodeIfPresent(Int.self, forKey: .repoCommits) ?? 0
        repoSince = try c.decodeIfPresent(Double.self, forKey: .repoSince)
    }

    public init(project: String, now: Double) {
        self.project = project
        seed = Bonsai.hash(project)
        species = Bonsai.species(seed)
        form = Bonsai.form(seed)
        pot = Int((seed >> 16) % 4)
        firstSeen = now
        lastSeen = now
    }

    static func species(_ seed: UInt64) -> BonsaiSpecies { BonsaiSpecies.allCases[Int(seed % UInt64(BonsaiSpecies.allCases.count))] }
    static func form(_ seed: UInt64) -> BonsaiForm { BonsaiForm.allCases[Int((seed >> 8) % UInt64(BonsaiForm.allCases.count))] }

    /// FNV-1a, so the same project name always grows the same tree.
    static func hash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }

    /// Milestones reached so far (ribbons on the pot): "edits-100", "sessions-10", ...
    public var milestones: [String] = []
    /// The project's git history, if it has one: commits so far and when it began (seconds since 1970). An old repo
    /// grows an old-looking tree from the first session: thicker trunk, lichen, moss on the pot.
    public var repoCommits = 0
    public var repoSince: Double?
    public var edits: Int { branches.reduce(0) { $0 + $1.edits } }
    public var blooms: Int { branches.reduce(0) { $0 + $1.blooms } }
    public var fruit: Int { branches.reduce(0) { $0 + $1.fruit } }
    /// 0 (a seedling) ... 1 (a venerable tree, around 400 edits and a dozen sessions).
    public var stature: Double {
        min(1, 0.65 * log2(1 + Double(edits)) / 8.6 + 0.2 * Double(min(sessions, 12)) / 12 + 0.15 * min(1, log2(1 + Double(repoCommits)) / 10))
    }
    /// Age counts from the repo's first commit when that's known.
    public var plantedAt: Double { min(firstSeen, repoSince ?? firstSeen) }
    public func ageDays(now: Double) -> Double { max(0, now - plantedAt) / 86400 }

    /// A Claude session starts (or sends another prompt). A new session sprouts a branch; the same one carries on.
    /// Returns true when a branch sprouted.
    public mutating func startSession(_ key: String, now: Double) -> Bool {
        lastSeen = now
        if currentSession == key, let b = currentBranch, b < branches.count { return false }
        currentSession = key
        sessions += 1
        if branches.count < Bonsai.maxBranches {
            let side: Double
            switch form {
            case .windswept: side = (seed >> 24) % 2 == 0 ? 1 : -1
            default: side = branches.count % 2 == 0 ? 1 : -1
            }
            branches.append(BonsaiBranch(side: side))
            currentBranch = branches.count - 1
            return true
        }
        // Full: the thinnest branch takes the new growth, and the tree gets denser.
        currentBranch = branches.indices.min { branches[$0].edits < branches[$1].edits }
        return false
    }

    public mutating func endSession() { currentSession = nil }

    /// Where new growth goes (the current branch, or the thinnest one).
    var growthBranch: Int? {
        if let b = currentBranch, b < branches.count { return b }
        return branches.indices.min { branches[$0].edits < branches[$1].edits }
    }
}

/// Everyone's trees, kept between launches.
public struct BonsaiBook: Codable, Sendable {
    public var trees: [Bonsai] = []
    public init() {}
    enum CodingKeys: String, CodingKey { case trees }
    public init(from d: Decoder) throws {
        trees = try d.container(keyedBy: CodingKeys.self).decode(SavedList<Bonsai>.self, forKey: .trees).items
    }
    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ d: Data) -> BonsaiBook? { try? JSONDecoder().decode(BonsaiBook.self, from: d) }
    public subscript(project: String) -> Bonsai? { trees.first { $0.project == project } }
    public func index(of project: String) -> Int? { trees.firstIndex { $0.project == project } }
}

// MARK: - Shape

/// The tree's shape, in points, with the origin at the middle of the pot's top (soil level), y up. Deterministic
/// from the record, so the same work always grows the same tree, and it only ever adds to what was there.
public struct BonsaiLayout: Sendable {
    public struct Pad: Sendable {
        public var center: Vec2
        public var rx: Double
        public var ry: Double
        /// -1 for the crown, otherwise the branch it belongs to.
        public var branch: Int
        public var blooms: [Vec2]
        public var fruit: [Vec2]
    }
    public var trunk: [Vec2]
    /// Limbs and twigs: polylines from the trunk (or a limb) out to a pad, with the thickness at their root.
    public var limbs: [(points: [Vec2], thickness: Double)]
    /// Surface roots spreading over the soil.
    public var roots: [[Vec2]]
    public var pads: [Pad]
    public var potWidth: Double
    public var potHeight: Double
    /// Trunk thickness at the base, in points.
    public var thickness: Double
    /// Everything, pot included (y from -potHeight).
    public var bounds: Rect
}

public enum BonsaiGeometry {
    /// How a species carries itself: its tiers of foliage and the way its trunk grows.
    struct Habit {
        /// Tiers: height up the trunk, side (+1 = the first branch's), reach, size, and the stature it appears at.
        var tiers: [(t: Double, side: Double, reach: Double, size: Double, from: Double)]
        /// Height of a pad against its width (flat shelves to round puffs), and the crown's size.
        var round: Double, crown: Double
        /// How steeply limbs climb, how far the trunk curves and leans.
        var rise: Double, curve: Double, lean: Double
    }

    static func habit(_ sp: BonsaiSpecies) -> Habit {
        switch sp {
        case .pine:      // flat shelves stacked into a cone
            return Habit(tiers: [(0.36, 1, 0.98, 1.0, 0.1), (0.52, -1, 0.86, 0.88, 0.1), (0.68, 1, 0.6, 0.72, 0.3), (0.8, -1, 0.42, 0.56, 0.5), (0.3, -1, 0.62, 0.6, 0.68)],
                         round: 0.42, crown: 0.78, rise: 0.3, curve: 0.7, lean: 0.05)
        case .maple:     // a full round head
            return Habit(tiers: [(0.5, 1, 0.66, 1.0, 0.1), (0.54, -1, 0.68, 0.98, 0.1), (0.76, 1, 0.42, 0.9, 0.3), (0.78, -1, 0.44, 0.86, 0.45)],
                         round: 0.62, crown: 1.12, rise: 1.0, curve: 0.45, lean: 0.03)
        case .cherry:    // a wide, low umbrella of blossom
            return Habit(tiers: [(0.52, 1, 1.0, 0.95, 0.1), (0.56, -1, 1.0, 0.95, 0.1), (0.72, 1, 0.52, 1.0, 0.3), (0.74, -1, 0.5, 0.98, 0.45)],
                         round: 0.5, crown: 1.05, rise: 1.3, curve: 0.8, lean: 0.06)
        case .juniper:   // swept over by the wind
            return Habit(tiers: [(0.42, 1, 0.92, 0.82, 0.1), (0.66, 1, 0.82, 0.86, 0.1), (0.56, -1, 0.42, 0.58, 0.3), (0.84, 1, 0.52, 0.66, 0.5)],
                         round: 0.46, crown: 0.86, rise: 0.35, curve: 0.5, lean: 0.42)
        case .wisteria:  // a dome that trails its flowers
            return Habit(tiers: [(0.6, 1, 0.86, 0.9, 0.1), (0.62, -1, 0.86, 0.9, 0.1), (0.8, 1, 0.42, 0.85, 0.3), (0.82, -1, 0.42, 0.85, 0.45)],
                         round: 0.44, crown: 1.0, rise: 1.0, curve: 1.1, lean: 0.05)
        case .olive:     // two old trunks, airy puffs
            return Habit(tiers: [(0.16, 1, 0.72, 0.92, 0.1), (0.6, -1, 0.72, 0.84, 0.1), (0.74, 1, 0.36, 0.66, 0.35), (0.4, -1, 0.72, 0.56, 0.62)],
                         round: 0.62, crown: 0.92, rise: 1.0, curve: 0.8, lean: 0.1)
        }
    }

    /// Each species has its own silhouette (see `habit`), on a trunk that tapers and curves up from flaring roots. A
    /// seedling is a stem with one pad; a mature tree has a full head. It grows bigger with the work, never busier.
    public static func layout(_ b: Bonsai) -> BonsaiLayout {
        var rng = SplitMix64(seed: b.seed &+ 1)
        let s = b.stature, hab = habit(b.species)
        let H = 42 + 88 * s
        let first: Double = b.branches.first?.side ?? 1
        let phase = rng.range(-0.35, 0.35)
        // The style bends the species' own habit a little.
        let curve = hab.curve * (b.form == .upright ? 0.35 : b.form == .informal ? 1.15 : 0.7)
        let lean = hab.lean + (b.form == .windswept || b.form == .cascade ? 0.12 : 0)

        var trunk: [Vec2] = [.zero]
        let n = 14
        for k in 1...n {
            let t = Double(k) / Double(n)
            let bend = sin(t * .pi * 1.7 + phase) * (5 + 9 * s) * curve * min(1, t * 4)
            trunk.append(Vec2(first * (lean * H * t * (1.25 - 0.25 * t) - bend), t * H * 0.9))
        }
        func along(_ t: Double) -> Vec2 {
            let f = t * Double(n)
            let i = min(n - 1, Int(f)), u = f - Double(i)
            return trunk[i] + (trunk[i + 1] - trunk[i]) * u
        }
        let baseThickness = 7 + 14 * s

        // Roots flaring at the foot (nebari), from the start.
        var roots: [[Vec2]] = []
        let rootCount = s < 0.08 ? 0 : 2 + Int(s * 2.5)
        for r in 0..<rootCount {
            let dir: Double = r % 2 == 0 ? 1 : -1
            let len = (9 + 13 * s) * rng.range(0.75, 1.2)
            roots.append([Vec2(dir * baseThickness * 0.3, 4), Vec2(dir * len * 0.65, 1.4), Vec2(dir * len, -1)])
        }

        let tiers = hab.tiers.filter { s >= $0.from }
        let W0 = 24 + 56 * s
        // Flowers and fruit from every branch, spread over the pads.
        let totalBlooms = min(4 * (tiers.count + 1), b.branches.reduce(0) { $0 + $1.blooms })
        let totalFruit = min(2 * (tiers.count + 1), b.branches.reduce(0) { $0 + $1.fruit })
        var limbs: [(points: [Vec2], thickness: Double)] = []
        var pads: [BonsaiLayout.Pad] = []
        func spots(_ c: Vec2, _ rx: Double, _ count: Int, _ r: inout SplitMix64, fruit: Bool) -> [Vec2] {
            (0..<count).map { _ in fruit ? c + Vec2(r.range(-0.6, 0.6) * rx, -rx * hab.round * 0.8 - r.range(0, 3)) : c + Vec2(r.range(-0.7, 0.7) * rx, r.range(-0.3, 0.6) * rx * hab.round) }
        }
        let pieces = tiers.count + 1
        for (i, tier) in tiers.enumerated() {
            var brng = SplitMix64(seed: b.seed ^ (UInt64(i + 1) &* 0x9E3779B97F4A7C15))
            let root = along(tier.t), side = tier.side * first
            let L = W0 * tier.reach
            // The olive's second trunk climbs from low down; every other limb arches out to its pad.
            let second = b.species == .olive && i == 0
            let up = second ? H * 0.42 : (6 + 14 * s) * hab.rise
            let elbow = root + Vec2(side * L * 0.5, up * (second ? 0.42 : 0.6))
            let end = root + Vec2(side * L, up)
            limbs.append((points: [root, elbow, end], thickness: baseThickness * (second ? 0.62 : 0.46 - 0.24 * tier.t)))
            let rx = (15 + 27 * s) * tier.size
            let c = end + Vec2(side * rx * 0.08, rx * hab.round * 0.4)
            pads.append(.init(center: c, rx: rx, ry: rx * hab.round, branch: min(i, max(0, b.branches.count - 1)),
                              blooms: spots(c, rx, (totalBlooms + pieces - 1 - i) / pieces, &brng, fruit: false),
                              fruit: spots(c, rx, (totalFruit + pieces - 1 - i) / pieces, &brng, fruit: true)))
        }
        // The crown on top of the trunk.
        var arng = SplitMix64(seed: b.seed &+ 99)
        let arx = (15 + 25 * s) * hab.crown
        let top = trunk[n] + Vec2(0, arx * hab.round * 0.35)
        pads.append(.init(center: top, rx: arx, ry: arx * max(0.5, hab.round), branch: -1,
                          blooms: spots(top, arx, totalBlooms / pieces, &arng, fruit: false),
                          fruit: spots(top, arx, totalFruit / pieces, &arng, fruit: true)))

        // The moss mound's width (it used to be a pot), and the bounds of it all.
        let potW = 34 + 40 * s, potH = 4.0
        var minX = -potW / 2, maxX = potW / 2, minY = -potH, maxY = 0.0
        for p in trunk { minX = min(minX, p.x - 8); maxX = max(maxX, p.x + 8); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        for r in roots { for p in r { minX = min(minX, p.x - 2); maxX = max(maxX, p.x + 2) } }
        for p in pads {
            minX = min(minX, p.center.x - p.rx - 3); maxX = max(maxX, p.center.x + p.rx + 3)
            minY = min(minY, p.center.y - p.ry - 12); maxY = max(maxY, p.center.y + p.ry + 5)
        }
        return BonsaiLayout(trunk: trunk, limbs: limbs, roots: roots, pads: pads, potWidth: potW, potHeight: potH,
                            thickness: baseThickness,
                            bounds: Rect(x: minX - 4, y: minY - 2, w: maxX - minX + 8, h: maxY - minY + 6))
    }
}

// MARK: - In the world

/// Where a tree is right now.
public struct BonsaiPlacement: Sendable {
    public var project: String
    /// Middle of the pot's top (soil level), global points.
    public var base: Vec2
    public var scale: Double
    /// The terminal window it's rooted on (nil in the nursery).
    public var windowID: Int?
    /// Nursery slot, or -1 while live.
    public var slot: Int
    public var layout: BonsaiLayout
    /// Index into the world's placement list (owner ids are derived from it).
    public var index: Int
}

public enum BonsaiPart: Sendable { case leaf, bloom, fruit }

public enum BonsaiEvent: Equatable, Sendable {
    case planted(String)
    case sprouted(String, branch: Int)
    case grew(String, part: String, branch: Int)
    case moved(String, live: Bool)
    /// A round number reached: edits 50/100/250/500, sessions 5/10/25, tasks 25/100.
    case milestone(String, String)
    /// Claude compacted its context: the tree lets a few leaves go (a picture only; nothing is lost from the record).
    case shed(String)
}

/// A live Claude session: which window the tree is rooted on.
struct LiveBonsai { var windowID: Int?; var floorX: Double? }

extension World {
    static let bonsaiOwnerBase = -495_000
    static let nurseryOwnerBase = -497_000
    static let ledgeOwnerBase = -490_000
    static func isNurseryOwner(_ o: Int?) -> Bool { guard let o else { return false }; return o <= nurseryOwnerBase && o > nurseryOwnerBase - 100 }
    static func isLedgeOwner(_ o: Int?) -> Bool { guard let o else { return false }; return o <= ledgeOwnerBase && o > bonsaiOwnerBase }

    public static let nurserySlots = 4
    public static let nurseryWidth = 140.0

    // MARK: Growth (called by the Claude buddy)

    public func loadBonsai(_ book: BonsaiBook) {
        bonsaiBook = book
        for i in bonsaiBook.trees.indices { bonsaiBook.trees[i].currentSession = nil }
        rebuildAttached()
    }

    /// A Claude session started (or sent another prompt) in `project`, on `windowID`.
    public func bonsaiStart(project: String, session: String, windowID: Int?, floorX: Double? = nil, repoCommits: Int? = nil, repoSince: Double? = nil) {
        let now = Date().timeIntervalSince1970
        if bonsaiBook.index(of: project) == nil {
            bonsaiBook.trees.append(Bonsai(project: project, now: now))
            bonsaiEvents.append(.planted(project))
        }
        guard let i = bonsaiBook.index(of: project) else { return }
        if let c = repoCommits, c > bonsaiBook.trees[i].repoCommits { bonsaiBook.trees[i].repoCommits = c }
        if let since = repoSince, since > 0, since < now { bonsaiBook.trees[i].repoSince = since }
        if bonsaiBook.trees[i].startSession(session, now: now), let b = bonsaiBook.trees[i].currentBranch {
            bonsaiEvents.append(.sprouted(project, branch: b))
        }
        checkMilestones(i)
        let wasLive = liveBonsai[project] != nil
        liveBonsai[project] = LiveBonsai(windowID: windowID, floorX: floorX)
        if !wasLive { bonsaiEvents.append(.moved(project, live: true)) }
        rebuildAttached()
    }

    /// Puts a tree in the book as given (the demo plants an established one; the real book is restored after).
    public func seedBonsai(_ t: Bonsai) {
        bonsaiBook.trees.removeAll { $0.project == t.project }
        bonsaiBook.trees.append(t)
        rebuildAttached()
    }

    public func bonsaiEnd(project: String) {
        guard let i = bonsaiBook.index(of: project) else { return }
        bonsaiBook.trees[i].endSession()
        bonsaiBook.trees[i].lastSeen = Date().timeIntervalSince1970
        if liveBonsai.removeValue(forKey: project) != nil { bonsaiEvents.append(.moved(project, live: false)) }
        rebuildAttached()
    }

    /// Claude did something in `project`: the tree grows.
    public func bonsaiGrow(project: String, _ part: BonsaiPart, count: Int = 1) {
        guard count > 0, let i = bonsaiBook.index(of: project), let b = bonsaiBook.trees[i].growthBranch else { return }
        switch part {
        case .leaf: bonsaiBook.trees[i].branches[b].edits += count
        case .bloom: bonsaiBook.trees[i].branches[b].blooms += count
        case .fruit: bonsaiBook.trees[i].branches[b].fruit += count
        }
        bonsaiBook.trees[i].lastSeen = Date().timeIntervalSince1970
        bonsaiEvents.append(.grew(project, part: "\(part)", branch: b))
        checkMilestones(i)
        rebuildAttached()
    }

    /// Round numbers worth a ribbon and a little dance.
    func checkMilestones(_ i: Int) {
        let t = bonsaiBook.trees[i]
        var reached: [(String, String)] = []
        for n in [50, 100, 250, 500, 1000] where t.edits >= n { reached.append(("edits-\(n)", "\(n) edits")) }
        for n in [5, 10, 25, 50] where t.sessions >= n { reached.append(("sessions-\(n)", "\(n) sessions")) }
        for n in [25, 100, 250] where t.blooms >= n { reached.append(("tasks-\(n)", "\(n) tasks finished")) }
        for (key, text) in reached where !t.milestones.contains(key) {
            bonsaiBook.trees[i].milestones.append(key)
            bonsaiEvents.append(.milestone(t.project, text))
            // Everyone nearby celebrates.
            if let p = bonsaiPlacements.first(where: { $0.project == t.project }) {
                for c in creatures where c.job == nil && c.isGrounded && abs(c.pos.x - p.base.x) < 500 && abs(c.pos.y - p.base.y) < 300 {
                    startDance(c, duration: rng.range(3, 5), invite: false)
                }
            }
        }
    }

    public func drainBonsaiEvents() -> [BonsaiEvent] {
        defer { bonsaiEvents.removeAll() }
        return bonsaiEvents
    }

    /// Time at work: the trees of sessions that are being worked on right now age a little.
    func updateBonsai(_ dt: Double) {
        guard !liveBonsai.isEmpty else { return }
        for c in creatures {
            guard let j = c.job, j.kind == .claude, j.phase == .working, let p = j.label, let i = bonsaiBook.index(of: p) else { continue }
            bonsaiBook.trees[i].minutes += dt / 60
        }
    }

    // MARK: Placement

    /// Which side of the main screen the nursery is on (+1 right, -1 left).
    public var nurserySide: Double {
        get { _nurserySide }
        set { _nurserySide = newValue; rebuildAttached() }
    }

    /// Nursery bracket `k` (0 = lowest) on the main screen.
    public func nurseryBracket(_ k: Int) -> Surface? {
        guard let f = groveFloor else { return nil }
        let y = f.minY + 170 + Double(k) * 160
        guard y < f.maxY - 170 else { return nil }
        let lo = nurserySide < 0 ? f.minX + 6 : f.maxX - World.nurseryWidth - 6
        return Surface(ownerID: World.nurseryOwnerBase - k, kind: .shelf, y: y, minX: lo, maxX: lo + World.nurseryWidth)
    }

    /// Trees resting in the nursery, most recently worked on first (the rest wait in the greenhouse, off screen).
    public var restingTrees: [Bonsai] {
        bonsaiBook.trees.filter { liveBonsai[$0.project] == nil }.sorted { $0.lastSeen > $1.lastSeen }
    }

    /// Recomputes where every tree and every terminal ledge is, and the platforms they offer.
    func rebuildAttached() {
        guard let f = groveFloor else { return }
        var placements: [BonsaiPlacement] = []
        var surfacesOut: [Surface] = []
        var attached: [Int: Int] = [:]

        // Live trees: on the terminal window's top edge, at the visible end with the most room.
        for tree in bonsaiBook.trees {
            guard let live = liveBonsai[tree.project] else { continue }
            let layout = BonsaiGeometry.layout(tree)
            var placed: BonsaiPlacement?
            if let wid = live.windowID, let w = windows[wid],
               let scr = screens.first(where: { w.midX >= $0.minX && w.midX < $0.maxX }) ?? screens.first {
                let tops = builtSurfaces.filter { $0.ownerID == wid && $0.kind == .windowTop }
                let headroom = scr.maxY - w.maxY - 8
                let scale = min(1, max(0.5, headroom / max(1, layout.bounds.maxY)))
                if headroom > 50, let seg = tops.max(by: { $0.width < $1.width }), seg.width > layout.potWidth * scale + 40 {
                    // The corner nearest the screen edge keeps the tree out of the way of the window's title.
                    let leftRoom = w.minX - scr.minX, rightRoom = scr.maxX - w.maxX
                    let x = leftRoom < rightRoom ? seg.minX + layout.potWidth * scale / 2 + 18 : seg.maxX - layout.potWidth * scale / 2 - 18
                    // ...but the whole head stays on the screen, and the foot on the window.
                    let onScreen = min(max(x, scr.minX + 4 - layout.bounds.minX * scale), scr.maxX - 4 - layout.bounds.maxX * scale)
                    let bx = min(max(onScreen, seg.minX + layout.potWidth * scale / 2), seg.maxX - layout.potWidth * scale / 2)
                    placed = BonsaiPlacement(project: tree.project, base: Vec2(bx, w.maxY), scale: scale, windowID: wid, slot: -1, layout: layout, index: placements.count)
                }
            } else if let fx = live.floorX {
                placed = BonsaiPlacement(project: tree.project, base: Vec2(fx, f.minY), scale: 0.85, windowID: nil, slot: -1, layout: layout, index: placements.count)
            }
            if let p = placed { placements.append(p) }
        }
        // The nursery (resting trees on brackets up the side of the screen) is switched off: Braydon found the faded
        // labelled trees on the right edge confusing. A tree only shows on its terminal while Claude works there.
        var liveProjects = Set(placements.map(\.project))
        let waiting = bonsaiBook.trees.filter { liveBonsai[$0.project] != nil && !liveProjects.contains($0.project) }
        for (k, tree) in (waiting + restingTrees.filter { !liveProjects.contains($0.project) }).prefix(showNursery ? World.nurserySlots : 0).enumerated() {
            guard let br = nurseryBracket(k) else { break }
            liveProjects.insert(tree.project)
            let layout = BonsaiGeometry.layout(tree)
            let scale = min(0.8, 150 / max(1, layout.bounds.maxY))
            placements.append(BonsaiPlacement(project: tree.project, base: Vec2(br.minX + br.width / 2, br.y), scale: scale, windowID: nil, slot: k, layout: layout, index: placements.count))
            surfacesOut.append(br)
        }
        // (The foliage is not a platform: Gremlets stay off the trees and tend them from the ground.)
        bonsaiPlacements = placements
        // The hut hanging beside each live terminal, from a branch at the corner away from the tree.
        var podsOut: [PodPlacement] = []
        for (k, p) in placements.enumerated() where p.slot < 0 {
            guard let (pod, branch) = podLayout(for: p, k: k) else { continue }
            podsOut.append(pod)
            surfacesOut.append(branch); attached[branch.ownerID] = pod.windowID
        }
        podPlacements = podsOut

        // Terminal ledges: mossy shelves that grow out of a Claude window's side as the edits pile up.
        var ledges: [TerminalLedge] = []
        for c in creatures {
            guard let j = c.job, j.kind == .claude, j.phase != .leaving, let wid = j.windowID, let w = windows[wid],
                  let scr = screens.first(where: { w.midX >= $0.minX && w.midX < $0.maxX }) ?? screens.first else { continue }
            let count = min(4, j.blocks / 4)
            guard count > 0 else { continue }
            let side: Double = j.shelfSide.map { -$0 } ?? (scr.maxX - w.maxX > w.minX - scr.minX ? 1 : -1)
            let width = 72.0
            let fits = side > 0 ? w.maxX + width <= scr.maxX : w.minX - width >= scr.minX
            guard fits else { continue }
            for k in 0..<count {
                let y = w.maxY - 92 - Double(k) * 68
                guard y > w.minY + 40 else { break }
                let owner = World.ledgeOwnerBase - (c.id * 8 + k)
                let lo = side > 0 ? w.maxX - 4 : w.minX - width
                let s = Surface(ownerID: owner, kind: .shelf, y: y, minX: lo, maxX: lo + width + 4)
                surfacesOut.append(s)
                attached[owner] = wid
                ledges.append(TerminalLedge(worker: c.id, windowID: wid, side: side, index: k, surface: s))
            }
        }
        terminalLedges = ledges
        attachedSurfaces = surfacesOut
        attachedOwnerWindow = attached
        setSurfacesDirty()
    }

    /// The tree under a point, if any (for clicks).
    public func bonsai(at p: Vec2) -> BonsaiPlacement? {
        bonsaiPlacements.last { pl in
            let b = pl.layout.bounds
            return p.x >= pl.base.x + b.minX * pl.scale && p.x <= pl.base.x + b.maxX * pl.scale
                && p.y >= pl.base.y + b.minY * pl.scale && p.y <= pl.base.y + b.maxY * pl.scale
        }
    }
}

/// A mossy ledge growing out of the side of a terminal window Claude is working in.
public struct TerminalLedge: Sendable {
    public var worker: Int
    public var windowID: Int
    public var side: Double
    public var index: Int
    public var surface: Surface
}
