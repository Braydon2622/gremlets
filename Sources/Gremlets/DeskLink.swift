import AppKit
import GremletsCore

/// The remote desk, Mac side (GremletsCore/RemoteDesk.swift has the shapes). Claude Code's hooks
/// (scripts/gremlet-phone-gate) bring the moments that need you here while you're away; this sends them to the paired
/// iPhone, waits for the answer, and gives it back to the hook. It also keeps the tasks you queue from the phone, the
/// jobs under `gremlet watch`, the overnight report, and two guards: a session stuck in a loop, and Claude's usage
/// limit running out early.
final class DeskLink {
    /// Asks are only taken over when the Mac has been idle this long; touching it again hands them back.
    static let awayAfter: Double = 300
    static var haltFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/Halt")
    }

    private struct Open {
        var ask: DeskAsk
        var key: String
        var event: String
        var questions: [(question: String, options: [String])] = []
        var answer: DeskAnswer?
        var source: String?
        /// Whether a hook is waiting on it (stuck warnings have none), and when it last checked.
        var hooked: Bool
        var polled: Double
        /// A session that stopped while you were here: it listens for a reply from the phone (shown under Recent
        /// chats, no alert) until you touch the Mac.
        var quiet = false
        /// Shown in the Agents window, because you were looking at it when it came up.
        var local = false
    }
    /// The Agents window is in front: a permission or a question that comes up now can be answered in it.
    var lookingAtAgents: () -> Bool = { false }

    // Wiring (set by the app).
    var phoneReady: () -> Bool = { false }
    var pairing: () -> WidgetPairing? = { nil }
    var shortID: (String) -> String? = { _ in nil }
    var key: (String) -> String? = { _ in nil }
    var projectName: (String) -> String = { $0 }
    var showDetails: () -> Bool = { false }
    var doneAlerts: () -> Bool = { true }
    /// Sessions Claude has open right now: key → project.
    var liveSessions: () -> [String: String] = { [:] }
    var sendAlert: (_ title: String, _ body: String, _ category: String, _ urgent: Bool, _ extra: [String: Any], _ collapse: String?) -> Void = { _, _, _, _, _, _ in }
    /// Jobs changed: redraw the Live Activity (with an alert when one ended).
    var jobsChanged: (_ alert: (title: String, body: String)?) -> Void = { _ in }
    var say: (String) -> Void = { _ in }
    var onChange: () -> Void = {}
    /// The asks on the phone changed and the note is out: redraw the iPhone widgets (their answer buttons).
    var asksPosted: () -> Void = {}

    private let d = UserDefaults.standard
    private var open: [String: Open] = [:]
    private(set) var queue: [DeskQueued] = []
    private(set) var jobs: [DeskJob] = []
    private var events: [DeskEvent] = []
    /// Each session's latest reply from Claude (the phone's Recent chats).
    private var chats: [DeskChat] = []
    /// Each session's transcript file (session key → path), so the phone can read a whole conversation.
    // Older builds stored these still URL-encoded ("%2FUsers%2F…"), so nothing could open them: decode on the way in.
    private var transcripts: [String: String] = (UserDefaults.standard.dictionary(forKey: "desk.transcripts") as? [String: String] ?? [:])
        .mapValues { DeskLink.plainPath($0) }
    /// Short ids the phone has seen (from Recent chats) → session keys, so an ended session can still be read.
    private var shortKeys: [String: String] = UserDefaults.standard.dictionary(forKey: "desk.shortKeys") as? [String: String] ?? [:]
    private let transcriptQueue = DispatchQueue(label: "gremlets.transcript", qos: .userInitiated)
    /// Used only on transcriptQueue.
    private nonisolated(unsafe) var tokenCounter = ChatTokens()
    /// What's pinned on the phone's home screen (PinShelf.swift).
    let pins = PinShelf()
    /// Claude on a schedule (ClaudeSchedule.swift).
    let schedule = ClaudeSchedule()
    /// The morning briefing and nudges Claude leaves for the phone (AssistantShelf.swift).
    let assistant = AssistantShelf()
    /// Sessions started from the phone (Siri's Ask Claude, Start): session key → the id the phone sent, so their
    /// replies are tagged for it and always reach the phone.
    private var origins: [String: String] = [:]
    private var usage: DeskUsage?
    private var loopGuard = LoopGuard()
    private var usageGuard = UsageGuard()
    private var lastPosted: DeskNote?
    private var lastPostedAt: Double = 0

    init() {
        if let q = d.savedList(DeskQueued.self, "desk.queue") { queue = q }
        if let e = d.savedList(DeskEvent.self, "desk.events") { events = e }
        if let c = d.savedList(DeskChat.self, "desk.chats") {
            // Older builds gave one chat a new short id each time it came back: keep only its newest card.
            // Move each card to the session's stable short id (the one new replies use), then keep one per session.
            var seen = Set<String>()
            chats = c.sorted { $0.at > $1.at }.compactMap { chat -> DeskChat? in
                var chat = chat
                if let key = shortKeys[chat.session] { chat.session = TerrariumBoard.shortID(key) }
                return seen.insert(chat.session).inserted ? chat : nil
            }
            for key in Set(shortKeys.values) { shortKeys[TerrariumBoard.shortID(key)] = key }
            if chats.count != c.count || zip(chats, c).contains(where: { $0.session != $1.session }) {
                if let data = try? JSONEncoder().encode(chats) { d.set(data, forKey: "desk.chats") }
                d.set(shortKeys, forKey: "desk.shortKeys")
            }
        }
        // Cards from before token counting: count them now (off the main thread).
        for chat in chats where chat.tokens == nil {
            if let key = shortKeys[chat.session] { countTokens(session: chat.session, key: key) }
        }
        pins.onChange = { [weak self] in self?.changed() }
        schedule.onChange = { [weak self] in self?.changed() }
        assistant.onChange = { [weak self] in self?.changed() }
        schedule.start = { [weak self] pin, message in self?.pins.start(pin, message: message) ?? false }
        schedule.ran = { [weak self] s, ok in
            guard let self else { return }
            self.say(ok ? "Starting your scheduled Claude task on \(s.title)" : "Couldn't start the scheduled task on \(s.title)")
            if !ok, self.phoneReady() {
                self.sendAlert("Scheduled task didn't start", "\(s.title) isn't on this Mac any more, or Terminal wouldn't open.", "JOB", false, [:], "sched-\(s.id)")
            }
        }
    }

    /// The menu's switch: hand Claude's prompts to the iPhone while you're away.
    var enabled: Bool {
        get { d.object(forKey: "desk.enabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "desk.enabled"); if !newValue { releaseAll() } }
    }
    var morningOn: Bool {
        get { d.object(forKey: "desk.morning") as? Bool ?? true }
        set { d.set(newValue, forKey: "desk.morning") }
    }
    var guardsOn: Bool {
        get { d.object(forKey: "desk.guards") as? Bool ?? true }
        set { d.set(newValue, forKey: "desk.guards") }
    }
    /// The hooks have talked to us at least once (so the menu can say whether the remote is installed).
    var hookSeen: Bool { d.double(forKey: "desk.hookSeen") > 0 }

    private var away: Bool {
#if DEBUG
        if let s = ProcessInfo.processInfo.environment["GREMLETS_PRETEND_IDLE"].flatMap(Double.init) { return s >= Self.awayAfter }
#endif
        return SystemSignals.idleSeconds() >= Self.awayAfter
    }
    var openCount: Int { open.values.filter { $0.answer == nil }.count }
    /// Open asks that need an answer or an approval (a plain "Claude is done" note doesn't).
    var needCount: Int { open.values.filter { $0.answer == nil && $0.ask.needsYou }.count }
    /// A session has a question out on the phone (so the plain "Claude is done" alert would be a double buzz).
    /// Each session's oldest unanswered ask (by short id), for the Lock Screen's answer buttons.
    func liveAsks() -> [String: LiveClaude.Ask] {
        var out: [String: DeskAsk] = [:]
        for o in open.values where o.answer == nil && !o.quiet {
            if let have = out[o.ask.session], have.at <= o.ask.at { continue }
            out[o.ask.session] = o.ask
        }
        return out.mapValues { LiveClaude.Ask($0) }
    }

    func hasOpen(session short: String) -> Bool { open.values.contains { $0.ask.session == short && $0.answer == nil && !$0.quiet } }
    var wantsFastPoll: Bool { openCount > 0 }

    // MARK: From the hook

    /// POST /desk/ask with the hook's JSON. Answers at once ({"pass":true}, or a queued task), or opens an ask and
    /// tells the hook how long to wait for it.
    func ask(_ body: String?) -> (Int, String) {
        let now = Date().timeIntervalSince1970
        d.set(now, forKey: "desk.hookSeen")
        guard let body, let data = body.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (400, #"{"ok":false,"error":"send the hook's JSON"}"#) }
        let event = j["event"] as? String ?? ""
        let key = String(((j["session"] as? String) ?? "default").filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(64))
        let rawProject = SpeechText.clean(j["project"] as? String) ?? "Claude"
        let project = projectName(rawProject)
        let short = shortID(key) ?? String(key.prefix(6))
        if shortKeys[short] != key {
            shortKeys[short] = key
            if shortKeys.count > 60 { shortKeys = Dictionary(uniqueKeysWithValues: shortKeys.suffix(40).map { ($0.key, $0.value) }) }
            d.set(shortKeys, forKey: "desk.shortKeys")
        }

        // Every reply Claude finishes goes on the phone's Recent chats.
        if let o = (j["origin"] as? String).map({ String($0.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(40)) }), !o.isEmpty {
            origins[key] = o
            if origins.count > 40 { origins = Dictionary(uniqueKeysWithValues: origins.suffix(20).map { ($0.key, $0.value) }) }
        }
        let origin = origins[key]
        if event == "Stop", var c = DeskChat.from(stop: j["message"] as? String ?? "", session: short, project: project, at: now) {
            c.origin = origin
            c.topic = (j["topic"] as? String).flatMap(DeskText.topic) ?? chats.first { $0.session == short }?.topic
            c.tokens = chats.first { $0.session == short }?.tokens
            chats = DeskChat.record(c, in: chats)
            if let data = try? JSONEncoder().encode(chats) { d.set(data, forKey: "desk.chats") }
            changed(quietly: true)
            countTokens(session: short, key: key)
        }

        // A task you queued on the phone starts as soon as Claude stops (whether you're here or not).
        if event == "Stop", let i = queue.firstIndex(where: { $0.session == nil || $0.session == short }) {
            let q = queue.remove(at: i)
            saveQueue()
            log(.queued, project: project, text: q.text)
            say("\(rawProject): starting on your next message")
            return (200, json(["state": "reply", "text": q.text, "source": "queue"]))
        }
        // An agent in the Gremlets window has its own place to ask and to be answered (TeamModel.swift).
        if j["inside"] as? Bool == true, event == "Stop" || !away { return (200, #"{"pass":true}"#) }
        let here = !away && (event == "PermissionRequest" || event == "PreToolUse") && lookingAtAgents()
        guard here || (enabled && phoneReady()) else { return (200, #"{"pass":true}"#) }
        // Nobody's phone buzzes for something that's right in front of you.
        let sendAlert: (String, String, String, Bool, [String: Any], String?) -> Void = here ? { _, _, _, _, _, _ in } : self.sendAlert
        if !away && !here {
            // You're at the Mac: no alert, but the session listens so a reply from the phone goes straight in.
            // Touching the Mac hands it back to the terminal (tick).
            guard event == "Stop", j["review"] == nil else { return (200, #"{"pass":true}"#) }
            let id = DeskAsk.newID()
            let message = j["message"] as? String ?? ""
            open[id] = Open(ask: DeskAsk(id: id, session: short, project: project, kind: .question, title: "Claude is done",
                                         detail: message.isEmpty ? nil : DeskText.message(message), at: now),
                            key: key, event: event, hooked: true, polled: now, quiet: true)
            // You asked from the phone (Siri): the answer goes there even though you're at the Mac.
            if origin != nil { sendAlert("\(project): Claude answered", answerBody(message), "REPLY", false, ["ask": id, "session": short], short) }
            changed()
            return (200, json(["id": id, "wait": 12 * 3600]))
        }

        let id = DeskAsk.newID()
        var o: Open
        var wait: Double = 3600
        switch event {
        case "PermissionRequest":
            let input = j["input"] as? [String: Any] ?? [:]
            let (title, detail) = DeskText.permission(tool: j["tool"] as? String ?? "", input: input)
            o = Open(ask: DeskAsk(id: id, session: short, project: project, kind: .permission, title: title, detail: detail,
                                  canAlways: (j["always"] as? Bool) == true, at: now),
                     key: key, event: event, hooked: true, polled: now)
            let body = showDetails() ? (detail ?? "Allow or deny from here.") : "Tap to see what it wants to do, then Allow or Deny."
            sendAlert("\(project): \(title)?", body, o.ask.category, true, ["ask": id, "session": short], short)
        case "Stop" where (j["review"] as? [String: Any]).flatMap({ DeskReview(hook: $0, id: id, project: project, at: now) }) != nil:
            // Claude finished with changes in the repo: review them from the phone.
            var r = DeskReview(hook: j["review"] as! [String: Any], id: id, project: project, at: now)!
            if !showDetails() { r.summary = nil }
            o = Open(ask: DeskAsk(id: id, session: short, project: project, kind: .review, title: "Review changes",
                                  detail: r.line, at: now),
                     key: key, event: event, hooked: true, polled: now)
            wait = 12 * 3600
            reviews.add(r)
            postReviews()
            sendAlert("\(project): review Claude's changes", r.line + ". Commit, ask for changes, or discard.", o.ask.category, false,
                      ["ask": id, "session": short], short)
        case "Stop":
            let message = j["message"] as? String ?? ""
            let question = DeskText.lastQuestion(message)
            let asking = question.contains("?")
            o = Open(ask: DeskAsk(id: id, session: short, project: project, kind: .question,
                                  title: asking ? "Claude asks" : "Claude is done",
                                  detail: message.isEmpty ? nil : DeskText.message(message), at: now),
                     key: key, event: event, hooked: true, polled: now)
            wait = 12 * 3600
            if origin != nil && !asking {
                sendAlert("\(project): Claude answered", answerBody(message), o.ask.category, false, ["ask": id, "session": short], short)
            } else if asking || doneAlerts() {
                let body = showDetails() && !question.isEmpty ? question : (asking ? "Claude has a question. Reply here and it carries on." : "Reply here to give it the next step.")
                sendAlert("\(project): \(o.ask.title)", body, o.ask.category, asking, ["ask": id, "session": short], short)
            }
        case "PreToolUse":
            let qs = (j["questions"] as? [[String: Any]] ?? []).map { (question: $0["question"] as? String ?? "", options: $0["options"] as? [String] ?? []) }
            guard let first = qs.first, !first.question.isEmpty else { return (200, #"{"pass":true}"#) }
            o = Open(ask: DeskAsk(id: id, session: short, project: project, kind: .choice, title: "Claude asks",
                                  detail: DeskText.excerpt(first.question, 2000), options: first.options, at: now),
                     key: key, event: event, questions: qs, hooked: true, polled: now)
            let numbered = first.options.enumerated().map { "\($0.offset + 1) \($0.element)" }.joined(separator: " · ")
            let body = showDetails() ? "\(DeskText.clip(first.question, 140))\n\(numbered)" : "Claude has a question with \(first.options.count) choices. Reply with a number."
            sendAlert("\(project): Claude asks", body, o.ask.category, true, ["ask": id, "session": short], short)
        default:
            return (200, #"{"pass":true}"#)
        }
        o.local = here
        open[id] = o
        log(.asked, project: project, text: o.ask.title)
        changed()
        return (200, json(["id": id, "wait": wait]))
    }

    /// POST /desk/wait?id= — the hook checking in (every second or two).
    func wait(_ q: [String: String]) -> (Int, String) {
        guard let id = q["id"], var o = open[id] else { return (200, #"{"state":"pass"}"#) }
        if q["timeout"] != nil { open[id] = nil; changed(); return (200, #"{"state":"pass"}"#) }
        guard let a = o.answer else {
            o.polled = Date().timeIntervalSince1970; open[id] = o
            return (200, #"{"state":"pending"}"#)
        }
        open[id] = nil
        changed()
        var wire: [String: Any] = a.wire
        if let s = o.source { wire["source"] = s }
        if o.event == "PermissionRequest", case .reply(let text) = a { wire = ["state": "deny", "text": text] }
        if o.event == "PreToolUse", case .reply(let text) = a {
            // One answer per question: "2" or "Vue" for one question; "2; 1" for two.
            let parts = text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            var answers: [String: String] = [:]
            for (i, item) in o.questions.enumerated() {
                answers[item.question] = DeskText.choose(i < parts.count ? parts[i] : parts.first ?? text, from: item.options)
            }
            wire["answers"] = answers
        }
        return (200, json(wire))
    }

    // MARK: From the phone

    func phone(_ n: PhoneNote) {
        guard let action = n.action, n.isFor("mac") else { return }
        let now = Date().timeIntervalSince1970
        if action == "queue" {
            guard let text = n.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            let target = n.session.flatMap { $0.isEmpty ? nil : $0 }
            // Claude is sitting at a stop waiting for the phone: it starts right away.
            if let (id, _) = open.first(where: { $0.value.event == "Stop" && $0.value.answer == nil && (target == nil || $0.value.ask.session == target) }) {
                open[id]?.answer = .reply(String(text.prefix(2000))); open[id]?.source = "queue"
            } else {
                queue.append(DeskQueued(id: DeskAsk.newID(), session: target, text: String(text.prefix(2000)), at: now))
                if queue.count > 100 { queue.removeFirst(queue.count - 100) }
                saveQueue()
                say("Queued from your iPhone: \(DeskText.clip(text, 60))")
            }
            changed()
            return
        }
        if action == "unqueue", let id = n.ask { queue.removeAll { $0.id == id }; saveQueue(); changed(); return }
        // Pins on the phone's home screen.
        switch action {
        case "pin":
            if let id = n.ask { pins.pin(project: id) } else if let link = n.text { pins.pin(link: link, title: n.title) }
            return
        case "unpin":
            if let id = n.ask { pins.unpin(id); schedule.forget(pin: id) }
            return
        case "schedule":
            // A pin, or "home" (a new chat in your home folder, like the morning briefing).
            guard let id = n.ask, let text = n.text, let when = n.when else { return }
            let title = id == PinShelf.home ? (n.title.flatMap { SpeechText.clean($0) } ?? "A new chat") : pins.pins.first { $0.id == id }?.title
            guard let title else { return }
            DispatchQueue.main.async {
                if let s = self.schedule.add(pin: id, title: String(title.prefix(80)), message: text, when: when) {
                    self.say("Scheduled: \(s.when()) on \(title)")
                }
            }
            return
        case "unnudge":
            if let id = n.ask { DispatchQueue.main.async { self.assistant.remove(id) } }
            return
        case "unschedule":
            if let id = n.ask { DispatchQueue.main.async { self.schedule.remove(id) } }
            return
        case "runnow":
            if let id = n.ask { DispatchQueue.main.async { self.schedule.runNow(id) } }
            return
        case "openpin":
            if let id = n.ask { DispatchQueue.main.async { self.pins.open(id) } }
            return
        case "start":
            guard let id = n.ask, let text = n.text else { return }
            // Shared from another app with a picture: fetch it, save it here, and give Claude its path.
            if let image = n.title, image.hasPrefix("image:") {
                fetchSharedImage(String(image.dropFirst(6))) { path in
                    let note = path.map { "\n\nI shared a picture with you, saved at \($0) (read it)." } ?? "\n\n(I shared a picture, but it didn't arrive.)"
                    var m = n; m.title = nil; m.text = text + note
                    self.phone(m)
                }
                return
            }
            DispatchQueue.main.async {
                let origin = n.session.map { String($0.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(40)) }
                let ok = self.pins.start(id, message: text, origin: origin)
                let name = id == PinShelf.home ? "your Mac" : self.pins.pins.first { $0.id == id }?.title ?? "that project"
                self.say(ok ? "Starting Claude on \(name) from your iPhone" : "Couldn't start Claude on \(name)")
                if !ok, self.phoneReady() {
                    self.sendAlert("Couldn't start Claude", "\(name) isn't on this Mac any more, or Terminal wouldn't open.", "JOB", false, [:], "start-\(id)")
                }
            }
            return
        case "transcript":
            if let s = n.session { sendTranscript(short: s) }
            return
        default: break
        }
        if action == "stop", n.ask == nil, let s = n.session, let key = key(s) {
            halt(key)
            return
        }
        if let id = n.ask { self.answer(id, action: action, text: n.text) }
    }

    /// What's waiting for an answer right now, by session key (the Agents window's cards).
    var asksHere: [String: DeskAsk] {
        Dictionary(open.values.filter { $0.local && $0.answer == nil }.map { ($0.key, $0.ask) }, uniquingKeysWith: { a, b in a.at <= b.at ? a : b })
    }
    /// Chats that finished their turn and only wait for a reply from the phone. Claude still calls those busy.
    var finished: Set<String> { Set(open.values.filter { $0.event == "Stop" && $0.answer == nil }.map(\.key)) }
    /// Not here after all: Claude asks in its own window.
    func handBack(_ id: String) { if open[id]?.local == true { open[id]?.answer = .pass; changed() } }
    /// Claude's plan limits, as last heard.
    var limits: DeskUsage? { usage }
    /// Your next message for a session: it starts on it as soon as it finishes what it's doing.
    func leave(_ text: String, for key: String) {
        queue.append(DeskQueued(id: DeskAsk.newID(), session: shortID(key) ?? String(key.prefix(6)), text: String(text.prefix(2000)), at: Date().timeIntervalSince1970))
        if queue.count > 100 { queue.removeFirst(queue.count - 100) }
        saveQueue(); changed()
    }
    func left(for key: String) -> [DeskQueued] { queue.filter { $0.session == (shortID(key) ?? String(key.prefix(6))) } }
    func takeBack(_ id: String) { queue.removeAll { $0.id == id }; saveQueue(); changed() }
    func stop(_ key: String) { halt(key, from: "") }

    /// An answer you gave: on the phone, or in the Agents window.
    func answer(_ id: String, action: String, text: String?) {
        guard let o = open[id], o.answer == nil, let answer = DeskAnswer(action: action, text: text) else { return }
        log(.answered, project: o.ask.project, text: action)
        switch o.ask.kind {
        case .stuck:
            if answer == .stop { halt(o.key) }
            open[id] = nil
        case .permission:
            // A typed reply to a permission prompt means "no, do this instead" (see wait()).
            guard answer != .keepGoing, answer != .pass else { return }
            open[id]?.answer = answer
        case .question, .choice:
            if case .reply = answer { open[id]?.answer = answer } else if answer == .stop || answer == .deny { open[id]?.answer = .pass }
        case .review:
            switch answer {
            case .commit, .discard, .reply: open[id]?.answer = answer
            case .stop, .deny, .pass: open[id]?.answer = .pass
            default: return
            }
        }
        changed()
    }

    /// Claude's reply as an alert body (only when the Mac shows details on the Lock Screen).
    private func answerBody(_ message: String) -> String {
        let m = DeskText.message(message)
        return showDetails() && !m.isEmpty ? DeskText.clip(m, 300) : "Tap to read it, or reply here to keep going."
    }

    // MARK: The briefing and nudges (from Claude, through the MCP tools)

    func postBrief(_ b: DeskBrief) {
        assistant.setBrief(b)
        say(b.headline.isEmpty ? "Your day is ready on your iPhone" : b.headline)
        guard phoneReady() else { return }
        sendAlert(b.headline.isEmpty ? "Your day" : b.headline, showDetails() ? b.alertBody : "Your briefing is ready. Open Gremlets to see it.",
                  "MORNING", false, ["brief": true], "brief")
    }

    func addNudge(_ n: DeskNudge) {
        assistant.add(n)
        say("I'll remind you: \(DeskText.clip(n.text, 50))")
        guard phoneReady() else { return }
        // "wake" also wakes the app in the background, so it sets the reminder up right away.
        sendAlert("Reminder set", "\(n.line(now: Date().timeIntervalSince1970)): \(showDetails() ? n.text : "open Gremlets to see it")",
                  "NUDGESET", false, ["nudge": n.id, "wake": true], "nudge-\(n.id)")
    }

    /// Lines for the evening summary: scheduled runs today, and how much usage is left.
    func recapExtras(now: Double = Date().timeIntervalSince1970) -> [String] {
        var out: [String] = []
        if let l = schedule.todayLine { out.append(l) }
        if let u = usage, now - u.at < 6 * 3600 {
            var parts: [String] = []
            if let w = u.week { parts.append("\(max(0, Int((100 - w).rounded())))% of the week") }
            if let f = u.fiveHour { parts.append("\(max(0, Int((100 - f).rounded())))% of this 5-hour window") }
            if !parts.isEmpty { out.append("Left: " + parts.joined(separator: ", ")) }
        }
        let upcoming = schedule.all.compactMap { s in s.due().map { (s, $0) } }.filter { $0.1 - now < 24 * 3600 }.min { $0.1 < $1.1 }
        if let (s, at) = upcoming {
            let f = DateFormatter(); f.dateFormat = "H:mm"
            out.append("Next: \(s.title) at \(f.string(from: Date(timeIntervalSince1970: at)))")
        }
        return out
    }

    /// Finds the picture `id` the phone shared (in any CloudKit environment), saves it under Application
    /// Support/Gremlets/Inbox, and calls back on the main queue with its path (nil if it never came).
    private func fetchSharedImage(_ id: String, tries: Int = 0, done: @escaping (String?) -> Void) {
        guard let p = pairing(), !CloudRelay.shared.envs.isEmpty else { return DispatchQueue.main.async { done(nil) } }
        let envs = CloudRelay.shared.envs
        var left = envs.count, found: SharedImage?
        for env in envs {
            CloudRelay.shared.fetch([p.cloudName(.image)], in: env) { recs in
                DispatchQueue.main.async {
                    if let img = p.openImage(recs?[p.cloudName(.image)]), img.id == id { found = img }
                    left -= 1
                    guard left == 0 else { return }
                    guard let img = found else {
                        // The picture's save may land a moment after the note: try a few more times.
                        if tries < 4 { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.fetchSharedImage(id, tries: tries + 1, done: done) } }
                        else { done(nil) }
                        return
                    }
                    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/Inbox")
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    // Pictures older than a week go.
                    let old = Date().addingTimeInterval(-7 * 86400)
                    for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                    where ((try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now) < old {
                        try? FileManager.default.removeItem(at: f)
                    }
                    let safe = String(id.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(40))
                    let url = dir.appendingPathComponent("shared-\(safe).jpg")
                    done((try? img.jpeg.write(to: url)) != nil ? url.path : nil)
                }
            }
        }
    }

    // MARK: Whole conversations

    /// Counts a chat's tokens from its transcript off the main thread (big chats are tens of MB), then puts the
    /// number on its card so the phone can sort chats by it.
    private func countTokens(session short: String, key: String) {
        guard let path = transcripts[key] else { return }
        transcriptQueue.async { [weak self] in
            let n = self?.tokenCounter.count(transcript: path) ?? 0
            DispatchQueue.main.async {
                guard let self, n > 0, let i = self.chats.firstIndex(where: { $0.session == short }), self.chats[i].tokens != n else { return }
                self.chats[i].tokens = n
                if let data = try? JSONEncoder().encode(self.chats) { self.d.set(data, forKey: "desk.chats") }
                self.changed(quietly: true)
            }
        }
    }

    static func plainPath(_ p: String) -> String { p.hasPrefix("%2F") ? (p.removingPercentEncoding ?? p) : p }

    func sawTranscript(key: String, path: String) {
        let path = Self.plainPath(path)
        guard transcripts[key] != path else { return }
        transcripts[key] = path
        if transcripts.count > 60 { transcripts = Dictionary(uniqueKeysWithValues: transcripts.suffix(40).map { ($0.key, $0.value) }) }
        d.set(transcripts, forKey: "desk.transcripts")
    }

    /// The phone asked to read a session's conversation: read its transcript (the newest 8 MB of it), add the
    /// project's uncommitted diff, seal it and put it in its own iCloud record. Nothing leaves the Mac unsealed.
    private func sendTranscript(short: String) {
        guard let p = pairing(), CloudRelay.shared.ready else { return }
        // The board knows sessions by short id; a chat that's ended may only be in the chats list.
        let key = key(short) ?? shortKeys[short]
        guard let key, let path = transcripts[key] else {
            let empty = DeskTranscript(session: short, project: "", at: Date().timeIntervalSince1970, entries: [], files: [])
            if let body = try? p.seal(empty) { CloudRelay.shared.save(p.cloudName(.transcript), data: Data(body.utf8)) }
            return
        }
        let project = chats.first { $0.session == short }?.project ?? ""
        transcriptQueue.async {
            guard let h = FileHandle(forReadingAtPath: path) else { return }
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            let limit: UInt64 = 8 << 20
            try? h.seek(toOffset: size > limit ? size - limit : 0)
            var data = (try? h.readToEnd()) ?? Data()
            if size > limit, let nl = data.firstIndex(of: UInt8(ascii: "\n")) { data = data[(nl + 1)...] }   // start on a whole line
            var (t, cwd) = DeskTranscript.parse(data, session: short, project: project, now: Date().timeIntervalSince1970)
            if t.project.isEmpty, let cwd { t.project = (cwd as NSString).lastPathComponent }
            if let cwd { t.diff = Self.gitDiff(cwd) }
            // CloudKit's record cap is 1 MB: drop the oldest entries until the sealed note fits.
            var body = try? p.seal(t)
            while let b = body, b.utf8.count > 900_000, t.entries.count > 20 {
                t.skipped += t.entries.count / 4; t.entries.removeFirst(t.entries.count / 4)
                if b.utf8.count > 900_000, t.entries.count <= 40 { t.diff = t.diff.map { String($0.prefix(20_000)) } }
                body = try? p.seal(t)
            }
            guard let body else { return }
            CloudRelay.shared.save(p.cloudName(.transcript), data: Data(body.utf8))
        }
    }

    private static func gitDiff(_ cwd: String) -> String? {
        guard FileManager.default.fileExists(atPath: cwd + "/.git") else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.arguments = ["-C", cwd, "diff", "HEAD", "--no-color", "--no-ext-diff"]
        let out = Pipe(); task.standardOutput = out; task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readData(ofLength: DeskTranscript.diffChars + 1)
        task.terminate()
        let s = String(decoding: data, as: UTF8.self)
        return s.isEmpty ? nil : DeskTranscript.clipDiff(s)
    }

    // MARK: Reviews

    private var reviews = DeskReviews()

    /// The diffs go in their own record (CloudKit only: they're far too big for an ntfy note).
    private func postReviews() {
        guard let p = pairing(), CloudRelay.shared.ready, let body = try? p.seal(reviews) else { return }
        CloudRelay.shared.save(p.cloudName(.reviews), data: Data(body.utf8))
    }

    /// Ends a session's turn before its next tool call (the PreToolUse hook finds this file).
    private func halt(_ key: String, from: String = " (from your iPhone)") {
        try? FileManager.default.createDirectory(at: Self.haltFolder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: Self.haltFolder.appendingPathComponent(key).path, contents: Data("stop".utf8))
        // Anything that session has open on the phone ends too.
        for (id, o) in open where o.key == key && o.answer == nil { open[id]?.answer = .stop }
        say("Stopping that Claude session\(from)")
        changed()
    }

    // MARK: From Claude's other hooks

    /// A session started a new turn: any stop request is spent.
    func sessionStarted(_ key: String) {
        try? FileManager.default.removeItem(at: Self.haltFolder.appendingPathComponent(key))
        loopGuard.forget(key)
    }

    /// A finished task, for the overnight report.
    func taskDone(project: String, summary: String?) {
        log(.task, project: projectName(project), text: showDetails() ? summary.map { DeskText.clip($0, 80) } : nil)
    }

    /// Every tool call: watches for a session going round in circles.
    func tool(session key: String, project: String, failed: Bool) {
        guard guardsOn, let fails = loopGuard.record(session: key, failed: failed, at: Date().timeIntervalSince1970) else { return }
        guard away, phoneReady() else { return }
        let name = projectName(project)
        let short = shortID(key) ?? String(key.prefix(6))
        let id = DeskAsk.newID()
        let a = DeskAsk(id: id, session: short, project: name, kind: .stuck, title: "Claude may be stuck",
                        detail: "\(fails) failed steps in the last 10 minutes.", at: Date().timeIntervalSince1970)
        open[id] = Open(ask: a, key: key, event: "stuck", hooked: false, polled: a.at)
        sendAlert("\(name): Claude may be stuck", "\(fails) failed steps in 10 minutes. Stop it, or let it keep trying.", a.category, true, ["ask": id, "session": short], "stuck-\(short)")
        changed()
    }

    /// The status line's plan-limit reading.
    func usage(_ q: [String: String]) {
        guard let five = q["five"].flatMap(Double.init) else { return }
        let now = Date().timeIntervalSince1970
        var u = DeskUsage(at: now)
        u.fiveHour = five
        u.fiveHourResets = q["fiveResets"].flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
        u.week = q["week"].flatMap(Double.init)
        u.weekResets = q["weekResets"].flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
        let (out, warn) = usageGuard.read(pct: five, resets: u.fiveHourResets, at: now)
        u.runsOutAt = out.map { ($0 / 300).rounded() * 300 }
        // Only a whole-percent change (or a new forecast) is news.
        if let old = usage, Int(old.fiveHour ?? -1) == Int(five), Int(old.week ?? -1) == Int(u.week ?? -1), old.runsOutAt == u.runsOutAt {
        } else {
            usage = u
            changed(quietly: true)
        }
        if warn, guardsOn, phoneReady(), let out, let resets = u.fiveHourResets {
            let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
            sendAlert("Claude limit: \(Int(five))% used",
                      "At this pace you'll run out around \(f.string(from: Date(timeIntervalSince1970: out))), \(DeskText.duration(resets - out)) before it resets at \(f.string(from: Date(timeIntervalSince1970: resets))).",
                      "USAGE", false, [:], "usage")
        }
    }

    // MARK: gremlet watch

    /// POST /job?do=start|progress|end
    func job(_ q: [String: String], decoded: (String) -> String) -> (Int, String) {
        let now = Date().timeIntervalSince1970
        guard let id = q["id"].map({ String(decoded($0).filter { $0.isLetter || $0.isNumber }.prefix(32)) }), !id.isEmpty else {
            return (400, #"{"ok":false,"error":"id is required"}"#)
        }
        switch q["do"] ?? "" {
        case "start":
            let name = DeskText.clip(SpeechText.clean(q["name"].map(decoded)) ?? "A job", 40)
            jobs.removeAll { $0.id == id }
            jobs.append(DeskJob(id: id, name: name, state: .running, started: now))
            jobs = Array(jobs.filter { $0.state == .running || now - ($0.ended ?? now) < 2 * 3600 }.suffix(6))
            jobsChanged(nil)
        case "progress":
            guard let i = jobs.firstIndex(where: { $0.id == id }), let line = q["line"].map(decoded),
                  let p = DeskText.percent(in: line), p != jobs[i].pct else { return (200, #"{"ok":true}"#) }
            jobs[i].pct = p
            jobsChanged(nil)
        case "end":
            guard let i = jobs.firstIndex(where: { $0.id == id }) else { return (200, #"{"ok":true}"#) }
            let code = q["code"].flatMap(Int.init) ?? 0
            jobs[i].ended = now; jobs[i].code = code
            jobs[i].state = code == 0 ? .done : .failed
            let j = jobs[i]
            let took = DeskText.duration(j.seconds)
            if code == 0 {
                log(.jobDone, project: j.name, text: took)
                jobsChanged(("✓ \(j.name) finished", "Took \(took)."))
            } else {
                let lines = (q["_body"] ?? "").split(whereSeparator: \.isNewline).map(String.init)
                let tail = lines.suffix(3).joined(separator: "\n")
                jobs[i].tail = tail.isEmpty ? nil : DeskText.clip(lines.suffix(6).joined(separator: " ⏎ "), 200)
                log(.jobFailed, project: j.name, text: "exit \(code)")
                jobsChanged(("✗ \(j.name) failed (exit \(code))", tail.isEmpty ? "After \(took)." : DeskText.clip(tail, 180)))
            }
            say(code == 0 ? "\(j.name): done ✓" : "\(j.name): failed")
        default:
            return (400, #"{"ok":false,"error":"do must be start, progress or end"}"#)
        }
        changed()
        return (200, #"{"ok":true}"#)
    }

    /// Jobs as Live Activity rows (running = working, failed = needs you, finished = done).
    func liveItems() -> [LiveClaude.Item] {
        let now = Date().timeIntervalSince1970
        return jobs.filter { $0.state == .running || now - ($0.ended ?? now) < 20 * 60 }.map { j in
            let label = j.pct.map { "\(j.name) \($0)%" } ?? j.name
            let state: TerrariumStatus.State = j.state == .running ? .thinking : (j.state == .failed ? .waiting : .done)
            return LiveClaude.Item(id: j.id, project: label, state: state, since: j.ended ?? j.started, kind: "job")
        }
    }

    // MARK: Every second

    func tick() {
        let now = Date().timeIntervalSince1970
        assistant.prune(now: now)
        // Asked in the Agents window, but you've looked elsewhere or walked off: Claude asks its own way after all.
        for (id, o) in open where o.local && o.answer == nil && (away || !lookingAtAgents()) { open[id]?.answer = .pass; changed() }
        // Back at the Mac: everything still open goes back to the terminal.
        if !open.isEmpty, SystemSignals.idleSeconds() < 2 {
            var any = false
            for (id, o) in open where o.answer == nil && now - o.ask.at > 3 && !o.local {
                if o.hooked { open[id]?.answer = .pass } else { open[id] = nil }
                any = true
            }
            if any { changed() }
        }
        // A hook that stopped asking (the session was closed, or you pressed Esc) leaves its ask behind.
        for (id, o) in open where o.hooked && now - o.polled > 30 { open[id] = nil; changed() }
        morning(now)
        schedule.tick(now)
        post(now)
    }

    private func releaseAll() {
        for (id, o) in open where o.answer == nil { if o.hooked { open[id]?.answer = .pass } else { open[id] = nil } }
        changed()
    }

    // MARK: The overnight report

    private var overnight: DeskOvernight?

    private func morning(_ now: Double) {
        let hour = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: now))
        if let o = overnight, hour >= 12 || o.day != StatsBook.dayKey(now) { overnight = nil; changed() }
        let day = StatsBook.dayKey(now)
        guard morningOn, hour >= MorningReport.hour, hour < 12, d.string(forKey: "desk.morningDay") != day else { return }
        d.set(day, forKey: "desk.morningDay")
        guard let r = MorningReport.make(events: events, openAsks: needCount, now: now) else { return }
        overnight = r
        changed()
        if phoneReady() {
            sendAlert("Overnight with Claude", r.headline + (needCount > 0 ? " · \(needCount) waiting on you" : ""), "MORNING", false, [:], "morning")
        }
    }

    private func log(_ kind: DeskEvent.Kind, project: String, text: String?) {
        let now = Date().timeIntervalSince1970
        events.append(DeskEvent(kind: kind, project: project, text: text, at: now))
        events = Array(events.filter { now - $0.at < 2 * 86400 }.suffix(300))
        if let data = try? JSONEncoder().encode(events) { d.set(data, forKey: "desk.events") }
    }

    private func saveQueue() {
        if let data = try? JSONEncoder().encode(queue) { d.set(data, forKey: "desk.queue") }
    }

    // MARK: The desk note

    private var dirty = true
    private func changed(quietly: Bool = false) {
        dirty = true
        if !quietly { onChange() }
    }

    func note(now: Double) -> DeskNote {
        var n = DeskNote(at: now)
        n.asks = open.values.filter { $0.answer == nil && !$0.quiet }.map(\.ask).sorted { $0.at < $1.at }
        n.queue = queue
        n.jobs = jobs
        n.overnight = overnight
        n.usage = usage
        var s: [String: String] = [:]
        for (key, project) in liveSessions() { if let id = shortID(key) { s[id] = projectName(project) } }
        n.sessions = s
        n.listening = open.values.filter { $0.event == "Stop" && $0.answer == nil }.map(\.ask.session)
        n.recent = chats.filter { now - $0.at < DeskChat.window }
        n.pins = pins.pins
        n.projects = pins.offers
        n.schedules = schedule.all
        n.brief = assistant.currentBrief(now: now)
        n.nudges = assistant.nudges
        n.machine = "mac"
        n.via = CloudRelay.shared.ready ? "cloud" : "ntfy"
        return n.fitted(compact: !CloudRelay.shared.ready)
    }

    /// Posts the desk when it changed. Questions, answers, queued tasks and finished jobs go out at once; job
    /// progress, usage and the session list at most every 10 minutes. No heartbeat: every post counts against the
    /// relay's daily quota (RelayBudget.swift), and the alerts themselves go through Apple, not the relay.
    private func post(_ now: Double) {
        guard let p = pairing(), dirty else { return }
        let gap = now - lastPostedAt
        guard gap >= 3 else { return }
        var n = note(now: now)
        if let last = lastPosted, n.sameDesk(as: last) { dirty = false; return }
        let urgent = lastPosted.map { n.asks != $0.asks || n.queue != $0.queue || n.listening != $0.listening || n.overnight != $0.overnight
            || n.recent?.first != $0.recent?.first || n.jobs.map(\.state) != $0.jobs.map(\.state) } ?? true
        let asksMoved = lastPosted.map { n.asks.map(\.id) != $0.asks.map(\.id) } ?? !n.asks.isEmpty
        let cloud = CloudRelay.shared.ready
        if !urgent && gap < (cloud ? 60 : 10 * 60) { return }
        if lastPosted == nil && n.asks.isEmpty && n.queue.isEmpty && n.jobs.isEmpty && n.overnight == nil && !cloud {
            dirty = false; return
        }
        if cloud {
            // No 4 KB cap and no quota on CloudKit.
            guard let body = try? p.seal(n) else { return }
            lastPosted = n; lastPostedAt = now; dirty = false
            CloudRelay.shared.save(p.cloudName(.desk), data: Data(body.utf8)) { [weak self] ok in
                if !ok { self?.lastPosted = nil; self?.dirty = true }   // try again on the next tick (after the back-off)
                else if asksMoved { self?.asksPosted() }
            }
            return
        }
        guard var body = try? p.seal(n) else { return }
        // ntfy keeps notes under 4 KB as messages; trim until it fits.
        while body.utf8.count > 3900 {
            if (n.overnight?.lines.count ?? 0) > 0 { n.overnight?.lines.removeLast() }
            else if n.jobs.count > 1 { n.jobs.removeFirst() }
            else if n.queue.count > 1 { n.queue.removeFirst() }
            else if n.asks.count > 1 { n.asks.removeFirst() }
            else { n.asks = n.asks.map { var a = $0; a.detail = a.detail.map { DeskText.clip($0, 80) }; return a }; n.jobs = n.jobs.map { var j = $0; j.tail = nil; return j } }
            guard let b = try? p.seal(n) else { return }
            if b == body { break }
            body = b
        }
        guard let url = URL(string: "\(WidgetPairing.relay)/\(p.topic)"),
              RelayBudget.post(Data(body.utf8), to: url, urgent: urgent) else { return }
        lastPosted = n; lastPostedAt = now; dirty = false
        if asksMoved { asksPosted() }
    }

    private func json(_ o: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
