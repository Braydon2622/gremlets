import Foundation
import Testing
@testable import GremletsCore

@Suite struct TeamTests {
    let names = ["a": "Moss", "b": "Pebble", "c": "Moss 2"]
    func team() -> Team {
        var t = Team()
        t.mates = [Teammate(id: "a", name: "Moss", job: "Looks after the shop.", folder: "/Users/x/shop", at: 1), Teammate(id: "b", name: "Pebble", folder: "/Users/x/trail", at: 1)]
        return t
    }
    func json(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:] }

    func led() -> Team {
        var t = team(), l = Teammate(id: "l", name: "Rustle", folder: "/Users/x/Library/Application Support" + Team.leadFolder, at: 1)
        l.leads = true; t.mates.insert(l, at: 0); return t
    }
    @Test func theLeadKnowsWhoIsMeant() {
        let t = led()
        #expect(t.lead?.id == "l")
        #expect(t.who("moss")?.id == "a" && t.who(" Trail ")?.id == "b")
        #expect(t.who("Rustle") == nil && t.who("Zed") == nil, "It never hands work to itself")
        #expect(AgentProject.root(l(t).folder, home: "/Users/x") == nil, "Its own folder is no project")
    }
    func l(_ t: Team) -> Teammate { t.lead! }
    @Test func anAtSignGoesStraightThere() {
        var t = led(); t.mates.append(Teammate(id: "c", name: "Moss 2", folder: "/Users/x/shop", at: 1))
        #expect(t.addressed("@Moss 2 check it")?.id == "c")
        #expect(t.addressed("@moss, check it")?.text == "check it")
        #expect(t.addressed("@trail: go")?.id == "b")
        #expect(t.addressed("@Mossy go") == nil && t.addressed("@Moss") == nil && t.addressed("ask @Moss") == nil && t.addressed("@Rustle hi") == nil)
    }
    @Test func theLeadHandsOutAndOthersDoNotSeeIt() {
        let t = led(), b = t.brief(l(t))
        #expect(b.contains("Hand to Name:") && b.contains("Add to tasks:") && !b.contains("Looks after the shop"))
        #expect(!t.brief(t.mates[1]).contains("Rustle"))
        let r = TeamReply("Moss has it.\nHand to Moss: fix the cart\nHand to trail: look at the map\nAdd to tasks: Order boxes")
        #expect(r.text == "Moss has it." && r.hands.map(\.name) == ["Moss", "trail"] && r.tasks == ["Order boxes"])
        #expect(TeamReply("```\nAdd to tasks: no\n```").tasks.isEmpty)
    }
    @Test func aLeadSplitsItsWorkAndNeverAsksForPasswords() {
        let t = led(), b = t.brief(t.mates[1])
        #expect(b.contains("Agent tool") && b.contains("Never ask them to write a password"))
        #expect(!t.brief(l(t)).contains("Agent tool"), "The main chat hands work out and does none")
    }
    @Test func aChatBroughtInDoesNotLeadTheProject() {
        var t = Team(), x = Teammate(id: "x", name: "Fix the cart", folder: "/Users/x/shop", at: 0)
        x.from = "local_1"; t.mates = [x]
        #expect(t.who("shop") == nil && t.who("fix the cart")?.id == "x" && t.addressed("@shop hi") == nil)
        #expect(Team.called("@Fix the cart now go", [("Fix", "a"), ("Fix the cart", "b")])?.id == "b")
        #expect(Team.called("@Fix the cart: go", [("Fix the cart", "b")])?.text == "go")
    }
    @Test func theNewsSaysWhereThingsStand() {
        let t = led()
        var mine = AgentChat(id: "mate-a", conversation: "1", source: .here, title: "Moss", folder: "/Users/x/shop", state: .needsYou, note: "May I install it?", lastActive: 90)
        let old = AgentChat(id: "o", conversation: "2", source: .terminal, title: "Ancient", folder: "/Users/x/old", lastActive: 1)
        let other = AgentChat(id: "p", conversation: "3", source: .terminal, title: "Map", folder: "/Users/x/trail", state: .working, lastActive: 1)
        let n = t.news([mine, old, other], alone: ["bakery"], plans: [.init(id: "p", text: "Ship it", lane: .next, at: 1), .init(id: "q", text: "Old thing", lane: .done, at: 1)], now: 1_000_000)
        #expect(n.contains("needs you") && n.contains("May I install it?") && n.contains("\"Map\"") && n.contains("bakery") && n.contains("[Next] Ship it"))
        #expect(!n.contains("Ancient") && !n.contains("Old thing"))
        mine.source = .here
        #expect(t.news([], alone: [], plans: [], now: 1).contains("nobody yet"))
    }
    @Test func aTeamFromBeforeTheLeadStillOpens() throws {
        let d = try JSONEncoder().encode(team())
        #expect(!String(decoding: d, as: UTF8.self).contains("leads"))
        #expect(try JSONDecoder().decode(Team.self, from: d).lead == nil)
    }

    @Test func aRoomTakesTurnsAndStops() {
        var r = Room(name: "r", members: ["a", "b"])
        r.youSay("Which date?", names: names, at: 1)
        #expect(r.queue == ["a", "b"] && r.left == 4)
        r.reply("a", "Friday. @Pebble?", names: names, at: 2)
        #expect(r.queue == ["b"])
        #expect(r.turn(for: "b", names: names).contains("Moss: Friday"))
        r.reply("b", "@Moss Monday is safer", names: names, at: 3)
        #expect(r.queue == ["a"])
        #expect(!r.turn(for: "a", names: names).contains("Friday"), "It isn't told its own words")
        r.reply("a", "Fine.\nDecided: we ship on Monday.", names: names, at: 4)
        #expect(r.queue.isEmpty && r.outcome == "we ship on Monday.")
    }
    @Test func aRoomNeverRunsForever() {
        var r = Room(name: "r", members: ["a", "b"]), n = 0
        r.youSay("Go", names: names, at: 1)
        while let w = r.queue.first, n < 50 { r.reply(w, w == "a" ? "@Pebble hm" : "@Moss hm", names: names, at: 2); n += 1 }
        #expect(n == 4)
        #expect(Room.most(20) == 8)
    }
    @Test func passSaysNothing() {
        var r = Room(name: "r", members: ["a", "b"])
        r.youSay("Hello @Pebble", names: names, at: 1)
        #expect(r.queue == ["b"])
        r.reply("b", "PASS.", names: names, at: 2)
        #expect(r.said.count == 1 && r.queue.isEmpty)
    }
    @Test func mentionsAreWholeNames() {
        #expect(Room.mentioned("ask @Pebble then @moss.", members: ["a", "b"], names: names) == ["b", "a"])
        #expect(Room.mentioned("@Mossy", members: ["a"], names: names).isEmpty)
    }

    @Test func aJobStopsForYourOK() {
        var j = TeamJob(text: "Gift cards", playbook: Playbook(name: "p", steps: [.init("Plan", yourOK: true), .init("Build", owner: "b"), .init("Check")]), mate: "a", at: 1)
        #expect(j.owner == "a" && j.message().contains("Step 1 of 3: Plan"))
        j.finished("the plan")
        #expect(j.state == .yourOK && j.step == 0)
        j.finished("late")
        #expect(j.results == ["the plan"], "Nothing moves until you answer")
        j.again(); #expect(j.state == .working && j.results.isEmpty && j.message(note: "cheaper").contains("Change this: cheaper"))
        j.finished("plan 2"); j.approve()
        #expect(j.owner == "b" && j.message().contains("plan 2"), "A new owner hears how the step before went")
        j.finished("built"); j.finished("checked")
        #expect(j.state == .done && j.results.count == 3)
    }

    @Test func timersGoOffOnce() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let day = Date(timeIntervalSince1970: 1_798_156_800) // a midnight
        func at(_ h: Int, _ m: Int) -> Date { c.date(bySettingHour: h, minute: m, second: 5, of: day)! }
        var t = TeamTimer(mate: "a", text: "x", hour: 9, minute: 0, days: [], at: day.timeIntervalSince1970)
        #expect(!t.isDue(at(8, 59), calendar: c) && t.isDue(at(9, 0), calendar: c) && t.isDue(at(9, 20), calendar: c) && !t.isDue(at(12, 0), calendar: c))
        t.last = at(9, 0).timeIntervalSince1970
        #expect(!t.isDue(at(9, 1), calendar: c))
        let made = TeamTimer(mate: "a", text: "x", hour: 9, minute: 0, days: [], at: at(9, 10).timeIntervalSince1970)
        #expect(!made.isDue(at(9, 11), calendar: c), "Set after today's time: not today")
        let other = TeamTimer(mate: "a", text: "x", hour: 9, minute: 0, days: [c.component(.weekday, from: day) % 7 + 1], at: 0)
        #expect(!other.isDue(at(9, 0), calendar: c))
    }

    @Test func theBriefHasTheRightLessons() {
        var t = team()
        t.about = "Plain words."
        t.lessons = [Lesson(text: "Never use red", at: 1), Lesson(text: "Prices in dollars", project: "shop", at: 1), Lesson(text: "Metres, not feet", project: "trail", at: 1)]
        let b = t.brief(t.mates[0])
        #expect(b.contains("You are Moss") && b.contains("Looks after the shop.") && b.contains("Plain words.") && b.contains("Never use red") && b.contains("Prices in dollars"))
        #expect(!b.contains("Metres") && b.contains("- Pebble (trail)"))
        #expect(t.brief(t.mates[0], room: Room(name: "Launch", members: ["a", "b"])).contains("don't change any files"))
    }
    @Test func leavingIsClean() {
        var t = team()
        t.rooms = [Room(name: "r", members: ["a", "b"])]; t.books[0].steps[1].owner = "a"; t.timers = [TeamTimer(mate: "a", text: "x", hour: 1, minute: 1, days: [], at: 0)]
        t.jobs = [TeamJob(text: "j", playbook: t.books[0], mate: "a", at: 0)]
        #expect(t.free("Moss") == "Moss 2" && t.free("Fern") == "Fern")
        t.letGo("a")
        #expect(t.mates.count == 1 && t.rooms[0].members == ["b"] && t.books[0].steps[1].owner == nil && t.timers.isEmpty && t.jobs[0].state == .stuck)
    }

    @Test func repliesGiveUpTheirNotes() {
        let r = TeamReply("All done.\n/Users/x/shop/out/shot one.png\n**Lesson:** Prices in dollars.\nHand to Pebble: update the map")
        #expect(r.text == "All done.\n/Users/x/shop/out/shot one.png")
        #expect(r.lesson == "Prices in dollars." && r.hands == [.init(name: "Pebble", text: "update the map")] && r.pictures == ["/Users/x/shop/out/shot one.png"])
        #expect(TeamReply("see https://a.b/c.png").pictures.isEmpty)
        #expect(TeamReply("Here:\n`/Users/x/final look/v4 files (test)/2 Golem.jpg`").pictures == ["/Users/x/final look/v4 files (test)/2 Golem.jpg"])
        #expect(TeamReply("```\nLesson: not one\n```").lesson == nil)
    }

    @Test func readsWhatClaudeSends() throws {
        func p(_ s: String) -> [LiveEvent] { LiveLine.parse(Data(s.utf8)) }
        #expect(p(#"{"type":"system","subtype":"init","session_id":"s1","cwd":"/x","apiKeySource":"none"}"#) == [.started(conversation: "s1", folder: "/x", key: false)])
        #expect(p(#"{"type":"system","subtype":"init","session_id":"s1","cwd":"/x","apiKeySource":"ANTHROPIC_API_KEY"}"#) == [.started(conversation: "s1", folder: "/x", key: true)])
        #expect(p(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}},"parent_tool_use_id":null}"#) == [.typing("Hi")])
        #expect(p(#"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"Yo"},{"type":"tool_use","name":"Read","input":{"file_path":"/x/a"}}]}}"#) == [.said("Yo"), .tool(name: "Read", detail: "/x/a")])
        #expect(p(#"{"type":"assistant","parent_tool_use_id":"t","message":{"content":[{"type":"text","text":"helper talk"}]}}"#).isEmpty)
        #expect(p(#"{"type":"result","subtype":"success","is_error":false}"#) == [.done(error: nil)])
        #expect(p(#"{"type":"result","subtype":"success","is_error":true,"result":"Limit reached"}"#) == [.done(error: "Limit reached")])
        #expect(p("not json").isEmpty)
        #expect(p(#"{"type":"system","subtype":"task_started","task_id":"a1","tool_use_id":"t","description":"Check the  prices","task_type":"local_agent"}"#) == [.sent(SubAgent(id: "a1", what: "Check the prices"))])
        #expect(p(#"{"type":"system","subtype":"task_started","task_id":"b1","description":"npm run dev","task_type":"local_bash"}"#).isEmpty, "Only sub-agents count")
        #expect(p(#"{"type":"system","subtype":"task_notification","task_id":"a1","status":"completed","summary":"ok"}"#) == [.back(sub: "a1")])
        #expect(p(#"{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_id":"a1"},{"task_id":"a2"}]}"#) == [.away(subs: ["a1", "a2"])])
    }
    @Test func answersAnAsk() throws {
        let l = #"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Write","input":{"file_path":"/x/a.txt","content":"hi"},"tool_use_id":"t1","permission_suggestions":[{"type":"setMode","mode":"acceptEdits","destination":"session"},{"type":"addRules","destination":"userSettings"}]}}"#
        guard case .ask(let a)? = LiveLine.parse(Data(l.utf8)).first else { Issue.record("no ask"); return }
        #expect(a.canKeep && a.call == "t1" && !a.title.isEmpty)
        let yes = json(LiveLine.allow(a, forNow: true)), r = (yes["response"] as? [String: Any])?["response"] as? [String: Any]
        #expect((yes["response"] as? [String: Any])?["request_id"] as? String == "r1" && r?["behavior"] as? String == "allow")
        #expect((r?["updatedInput"] as? [String: Any])?["content"] as? String == "hi")
        let kept = r?["updatedPermissions"] as? [[String: Any]]
        #expect(kept?.count == 1 && kept?.first?["destination"] as? String == "session", "Never writes to your settings")
        #expect(((json(LiveLine.deny(a))["response"] as? [String: Any])?["response"] as? [String: Any])?["behavior"] as? String == "deny")
        let q = #"{"type":"control_request","request_id":"r2","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"Tea?","options":[{"label":"Yes"},{"label":"No"}],"multiSelect":false}]},"tool_use_id":"t2"}}"#
        guard case .ask(let b)? = LiveLine.parse(Data(q.utf8)).first else { Issue.record("no question"); return }
        #expect(b.questions == [.init(text: "Tea?", options: ["Yes", "No"], many: false)])
        let c = ((json(LiveLine.choose(b, ["Tea?": "Yes"]))["response"] as? [String: Any])?["response"] as? [String: Any])?["updatedInput"] as? [String: Any]
        #expect((c?["answers"] as? [String: String]) == ["Tea?": "Yes"] && c?["questions"] != nil)
    }
    @Test func showsThePictureItAsksAbout() {
        func ask(_ tool: String, _ path: String) -> LiveAsk? {
            let l = "{\"type\":\"control_request\",\"request_id\":\"r\",\"request\":{\"subtype\":\"can_use_tool\",\"tool_name\":\"\(tool)\",\"input\":{\"file_path\":\"\(path)\"},\"tool_use_id\":\"t\"}}"
            if case .ask(let a)? = LiveLine.parse(Data(l.utf8)).first { return a }; return nil
        }
        #expect(ask("Read", "/tmp/ref0.JPG")?.picture == "/tmp/ref0.JPG" && ask("Read", "/tmp/a.txt")?.picture == nil && ask("Write", "/tmp/a.png")?.picture == nil)
        var n = BoardNote(at: 0, name: "x"); n.asks = [.init(id: "1", key: "k", name: "n", title: "Read a.jpg", picture: Data(count: 60_000))]
        #expect(n.fitted().asks[0].picture != nil && n.fitted(20_000).asks[0].picture == nil)
    }
    @Test func startsClaudeTheRightWay() {
        var m = Teammate(id: "abcdef", name: "Moss 2", folder: "/x", at: 0)
        #expect(!LiveLine.arguments(m, brief: "b", conversation: nil).contains { $0.contains("bypass") || $0.contains("skip-permissions") })
        m.ownCopy = true
        #expect(LiveLine.arguments(m, brief: "b", conversation: nil).last == "--worktree=gremlet-moss-2-abcd")
        #expect(LiveLine.arguments(m, brief: "b", conversation: "s", branchOff: true).suffix(3) == ["--resume", "s", "--fork-session"])
        // A chat of its own gets its id from us; carrying on never does.
        #expect(LiveLine.arguments(m, brief: "b", conversation: nil, newID: "n").contains("n") && !LiveLine.arguments(m, brief: "b", conversation: "s", newID: "n").contains("n"))
        #expect(LiveLine.arguments(m, brief: "b", conversation: "s", branchOff: true, newID: "n").contains("n"))
        m.trust = .auto
        #expect(LiveLine.arguments(m, brief: "b", conversation: nil).contains("auto") && !LiveLine.arguments(m, brief: "b", conversation: nil, talkOnly: true).contains("auto"))
        let sw = json(LiveLine.trust(.auto, id: "x"))["request"] as? [String: Any]
        #expect(sw?["subtype"] as? String == "set_permission_mode" && sw?["mode"] as? String == "auto")
        m.trust = .edit
        let talk = LiveLine.arguments(m, brief: "b", conversation: nil, talkOnly: true)
        #expect(talk.contains("manual") && talk.contains("Bash,Edit,Write,NotebookEdit") && !talk.contains { $0.hasPrefix("--worktree") })
    }
}
