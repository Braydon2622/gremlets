#if DEBUG
import AppKit
import Foundation
import GremletsCore

/// For the isolated test copy only: presses the team's buttons by name and says where everything stands.
func teamTest(_ m: AgentsModel, _ op: String, _ q: [String: String]) -> String {
    let t = m.team, text = q["text"] ?? ""
    let id = (q["who"] == "lead" ? t.team.lead : t.team.mates.first { $0.name == q["who"] })?.id ?? "", room = t.team.rooms.first?.id ?? "", key = q["room"] != nil ? TeamModel.key(room, id) : id
    switch op {
    case "hire": m.hire(folder: q["folder"] ?? "/", name: q["who"] ?? "", job: q["job"] ?? "") { $0.ownCopy = q["copy"] != nil; $0.trust = Teammate.Trust(rawValue: q["trust"] ?? "ask") ?? .ask }
    case "team": m.makeTeam()
    case "setup": m.ensureLead(); for f in (q["folders"] ?? "").split(separator: ",").map(String.init) where !t.team.mates.contains(where: { $0.folder == f }) { m.join(f) }; m.page = .home
    case "lead": m.tellLead(text)
    case "takeback": for c in m.chats { m.left(c).forEach(m.takeBack) }
    case "address": m.address(text)
    case "trust": m.trustAll(Teammate.Trust(rawValue: text) ?? .ask)
    case "quit": (NSApp.delegate as? AppDelegate)?.quitAnyway = true; DispatchQueue.main.async { NSApp.terminate(nil) }
    case "plan": if let p = m.book.plans.last { m.start(p) }
    case "page": m.page = ["home": .home, "playbooks": .playbooks, "lessons": .lessons, "copies": .copies, "running": .running, "room": .room(room), "all": .chats(.all)][q["to"] ?? ""] ?? .mate(id)
    case "send": m.tell(mate: id, text)
    case "stop": t.stop(key)
    case "allow": if let a = t.status[key]?.asks.first { t.allow(key, a, forNow: q["now"] != nil) }
    case "deny": if let a = t.status[key]?.asks.first { t.deny(key, a, why: text) }
    case "choose": if let a = t.status[key]?.asks.first, let x = a.questions.first { t.choose(key, a, [x.text: text]) }
    case "keep": if let l = t.talk(id).last(where: { $0.lesson != nil }) { t.keepLesson(id, l, everyone: q["all"] != nil) }
    case "hand": if let l = t.talk(id).last(where: { $0.hands?.isEmpty == false }), let h = l.hands?.first { t.hand(id, l, h) }
    case "helper": m.helper(for: id, text)
    case "room": m.openRoom(t.team.mates.filter { (q["with"] ?? "").split(separator: ",").map(String.init).contains($0.name) }.map(\.id), name: text)
    case "tell": t.tell(room, text)
    case "hush": t.hush(room)
    case "job": if let b = t.team.books.first(where: { $0.name == q["book"] }) { t.startJob(text, b, id) }
    case "approve": if let j = t.team.jobs.first { t.approve(j) }
    case "again": if let j = t.team.jobs.first { t.again(j, text) }
    case "timer": let c = Calendar.current.dateComponents([.hour, .minute], from: Date()); t.change { $0.timers.append(TeamTimer(mate: id, text: text, hour: c.hour!, minute: c.minute!, days: [], at: Date().timeIntervalSince1970 - 120)) }
    case "fresh": t.startFresh(id)
    case "go": t.letGo(id)
    case "bring": if let c = m.chats.first(where: { $0.id == q["chat"] }) { m.deliver(text, to: c, away: q["away"] != nil) }
    case "again-out": if let o = m.outbox.first { m.go(o) }
    case "clear-out": m.outbox.forEach(m.takeBack)
    case "read": if let l = t.talk(id).last { t.readAloud(l) }
    case "terminal": m.newAgent(prompt: text); m.draft?.folder = q["folder"] ?? "/"; m.draft?.terminal = true; m.draft?.ownCopy = q["copy"] != nil; m.start()
    case "answer": if let c = m.cards.first(where: { $0.who == q["who"] || $0.title == q["who"] }) { m.answer(c, text) }
    case "again-card": if let c = m.cards.first(where: { $0.who == q["who"] || $0.title == q["who"] }) { m.again(c) }
    case "dismiss": if let c = m.cards.first(where: { $0.who == q["who"] || $0.title == q["who"] }) { m.dismiss(c) }
    case "clear-done": m.clearFinished()
    case "need": m.need = m.cards.first { $0.title == text }?.id
    case "size": AgentsWindow.last?.size(Double(q["w"] ?? "") ?? 1120, Double(q["h"] ?? "") ?? 740)
    case "auto": m.hints.answers = text == "1"
    case "look": m.look = text
    case "about": t.change { $0.about = text }
    default: break
    }
    func j<T: Encodable>(_ v: T) -> String { (try? JSONEncoder().encode(v)).map { String(decoding: $0, as: UTF8.self) } ?? "null" }
    let st = t.status.map { k, s in "\(j(k)):{\"busy\":\(s.busy),\"typing\":\(j(s.typing)),\"doing\":\(j(s.doing)),\"key\":\(s.key),\"subs\":\(j(s.subs.map { [$0.what, $0.back ? "back" : "out"] })),\"asks\":\(j(s.asks.map { [$0.tool, $0.title, $0.detail ?? ""] + $0.questions.flatMap(\.options) }))}" }
    let board = t.team.mates.map { x in "\(j(x.name)):[\(j(x.id)),\(j(m.chat(mate: x.id).map { "\($0.state)" } ?? "")),\(j(m.book.keepers[x.chatID] ?? ""))]" }
    return "{\"hints\":\(j(m.hints.found)),\"cards\":\(j(m.cards.map { ["\($0.kind)", $0.title, $0.who, $0.line ?? ""] })),\"errands\":\(j(m.errands)),\"outbox\":\(j(m.outbox)),\"pinned\":\(j(Array(m.book.pinned))),\"listed\":\(j(m.chats.map { [$0.id, $0.title, "\($0.source)", "\($0.state)"] })),\"may\":\(m.mayType),\"toast\":\(j(m.toast)),\"reading\":\(t.reading != nil),\"team\":\(j(t.team)),\"status\":{\(st.joined(separator: ","))},\"board\":{\(board.joined(separator: ","))},\"lines\":\(j(t.talk(id))),\"copies\":\(j((m.copies ?? []).map { [$0.project, $0.path, "\($0.changed)", "\($0.extra)"] })),\"running\":\(j((m.running ?? []).map { [$0.title, $0.place] })),\"others\":\(j(m.chats.filter { $0.source != .here && !$0.subs.isEmpty }.map { [$0.title] + $0.subs.map { $0.what + ($0.back ? " back" : " out") } })),\"left\":\(j(m.chats.filter { !m.left($0).isEmpty }.map(\.title))),\"needs\":\(m.count(.state(.needsYou)))}"
}
#endif
