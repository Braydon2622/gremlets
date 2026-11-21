import Testing
import Foundation
@testable import GremletsCore

struct WidgetNoteTests {
    let snap = WidgetSnapshot(at: 1_000, gremlets: [.init(species: "kindlet", name: "Kindlet", doing: .working),
                                                   .init(species: "flurrie", name: "Flurrie", doing: .sleeping)],
                              sessions: [.init(project: "Project 1", state: .thinking), .init(project: "Project 2", state: .waiting)],
                              doneToday: 3)

    @Test func pairingLinkAndCodeRoundTrip() throws {
        let p = WidgetPairing.new()
        #expect(WidgetPairing(link: p.url) == p)
        #expect(WidgetPairing(link: p.code) == p)
        #expect(WidgetPairing(link: "  \(p.code)\n") == p)
        #expect(WidgetPairing(link: "gremlets://widget?room=short#k=abc") == nil)
        #expect(WidgetPairing(link: "hello") == nil)
    }

    @Test func sealedSnapshotOpensFromAPollResponse() throws {
        let p = WidgetPairing.new()
        let older = WidgetSnapshot(at: 500, gremlets: [], sessions: [], doneToday: 0)
        func line(_ s: WidgetSnapshot, _ pair: WidgetPairing) throws -> String {
            let msg: [String: Any] = ["event": "message", "message": try pair.seal(s)]
            return String(data: try JSONSerialization.data(withJSONObject: msg), encoding: .utf8)!
        }
        let stranger = WidgetPairing.new()
        let body = [try line(snap, p), try line(older, p), try line(snap, stranger),
                    #"{"event":"open"}"#, #"{"event":"message","message":"not sealed"}"#].joined(separator: "\n")
        let got = p.latest(inPoll: Data(body.utf8))
        #expect(got == snap)
        // Someone else's key opens nothing of ours.
        #expect(stranger.latest(inPoll: Data(try line(snap, p).utf8)) == nil)
    }

    @Test func headlineAndStaleness() {
        #expect(snap.claude == .waiting)
        #expect(snap.waitingOn == "Project 2")
        #expect(!snap.isStale(now: 1_000 + 60))
        #expect(snap.isStale(now: 1_000 + WidgetSnapshot.staleAfter + 1))
        let quiet = WidgetSnapshot(at: 0, gremlets: [], sessions: [], doneToday: 0)
        #expect(quiet.claude == nil)
    }

    @Test func sameSceneIgnoresTheTime() {
        var later = snap
        later.at += 600
        #expect(later.sameScene(as: snap))
        later.doneToday += 1
        #expect(!later.sameScene(as: snap))
    }

    @Test func capsWhatGoesOverTheRelay() {
        let many = (0..<9).map { WidgetSnapshot.Gremlet(species: "s\($0)", name: "S\($0)", doing: .wandering) }
        #expect(WidgetSnapshot(at: 0, gremlets: many, sessions: [], doneToday: -2).gremlets.count == WidgetSnapshot.maxGremlets)
        #expect(WidgetSnapshot(at: 0, gremlets: [], sessions: [], doneToday: -2).doneToday == 0)
    }
}
