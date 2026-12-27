import Foundation

/// The CloudKit relay (replacing ntfy.sh for the phone, the watch and the PC).
///
/// Everything lives in the public database of the `iCloud.com.braydonhart.gremlets` container as records of one type,
/// `Box`, with two fields: `data` (bytes) and `at` (seconds). Record names come from the pairing's room, and every note
/// inside is sealed with the pairing key exactly as on ntfy (`NoteSeal`), so CloudKit only ever holds ciphertext.
///
/// Each record has one writer (CloudKit's public database only lets a record's creator change it):
///
/// | record          | written by | holds                                                    |
/// |-----------------|------------|----------------------------------------------------------|
/// | `w-<room>`      | Mac        | the widget's latest `WidgetSnapshot`                     |
/// | `d-<room>`      | Mac        | the remote desk (`DeskNote`)                             |
/// | `v-<room>`      | Mac        | the latest change reviews (`DeskReviews`), diffs included |
/// | `dp-<room>`     | PC         | the PC's desk                                            |
/// | `vp-<room>`     | PC         | the PC's change reviews                                  |
/// | `p-<room>`      | iPhone     | an inbox: the phone's last notes (`PhoneNote`), numbered |
/// | `pw-<room>`     | Watch      | the same, from the watch                                 |
/// | `a-<room>`      | Mac        | AI usage stats (`AIStatsNote`)                           |
/// | `b-<room>`      | Mac        | the main chat and the board (`BoardNote`)                |
/// | `ap-<room>`     | PC         | the PC's AI usage stats                                  |
///
/// There's no daily quota like ntfy's, and no 4 KB cap, so desk notes can carry whole diffs.
public enum CloudBox {
    public static let container = "iCloud.com.braydonhart.gremlets"
    public static let recordType = "Box"
    /// Inbox notes kept (older ones roll off).
    public static let keep = 30

    public enum Slot: String, CaseIterable, Sendable {
        case widget = "w", desk = "d", reviews = "v", pcDesk = "dp", pcReviews = "vp", phone = "p", watch = "pw"
        /// A whole conversation the phone asked to read (DeskTranscript), written by the Mac.
        case transcript = "t"
        /// The main chat and the board (BoardNote), written by the Mac while the phone is looking.
        case board = "b"
        /// A picture shared from the phone (SharedImage), written by the phone for the Mac to save and hand to Claude.
        case image = "i"
        /// A computer's AI usage stats (`AIStatsNote`, AIStatsRelay.swift): the Mac's, and a PC's.
        case aiStats = "a", pcAIStats = "ap"
    }

    public static func name(_ slot: Slot, room: String) -> String { "\(slot.rawValue)-\(room)" }

    // MARK: Inboxes

    public struct Inbox: Codable, Equatable, Sendable {
        public struct Item: Codable, Equatable, Sendable {
            /// Counts up forever, so a reader keeps its place with one number.
            public var s: Int
            /// The sealed note.
            public var n: String
        }
        public var seq: Int = 0
        public var notes: [Item] = []
        public init() {}

        public static func decode(_ data: Data?) -> Inbox {
            data.flatMap { try? JSONDecoder().decode(Inbox.self, from: $0) } ?? Inbox()
        }

        public mutating func append(_ sealed: String) {
            seq += 1
            notes.append(Item(s: seq, n: sealed))
            if notes.count > CloudBox.keep { notes.removeFirst(notes.count - CloudBox.keep) }
        }

        /// Notes after `seq` (all of them if the box started over, say after a reinstall).
        public func after(_ seen: Int) -> [Item] {
            seen > seq ? notes : notes.filter { $0.s > seen }
        }

        public func encoded() -> Data {
            let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
            return (try? e.encode(self)) ?? Data()
        }
    }
}

extension WidgetPairing {
    public func cloudName(_ slot: CloudBox.Slot) -> String { CloudBox.name(slot, room: room) }

    /// Opens a sealed single-note record's bytes as a widget snapshot.
    public func openSnapshot(_ data: Data?) -> WidgetSnapshot? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return WidgetSnapshot.decode(plain)
    }

    public func openDesk(_ data: Data?) -> DeskNote? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return DeskNote.decode(plain)
    }

    public func openReviews(_ data: Data?) -> DeskReviews? {
        guard let data, let env = String(data: data, encoding: .utf8), let plain = NoteSeal.open(env, key: key, room: room) else { return nil }
        return DeskReviews.decode(plain)
    }

    /// The phone notes in an inbox after `seen`, oldest first, and the inbox's newest number.
    public func phoneNotes(inbox data: Data?, after seen: Int) -> (notes: [PhoneNote], seq: Int) {
        let box = CloudBox.Inbox.decode(data)
        let notes = box.after(seen).compactMap { NoteSeal.open($0.n, key: key, room: room).flatMap(PhoneNote.decode) }
        return (notes.sorted { $0.at < $1.at }, box.seq)
    }
}
