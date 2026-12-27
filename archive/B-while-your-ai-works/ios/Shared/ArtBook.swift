import Foundation
import CoreGraphics
import ImageIO

/// The Mac's own pixel art (the mossy house, the office, trees, critters...), exported as single PNGs by
/// `Gremlets --export-widget-art ios/Shared/Art` and bundled in Art/, so the widgets look like Gremlets on the Mac.
enum ArtBook {
    private static let lock = NSLock()
    private static var cache: [String: CGImage] = [:]
    private static var missing: Set<String> = []

    static func image(_ name: String) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[name] { return c }
        if missing.contains(name) { return nil }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Art"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { missing.insert(name); return nil }
        cache[name] = img
        return img
    }

    static var available: Bool { image("house-summer") != nil }
}
