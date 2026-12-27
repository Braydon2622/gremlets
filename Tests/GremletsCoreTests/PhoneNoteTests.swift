import Testing
import Foundation
@testable import GremletsCore

struct PhoneNoteTests {
    @Test func phoneNotesOpenFromAPollResponseInOrder() throws {
        let p = WidgetPairing.new(), stranger = WidgetPairing.new()
        func line(_ n: PhoneNote, _ pair: WidgetPairing, id: String) throws -> String {
            let msg: [String: Any] = ["event": "message", "id": id, "message": try pair.seal(n)]
            return String(data: try JSONSerialization.data(withJSONObject: msg), encoding: .utf8)!
        }
        let later = PhoneNote(at: 20, activity: "bb", action: "show", session: "s2")
        let first = PhoneNote(at: 10, device: "aa", start: "cc")
        let body = [try line(later, p, id: "m1"), try line(first, p, id: "m2"),
                    try line(PhoneNote(at: 30, device: "evil"), stranger, id: "m3"),
                    #"{"event":"open"}"#].joined(separator: "\n")
        let (notes, last) = p.phoneNotes(inPoll: Data(body.utf8))
        #expect(notes == [first, later])
        #expect(last == "m3")
        #expect(p.phoneTopic != p.topic)
    }

    /// The Mac writes the Live Activity's content-state by hand; the phone decodes it as `LiveClaude`. They must agree.
    @Test func liveActivityStateRoundTripsThroughItsJSON() throws {
        let live = LiveClaude(sessions: [.init(id: "s1", project: "Hearthside", state: .waiting, since: 100.5),
                                         .init(id: "s2", project: "Gremlets", state: .thinking, since: 50)],
                              doneToday: 3, lead: "kindlet")
        let data = try JSONSerialization.data(withJSONObject: live.json())
        let back = try JSONDecoder().decode(LiveClaude.self, from: data)
        #expect(back == live)
        #expect(back.headline == .waiting)
        #expect(back.top?.id == "s1")
        #expect(back.active)
    }

    @Test func liveActivityTopAndActive() {
        let done = LiveClaude(sessions: [.init(id: "a", project: "A", state: .done, since: 1),
                                         .init(id: "b", project: "B", state: .done, since: 5)], doneToday: 2, lead: "x")
        #expect(!done.active)
        #expect(done.top?.id == "b")
        let busy = LiveClaude(sessions: [.init(id: "a", project: "A", state: .thinking, since: 9),
                                         .init(id: "b", project: "B", state: .thinking, since: 3)], doneToday: 0, lead: "x")
        #expect(busy.top?.id == "b")   // working longest goes first
    }

    @Test func boardKeepsSinceAndMapsIDsBothWays() {
        let b = TerrariumBoard()
        b.record(session: "abc", project: "P", state: .thinking, at: 10)
        b.record(session: "abc", project: "P", state: .waiting, at: 25)
        let s = b.snapshot(showNames: true).sessions
        #expect(s.first?.since == 25)
        let id = b.id(forKey: "abc")
        #expect(id != nil && b.key(forID: id!) == "abc")
    }

    @Test func oldSnapshotsWithoutIDsStillDecode() throws {
        let json = #"{"type":"widget","at":5,"gremlets":[],"sessions":[{"project":"P","state":"thinking"}],"doneToday":0}"#
        let s = try #require(WidgetSnapshot.decode(Data(json.utf8)))
        #expect(s.sessions.first?.id == nil && s.sessions.first?.since == nil)
    }
}
