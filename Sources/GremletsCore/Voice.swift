import Foundation

/// What a Gremlet says when you click it. Each kind has a voice of its own; on top of that they know whether you just
/// woke them, whether you keep clicking, and what the AI they're helping is up to. Never the same line twice in a row.
public struct Voice: Sendable {
    public enum Moment: Equatable, Sendable {
        /// Nothing special going on.
        case idle(hour: Int, days: Int)
        case woken
        /// Clicked again and again (3 or more in a few seconds).
        case pestered(Int)
        case working(ClaudeTool?, ai: String)
        case failed
        case done
        case needsYou(ai: String)
    }

    private var recent: [String] = []
    private var clicks: [Int: (count: Int, at: Double)] = [:]
    public init() {}

    /// Counts clicks in quick succession on one Gremlet.
    public mutating func click(_ id: Int, now: Double) -> Int {
        let last = clicks[id]
        let n = last.map { now - $0.at < 3.5 ? $0.count + 1 : 1 } ?? 1
        clicks[id] = (n, now)
        return n
    }

    public mutating func line(_ species: String, _ moment: Moment, roll: Double = Double.random(in: 0..<1)) -> String {
        let pool = Self.pool(species, moment, roll: roll)
        let fresh = pool.filter { !recent.contains($0) }
        let pick = (fresh.isEmpty ? pool.filter { $0 != recent.last } : fresh).randomElement() ?? pool.first ?? "Hello."
        recent.append(pick); if recent.count > 14 { recent.removeFirst() }
        return pick
    }

    static func pool(_ species: String, _ moment: Moment, roll: Double) -> [String] {
        switch moment {
        case .idle(let hour, let days):
            if roll < 0.12 {
                switch hour {
                case 5..<10: return ["Morning. The moss is still wet.", "You're up early. Or I'm up late.", "First one here gets the good leaf."]
                case 10..<17: return ["Good spot, this. Decent light.", "Busy day? Mine's mostly watering.", "I swept. You can't tell, but I swept."]
                case 17..<22: return ["Nice time of day, this.", "One more thing, then we stop. Yes?", "Lamps are lit. Carry on."]
                default: return ["It's very late. I won't tell anyone.", "The moss is asleep. Whisper.", "You should be in bed. So should I."]
                }
            }
            if roll < 0.2, days > 3 { return ["\(days) days together. I've been counting.", "Day \(days). Still my favourite desk.", "\(days) days in and you still say hi."] }
            return own[species] ?? ["Oh, it's you. Good.", "I was just about to do something.", "Hello up there."]
        case .woken: return woken
        case .pestered(let n):
            return n >= 7 ? ["Right. I'm unionising.", "That's it. I live in the moss now.", "You win. What do you want?"]
                : n >= 5 ? ["I have a job, you know.", "Is the mouse stuck?", "Seven more and you get nothing."]
                : ["Yes? Still here.", "Hello again.", "That tickles.", "You have my full attention."]
        case .working(let tool, let ai):
            switch tool {
            case .look?: return ["Shh. \(ai)'s reading, and so am I.", "Looking for the right bit. It's always the last place.", "Page nine. It's getting good."]
            case .build?: return ["\(ai) changes a line, I plant a flower. Fair deal.", "Careful, fresh edits. Don't step there.", "Digging in. Mind the soil."]
            case .run?: return ["Running it now. Fingers crossed. I have few.", "Hammering away. It's mostly for show.", "Let's see if it holds."]
            case .web?: return ["Sent a bird out for that one.", "\(ai)'s off looking on the web. I can see it from here.", "It's a big internet. Give it a minute."]
            case .spawn?: return ["We called in some help.", "More hands. Smaller hands.", "I'm in charge of the helpers. Nobody's told them."]
            case .plan?: return ["Writing the list. Then we do the list.", "Step one: make a list. Done already.", "It's a good plan. I did the borders."]
            default: return ["\(ai)'s thinking. I'm sowing while we wait.", "Thinking takes a while. So do flowers.", "Quiet bit. I like the quiet bit."]
            }
        case .failed: return ["That one didn't work. Trying it another way.", "Bit of a crack there. We'll patch it.", "Oops. Not me, for once."]
        case .done: return ["All done. Come and have a look.", "Finished. The flowers were my idea.", "That's the lot. I'd like a berry."]
        case .needsYou(let ai): return ["\(ai) needs an answer from you.", "We're stuck until you say so.", "Your turn. I'll hold everything."]
        }
    }

    static let woken = ["I was awake. I was resting my face.", "Hm? What? Who's watering?", "I was having a lovely dream about soil.", "Five more minutes. Or an hour.", "Oh. It's you. All right then."]

    /// One line per kind: its id, then what it might say.
    public static let own: [String: [String]] = {
        var out: [String: [String]] = [:]
        for row in script.split(separator: "\n") {
            let p = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            out[p[0]] = Array(p.dropFirst())
        }
        return out
    }()

    private static let script = """
    alpocco|Hmmm. Hm hm hmmm. Sorry, was I humming?|Don't touch the hair. All right, once.|I'm warm on all sides. Ask me how.|This took no styling. I woke up like this.
    antlerstrider2|I can see over everything from up here.|Mind the antlers. They're older than you.|Thin legs. Excellent balance.|I don't walk. I stride.
    beaconbit|If you get lost, look for me.|Light's on. It's always on.|Somebody has to stay up.|I found three socks and a moth last night.
    bloomcore|Something fell out, and this grew in. Better, I think.|My heart needs watering on Tuesdays.|Listen close. No ticking. Just bees.|I used to have a purpose. Now I have petals.
    boilerbit|Hold on, I'm thinking. Hear the hiss?|Pressure's good. Mood's good.|Do not put a kettle on me. People ask.|If I whistle, it was a good idea.
    bonsaiback2|I'm the pot. The tree does the talking.|Slow down. The tree likes it slow.|My lantern's for night walks. You could come.|One leaf a week. That's plenty.
    bouldergolem2|Hm. Heavy day.|Bird says hello. I say it slower.|I sat down once. That was a century.|Strong. But careful. Both.
    bubbit|Is that cursor pointy? It looks pointy.|Gently. Gently! Thank you.|I've lasted this long by being nervous.|Not one pop. Not a single one.
    cairnling2|Two stones and a hat. That's all it takes.|My mushroom's a lamp. My lamp's a mushroom.|I've got a crystal in here somewhere. Ah. There.|Balanced. Don't breathe.
    calicat|You may stop there. No, keep going.|There was dust. I dealt with it.|This sunbeam's taken.|I meant to fall off that.
    canopywalker2|Gauge says fine. Gauge always says fine.|I leak a bit. The mushrooms like it.|Every patch on me has a story. Mostly rust.|Antenna's picking up birds again.
    capyzen|Mm. No rush.|Everything's fine. Even that.|A bird sat on me today. Good bird.|Have you tried just sitting?
    clovette|You found me! Now it's lucky.|Four leaves. Count them. I'll wait.|Hide and seek? I'm very good at being found.|Today's going to go your way. Trust me.
    dandelet|Rawr. That was my big one.|Careful, I shed when I'm happy.|Make a wish, but not on my tail.|King of this bit of grass.
    duskwing|Is it dusk yet? It feels like it should be dusk.|Wake me when it's dark. Oh, I'm up now.|I look better upside down.|Night shift. I mostly glide.
    emberglow|Everyone went to bed. I stayed.|Warm your hands, if you like.|I'm small, but I'm still going.|Got any marshmallows? Asking for me.
    flurrie|Sorry about the frost. I hopped there.|My ears are icicles. Don't laugh.|Cold nose. Warm everything else.|Is it hot in here? It's always hot in here.
    frostmote|You weren't supposed to see me painting.|I did a fern on the window. Nobody noticed.|Every one's different. That's the job.|Hush. The ice is thinking.
    glowmote|The sunset left without me. Its loss.|Am I too bright? I can do less.|I should go home. Tomorrow, maybe.|I only know one trick. It's this. Glowing.
    gumleaf|That's Your Fluffiness, if you don't mind.|You may approach. Mind the fluff.|His, hers, mine: all the leaves are mine.|We are napping shortly. Royally.
    inklet|Don't startle me. You know what happens.|That wasn't ink. All right, it was ink.|One day I'll be enormous. You'll be fine.|Eight arms and nothing to hold.
    ivybolt|Slowly, please. I've got leaves on.|I'm in here somewhere. Look for the eyes.|It took years to grow this coat.|If I stand still, birds move in.
    kindlet|I'm lit. Obviously.|Don't blow. I know you were thinking it.|I drip a bit when I'm pleased.|Bright idea? That's just my head.
    leaflet|First one off the branch. No regrets.|What's that? And that? And that?|I only came to have a look round.|Spring's wherever I'm standing.
    lilypip|Guess how high I can jump. Higher.|Ribbit. It's traditional.|I was going to sit still today. Then I didn't.|Got a pond? A big cup would do.
    listenling|Shh. Wren. Two gardens over.|I was built for the stars. I prefer robins.|I heard you before you clicked.|Your keyboard has a nice rhythm.
    loglet|Friend, not firewood. Just checking we're clear.|I'm sprouting! Look, just there.|Knock on me for luck. Softly.|I've got rings. That means experience.
    lookout2|All clear. Squirrel agrees.|I saw you coming an hour ago.|Two pairs of eyes. One pair wants acorns.|Something moved. It was you. Carry on.
    marimoss|I'm so happy I floated. Sorry.|Round is the best shape. I've tried it.|It's quiet at the bottom of the lake. It's nicer here.|Give me a little roll. I like it.
    mintwyrm|Fear me. Or have some tea.|I'm a dragon. It's a size thing.|That smell? Jasmine. You're welcome.|I guard this cup. It's a small hoard.
    mossfawn|It rained, so I've got mushrooms again.|Step softly. That's all I ask.|Don't eat those. They're attached.|I heard a twig. Was that you?
    mosswarden|I guarded a gate. Then the gate left. Flowers stayed.|None shall pass. Bees may pass.|Still at my post. The post has daisies.|I'll watch things. You rest.
    nestkeeper2|Shh. One's asleep in the tree.|My hands are full of bird.|Rusty joints, tidy nest.|They pay rent in songs.
    obelisk2|You are here. I'm quite sure.|I've pointed the way for ages. Nobody reads me.|This side's the sun. That side's a doodle.|I float now. It's easier on the base.
    orbwarden|Patrol lap nine thousand. Nothing to report.|Same loop, new vines.|I could go faster. I choose not to.|Sector clear. It's a small sector.
    pebblin|Don't lean. Nobody lean.|I balanced once and I'm not risking it.|Stacked, not stirred. Please, not stirred.|Steady. Steady. Hello.
    pomble|The leaf's for luck. Don't ask what happened last time.|Pom pom pom. That's my tummy.|I didn't hide your things. Check again.|Bet you a berry you click me again.
    pondhead|Rained in my head. Turned out lovely.|If I nod, the lily falls out.|There's a very small frog in here. I think.|Deep thoughts. About four inches.
    prismite|Turn me a bit. No, the other way. There.|I put a rainbow on your wall. You're welcome.|Shiny, yes. Also clever.|I can't help it. The sun starts it.
    puffcap|Don't make me laugh. You'll be covered.|Pff! Sorry. Spores.|I'm a fun... no. I promised I'd stop.|It's nice down here on the forest floor.
    puffcloud|I came down to see what you were doing. Carry on.|If I drizzle, I'm just touched.|I've been a rabbit, a ship and a sheep today.|Not a storm cloud. We've been over this.
    puffling|I'm basically an eagle.|This beak? I'll grow into it.|I've never flown. I'd be brilliant, though.|Fish? No? Your loss.
    rainlet|I was first. The whole storm was behind me.|Somebody had to go first. It was me.|Splash. That's how it's done.|The others are still catching up.
    rotorlet|Altitude: slightly above grass.|I can see everything. Well, that daisy.|Whirr. That means hello.|Low battery? Never. Low grass, please.
    rustle|I'm this tall. No, this tall.|I wasn't scared. I was standing up.|The tail's striped so you know it's mine.|You surprised me. I meant to do that.
    sakurin|I haven't landed yet. I'm still deciding.|One gust and I'm off. Not today, though.|Pink suits this place.|Everyone looks up in spring. I look down.
    seedcheek|Mmf. Mmhm. Mmf.|These are for later. It's not later yet.|I can fit one more. Watch.|Nothing in my cheeks. Why?
    shibun|You're here! You're here! You're here!|Is it walk? It feels like walk.|I'm not smiling. This is my face.|Best click of my day. So far.
    silkwing|Careful. Stained glass.|I flutter. It's not the same as flapping.|The light's good here. Stay a while.|I used to be a caterpillar. We don't discuss it.
    slumberbolt|Has it been a century? No? Night, then.|Moss thinks I'm a rock. I let it.|Booting. Booting. Never mind.|I'll get up when it matters.
    snipleaf|I could lift that window. I'm choosing not to.|Ten times my weight. Eleven on a good day.|Hand me something heavy.|I carried this leaf up here with one arm.
    sproutbolt|I lost an antenna and gained a tree. Good trade.|No signal. Lots of leaves.|I'm eighty percent gardener now.|My sapling grew. I checked twice.
    stridelet|Tiptoe. Somebody's napping.|Boing. Quietly.|I watch the edges. You watch the middle.|These legs? All spring.
    swirlby|I'm not late. I'm on the pretty road.|I started coming over when you opened the lid.|Home's right here. I brought it.|No hurry. It'll still be there.
    totemstack2|Top says hi. Middle's glowing. Bottom's tired.|We voted. We like you. Two to one.|The wings are painted. The dreams are real.|We're one Gremlet. Mostly.
    trundle|Beep beep. Mushroom on board.|No sudden stops. Doctor's orders. Mushroom's orders.|I brake for beetles.|Slow lane. It's scenic.
    turnipkin|I pulled myself up. Nobody helped.|I'm not soup. Nobody say soup.|I left the field and never looked back.|Good soil here. I'd know.
    whirlseed|Watch this. No, wait. Watch THIS.|I don't leave. I exit.|Find me something tall.|It's not falling if you spin.
    zipwing|Can't stop. Hi. Bye.|Did you see that? That was me.|I've been to the corner and back. Twice.|Big eyes. I saw you click before you did.
    """
}

extension World {
    /// It's saying something to you: turned your way, mouth going. Only when it has nothing better to do.
    public func talk(_ c: Creature, seconds: Double) {
        guard c.isGrounded, c.job == nil, !c.isAsleep, ![.dragged, .wake, .airborne].contains(c.activity) else { return }
        if let cur = cursor, abs(cur.x - c.pos.x) > 6 { c.facing = cur.x > c.pos.x ? 1 : -1 }
        c.idleVariant = "talk"
        c.set(.idle, duration: seconds)
        c.animTime = 0
    }
}
