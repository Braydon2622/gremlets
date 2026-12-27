import Foundation
import CoreGraphics
import ImageIO
import SwiftUI
import GremletsCore

/// Single frames cut from the species sprite sheets in Sprites/ (copied from Species/ by ios/scripts/sync-sprites.sh).
/// Sheets are Aseprite JSON: a strip of 32×32 frames with named tags ("idle", "sleep", "dance"…).
/// Only the public Gremlets are bundled (no Version One or Two); any other species a computer reports is drawn as one of them.
enum SpriteBook {
    private static let lock = NSLock()
    private static var sheets: [String: (image: CGImage, frames: [CGRect], tags: [String: ClosedRange<Int>])] = [:]

    static var speciesIDs: [String] {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "json", subdirectory: "Sprites"),
              let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let list = o["species"] as? [[String: Any]] else { return [] }
        return list.compactMap { $0["id"] as? String }
    }

    static func name(of id: String) -> String {
        guard let url = Bundle.main.url(forResource: "species", withExtension: "json", subdirectory: "Sprites/\(id)"),
              let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return id.capitalized }
        return o["name"] as? String ?? id.capitalized
    }

    /// The animation that best shows what a Gremlet is doing.
    static func tag(for doing: WidgetSnapshot.Doing) -> String {
        switch doing {
        case .sleeping: "sleep"
        case .working: "special"
        case .gardening: "look"
        case .playing: "dance"
        case .wandering: "idle"
        }
    }

    private static let bundledIDs = speciesIDs

    /// The species to draw for `id`: itself when it's bundled, else a bundled stand-in, the same one every time.
    static func standIn(for id: String) -> String {
        let ids = bundledIDs
        if ids.isEmpty || ids.contains(id) { return id }
        let n = id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fff_ffff }
        return ids[n % ids.count]
    }

    /// One frame of `tag` (the `step`th, wrapping), or nil if there's nothing bundled to draw.
    static func frame(_ species: String, tag: String, step: Int = 0) -> CGImage? {
        guard let sheet = load(standIn(for: species)) else { return nil }
        let range = sheet.tags[tag] ?? sheet.tags["idle"] ?? 0...0
        let i = range.lowerBound + (step % range.count)
        guard i < sheet.frames.count else { return nil }
        return sheet.image.cropping(to: sheet.frames[i])
    }

    private static func load(_ id: String) -> (image: CGImage, frames: [CGRect], tags: [String: ClosedRange<Int>])? {
        lock.lock(); defer { lock.unlock() }
        if let s = sheets[id] { return s }
        guard let png = Bundle.main.url(forResource: "sheet", withExtension: "png", subdirectory: "Sprites/\(id)"),
              let json = Bundle.main.url(forResource: "sheet", withExtension: "json", subdirectory: "Sprites/\(id)"),
              let src = CGImageSourceCreateWithURL(png as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let d = try? Data(contentsOf: json),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let fs = o["frames"] as? [[String: Any]] else { return nil }
        let frames: [CGRect] = fs.compactMap { f in
            guard let r = f["frame"] as? [String: Any] else { return nil }
            func n(_ k: String) -> CGFloat { CGFloat((r[k] as? NSNumber)?.doubleValue ?? 0) }
            return CGRect(x: n("x"), y: n("y"), width: n("w"), height: n("h"))
        }
        var tags: [String: ClosedRange<Int>] = [:]
        for t in ((o["meta"] as? [String: Any])?["frameTags"] as? [[String: Any]]) ?? [] {
            if let name = t["name"] as? String, let a = t["from"] as? Int, let b = t["to"] as? Int, a <= b { tags[name] = a...b }
        }
        let s = (image, frames, tags)
        sheets[id] = s
        return s
    }
}

/// A Gremlet drawn crisp (nearest-neighbour), facing right, or a soft placeholder if its art isn't bundled.
struct GremletSprite: View {
    var species: String
    var doing: WidgetSnapshot.Doing = .wandering
    var step = 0
    var flipped = false

    var body: some View {
        if let cg = SpriteBook.frame(species, tag: SpriteBook.tag(for: doing), step: step) {
            Image(decorative: cg, scale: 1)
                .resizable()
                .interpolation(.none)
                .aspectRatio(1, contentMode: .fit)
                .scaleEffect(x: flipped ? -1 : 1, y: 1)
        } else {
            Circle().fill(.secondary.opacity(0.3)).padding(6)
        }
    }
}
