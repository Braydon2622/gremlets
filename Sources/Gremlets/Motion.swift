import AppKit
import QuartzCore

/// The one place that knows whether you've asked your Mac to reduce motion (System Settings, Accessibility, Display).
/// When you have: nothing sways, bobs or pulses for ever, things fade in and out instead of popping and flying, and
/// there are no bursts of bits or screen-wide shows. They still walk about and change pose.
enum Motion {
    private(set) static var reduced = wanted
#if DEBUG
    static var pretend: Bool?   // test builds only: as if you'd flipped the switch in System Settings
#endif
    private static var wanted: Bool {
#if DEBUG
        if let pretend { return pretend }
#endif
        // (For trying it out without touching the Mac's own setting.)
        if let forced = ProcessInfo.processInfo.environment["GREMLETS_REDUCE_MOTION"] { return forced == "1" }
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Calls back when the setting changes while they're out.
    static func watch(_ changed: @escaping () -> Void) {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
            guard wanted != reduced else { return }
            reduced = wanted
            changed()
        }
    }

    /// A gentle back and forth for things drawn frame by frame: held in the middle when motion's reduced.
    static func wave(_ x: Double) -> Double { reduced ? 0 : sin(x) }

    /// What's left of an animation when motion's reduced: fades and changes of picture, but nothing endless and
    /// nothing that travels, turns or stretches. Nil: nothing at all.
    static func calmed(_ a: CAAnimation) -> CAAnimation? {
        if a.repeatCount == .infinity { return nil }
        if let g = a as? CAAnimationGroup {
            let fades = (g.animations ?? []).filter { ($0 as? CAPropertyAnimation)?.keyPath == "opacity" }
            guard !fades.isEmpty else { return nil }
            g.animations = fades
            return g
        }
        guard let path = (a as? CAPropertyAnimation)?.keyPath else { return a }
        return path.hasPrefix("transform") || path.hasPrefix("position") || path.hasPrefix("bounds") ? nil : a
    }
}

extension CALayer {
    /// Adds an animation, or as much of it as suits the Reduce Motion setting.
    func play(_ a: CAAnimation, forKey key: String) {
        guard Motion.reduced else { add(a, forKey: key); return }
        if let calm = Motion.calmed(a) { add(calm, forKey: key) }
        else if key == "pop" {
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = opacity; fade.duration = 0.25
            add(fade, forKey: key)
        }
    }
}
