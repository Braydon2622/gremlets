/// What a creature is doing right now. Each activity has its own update rule in `World`,
/// and `Brain` picks the next one when the current activity runs out.
public enum Activity: Equatable, Sendable {
    case idle
    case walk
    case chase        // walking toward the cursor
    case crouch       // jump anticipation; launches when the timer ends
    case airborne     // jumping, falling or thrown
    case land         // squash after landing
    case sleep
    case react        // happy reaction to a click
    case pet          // blissful wiggle while being petted
    case yawn         // big stretch before falling asleep
    case wake         // startled wake-up, then rubs its eyes
    case dizzy        // seeing stars after a hard landing
    case alert        // "!" before chasing the cursor
    case dragged
    case fly          // winged flight to another surface
    case special      // the species' signature move
    case dance
    case wave         // greeting a friend or the cursor
    case run          // playing tag (chasing or fleeing)
    case follow       // walking to / after a friend (greet, follow, nap together)
    case peek         // sneaking to a screen edge to peek around it
    case float        // riding a balloon up to (or down from) a shelf on a window
    case work         // gardening / painting / building / knitting (pose in `workPose`)
}

enum SocialMode { case none, greet, follow, nap, chaser, runner }

public final class Creature {
    public let id: Int
    public let species: SpeciesInfo

    /// Bottom-centre of the sprite (the feet), global y-up points.
    public var pos: Vec2
    public var vel: Vec2 = .zero
    /// +1 = facing right, -1 = facing left. Sprites are drawn facing right.
    public var facing: Double = 1

    public internal(set) var activity: Activity = .airborne
    /// Seconds left in the current activity.
    public internal(set) var timer: Double = 0
    /// Seconds since the current animation started.
    public internal(set) var animTime: Double = 0
    /// `ownerID` of the surface we're standing on (nil while airborne/dragged).
    public internal(set) var groundOwner: Int?
    /// 1 = rested, 0 = exhausted. Drains while awake, refills while asleep.
    public internal(set) var energy: Double = 1

    var pendingLaunch: Vec2 = .zero
    var targetX: Double?
    /// Heading to a grove plant to do something there.
    var groveTask: GroveVisit?
    /// Sitting by the lanternbloom after dark.
    public internal(set) var campfire = false
    /// Floating down from somewhere high on a big leaf.
    public internal(set) var gliding = false
    /// Two-Gremlet play (toss, catch, high five) in progress.
    var play: PlayState?
    /// Building a bridge (its id) and when the next block goes down.
    var building: Int?
    var buildTimer = 0.0
    /// Building a staircase, or laying a rail (their ids).
    var stair: Int?
    /// Called out of the house by the pointer: it waves as it comes out.
    var wavesOnWaking = false
    /// Riding the basket lift under the hanging home's porch.
    var basketRide = false
    public var inBasket: Bool { basketRide && activity == .float }
    /// Carrying a can of rainwater from the barrel (the next watering does the moss twice the good).
    var hasRainwater = false
    var rail: Int?
    /// Blocks carried over its head while it climbs on its own staircase.
    public internal(set) var blocksInHand = 0
    /// Out on an expedition (see Expedition.swift), and sliding down a zipline.
    public internal(set) var expedition: Expedition?
    public internal(set) var zip: ZipRide?
    public var isZipping: Bool { zip != nil && activity == .float }
    /// The doorway to another screen: decided whether to go through, and which way it went; `doorForced` is a
    /// Gremlet that was sent. `arrivedAt` is when it last came in from the other screen.
    var doorDecided = false
    var doorChoice = false
    var doorForced = false
    var arrivedAt = -100.0
    /// A boost: the climber's plan, or (for the helper) the climber it's lifting.
    public internal(set) var boost: Boost?
    public internal(set) var helping: Int?
    /// A little sign held over its head (battery low, no signal) and until when.
    public internal(set) var sign: HeldSign?
    /// Something to do with the moss (plant, tend, climb, build a pad), and a climb in progress.
    var mossTask: MossTask? { didSet { if mossTask == nil { mowing = false } } }
    /// Something carried overhead on the way to a job: "sprout" (a tuft of moss to plant), "can" (the watering can).
    public internal(set) var carrying: String?
    /// Carrying a lantern home after a Claude session ended (until then).
    var lanternUntil: Double?
    /// Off home after a session (the next decision takes it there).
    var headingHome = false
    /// Just woke up in the hanging house on a morning: floats down under a leaf next.
    var driftDown = false
    /// Mowing the moss along a window top (clippings fly behind it).
    public internal(set) var mowing = false
    /// Bounces left in a run of hops on a window top.
    var bounces = 0
    /// The snow-Gremlet it's helping to build (see Weather.swift).
    var snowmanTask: Int?
    /// When it came over from the linked screen on the sky ferry (it gets off here rather than riding straight back).
    var cameByFerry: Double?
    var climb: VineClimb?
    public var isClimbing: Bool { (climb != nil || treeSwing != nil || treePerch != nil) && activity == .float }
    /// Riding the rope swing under a project's tree (TreePlay.swift).
    var treeSwing: TreeSwing?
    /// Up in a tree, or on the way there or back (TreePerch.swift).
    var treePerch: TreePerch?
    /// Busy at a tree: drawn in front of its leaves.
    public var isAtTree: Bool { if isSwinging || isPerched { return true }; if let t = mossTask, t.acting, case .tree = t.kind { return true }; return false }
    public var isSwinging: Bool { treeSwing != nil && activity == .float }
    var signUntil = 0.0
    /// Reeling in on a grappling hook toward this point.
    public internal(set) var grapple: Vec2?
    var grappleTime = 0.0
    /// Asleep inside a village house until this time (hidden from view; pops back out after).
    public internal(set) var homeUntil: Double?
    public internal(set) var homeHouse: Int?
    /// Down the mine (the "home" it's in is the mine).
    public internal(set) var mining = false
    var petAmount: Double = 0
    var edgeDecisionMade = false
    /// How often it was turned back in a row on the way to something, and when last.
    var refusals = 0, refusedAt = -10.0
    /// When it last stepped aside to give a friend some room.
    var steppedAsideAt = -10.0, asideX: Double?
    var grabOffset: Vec2 = .zero
    /// How it hangs and leans (see Handling.swift): radians, anticlockwise, on top of any somersault.
    public internal(set) var tilt = 0.0
    var tiltSpeed = 0.0, heldX = 0.0, heldSpeed = 0.0, heldTurnX = 0.0
    var tumble: Tumble?
    public var isTumbling: Bool { tumble != nil }
    public var lean: Double { tilt + (tumble?.angle ?? 0) }
    /// Where you've got hold of it, from its feet, and when you picked it up.
    public var grip: Vec2 { grabOffset * -1 }
    public internal(set) var pickedUpAt = -10.0
    /// Noticing the pointer resting on it (counts down), and how far a rub has got.
    static let perkTime = 0.7
    var perk = 0.0, perkedAt = -10.0, hoverTime = 0.0, awayTime = 0.0, rubbedAt = -10.0, soothedAt = -10.0
    /// Seconds since it perked up, while it still is.
    public var perkAge: Double? { perk > 0 && activity == .idle ? Creature.perkTime - perk : nil }
    /// How long the pointer's been on its other side, and when it last turned to it.
    var glance = 0.0, glancedAt = -10.0
    /// The last few things it chose to do, newest first: it goes for something else more often than not.
    var lately: [String] = []
    /// Idle has variants ("idle", "look") so standing around doesn't look looped.
    /// It holds for the rest it was chosen for: the next one starts out just standing, unless a pose is picked again
    /// (a clap or a sit used to turn up again in the middle of the next errand).
    var idleVariant = "idle" { didSet { variantPicked = true } }
    private var variantPicked = false
    var prevPos: Vec2 = .zero
    var friendID: Int?
    var social: SocialMode = .none
    var flyTarget: Vec2?
    var peekX: Double?
    var lastGreet: [Int: Double] = [:]
    var bumpCooldown = 0.0
    var startleCooldown = 0.0
    var tagImmunity = 0.0
    /// In a game of tag with its back to the wall, watching the chaser come.
    var cornered = false
    var beatTimer = 0.0
    var animSpeed = 1.0
    /// The Claude-buddy job this Gremlet is on, if any (see Work.swift).
    public internal(set) var job: Job?
    /// The pose it's working in right now ("water", "dig"…), nil when it isn't working.
    public var workingPose: String? { activity == .work ? workPose : nil }
    /// Which animation plays while working ("crouch" = tending, "look", "pet" = happy wiggle, "sleep" = dozing).
    var workPose = "crouch" { didSet { if workPose != oldValue && activity == .work { animTime = 0 } } }
    /// How fast it's going right now, which way, and when it last took a step (see World.gait).
    var gaitSpeed = 0.0, gaitFacing = 0.0, gaitAt = -10.0
    /// The speed its walk cycle was drawn for, so its feet don't slide.
    var strideSpeed: Double { max(40, species.walkSpeed) }
    /// When it last came down, and how hard (for the springy landing).
    public internal(set) var landedAt = -10.0
    public internal(set) var landedHard = 0.0
    /// Pokes in quick succession (five in a row while gardening digs up a mystery seed).
    var pokeStreak = 0
    var lastPoke = -10.0
    var lastSnap = -100.0
    /// Going to water a planted flower at this x.
    var tendX: Double?
    /// Watching a friend work (their id) and until when.
    var visitingID: Int?
    var visitUntil = 0.0
    /// No new hobby before this (world clock): a breather after finishing one.
    var hobbyRestUntil = 0.0
    /// What it's floating with (balloon, bubble, dandelion, umbrella, leaf), for the platform layer to draw.
    public internal(set) var ride: Ride = .dandelion
    /// Where a balloon ride is headed.
    public internal(set) var floatTarget: Vec2?
    /// Dozing next to its project because you stepped away.
    public var isDozingAtWork: Bool { activity == .work && workPose == "sleep" }
    /// 0...1: how close this Gremlet is to you (see `Bond`).
    public internal(set) var bond = 0.0

    /// Surface owner id used when another creature stands on this one's head.
    var carrierOwnerID: Int { World.creatureOwner(id) }

    init(id: Int, species: SpeciesInfo, pos: Vec2) {
        self.id = id; self.species = species; self.pos = pos
    }

    public var size: Vec2 { species.pointSize }
    /// How far up from its feet it actually reaches (the art sits at the bottom of a roomier frame).
    public var headHeight: Double { size.y * 0.38 }
    /// How far in front of it the tool in its hand works (where the can pours, the trowel digs, the shears snip).
    var reach: Double { size.x * 0.4 }
    /// Sitting in a curled leaf as it rocks down.
    public var isLeafRiding: Bool { activity == .float && ride == .leaf && !isZipping && !isClimbing && !inBasket }
    public var isGrounded: Bool { groundOwner != nil && ![.airborne, .dragged, .fly, .float].contains(activity) }
    public var isAsleep: Bool { activity == .sleep || activity == .yawn }

    /// Name of the animation that matches the current activity.
    public var animationName: String {
        switch activity {
        case .idle where petAmount > World.petBliss: return "pet"
        case .idle: return idleVariant
        case .walk, .chase: return carrying != nil && !["lantern"].contains(carrying!) ? "carry" : "walk"
        case .crouch: return "crouch"
        case .land: return "land"
        case .airborne where gliding: return "hang"
        case .airborne: return vel.y > -600 ? "jump" : "fall" // only real drops get the panic face
        case .sleep: return "sleep"
        case .react: return "react"
        case .pet: return "pet"
        case .yawn: return "yawn"
        case .wake: return "wake"
        case .dizzy: return "dizzy"
        case .alert: return "alert"
        case .dragged: return "drag"
        case .fly: return "fly"
        case .special: return "special"
        case .dance: return "dance"
        case .wave: return "wave"
        case .run: return cornered ? "look" : "run"
        case .follow: return gaitSpeed > 0 ? "walk" : "idle"   // caught up: it waits, it doesn't march on the spot
        case .peek: return "walk"
        case .float where treePerch != nil: return perchPose
        case .float: return isLeafRiding || isSwinging ? "sit" : "hang"       // sat in the curled leaf, or both hands on a stem or the vine
        case .work: return workPose
        }
    }

    /// One-shot animations play once and hold their last frame; everything else loops.
    var animationLoops: Bool {
        if activity == .work { return workPose != "crouch" && workPose != "react" }
        return ![.yawn, .wake, .react, .land, .alert, .crouch, .special].contains(activity)
    }

    public var currentFrame: Int { species.frame(animationName, at: animTime, loop: animationLoops) }

    /// Axis-aligned bounds of the sprite in global points.
    public var bounds: Rect { Rect(x: pos.x - size.x / 2, y: pos.y, w: size.x, h: size.y) }

    /// Per-pixel hit test against the current frame's alpha mask, with 1px of slack so tiny sprites are easy to grab.
    public func hitTest(_ p: Vec2) -> Bool {
        guard bounds.contains(p) else { return false }
        let fw = species.frameWidth, fh = species.frameHeight
        var col = Int((p.x - bounds.minX) / species.scale)
        let row = Int((bounds.maxY - p.y) / species.scale)
        if facing < 0 { col = fw - 1 - col }
        let frame = currentFrame
        guard frame < species.masks.count else { return true }
        let mask = species.masks[frame]
        for dy in -1...1 { for dx in -1...1 {
            let c = col + dx, r = row + dy
            if c >= 0, c < fw, r >= 0, r < fh, mask[r * fw + c] { return true }
        }}
        return false
    }

    /// Length of the animation that goes with an activity, so one-shot activities last exactly one play-through.
    func animationLength(for a: Activity) -> Double {
        let saved = activity
        activity = a
        defer { activity = saved }
        return species.animation(animationName).totalDuration
    }

    func set(_ a: Activity, duration: Double = 0) {
        if a == .idle, !variantPicked { idleVariant = "idle" }
        variantPicked = false
        if a != activity { animTime = 0 }
        if a != .float { treeSwing = nil; treePerch = nil }
        activity = a
        timer = duration
    }
}
