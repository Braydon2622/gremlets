import Foundation
import Testing
@testable import GremletsCore

@Suite struct CloudBoxTests {
    let p = WidgetPairing(room: "testroom1234", secret: "abcdefghijkmnpqrstuvwxyz23")

    @Test func recordNames() {
        #expect(p.cloudName(.desk) == "d-testroom1234")
        #expect(p.cloudName(.pcDesk) == "dp-testroom1234")
        #expect(Set(CloudBox.Slot.allCases.map { p.cloudName($0) }).count == CloudBox.Slot.allCases.count)
    }

    @Test func inboxKeepsItsPlace() throws {
        var box = CloudBox.Inbox()
        for i in 0..<40 { box.append(try p.seal(PhoneNote(at: Double(i), action: "test"))) }
        #expect(box.notes.count == CloudBox.keep)
        #expect(box.seq == 40)
        let (notes, seq) = p.phoneNotes(inbox: box.encoded(), after: 37)
        #expect(seq == 40)
        #expect(notes.map(\.at) == [37, 38, 39])
        // The phone started over (reinstalled): everything counts again.
        #expect(p.phoneNotes(inbox: box.encoded(), after: 99).notes.count == CloudBox.keep)
        #expect(p.phoneNotes(inbox: nil, after: 0).notes.isEmpty)
    }

    /// Sealed by windows/gremlets-pc.js (Node's crypto), so the phone can read the PC's desk.
    @Test func opensTheWindowsHelpersNotes() {
        let sealed = #"{"c":"4tTuwGKU7rY94g7SM1x09QQ/FH5Pron+r5hITFOlwGOn34PmcQXoq3/x0jp7E0LLpJi9yhQf71YYDPnUfDdjgke4IJh8gScVZkhB2+q8387+B921QBROcU+FCcnrHD6apjLvGwNteQpwjR4qi06UIoHtisfAcrHNfgD7UDGF6m3w9Nnj29xCGqokvCY=","n":"G5mVYW5Fia9WLyg0","v":2}"#
        let desk = p.openDesk(Data(sealed.utf8))
        #expect(desk?.isPC == true)
        #expect(desk?.via == "cloud")
        #expect(desk?.sessions == ["w1": "proj"])
    }

    @Test func notesForThePCAreNotTheMacs() {
        #expect(PhoneNote(at: 0, action: "allow").isFor("mac"))
        #expect(!PhoneNote(at: 0, action: "allow", to: "pc").isFor("mac"))
        #expect(PhoneNote(at: 0, action: "allow", to: "pc").isFor("pc"))
    }

    @Test func reviewFromTheHook() throws {
        let j: [String: Any] = ["files": [["path": "a.swift", "status": "M", "added": 10, "removed": 2],
                                          ["path": "b.swift", "status": "A", "added": 5, "removed": 0]],
                                "diff": "diff --git a/a.swift b/a.swift\n@@ -1 +1 @@\n-x\n+y\ndiff --git a/b.swift b/b.swift\n+new",
                                "tests": "passed", "branch": "main"]
        let r = try #require(DeskReview(hook: j, id: "abc", project: "Gremlets", at: 1))
        #expect(r.line == "2 files · +15 −2 · tests passed")
        #expect(r.perFile.map(\.path) == ["a.swift", "b.swift"])
        #expect(r.perFile[0].lines.count == 3)
        #expect(DeskReview(hook: ["files": []], id: "x", project: "p", at: 0) == nil)
        var all = DeskReviews()
        for i in 0..<5 { all.add(DeskReview(id: "\(i)", project: "p", branch: nil, files: r.files, diff: "", tests: nil, testCommand: nil, summary: nil, at: 0)) }
        #expect(all.reviews.map(\.id) == ["2", "3", "4"])
        let sealed = try p.seal(all)
        #expect(p.openReviews(Data(sealed.utf8)) == all)
    }

    @Test func bigDiffsAreTrimmed() {
        let r = DeskReview(id: "x", project: "p", branch: nil, files: [], diff: String(repeating: "a", count: 70_000), tests: nil, testCommand: nil, summary: nil, at: 0)
        #expect(r.truncated)
        #expect(r.diff.utf8.count == DeskReview.maxDiff)
    }

    @Test func reviewAnswers() {
        #expect(DeskAnswer(action: "commit", text: nil) == .commit)
        #expect(DeskAnswer(action: "discard", text: nil)?.wire == ["state": "discard"])
        #expect(DeskAsk(id: "a", session: "s", project: "p", kind: .review, title: "t", at: 0).category == "REVIEW")
    }
}
