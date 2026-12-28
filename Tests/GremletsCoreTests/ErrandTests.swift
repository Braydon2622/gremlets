import Foundation
import Testing
@testable import GremletsCore

@Suite struct ErrandTests {
    let now = 1_000_000.0
    func job(_ chat: String = "local_a", _ text: String = "Fix the menu") -> Errand { Errand(text: text, chat: chat, name: "Menu", project: "bakery", at: now) }
    func chat(_ id: String, _ t: String, _ s: AgentChat.State, _ at: Double, _ src: AgentChat.Source = .app, folder: String = "/p/bakery", note: String? = nil) -> AgentChat {
        var c = AgentChat(id: id, conversation: "c-" + id, source: src, title: t, folder: folder, note: note, lastActive: at); c.state = s; return c
    }

    @Test func deliveredWorkedOnAnswered() {
        var e = job()
        do { let r = e.follow(.init(pending: true, state: .idle, lastActive: 0), now: now + 1); #expect(!r) }; #expect(e.state == .sending)
        do { let r = e.follow(.init(pending: false, state: .working, lastActive: now + 5), now: now + 5); #expect(!r) }; #expect(e.state == .working && e.begun == now)   // counts from the typing: a quick answer isn't missed
        do { let r = e.follow(.init(pending: false, state: .needsYou, approval: true, lastActive: now + 9), now: now + 9); #expect(!r) }   // an approval isn't the answer
        do { let r = e.follow(.init(pending: false, state: .done, lastActive: now + 20), now: now + 20); #expect(r) }
        e.answered("All done.", asks: false, now: now + 20); #expect(e.state == .done && !e.isOpen)
        do { let r = e.follow(.init(pending: false, state: .working, lastActive: now + 30), now: now + 30); #expect(!r) }; #expect(e.state == .done)
    }
    @Test func aHeldMessageIsStuckUntilItGoes() {
        var e = job()
        _ = e.follow(.init(pending: true, held: "Switched away", state: .idle, lastActive: 0), now: now + 1); #expect(e.state == .stuck && e.why == "Switched away")
        _ = e.follow(.init(pending: true, state: .idle, lastActive: 0), now: now + 2); #expect(e.state == .sending && e.why == nil)
        // Taken away without having been sent: still stuck, not "working".
        var f = job(); f.stop("Held", now: now); do { let r = f.follow(.init(pending: false, state: .idle, lastActive: 0), now: now + 3); #expect(!r) }; #expect(f.state == .stuck)
    }
    @Test func aQuestionYouAnswerInClaude() {
        var e = job(); e.working(now); e.answered("Red or blue?", asks: true, now: now + 5)
        do { let r = e.follow(.init(pending: false, state: .needsYou, lastActive: now + 5), now: now + 60); #expect(!r) }; #expect(e.state == .asks)
        _ = e.follow(.init(pending: false, state: .working, lastActive: now + 70), now: now + 70); #expect(e.state == .working && e.begun == now + 70 && e.result == nil)
    }
    @Test func quietForTooLong() {
        var e = job(); e.working(now)
        e.quiet(lastActive: now + 10, now: now + 300); #expect(e.state == .working)
        do { let r = e.follow(.init(pending: false, state: .idle, lastActive: 5), now: now + 700); #expect(r) }; e.quiet(lastActive: 5, now: now + 700); #expect(e.state == .stuck)
    }
    @Test func hangingIsNoticedButALongBuildIsNot() {
        func see(_ still: Double, _ tool: Bool = false, _ at: Double = 1_000_010) -> Errand.Sight { .init(pending: false, state: .working, lastActive: at, still: still, tool: tool) }
        var e = job(); e.working(now)
        _ = e.follow(see(1700), now: now + 1700); #expect(e.state == .working)
        _ = e.follow(see(2400, true), now: now + 2400); #expect(e.state == .working)
        _ = e.follow(see(1900), now: now + 2500); #expect(e.state == .stuck && e.why?.contains("31 minutes") == true)
        _ = e.follow(see(1950), now: now + 2550); #expect(e.state == .stuck)              // still not moving
        _ = e.follow(see(0, false, now + 2600), now: now + 2600); #expect(e.state == .working && e.begun == now && e.hung == nil)
        var s = Stillness(); s.look(1, busy: true, now: 0); s.look(1, busy: true, now: 20); s.look(1, busy: true, now: 30_000); #expect(s.still == 80)   // a Mac that slept
        s.look(2, busy: true, now: 30_020); #expect(s.still == 0)
        let l = Hub.cards([chat("local_a", "Menu", .working, now)], [], main: nil, still: ["local_a": 700], now: now); #expect(l[0].quiet == 700)
    }
    @Test func whatTheChatSaysDecides() {
        var e = job(); e.working(now); e.read(.partway, lastActive: now + 10, now: now + 30); #expect(e.state == .working)
        e.read(.partway, lastActive: now + 10, now: now + 90); #expect(e.state == .stuck && e.why?.contains("middle") == true)
        e.read(.answer("Now it's done."), lastActive: now + 100, now: now + 101); #expect(e.state == .done)
        var f = job(); f.working(now); f.read(.trouble(kind: "rate_limit", "Resets at 5"), lastActive: now, now: now + 10); #expect(f.state == .stuck && f.why?.contains("limit") == true)
        var g = job(); g.working(now); g.read(.answer("Red or blue?"), lastActive: now + 5, now: now + 5); #expect(g.state == .asks)
        g.read(.answer("Red or blue?"), lastActive: now + 9, now: now + 9); #expect(g.state == .asks)
        g.read(.nothing, next: .init(role: .you, text: "Red", at: now + 20), lastActive: now + 21, now: now + 21); #expect(g.state == .working && g.asked == "Red" && g.begun == now + 20)
    }
    @Test func aLimitIsAPauseNotACrash() {
        var e = job(); e.working(now); e.pause(until: now + 3600, "You've hit your limit", now: now); #expect(e.state == .stuck && e.tries == 0 && !e.mayResume(now + 3600) && e.mayResume(now + 3700))
        var f = job(); f.working(now); f.pause(until: now + 5 * 86400, "Weekly limit reached", now: now); #expect(f.pausedUntil == nil && !f.mayResume(now + 6 * 86400))
        #expect(Errand.isLimit("You've hit your limit. It resets at 5pm.") && !Errand.isLimit("Something broke"))
    }
    @Test func jobsSavedBeforeThisStillOpen() throws {
        var j = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(job())) as? [String: Any]); for k in ["asked", "pausedUntil", "hung"] { j[k] = nil }
        #expect(try JSONDecoder().decode(Errand.self, from: JSONSerialization.data(withJSONObject: j)).text == "Fix the menu")
        #expect(try JSONDecoder().decode(Outgoing.self, from: Data(#"{"id":"a","chat":"local_1","text":"go","at":1}"#.utf8)).ready(5))
    }
    @Test func startsAgainTwiceAtMostAndNotForOldJobs() {
        var e = job(); e.working(now); #expect(e.mayRestart(now + 60)); e.tries = Errand.mostTries; #expect(!e.mayRestart(now + 60))
        var f = job(); f.working(now); #expect(!f.mayRestart(now + 90000)); f.answered("Which?", asks: true, now: now); #expect(!f.mayRestart(now + 60))
    }
    @Test func shortTitles() {
        #expect(Errand.short("Fix the menu page. Then tell me.") == "Fix the menu page")
        #expect(Errand.short("Can you check the oven times? They look off") == "Can you check the oven times?")
        let l = Errand.short("Look into why the approvals for the bakery come up so very often and cut them down a lot"); #expect(l.count <= 61 && l.hasSuffix("…") && !l.contains("oft…"))
        #expect(Errand(title: " Oven times ", text: "x", chat: "a", name: "", project: "", at: 0).title == "Oven times")
    }
    @Test func oldOnesAreDroppedOpenOnesNever() {
        var a = job("a"), b = job("b"); a.answered("ok", asks: false, now: now); b.working(now)
        #expect(Errand.kept([a, b], now: now + 20 * 86400).map(\.chat) == ["b"])
        #expect(try! JSONDecoder().decode([Errand].self, from: JSONEncoder().encode([a, b])) == [a, b])
    }

    @Test func everythingOnTheHubOnce() {
        var e = job("local_a"); e.working(now); var d = job("local_b"); d.answered("Ready.", asks: false, now: now + 5); var s = job("mate-x"); s.stop("Hit the limit", now: now)
        let l = Hub.cards([chat("main", "Hub", .working, now, .here), chat("local_a", "Menu", .needsYou, now, note: "Red?"), chat("local_b", "Oven", .done, now), chat("local_c", "Trail", .working, now), chat("local_d", "Old", .idle, now)], [e, d, s], main: "main", now: now + 10)
        #expect(l.map(\.chat) == ["local_a", "mate-x", "local_c", "local_b"]); #expect(l.map(\.kind) == [.waiting, .stuck, .working, .finished])
        #expect(Hub.headline(l) == "1 working, 2 wait for you"); #expect(Hub.headline([]) == "All quiet. What's next?")
        d.seen = true; #expect(!Hub.cards([], [d], main: nil, now: now).contains { $0.errand == d.id })
    }
    @Test func onlyPlainQuestionsGetYesAndNo() {
        for q in ["Want me to push it?", "All 3 tests pass. Should I merge it into main?", "Reply yes to merge it, or no to hold it", "It's ready, do you want it live?"] { #expect(Hub.yesNo(q), "\(q)") }
        for q in ["Should I start now, or wait for your notes?", "Which one should I use?", "Should it be red?", "Done.", "Should I push it? And which name?"] { #expect(!Hub.yesNo(q), "\(q)") }
        #expect(!Hub.yesNo(nil))
    }
    @Test func namesHoweverTheyreWritten() {
        #expect(Hub.sameName("Harbor: puzzle game", "\"Harbor puzzle game\"")); #expect(!Hub.sameName("Menu", "Menu page"))
        let l = [chat("a", "One", .idle, now), chat("b", "Old", .idle, now - 9 * 86400), chat("t", "Term", .idle, now, .terminal), chat("z", "Other", .idle, now, folder: "/p/trail")]
        #expect(Hub.only("Bakery", in: l, now: now)?.id == "a"); #expect(Hub.only("bakery", in: l + [chat("c", "Two", .idle, now)], now: now) == nil)
    }
    @Test func handingOverWithATitle() {
        let r = TeamReply("On it.\n\nHand to Desktop fighting game with Naruto and Avatar style: [Faster map] Make the map load faster.\nHand to Moss: check it")
        #expect(r.hands.map(\.title) == ["Faster map", nil]); #expect(r.hands.map(\.text) == ["Make the map load faster.", "check it"]); #expect(r.hands[0].name == "Desktop fighting game with Naruto and Avatar style"); #expect(r.text == "On it.")
    }
    @Test func theMainChatKnowsWhatsStillOut() {
        var e = job(); e.stop("Hit the limit", now: now); var d = job("b", "Bake bread"); d.answered("ok", asks: false, now: now)
        let t = Team().news([chat("a", "Menu: new", .working, now)], alone: [], plans: [], errands: [e, d], now: now)
        #expect(t.contains("Fix the menu, with Menu: stopped. Hit the limit")); #expect(t.contains("- Bake bread, from Menu: ok"))
        #expect(Team().news([chat("old", "Kite game", .idle, now - 9 * 86400)], alone: [], plans: [], errands: [], now: now).contains("\"Kite game\"")); #expect(t.contains("\"Menu new\""))
    }
}
