import Foundation
import Testing
@testable import GremletsCore

/// The Gremlet helping an AI sits on that AI's text box while it works, and wanders off once it's done.
@Suite struct TextBoxTests {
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

    @Test func goesToTheTextBoxAndStaysWhileTheAIWorks() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        var arrived: Double?
        for i in 0..<(60 * 240) {
            if i % 300 == 0 { w.claudeTool(workerID: id, [.build, .look, .run, .web][(i / 300) % 4], name: "Edit") }
            w.step(1.0 / 60)
            if arrived == nil, w.isOnTextBox(c), c.job?.phase == .working { arrived = Double(i) / 60 }
            if let a = arrived, Double(i) / 60 > a + 1 {
                #expect(w.isOnTextBox(c), "left the box at \(Double(i) / 60)s (\(c.activity))")
                #expect(c.pos.y == 130 && c.pos.x > 400 && c.pos.x < 900)
                if !w.isOnTextBox(c) { return }
            }
        }
        #expect((arrived ?? 99) < 12, "took \(arrived ?? -1)s")
        #expect(c.job!.garden.planted.count == 3, "tends its window box while it's there")
    }

    @Test func wandersOffWhenTheAIIsDone() {
        for seed in 1...12 {
            let (w, _) = world(UInt64(seed))
            let id = w.startJob(windowID: 5, craft: .garden)!
            let c = w.creature(id: id)!
            settle(w, 15)
            #expect(w.isOnTextBox(c))
            w.finishJob(id); settle(w, 3)
            #expect(w.isOnTextBox(c), "enjoys the moment first")
            w.endJob(id)
            var xs: Set<Int> = [], owners: Set<Int> = []
            for _ in 0..<(60 * 60) { w.step(1.0 / 60); #expect(!(w.isOnTextBox(c))); xs.insert(Int(c.pos.x / 50)); if let o = c.groundOwner { owners.insert(o) } }
            #expect(c.job?.kind != .claude)
            #expect(xs.count > 3 || owners.count > 1, "seed \(seed) stayed put")
        }
    }

    @Test func ridesTheWindowAndTheGrowingBox() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        // The window's dragged about, a little each frame.
        for k in 1...120 {
            w.setEnvironment(screens: [scr], windowsFrontToBack: [WindowInfo(id: 5, frame: Rect(x: 100 + Double(k), y: 40 + Double(k) * 0.5, w: 1000, h: 700)), other])
            w.step(1.0 / 60)
            #expect(w.isOnTextBox(c) && c.activity != .airborne, "fell off at \(k)")
        }
        #expect(abs(c.pos.y - 190) < 0.01)
        // You type a few lines: the box grows.
        w.textBoxes = [5: TextBox(minX: 300, maxX: 800, up: 170)]
        for _ in 0..<120 { w.step(1.0 / 60); #expect(w.isOnTextBox(c)) }
        #expect(abs(c.pos.y - 270) < 0.6)
    }

    @Test func nobodyElseStandsOnTheTextBox() {
        let (w, cs) = world(9, gremlets: 6)
        let id = w.startJob(windowID: 5, craft: .garden)!
        for _ in 0..<(60 * 120) {
            w.step(1.0 / 60)
            for c in cs where c.id != id { #expect(!(c.isGrounded && c.pos.y == 130 && c.pos.x > 400 && c.pos.x < 900)) }
        }
    }

    @Test func twoShareABoxAndAThirdGoesElsewhere() {
        let (w, cs) = world(4, gremlets: 3)
        for c in cs { w.startJob(windowID: 5, craft: .garden, prefer: c.id) }
        settle(w, 40)
        let on = cs.filter { w.isOnTextBox($0) }
        #expect(on.count == 2 && abs(on[0].pos.x - on[1].pos.x) > 75)
        #expect(cs.allSatisfy { $0.job?.phase == .working })
    }

    @Test func sharingABoxNeverMakesAnyoneJump() {
        let (w, cs) = world(6, gremlets: 2)
        w.startJob(windowID: 5, craft: .garden, prefer: cs[1].id)
        settle(w, 15)
        func watch(_ seconds: Double) {
            for _ in 0..<Int(seconds * 60) {
                let was = cs.map(\.pos)
                w.step(1.0 / 60)
                for (c, p) in zip(cs, was) where w.isOnTextBox(c) && c.activity != .land { #expect(abs(c.pos.x - p.x) < 12, "jumped \(c.pos.x - p.x)") }
            }
        }
        w.startJob(windowID: 5, craft: .garden, prefer: cs[0].id); watch(15)
        #expect(cs.allSatisfy { w.isOnTextBox($0) })
        w.finishJob(cs[1].id); w.endJob(cs[1].id)
        var far = 0.0
        for _ in 0..<60 { watch(1); far = max(far, cs[0].pos.x) }
        #expect(w.isOnTextBox(cs[0]) && far > 800, "has the free end now")
        // A window sliding over the end of the box: it walks along, no jump.
        w.setEnvironment(screens: [scr], windowsFrontToBack: [WindowInfo(id: 8, frame: Rect(x: 760, y: 50, w: 300, h: 200)), chat, other]); watch(12)
        #expect(w.isOnTextBox(cs[0]) && cs[0].pos.x < 760)
    }

    @Test func endingTwiceStillFloatsItDown() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        settle(w, 15)
        w.finishJob(id); w.endJob(id); settle(w, 0.5)
        #expect(w.creature(id: id)!.activity == .float)
        w.endJob(id); w.step(1.0 / 60)
        #expect(w.creature(id: id)!.activity == .float, "not dropped mid-air")
    }

    @Test func aCoveredBoxSendsItToTheWindowTopAndBack() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        let cover = WindowInfo(id: 8, frame: Rect(x: 380, y: 50, w: 560, h: 200))
        w.setEnvironment(screens: [scr], windowsFrontToBack: [cover, chat, other])
        settle(w, 20)
        #expect(!w.isOnTextBox(c) && c.job?.phase == .working)
        w.setEnvironment(screens: [scr], windowsFrontToBack: [chat, other])
        settle(w, 15)
        #expect(w.isOnTextBox(c) && c.job?.phase == .working)
    }

    @Test func puttingItDownInTheWindowTeachesTheSpot() {
        let (w, _) = world()
        w.textBoxes = [:]
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        w.beginDrag(c, at: c.pos, time: 0)
        w.drag(c, to: Vec2(700, 160), time: 0.5)
        w.endDrag(c, time: 2)
        let t = w.drainTaughtBoxes()
        #expect(t.count == 1 && t[0].window == 5 && abs(t[0].box.up - 120) < 0.01)
        w.textBoxes = [5: t[0].box]
        var near = 1e9
        for _ in 0..<60 { settle(w, 1); near = min(near, abs(c.pos.x - 700)) }
        #expect(w.isOnTextBox(c) && abs(c.pos.y - 160) < 0.01 && near < 10)
        // Thrown across the window: that's play, not a lesson.
        w.beginDrag(c, at: c.pos, time: 10)
        w.drag(c, to: Vec2(600, 200), time: 10.0); w.drag(c, to: Vec2(800, 300), time: 10.05)
        w.endDrag(c, time: 10.06)
        #expect(w.drainTaughtBoxes().isEmpty)
    }

    @Test func offTheBoxInFullScreenAndWhenTheWindowCloses() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        w.compact = true; settle(w, 10)
        #expect(!w.isOnTextBox(c))
        w.compact = false; settle(w, 20)
        #expect(w.isOnTextBox(c))
        w.setEnvironment(screens: [scr], windowsFrontToBack: [other]); settle(w, 15)
        #expect(!w.isOnTextBox(c) && c.pos.y >= 0)
    }

    @Test func comesDownBrisklyFromTheTopOfTheScreen() {
        let (w, _) = world()
        let c = w.creatures[0]
        c.pos = Vec2(120, 740); c.groundOwner = 5
        w.startJob(windowID: 5, craft: .garden, prefer: c.id)
        var t = 0.0
        while t < 20, !(w.isOnTextBox(c) && c.job?.phase == .working) { w.step(1.0 / 60); t += 1.0 / 60 }
        #expect(t < 8, "took \(t)s")
    }

    @Test func comesBackWhenTheWindowDoes() {
        // Minimised, or you were on another Space for a bit, while the AI carried on.
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        w.setEnvironment(screens: [scr], windowsFrontToBack: [other]); settle(w, 20)
        #expect(!w.isOnTextBox(c) && c.job?.phase == .working)
        w.setEnvironment(screens: [scr], windowsFrontToBack: [chat, other]); settle(w, 10)
        #expect(w.isOnTextBox(c) && c.job?.windowID == 5)
    }

    @Test func aSpotRightByTheWindowsEdgeStillHoldsIt() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        w.beginDrag(c, at: c.pos, time: 0); w.drag(c, to: Vec2(145, 300), time: 1); w.endDrag(c, time: 3)
        w.textBoxes = [5: w.drainTaughtBoxes()[0].box]
        settle(w, 10)
        #expect(w.isOnTextBox(c) && abs(c.pos.y - 300) < 0.01)
    }

    @Test func straightBackToTheBoxAfterFullScreen() {
        for seed in 1...6 {
            let (w, _) = world(UInt64(seed))
            let id = w.startJob(windowID: 5, craft: .garden)!
            let c = w.creature(id: id)!
            settle(w, 15); w.compact = true; settle(w, 10); w.compact = false; settle(w, 9)
            #expect(w.isOnTextBox(c), "seed \(seed): \(c.activity) \(c.pos)")
        }
    }

    @Test func theOldSignIsPutAwayWhenTheAIStartsAgainOrItLeaves() {
        for again in [true, false] {
            let (w, _) = world()
            let id = w.startJob(windowID: 5, craft: .garden)!
            let c = w.creature(id: id)!
            settle(w, 15)
            w.claudeSummary(workerID: id, text: "Fixed the login page."); w.finishJob(id); settle(w, 1)
            #expect(w.summarySign(c) != nil)
            if again { w.startJob(windowID: 5, craft: .garden, prefer: id) } else { w.endJob(id) }
            #expect(w.summarySign(c) == nil)
        }
    }

    @Test func stepsAndChoresHaveTheirOwnPoses() {
        let (w, _) = world()
        let id = w.startJob(windowID: 5, craft: .garden)!
        let c = w.creature(id: id)!
        settle(w, 15)
        for (tool, pose) in [(ClaudeTool.run, "tap"), (.look, "search"), (.web, "scope"), (.plan, "note"), (.spawn, "wave")] {
            settle(w, 2)
            w.claudeTool(workerID: id, tool)
            settle(w, 1)
            #expect(c.workingPose == pose)
        }
        #expect(World.pose(for: .water(0)) == "water" && World.pose(for: .plant(1)) == "dig" && World.pose(for: .harvest) == "cheer")
        // Every new pose falls back to something an older or home-made art pack has.
        for name in ["hang", "sit", "think", "water", "dig", "snip", "tap", "clap", "cheer", "carry", "read", "search", "scope", "note", "sow", "stretch", "bow", "oops", "talk"] {
            #expect(testSpecies().animation(name).frames == [0])
            #expect(SpeciesInfo.fallbacks[name]?.last == "idle")
        }
    }
}

@Suite struct GaitTests {
    /// Speeds up from a standstill, eases off before it arrives, and never slides past.
    @Test func easesInAndOut() {
        let w = World(seed: 8)
        w.setEnvironment(screens: [screen], windowsFrontToBack: [])
        let c = w.spawn(testSpecies(scale: 10), at: Vec2(200, 0)); settle(w, 1)
        c.set(.idle, duration: 5); settle(w, 0.5)
        c.pos.x = 200; c.facing = 1; c.targetX = 500; c.snowmanTask = 1
        c.set(.walk, duration: 30)
        var speeds: [Double] = []
        for _ in 0..<(60 * 12) where c.activity == .walk {
            let x = c.pos.x; w.step(1.0 / 60)
            speeds.append((c.pos.x - x) * 60)
        }
        let top = speeds.max()!
        #expect(speeds[0] < top * 0.3 && speeds[speeds.count - 3] < top * 0.7)
        #expect(abs(c.pos.x - 500) < 6)
        for (a, b) in zip(speeds, speeds.dropFirst().dropLast()) { #expect(abs(a - b) < top * 0.35) }
    }
}

@Suite struct AIActivityTests {
    @Test func knowsWhenYouStoppedClaude() {
        let stop = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
        let reply = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Working on it"}]}}"#
        let quoted = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"[Request interrupted by user]"}]}}"#
        let meta = #"{"type":"system","subtype":"x"}"#
        #expect(AIActivity.endsInterrupted("alf a line}\n" + reply + "\n" + stop + "\n" + meta + "\n"))
        #expect(!AIActivity.endsInterrupted(stop + "\n" + reply + "\n"))
        #expect(!AIActivity.endsInterrupted(quoted))
        #expect(!AIActivity.endsInterrupted(""))
    }

    @Test func geminiIsBusyWhileItsChatIsBeingWritten() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gremlets-ai-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let chats = home.appendingPathComponent(".gemini/tmp/abc/chats")
        try FileManager.default.createDirectory(at: chats, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: chats.appendingPathComponent("session-1.json"))
        #expect(AIActivity.busy(home: home)?.map(\.ai) == ["Gemini"])
        #expect(AIActivity.busy(home: home, now: Date().addingTimeInterval(60)) == [])
    }

    #if os(macOS)
    @Test func codexIsBusyWhileATurnIsOpen() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gremlets-ai-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let db = dir.appendingPathComponent("thread_history_1.sqlite").path
        func sql(_ q: String) throws {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); p.arguments = [db, q]
            try p.run(); p.waitUntilExit(); #expect(p.terminationStatus == 0)
        }
        let now = Int(Date().timeIntervalSince1970)
        try sql("create table thread_turns (thread_id text, turn_id text, status text, started_at integer, completed_at integer); insert into thread_turns values ('a','1','completed',\(now - 50),\(now - 40)),('b','2','in_progress',\(now - 20),null),('old','3','in_progress',\(now - 90000),null)")
        #expect(AIActivity.busy(home: home) == [.init(ai: "Codex", session: "b")])
        try sql("update thread_turns set completed_at = \(now) where thread_id = 'b'")
        #expect(AIActivity.busy(home: home) == [])
    }
    #endif
}
