import Foundation
import Testing
@testable import GremletsCore

@Suite struct SuggestTests {
    let said = ["Keep every price in dollars with two decimals, always", "I like the green one best for buttons"]
    @Test func onlyFromWhatYouReallySaid() {
        let q = "Should the buttons be green or blue?"
        #expect(Suggest.parse(#"Sure: {"answer":"Green","quote":"I like the green one best"}"#, question: q, words: said) == Suggestion(answer: "Green", because: "I like the green one best"))
        #expect(Suggest.parse(#"{"answer":"Blue","quote":"I like the blue one best"}"#, question: q, words: said) == nil)
        #expect(Suggest.parse(#"{"answer":"Green","quote":"green"}"#, question: q, words: said) == nil)
        #expect(Suggest.parse(#"{"answer":"","quote":""}"#, question: q, words: said) == nil && Suggest.parse("no idea", question: q, words: said) == nil)
    }
    @Test func neverForWhatOnlyYouDecide() {
        for q in ["Want me to push it?", "Should I publish it now?", "OK to delete the old photos?", "Shall I pay the invoice?", "Should I email them?", "May I install it?", "Can I use your password?", "Should I merge it?", "Do you want it live?"] { #expect(Suggest.fits(q) == nil, "\(q)") }
        #expect(Suggest.fits("Should the buttons be green or blue?") != nil && Suggest.fits("All done.") == nil && Suggest.fits(nil) == nil)
        #expect(Suggest.parse(#"{"answer":"Yes, and push it","quote":"I like the green one best"}"#, question: "Green?", words: said) == nil)
    }
    @Test func whatGremletsWroteIsNotYours() {
        #expect(Suggest.words(["(Passed on by my Gremlets main chat, an AI, from what I asked it.) make it red please", "ok", said[1]]) == [said[1]])
    }
    @Test func theSameQuestionHoweverItComes() {
        #expect(Suggest.core("Both look fine. Should they be green or blue?") == Suggest.core("Should they be green or blue?"))
        #expect(Suggest.core("Green or blue?") != Suggest.core("Green or red?") && Suggest.core("") == "")
    }
}
