import Testing
import Foundation
@testable import GremletsCore

struct BoardNoteTests {
    private func note() -> BoardNote {
        var n = BoardNote(at: 100, name: "Juniper", face: "kindlet")
        n.said = [.init(id: "1", who: .you, text: "Get the bakery site ready", at: 90),
                  .init(id: "2", who: .agent, text: "", at: 91, given: [.init(name: "Website", text: "Fix the menu", state: "working", out: 2)])]
        n.asks = [.init(id: "a", key: "k", name: "Website", title: "Run a command?", detail: "npm test", always: true)]
        n.groups = [.init(name: "Website", tell: true, rows: [.init(id: "w", name: "Website", state: "working", at: 95, leads: true, subs: [.init(what: "Check the prices"), .init(what: "Read the menu", back: true)]),
                                                              .init(id: "x", name: "Opening hours", state: "idle", at: 10)]),
                    .init(name: "Notes", tell: true, rows: [.init(id: "y", name: "Sync notes", state: "done", note: "Works offline now", at: 50)])]
        return n
    }

    @Test func onlyThePairedPhoneOpensIt() throws {
        let p = WidgetPairing.new(), sealed = Data(try p.seal(note()).utf8)
        #expect(p.openBoard(sealed) == note())
        #expect(WidgetPairing.new().openBoard(sealed) == nil)
        #expect(!String(decoding: sealed, as: UTF8.self).contains("bakery"))
        // Another kind of note in its place isn't a board.
        #expect(p.openBoard(Data(try p.seal(PhoneNote(at: 1, action: "board")).utf8)) == nil)
        #expect(p.cloudName(.board) == "b-\(p.room)")
        #expect(Set(CloudBox.Slot.allCases.map(\.rawValue)).count == CloudBox.Slot.allCases.count)
    }

    @Test func countsWhoIsUp() {
        let n = note()
        #expect(n.needs == 1); #expect(n.working == 1); #expect(n.out == 1)
        #expect(n.groups[0].up == 1)
    }

    @Test func findsAChatByItsProjectTitleOrWords() {
        let n = note()
        #expect(n.found("").count == 2)
        #expect(n.found("offline").flatMap(\.rows).map(\.id) == ["y"])
        #expect(n.found("website opening").flatMap(\.rows).map(\.id) == ["x"])
        #expect(n.found("prices").flatMap(\.rows).map(\.id) == ["w"])
        #expect(n.found("nothing like it").isEmpty)
    }

    @Test func onlyAChangeIsWorthSending() {
        let n = note(); var later = n; later.at = 500
        #expect(n.same(as: later))
        later.typing = "Working on"
        #expect(!n.same(as: later)); #expect(n.same(as: later, calmly: true))
        later.asks = []
        #expect(!n.same(as: later, calmly: true))
    }

    @Test func longOnesLoseTheOldestWordsFirst() throws {
        var n = note()
        n.said = (0..<60).map { .init(id: "\($0)", who: .agent, text: String(repeating: "é", count: 4000), at: Double($0)) }
        let f = n.fitted(200_000)
        #expect(try JSONEncoder().encode(f).count <= 200_000)
        #expect(f.said.last?.id == "59"); #expect(f.groups == n.groups); #expect(f.asks == n.asks)
        #expect(n.fitted(10_000_000) == n)
    }

    @Test func restingChatsAreCutShortButNobodyWhoIsUp() {
        let up = (0..<20).map { BoardNote.Row(id: "u\($0)", name: "Up", state: "working", at: 1) }
        let resting = (0..<30).map { BoardNote.Row(id: "r\($0)", name: "Rest", state: "idle", at: 1) }
        let r = BoardNote.rows([BoardNote.Row(id: "l", name: "Lead", state: "idle", at: 0, leads: true)] + up + resting)
        #expect(r.rows.count == 1 + 20 + BoardNote.mostResting); #expect(r.more == 30 - BoardNote.mostResting)
    }

    @Test func yourWordsWaitUntilTheMacHasThem() {
        var n = note()
        let a = BoardSending(id: "a", text: "Carry on", at: 200), b = BoardSending(id: "b", text: "Carry on", at: 203)
        #expect(BoardSending.left([a, b], in: nil) == [a, b])
        #expect(BoardSending.left([a, b], in: n) == [a, b])
        n.said.append(.init(id: "3", who: .you, text: "Carry on", at: 190))   // its clock is a little behind
        #expect(BoardSending.left([a, b], in: n) == [b])
        n.said.append(.init(id: "4", who: .you, text: "Carry on", at: 205))
        #expect(BoardSending.left([a, b], in: n).isEmpty)
        // The same words from an hour ago are something else.
        n.said = [.init(id: "0", who: .you, text: "Carry on", at: 200 - 3600)]
        #expect(BoardSending.left([a], in: n) == [a])
        let long = BoardSending(id: "c", text: String(repeating: "x", count: 5000), at: 300)
        n.said = [.init(id: "5", who: .you, text: BoardNote.clip(long.text), at: 301)]
        #expect(BoardSending.left([long], in: n).isEmpty)
    }

    @Test func picksSurviveTheTrip() {
        let p = ["Which colour?": "Green, \"like\" the logo", "How many?": "2"]
        #expect(BoardNote.picks(from: BoardNote.picks(p)) == p)
        #expect(BoardNote.picks(from: "nonsense") == nil); #expect(BoardNote.picks(from: nil) == nil)
    }

    @Test func cardsTravelAndOldMacsHaveNone() throws {
        var n = note()
        n.cards = [.init(id: "c", kind: "waiting", title: "Faster page", who: "Site", project: "Site", line: "Should I?", at: 1, yesNo: true)]
        #expect(BoardNote.decode(try JSONEncoder().encode(n))?.cards == n.cards); #expect(n.cards?[0].needsYou == true)
        // A Mac from before the cards.
        var o = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(n)) as? [String: Any]); o["cards"] = nil
        let old = try #require(BoardNote.decode(JSONSerialization.data(withJSONObject: o))); #expect(old.cards == nil)
    }

    @Test func aNewQuestionHasANewMark() {
        let a = BoardNote.Card(id: "c", kind: "waiting", title: "", who: "", project: "", line: "Green?", at: 1), b = BoardNote.Card(id: "c", kind: "waiting", title: "", who: "", project: "", line: "Blue?", at: 1)
        #expect(a.mark != b.mark); #expect(BoardNote.Card.mark("a") == "\(String(UInt64(0xaf63dc4c8601ec8c), radix: 36))")
    }

    @Test func aFullPageKeepsWhatNeedsYou() {
        var n = note()
        n.cards = (0..<30).map { .init(id: "\($0)", kind: $0 < 7 ? "waiting" : "finished", title: "t", who: "w", project: "p", line: String(repeating: "x", count: 1200), at: 1) }
        n.said = []
        #expect(n.fitted(20_000).cards?.filter(\.needsYou).count == 7)
    }
}
