// Back Office only: left out of public builds (scripts/bundle.sh --public).
#if !PUBLIC_BUILD
import Foundation
import Network

/// The Back Office's door: a tiny HTTP listener on 127.0.0.1:7777 that any script, bot or n8n workflow can report an
/// event to with one request (docs/plans/BACK-OFFICE.md):
///
///   curl -X POST http://127.0.0.1:7777/event -H 'X-Office-Secret: <from Settings>' \
///        -d '{"source":"n8n","kind":"run","title":"Nightly sync finished","severity":"good"}'
///
/// Safety: loopback only (nothing on the network can reach it); the Host must be 127.0.0.1 or localhost (no DNS
/// rebinding); every request needs the local secret (kept in the Keychain), compared in constant time; there is no
/// CORS, so a web page can't send the custom header. It only ever *shows* what it's told.
final class OfficeServer {
    static let defaultPort: UInt16 = 7777
    private var listener: NWListener?
    private(set) var listening = false
    private(set) var failure: String?
    var secret: () -> String?
    var onEvent: (Data) -> (Int, String)
    var onState: () -> Void = {}

    init(secret: @escaping () -> String?, onEvent: @escaping (Data) -> (Int, String)) {
        self.secret = secret; self.onEvent = onEvent
    }

    func start(port: UInt16 = OfficeServer.defaultPort) {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] conn in
                conn.start(queue: .main)
                self?.receive(conn, buffer: Data())
            }
            l.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: self?.listening = true; self?.failure = nil
                case .failed(let err): self?.listening = false; self?.failure = "\(err)"; NSLog("Gremlets Back Office door failed: \(err)")
                case .cancelled: self?.listening = false
                default: break
                }
                self?.onState()
            }
            l.start(queue: .main)
            listener = l
        } catch {
            failure = "\(error)"
            NSLog("Gremlets Back Office door unavailable: \(error)")
        }
    }

    func stop() { listener?.cancel(); listener = nil; listening = false }

    /// Reads until the headers and the whole body (by Content-Length) are in; at most 16 KB.
    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
            guard let self else { conn.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if buf.count > 16_384 { self.reply(conn, 413, #"{"ok":false,"error":"too big"}"#); return }
            if let split = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<split.lowerBound], as: UTF8.self)
                let length = head.split(separator: "\r\n").compactMap { line -> Int? in
                    let p = line.split(separator: ":", maxSplits: 1)
                    return p.count == 2 && p[0].lowercased() == "content-length" ? Int(p[1].trimmingCharacters(in: .whitespaces)) : nil
                }.first ?? 0
                let body = buf[split.upperBound...]
                if body.count >= length || done || error != nil {
                    let (status, text) = self.route(head: head, body: Data(body.prefix(length)))
                    self.reply(conn, status, text)
                    return
                }
            } else if done || error != nil { conn.cancel(); return }
            self.receive(conn, buffer: buf)
        }
    }

    private func reply(_ conn: NWConnection, _ status: Int, _ body: String) {
        let reason = [202: "Accepted", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 413: "Payload Too Large"][status] ?? "OK"
        let resp = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" + body
        conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
    }

    /// Exposed for tests of the request rules.
    func route(head: String, body: Data) -> (Int, String) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { return (400, #"{"ok":false,"error":"bad request"}"#) }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            let p = l.split(separator: ":", maxSplits: 1)
            if p.count == 2 { headers[p[0].lowercased().trimmingCharacters(in: .whitespaces)] = p[1].trimmingCharacters(in: .whitespaces) }
        }
        let host = (headers["host"] ?? "").split(separator: ":").first.map(String.init) ?? ""
        guard host == "127.0.0.1" || host == "localhost" else { return (403, #"{"ok":false,"error":"bad host"}"#) }
        guard parts[0] == "POST" else { return (405, #"{"ok":false,"error":"POST only"}"#) }
        guard parts[1] == "/event" else { return (404, #"{"ok":false,"error":"the door is POST /event"}"#) }
        guard let want = secret(), let got = headers["x-office-secret"], OfficeServer.same(want, got) else {
            return (403, #"{"ok":false,"error":"missing or wrong X-Office-Secret (see Back Office settings)"}"#)
        }
        return onEvent(body)
    }

    /// Constant-time comparison.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
#endif
