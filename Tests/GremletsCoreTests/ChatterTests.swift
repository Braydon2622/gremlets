import Testing
@testable import GremletsCore

struct ChatterTests {
    @Test func classifiesAppsAndSound() {
        #expect(MacActivity.classify(front: "com.apple.dt.Xcode", frontPlayingAudio: false, musicPlaying: true, idleSeconds: 5) == .coding)
        #expect(MacActivity.classify(front: "com.apple.Safari", frontPlayingAudio: true, musicPlaying: false, idleSeconds: 5) == .video)
        #expect(MacActivity.classify(front: "com.apple.Safari", frontPlayingAudio: false, musicPlaying: true, idleSeconds: 5) == .music)
        #expect(MacActivity.classify(front: "com.adobe.Photoshop", frontPlayingAudio: false, musicPlaying: false, idleSeconds: 5) == .design)
        #expect(MacActivity.classify(front: "com.example.unknown", frontPlayingAudio: false, musicPlaying: false, idleSeconds: 5) == nil)
        #expect(MacActivity.classify(front: "com.apple.Safari", frontPlayingAudio: false, musicPlaying: false, idleSeconds: 900) == .idle)
    }

    @Test func waitsToSettleThenSpacesOutComments() {
        var c = Chatter()
        #expect(c.update(.music, now: 0) == nil)                       // just switched: give it a moment
        let first = c.update(.music, now: 100)
        #expect(first != nil && Chatter.lines[.music]!.contains(first!))
        #expect(c.update(.coding, now: 300) == nil)                    // too soon after the last one
        #expect(c.update(.coding, now: 500) != nil)                    // settled, and the gap has passed
        #expect(c.update(.coding, now: 900, roll: 0.1) == nil)         // same thing, not long enough for a repeat
        #expect(c.update(.coding, now: 500 + 15 * 60, roll: 0.1) != nil)
        #expect(c.update(nil, now: 5000) == nil)                       // nothing we know: say nothing
    }
}
