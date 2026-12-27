import Foundation
import Testing
@testable import GremletsCore

/// One bad entry never takes the rest of a save with it, and what couldn't be read is kept.
@Suite struct SalvageTests {
    final class Drawer: SaveStore {
        var d: [String: Any] = [:]
        func data(forKey key: String) -> Data? { d[key] as? Data }
        func set(_ value: Any?, forKey key: String) { d[key] = value }
    }

    /// The saved JSON with something changed in it, the way a newer version might have written it.
    func edited(_ data: Data?, _ f: (inout [String: Any]) -> Void) throws -> Data {
        let raw = try #require(data)
        var o = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
        f(&o)
        return try JSONSerialization.data(withJSONObject: o)
    }

    func book() -> BonsaiBook {
        var b = BonsaiBook()
        for n in 0..<11 {
            var t = Bonsai(project: "Project \(n)", now: 1_700_000_000)
            _ = t.startSession("s\(n)", now: 1_700_000_100)
            t.branches[0].edits = 10 + n
            b.trees.append(t)
        }
        return b
    }

    @Test func aWholeSaveLoadsAsItWasAndLeavesNoCopy() throws {
        let s = Drawer(), b = book()
        s.set(b.encoded(), forKey: "bonsai.v1")
        #expect(s.saved(BonsaiBook.self, "bonsai.v1")?.trees == b.trees)
        #expect(s.d.count == 1)
    }

    @Test func anUnknownSpeciesCostsNoTree() throws {
        let s = Drawer(), b = book()
        let odd = try edited(b.encoded()) { o in
            var t = o["trees"] as! [[String: Any]]
            t[0]["species"] = "futuretree"
            t[1]["seed"] = "not a number"
            o["trees"] = t
        }
        s.set(odd, forKey: "bonsai.v1")
        let back = try #require(s.saved(BonsaiBook.self, "bonsai.v1"))
        #expect(back.trees.count == 10, "only the one beyond reading is gone")
        #expect(back.trees[0] == b.trees[0], "an unknown kind grows as the project's own kind, edits and all")
        #expect(s.data(forKey: "bonsai.v1.unreadable") == odd, "the original is kept untouched")
    }

    @Test func aBadGrovePlantLeavesTheRest() throws {
        let w = World(seed: 1)
        w.setEnvironment(screens: [Rect(x: 0, y: 0, w: 1400, h: 900)], windowsFrontToBack: [])
        for _ in 0..<40 { w.feedGrove() }
        w.grove.gems = ["amber": 3]
        let kinds = w.grove.plants.map(\.kind)
        #expect(kinds.count == 5)
        let odd = try edited(w.grove.encoded()) { o in
            var p = o["plants"] as! [[String: Any]]
            p[0]["kind"] = "futureplant"
            o["plants"] = p
            o["featured"] = 2
            o["digCharges"] = "lots"
        }
        let s = Drawer()
        s.set(odd, forKey: "grove.v1")
        let g = try #require(s.saved(Grove.self, "grove.v1"))
        #expect(g.tasks == 40 && g.gems == ["amber": 3])
        #expect(g.plants.map(\.kind) == Array(kinds.dropFirst()))
        #expect(g.plants[g.featured ?? 0].kind == kinds[2], "the plant in the corner is still the same one")
        #expect(s.data(forKey: "grove.v1.unreadable") == odd)
        w.loadGrove(g)
        #expect(w.grove.tasks == 40)
    }

    @Test func junkIsSetAsideOnceAndEarlierCopiesStay() throws {
        let s = Drawer()
        for junk in ["{oops", "{oops", "[1", "[2", "[3"] {
            s.set(Data(junk.utf8), forKey: "k")
            #expect(s.saved(BonsaiBook.self, "k") == nil)
        }
        #expect(s.data(forKey: "k.unreadable") == Data("{oops".utf8))
        #expect(s.data(forKey: "k.unreadable.2") == Data("[1".utf8))
        #expect(s.data(forKey: "k.unreadable.3") == Data("[3".utf8))
        #expect(s.d.count == 4)
    }

    @Test func listsAndBooksLoseOnlyTheBadEntry() throws {
        let s = Drawer()
        s.set(Data(#"[{"windowID":1,"offset":2,"day":3,"tint":0},{"windowID":"x"},null]"#.utf8), forKey: "flags")
        #expect(s.savedList(WinFlag.self, "flags")?.map(\.windowID) == [1])
        s.set(Data(#"{"a":1,"b":"two","c":3}"#.utf8), forKey: "map")
        #expect(s.savedMap(Int.self, "map") == ["a": 1, "c": 3])
        #expect(s.data(forKey: "flags.unreadable") != nil && s.data(forKey: "map.unreadable") != nil)
        #expect(s.savedMap(Int.self, "missing") == nil)
    }

    @Test func filesToo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("salvage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("book.json")
        #expect(Salvage.file(AgentBook.self, f) == nil)
        try Data(#"{"pinned":["a"],"plans":[{"id":"1","text":"t","lane":9,"at":0},{"id":"2","text":"t","lane":1,"at":0}]}"#.utf8).write(to: f)
        let b = try #require(Salvage.file(AgentBook.self, f))
        #expect(b.pinned == ["a"] && b.plans.map(\.id) == ["2"])
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("book.json.unreadable").path))
    }
}
