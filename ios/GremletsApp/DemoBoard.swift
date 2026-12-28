import Foundation
import GremletsCore

/// The main chat with a made-up Mac: it hands work out, sub-agents come and go, and an agent needs you.
extension Demo {
    static func board(now: Double = Date().timeIntervalSince1970) -> BoardNote {
        var n = BoardNote(at: now, name: "Kindlet", face: "kindlet")
        n.said = [
            .init(id: "d1", who: .you, text: "Get the website ready for the launch, and check that the weather app is still fine", at: now - 420),
            .init(id: "d2", who: .agent, text: "Two agents can take this at the same time. I'll tell you when they're done.", at: now - 415),
            .init(id: "d3", who: .agent, text: "", at: now - 414, given: [
                .init(name: "Website", face: "mossfawn", text: "Get the site ready for the launch: check every page, the sign-up form and how fast it loads.", state: "working", out: 2),
                .init(name: "Weather App", face: "sakurin", text: "Run every test and tell me if anything broke since the last release.", state: "needsYou")]),
            .init(id: "d4", who: .agent, text: "Notes sync works offline now. If the same note changed in two places, **both versions are kept**.", at: now - 60, from: "Notes", face: "capyzen"),
        ]
        n.asks = [.init(id: "da1", key: "weather", name: "Weather App", face: "sakurin", title: "Run a command?", detail: "npm test -- --coverage", always: true)]
        n.cards = [
            .init(id: "dc1", kind: "waiting", title: "Faster front page", who: "Website", project: "Website", line: "The photos can load only when you scroll to them. Should I do that for every page?", face: "mossfawn", at: now - 130, yesNo: true),
            .init(id: "dc2", kind: "stuck", title: "Back up the old notes", who: "Notes", project: "Notes", line: "Nothing has moved for 30 minutes.", face: "capyzen", at: now - 300),
            .init(id: "dc3", kind: "working", title: "Get the site ready", who: "Website", project: "Website", line: "Waiting for 2 sub-agents", face: "mossfawn", at: now - 5),
            .init(id: "dc4", kind: "finished", title: "Offline sync", who: "Notes", project: "Notes", line: "Sync works offline now", face: "capyzen", at: now - 60),
        ]
        n.groups = [
            .init(name: "Weather App", tell: true, rows: [
                .init(id: "weather", name: "Weather App", face: "sakurin", state: "needsYou", note: "Wants to run every test", at: now - 95, leads: true),
                .init(id: "w2", name: "Forecast shows yesterday", face: "kindlet", state: "idle", at: now - 7200)]),
            .init(name: "Website", tell: true, rows: [
                .init(id: "site", name: "Website", face: "mossfawn", state: "working", note: "Waiting for 2 sub-agents", at: now - 5, leads: true,
                      subs: [.init(what: "Check every page on a phone"), .init(what: "Time how fast it loads"), .init(what: "Try the sign-up form", back: true)]),
                .init(id: "s2", name: "Move the contact form", face: "capyzen", state: "done", note: "Moved it to its own page, with a thank-you message after sending.", at: now - 900),
                .init(id: "s3", name: "New photos for the front page", face: "sakurin", state: "idle", at: now - 86_400)]),
            .init(name: "Notes", tell: true, rows: [.init(id: "notes", name: "Notes", face: "capyzen", state: "done", note: "Sync works offline now", at: now - 60, leads: true)]),
            .init(name: "Recipes", tell: true, rows: [
                .init(id: "r1", name: "Import grandma's recipes", face: "mossfawn", state: "idle", at: now - 2 * 86_400, place: "Terminal"),
                .init(id: "r2", name: "Shopping list from a recipe", face: "kindlet", state: "idle", at: now - 3 * 86_400)]),
        ]
        return n
    }

    @MainActor static func told(_ t: String, _ b: BoardStore) {
        let id = UUID().uuidString
        b.edit { $0.said.append(.init(id: id, who: .you, text: t, at: Date().timeIntervalSince1970)); $0.busy = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            b.edit { n in
                let g = n.groups.first { t.lowercased().contains($0.name.lowercased()) } ?? n.groups[1]
                guard n.busy else { return }
                n.busy = false
                n.said.append(.init(id: id + "a", who: .agent, text: "On it. With a real Mac, your agents start right away.", at: Date().timeIntervalSince1970,
                                    given: [.init(name: g.name, face: g.rows.first?.face, text: t, state: "working")]))
            }
        }
    }

    @MainActor static func dealt(_ c: BoardNote.Card, _ how: String, _ text: String?, _ b: BoardStore) {
        b.edit { n in
            guard let i = n.cards?.firstIndex(where: { $0.id == c.id }) else { return }
            if how == "dismiss" { n.cards?.remove(at: i); return }
            n.cards?[i].kind = "working"; n.cards?[i].line = how == "again" ? "Carrying on" : "On it"; n.cards?[i].mark = "again"
        }
    }

    @MainActor static func answered(_ a: BoardNote.Ask, _ how: String, _ text: String?, _ b: BoardStore) {
        b.edit { n in
            n.asks.removeAll { $0.id == a.id }
            for g in n.groups.indices { for r in n.groups[g].rows.indices where n.groups[g].rows[r].id == a.key { n.groups[g].rows[r].state = "working"; n.groups[g].rows[r].note = how == "deny" ? "Doing it another way" : "Running the tests" } }
            for s in n.said.indices { for g in (n.said[s].given ?? []).indices where n.said[s].given?[g].name == a.name { n.said[s].given?[g].state = "working" } }
        }
    }
}
