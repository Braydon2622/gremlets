import AppKit
import GremletsCore

/// The little plants that come up along an AI's text box as it works (see Performance.swift): seven kinds, five ages
/// each. Small enough to sit under a line of text, and each with a dark edge so it shows on white.
enum ChatMeadowArt {
    private static let pal: [Character: UInt32] = ["o": 0x2F5E2A, "g": 0x5E9E46, "l": 0x8BD66A,
                                                   "p": 0xF0709A, "P": 0xFFB3CB, "y": 0xFFC928, "Y": 0xFFE98A, "w": 0xFFFFFF, "e": 0x9FB2C8,
                                                   "v": 0x9A6BE0, "V": 0xC9A8F7, "b": 0x4F9BE8, "B": 0xA5D3FF, "r": 0xE2523F, "R": 0xFF9C80, "c": 0xF3E3C3, "k": 0xA8875A]
    private static let shoot = [["l.l", ".g.", ".o."], [".l.", "lg.", ".o."]]
    private static let young = [["..l..", "l.g.l", ".ggg.", "..o.."], [".l...", ".g.l.", "l.gg.", ".go..", "..o.."]]
    private static let tall: [[String]] = [
        ["...l.", ".l.g.", ".gg..", "l.g.l", ".ggg.", "..o.."],
        ["..g..", ".lg..", "..gl.", ".lg..", "..gl.", "..o.."],
    ]
    private static func bud(_ c: String) -> [[String]] {
        [["..\(c)..", ".g\(c)g.", "..g..", "l.g..", ".gg.l", "..gg.", "..o.."], ["..\(c)..", "..g..", ".lg..", "..gl.", ".lg..", "..o.."]]
    }
    /// In flower: tulip, daisy, bellflower, poppy, buttercup, forget-me-not, mushroom.
    private static let bloom: [[String]] = [
        ["p.P.p", "pPPpp", "ppppp", ".ppp.", "..g..", "l.g.l", ".ggg.", "..o.."],
        [".ewe.", "ewwwe", "wwyww", "ewwwe", ".ewe.", "..g..", ".lgl.", "..o.."],
        ["...vV", "..gvv", "vVg..", "vvgvV", "..gvv", ".lg..", "..gl.", "..o.."],
        [".rRr.", "rRRrr", "rrorr", ".rrr.", "..g..", "..gl.", ".lg..", "..o.."],
        [".yYy.", "yYyyy", ".yyy.", "..g..", "l.g..", ".gg.l", "..gg.", "..o.."],
        [".b...", "bBb.b", ".bgbB", "..g.b", ".bg..", "bBbl.", ".bg..", "..o.."],
        [".rrr.", "rwrrr", "rrrwr", ".ckc.", ".ck..", "lck.l", "gccgg", ".ooo."],
    ]
    private static var cache: [Int: CGImage] = [:]
    static func image(kind: Int, stage: Int) -> CGImage {
        let key = kind * 10 + stage
        if let i = cache[key] { return i }
        let rows: [String]
        switch stage {
        case 0: rows = shoot[kind % 2]
        case 1: rows = kind == 6 ? ["..rr.", ".rwrr", "..ck.", "l.ck."] : young[kind % 2]
        case 2: rows = kind == 6 ? [".rrr.", "rwrrr", "..ck.", "l.ckl", ".gog."] : tall[kind % 2]
        case 3: rows = kind == 6 ? [".rrr.", "rwrrr", "rrrwr", "..ck.", "l.ckl", ".gog."] : bud(["p", "w", "v", "r", "y", "b"][kind % 6])[kind % 2]
        default: rows = bloom[kind % bloom.count]
        }
        let img = Effects.pixels(rows, pal)
        cache[key] = img
        return img
    }
    static func petal(_ kind: Int) -> CGImage {
        Effects.pixels(["ab", "ba"], ["a": [0xF0709A, 0xE8EEF6, 0x9A6BE0, 0xE2523F, 0xFFC928, 0x4F9BE8, 0xE2523F][kind % 7], "b": [0xFFB3CB, 0xFFFFFF, 0xC9A8F7, 0xFF9C80, 0xFFE98A, 0xA5D3FF, 0xFFFFFF][kind % 7]])
    }
    /// A small brown bird with a leaf in its beak, wings up and down: off to fetch a page from the web.
    static let bird: [CGImage] = [
        [".tt......", ".ttt.....", "..ttt.bb.", "tt.tttbkb", "ttbbbbbby", ".bbccccb.", "..bccc..."],
        ["......bb.", "tt...bbkb", "ttbbbbbby", ".btttccb.", "..tttcc..", "..tt.....", ".tt......"],
    ].map { Effects.pixels($0, ["t": 0x6E4A2C, "b": 0x9A6B3F, "c": 0xF2D9B0, "k": 0x1E1410, "y": 0xF2A02C]) }
}

extension SpectacleRenderer {
    /// The meadow on each text box: shoots pop up where a Gremlet sows, plants swell as they grow, bend as it walks by,
    /// and flower in a wave when the AI's done. (Nothing moves by itself, so it costs nothing in between.)
    func renderMeadows() {
        var alive = Set<String>()
        for id in world.meadows.keys {
            for (s, at) in world.meadowPlaces(id) {
                guard let (si, pt) = local(at) else { continue }
                let key = "\(id)-\(Int(s.dx))"
                alive.insert(key)
                var e = meadowLayers[key] ?? {
                    let l = pixelLayer(); l.anchorPoint = CGPoint(x: 0.5, y: 0); l.zPosition = -0.5; popIn(l)
                    return (l, -1, 0.0)
                }()
                attach(e.layer, si)
                if e.stage != s.stage {
                    let img = ChatMeadowArt.image(kind: s.kind, stage: s.stage), grew = e.stage >= 0
                    e.layer.contents = img
                    e.layer.bounds = CGRect(x: 0, y: 0, width: img.width * 3, height: img.height * 3)
                    e.stage = s.stage
                    if grew {
                        let a = CAKeyframeAnimation(keyPath: "transform.scale.y"); a.values = [0.55, 1.28, 0.9, 1.05, 1]; a.duration = 0.42
                        let b = CAKeyframeAnimation(keyPath: "transform.scale.x"); b.values = [1.25, 0.86, 1.08, 0.98, 1]; b.duration = 0.42
                        e.layer.add(a, forKey: "growY"); e.layer.add(b, forKey: "growX")
                        if s.stage == 4 {
                            let p = ChatMeadowArt.petal(s.kind)
                            overlay.burst([p, Effects.sparkle], si: si, at: CGPoint(x: pt.x, y: pt.y + 22), count: 3, dx: -20...20, dy: 14...46, duration: 1.1, stagger: 0.05)
                        }
                    }
                }
                let p = CGPoint(x: pt.x.rounded(), y: pt.y.rounded() - 2)
                if e.layer.position != p { e.layer.position = p }
                // Brushed by whoever's walking past.
                let now = CACurrentMediaTime()
                if now - e.brushed > 0.7, let c = world.creatures.first(where: { world.isOnTextBox($0) && abs($0.pos.x - at.x) < 22 && ["sow", "walk"].contains($0.workingPose ?? "") }) {
                    e.brushed = now
                    let r = CAKeyframeAnimation(keyPath: "transform.rotation.z"), k = c.facing > 0 ? -1.0 : 1.0
                    r.values = [0, 0.34 * k, -0.2 * k, 0.1 * k, -0.04 * k, 0]; r.duration = 0.9
                    e.layer.add(r, forKey: "brush")
                }
                meadowLayers[key] = e
            }
        }
        for (k, e) in meadowLayers where !alive.contains(k) { fade(e.layer, to: 0, remove: true); meadowLayers[k] = nil }
    }
}
