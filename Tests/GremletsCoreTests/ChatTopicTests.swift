import Foundation
import Testing
@testable import GremletsCore

@Suite struct ChatTopicTests {
    @Test func topicsFromFirstPrompts() {
        #expect(DeskText.topic("<system-reminder>no folder</system-reminder>\n\nadd a dark mode toggle to the settings page.")
                == "Add a dark mode toggle to the settings page")
        #expect(DeskText.topic("<command-name>/model</command-name>") == "/model")
        #expect(DeskText.topic("use key sk_" + "live_ABCDEFGHIJKLMNOPQRSTUVWXYZ123 please") == "Use key ••• please")
        #expect(DeskText.topic("<pasted_content id=\"a\"> I got through everything. More</pasted_content>") == "I got through everything")
        #expect(DeskText.topic("<system-reminder>x</system-reminder>") == nil)
    }

    @Test func cardsAreTitledByTopicNotFolder() {
        var c = DeskChat(session: "s1", project: "Project 1", text: "Done. The toggle is in Settings now.", at: 0)
        #expect(c.title.hasPrefix("Done. The toggle"))
        c.topic = "Add a dark mode toggle"
        #expect(c.title == "Add a dark mode toggle")
        let decoded = try? JSONDecoder().decode(DeskChat.self, from: JSONEncoder().encode(c))
        #expect(decoded?.topic == "Add a dark mode toggle")
    }
}
