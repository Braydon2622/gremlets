import Foundation
import CryptoKit

/// Seals small notes sent through a relay (the Back Office's feeds use it).
public enum NoteSeal {
    static let salt = Data("gremlets-terrarium-v1".utf8)

    /// The note key for a room, from the pairing secret.
    public static func key(secret: String, room: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(secret.utf8)), salt: salt, info: Data(room.utf8), outputByteCount: 32)
    }

    /// A random pairing secret (base32-ish, 26 characters, about 130 bits).
    public static func newSecret() -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<26).map { _ in alphabet[Int(rng.next() % UInt64(alphabet.count))] })
    }

    /// Seals a note: `{"v":2,"n":<nonce, base64>,"c":<ciphertext + tag, base64>}`. The room is bound in as
    /// additional data, so a note can't be replayed into another room.
    public static func seal(_ plaintext: Data, key: SymmetricKey, room: String, nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> String {
        let box = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: Data(room.utf8))
        let env: [String: Any] = ["v": 2, "n": Data(box.nonce).base64EncodedString(), "c": (box.ciphertext + box.tag).base64EncodedString()]
        return String(data: try JSONSerialization.data(withJSONObject: env, options: [.sortedKeys]), encoding: .utf8)!
    }

    /// Opens a sealed note (nil if it isn't one, or it doesn't open with this key and room).
    public static func open(_ envelope: String, key: SymmetricKey, room: String) -> Data? {
        guard let d = envelope.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              o["v"] as? Int == 2, let n = (o["n"] as? String).flatMap({ Data(base64Encoded: $0) }), n.count == 12,
              let c = (o["c"] as? String).flatMap({ Data(base64Encoded: $0) }), c.count >= 16,
              let nonce = try? AES.GCM.Nonce(data: n),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: c.prefix(c.count - 16), tag: c.suffix(16)) else { return nil }
        return try? AES.GCM.open(box, using: key, authenticating: Data(room.utf8))
    }
}
