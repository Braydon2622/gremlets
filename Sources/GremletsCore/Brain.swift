/// Utility-style decision making: when a creature finishes what it's doing, every candidate action
/// gets a score from the creature's needs (energy), its species (flies? sleepy? jumpy?) and its
/// surroundings (friends nearby, cursor nearby, windows above, screen edges), then one is picked by
/// weighted random choice. New behaviors are added by appending a `Choice`.
struct Brain {
    struct Choice {
        let name: String
        let weight: Double
        let start: () -> Void
    }

    static func decide(_ c: Creature, in world: World) {
        var choices: [Choice] = []
        let e = c.energy
        func add(_ name: String, _ w: Double, _ f: @escaping () -> Void) { if w > 0 { choices.append(Choice(name: name, weight: w, start: f)) } }

        // In front of what you're typing: out of the way first.
        if !World.isNotchOwner(c.groundOwner), let x = world.wayOutOfTyping(c) {
            c.targetX = nil; c.facing = x > c.pos.x ? 1 : -1; c.edgeDecisionMade = false
            c.set(.walk, duration: abs(x - c.pos.x) / max(20, c.species.walkSpeed) + 2)
            return
        }

        // You're typing fast: they keep quiet (sitting, or a slow tiptoe) until you pause.
        if world.hushed && !world.calm && c.job == nil && !World.isNotchOwner(c.groundOwner) {
            add("hushSit", 2.5) { c.idleVariant = world.rng.chance(0.5) ? "look" : "idle"; c.set(.idle, duration: world.rng.range(4, 8)) }
            // The garden's still theirs to look after: the quiet chores, on tiptoe.
            func quietly(_ name: String, _ w: Double, _ f: @escaping () -> Void) { if quietChores.contains(name) { add(name, w, f) } }
            world.mossChoices(for: c, add: quietly)
            world.sproutChoices(for: c, add: quietly)
            add("tiptoe", 0.6) { c.facing = world.rng.chance(0.5) ? 1 : -1; c.set(.walk, duration: world.rng.range(1, 2)) }
            pickAndStart(choices, world)
            return
        }
        // Focus mode: only quiet things. Mostly dozing, the odd stretch or slow amble.
        if world.calm {
            add("doze", 3.0) { c.set(.yawn, duration: c.animationLength(for: .yawn)) }
            add("idle", 1.0) { c.idleVariant = "idle"; c.set(.idle, duration: world.rng.range(3, 6)) }
            add("amble", 0.3) { c.facing = world.rng.chance(0.5) ? 1 : -1; c.set(.walk, duration: world.rng.range(1, 2)) }
            if world.canStartHobby(c) {
                add("hobby", 1.5) { if !world.startHobby(c, onWindow: false) { c.set(.idle, duration: 1) } }  // quiet work while you focus
            }
            pickAndStart(choices, world)
            return
        }

        // Sitting on a desktop icon: stay a while (it's tiny, so no wandering), look around, show off, then hop off.
        if world.iconUnder(c) != nil {
            add("sit", 3.0) { c.idleVariant = world.restPose(c); c.set(.idle, duration: world.rng.range(2.5, 5)) }
            add("special", 0.4) { world.startSpecial(c) }
            add("dance", 0.25) { world.startDance(c, invite: false) }
            add("hopOff", 0.35) { world.launch(c, velocity: Vec2(c.facing * 120, 420)) }
            pickAndStart(choices, world)
            return
        }

        c.campfire = false
        // In the middle of a game with a friend: wait for our turn.
        if c.play != nil { c.set(.idle, duration: 0.4); return }
        if let did = pickAndStart(fresher(reweighted(general(c, world), world), c), world) { c.lately = Array(([did] + c.lately).prefix(3)) }
    }

    /// Everything a free Gremlet might do next, here and now (also what the right-click menu offers: see Ask.swift).
    static func general(_ c: Creature, _ world: World) -> [Choice] {
        var choices: [Choice] = []
        let e = c.energy
        func add(_ name: String, _ w: Double, _ f: @escaping () -> Void) { if w > 0 { choices.append(Choice(name: name, weight: w, start: f)) } }
        world.groveChoices(for: c, add: add)
        world.playChoices(for: c, add: add)
        world.kiteChoices(for: c, add: add)
        world.expeditionChoices(for: c, add: add)
        world.boostChoices(for: c, add: add)
        world.mossChoices(for: c, add: add)
        world.sproutChoices(for: c, add: add)
        world.fireflyChoices(for: c, add: add)
        world.ecoChoices(for: c, add: add)
        world.snowChoices(for: c, add: add)
        world.notchChoices(for: c, add: add)
        world.cornerChoices(for: c, add: add)
        world.screenVisitChoices(for: c, add: add)
        world.zipChoices(for: c, add: add)
        world.ferryChoices(for: c, add: add)
        world.villageChoices(for: c, add: add)
        world.cartChoices(for: c, add: add)
        if World.isCartOwner(c.groundOwner) { return choices }
        if world.spectacle == nil, c.job == nil {
            if world.bridgeCandidate(for: c) != nil { add("bridge", 0.7) { world.startBridge(c) } }
            if let plan = world.stairCandidate(for: c) {
                // Stairs are the way up when a jump won't make it; now and then they build them anyway.
                let tooHigh = plan.to.y - plan.from.y > world.maxJumpHeight * c.species.jumpPower * 0.8
                add("stairs", tooHigh ? 0.9 : 0.25) { world.startStairs(c, plan) }
            }
            if let s = world.railCandidate(for: c) { add("rail", 0.5) { world.startRail(c, on: s) } }
            if let a = world.grappleTarget(for: c) { add("grapple", 0.3 * (0.3 + e)) { world.startGrapple(c, to: a) } }
            if let d = world.glideTarget(for: c) { add("glide", 0.45) { world.startGlide(c, direction: d) } }
        }

        // --- Solo
        add("idle", 1.0) {
            c.idleVariant = world.restPose(c)
            c.set(.idle, duration: c.idleVariant == "sit" ? world.rng.range(3, 7) : world.rng.range(1.2, 3.5))
        }
        add("walk", 1.3 * (0.4 + e)) {
            c.facing = world.rng.chance(0.5) ? 1 : -1
            c.edgeDecisionMade = false
            c.set(.walk, duration: world.rng.range(1.5, 4.5))
        }
        // (Not right up under the menu bar: there's no room to bounce.)
        let roomy = world.roomAbove(c) > 60
        if roomy, let s = world.supportingSurface(for: c), s.kind == .windowTop {
            add("bounceOnWindow", 0.3 * (0.4 + e)) { c.bounces = Int(world.rng.range(2, 4.99)); world.launch(c, velocity: Vec2(0, (2 * world.gravity * 60 * c.species.jumpPower).squareRoot())) }
        }
        if roomy { add("hop", 0.3 * e) {
            let h = world.rng.range(30, 60) * c.species.jumpPower
            world.launch(c, velocity: Vec2(c.facing * world.rng.range(40, 110), (2 * world.gravity * h).squareRoot()))
        } }
        if let target = world.jumpTarget(for: c) {
            add("jumpUp", 1.1 * (0.3 + e)) { world.launch(c, velocity: target) }
        }
        if c.species.flies {
            add("fly", 0.8 * (0.3 + e)) { world.startFlight(c) }
        }
        add("special", 0.3 * (0.3 + e)) { world.startSpecial(c) }
        if let icon = world.iconToVisit(for: c) {
            add("icon", 0.25) { world.startIconVisit(c, icon) }
        }
        if let x = world.flowerToTend(for: c) {
            add("tend", 0.3) { world.startTending(c, x: x) }
        }
        if let busy = world.workerToVisit(from: c) {
            add("visit", 0.7) { world.startVisit(c, busy) }
        }
        if world.canStartHobby(c) {
            add("hobby", 0.5) { if !world.startHobby(c) { c.set(.idle, duration: 1) } }
        }
        add("dance", 0.1 * e) { world.startDance(c) }
        if c.energy < 0.55 {
            add("sleep", (0.55 - e) * 6 * c.species.sleepiness) { c.set(.yawn, duration: c.animationLength(for: .yawn)) }
        }
        if let (lo, hi) = Optional(world.horizontalLimits(for: c, atY: c.pos.y + 1, inset: false)),
           min(c.pos.x - lo, hi - c.pos.x) < 500, (c.groundOwner ?? 0) < 0 {
            add("peek", 0.18) { if !world.startPeek(c) { c.set(.idle, duration: 1) } }
        }

        // --- Cursor
        if let cur = world.cursor, abs(cur.y - c.pos.y) < 220 {
            let dx = abs(cur.x - c.pos.x)
            if dx > 40 && dx < 700 {
                add("chase", (0.4 + c.bond * 0.4) * e) {
                    c.targetX = cur.x
                    c.facing = cur.x > c.pos.x ? 1 : -1
                    c.set(.alert, duration: max(0.3, c.animationLength(for: .alert)))
                    world.emit(.alert(c.id))
                }
            }
            if dx < 240 {
                add("waveAtCursor", 0.5 + c.bond * 1.2) {
                    c.facing = cur.x > c.pos.x ? 1 : -1
                    c.set(.wave, duration: 1.3)
                }
            }
        }

        // --- Friends
        let friends = world.nearbyFriends(of: c)
        if !friends.isEmpty {
            let pick = { friends[Int.random(in: 0..<friends.count, using: &world.rng)] }
            let awake = friends.filter { !$0.isAsleep && $0.activity != .dizzy }
            if let dancer = friends.first(where: { $0.activity == .dance }) {
                add("joinDance", 1.4) {
                    c.facing = dancer.pos.x > c.pos.x ? 1 : -1
                    world.startDance(c, duration: max(1.5, dancer.timer), invite: false)
                }
            }
            if let f = awake.first(where: { world.clock - (c.lastGreet[$0.id] ?? -999) > 90 }) {
                add("greet", 1.2) { world.startGreet(c, f) }
            }
            if !awake.isEmpty {
                add("tag", 0.55 * e) {
                    let f = world.pickFriend(of: c, awake)
                    if world.isFree(f), [.idle, .walk, .follow, .wave].contains(f.activity) { world.startTag(c, f) } else { world.startFollow(c, f) }
                }
                add("follow", 0.4) { world.startFollow(c, world.pickFriend(of: c, awake)) }
            }
            if c.energy < 0.75, let sleeper = friends.filter({ $0.activity == .sleep }).max(by: { world.friendship(c, $0) < world.friendship(c, $1) }) {
                add("napTogether", 1.6) { world.startNap(c, sleeper) }
            }
            // Stand on a friend's head (only on someone who isn't already carrying or riding).
            let canStack = World.carrierID(c.groundOwner) == nil && !world.creatures.contains { $0.groundOwner == c.carrierOwnerID }
            if canStack {
                let bases = friends.filter { f in
                    [.idle, .sleep].contains(f.activity) && World.carrierID(f.groundOwner) == nil
                        && !world.creatures.contains { $0.groundOwner == f.carrierOwnerID } && abs(f.pos.x - c.pos.x) < 260
                }
                if !bases.isEmpty {
                    add("stack", 0.18 * (0.3 + e)) { world.startStack(c, bases[Int.random(in: 0..<bases.count, using: &world.rng)]) }
                }
            }
            _ = pick
        }

        // Once Claude's quiet they get on with their own things; after dark they settle down.
        if world.claudeResting {
            if let s = world.supportingSurface(for: c), s.kind != .floor {
                // Up on a platform already: settle in and watch the screen for a good while.
                add("chill", world.isNight ? 2.0 : 0.5) { c.idleVariant = world.restPose(c); c.set(.idle, duration: world.isNight ? world.rng.range(8, 20) : world.rng.range(6, 12)) }
            }
        }
        world.pantryChoices(for: c, add: add)
        world.nestChoices(for: c, add: add)
        world.homesteadChoices(for: c, add: add)
        world.patchChoices(for: c, add: add)
        world.lanternChoices(for: c, add: add)
        world.seasonChoices(for: c, add: add)
        world.skyChoices(for: c, add: add)
        return choices
    }

    static let popUps: Set<String> = ["diveInLeaves", "blowPuff"]
    static let quietChores: Set<String> = ["plantMoss", "tendMoss", "waterMoss", "waterGrass", "waterSprout", "trimMoss", "trimGrass"]
    static let gardening: Set<String> = ["plantMoss", "tendMoss", "tend", "buildPad", "climbVine", "trimMoss", "waterMoss", "waterGrass", "mowGrass", "trimGrass", "pruneMoss", "mowMoss", "waterTree", "pruneTree", "shakeTree", "plantFar",
                                         "waterSprout", "tendPatch", "fetchWater"]
    static let lively: Set<String> = ["walk", "hop", "chase", "tag", "follow", "stairs", "rail", "grapple", "glide", "bridge", "boost",
                                      "treasure", "summit", "kite", "zip", "dance", "joinDance", "fly", "special", "icon", "peek",
                                      "hobby", "visit", "toss", "catch", "highFive", "stack", "greet", "board", "bounce"]
    static let errands: Set<String> = ["dockHop", "dockVisit", "meetCritter", "widgetMoss", "chaseFirefly", "plantFar", "visitFriend"]
    static let restful: Set<String> = ["idle", "sleep", "napTogether", "goHome", "sitInTree", "climbTree", "jumpUp", "soak", "campfire",
                                       "chill", "drink", "notchNap"]

    static let leaping: Set<String> = ["jumpUp", "bounceOnWindow", "climbTree", "cornerPerch", "slideDown"]
    static let dancing: Set<String> = ["dance", "joinDance", "bounce", "hop"]

    static func reweighted(_ choices: [Choice], _ world: World) -> [Choice] {
        paced(claudeRhythm(choices, world), world)
    }

    /// They match your pace on the Mac (on top of Claude's rhythm).
    static func paced(_ choices: [Choice], _ world: World) -> [Choice] {
        guard let pace = world.pace else { return choices }
        return choices.map { ch in
            let n = ch.name
            let k: Double
            // Always working (Braydon, Dec 15): whatever you're doing, tending the plants and grass stays their main
            // job; what you're doing only changes the mood around it.
            switch pace {
            case .busy:
                k = gardening.contains(n) ? 5.0 : errands.contains(n) ? 1.6 : (n == "idle" || n == "chill") ? 0.3
                    : (n == "sleep" || n == "goHome" || n == "notchNap" || n == "napTogether") ? 0.15 : 1.0
            case .music:
                k = dancing.contains(n) ? 4.0 : gardening.contains(n) ? 3.0 : lively.contains(n) ? 1.5 : restful.contains(n) ? 0.4 : 1.0
            case .watching:
                k = gardening.contains(n) ? 3.0 : (n == "idle" || n == "chill" || n == "campfire") ? 1.5 : lively.contains(n) ? 0.5 : 1.0
            case .play:
                k = gardening.contains(n) ? 3.0 : lively.contains(n) ? 2.0 : errands.contains(n) ? 1.6 : 1.0
            case .away:
                k = gardening.contains(n) ? 4.0 : errands.contains(n) ? 1.5 : restful.contains(n) ? 0.6 : lively.contains(n) ? 0.4 : 1.0
            }
            return Choice(name: n, weight: ch.weight * k, start: ch.start)
        }
    }

    static func claudeRhythm(_ choices: [Choice], _ world: World) -> [Choice] {
        // Claude's quiet, or not on this Mac: their own busy day. Lots of gardening, errands and play; a nap now and then.
        // (With you at work beside them the play is quieter: less leaping about, which also keeps the CPU down.)
        if (world.ownDay || world.claudeResting) && !world.claudeWorking {
            let own = world.ownDay
            return choices.map { ch in
                let k: Double
                if world.isNight { k = restful.contains(ch.name) ? 1.6 : lively.contains(ch.name) ? (own ? 0.6 : 0.35) : 1.0 }
                else if gardening.contains(ch.name) || (own && errands.contains(ch.name)) { k = 3.2 }
                else if errands.contains(ch.name) { k = 0.9 }
                else if lively.contains(ch.name) { k = own ? 1.4 : (ch.name == "fly" || ch.name == "glide") ? 0.1 : 0.2 }
                else if !own, leaping.contains(ch.name) { k = 0.25 }
                else if ch.name == "sleep" || ch.name == "goHome" || ch.name == "notchNap" { k = 0.35 }
                else if ch.name == "idle" || ch.name == "chill" { k = 0.5 }
                else { k = 1.0 }
                return Choice(name: ch.name, weight: ch.weight * k, start: ch.start)
            }
        }
        if world.claudeWorking {
            // Busy while Claude works: lots of gardening, less standing about.
            return choices.map { ch in
                let k = gardening.contains(ch.name) ? 4.0 : (ch.name == "sleep" || ch.name == "goHome" ? 0.4 : (ch.name == "idle" ? 0.5 : 1.0))
                return Choice(name: ch.name, weight: ch.weight * k, start: ch.start)
            }
        }
        return choices
    }

    /// What they leave out when motion's reduced.
    static let wild: Set<String> = ["zip", "toss", "catch", "grapple", "glide", "rail", "bounce", "bounceOnWindow", "stack", "kite"]

    /// What it's just done is less tempting for a while (the garden much less so: that stays their main job).
    static func fresher(_ choices: [Choice], _ c: Creature) -> [Choice] {
        choices.map { ch in
            guard let i = c.lately.firstIndex(of: ch.name) else { return ch }
            let k = [0.25, 0.5, 0.75][i]
            return Choice(name: ch.name, weight: ch.weight * (gardening.contains(ch.name) ? max(0.7, k) : k), start: ch.start)
        }
    }

    /// Returns the name of what it picked.
    @discardableResult
    static func pickAndStart(_ all: [Choice], _ world: World) -> String? {
        let quiet = world.gentle ? all.filter { !wild.contains($0.name) } : all
        let choices = quiet.isEmpty ? all : quiet
        let total = choices.reduce(0) { $0 + $1.weight }
        var roll = world.rng.range(0, total)
        for choice in choices {
            roll -= choice.weight
            if roll <= 0 { choice.start(); return choice.name }
        }
        choices.last?.start()
        return choices.last?.name
    }
}

extension World {
    /// How it rests: sitting on the edge with its feet kicking (mostly up on a window or a branch), looking about,
    /// or just standing.
    func restPose(_ c: Creature) -> String {
        let up = supportingSurface(for: c).map { $0.kind != .floor && $0.kind != .creature } ?? false
        let roll = rng.range(0, 1)
        return roll < (up ? 0.5 : 0.2) ? "sit" : roll < 0.75 ? "look" : "idle"
    }
}
