import Foundation

/// Reading saved things without ever throwing the rest away: a list or a book loses only the entries that can't be
/// read (a plant kind from a newer version, a damaged value), and whenever anything was left out, the untouched
/// original is kept beside it before the next save writes over it.
public enum Salvage {
    /// Counts what had to be left out while decoding (passed along in the decoder's userInfo).
    final class Lost { var count = 0 }
    static let lostKey = CodingUserInfoKey(rawValue: "gremlets.lost")!

    /// One value, and whether everything in it could be read.
    public static func read<T: Decodable>(_ type: T.Type, _ data: Data) -> (value: T?, whole: Bool) {
        let lost = Lost(), d = JSONDecoder()
        d.userInfo[lostKey] = lost
        let v = try? d.decode(type, from: data)
        return (v, v != nil && lost.count == 0)
    }

    /// Where an untouched copy goes. Three are kept; a copy that's already there isn't made twice.
    static func spare(for data: Data, key: String, existing: (String) -> Data?) -> String? {
        let names = ["", ".2", ".3"].map { key + ".unreadable" + $0 }
        if names.contains(where: { existing($0) == data }) { return nil }
        return names.first { existing($0) == nil } ?? names[2]
    }

    /// The same for a file: nil when it's missing or beyond reading (then, too, the original is kept beside it).
    public static func file<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let r = read(type, data)
        if !r.whole, let name = spare(for: data, key: url.lastPathComponent, existing: { try? Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent($0)) }) {
            let copy = url.deletingLastPathComponent().appendingPathComponent(name)
            try? data.write(to: copy, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        }
        return r.value
    }
}

/// An entry that may turn out to be unreadable: nil then, and counted.
struct Survivor<T: Decodable>: Decodable {
    let value: T?
    init(from d: Decoder) throws {
        value = try? T(from: d)
        if value == nil { (d.userInfo[Salvage.lostKey] as? Salvage.Lost)?.count += 1 }
    }
}

/// A list that leaves out the entries it can't read.
public struct SavedList<T: Decodable>: Decodable {
    public let items: [T]
    public init(from d: Decoder) throws { items = try [Survivor<T>](from: d).compactMap(\.value) }
}

/// A book by name that leaves out the entries it can't read.
public struct SavedMap<T: Decodable>: Decodable {
    public let items: [String: T]
    public init(from d: Decoder) throws { items = try [String: Survivor<T>](from: d).compactMapValues(\.value) }
}

extension KeyedDecodingContainer {
    /// A value that falls back (and is counted) instead of taking everything else down with it.
    func salvage<T: Decodable>(_ type: T.Type, _ key: Key, or fallback: T) throws -> T {
        try decodeIfPresent(Survivor<T>.self, forKey: key).map { $0.value ?? fallback } ?? fallback
    }
}

/// Where the app's saved values live (UserDefaults; a dictionary in the tests).
public protocol SaveStore {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}
extension UserDefaults: SaveStore {}

extension SaveStore {
    /// A saved value, or nil when there's none. What can't be read is copied to "<key>.unreadable" first.
    public func saved<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = data(forKey: key) else { return nil }
        let r = Salvage.read(type, data)
        if !r.whole, let name = Salvage.spare(for: data, key: key, existing: { self.data(forKey: $0) }) { set(data, forKey: name) }
        return r.value
    }
    public func savedList<T: Decodable>(_ type: T.Type, _ key: String) -> [T]? { saved(SavedList<T>.self, key)?.items }
    public func savedMap<T: Decodable>(_ type: T.Type, _ key: String) -> [String: T]? { saved(SavedMap<T>.self, key)?.items }
}
