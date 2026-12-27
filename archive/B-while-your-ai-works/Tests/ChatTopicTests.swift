import Testing
@testable import GremletsCore

@Suite struct ChatTopicTests {
    @Test func topicsFromFirstPrompts() {
        #expect(DeskText.topic("take a look at my 3 trading bots, crypto aquarium, prediction bot and trading farm. is everything ok")
                == "Take a look at my 3 trading bots, crypto aquarium, prediction bot and…")
        #expect(DeskText.topic("<system-reminder>no folder</system-reminder>\n\ncheck new amazon orders and update the train page.")
                == "Check new amazon orders and update the train page")
        #expect(DeskText.topic("<command-name>/model</command-name>") == "/model")
        #expect(DeskText.topic("use key sk_" + "live_ABCDEFGHIJKLMNOPQRSTUVWXYZ123 please") == "Use key ••• please")
        #expect(DeskText.topic("<pasted_content id=\"a\"> I got through everything. More</pasted_content>") == "I got through everything")
        #expect(DeskText.topic("<system-reminder>x</system-reminder>") == nil)
    }

    @Test func sameTopicInTwoSessionsIsScheduled() {
        var a = DeskChat(session: "s1", project: "Sales Cheat Code", text: "No new orders.", at: 100)
        a.topic = "Check Amazon orders at 9:00"
        var b = DeskChat(session: "s2", project: "Sales Cheat Code", text: "No new orders.", at: 4000)
        b.topic = "Check Amazon orders at 10:00"
        var c = DeskChat(session: "s3", project: "Sales Cheat Code", text: "Done", at: 5000)
        c.topic = "Make the logo bigger"
        let keys = DeskChat.recurring([a, b, c])
        #expect(keys == [a.topicKey!])
        #expect(a.title == "Check Amazon orders at 9:00")
        #expect(DeskChat(session: "x", project: "Website", text: "", at: 0).title == "Website")
    }

    @Test func reviewsShowTheRealTotalsNotTheCutList() {
        let files: [[String: Any]] = (0..<60).map { ["path": "f\($0).swift", "status": "M", "added": 1, "removed": 0] }
        let r = DeskReview(hook: ["files": files, "count": 47 + 60, "added": 7296, "removed": 137, "tests": "passed"],
                           id: "a", project: "P", at: 0)!
        #expect(r.line == "107 files · +7296 −137 · tests passed")
        let old = DeskReview(hook: ["files": [["path": "a.swift", "added": 3, "removed": 1]]], id: "b", project: "P", at: 0)!
        #expect(old.line == "1 file · +3 −1")
    }
}
