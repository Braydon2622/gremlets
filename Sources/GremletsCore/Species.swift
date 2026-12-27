/// Animation data for one species, decoupled from any image type.
/// The platform layer keeps the actual bitmaps; the engine only needs timing and alpha masks (for hit testing).
public struct SpeciesInfo: Sendable {
    public struct Animation: Sendable {
        public var frames: [Int]
        public var durations: [Double] // seconds per frame
        public var totalDuration: Double { durations.reduce(0, +) }
        public init(frames: [Int], durations: [Double]) { self.frames = frames; self.durations = durations }
    }

    public var id: String
    public var name: String
    public var element: String
    public var frameWidth: Int
    public var frameHeight: Int
    /// On-screen points per sprite pixel.
    public var scale: Double
    public var animations: [String: Animation]
    /// Per-frame opaque-pixel masks, row-major from the top-left. Used for per-pixel click hit testing.
    public var masks: [[Bool]]
    public var walkSpeed: Double
    public var jumpPower: Double
    public var sleepiness: Double
    public var blurb: String
    public var family: String
    /// Winged species can take off and fly between surfaces.
    public var flies: Bool
    /// Signature move effect name ("fire", "notes", "steam", ...), shown by the renderer.
    public var special: String
    /// Height of the solid top of the head above the feet, in points (where a friend can stand).
    public let headTop: Double
    /// Height of its raised hands above the feet while it hangs from something, in points (the head's top if the art
    /// doesn't say).
    public var handTop: Double

    public init(id: String, name: String, element: String, frameWidth: Int, frameHeight: Int, scale: Double,
                animations: [String: Animation], masks: [[Bool]],
                walkSpeed: Double = 70, jumpPower: Double = 1, sleepiness: Double = 1, blurb: String = "",
                family: String = "", flies: Bool = false, special: String = "sparkle") {
        self.id = id; self.name = name; self.element = element; self.blurb = blurb
        self.frameWidth = frameWidth; self.frameHeight = frameHeight; self.scale = scale
        self.animations = animations; self.masks = masks
        self.walkSpeed = walkSpeed; self.jumpPower = jumpPower; self.sleepiness = sleepiness
        self.family = family; self.flies = flies; self.special = special
        // First row (from the top) of the idle frame that is solidly filled across a quarter of its width.
        var top = Double(frameHeight) * 0.6
        if let idle = animations["idle"]?.frames.first, idle < masks.count {
            let m = masks[idle]
            for row in 0..<frameHeight {
                let filled = (0..<frameWidth).filter { m[row * frameWidth + $0] }.count
                if filled >= frameWidth / 4 { top = Double(frameHeight - row); break }
            }
        }
        headTop = top * scale
        handTop = top * scale
    }

    public var pointSize: Vec2 { Vec2(Double(frameWidth) * scale, Double(frameHeight) * scale) }

    /// Fallback chain so art packs can omit optional animations.
    static let fallbacks: [String: [String]] = [
        "land": ["react", "idle"], "react": ["idle"], "drag": ["fall", "jump", "idle"],
        "fall": ["jump", "idle"], "jump": ["fall", "idle"], "sleep": ["idle"], "walk": ["idle"],
        "look": ["idle"], "crouch": ["land", "idle"], "pet": ["react", "idle"], "yawn": ["sleep", "idle"],
        "wake": ["react", "idle"], "dizzy": ["land", "idle"], "alert": ["react", "idle"],
        "fly": ["jump", "idle"], "special": ["react", "idle"], "dance": ["react", "idle"], "wave": ["react", "idle"],
        "run": ["walk", "idle"],
        "hang": ["drag", "jump", "idle"], "sit": ["idle"], "think": ["look", "idle"], "water": ["crouch", "idle"],
        "dig": ["crouch", "idle"], "snip": ["crouch", "idle"], "tap": ["crouch", "idle"], "clap": ["pet", "react", "idle"],
        "cheer": ["react", "idle"],
        "read": ["sit", "idle"], "search": ["look", "idle"], "scope": ["look", "idle"], "note": ["sit", "idle"], "lounge": ["sit", "idle"],
        "stretch": ["yawn", "idle"], "bow": ["cheer", "react", "idle"], "sow": ["walk", "idle"], "oops": ["dizzy", "idle"], "talk": ["look", "idle"], "carry": ["walk", "idle"],
    ]

    public func animation(_ name: String) -> Animation {
        if let a = animations[name] { return a }
        for alt in Self.fallbacks[name] ?? [] { if let a = animations[alt] { return a } }
        return animations["idle"] ?? animations.values.first ?? Animation(frames: [0], durations: [1])
    }

    /// Frame index for an animation at time `t` (loops).
    public func frame(_ name: String, at t: Double, loop: Bool = true) -> Int {
        let a = animation(name)
        guard a.frames.count > 1 else { return a.frames.first ?? 0 }
        let total = a.totalDuration
        var local = loop ? t.truncatingRemainder(dividingBy: total) : min(t, total - 0.0001)
        for (i, d) in a.durations.enumerated() {
            if local < d { return a.frames[i] }
            local -= d
        }
        return a.frames.last!
    }
}
