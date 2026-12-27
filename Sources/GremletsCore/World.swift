import Foundation  // math only (sin); available on Linux and Windows too

/// Things the renderer may want to show (hearts, particles, sounds).
public enum WorldEvent: Equatable, Sendable {
    case poked(Int)
    case petted(Int)
    case fellAsleep(Int)
    case wokeUp(Int)
    case landed(Int, impact: Double)
    case dizzy(Int)
    case alert(Int)
    case special(Int, effect: String)
    case greet(Int, Int)
    case tagged(Int)
    case bump(Int, Int)
    case stacked(rider: Int, carrier: Int)
    case danceBeat(Int)
    case startled(Int)
    case tookOff(Int)
    /// Flung into the air by a friend (a toss).
    case tossed(Int, by: Int)
    case highFive(Int, Int)
    case caught(Int)
    /// Stroked in its sleep: it doesn't wake.
    case soothed(Int)
}

/// The simulation: creatures, the surfaces they live on, physics, social behavior and input.
/// Pure Swift with no AppKit, driven by a platform layer that feeds it screens, windows, the cursor and time.
public final class World {
    // Tuning (points, seconds).
    public var gravity: Double = 2200
    public var maxFallSpeed: Double = 2600
    public var maxJumpHeight: Double = 320
    public var maxJumpDistance: Double = 420
    public var energyDrainPerSecond: Double = 0.0045
    /// Landing faster than this (pt/s) leaves a creature seeing stars.
    public var dizzyImpact: Double = 1700
    public var flySpeed: Double = 210
    /// Chance that two creatures walking into each other bonk and bounce (otherwise they squeeze past).
    public var bumpChance: Double = 0.35
    /// Extra sleepiness (e.g. late at night). Multiplies energy drain.
    public var sleepyFactor: Double = 1
    /// Focus mode (see Companion.swift): calm, dozing Gremlets.
    public internal(set) var calm = false
    /// You're at your Mac (recent keyboard/mouse input). Hobbies only start, and only make progress, while you are.
    public var userActive = true
    /// At most this many Gremlets on a hobby at once.
    public var maxHobbies = 1
    /// Gardens grow in the moss on a window's top edge (or on the floor) instead of in a box on a shelf beside it.
    public var gardenInMoss = false
    /// Each AI window's text box, by window id (set by the app; see TextBox.swift).
    public var textBoxes: [Int: TextBox] = [:]
    var easedBoxes: [Int: TextBox] = [:]
    /// The meadows growing along AIs' text boxes, by window (see Performance.swift).
    public internal(set) var meadows: [Int: ChatMeadow] = [:]
    var taughtBoxes: [TaughtBox] = []
    /// The AI window you're typing in right now, if any: its text box is yours until you send or stop (set by the app).
    public var typingWindow: Int?
    public var typingStage = TypingStage.writing
    /// Keys pressed in this message so far, and whether it's just been sent (set by the app and the AI's hook).
    public var typedKeys = 0, typingSent = false
    /// Mossy branches in the top corners to hang out on, out of full screen too.
    public var topCornerPerches = false { didSet { setSurfacesDirty() } }
    var nextCornerTripAt = 0.0, nextScreenVisitAt = 0.0
    /// Tops of visible desktop icons (set by the platform layer when icon play is on). Owner ids at or below
    /// `iconOwnerBase`.
    public var iconSurfaces: [Surface] = []
    /// The Grove (big task-powered plants along the main screen's floor) and what it offers to stand on.
    public internal(set) var grove = Grove()
    public internal(set) var groveLedges: [GroveLedge] = []
    var groveSurfaces: [Surface] = []
    var groveEvents: [GroveEvent] = []
    /// Special events (bosses, meteor showers, festivals): the one running now and the ones queued up.
    public internal(set) var spectacle: Spectacle?
    var pendingEvents: [SpectacleKind] = []
    var lastSpectacle: Spectacle?
    var claudeEvents: [ClaudeWorkEvent] = []
    /// Bridges Gremlets have built between windows, and what's happened with them and the village lately.
    public internal(set) var bridges: [Bridge] = []
    var nextBridgeID = 0
    var buildEvents: [BuildEvent] = []
    /// Staircases and minecart rails Gremlets have built (see Terrain.swift).
    public internal(set) var stairs: [Stair] = []
    var nextStairID = 0
    var nextStairAt = 120.0
    public internal(set) var rails: [Rail] = []
    var nextRailID = 0
    var nextRailAt = 300.0
    var terrainEvents: [TerrainEvent] = []
    /// Expeditions: ziplines, chests and summit flags (see Expedition.swift).
    public internal(set) var ziplines: [Zipline] = []
    /// The vine from the hanging house's porch down to the Claude terminal's hut: the two homes, linked.
    public internal(set) var homeLine: Zipline?
    public var allZiplines: [Zipline] { ziplines + (homeLine.map { [$0] } ?? []) }
    public internal(set) var chests: [Chest] = []
    public internal(set) var flags: [Flag] = []
    var nextZipID = 0, nextChestID = 0, nextFlagID = 0
    var nextChestAt = 600.0
    var nextSummitAt = 900.0
    var nextExpeditionAt = 0.0
    var expeditionEvents: [ExpeditionEvent] = []
    /// Overgrowth: minutes of Claude work the moss has soaked up. It grows a minute per minute while Claude works,
    /// and slowly recedes (a minute per six) while nothing is running. The platform layer saves it and draws it.
    public var mossMinutes = 0.0
    /// How well looked after the moss is (0...1). It dries out over forty minutes unless the Gremlets water, tend and
    /// trim it; well-kept moss grows, neglected moss turns dry and brown and slowly shrinks back.
    public var mossCare = 1.0
    /// How much each window-side strand has grown since it was last pruned (points).
    var strandGrowth: [String: Double] = [:]
    /// Never: the grass is always green (Braydon, Dec 15). The Gremlets still water it when `mossCare` drops.
    public var mossThirsty: Bool { false }
    public static let mossMax = 300.0
    public internal(set) var mossVines: [MossVine] = []
    public internal(set) var mossPads: [MossPad] = []
    public internal(set) var mossBridges: [MossBridge] = []
    public internal(set) var mossPatches: [MossPatch] = []
    var mossPadSurfaces: [Surface] = []
    var mossEvents: [MossEvent] = []
    var nextPadID = 0, nextPatchID = 0
    /// Little things growing in the moss (Sprouts.swift).
    public internal(set) var sprouts: [MossSprout] = []
    var sproutEvents: [SproutEvent] = []
    var nextSproutID = 0, nextSproutAt = 30.0
    var sproutWatered: [Int: Double] = [:]
    var pendingSeeds: [(at: Double, window: Int, offset: Double)] = []
    /// After dark, over the moss (Fireflies.swift).
    public internal(set) var fireflies: [Firefly] = []
    var nextFireflyID = 0, nextFireflyAt = 0.0, fireflyPreviewUntil = -1.0
    /// Daisies in the hanging house's window box today (0...6; a fresh start each day).
    public var houseDaisies = 0
    public var houseDaisiesDay = 0
    var nextMossTaskAt = 60.0
    var lastVineBuild = -10.0
    /// When Claude last used a tool in any session (drives the Gremlets' day: garden while Claude works, rest after).
    public internal(set) var lastClaudeWorkAt = -1e9
    /// You're working in one of your counted apps right now (from the Workshop): the grass grows with you.
    public var youAreWorking = false
    /// How you're spending your time right now, set by the app from what you're doing on the Mac (see Chatter.swift):
    /// the Gremlets match it. Busy when you're busy (out mowing, watering and planting), dancing to your music,
    /// settling down to watch with you, playful while you browse, and lazy when you've wandered off.
    public enum Pace: String, Sendable { case busy, music, watching, play, away }
    public var pace: Pace?
    /// The Gremlets' day follows Claude (the app turns this on; the engine's other tests run without it).
    public var dayFollowsClaude = false
    /// Claude is working right now (a tool call in the last 90 s).
    public var claudeWorking: Bool { dayFollowsClaude && clock - lastClaudeWorkAt < 90 }
    /// Claude has been quiet for a couple of minutes: time to wind down.
    public var claudeResting: Bool { dayFollowsClaude && claudeAround && clock - lastClaudeWorkAt > 120 }
    /// No Claude on this Mac lately: the Gremlets run their own day (busy in the daytime, winding down at night).
    public var ownDay: Bool { dayFollowsClaude && !claudeAround }
    /// A working day: Claude is busy, or they're keeping their own busy day.
    public var busyDay: Bool { claudeWorking || (ownDay && !isNight) }
    /// The app's tidier desktop: no village or road on the floor, no vines up the screen's sides, and one small plant
    /// at a time in the corner (the engine's own tests run with the older, fuller world).
    public var villageOn = true
    /// Minecart rails (the app turns them off: not part of the forest).
    public var railsOn = true
    public var edgeVines = true
    public var rotateGrove = false
    var nextGroveRotation = 0.0
    var lastCornerKind: GroveKind?
    var lastCornerUse = 0.0, cornerShownAt = 0.0
    /// Wall-clock seconds since 1970, set by the app every tick (the grove's corner keeps real time); the engine's
    /// own clock when nobody sets it (tests).
    public var wallClock: Double = 0
    var now: Double { wallClock > 0 ? wallClock : clock }
    /// An app is full screen: everything keeps to the bottom corners, and the rest is put away (see Compact.swift).
    /// On the screen that's in full screen (the main one): only those keep to the corners; Gremlets on another screen
    /// (an iPad over Sidecar) carry on as usual.
    public func onFullScreen(_ c: Creature) -> Bool {
        guard compact, let s = screens.first else { return false }
        return c.pos.x >= s.minX && c.pos.x < s.maxX
    }
    public var compact = false { didSet { if compact && !oldValue { enterCompact() } else if !compact && oldValue { leaveCompact() } } }
    /// The cloud under the pointer while ⌃⌥ is held (see Lift.swift).
    public internal(set) var lift: CursorLift?
    /// The home under the notch (nil on screens without one); see Notch.swift.
    public var notchHome: NotchHome? { didSet { if notchHome != oldValue { setSurfacesDirty() } } }
    var nextNotchTripAt = 0.0
    /// The Gremlet napping (or about to) in the notch hammock: id, since when, and whether it has dozed off yet.
    var hammockNapper: (Int, Double, Bool)?
    /// A postcard in the hanging house's mailbox (a Gremlet came back from a friend's Mac); the flag is up until
    /// someone goes home and takes it in.
    public var mailWaiting = false
    /// Where the postcard came from ("a friend's Mac", "your iPad") and who sent it (species id).
    public var postcard: (from: String, species: String)?
    var lastHomeArrival = -1e9
    /// Counts mail taken in (the platform layer shows a little moment for it).
    public internal(set) var mailEvents = 0
    /// The huts hanging beside live Claude terminals (see Pod.swift).
    public internal(set) var podPlacements: [PodPlacement] = []
    /// Resting project trees on brackets up the side of the screen (off by default; see rebuildAttached).
    public var showNursery = false
    /// The weather where you are (see Weather.swift).
    var liveWeather: LocalWeather?
    var weatherPreview: LocalWeather?
    var weatherPreviewUntil = -1.0
    /// 0...1: how much snow lies on window tops and the floor.
    public var snowDepth = 0.0
    public internal(set) var snowmen: [Snowman] = []
    var nextSnowmanID = 0
    var nextSnowmanAt = 0.0
    /// Boosts and reactions to the Mac (see Teamwork.swift).
    var teamEvents: [TeamEvent] = []
    var planEvents: [ClaudePlanEvent] = []
    var nextBoostAt = 180.0
    var lastPose = -100.0
    var lastMusicDance = -1000.0
    /// The sky ferry (when it's around) and what happened in the mine and the sky lately.
    public internal(set) var ferry: Ferry?
    var nextFerryAt: Double?
    /// The traveling merchant (when it's in the village).
    public internal(set) var merchant: Merchant?
    /// Every project's bonsai, the live Claude sessions growing them, and where the trees and terminal ledges are.
    public internal(set) var bonsaiBook = BonsaiBook()
    var liveBonsai: [String: LiveBonsai] = [:]
    var bonsaiEvents: [BonsaiEvent] = []
    public internal(set) var bonsaiPlacements: [BonsaiPlacement] = []
    var lastTreeClear = -10.0
    public internal(set) var terminalLedges: [TerminalLedge] = []
    var attachedSurfaces: [Surface] = []
    /// Platforms that belong to a window (tree pads, terminal ledges) and ride along with it.
    var attachedOwnerWindow: [Int: Int] = [:]
    var _nurserySide = 1.0
    /// How fast time at work passes (the demo turns it up so the ivy covers a window in a minute).
    public var workClockScale = 1.0
    var nextMerchantAt: Double?
    var merchantEvents: [MerchantEvent] = []
    var adventureEvents: [AdventureEvent] = []
    /// Seeds in flight in games of catch.
    public internal(set) var playBalls: [PlayBall] = []
    public internal(set) var kite: Kite?
    var nextKiteAt = 240.0   // the first kite goes up after a few minutes of life, then every ten to twenty-five
    var pendingThrows: [(at: Double, from: Int, to: Int)] = []
    public var eventsAllowed = true
    /// Reduce Motion is on: no ziplines, tosses, grapples or bouncing about (see `Brain.wild`).
    public var gentle = false
    var builtSurfaces: [Surface] = []
    public static let iconOwnerBase = -200_000
    var _gardenSpots: [Double] = []
    /// When someone last went to water the corner plant.
    var lastFlowerCare = -1e9
    /// Pending wishes: the next seed planted is epic or better.
    public internal(set) var wishes = 0
    /// A doorway at the edge of the main screen to a linked screen (an iPad, a phone: see the app's ScreenBridge):
    /// +1 = the right edge, -1 = the left. The floor runs `doorDepth` points past that edge so Gremlets can walk out.
    public var door: Double? { didSet { if door != oldValue { for c in creatures { c.doorDecided = false } } } }
    public static let doorDepth = 120.0
    /// Calendar month (1-12) and whether it's night, set by the platform layer (seasonal and night-only plants).
    public var month = 6
    public var isNight = false

    public private(set) var screens: [Rect] = []
    public private(set) var windows: [Int: Rect] = [:]
    /// Each screen's menu bar (nil where it's hidden or unknown).
    public private(set) var menuBars: [MenuBar?] = []
    /// Every window's whole visible top edge, even right up under the menu bar where nobody walks: moss grows along
    /// these and strands hang from their corners.
    public private(set) var topEdges: [Surface] = []
    /// Window ids, front-most first.
    public private(set) var windowOrder: [Int] = []
    /// Screen floors and window tops (creature heads are added on the fly, see `allSurfaces`).
    public private(set) var surfaces: [Surface] = []
    public private(set) var creatures: [Creature] = []
    public var cursor: Vec2?
    /// The garden's day (Garden2.swift).
    public internal(set) var winFlags: [WinFlag] = []
    public var winFlagsChanged = false
    var gardenEvents: [GardenEvent] = []
    public internal(set) var testMood = 0.0
    public internal(set) var picnic: (owner: Int, x: Double, y: Double, until: Double)?
    public internal(set) var blanket: (owner: Int, x: Double, y: Double, until: Double)?
    var summarySigns: [Int: (text: String, until: Double)] = [:]
    /// Claude Code has been used on this Mac lately (set by the app). When it hasn't, the Gremlets keep their own busy
    /// day instead of waiting on Claude: gardening, errands, visiting, critters (Ecosystem.swift).
    public var claudeAround = true
    /// Ladybugs, bees and snails in the moss (the app turns them on; the engine's older tests run without).
    public var crittersOn = false
    /// The Dock's icons along the bottom of the main screen (set by the app; empty when the Dock is hidden or unknown).
    public var dockIcons: [DockIcon] = []
    /// Desktop widgets among the windows (their ids): moss grows on them like on window tops.
    public var widgetIDs: Set<Int> = []
    var ecoEvents: [EcoEvent] = []
    public internal(set) var critters: [Critter] = []
    var nextCritterID = 0, nextCritterAt = 8.0, nextDockPlayAt = 40.0
    /// App name → when its icon stops bouncing (it was just opened).
    var dockBouncing: [String: Double] = [:]
    /// The hanging home (Hanging.swift): what's in the pantry, the care put into the house, the bird.
    public var pantry = 0
    /// The rain barrel on the porch, 0...1 full (Homestead.swift).
    public var rainBarrel = 0.3
    /// The basket lift under the porch, while someone's using it.
    public internal(set) var basket: HomeBasket?
    var nextBasketAt = 40.0
    var nextBarrelAt = 0.0
    /// The vegetable patch in front of the nest hut, the mailbox's postcards, and the lanterns out on the moss (Porch.swift).
    public internal(set) var vegPatch: [PatchPlot] = Array(repeating: PatchPlot(), count: World.patchPlots)
    public var mailbox: [Postcard] = []
    /// The pointer's resting on the mailbox: the postcards are showing.
    public internal(set) var mailOpen = false
    var mailHoverSince: Double?, mailLastHover = 0.0
    public internal(set) var mossLanterns: [MossLantern] = []
    var nextLanternID = 0, nextLanternAt = 0.0, nextPatchAt = 30.0
    /// Seasons on the porch, the firefly jar and the seed tin (Seasons.swift).
    public var porchLeaves = 0.0, roofSnow = 0.0
    /// Gremlets whose anniversary with Braydon is today (the app sets it): bunting and a cake on the porch.
    public var birthdayIDs: Set<Int> = []
    var nextStargazeAt = 0.0
    public var fireflyJar = 0
    public internal(set) var seedTin: [PatchPlot.Crop] = PatchPlot.Crop.home
    var nextSweepAt = 60.0
    public var homeCare = 0
    var homeEvents: [HomeEvent] = []
    /// The hive's bees out on a trip (Seasons.swift), and when the next one goes.
    public internal(set) var beeTrip: BeeTrip?
    var nextBeeTripAt = 20.0
    public internal(set) var birds: [Bird] = []
    var nextBirdAt = 90.0, nextBirdID = 0, nextNudgeAt = 0.0
    var nextForageAt = 0.0, nextSupperAt = 0.0, suppersTonight = 0
    var homeHoverSince: Double?
    /// When the pointer last nudged the hanging home / the leaf swing (they swing for a few seconds after).
    public internal(set) var homeNudgedAt = -100.0, leafNudgedAt = -100.0
    /// The launch quest's notice board (set by the app; nil hides it). See Quest.swift.
    public var questBoard: QuestBoard?
    /// You're typing fast: they go quiet and tiptoe (set by the app).
    public var hushed = false
    /// You've pressed a key in the last few seconds (set by the app): hovering over them does nothing.
    public var youAreTyping = false
    /// How close the Gremlets are to each other (Friendship.swift), by pair of species; the app saves it.
    public internal(set) var friendships: [String: Double] = [:]
    /// Who has watered and pruned which project's tree: "species|project" (Upcoming.swift).
    public internal(set) var treeCare: [String: TreeCare] = [:]
    var friendedAt: [String: Double] = [:]
    /// Wearing a flower crown today (an anniversary; set by the app).
    public var crowned: Set<Int> = []
    /// Full screen: when each Gremlet last skittered away from the pointer.
    var spookedAt: [Int: Double] = [:]
    /// Gremlets dropping to one spot, falling through anything on the way (see shyFromCursor).
    var dropTarget: [Int: Int] = [:]
    /// Full screen: how many corner branches are out (more Gremlets, more branches; past five, the bottom stumps too),
    /// and until when the stumps stay out after someone had nowhere up top to go.
    public internal(set) var compactTiers = 1
    var compactOverflowUntil = 0.0
    /// Simulation time (seconds), the clock jobs and events are stamped with.
    public var time: Double { clock }
    public var rng: SplitMix64
    public private(set) var events: [WorldEvent] = []

    private var nextID = 1
    private var dragSamples: [(t: Double, p: Vec2)] = []
    var clock: Double = 0
    private var lastCursor: Vec2?
    var cursorSpeed: Double = 0

    public init(seed: UInt64 = UInt64.random(in: 0...UInt64.max)) {
        rng = SplitMix64(seed: seed)
    }

    /// Surface owner ids at or below this value belong to creatures (heads you can stand on).
    static let creatureOwnerBase = -1000
    static func creatureOwner(_ id: Int) -> Int { creatureOwnerBase - id }
    static func carrierID(_ owner: Int?) -> Int? {
        guard let o = owner, o <= creatureOwnerBase, o > iconOwnerBase else { return nil }
        return creatureOwnerBase - o
    }

    // MARK: Environment

    /// Updates screens and windows. Creatures standing on a window that moved ride along with it;
    /// if their window closed or got covered they'll fall on the next step.
    public func setEnvironment(screens: [Rect], windowsFrontToBack: [WindowInfo], menuBars: [MenuBar?] = []) {
        var newWindows: [Int: Rect] = [:]
        for w in windowsFrontToBack { newWindows[w.id] = w.frame }
        for c in creatures where c.isGrounded {
            // Window tops, and the platforms attached to windows (tree pads, terminal ledges); shelves carry their
            // own riders (carryRiders).
            guard let owner = c.groundOwner, owner >= 0 || attachedOwnerWindow[owner] != nil,
                  let wid = owner >= 0 ? owner : attachedOwnerWindow[owner], let old = windows[wid], let new = newWindows[wid] else { continue }
            let d = Vec2(new.minX - old.minX, new.maxY - old.maxY)
            c.pos += d
            // Anyone standing on this creature's head comes along for the ride.
            for r in creatures where r.groundOwner == c.carrierOwnerID { r.pos += d }
        }
        self.screens = screens
        self.windows = newWindows
        self.windowOrder = windowsFrontToBack.map(\.id)
        widgetIDs = Set(windowsFrontToBack.filter(\.isWidget).map(\.id))
        self.menuBars = menuBars
        builtSurfaces = SurfaceBuilder.build(screens: screens, windowsFrontToBack: windowsFrontToBack, menuBars: menuBars)
        topEdges = SurfaceBuilder.topEdges(screens: screens, windowsFrontToBack: windowsFrontToBack)
        if let d = door, let main = screens.first, let i = builtSurfaces.firstIndex(where: { $0.kind == .floor && $0.ownerID == -1 }) {
            if d > 0 { builtSurfaces[i].maxX = main.maxX + World.doorDepth } else { builtSurfaces[i].minX = main.minX - World.doorDepth }
        }
        validateBridges()
        validateStairs()
        validateRails()
        rebuildGroveSurfaces()
        rebuildAttached()
        setSurfacesDirty()
        validateZips()
        validateChests()
        validateFlags()
        rebuildVines()
    }

    func setSurfacesDirty() { surfaces = builtSurfaces + iconSurfaces + groveSurfaces + bridgeSurfaces + stairSurfaces + attachedSurfaces + mossPadSurfaces + notchSurfaces }

    // MARK: Creatures

    @discardableResult
    public func spawn(_ species: SpeciesInfo, at p: Vec2? = nil) -> Creature {
        let start: Vec2
        if let p { start = p } else if let s = screens.first {
            start = Vec2(rng.range(s.minX + 80, max(s.minX + 81, s.maxX - 80)), s.maxY - species.pointSize.y - 10)
        } else { start = .zero }
        let c = Creature(id: nextID, species: species, pos: start)
        nextID += 1
        c.facing = rng.chance(0.5) ? 1 : -1
        c.prevPos = start
        c.set(.airborne)
        creatures.append(c)
        return c
    }

    public func remove(_ id: Int) {
        creatures.removeAll { $0.id == id }
        for c in creatures where c.friendID == id { c.friendID = nil; c.social = .none }
    }

    /// Top-most creature whose sprite has an opaque pixel at `p`.
    public func creature(at p: Vec2) -> Creature? {
        creatures.last { $0.homeUntil == nil && $0.hitTest(p) && !isOverTyping($0) }
    }

    func creature(id: Int?) -> Creature? {
        guard let id else { return nil }
        return creatures.first { $0.id == id }
    }

    public func drainEvents() -> [WorldEvent] {
        defer { events.removeAll() }
        return events
    }

    func emit(_ e: WorldEvent) { events.append(e) }

    /// Suggested simulation rate. Lets the platform layer throttle the loop to save CPU when nothing moves.
    /// Points a second above which movement gets every frame (8 points a frame at 30).
    static let quick = 240.0

    public var desiredTickRate: Double {
        // Every frame for what's quick: in your hand, thrown, or jumping and falling at speed.
        if creatures.contains(where: { $0.activity == .dragged || $0.isTumbling || ([.airborne, .fly, .run].contains($0.activity) && $0.vel.length > World.quick) }) { return 60 }
        // Drifting down on a leaf, trotting, a landing's bounce: every other frame looks the same. (With nine out,
        // somebody is nearly always doing one of these: it was 60 for three quarters of the time.)
        if creatures.contains(where: { [.airborne, .fly, .run].contains($0.activity) || ($0.landedHard > 120 && clock - $0.landedAt < 0.4) || $0.tiltSpeed != 0 || $0.perk > 0.35 }) { return 30 }
        // (Working on the spot, a pose's frames are all 80 ms or longer: the idle rate shows every one. Laying a rail moves.)
        if creatures.contains(where: { ![.idle, .sleep].contains($0.activity) && !($0.activity == .work && $0.rail == nil) }) { return 24 }   // walking etc. (24 is smooth for pixel art; 30 cost CPU, Nov 11)
        return 12
    }

    // MARK: Input

    public func poke(_ c: Creature) {
        guard c.isGrounded else { return }
        if c.isAsleep && calm {
            emit(.poked(c.id))   // focus mode: a sleepy acknowledgement, no wake-up
            return
        }
        if c.isAsleep {
            // Startled awake: jolt, then rub eyes. A bit grumpy, so no energy bonus.
            c.set(.wake, duration: c.animationLength(for: .wake))
            emit(.wokeUp(c.id))
            return
        }
        c.energy = min(1, c.energy + 0.1)
        endSocial(c)
        encourage(c)
        countPokeForMystery(c)
        if c.activity == .react { c.animTime = 0 }   // poked again: it jumps again
        c.set(.react, duration: c.animationLength(for: .react) + 0.15)
        emit(.poked(c.id))
    }

    /// Call with cursor movement over a creature; enough rubbing counts as petting.
    public func pet(_ c: Creature, distance: Double) {
        guard c.isGrounded, !youAreTyping, ![.react, .wake, .dizzy, .run].contains(c.activity) else { return }
        c.petAmount += distance
        c.rubbedAt = clock
        if c.activity == .sleep {   // let sleeping gremlets lie, petting doesn't wake them
            if c.petAmount > World.petLean, clock - c.soothedAt > 4 { c.soothedAt = clock; emit(.soothed(c.id)) }
            c.petAmount = min(c.petAmount, World.petLean)
            return
        }
        // Out for a stroll: it stops for you.
        if c.petAmount > World.petLean, c.activity == .walk, c.job == nil, isFree(c) { c.set(.idle, duration: 1) }
        if c.petAmount > World.petFull {
            c.petAmount = 0
            c.energy = min(1, c.energy + 0.05)
            endSocial(c)
            if c.bond >= 0.5 && !calm && rng.chance(0.5) {
                startSpecial(c)        // close friends show off for you
                emit(.petted(c.id))
            } else {
                c.set(.pet, duration: 1.4)
                emit(.petted(c.id))
            }
        }
    }

    public func beginDrag(_ c: Creature, at p: Vec2, time: Double) {
        c.grabOffset = c.pos - p
        c.groundOwner = nil
        c.vel = .zero
        endSocial(c)
        c.heldX = c.pos.x; c.heldTurnX = c.pos.x; c.heldSpeed = 0
        c.pickedUpAt = clock; c.petAmount = 0
        c.set(.dragged)
        dragSamples = [(time, p)]
    }

    public func drag(_ c: Creature, to p: Vec2, time: Double) {
        guard c.activity == .dragged else { return }
        let newPos = p + c.grabOffset
        // It faces the way it's carried, once it's really going that way (an unsteady hand doesn't turn it to and fro).
        if (newPos.x - c.heldTurnX) * c.facing >= 0 { c.heldTurnX = newPos.x }
        else if abs(newPos.x - c.heldTurnX) > 6 { c.facing *= -1; c.heldTurnX = newPos.x }
        c.pos = newPos
        dragSamples.append((time, p))
        dragSamples.removeAll { time - $0.t > 0.1 }
    }

    /// Releases a dragged creature with the cursor's recent velocity, so it can be thrown.
    public func endDrag(_ c: Creature, time: Double) {
        guard c.activity == .dragged else { return }
        var v = Vec2.zero
        if let first = dragSamples.first, let last = dragSamples.last, last.t - first.t > 0.01, time - last.t < 0.08 {
            v = (last.p - first.p) * (1 / (last.t - first.t))
        }
        let len = v.length
        if len > 2400 { v = v * (2400 / len) }
        c.vel = v
        // Let go, it turns about its middle instead of your hand: moved so it doesn't look like it jumped.
        c.pos.x += (c.grip.y - c.size.y * 0.19) * sin(c.tilt)
        learnTextBox(c)
        c.set(.airborne)
        startTumble(c)
        dragSamples.removeAll()
    }

    // MARK: Simulation

    public func step(_ rawDt: Double) {
        let dt = min(max(rawDt, 0), 0.11)   // a whole tick at the slowest rate (12 a second), or time runs slow while they idle
        clock += dt
        if let cur = cursor {
            if let last = lastCursor, dt > 0 { cursorSpeed = cursorSpeed * 0.5 + (cur - last).length / dt * 0.5 }
            lastCursor = cur
        }
        for c in creatures { c.prevPos = c.pos }
        carryRiders()
        carryOnTextBoxes(dt)
        updateRails(dt)
        updateStairs(dt)
        updateChests(dt)
        updateFlags()
        updateExpeditions(dt)
        updateBoosts()
        updateSigns()
        updateOvergrowth(dt)
        updateWeather(dt)
        checkHammock()
        updateHomeLine()
        let working = creatures.contains { $0.job?.kind == .claude && $0.job?.phase == .working && clock - ($0.job?.lastToolTime ?? -999) < 90 }
        if let t = creatures.compactMap({ $0.job?.kind == .claude ? $0.job?.lastToolTime : nil }).max(), t > lastClaudeWorkAt { lastClaudeWorkAt = t }
        // Moss keeps growing: a minute a minute while Claude works, slowly otherwise. The Gremlets trim it back where
        // it gets thick, so it settles into a lush but tidy cover rather than taking everything over.
        mossCare = max(0, mossCare - dt / 2400)
        // Your own work (the Workshop) feeds it just like Claude's does.
        let growth = working || youAreWorking ? dt * workClockScale / 28 : (ownDay ? dt / 40 : dt / 120)
        // Thirsty moss shrinks back, but never below a little base for the Gremlets to bring back to life.
        mossMinutes = mossThirsty ? max(min(mossMinutes, 15), mossMinutes - dt / 400) : min(World.mossMax, mossMinutes + growth * (0.4 + mossCare))
        updateFerry(dt)
        if compact { updateCompactRoom() }
        shyFromCursor()
        updateLift(dt)
        updateMerchant(dt)
        updateBonsai(dt)
        updateGrove(dt)
        updateHovers(dt)
        // Lower creatures first so a carrier has moved before the friend standing on its head.
        for c in creatures.sorted(by: { $0.pos.y < $1.pos.y }) { update(c, dt) }
        resolveBumps()
        checkStartle()
        updatePlay(dt); updateKite(dt)
        updateSpectacle(dt)
        updateSessionWeather()
        updateClaudeCompanions()
        updateMeadows(dt)
        updateGarden2(dt)
        updateEcosystem(dt)
    }

    private func update(_ c: Creature, _ dt: Double) {
        if clock - c.gaitAt > 0.12 { c.gaitSpeed = 0; if c.animSpeed != 1 { c.animSpeed = 1 } }   // standing still
        c.animTime += dt * c.animSpeed
        updateSway(c, dt)
        if c.gliding && c.activity != .airborne { c.gliding = false }
        // Asleep inside a village house: rest up, and come back out when it's time (or when there's work to do).
        if let until = c.homeUntil {
            if c.job != nil || clock >= until || spectacle != nil {
                c.homeUntil = nil
                if let n = c.homeHouse, n >= 0 { groveEvents.append(.leftHome(n, by: c.id)) }
                let fromHangingHouse = c.homeHouse == -1
                let fromNest = c.homeHouse == World.nestPorchHouse
                c.homeHouse = nil
                // Out of the nest hut's round door onto its porch.
                if fromNest, let nest = topStructures.first(where: { $0.kind == .nestHut })?.surface, let door = nestDoorX {
                    c.pos = Vec2(door, nest.y); c.groundOwner = nest.ownerID; c.vel = .zero
                    if !isNight && !c.wavesOnWaking { c.driftDown = true }
                }
                // Out of the hanging house's door onto its porch, wherever the house hangs now (it moves to the
                // top-right corner and back with full screen).
                if fromHangingHouse {
                    if notchHomeShowing, let n = notchHome, let door = notchDoorX {
                        c.pos = Vec2(door, n.porch.y)
                        c.groundOwner = World.notchPorchOwner
                        c.vel = .zero
                    } else if let scr = screen(containingX: c.pos.x, y: c.pos.y) ?? screens.first {
                        // The house is tucked away (a window in front of it): down under a leaf instead of falling.
                        c.homeUntil = nil
                        startFloat(c, to: Vec2(c.pos.x.clamped(scr.minX + 30, scr.maxX - 30), scr.minY), ride: .leaf)
                        return
                    }
                }
                // Morning: down from the hanging house under a leaf, once it's properly awake.
                if fromHangingHouse && !isNight { c.driftDown = true }
                if c.mining { finishDig(c) }
                if c.wavesOnWaking {
                    // Called out by the pointer resting on the house: out onto the porch with a wave.
                    c.wavesOnWaking = false
                    c.driftDown = false
                    c.facing = (cursor?.x ?? c.pos.x) > c.pos.x ? 1 : -1
                    c.set(.wave, duration: 1.6)
                } else {
                    c.set(.wake, duration: c.animationLength(for: .wake))
                }
                emit(.wokeUp(c.id))
            } else {
                c.energy = min(1, c.energy + dt * 0.08)
                return
            }
        }
        c.bumpCooldown = max(0, c.bumpCooldown - dt)
        c.startleCooldown = max(0, c.startleCooldown - dt)
        c.tagImmunity = max(0, c.tagImmunity - dt)
        if c.activity == .sleep {
            c.energy = min(1, c.energy + dt * 0.06)
        } else if c.activity != .dragged {
            let busy = [.walk, .chase, .run, .fly, .dance].contains(c.activity)
            c.energy = max(0, c.energy - dt * energyDrainPerSecond * sleepyFactor * (busy ? 1.6 : 1))
        }

        switch c.activity {
        case .dragged:
            return
        case .airborne:
            integrateAirborne(c, dt)
            return
        case .fly:
            c.timer -= dt
            updateFlight(c, dt)
            return
        case .float:
            if c.basketRide { return }   // the basket carries it (Homestead.swift)
            if c.zip != nil { updateZip(c, dt) } else if c.treePerch != nil { updatePerch(c, dt) } else if c.treeSwing != nil { updateTreeSwing(c, dt) } else if c.climb != nil { updateClimb(c, dt) } else { updateFloat(c, dt) }
            return
        default:
            break
        }

        // Standing on a friend's head: move with them.
        if let carrier = creature(id: World.carrierID(c.groundOwner)) {
            c.pos += carrier.pos - carrier.prevPos
            // Never get carried past a screen edge (the carrier's own walls are a little wider than ours).
            let (lo, hi) = horizontalLimits(for: c, atY: c.pos.y + 1)
            if c.pos.x < lo || c.pos.x > hi {
                c.pos.x = c.pos.x.clamped(lo, hi)
                c.groundOwner = nil
                c.vel = Vec2((c.pos.x < carrier.pos.x ? -1 : 1) * 80, 260)
                c.set(.airborne, duration: 5)
            }
        }

        // Grounded: make sure something still supports us (windows move, close, or get covered).
        guard let support = supportingSurface(for: c) else {
            let walking = [.walk, .chase, .run, .follow, .peek].contains(c.activity)
            c.groundOwner = nil
            c.vel = Vec2(walking ? c.facing * c.species.walkSpeed * 0.6 : 0, 0)
            if c.isAsleep { emit(.wokeUp(c.id)) }
            endSocial(c)
            c.set(.airborne)
            return
        }
        c.pos.y = support.y
        c.groundOwner = support.ownerID

        c.timer -= dt
        if let job = c.job, !onFullScreen(c), updateJob(c, job, dt, on: support) { return }
        if c.building != nil, c.job == nil, updateBuilding(c, dt, on: support) { return }
        if c.stair != nil, c.job == nil, updateStairBuilding(c, dt, on: support) { return }
        if c.rail != nil, c.job == nil, updateRailLaying(c, dt, on: support) { return }
        if c.visitingID != nil, updateVisit(c, dt, on: support) { return }
        if c.tendX != nil, updateTending(c, dt, on: support) { return }
        switch c.activity {
        case .idle:
            faceCursorIfNear(c, dt)
            if stepAside(c, on: support) { return }
        case .walk, .chase:
            walk(c, dt, on: support)
        case .follow:
            updateFollow(c, dt, on: support)
        case .run:
            updateTag(c, dt, on: support)
        case .peek:
            updatePeek(c, dt)
        case .dance:
            c.beatTimer -= dt
            if c.beatTimer <= 0 { c.beatTimer = 0.55; emit(.danceBeat(c.id)) }
        case .crouch:
            if c.timer <= 0 {
                if let to = c.flyTarget { takeOff(c, toward: to.x); return }
                c.vel = c.pendingLaunch
                if abs(c.vel.x) > 1 { c.facing = c.vel.x > 0 ? 1 : -1 }
                c.groundOwner = nil
                c.pos.y += 1
                c.set(.airborne)
                return
            }
        case .yawn:
            if stepAside(c, on: support) { return }   // not on top of somebody
            if c.timer <= 0 {
                c.set(.sleep, duration: rng.range(12, 28) * c.species.sleepiness.clamped(0.6, 1.6))
                emit(.fellAsleep(c.id))
            }
            return
        case .sleep:
            if calm { return }  // focus mode: keep dozing until the break
            if c.timer <= 0 || c.energy >= 1 {
                c.set(.wake, duration: c.animationLength(for: .wake))
                emit(.wokeUp(c.id))
            }
            return
        case .alert:
            if c.timer <= 0 { c.set(.chase, duration: 6) }
            return
        default:
            break
        }
        if c.timer <= 0 && c.activity != .crouch {
            // A runner landing from a dodge hop keeps the game of tag going.
            if c.activity == .land, c.social == .runner || c.social == .chaser,
               let f = creature(id: c.friendID), f.friendID == c.id, f.activity == .run, f.timer > 0.3 {
                // (Only for what's left of the game: never longer, or two dodgers keep each other going forever.)
                c.set(.run, duration: f.timer); return
            }
            if c.activity == .run { endTag(c) }
            endSocial(c)
            // A grove errand that ran out of time (or got interrupted) is over: never leave it hanging.
            if c.groveTask != nil { c.groveTask = nil; c.targetX = nil }
            if c.mossTask == nil { c.carrying = nil }
            if c.driftDown && (c.job != nil || onFullScreen(c) || !c.isGrounded) { c.driftDown = false }   // the moment's passed
            if c.mossTask == nil { c.mowing = false }
            // A run of bounces on a window top: boing, boing, boing.
            if c.bounces > 0, !onFullScreen(c), c.isGrounded, roomAbove(c) > 60 {
                c.bounces -= 1
                launch(c, velocity: Vec2(c.facing * rng.range(0, 30), (2 * gravity * rng.range(46, 80) * c.species.jumpPower).squareRoot()))
                return
            }
            if c.driftDown, let scr = screen(containingX: c.pos.x, y: c.pos.y) ?? screens.first {
                c.driftDown = false
                startFloat(c, to: Vec2((c.pos.x + c.facing * 60).clamped(scr.minX + 30, scr.maxX - 30), scr.minY), ride: .leaf)
                return
            }
            if headHome(c) { return }
            if onFullScreen(c) { Brain.decideCompact(c, in: self) }
            else if c.job != nil { c.set(.idle, duration: 0.2) } else if c.expedition != nil { expeditionDecide(c) }
            else if c.boost != nil || c.helping != nil { boostDecide(c) } else if c.mossTask != nil { mossDecide(c) }
            else if c.snowmanTask != nil { snowmanDecide(c) }
            else if ridingThroughDoor(c) { c.idleVariant = "look"; c.facing = door ?? c.facing; c.set(.idle, duration: rng.range(2, 4)) }
            else if stepAside(c, on: support) { return }
            else { Brain.decide(c, in: self) }
        }
    }

    /// Speed eases up from a standstill and after a turn, and eases off just before it arrives; its feet keep time with
    /// the ground it actually covers.
    func gait(_ c: Creature, toward speed: Double, _ dt: Double) -> Double {
        var want = speed
        if c.facing != c.gaitFacing { c.gaitFacing = c.facing; c.gaitSpeed *= 0.15 }
        if c.activity != .run, c.activity != .chase, let tx = c.targetX, (tx - c.pos.x) * c.facing > 0 { want = min(want, 14 + abs(tx - c.pos.x) * 5) }
        let rate = max(speed, 40) * (want > c.gaitSpeed ? 7 : 9) * dt
        c.gaitSpeed += (want - c.gaitSpeed).clamped(-rate, rate)
        c.animSpeed = (c.gaitSpeed / c.strideSpeed).clamped(0.55, 1.9)
        c.gaitAt = clock
        return c.gaitSpeed
    }

    /// Too short to pace up and down on, or to play tag on.
    static let smallPerch = 170.0

    /// Moves a grounded creature horizontally, handling screen walls and ledges. Returns false if it turned.
    @discardableResult
    func move(_ c: Creature, _ dt: Double, speed: Double, on support: Surface, ledgeTurnChance: Double = 0.65) -> Bool {
        let nx = c.pos.x + c.facing * gait(c, toward: speed * (hushed && c.job == nil ? 0.55 : 1), dt) * dt   // tiptoeing while you type
        doorDecision(c)
        var (lo, hi) = horizontalLimits(for: c, atY: c.pos.y + 1)
        // Something to fetch right by the edge: it can lean out that far (or it would march at the wall).
        if let tx = c.targetX { let lean = c.size.x * 0.3; lo = min(lo, max(lo - lean, tx - 1)); hi = max(hi, min(hi + lean, tx + 1)) }
        // The screen's edges are walls (only ever outward: something arriving through the doorway walks on in).
        if (nx < lo && nx < c.pos.x) || (nx > hi && nx > c.pos.x) {
            c.facing *= -1
            return false
        }
        // Stairs are taken in stride (a block up or down), and so is a neighbouring platform at the same height.
        if let s = stepAcross(c, from: support, toX: nx) {
            c.pos.x = nx; c.pos.y = s.y; c.groundOwner = s.ownerID
            c.edgeDecisionMade = false
            return true
        }
        // The window top carries on, but under a busy bit of menu bar: that's as far as anyone goes up here.
        if !support.supports(x: nx), support.kind == .windowTop, topEdges.contains(where: { $0.ownerID == support.ownerID && $0.supports(x: nx) }) {
            c.facing *= -1
            return false
        }
        if !support.supports(x: nx) && !c.edgeDecisionMade {
            c.edgeDecisionMade = true
            if rng.chance(ledgeTurnChance) {
                c.facing *= -1
                return false
            }
        }
        if support.supports(x: nx) { c.edgeDecisionMade = false }
        c.pos.x = nx
        return true
    }

    /// It can't get to where it was sent (a wall, or a busy bit of menu bar). The way won't open by trying again, so a
    /// trip is planned afresh at once, and any other errand is dropped the second time.
    private func turnedBack(_ c: Creature, on support: Surface) {
        c.targetX = nil
        c.set(.idle, duration: 0.3)
        if c.expedition != nil { refuseLeg(c, on: support); return }
        c.refusals = clock - c.refusedAt < 4 ? c.refusals + 1 : 1
        c.refusedAt = clock
        guard c.refusals >= 2 else { return }
        c.refusals = 0
        cancelBoost(c)
        c.mossTask = nil; c.snowmanTask = nil; c.carrying = nil
        c.set(.idle, duration: 2)
    }

    private func walk(_ c: Creature, _ dt: Double, on support: Surface) {
        if c.activity == .chase {
            if let cur = cursor, abs(cur.y - c.pos.y) < 260 { c.targetX = cur.x }
            if let tx = c.targetX {
                if abs(tx - c.pos.x) < 14 {
                    c.set(.react, duration: c.animationLength(for: .react) + 0.15)
                    emit(.poked(c.id))
                    return
                }
                c.facing = tx > c.pos.x ? 1 : -1
            }
        }
        if c.activity == .walk, let tx = c.targetX, c.expedition != nil || c.boost != nil || c.helping != nil || c.mossTask != nil || c.snowmanTask != nil || (onFullScreen(c) && c.groveTask == nil) {
            // On an expedition: straight to the spot (off the edge, if that's where it is), no dithering at ledges.
            if abs(tx - c.pos.x) < 5 { c.targetX = nil; c.timer = 0; return }   // there: straight on to what it came for
            c.facing = tx > c.pos.x ? 1 : -1
            if !move(c, dt, speed: c.species.walkSpeed * 1.15, on: support, ledgeTurnChance: 0) { turnedBack(c, on: support) }
            return
        }
        if c.activity == .walk, let tx = c.targetX, c.groveTask != nil || c.play != nil || c.asideX == tx {
            if abs(tx - c.pos.x) < (c.asideX == tx ? 2 : 8) {
                c.targetX = nil
                if c.asideX != nil { c.asideX = nil; if c.play == nil, c.groveTask == nil { c.idleVariant = restPose(c); c.set(.idle, duration: rng.range(0.4, 1.2)); return } }
                if c.groveTask != nil { arriveAtGrove(c) } else { c.set(.idle, duration: 4) }
                return
            }
            c.facing = tx > c.pos.x ? 1 : -1
            if !move(c, dt, speed: c.species.walkSpeed * 1.2, on: support, ledgeTurnChance: 1) { c.groveTask = nil; c.targetX = nil; c.set(.idle, duration: 1) }
            return
        }
        let speed = c.species.walkSpeed * (c.activity == .chase ? 1.6 : 1)
        if !move(c, dt, speed: speed, on: support, ledgeTurnChance: c.activity == .chase ? 1 : 0.65) {
            if c.activity == .chase { c.set(.idle, duration: 1) }
            else if support.width < World.smallPerch {
                // A little branch: it stops at the end for a look, rather than pacing back and forth.
                c.idleVariant = restPose(c)
                c.set(.idle, duration: rng.range(1.5, 3.5))
            }
        }
    }

    /// Two settled Gremlets nearer than this and you can't make them both out.
    static let crowded = 40.0

    /// Where the others on this surface are, or are on their way to.
    private func takenSpots(on s: Surface, besides c: Creature) -> [Double] {
        creatures.compactMap { o in
            guard o !== c, o.homeUntil == nil else { return nil }
            if let f = o.floatTarget, o.activity == .float { return abs(f.y - s.y) < 4 && s.supports(x: f.x) ? f.x : nil }
            guard o.isGrounded, o.groundOwner == s.ownerID, abs(o.pos.y - s.y) < 3 else { return nil }
            return o.activity == .walk ? o.targetX ?? o.pos.x : o.pos.x
        }
    }

    /// The nearest place on this surface with nobody on it or heading for it: a good gap if there is one, else a snug one.
    func clearSpot(for c: Creature, on s: Surface, near x: Double) -> Double? {
        let half = s.width < 160 ? 16 : c.size.x * 0.4, walls = horizontalLimits(for: c, atY: s.y + 1)
        let lo = max(s.minX + half, walls.0), hi = min(s.maxX - half, walls.1)
        guard lo <= hi else { return nil }
        let taken = takenSpots(on: s, besides: c), from = x.clamped(lo, hi)
        for gap in [52.0, World.crowded + 1] {
            // (The nearest clear spot is where it is now, an end, or just beside somebody.)
            let spots = [from, lo, hi] + taken.flatMap { [$0 - gap, $0 + gap] }
            if let best = spots.filter({ x in x >= lo && x <= hi && taken.allSatisfy { abs($0 - x) >= gap - 0.01 } })
                .min(by: { abs($0 - from) < abs($1 - from) }) { return best }
        }
        return nil
    }

    /// Standing right on top of a friend, so you can't make either out: a few steps to the nearest clear spot, or down
    /// off a perch that's full. Only one of the two moves, and not again for a while, so nobody shuffles back and forth.
    private func stepAside(_ c: Creature, on s: Surface) -> Bool {
        func ready(_ o: Creature) -> Bool { clock - o.steppedAsideAt > 6 && o.social == .none && o.visitingID == nil && o.tendX == nil && !o.campfire
                && kite?.flyer != o.id && o.hoverTime == 0   // (flying a kite, or staying put for you)
                && (isFree(o) || (o.activity == .yawn && o.job == nil)) }
        guard ready(c), s.kind != .creature, !compact || s.width >= 160, iconUnder(c) == nil else { return false }
        guard creatures.contains(where: { o in
            o !== c && o.homeUntil == nil && o.isGrounded && o.groundOwner == s.ownerID && abs(o.pos.y - s.y) < 3
                && abs(o.pos.x - c.pos.x) < World.crowded && o.social == .none
                && ![.walk, .run, .chase, .follow, .peek, .crouch].contains(o.activity)
                && !(o.id > c.id && o.activity == .idle && ready(o))
        }) else { return false }
        c.steppedAsideAt = clock
        guard let x = clearSpot(for: c, on: s, near: c.pos.x) else {
            // A full perch: down under a leaf, or a hop off it, to somewhere with room.
            guard s.width < 160, !compact, s.ownerID != World.ferryOwner, s.ownerID != World.liftOwner, !World.isCartOwner(s.ownerID),
                  let f = floorBelow(c.pos.x), s.ownerID != f.ownerID else { return false }
            guard World.isNotchOwner(s.ownerID) else {
                c.facing = c.pos.x < (f.minX + f.maxX) / 2 ? 1 : -1
                launch(c, velocity: Vec2(c.facing * (s.width / 2 + rng.range(80, 200)), 300))
                return true
            }
            let out = (c.pos.x + (c.pos.x < (f.minX + f.maxX) / 2 ? 1 : -1) * rng.range(60, 200)).clamped(f.minX + 30, f.maxX - 30)
            startFloat(c, to: Vec2(clearSpot(for: c, on: f, near: out) ?? out, f.y), ride: .leaf)
            return true
        }
        c.asideX = x
        c.targetX = x; c.edgeDecisionMade = false
        c.facing = x > c.pos.x ? 1 : -1
        c.set(.walk, duration: abs(x - c.pos.x) / max(20, c.species.walkSpeed) + 2)
        return true
    }

    private func integrateAirborne(_ c: Creature, _ dt: Double) {
        if updateGrapple(c, dt) { return }
        let prev = c.pos
        if c.gliding {
            // Floating on a leaf: gentle sink, a little sway, steady drift.
            c.vel.y = max(c.vel.y - gravity * 0.1 * dt, -60 + sin(clock * 3 + Double(c.id)) * 25)
            c.vel.x = c.facing * 150
        } else {
            c.vel.y = max(c.vel.y - gravity * dt, -maxFallSpeed)
        }
        var next = prev + c.vel * dt

        // Walls and ceiling of the screen we're on (crossing onto another monitor is allowed).
        let (lo, hi) = wallsAhead(c, atY: next.y)
        if next.x < lo || next.x > hi {
            next.x = next.x.clamped(lo, hi)
            c.vel.x = -c.vel.x * 0.45
            c.facing = c.vel.x >= 0 ? 1 : -1
        }
        if let scr = screen(containingX: next.x, y: prev.y), next.y > highest(c, scr) {
            next.y = highest(c, scr)
            c.vel.y = min(c.vel.y, 0) * 0.3
        }

        // Land on the highest one-way platform crossed while falling (including friends' heads).
        if c.vel.y <= 0 {
            // Dropping to a particular spot (a shy hop down to a corner stump): straight through anything on the way.
            let only = dropTarget[c.id]
            let landing = allSurfaces(excluding: c)
                .filter { prev.y >= $0.y - 0.5 && next.y <= $0.y && $0.supports(x: next.x) && (only == nil || $0.ownerID == only || $0.kind == .floor) }
                .max { $0.y < $1.y }
            if let s = landing {
                var impact = -c.vel.y
                if only != nil { dropTarget[c.id] = nil; impact = min(impact, dizzyImpact) }
                c.gliding = false
                if groveBounce(c, on: s, impact: impact) { return }
                next.y = s.y
                c.pos = next
                c.vel = .zero
                c.groundOwner = s.ownerID
                c.edgeDecisionMade = false
                c.landedAt = clock; c.landedHard = impact
                emit(.landed(c.id, impact: impact))
                if let carrier = World.carrierID(s.ownerID) {
                    emit(.stacked(rider: c.id, carrier: carrier))
                    c.set(.react, duration: c.animationLength(for: .react) + 0.1)
                } else if impact > dizzyImpact {
                    c.set(.dizzy, duration: 1.9)
                    emit(.dizzy(c.id))
                } else {
                    c.set(.land, duration: impact > 900 ? max(0.3, c.animationLength(for: .land)) : 0.14)
                }
                return
            }
        }
        c.pos = next

        // Safety net: fell out of every screen (e.g. monitor unplugged). Respawn at the top of the main screen.
        if let lowest = screens.map(\.minY).min(), c.pos.y < lowest - 200, let main = screens.first {
            c.pos = Vec2(main.minX + main.w / 2, main.maxY - c.size.y - 10)
            c.vel = .zero
        }
    }

    // MARK: Flight

    /// Takes off toward a random surface (window top or floor) within reach.
    func startFlight(_ c: Creature, awayFrom: Vec2? = nil) {
        let options = surfaces.filter { s in
            guard s.width >= 40 else { return false }
            let x = c.pos.x.clamped(s.minX + 20, s.maxX - 20)
            if let a = awayFrom, (x - a.x) * (c.pos.x - a.x) < 0 { return false }
            return abs(x - c.pos.x) < 800 && abs(s.y - c.pos.y) > 20
        }
        guard let s = options.isEmpty ? nil : options[Int.random(in: 0..<options.count, using: &rng)] else {
            launch(c, velocity: Vec2(c.facing * 80, 500)); return
        }
        let inset = min(40, s.width / 2 - 1)
        var tx = rng.range(s.minX + inset, s.maxX - inset)
        if abs(tx - c.pos.x) > 800 { tx = c.pos.x.clamped(s.minX + inset, s.maxX - inset) }
        c.flyTarget = Vec2(tx, s.y)
        endSocial(c)
        // Down, then up and away. (Startled: no time for that.)
        guard awayFrom != nil || !c.isGrounded else {
            c.facing = tx > c.pos.x ? 1 : -1
            c.set(.crouch, duration: 0.14)
            return
        }
        takeOff(c, toward: tx)
    }

    private func takeOff(_ c: Creature, toward tx: Double) {
        c.groundOwner = nil
        c.vel = Vec2(c.facing * 40, 220)
        c.facing = tx > c.pos.x ? 1 : -1
        c.set(.fly, duration: 7)
        emit(.tookOff(c.id))
    }

    private func updateFlight(_ c: Creature, _ dt: Double) {
        guard let target = c.flyTarget else { c.set(.airborne); return }
        let aim = target + Vec2(0, 34)       // arrive from just above, then drop on
        let to = aim - c.pos
        let dist = to.length
        let speed = min(flySpeed, dist * 2.5 + 30)
        var desired = dist > 0.1 ? to * (speed / dist) : .zero
        desired.y += sin(clock * 7 + Double(c.id)) * 45  // fluttery bob
        let k = min(1, 3.2 * dt)
        c.vel = c.vel + (desired - c.vel) * k
        var next = c.pos + c.vel * dt
        let (lo, hi) = wallsAhead(c, atY: next.y)
        next.x = next.x.clamped(lo, hi)
        if let scr = screen(containingX: next.x, y: next.y), next.y > highest(c, scr) { next.y = highest(c, scr) }
        c.pos = next
        if abs(c.vel.x) > 40 { c.facing = c.vel.x > 0 ? 1 : -1 }
        if dist < 16 || c.timer <= 0 {
            c.flyTarget = nil
            c.vel = Vec2(c.vel.x * 0.25, -60)
            c.set(.airborne)
        }
    }

    // MARK: Cursor startle & bumps

    private func checkStartle() {
        guard let cur = cursor, cursorSpeed > 2800 else { return }
        for c in creatures where c.isGrounded && !c.isAsleep && c.startleCooldown <= 0 && c.activity != .dizzy {
            let center = c.pos + Vec2(0, c.size.y * 0.4)
            guard (cur - center).length < 90 else { continue }
            c.startleCooldown = 6
            emit(.startled(c.id))
            endSocial(c)
            let away: Double = cur.x < c.pos.x ? 1 : -1
            if c.species.flies {
                c.facing = away
                startFlight(c, awayFrom: cur)
            } else {
                c.facing = away
                c.groundOwner = nil
                c.vel = Vec2(away * 200, 460)
                c.set(.airborne)
            }
        }
    }

    /// Two creatures walking into each other bounce apart.
    private func resolveBumps() {
        let movers = creatures.filter { [.walk, .run, .chase, .follow, .peek].contains($0.activity) && $0.isGrounded && $0.bumpCooldown <= 0 }
        guard movers.count > 1 else { return }
        for i in 0..<movers.count { for j in (i + 1)..<movers.count {
            let a = movers[i], b = movers[j]
            guard abs(a.pos.y - b.pos.y) < 3 else { continue }
            let dx = b.pos.x - a.pos.x
            guard abs(dx) < (a.size.x + b.size.x) * 0.2 else { continue }
            guard a.facing * dx > 0 && b.facing * -dx > 0 else { continue }  // heading toward each other
            if (a.social == .chaser && a.friendID == b.id) || (b.social == .chaser && b.friendID == a.id) { continue }
            // Most of the time they just squeeze past each other; sometimes they bonk.
            a.bumpCooldown = 2; b.bumpCooldown = 2
            guard rng.chance(bumpChance) else { continue }
            for (c, dir) in [(a, dx > 0 ? -1.0 : 1.0), (b, dx > 0 ? 1.0 : -1.0)] {
                endSocial(c)
                c.bumpCooldown = 4
                c.groundOwner = nil
                c.vel = Vec2(dir * 150, 340)
                c.set(.airborne)
            }
            emit(.bump(a.id, b.id))
        }}
    }

    // MARK: Queries

    /// Static surfaces plus the tops of other creatures' heads (so friends can stand on each other).
    func allSurfaces(excluding c: Creature) -> [Surface] {
        // A shelf only holds the Gremlet who put it up.
        var out = surfaces + shelfSurfaces.filter { $0.ownerID == World.shelfOwner(c.id) }
        if let j = c.job, let box = textBoxPerch(j, workerID: c.id) { out.append(box) }
        // (Sailing off for good: whoever just hopped off mustn't come down on it again.)
        if let deck = ferrySurface, ferry?.phase != .leaving || c.groundOwner == World.ferryOwner { out.append(deck) }
        if let cloud = liftSurface { out.append(cloud) }
        if !rails.isEmpty { out += cartSurfaces }
        // Mid-game of tag, runners leapfrog over heads instead of landing on them.
        let tagging = c.social == .runner || c.social == .chaser
        // (One on a head at a time.)
        let ridden = Set(creatures.lazy.filter { $0 !== c }.compactMap(\.groundOwner))
        for o in creatures where !tagging && o !== c && o.groundOwner != c.carrierOwnerID && !ridden.contains(o.carrierOwnerID)
            && World.carrierID(o.groundOwner) == nil && ![.airborne, .fly, .dragged].contains(o.activity) {
            let half = o.size.x * 0.17
            out.append(Surface(ownerID: o.carrierOwnerID, kind: .creature, y: o.pos.y + o.species.headTop,
                               minX: o.pos.x - half, maxX: o.pos.x + half))
        }
        return out
    }

    func supportingSurface(for c: Creature) -> Surface? {
        let candidates = allSurfaces(excluding: c).filter { abs($0.y - c.pos.y) <= 2 && $0.supports(x: c.pos.x) }
        return candidates.first { $0.ownerID == c.groundOwner } ?? candidates.max { $0.y < $1.y }
    }

    /// How much room there is over its head before the top of the screen.
    func roomAbove(_ c: Creature) -> Double {
        guard let scr = screen(containingX: c.pos.x, y: c.pos.y) else { return .infinity }
        return ceiling(scr) - c.pos.y - c.headHeight
    }

    /// The highest its feet can go on this screen: its whole frame below the usable area's top, or with a menu bar
    /// known, its head just under the very top of the screen (so it can stand on a window right up under the menu bar).
    func highest(_ c: Creature, _ scr: Rect) -> Double {
        let top = ceiling(scr)
        return top > scr.maxY ? max(scr.maxY - c.size.y, top - c.headHeight) : scr.maxY - c.size.y
    }

    /// The very top of a screen: the top of its menu bar where there is one (Gremlets can stand right up under it).
    func ceiling(_ scr: Rect) -> Double {
        guard let i = screens.firstIndex(of: scr), i < menuBars.count, let bar = menuBars[i] else { return scr.maxY }
        return scr.maxY + bar.height
    }

    func screen(containingX x: Double, y: Double) -> Rect? {
        screens.first { x >= $0.minX && x < $0.maxX && y >= $0.minY - 2 && y < $0.maxY }
            ?? screens.first { x >= $0.minX && x < $0.maxX }
    }

    /// Horizontal range a creature can move in at height y: its screen, extended across touching monitors.
    func horizontalLimits(for c: Creature, atY y: Double, inset: Bool = true) -> (Double, Double) {
        let half = inset ? c.size.x * 0.3 : 0
        guard let scr = screen(containingX: c.pos.x, y: y) ?? screens.first else { return (-.infinity, .infinity) }
        var lo = scr.minX, hi = scr.maxX
        var changed = true
        while changed {
            changed = false
            for s in screens where y >= s.minY - 2 && y < s.maxY {
                if abs(s.maxX - lo) < 1 && s.minX < lo { lo = s.minX; changed = true }
                if abs(s.minX - hi) < 1 && s.maxX > hi { hi = s.maxX; changed = true }
            }
        }
        // Full screen on the main screen: Gremlets on another screen (an iPad over Sidecar) don't wander onto it, and
        // those on it don't wander off.
        if compact, let main = screens.first {
            if c.pos.x >= main.maxX { lo = max(lo, main.maxX) } else if c.pos.x < main.minX { hi = min(hi, main.minX) } else { lo = max(lo, main.minX); hi = min(hi, main.maxX) }
        }
        // Full screen: a Gremlet in a bottom corner stays in it.
        if onFullScreen(c), let scr = screen(containingX: c.pos.x, y: y), abs(y - scr.minY) < 4 {
            if c.pos.x <= scr.minX + World.cornerZone + 1 { hi = min(hi, scr.minX + World.cornerZone) }
            else if c.pos.x >= scr.maxX - World.cornerZone - 1 { lo = max(lo, scr.maxX - World.cornerZone) }
        }
        // The doorway to the other screen, for a Gremlet that has decided to go through.
        if let d = door, let main = screens.first, y < main.maxY, c.doorChoice {
            if d > 0, abs(hi - main.maxX) < 1 { hi += World.doorDepth } else if d < 0, abs(lo - main.minX) < 1 { lo -= World.doorDepth }
        }
        return (lo + half, hi - half)
    }

    /// The walls for something in the air. One that was peeking round the screen's edge drifts back in from where it
    /// is, instead of jumping to the wall.
    func wallsAhead(_ c: Creature, atY y: Double) -> (Double, Double) {
        let (lo, hi) = horizontalLimits(for: c, atY: y)
        let reach = c.size.x * 0.4
        return (lo - c.pos.x < reach ? min(lo, c.pos.x) : lo, c.pos.x - hi < reach ? max(hi, c.pos.x) : hi)
    }

    // MARK: The doorway to another screen

    /// Nearing the doorway, a Gremlet decides once whether to go through (most think twice, so a screen doesn't
    /// empty itself; just-arrived ones turn back).
    func doorDecision(_ c: Creature) {
        guard let d = door, let main = screens.first else { return }
        let dist = d > 0 ? main.maxX - c.pos.x : c.pos.x - main.minX
        if dist > 160 { if !c.doorForced { c.doorDecided = false }; return }
        guard c.facing * d > 0, dist < 80, !c.doorDecided else { return }
        c.doorDecided = true
        c.doorChoice = canUseDoor(c) && clock - c.arrivedAt > 10 && rng.chance(0.3)
    }

    func canUseDoor(_ c: Creature) -> Bool {
        c.job == nil && c.expedition == nil && c.stair == nil && c.rail == nil && c.building == nil && c.play == nil
            && c.groveTask == nil && c.homeUntil == nil && !c.isAsleep && c.boost == nil && c.helping == nil
    }

    /// Gremlets that have walked (or flown) out through the doorway; the platform layer hands them to the other screen.
    public func creaturesPastDoor() -> [Creature] {
        guard let d = door, let main = screens.first else { return [] }
        return creatures.filter { c in
            let out = d > 0 ? c.pos.x - main.maxX : main.minX - c.pos.x
            // Heading out, not just arrived from there (arrivals start a little outside the edge, walking in).
            let outward = c.isGrounded || c.activity == .crouch ? c.facing * d > 0 : c.vel.x * d > 0
            return out > c.size.x * 0.35 && outward && c.activity != .dragged && clock - c.arrivedAt > 1.5
                && c.groundOwner != World.ferryOwner
        }
    }

    /// A Gremlet arriving from the other screen through the doorway: walking in along the floor, or mid-air at
    /// `yFrac` of the screen's height with the speed it left at.
    @discardableResult
    public func arriveThroughDoor(_ sp: SpeciesInfo, yFrac: Double, vx: Double, vy: Double, airborne: Bool) -> Creature? {
        guard let main = screens.first else { return nil }
        let d = door ?? 1
        let x = d > 0 ? main.maxX + sp.pointSize.x * 0.4 : main.minX - sp.pointSize.x * 0.4
        let y = airborne ? main.minY + yFrac.clamped(0, 1) * max(1, main.h - 80) : main.minY
        let c = spawn(sp, at: Vec2(x, y))
        c.facing = -d
        c.arrivedAt = clock
        c.doorDecided = true; c.doorChoice = false; c.doorForced = false
        if airborne {
            c.vel = Vec2(max(160, abs(vx)) * -d, vy)
            c.set(.airborne)
        } else {
            c.groundOwner = -1
            c.vel = .zero
            c.set(.walk, duration: 2.5 + rng.range(0, 1))
        }
        return c
    }

    /// `gremlet cross`: a free Gremlet (the nearest to the door, or `id`) heads out through the doorway.
    @discardableResult
    public func sendThroughDoor(preferring id: Int? = nil, express: Bool = true) -> Bool {
        guard let d = door, let main = screens.first else { return false }
        let edge = d > 0 ? main.maxX : main.minX
        // Anyone not in the middle of something that can't be dropped (asleep, napping in the house, gardening: they
        // all go when they're sent).
        let free = creatures.filter { c in
            c.job == nil && c.expedition == nil && c.stair == nil && c.rail == nil && c.building == nil && c.play == nil && c.boost == nil
                && c.helping == nil && c.climb == nil && c.activity != .dragged && World.carrierID(c.groundOwner) == nil && !c.mining
                && (c.isGrounded || c.homeUntil != nil)
        }
        let preferred = creature(id: id).flatMap { p in free.contains(where: { $0 === p }) ? p : nil }
        guard let c = preferred ?? free.min(by: { abs($0.pos.x - edge) < abs($1.pos.x - edge) }) else { return false }
        endSocial(c)
        c.mossTask = nil; c.groveTask = nil; c.snowmanTask = nil; c.carrying = nil
        c.homeUntil = nil; c.homeHouse = nil
        c.visitingID = nil; c.tendX = nil; c.targetX = nil
        // Express: down into the moss here, and up again by the hollow log at the doorway (no long walk).
        if express, let floor = builtSurfaces.first(where: { $0.kind == .floor && $0.ownerID == -1 }) {
            ecoEvents.append(.tunnelDive(c.pos, by: c.id))
            c.pos = Vec2(edge - d * 46, floor.y)
            c.prevPos = c.pos
            c.vel = .zero
            c.groundOwner = floor.ownerID
            ecoEvents.append(.tunnelPop(c.pos, by: c.id))
        }
        c.doorDecided = true; c.doorChoice = true; c.doorForced = true
        c.facing = d
        c.edgeDecisionMade = false
        c.set(.walk, duration: 60)
        return true
    }

    /// Launch velocity to land on `s` near x, arcing `apexExtra` above it.
    func ballistic(from p: Vec2, toX tx: Double, y: Double, apexExtra: Double = 40) -> Vec2 {
        let dh = y - p.y
        let apex = max(dh, 0) + apexExtra
        let vy = (2 * gravity * apex).squareRoot()
        let t = (vy + max(0, vy * vy - 2 * gravity * dh).squareRoot()) / gravity
        return Vec2((tx - p.x) / t, vy)
    }

    /// Picks a surface above the creature it can jump onto and returns the launch velocity, if any.
    func jumpTarget(for c: Creature) -> Vec2? {
        let maxH = maxJumpHeight * c.species.jumpPower
        let options = surfaces.filter { s in
            let dh = s.y - c.pos.y
            guard dh > 25, dh < maxH, s.width >= 40 else { return false }
            let tx = c.pos.x.clamped(s.minX + 16, s.maxX - 16)
            return abs(tx - c.pos.x) < maxJumpDistance
        }
        guard !options.isEmpty else { return nil }
        let s = options[Int.random(in: 0..<options.count, using: &rng)]
        let inset = min(60, s.width / 2 - 1)
        var tx = c.pos.x.clamped(s.minX + inset, s.maxX - inset)
        tx += rng.range(-20, 20)
        tx = tx.clamped(s.minX + 12, s.maxX - 12)
        if !compact, let x = clearSpot(for: c, on: s, near: tx), abs(x - c.pos.x) < maxJumpDistance { tx = x }   // not onto somebody's toes
        return ballistic(from: c.pos, toX: tx, y: s.y)
    }

    /// Starts a jump with a short crouch for anticipation.
    func launch(_ c: Creature, velocity: Vec2) {
        c.pendingLaunch = velocity
        c.flyTarget = nil
        c.set(.crouch, duration: 0.16)
    }
}
