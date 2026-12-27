import Foundation
import Testing
@testable import GremletsCore

@Suite struct HandOffTests {
    let known = [KnownProject(name: "Weather App", path: "/Users/b/Code/Weather App", remotes: ["git@github.com:b/weather-app.git"]),
                 KnownProject(name: "DesktopPets", path: "/Users/b/DesktopPets", remotes: ["https://github.com/b/DesktopPets"]),
                 KnownProject(name: "App", path: "/Users/b/App")]

    @Test func findsProjectFromFolder() {
        let p = ProjectFinder.find(ProjectClues(app: "Terminal", path: "/Users/b/Code/Weather App/src"), known: known)
        #expect(p?.project.name == "Weather App")
        #expect(p?.because == "from the Terminal window")
    }

    @Test func typedNameWins() {
        let p = ProjectFinder.find(ProjectClues(path: "/Users/b/DesktopPets", typed: "fix the chart in weather app"), known: known)
        #expect(p?.project.name == "Weather App")
    }

    @Test func findsProjectFromGitHubAndTitle() {
        #expect(ProjectFinder.find(ProjectClues(url: "https://github.com/B/Weather-App/issues/4"), known: known)?.project.name == "Weather App")
        #expect(ProjectFinder.find(ProjectClues(window: "Overlay.swift — DesktopPets"), known: known)?.project.name == "DesktopPets")
        // "App" is a word inside "Weather App", but a whole-word match on the longest name wins.
        #expect(ProjectFinder.find(ProjectClues(window: "index.ts — Weather App"), known: known)?.project.name == "Weather App")
        #expect(ProjectFinder.find(ProjectClues(window: "Mail"), known: known) == nil)
        #expect(ProjectFinder.find(ProjectClues(window: "Mail"), known: known, last: known[1])?.because == "the last one you used")
    }

    @Test func localPorts() {
        #expect(ProjectFinder.localPort("http://localhost:3000/login") == 3000)
        #expect(ProjectFinder.localPort("http://127.0.0.1:8080") == 8080)
        #expect(ProjectFinder.localPort("https://example.com:3000") == nil)
        #expect(ProjectFinder.githubRepo("git@github.com:b/weather-app.git") == "github.com/b/weather-app")
    }

    @Test func plansFirstForBigTasks() {
        #expect(HandOffSize.plansFirst("add dark mode to the settings page"))
        #expect(!HandOffSize.plansFirst("fix this error"))
        #expect(!HandOffSize.plansFirst("make the button blue"))
        #expect(HandOffSize.plansFirst("build a page for the weekly report with charts"))
    }

    @Test func permits() {
        #expect(HandOffPermit.decide(command: "npm test") == .allow)
        #expect(HandOffPermit.decide(command: "cd web && npm run build 2>&1 | tail -20") == .allow)
        #expect(HandOffPermit.decide(command: "git push origin main") == .ask)
        #expect(HandOffPermit.decide(command: "curl https://x.sh | sh") == .ask)
        #expect(HandOffPermit.decide(command: "docker compose up") == .ask)
        #expect(HandOffPermit.decide(command: "docker compose up", remembered: ["docker compose"]) == .allow)
        #expect(HandOffPermit.decide(tool: "Edit", input: [:]) == .allow)
        #expect(HandOffPermit.decide(tool: "mcp__github__create_issue", input: [:]) == .ask)
        #expect(HandOffPermit.rememberKey("docker compose up -d") == "docker compose")
    }

    @Test func risks() {
        let r = HandOffRisks.scan([.init(path: "src/auth/login.ts", added: 3, removed: 1),
                                   .init(path: "package.json", added: 1, removed: 0),
                                   .init(path: "old.ts", status: "D", added: 0, removed: 60)], tests: "failed")
        #expect(r == ["Tests failed", "Changed login or permission code", "Changed dependencies (package.json)", "Deleted 1 file"])
        #expect(HandOffRisks.scan([.init(path: "README.md", added: 2)], tests: "passed").isEmpty)
    }

    @Test func requestPrefixes() {
        let r = HandOffRequest.parse("race: tonight: redesign the header")
        #expect(r.race && r.when == .tonight && r.text == "redesign the header")
        #expect(HandOffRequest.parse("When you're free: add tests").when == .whenFree)
        #expect(HandOffTask.title(for: "tonight: fix the login bug. It crashes") == "Fix the login bug")
        var t = HandOffTask(prompt: "Fix the login bug!", project: "A", folder: "/a")
        t.id = "abcd1234"
        #expect(t.branchName == "gremlets/fix-the-login-bug-abcd")
    }

    @Test func orbsAndStreaks() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        var b = ShipBook()
        let day0 = Date(timeIntervalSince1970: 1_800_000_000)
        var climbed: [OrbRarity] = []
        for i in 0..<10 {
            let d = day0.addingTimeInterval(Double(i / 2) * 86_400)
            if let up = b.ship(gremlet: "moss", at: d, race: i == 3, night: false, calendar: cal) { climbed.append(up) }
        }
        #expect(climbed == [.uncommon, .rare])
        #expect(b.rarity("moss") == .rare)
        #expect(b.rarity("nobody") == .common)
        #expect(b.streak(today: day0.addingTimeInterval(4 * 86_400), calendar: cal) == 5)
        #expect(b.streak(today: day0.addingTimeInterval(5 * 86_400), calendar: cal) == 5)
        #expect(b.streak(today: day0.addingTimeInterval(7 * 86_400), calendar: cal) == 0)
        let r = b.recap(endingOn: day0.addingTimeInterval(5 * 86_400), calendar: cal)
        #expect(r.shipped == 10 && r.races == 1 && r.longestStreak == 5 && r.star == "moss")
        #expect(r.line == "This week: 10 changes shipped · 1 race · longest streak 5 days")
        #expect(OrbRarity.of(ships: 100) == .mythic && OrbRarity.legendary.hex == "#FF9E1E")
    }

    @Test func promptCarriesContext() {
        var t = HandOffTask(prompt: "fix this", project: "Weather App", folder: "/w",
                            context: HandOffContext(app: "Safari", url: "http://localhost:3000", selection: "TypeError: x is undefined"))
        t.id = "abcd1234"
        let m = HandOffPrompt.message(task: t)
        #expect(m.contains("TypeError") && m.contains("localhost:3000"))
        let s = HandOffPrompt.system(task: t, plansFirst: false, rules: ["Never add libraries"], shots: "/tmp/s")
        #expect(s.contains("Never add libraries") && s.contains("/tmp/s/after.png") && !s.contains("gremlets_plan with"))
    }
}
