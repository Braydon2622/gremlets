import Foundation
import Testing
@testable import GremletsCore

@Suite struct AgentBoardTests {
    func chat(_ id: String, _ s: AgentChat.State = .idle, folder: String = "/Users/x/site", at: Double = 100, title: String? = nil) -> AgentChat {
        AgentChat(id: id, conversation: id, source: .app, title: title ?? id, folder: folder, state: s, lastActive: at)
    }

    @Test func projectsAreNamedFromTheirFolder() {
        #expect(AgentProject.name("/Users/x/site", home: "/Users/x") == "site")
        #expect(AgentProject.name("/Users/x/site/.claude/worktrees/blue-fox/src", home: "/Users/x") == "site")
        #expect(AgentProject.copy("/Users/x/site/.claude/worktrees/blue-fox/src") == "blue-fox")
        #expect(AgentProject.name("/Users/x", home: "/Users/x") == AgentProject.loose)
        #expect(AgentProject.name("/Users/x/Library/Application Support/Claude/scratch-workspaces/a/b", home: "/Users/x") == AgentProject.loose)
        #expect(AgentProject.name("", home: "/Users/x") == AgentProject.loose)
    }

    @Test func stateFollowsWhatClaudeSays() {
        func s(busy: Bool = false, waiting: Bool = false, asks: Bool = false, ended: Double = 1000, focused: Double = 0, seen: Double = 0, now: Double = 1100) -> AgentChat.State {
            AgentBoard.state(busy: busy, waiting: waiting, asks: asks, turnEnded: ended, focused: focused, seen: seen, now: now)
        }
        #expect(s(busy: true, asks: true) == .working)
        #expect(s(busy: true, waiting: true) == .needsYou)
        #expect(s(asks: true) == .needsYou)
        #expect(s(asks: true, focused: 1050) == .needsYou, "Looking isn't answering")
        #expect(s(asks: true, seen: 1050) == .idle, "Marked as handled")
        #expect(s() == .done)
        #expect(s(focused: 1050) == .idle)
        #expect(s(asks: true, now: 1000 + AgentBoard.needsFor + 1) == .idle)
        #expect(s(ended: 0) == .idle)
    }

    @Test func readsTheAppsRecord() throws {
        let j = #"{"sessionId":"local_1","cliSessionId":"abc","title":"Fix  the\nshop","cwd":"/Users/x/site","lastActivityAt":5000,"lastTurnEdgeAt":4000,"lastFocusedAt":3000,"isArchived":false,"isStarred":true,"completedTurns":4,"model":"m","postTurnSummary":{"status_category":"blocked","status_detail":"d","needs_action":"Pick a colour"}}"#
        let r = try #require(AgentChat.fromApp(Data(j.utf8)))
        #expect(r.chat.title == "Fix the shop" && r.chat.conversation == "abc" && r.chat.note == "Pick a colour" && r.chat.starred && r.chat.turns == 4)
        #expect(r.turnEnded == 4 && r.focused == 3 && r.asks && r.chat.lastActive == 5)
        #expect(AgentChat.fromApp(Data("{}".utf8)) == nil)
        let quiet = try #require(AgentChat.fromApp(Data(#"{"sessionId":"local_2","postTurnSummary":{"status_category":"completed","needs_action":""}}"#.utf8)))
        #expect(!quiet.asks && quiet.chat.title == "Untitled chat")
    }

    @Test func readsProcessesAndCodex() throws {
        let p = try #require(AgentProcess.parse(Data(#"{"pid":12,"sessionId":"abc","hostSessionId":"local_1","cwd":"/a","status":"busy","statusUpdatedAt":9000}"#.utf8)))
        #expect(p.busy && !p.waiting && p.host == "local_1" && p.updated == 9)
        #expect(AgentProcess.parse(Data("nope".utf8)) == nil)
        let c = try #require(AgentChat.fromCodex(#"{"id":"q","thread_name":"Check it","updated_at":"2026-10-02T02:57:25.54991Z"}"#))
        #expect(c.source == .codex && c.title == "Check it" && c.lastActive > 1_700_000_000)
    }

    @Test func readsTheWordsAndSkipsTheRest() {
        let lines = [
            #"{"type":"user","cwd":"/Users/x/site","gitBranch":"main","timestamp":"2026-12-25T01:00:00.000Z","message":{"role":"user","content":"make the button green"}}"#,
            #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"secret output"}]}}"#,
            #"{"message":{"model":"claude-x","content":[{"type":"text","text":"Done: it is green."},{"type":"tool_use","name":"Bash","input":{}}]},"type":"assistant"}"#,
            #"{"message":{"content":[{"type":"thinking","thinking":"hmm"}]},"type":"assistant"}"#,
            #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"a helper talking"}]}}"#,
            #"{"type":"custom-title","customTitle":"Green button"}"#, "broken {",
        ]
        var f = AgentFileFacts()
        let said = AgentTranscript.read(Data(lines.joined(separator: "\n").utf8), into: &f)
        #expect(said.map(\.text) == ["make the button green", "Done: it is green."])
        #expect(said.map(\.you) == [true, false])
        #expect(f.title == "Green button" && f.firstWords == "make the button green" && f.branch == "main" && f.model == "claude-x" && f.turns == 1)
    }

    @Test func listPutsTheUrgentFirst() {
        var book = AgentBook()
        let chats = [chat("old", at: 1), chat("done", .done, at: 5), chat("work", .working, at: 9), chat("need", .needsYou, at: 2), chat("new", at: 8)]
        #expect(AgentBoard.list(chats, book: book, filter: .all).map(\.id) == ["need", "work", "done", "new", "old"])
        book.togglePin("old")
        #expect(AgentBoard.list(chats, book: book, filter: .all).map(\.id) == ["need", "work", "done", "old", "new"])
        #expect(AgentBoard.list(chats, book: book, filter: .pinned).map(\.id) == ["old"])
        book.tidied.insert("new")
        #expect(!AgentBoard.list(chats, book: book, filter: .all).contains { $0.id == "new" })
        #expect(AgentBoard.list(chats, book: book, filter: .tidied).map(\.id) == ["new"])
        #expect(AgentBoard.list(chats, book: book, filter: .all, search: "NEW").map(\.id) == ["new"], "A search finds the tidied ones too")
        #expect(AgentBoard.list(chats, book: book, filter: .all, search: "zebra", hits: ["done"]).map(\.id) == ["done"])
    }

    @Test func projectsCountAndLooseGoesLast() {
        let chats = [chat("a", .needsYou, at: 1), chat("b", at: 2), chat("c", folder: "", at: 99), chat("d", folder: "/Users/x/game", at: 50)]
        let p = AgentBoard.projects(chats, book: AgentBook())
        #expect(p.map(\.name) == ["game", "site", AgentProject.loose])
        #expect(p[1].count == 2 && p[1].needs == 1)
    }

    @Test func everyChatHasItsOwnGremletAndKeepsIt() {
        var book = AgentBook()
        let cast = (0..<20).map { "g\($0)" }, chats = (0..<20).map { chat("chat\($0)") }
        book.assign(chats, from: cast)
        #expect(Set(chats.map { book.keepers[$0.id]! }).count == 20)
        let before = book.keepers
        book.assign(chats.reversed(), from: cast)
        #expect(book.keepers == before)
        // The one beside it on the desktop wins, and nobody else keeps that Gremlet.
        let taken = before["chat3"]!
        book.assign(chats, from: cast, beside: ["chat7": taken])
        #expect(book.keepers["chat7"] == taken && Set(chats.map { book.keepers[$0.id]! }).count == 20)
        // More chats than Gremlets: they share instead of going without.
        book.assign((0..<50).map { chat("more\($0)") }, from: cast)
        #expect(book.keepers["more49"] != nil)
    }

    @Test func nextWaitingGoesRound() {
        let chats = [chat("a", .needsYou, at: 3), chat("b", .needsYou, at: 1), chat("c", .working, at: 0)]
        let b = AgentBook()
        #expect(AgentBoard.nextWaiting(chats, book: b)?.id == "b")
        #expect(AgentBoard.nextWaiting(chats, book: b, after: "b")?.id == "a")
        #expect(AgentBoard.nextWaiting(chats, book: b, after: "a")?.id == "b")
        #expect(AgentBoard.nextWaiting([], book: b) == nil)
    }

    @Test func plansMoveAlongAndTheBookSurvives() throws {
        var b = AgentBook()
        b.plans = [.init(id: "p", text: "Ship it", lane: .now, at: 1)]
        b.shift("p", by: -1); #expect(b.plans[0].lane == .now)
        b.shift("p", by: 1); #expect(b.plans[0].lane == .next)
        #expect(try JSONDecoder().decode(AgentBook.self, from: JSONEncoder().encode(b)) == b)
        #expect(try JSONDecoder().decode(AgentBook.self, from: Data("{}".utf8)) == AgentBook())
        #expect(AgentBoard.age(100, now: 100 + 7200) == "2 h")
    }

    @Test func theBoardGroupsEveryoneByProject() {
        func c(_ id: String, _ f: String, _ s: AgentChat.State, _ at: Double, _ src: AgentChat.Source = .app) -> AgentChat { AgentChat(id: id, conversation: id, source: src, title: id, folder: f, state: s, lastActive: at) }
        var gone = c("old", "/p/shop", .idle, 9); gone.archived = true
        let g = AgentBoard.groups([c("main", "/p/Agents", .working, 99, .here), c("mate-a", "/p/shop", .idle, 1, .here), c("s1", "/p/shop", .idle, 5), c("t1", "/p/trail", .working, 2),
                                   c("n1", "/p/notes", .needsYou, 1), c("l1", "", .idle, 50), gone], book: AgentBook(), leads: ["mate-a"], main: "main")
        #expect(g.map(\.name) == ["notes", "trail", "shop", AgentProject.loose], "Needs you, working, then the latest; loose ones last")
        #expect(g[2].lead?.id == "mate-a" && g[2].chats.map(\.id) == ["s1"] && g[2].up == 0 && g[1].up == 1)
        #expect(g[1].lead == nil)
    }
    @Test func readsClaudesNoteAboutASubAgent() {
        #expect(SubAgent.parse(Data(#"{"agentType":"Explore","description":"Find the cart","finished":true}"#.utf8), id: "a") == SubAgent(id: "a", what: "Find the cart", back: true))
        #expect(SubAgent.parse(Data(#"{"agentType":"Explore"}"#.utf8), id: "a") == SubAgent(id: "a", what: "Explore"))
        #expect(SubAgent.parse(Data("x".utf8), id: "a") == nil)
    }

    @Test func aShortNameDoesntStopMidPhrase() {
        #expect(AgentBoard.short("Order page for the bakery") == "Order page")
        #expect(AgentBoard.short("Menu page with photos") == "Menu page with photos")
        #expect(AgentBoard.short("What to look for") == "What to look for")
        #expect(AgentBoard.short("") == "")
    }
}
