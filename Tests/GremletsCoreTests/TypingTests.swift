import Foundation
import Testing
@testable import GremletsCore

/// While you type to an AI, its helper and everyone else keep clear of the text.
@Suite struct TypingTests {
    let scr = Rect(x: 0, y: 0, w: 1440, h: 860)
    let chat = WindowInfo(id: 5, frame: Rect(x: 100, y: 40, w: 1000, h: 700))
    let other = WindowInfo(id: 6, frame: Rect(x: 1130, y: 60, w: 280, h: 300))
    let box = TextBox(minX: 300, maxX: 800, up: 90)

    func world(_ seed: UInt64 = 3, windows: [WindowInfo]? = nil, gremlets: Int = 1) -> (World, [Creature]) {
        let w = World(seed: seed)
        w.gardenInMoss = true
        w.setEnvironment(screens: [scr], windowsFrontToBack: windows ?? [chat, other])
        let cs = (0..<gremlets).map { w.spawn(testSpecies(scale: 10), at: Vec2(300 + Double($0) * 90, 10)) }
        settle(w, 1)
        w.textBoxes = [5: box]
        return (w, cs)
    }

    // MARK: While you type

    @Test func hopsAsideWhileYouTypeAndComesBack() {
        // The window fills the screen, as on a laptop: no room above it or beside it.
        let full = WindowInfo(id: 5, frame: Rect(x: 0, y: 0, w: 1440, h: 860))
        for seed in 1...8 {
            let (w, _) = world(UInt64(seed), windows: [full])
            w.textBoxes = [5: TextBox(minX: 520, maxX: 800, up: 86)]
            let id = w.startJob(windowID: 5, craft: .garden)!
            let c = w.creature(id: id)!
            settle(w, 15)
            #expect(w.isOnTextBox(c))
            w.typingWindow = 5
            #expect(w.isOverTyping(c), "see-through from the first moment")
            #expect(w.creature(at: Vec2(c.pos.x, c.pos.y + c.size.y / 2)) == nil, "clicks go through it")
            settle(w, 7)
            for i in 0..<(60 * 40) {
                w.step(1.0 / 60)
                if w.isOverTyping(c) || w.isOnTextBox(c) { Issue.record("seed \(seed): over the text \(i / 60)s in, \(c.activity) at \(c.pos)"); break }
            }
            #expect(c.job?.kind == .claude, "still the one helping")
            w.typingWindow = nil
            settle(w, 12)
            #expect(w.isOnTextBox(c) && c.job?.phase == .working, "seed \(seed): back on the box")
        }
    }

    @Test func twoHelpersBothKeepClearAndNotOnTopOfEachOther() {
        let full = WindowInfo(id: 5, frame: Rect(x: 0, y: 0, w: 1440, h: 860))
        let (w, _) = world(4, windows: [full], gremlets: 2)
        w.textBoxes = [5: TextBox(minX: 520, maxX: 800, up: 86)]
        let a = w.creature(id: w.startJob(windowID: 5, craft: .garden)!)!, b = w.creature(id: w.startJob(windowID: 5, craft: .garden)!)!
        settle(w, 20)
        w.typingWindow = 5
        settle(w, 10)
        #expect(!w.isOverTyping(a) && !w.isOverTyping(b))
        #expect(abs(a.pos.x - b.pos.x) > 40, "\(a.pos.x) \(b.pos.x)")
    }

    @Test func doneWhileYouTypeJustLeaves() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        w.finishJob(id); settle(w, 1)
        w.typingWindow = 5
        settle(w, 6)
        #expect(!w.isOnTextBox(c))
        w.endJob(id); settle(w, 10)
        #expect(c.job?.kind != .claude)
    }

    @Test func otherWindowsDontMakeItMove() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        settle(w, 15)
        w.typingWindow = 6
        settle(w, 10)
        #expect(w.isOnTextBox(w.creature(id: id)!))
    }

    @Test func staysOffAHalfWrittenMessage() {
        let full = WindowInfo(id: 5, frame: Rect(x: 0, y: 0, w: 1440, h: 860))
        let (w, _) = world(5, windows: [full])
        w.textBoxes = [5: TextBox(minX: 520, maxX: 800, up: 86)]
        let c = w.creature(id: w.startJob(windowID: 5, craft: .garden)!)!
        settle(w, 15)
        w.typingWindow = 5; settle(w, 8)
        #expect(!w.isOnTextBox(c))
        w.typingStage = .paused
        #expect(w.typingZone == nil, "everything shows again")
        for _ in 0..<(60 * 20) { w.step(1.0 / 60); if w.isOnTextBox(c) { Issue.record("hopped back onto the message"); break } }
    }

    @Test func aShortcutDoesntMakeItGetUp() {
        let (w, _) = world()
        let c = w.creature(id: w.startJob(windowID: 5, craft: .garden)!)!
        settle(w, 15)
        w.typingWindow = 5; w.typingStage = .glance
        settle(w, 5)
        #expect(w.isOnTextBox(c) && w.isOverTyping(c))
    }

    /// The Claude window with its side pane open: the text starts at the window's left edge.
    @Test func smallWindowsAreClearedFromTheirLeftEdge() {
        let small = WindowInfo(id: 5, frame: Rect(x: 433, y: 0, w: 758, h: 753))
        let (w, _) = world(6, windows: [small])
        w.textBoxes = [5: TextBox(minX: 38, maxX: 318, up: 86)]
        let c = w.creature(id: w.startJob(windowID: 5, craft: .garden)!)!
        settle(w, 15)
        w.typingWindow = 5; settle(w, 8)
        #expect(w.typingZone!.minX <= 433 + 38)
        #expect(c.pos.x < 433 || c.pos.x > 433 + 758, "waits beside the window, not over the text: \(c.pos.x)")
    }

    @Test func aBoxReadFromTheAppIsClearedExactly() {
        let (w, _) = world()
        w.textBoxes = [5: TextBox(minX: 300, maxX: 800, up: 90, known: true)]
        w.typingWindow = 5
        #expect(w.typingZone == Rect(x: 370, y: 40, w: 560, h: 180))
    }

    @Test func othersStrollOutOfTheWay() {
        for seed in 1...6 {
            let full = WindowInfo(id: 5, frame: Rect(x: 0, y: 0, w: 1440, h: 860))
            let (w, _) = world(UInt64(seed), windows: [full])
            w.textBoxes = [5: TextBox(minX: 520, maxX: 800, up: 86)]
            w.typingWindow = 5
            let c = w.spawn(testSpecies(scale: 10), at: Vec2(400, 0))
            var clear = false
            for _ in 0..<(60 * 25) where !clear { w.step(1.0 / 60); clear = !w.isOverTyping(c) }
            #expect(clear, "seed \(seed): still at \(c.pos.x)")
        }
    }

    // MARK: Telling that you're typing

    /// Types `keys` keys at 5 a second, checking 4 times a second as the app does.
    private func type(_ t: inout TypingWatch, _ now: inout Double, _ count: inout Double, keys: Double, front: Int? = 5) {
        let end = count + keys
        while count < end { now += 0.25; count += 1.25; t.update(now, count: UInt32(count), front: front) }
    }
    private func wait(_ t: inout TypingWatch, _ now: inout Double, _ count: Double, _ s: Double, front: Int? = 5) {
        let end = now + s
        while now < end { now += 0.25; t.update(now, count: UInt32(count), front: front) }
    }

    @Test func noticesTypingPausingAndSending() {
        var t = TypingWatch(), now = 0.0, count = 100.0
        wait(&t, &now, count, 3)
        #expect(t.window == nil)
        type(&t, &now, &count, keys: 30)
        #expect(t.window == 5 && t.stage == .writing && t.keys >= 28)
        wait(&t, &now, count, 10)
        #expect(t.window == 5 && t.stage == .paused, "a half-written message")
        type(&t, &now, &count, keys: 10)
        #expect(t.stage == .writing && t.keys >= 36)
        t.sent(now); wait(&t, &now, count, 1.5)
        #expect(t.window == nil && t.keys == 0)
        type(&t, &now, &count, keys: 30); wait(&t, &now, count, 70)
        #expect(t.window == nil, "left alone for a minute: back to the box")
    }

    @Test func anotherChatStartingDoesntInterrupt() {
        var t = TypingWatch(), now = 0.0, count = 0.0
        wait(&t, &now, count, 2)
        type(&t, &now, &count, keys: 20)
        t.sent(now); type(&t, &now, &count, keys: 20)
        #expect(t.window == 5 && t.stage == .writing && t.keys >= 38)
    }

    @Test func keysInOtherAppsDontCount() {
        var t = TypingWatch(), now = 0.0, count = 0.0
        wait(&t, &now, count, 2)
        type(&t, &now, &count, keys: 40, front: nil)
        wait(&t, &now, count, 1)
        #expect(t.window == nil, "only just switched to the chat")
        type(&t, &now, &count, keys: 20)
        wait(&t, &now, count, 1, front: nil)
        #expect(t.window == 5 && t.stage == .paused, "looking something up mid-message")
    }

    @Test func theFirstKeyMakesWay() {
        var t = TypingWatch()
        t.update(0, count: 7, front: 5); t.update(0.1, count: 7, front: 5)
        #expect(t.window == nil)
        t.update(0.2, count: 8, front: 5)
        #expect(t.window == 5 && t.stage == .glance)
    }

    /// The moss opens up over the chat box and nowhere else.
    @Test func onlyTheChatBoxIsCleared() {
        let w = World(seed: 2)
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1440, h: 860)], windowsFrontToBack: [WindowInfo(id: 5, frame: Rect(x: 100, y: 40, w: 1000, h: 700))])
        w.textBoxes = [5: TextBox(minX: 300, maxX: 800, up: 90, known: true)]
        #expect(w.chatBoxZone == nil)
        w.typingWindow = 5; w.typingStage = .glance
        let z = w.chatBoxZone!
        #expect(z.minX >= 380 && z.maxX <= 920 && z.minY < 40 && z.maxY < 170)
        w.textBoxes = [5: TextBox(minX: 300, maxX: 800, up: 90)]
        w.typedKeys = 5; let small = w.chatBoxZone!.h
        w.typedKeys = 400; #expect(w.chatBoxZone!.h > small, "a long message pushes the box up")
        w.typingStage = .paused; #expect(w.chatBoxZone == nil)
    }

    @Test func aKeyOrTwoIsJustAGlance() {
        var t = TypingWatch(), now = 0.0
        t.update(now, count: 0, front: 5); now += 0.25
        t.update(now, count: 2, front: 5)
        #expect(t.window == 5 && t.stage == .glance)
        wait(&t, &now, 2, 8)
        #expect(t.window == nil)
    }

    // MARK: Leaves

    /// From the top of the screen to the floor in a few seconds, not a long show.
    @Test func leafRidesAreQuick() {
        for ride in [Ride.leaf, .seed] {
            let (w, cs) = world()
            cs[0].pos = Vec2(500, 780)
            w.startFloat(cs[0], to: Vec2(560, 0), ride: ride)
            var t = 0.0
            while cs[0].activity == .float, t < 20 { w.step(1.0 / 60); t += 1.0 / 60 }
            #expect(t < 5.5, "\(ride) took \(t)s")
        }
    }

    @Test func leavesOnlyComeDown() {
        let (w, cs) = world()
        w.startFloat(cs[0], to: Vec2(300, 600), ride: .leaf)
        #expect(cs[0].ride == .dandelion && cs[0].animationName == "hang")
        cs[0].pos.y = 600
        w.startFloat(cs[0], to: Vec2(400, 0), ride: .leaf)
        #expect(cs[0].isLeafRiding && cs[0].animationName == "sit")
        w.startFloat(cs[0], to: Vec2(400, 0), ride: .seed)
        #expect(!cs[0].isLeafRiding && cs[0].animationName == "hang")
    }
}
