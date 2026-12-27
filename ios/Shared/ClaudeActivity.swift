#if os(iOS)
import ActivityKit
import GremletsCore

/// The Live Activity (Lock Screen and Dynamic Island) for Claude's work. The Mac starts, updates and ends it with
/// pushes (PushLink.swift); its content is `LiveClaude`, whose JSON the Mac writes. The type's name is part of that
/// contract too: the start push names it ("attributes-type": "ClaudeActivityAttributes").
struct ClaudeActivityAttributes: ActivityAttributes {
    typealias ContentState = LiveClaude
    /// Unix seconds, when the Mac started it.
    var started: Double
}
#endif
