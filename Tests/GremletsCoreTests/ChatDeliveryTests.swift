import Foundation
import Testing
@testable import GremletsCore

@Suite struct ChatDeliveryTests {
    @Test func everyWordIsTypedAndNewLinesNeverSend() {
        let t = "Build The Long Peace, stage A.\n\n- \"Keep\" the changes 👩‍👩‍👧‍👦 café\r\n\tthen stop."
        let p = ChatDelivery.pieces(t)
        #expect(p.allSatisfy { if case .words(let w) = $0 { return w.utf16.count <= 18 && !w.contains { $0.isNewline } }; return true })
        #expect(p.map { if case .words(let w) = $0 { return w }; return "\n" }.joined() == t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\t", with: "    "))
        #expect(p.filter { $0 == .newLine }.count == 3 && ChatDelivery.pieces("").isEmpty)
        let long = String(repeating: "Plan it well. ", count: 2000)
        #expect(ChatDelivery.pieces(long).reduce(0) { if case .words(let w) = $1 { return $0 + w.count }; return $0 } == long.count)
    }
    @Test func onlySendsWhatYouWrote() {
        #expect(ChatDelivery.same("- one\n- \"two\"", "• one\n• “two” "))
        #expect(!ChatDelivery.same("Stop the copy", "Stop the") && !ChatDelivery.same("Stop the copy", "Stop the copyx"))
        #expect(ChatDelivery.same("42?", "42? ") && !ChatDelivery.same("42?", "43?") && !ChatDelivery.same("go", ""))
    }
    @Test func findsItInTheRealChat() {
        let l = [DeskTranscript.Entry(role: .you, text: "carry on", at: 50), .init(role: .claude, text: "carry on", at: 120), .init(role: .you, text: "carry on ", at: 130), .init(role: .claude, text: "Done.", at: 140)]
        #expect(ChatDelivery.landed("carry on", in: l, since: 100) && !ChatDelivery.landed("carry on", in: Array(l.prefix(2)), since: 100))
        #expect(ChatDelivery.answer(in: l, since: 130) == "Done." && ChatDelivery.answer(in: l, since: 150) == nil)
    }
    @Test func claudesOwnSummaryIsNotYourMessage() {
        let l = #"{"type":"user","message":{"role":"user","content":"carry on"}}"# + "\n" + #"{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"This session is being continued"}}"# + "\n"
        #expect(DeskTranscript.parse(Data(l.utf8), session: "s", project: "", now: 0).transcript.entries.map(\.text) == ["carry on"])
    }
    @Test func oldCopiesStepAsideForTheRealChats() {
        var t = Team(), x = Teammate(id: "x", name: "Fix the cart", folder: "/Users/x/shop", at: 0)
        x.from = "local_1"; x.busy = true; x.conversation = "copy"
        t.mates = [x, Teammate(id: "y", name: "Moss", folder: "/Users/x/shop", at: 0)]
        t.rooms = [Room(id: "r", name: "r", members: ["x", "y"])]
        #expect(t.retireCopies() == ["local_1"] && t.mates.map(\.id) == ["y"] && t.old?.first?.conversation == "copy" && t.old?.first?.busy == false && t.rooms[0].members == ["y"])
        #expect(t.retireCopies().isEmpty && t.old?.count == 1)
        let d = try? JSONDecoder().decode(Team.self, from: JSONEncoder().encode(t))
        #expect(d == t)
    }
    @Test func aTeamSavedBeforeThisStillOpens() throws {
        var t = Team(); t.mates = [Teammate(id: "x", name: "Moss", folder: "/x", at: 0)]
        var j = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Any]), m = try #require(j["mates"] as? [[String: Any]])
        m[0]["branchOff"] = true; j["mates"] = m
        #expect(try JSONDecoder().decode(Team.self, from: JSONSerialization.data(withJSONObject: j)) == t)
    }
}
