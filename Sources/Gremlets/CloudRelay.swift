import Foundation
import CryptoKit
import GremletsCore

/// The Mac's side of the CloudKit relay (GremletsCore/CloudBox.swift has the layout), through CloudKit Web Services
/// with a server-to-server key, so it needs no iCloud sign-in on this Mac and no provisioning profile.
///
/// The key lives in ~/Library/Application Support/Gremlets/CloudKit/: `eckey.pem` (the private key, made on this
/// computer), and one ID per CloudKit environment from the CloudKit Console: `keyid.txt` for Development (phones with
/// Xcode builds) and `keyid-production.txt` for Production (App Store and TestFlight phones). With both, every note goes
/// to both and both phones' inboxes are read, so either kind of build works. Without any, Gremlets uses ntfy.sh.
final class CloudRelay {
    static let shared = CloudRelay()
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Gremlets/CloudKit")
    }

    struct Env { let key: P256.Signing.PrivateKey; let id: String; let name: String }
    private var cached: ([Env], Double)?
    /// CloudKit asked us to slow down (or a call failed): don't call that environment before this.
    private var holdUntil: [String: Double] = [:]
    private(set) var lastError: String?
    private(set) var lastOK: Double = 0

    /// The environments we have a key for.
    var envs: [Env] {
        let now = Date().timeIntervalSince1970
        if let (e, at) = cached, now - at < 60 { return e }
        let dir = Self.folder
        let read = { (f: String) in (try? String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }
        var out: [Env] = []
        if let pem = read("eckey.pem"), let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) {
            // (An older setup put "production" in env.txt to send keyid.txt's key to Production.)
            let legacyProd = read("env.txt") == "production"
            if let id = read("keyid.txt"), !id.isEmpty { out.append(Env(key: key, id: id, name: legacyProd ? "production" : "development")) }
            if let id = read("keyid-production.txt"), !id.isEmpty, !legacyProd { out.append(Env(key: key, id: id, name: "production")) }
        }
        cached = (out, now)
        return out
    }

    /// A key is set up: notes go through CloudKit.
    var ready: Bool { !envs.isEmpty }

    // MARK: Records

    /// Creates or replaces a record's bytes, in every environment. `done` says whether any of them took it.
    func save(_ name: String, data: Data, done: ((Bool) -> Void)? = nil) {
        let rec: [String: Any] = [
            "recordType": CloudBox.recordType, "recordName": name,
            "fields": ["data": ["value": data.base64EncodedString(), "type": "BYTES"],
                       "at": ["value": Date().timeIntervalSince1970, "type": "DOUBLE"]],
        ]
        let all = envs
        guard !all.isEmpty else { return DispatchQueue.main.async { done?(false) } }
        var left = all.count, any = false
        for env in all {
            request(env, "records/modify", body: ["operations": [["operationType": "forceReplace", "record": rec]]]) { code, j in
                let ok = code == 200 && ((j?["records"] as? [[String: Any]])?.first?["serverErrorCode"] == nil)
                if !ok, let e = (j?["records"] as? [[String: Any]])?.first?["reason"] as? String { self.lastError = "\(env.name): \(e)" }
                any = any || ok; left -= 1
                if left == 0 { done?(any) }
            }
        }
    }

    /// Fetches records' bytes by name from one environment. Nil if the call failed; missing records are left out.
    func fetch(_ names: [String], in env: Env, done: @escaping ([String: Data]?) -> Void) {
        request(env, "records/lookup", body: ["records": names.map { ["recordName": $0] }]) { code, j in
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

    private func request(_ env: Env, _ op: String, body: [String: Any], done: @escaping (Int, [String: Any]?) -> Void) {
        let now = Date().timeIntervalSince1970
        guard now >= holdUntil[env.name] ?? 0, let data = try? JSONSerialization.data(withJSONObject: body) else {
            return DispatchQueue.main.async { done(0, nil) }
        }
        let path = "/database/1/\(CloudBox.container)/\(env.name)/public/\(op)"
        let date = ISO8601DateFormatter().string(from: Date())
        let message = "\(date):\(Data(SHA256.hash(data: data)).base64EncodedString()):\(path)"
        guard let sig = try? env.key.signature(for: Data(message.utf8)), let url = URL(string: "https://api.apple-cloudkit.com" + path) else {
            return DispatchQueue.main.async { done(0, nil) }
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(env.id, forHTTPHeaderField: "X-Apple-CloudKit-Request-KeyID")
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
                    self.lastError = "\(env.name) \(op): \(reason)"
                    // Throttled or down: back off (CloudKit says how long when it can).
                    let wait = (j?["retryAfter"] as? Double) ?? (code == 429 || code == 503 ? 30 : (code == 401 || code == 403 ? 120 : 5))
                    self.holdUntil[env.name] = Date().timeIntervalSince1970 + wait
                    NSLog("Gremlets CloudKit %@ %@ failed: %@", env.name, op, reason)
                }
                done(code, j)
            }
        }.resume()
    }
}
