import Foundation
import ImageIO
import GremletsCore

/// The Mac's half of the main chat and the board on the iPhone (GremletsCore/BoardNote.swift has what's sent and what
/// comes back). Nothing goes out unless the phone has that page open; then changes follow within a couple of seconds.
final class BoardLink {
    private let model: AgentsModel, desk: DeskLink
    private var team: TeamModel { model.team }
    private var seenAt = 0.0
    private var last: BoardNote?, lastAt = 0.0, sending = false
    static let looks = 100.0

    init(model: AgentsModel, desk: DeskLink) { self.model = model; self.desk = desk }

    /// The phone said it was looking not long ago.
    var watched: Bool { Date().timeIntervalSince1970 - seenAt < Self.looks }

    // MARK: From the phone

    /// True if the note was for the main chat or the board.
    func phone(_ n: PhoneNote) -> Bool {
        guard let action = n.action, ["board", "main", "team", "teamstop", "card", "read"].contains(action) else { return false }
        let now = Date().timeIntervalSince1970
        // It has just opened the page, or wants to know this Mac is awake: show it something at once.
        if !watched || action == "board" && now - lastAt > 8 { last = nil }
        seenAt = now
        guard desk.enabled else { post(); return true }
        model.ensureLead()
        if let l = team.team.lead { team.load(l.id) }
        switch action {
        case "main":
            let t = BoardNote.clip(n.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", 20_000)
            if !t.isEmpty { model.tellLead(t, away: true) }
        case "team":
            // Only the very question you saw: a newer one in the same chat waits for an answer of its own.
            guard let key = n.session, let a = team.status[key]?.asks.first(where: { $0.id == n.ask }) else { break }
            switch n.title {
            case "allow" where a.questions.isEmpty: team.allow(key, a)
            case "always" where a.questions.isEmpty && a.canKeep: team.allow(key, a, forNow: true)
            case "deny": team.deny(key, a, why: n.text ?? "")
            case "choose": if let p = BoardNote.picks(from: n.text), a.questions.allSatisfy({ p[$0.text]?.isEmpty == false }) { team.choose(key, a, p) }
            default: break
            }
        case "teamstop":
            if n.session == "main" { if let l = team.team.lead { team.stop(l.id) } }
            else if let c = model.chats.first(where: { $0.id == n.session }), c.source != .codex { model.stop(c) }
        case "card":
            // Only the very card you saw, and never one that's at a permission question.
            guard let c = model.phoneCards.first(where: { $0.id == n.ask }), card(c).mark == n.session else { break }
            switch n.title {
            case "answer" where c.kind == .waiting: model.answer(c, BoardNote.clip(n.text ?? "", 20_000), away: true)
            case "again" where c.kind == .stuck: model.again(c)
            case "dismiss" where c.kind != .working: model.dismiss(c)
            default: break
            }
        case "read": if let id = n.session { read(id) }
        default: break
        }
        post()
        return true
    }

    // MARK: To the phone

    /// Every second or so.
    func tick() {
        if model.onPhone != watched { model.onPhone = watched }
        if watched { post() }
    }

    private func post() {
        guard !sending, let p = desk.pairing(), CloudRelay.shared.ready else { return }
        let now = Date().timeIntervalSince1970, n = note(now)
        // Words being typed can wait a little; anything else goes now. An unchanged page is sent again now and then, so
        // the phone knows this Mac is awake.
        if let last { guard n.same(as: last) ? now - lastAt > 45 : now - lastAt > (n.same(as: last, calmly: true) ? 3 : 1.5) else { return } }
        guard let body = try? p.seal(n) else { return }
        last = n; lastAt = now; sending = true
        CloudRelay.shared.save(p.cloudName(.board), data: Data(body.utf8)) { [weak self] ok in
            self?.sending = false
            if !ok { self?.last = nil }
        }
    }

    private func face(_ c: AgentChat?) -> String? { c.flatMap { model.keeper($0)?.info.id } }
    /// The project, for an agent whose name doesn't say it.
    private func about(_ id: String) -> String? {
        guard let m = team.team[id], m.leads != true, AgentProject.root(m.folder) != nil else { return nil }
        let p = AgentProject.name(m.folder)
        return m.name.lowercased().contains(p.lowercased()) ? nil : p
    }
    /// A picture small enough for the note, kept while it's being asked about (this runs every second or so).
    private var smalls: [String: Data] = [:]
    private func small(_ path: String) -> Data? {
        if let d = smalls[path] { return d.isEmpty ? nil : d }
        if smalls.count > 20 { smalls = [:] }
        let o = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary, out = NSMutableData()
        if let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, o),
           let d = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) {
            CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary); CGImageDestinationFinalize(d)
        }
        smalls[path] = out as Data
        return out.length == 0 ? nil : out as Data
    }
    private func card(_ c: HubCard) -> BoardNote.Card {
        let x = model.chats.first { $0.id == c.chat }, h = c.kind == .waiting ? model.hint(c) : nil
        return .init(id: c.id, kind: "\(c.kind)", title: BoardNote.clip(c.title, 200), who: c.who, project: c.project, line: c.line.map { BoardNote.clip($0, 1200) }, face: face(x), at: c.at.rounded(),
                     yesNo: c.kind == .waiting && Hub.yesNo(c.line), canAnswer: x != nil && x?.source != .codex && x?.gone != true, until: model.errand(c)?.pausedUntil, hint: h?.answer, because: h?.because)
    }
    private func sub(_ a: SubAgent) -> BoardNote.Sub { .init(what: BoardNote.clip(a.what, 120), back: a.back) }

    func note(_ now: Double) -> BoardNote {
        guard desk.enabled, let lead = team.team.lead else { var n = BoardNote(at: now, name: ""); n.off = desk.enabled ? nil : true; return n }
        let s = team.status[lead.id] ?? .init()
        var n = BoardNote(at: now, name: lead.name, face: face(model.chat(mate: lead.id)))
        n.busy = s.busy; n.subs = s.subs.map(sub)
        // Only the end of a long one: it's there in full once it's been said.
        n.typing = s.typing.isEmpty ? nil : String(s.typing.suffix(1500)); n.doing = s.doing.isEmpty ? nil : BoardNote.clip(s.doing, 200)
        let talk = team.talk(lead.id).filter { $0.who != .tool }.suffix(BoardNote.mostSaid)
        // Whoever was given something: how it's going counts for the last thing they got.
        var latest: [String: String] = [:]
        for l in talk { if let f = l.from { latest[f] = l.id }; for g in l.given ?? [] { latest[g.chat ?? g.mate] = l.id } }
        n.said = talk.map { l in
            let from = l.from.flatMap { id in team.team[id] }, there = l.from.flatMap { id in from == nil ? model.original(id) ?? model.chats.first { $0.id == id } : nil }
            return .init(id: l.id, who: l.who == .you ? .you : l.who == .note ? .note : .agent, text: BoardNote.clip(l.text), at: l.at,
                         from: l.from.map { _ in from?.name ?? there?.title ?? "Someone who left" }, about: l.from.flatMap(about), face: l.from.flatMap { face(model.chat(mate: $0) ?? there) },
                         given: l.given?.map { g in
                             let c = g.chat.map { id in model.chats.first { $0.id == id } } ?? model.chat(mate: g.mate), now = latest[g.chat ?? g.mate] == l.id
                             return .init(name: g.chat == nil ? team.team[g.mate]?.name ?? "Someone who left" : c?.title ?? "A chat that's gone", about: g.chat == nil ? about(g.mate) : nil, face: face(c), text: BoardNote.clip(g.text, 600),
                                          state: now ? c.map { "\($0.state)" } : nil, out: now ? c.flatMap { let o = $0.subs.filter { !$0.back }.count; return o > 0 ? o : nil } : nil)
                         })
        }
        // The main chat's own questions, everybody else's, and the ones asked in a room.
        let keys = team.team.mates.map { ($0.id, $0.id) } + team.team.rooms.flatMap { r in r.members.map { (TeamModel.key(r.id, $0), $0) } }
        n.asks = keys.flatMap { key, id in
            (team.status[key]?.asks ?? []).map { a in
                .init(id: a.id, key: key, name: team.team[id]?.name ?? "Agent", about: about(id), face: face(model.chat(mate: id)), title: a.title, detail: a.detail.map { $0.count > 6000 ? BoardNote.clip($0, 6000) + "\n\nThere's more. Read the rest on your Mac before you allow it." : $0 },
                      plan: a.tool == "ExitPlanMode", always: a.canKeep, questions: a.questions.map { .init(text: $0.text, options: $0.options, many: $0.many) }, picture: a.picture.flatMap(small))
            }
        }
        n.cards = model.phoneCards.prefix(30).map(card)
        n.groups = AgentBoard.groups(model.others, book: model.book, leads: Set(team.team.mates.filter(\.looksAfter).map(\.chatID)), main: lead.chatID).prefix(40).map { g in
            let r = BoardNote.rows(g.everyone.map { c in
                .init(id: c.id, name: c.title, face: face(c), state: "\(c.state)", note: c.note.map { BoardNote.clip($0, 300) }, at: c.lastActive.rounded(), leads: c.id == g.lead?.id,
                      tell: c.source != .codex && !c.gone, place: c.source == .here ? nil : c.source.label, subs: c.subs.prefix(30).map(sub))
            })
            return .init(name: g.name, tell: g.folder != nil || g.lead != nil, rows: r.rows, more: r.more)
        }
        return n.fitted()
    }

    /// One chat, to read on the phone. It goes where whole conversations already go.
    private func read(_ id: String) {
        guard let p = desk.pairing(), CloudRelay.shared.ready, let c = model.chats.first(where: { $0.id == id }) else { return }
        transcript(c) { t in
            guard let body = try? p.seal(t) else { return }
            CloudRelay.shared.save(p.cloudName(.transcript), data: Data(body.utf8))
        }
    }
    private func transcript(_ c: AgentChat, done: @escaping (DeskTranscript) -> Void) {
        let now = Date().timeIntervalSince1970
        if c.source == .here {
            let id = String(c.id.dropFirst(5)); team.load(id)
            let l = team.talk(id).suffix(120).map { l in DeskTranscript.Entry(role: l.who == .you ? .you : l.who == .tool ? .tool : .claude, text: BoardNote.clip(l.text), at: l.at) }
            return done(DeskTranscript(session: c.id, project: c.project, at: now, entries: Array(l), files: []))
        }
        model.feed.queue.async { [feed = model.feed] in
            let k = feed.peek(c.conversation)
            DispatchQueue.main.async { done(DeskTranscript(session: c.id, project: c.project, at: now, entries: k.entries.map { var e = $0; e.text = BoardNote.clip(e.text); return e }, files: k.files)) }
        }
    }

#if DEBUG
    /// The isolated test copy: a note from a pretend phone, sealed and opened again on the way, and what it'd see.
    func test(_ op: String, _ q: [String: String]) -> String {
        let p = WidgetPairing.new(), now = Date().timeIntervalSince1970
        if op == "phonesend" {
            let n = PhoneNote(at: now, action: q["action"], session: q["session"], ask: q["ask"], text: q["text"], title: q["title"])
            guard let s = try? p.seal(n), let back = NoteSeal.open(s, key: p.key, room: p.room).flatMap(PhoneNote.decode) else { return "{}" }
            return "{\"taken\":\(phone(back))}"
        }
        if op == "phoneread" {
            guard let c = model.chats.first(where: { $0.id == q["session"] }) else { return "{}" }
            var out = "{}"; let wait = c.source == .here
            transcript(c) { t in out = (try? JSONEncoder().encode(t)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"; if !wait, let f = q["to"], f.hasPrefix("/private/tmp/") { try? out.write(toFile: f, atomically: true, encoding: .utf8) } }
            return out
        }
        guard let s = try? p.seal(note(now)), let n = p.openBoard(Data(s.utf8)), let d = try? JSONEncoder().encode(n) else { return "{}" }
        return "{\"watched\":\(watched),\"bytes\":\(s.utf8.count),\"note\":\(String(decoding: d, as: UTF8.self))}"
    }
#endif
}
