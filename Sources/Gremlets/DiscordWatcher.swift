// Back Office only: left out of public builds (scripts/bundle.sh --public).
#if !PUBLIC_BUILD
import Foundation
import GremletsCore

/// The Post Office's feed (BACK-OFFICE.md): a Discord bot that Braydon created and added to his own servers. It
/// connects to Discord's gateway and only LISTENS: mentions of him (by his user id), @everyone/@here, replies to him,
/// and direct messages to the bot become letters (sender and the first line only; the text is kept 24 hours). It never
/// posts, replies, reacts or changes anything, and it never uses a personal user token (only a bot token).
///
/// The bot token lives in the Keychain ("discord.token"), typed by Braydon in Back Office Settings; his user id in
/// UserDefaults ("discord.user"). The bot needs the Message Content intent switched on for the first line to show.
final class DiscordWatcher: NSObject, URLSessionWebSocketDelegate {
    enum State: Equatable { case off, connecting, connected(String), failed(String) }
    private(set) var state: State = .off { didSet { onState() } }
    var onState: () -> Void = {}
    var onLetter: (OfficeEvent) -> Void = { _ in }
    /// Every message in his servers, not just mentions (for quiet servers).
    var everything: Bool { UserDefaults.standard.bool(forKey: "discord.everything") }

    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var beat: Timer?
    private var seq: Int?
    private var me: String?            // the bot's own id
    private var channels: [String: String] = [:]
    private var backoff = 2.0
    private var stopped = true

    var token: String? { Secrets.get("discord.token") }
    var userID: String? { UserDefaults.standard.string(forKey: "discord.user").flatMap { $0.isEmpty ? nil : $0 } }

    func start() {
        stopped = false
        guard let token, !token.isEmpty else { state = .off; return }
        _ = token
        connect()
    }

    func stop() {
        stopped = true
        beat?.invalidate(); beat = nil
        socket?.cancel(with: .normalClosure, reason: nil); socket = nil
        state = .off
    }

    private func connect() {
        guard !stopped, let url = URL(string: "wss://gateway.discord.gg/?v=10&encoding=json") else { return }
        state = .connecting
        session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        socket = session?.webSocketTask(with: url)
        socket?.maximumMessageSize = 8 * 1024 * 1024
        socket?.resume()
        receive()
    }

    private func retry(_ why: String) {
        beat?.invalidate(); beat = nil
        socket?.cancel(); socket = nil
        guard !stopped else { return }
        state = .failed(why)
        DispatchQueue.main.asyncAfter(deadline: .now() + backoff) { [weak self] in self?.connect() }
        backoff = min(300, backoff * 2)
    }

    private func receive() {
        socket?.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure(let e): self.retry(e.localizedDescription)
                case .success(let m):
                    if case .string(let s) = m { self.handle(s) }
                    else if case .data(let d) = m, let s = String(data: d, encoding: .utf8) { self.handle(s) }
                    self.receive()
                }
            }
        }
    }

    private func send(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
        socket?.send(.string(s)) { _ in }
    }

    private func handle(_ text: String) {
        guard let d = text.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        if let s = o["s"] as? Int { seq = s }
        switch o["op"] as? Int {
        case 10:   // hello: start the heartbeat and identify
            let interval = ((o["d"] as? [String: Any])?["heartbeat_interval"] as? Double ?? 41_250) / 1000
            beat?.invalidate()
            beat = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.send(["op": 1, "d": self?.seq as Any]) }
            // GUILDS (1) | GUILD_MESSAGES (512) | DIRECT_MESSAGES (4096) | MESSAGE_CONTENT (32768)
            send(["op": 2, "d": ["token": token ?? "", "intents": 1 | 512 | 4096 | 32768,
                                 "properties": ["os": "macos", "browser": "gremlets", "device": "gremlets"]]])
        case 11: break   // heartbeat ack
        case 7, 9: retry(o["op"] as? Int == 9 ? "session ended" : "reconnect asked")
        case 0: dispatch(o["t"] as? String, o["d"] as? [String: Any] ?? [:])
        default: break
        }
    }

    private func dispatch(_ t: String?, _ d: [String: Any]) {
        switch t {
        case "READY":
            backoff = 2
            let user = d["user"] as? [String: Any]
            me = user?["id"] as? String
            state = .connected((user?["username"] as? String) ?? "bot")
        case "GUILD_CREATE":
            // No user id typed yet: the owner of the server he added the bot to is him (the bot is private).
            if userID == nil, let owner = d["owner_id"] as? String, !owner.isEmpty {
                UserDefaults.standard.set(owner, forKey: "discord.user")
            }
            for c in (d["channels"] as? [[String: Any]]) ?? [] { if let id = c["id"] as? String, let n = c["name"] as? String { channels[id] = n } }
        case "MESSAGE_CREATE":
            guard let author = d["author"] as? [String: Any], (author["id"] as? String) != me, author["bot"] as? Bool != true else { return }
            let mentions = ((d["mentions"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
            let dm = d["guild_id"] == nil
            let replyTo = ((d["referenced_message"] as? [String: Any])?["author"] as? [String: Any])?["id"] as? String
            let forHim = userID.map { mentions.contains($0) || replyTo == $0 } ?? false
            let everyone = d["mention_everyone"] as? Bool == true
            guard dm || forHim || everyone || everything else { return }
            let who = (author["global_name"] as? String) ?? (author["username"] as? String) ?? "Someone"
            let place = dm ? "a direct message" : channels[(d["channel_id"] as? String) ?? ""].map { "#\($0)" } ?? "a channel"
            let content = (d["content"] as? String) ?? ""
            let line = content.split(separator: "\n").first.map { String($0.prefix(120)) }
            // Where it is, so clicking the letter opens that message in Discord.
            let link = (d["channel_id"] as? String).map { ch in "https://discord.com/channels/\((d["guild_id"] as? String) ?? "@me")/\(ch)" + ((d["id"] as? String).map { "/\($0)" } ?? "") }
            onLetter(OfficeEvent(source: "discord", kind: forHim || dm ? "mention" : "message", title: "\(who) in \(place)",
                                 detail: line?.isEmpty == false ? line : nil, severity: forHim || dm ? .good : .info, link: link, at: Date().timeIntervalSince1970))
        default: break
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let why = reason.flatMap { String(data: $0, encoding: .utf8) } ?? "closed"
        // 4004 = bad token, 4014 = intents not enabled: no point retrying fast.
        if closeCode.rawValue == 4004 { stopped = true; state = .failed("Discord says the token is wrong"); return }
        if closeCode.rawValue == 4014 { stopped = true; state = .failed("Turn on Message Content Intent for the bot (Developer Portal → Bot)"); return }
        retry(why)
    }
}
#endif
