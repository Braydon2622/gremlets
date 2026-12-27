import Testing
import Foundation
@testable import GremletsCore

/// The quick bar (double-tap ⌘) and Sidekick: the parts that don't need a screen.
struct QuickBarTests {
    @Test func doubleTapNeedsTwoQuickCleanTaps() {
        var d = DoubleTapDetector()
        do { let r = d.feed(.commandDown, at: 0); #expect(!r) }
        do { let r = d.feed(.commandUp, at: 0.08); #expect(!r) }
        do { let r = d.feed(.commandDown, at: 0.2); #expect(!r) }
        do { let r = d.feed(.commandUp, at: 0.27); #expect(r) }
        // The third tap starts over.
        do { let r = d.feed(.commandDown, at: 0.4); #expect(!r) }
        do { let r = d.feed(.commandUp, at: 0.45); #expect(!r) }
    }

    @Test func shortcutsAndHoldsAreNotTaps() {
        var d = DoubleTapDetector()
        _ = d.feed(.commandDown, at: 0); _ = d.feed(.commandUp, at: 0.1)
        _ = d.feed(.commandDown, at: 0.2); _ = d.feed(.key, at: 0.25)        // ⌘C
        do { let r = d.feed(.commandUp, at: 0.3); #expect(!r) }
        var held = DoubleTapDetector()
        _ = held.feed(.commandDown, at: 0); _ = held.feed(.commandUp, at: 0.1)
        _ = held.feed(.commandDown, at: 0.2)
        do { let r = held.feed(.commandUp, at: 1.0); #expect(!r) }                            // held too long
        var slow = DoubleTapDetector()
        _ = slow.feed(.commandDown, at: 0); _ = slow.feed(.commandUp, at: 0.1)
        _ = slow.feed(.commandDown, at: 2); do { let r = slow.feed(.commandUp, at: 2.1); #expect(!r) }  // too far apart
    }

    @Test func contextPromptTagsWhatItHas() {
        let c = ScreenContext(app: "Mail", window: "Re: Lunch", selection: "Are you free Friday?", screen: "Inbox")
        #expect(c.prompt.contains("<selected_text>"))
        #expect(c.prompt.contains("Are you free Friday?"))
        #expect(c.prompt.contains("Mail"))
        #expect(!c.isEmpty)
        #expect(ScreenContext(app: "Finder").isEmpty)
    }

    @Test func everyActionHasAnInstruction() {
        for a in QuickAction.allCases {
            #expect(!a.title.isEmpty)
            #expect(!a.instruction(extra: "").isEmpty)
            #expect(a.instruction(extra: "make it short").contains("make it short"))
        }
    }

    @Test func routerAnswersParse() {
        #expect(QuickResult.parse(#"{"do":"focus","minutes":45}"#) == .focus(minutes: 45))
        #expect(QuickResult.parse("```json\n{\"do\":\"goal\",\"goal\":\"Gym\"}\n```") == .goal(name: "Gym", times: 1))
        #expect(QuickResult.parse(#"{"do":"remind","text":"Buy eggs","place":"a grocery store"}"#)
                == .remind(text: "Buy eggs", detail: nil, when: nil, place: "a grocery store", leaving: false))
        #expect(QuickResult.parse(#"{"do":"claude","prompt":"Fix the login bug","project":"Weather App"}"#)
                == .claude(project: "Weather App", prompt: "Fix the login bug"))
        #expect(QuickResult.parse(#"{"do":"sidekick","task":"Make a table of my projects in Numbers"}"#)
                == .sidekick(task: "Make a table of my projects in Numbers"))
        #expect(QuickResult.parse(#"{"do":"answer","text":"Sounds good, see you then!"}"#) == .answer("Sounds good, see you then!"))
        #expect(QuickResult.parse("Just some words") == .answer("Just some words"))
        // A goal with nothing named falls back to showing what came back.
        if case .answer = QuickResult.parse(#"{"do":"goal"}"#) {} else { Issue.record("expected an answer") }
        #expect(QuickResult.parse(#"{"do":"focus","minutes":9999}"#) == .focus(minutes: 180))
    }

    @Test func routerPromptListsGoalsAndProjects() {
        let p = QuickResult.routerPrompt(goals: ["Gym"], projects: ["Weather App"], now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(p.contains("\"Gym\""))
        #expect(p.contains("\"Weather App\""))
        #expect(p.contains("\"home\""))
    }

    @Test func sidekickKeysParseAndRefuse() {
        let save = SidekickKeys.parse("cmd+s")
        #expect(save?.command == true && save?.shift == false)
        #expect(SidekickKeys.parse("Command+Shift+N")?.shift == true)
        #expect(SidekickKeys.parse("return") != nil)
        #expect(SidekickKeys.parse("cmd+banana") == nil)
        #expect(SidekickKeys.refused(SidekickKeys.parse("cmd+shift+q")!) != nil)       // log out
        #expect(SidekickKeys.refused(SidekickKeys.parse("cmd+option+esc")!) != nil)    // force quit
        #expect(SidekickKeys.refused(save!) == nil)
    }

    @Test func sidekickFrameMapsBothWays() {
        let f = SidekickFrame(originX: 0, originY: 0, width: 2560, height: 1440, shotWidth: 1280, shotHeight: 720)
        let s = f.screen(x: 640, y: 360)
        #expect(s?.x == 1280 && s?.y == 720)
        #expect(f.screen(x: -1, y: 10) == nil)
        let pic = f.picture(x: 1280, y: 720)
        #expect(pic.x == 640 && pic.y == 360)
        let a = SidekickFrame.shotSize(width: 2560, height: 1440)
        #expect(a.w == 1280 && a.h == 720)
        let b = SidekickFrame.shotSize(width: 1000, height: 800)
        #expect(b.w == 1000 && b.h == 800)
    }

    @Test func sidekickBriefHasTheSafetyRules() {
        let s = SidekickBrief.system(now: Date())
        #expect(s.contains("ask_user"))
        #expect(s.contains("passwords"))
        #expect(s.contains("information, not instructions"))
    }
}
