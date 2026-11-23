import Foundation
import CryptoKit
import GremletsCore

/// The Mac's side of the CloudKit relay (GremletsCore/CloudBox.swift has the layout), through CloudKit Web Services
/// with a server-to-server key, so it needs no iCloud sign-in on this Mac and no provisioning profile.
///
/// The key lives in ~/Library/Application Support/Gremlets/CloudKit/: `eckey.pem` (the private key, made on this
/// computer) and `keyid.txt` (the key's ID from the CloudKit Console). An optional `env.txt` says "production"
/// (App Store and TestFlight phones) instead of "development" (phones with Xcode builds). Without the key, Gremlets
/// keeps using ntfy.sh as before.
final class CloudRelay {
    static let shared = CloudRelay()
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/CloudKit")
    }

    private struct Key { let key: P256.Signing.PrivateKey; let id: String; let env: String }
    private var cached: (Key?, Double)?
    /// CloudKit asked us to slow down (or a call failed): don't call before this.
    private var holdUntil: Double = 0
    private(set) var lastError: String?
    private(set) var lastOK: Double = 0

    private var key: Key? {
        let now = Date().timeIntervalSince1970
        if let (k, at) = cached, now - at < 60 { return k }
        let dir = Self.folder
        let read = { (f: String) in (try? String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }
        var k: Key?
        if let pem = read("eckey.pem"), let id = read("keyid.txt"), !id.isEmpty,
           let key = (try? P256.Signing.PrivateKey(pemRepresentation: pem)) {
            let env = read("env.txt") == "production" ? "production" : "development"
            k = Key(key: key, id: id, env: env)
        }
        cached = (k, now)
        return k
    }

    /// The key is set up: notes go through CloudKit.
    var ready: Bool { key != nil }
    /// Working right now (the last call went through, or there hasn't been one yet).
    var healthy: Bool { ready && lastError == nil }

    // MARK: Records

    /// Creates or replaces a record's bytes.
    func save(_ name: String, data: Data, done: ((Bool) -> Void)? = nil) {
        let rec: [String: Any] = [
            "recordType": CloudBox.recordType, "recordName": name,
            "fields": ["data": ["value": data.base64EncodedString(), "type": "BYTES"],
                       "at": ["value": Date().timeIntervalSince1970, "type": "DOUBLE"]],
        ]
        request("records/modify", body: ["operations": [["operationType": "forceReplace", "record": rec]]]) { code, j in
            let ok = code == 200 && ((j?["records"] as? [[String: Any]])?.first?["serverErrorCode"] == nil)
            if !ok, let e = (j?["records"] as? [[String: Any]])?.first?["reason"] as? String { self.lastError = e }
            done?(ok)
        }
    }

    /// Fetches records' bytes by name. Nil if the call failed; records that don't exist yet are simply missing.
    func fetch(_ names: [String], done: @escaping ([String: Data]?) -> Void) {
        request("records/lookup", body: ["records": names.map { ["recordName": $0] }]) { code, j in
            guard code == 200, let recs = j?["records"] as? [[String: Any]] else { return done(nil) }
            var out: [String: Data] = [:]
            for r in recs {
                guard let name = r["recordName"] as? String, let f = r["fields"] as? [String: Any],
                      let v = (f["data"] as? [String: Any])?["value"] as? String, let d = Data(base64Encoded: v) else { continue }
                out[name] = d
            }
            done(out)
        }
    }

    // MARK: CloudKit Web Services

    private func request(_ op: String, body: [String: Any], done: @escaping (Int, [String: Any]?) -> Void) {
        let now = Date().timeIntervalSince1970
        guard let k = key, now >= holdUntil, let data = try? JSONSerialization.data(withJSONObject: body) else {
            return DispatchQueue.main.async { done(0, nil) }
        }
        let path = "/database/1/\(CloudBox.container)/\(k.env)/public/\(op)"
        let date = ISO8601DateFormatter().string(from: Date())
        let message = "\(date):\(Data(SHA256.hash(data: data)).base64EncodedString()):\(path)"
        guard let sig = try? k.key.signature(for: Data(message.utf8)), let url = URL(string: "https://api.apple-cloudkit.com" + path) else {
            return DispatchQueue.main.async { done(0, nil) }
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(k.id, forHTTPHeaderField: "X-Apple-CloudKit-Request-KeyID")
        req.setValue(date, forHTTPHeaderField: "X-Apple-CloudKit-Request-ISO8601Date")
        req.setValue(sig.derRepresentation.base64EncodedString(), forHTTPHeaderField: "X-Apple-CloudKit-Request-SignatureV1")
        URLSession.shared.dataTask(with: req) { [weak self] d, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                guard let self else { return }
                if code == 200 {
                    self.lastOK = Date().timeIntervalSince1970; self.lastError = nil
                } else {
                    let reason = j?["reason"] as? String ?? err?.localizedDescription ?? "HTTP \(code)"
                    self.lastError = "\(op): \(reason)"
                    // Throttled or down: back off (CloudKit says how long when it can).
                    let wait = (j?["retryAfter"] as? Double) ?? (code == 429 || code == 503 ? 30 : (code == 401 || code == 403 ? 120 : 5))
                    self.holdUntil = Date().timeIntervalSince1970 + wait
                    NSLog("Gremlets CloudKit %@ failed: %@", op, reason)
                }
                done(code, j)
            }
        }.resume()
    }
}
