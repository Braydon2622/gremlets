import Foundation
import Testing
@testable import GremletsCore

@Suite struct GremletCastTests {
    let pool = ["a", "b", "c", "d", "e", "f"]

    @Test func everyBotGetsItsOwnAndKeepsIt() {
        var cast = GremletCast()
        let five = cast.assign(["s1", "s2", "s3", "s1/0", "s1/1"], pool: pool)
        #expect(five.count == 5 && Set(five.values).count == 5)
        // One leaves, another joins, the order changes: the rest keep theirs, and still no two alike.
        let next = cast.assign(["s9", "s3", "s1/0", "s1"], pool: pool)
        for b in ["s1", "s3", "s1/0"] { #expect(next[b] == five[b]) }
        #expect(Set(next.values).count == 4)
    }

    @Test func theOneBesideItWinsButNeverTwice() {
        var cast = GremletCast()
        _ = cast.assign(["s1", "s2"], pool: pool)
        // Both sessions share one Gremlet on the Mac: only one of them gets it on the phone.
        let r = cast.assign(["s1", "s2"], prefer: ["s1": "d", "s2": "d"], pool: pool)
        #expect(r["s1"] == "d" && r["s2"] != "d")
        #expect(cast.assign(["s1"], prefer: ["s1": "unknown"], pool: pool)["s1"] == "d", "one the phone hasn't got")
    }

    @Test func moreBotsThanGremletsStillGetOne() {
        var cast = GremletCast()
        #expect(cast.assign((0..<9).map { "s\($0)" }, pool: pool).count == 9)
        #expect(cast.assign(["s1"], pool: []).isEmpty)
    }

    @Test func theCardShowsWorkingBotsAndTheirHelpers() throws {
        let done = (0..<7).map { LiveClaude.Item(id: "d\($0)", project: "D", state: .done, since: 1, gremlet: "x\($0)") }
        let live = LiveClaude(sessions: done + [.init(id: "s1", project: "P", state: .thinking, since: 5, gremlet: "a", crew: ["b", "c"]),
                                                .init(id: "s2", project: "Q", state: .waiting, since: 6, gremlet: "d")], doneToday: 7, lead: "a")
        #expect(live.sessions.prefix(2).map(\.id) == ["s2", "s1"], "finished ones never push working ones off")
        #expect(live.bots.map(\.gremlet) == ["d", "a", "b", "c"])
        let back = try JSONDecoder().decode(LiveClaude.self, from: JSONSerialization.data(withJSONObject: live.json()))
        #expect(back == live)
    }
}
