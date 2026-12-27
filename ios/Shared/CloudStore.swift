import Foundation
import CloudKit
import GremletsCore

/// The phone's (and the watch's) side of the CloudKit relay (GremletsCore/CloudBox.swift). Reading needs nothing;
/// writing our inbox needs the phone to be signed in to iCloud, and falls back to ntfy.sh when it isn't.
/// True for the first caller only (whichever of an answer and a time limit comes first).
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock(); private var done = false
    func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

enum CloudStore {
    private static var db: CKDatabase { CKContainer(identifier: CloudBox.container).publicCloudDatabase }

    /// Records' bytes by name; names that don't exist yet are missing. Nil if CloudKit couldn't be reached.
    /// Gives up after `timeout` seconds: CloudKit can stall for minutes (no iCloud account, a bad network), and the
    /// ntfy.sh notes fetched alongside shouldn't wait on it.
    static func fetch(_ names: [String], timeout: Double = 10) async -> [String: Data]? {
        await timed(timeout, otherwise: nil) { await fetchNow(names) }
    }

    /// `op`'s answer, or `otherwise` once `seconds` pass (CloudKit calls don't always end when cancelled).
    static func timed<T: Sendable>(_ seconds: Double, otherwise: T, _ op: @escaping @Sendable () async -> T) async -> T {
        let once = OnceFlag()
        return await withCheckedContinuation { (c: CheckedContinuation<T, Never>) in
            Task { let r = await op(); if once.take() { c.resume(returning: r) } }
            Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); if once.take() { c.resume(returning: otherwise) } }
        }
    }

    private static func fetchNow(_ names: [String]) async -> [String: Data]? {
        let ids = names.map { CKRecord.ID(recordName: $0) }
        guard let results = try? await db.records(for: ids, desiredKeys: ["data"]) else { return nil }
        var out: [String: Data] = [:]
        for (id, r) in results {
            if case .success(let rec) = r, let d = rec["data"] as? Data { out[id.recordName] = d }
        }
        return out
    }

    private static var writable = false
    /// The phone is signed in to iCloud (once it is, that's not asked again until the next launch).
    static func canWrite() async -> Bool {
        if writable { return true }
        let ok = await timed(8, otherwise: false) { (try? await CKContainer(identifier: CloudBox.container).accountStatus()) == .available }
        writable = ok
        return ok
    }

    /// Adds a sealed note to one of our inboxes (`p-<room>` for the phone, `pw-<room>` for the watch).
    static func append(_ sealed: String, to name: String) async -> Bool {
        guard await canWrite() else { return false }
        let id = CKRecord.ID(recordName: name)
        for _ in 0..<4 {
            let rec: CKRecord
            do { rec = try await db.record(for: id) } catch let e as CKError where e.code == .unknownItem {
                rec = CKRecord(recordType: CloudBox.recordType, recordID: id)
            } catch { return false }
            var box = CloudBox.Inbox.decode(rec["data"] as? Data)
            box.append(sealed)
            rec["data"] = box.encoded() as NSData
            rec["at"] = Date().timeIntervalSince1970 as NSNumber
            do {
                // .ifServerRecordUnchanged: if another note landed in between, read again and add to that.
                let (saved, _) = try await db.modifyRecords(saving: [rec], deleting: [], savePolicy: .ifServerRecordUnchanged)
                switch saved[id] {
                case .success: return true
                case .failure(let e as CKError) where e.code == .serverRecordChanged: continue
                default: return false
                }
            } catch let e as CKError where e.code == .serverRecordChanged || e.code == .partialFailure {
                continue
            } catch {
                return false
            }
        }
        return false
    }

    /// Replaces one of our own records' bytes (a shared picture). Needs iCloud.
    static func put(_ sealed: String, to name: String) async -> Bool {
        guard await canWrite() else { return false }
        let id = CKRecord.ID(recordName: name)
        let rec: CKRecord
        do { rec = try await db.record(for: id) } catch let e as CKError where e.code == .unknownItem {
            rec = CKRecord(recordType: CloudBox.recordType, recordID: id)
        } catch { return false }
        rec["data"] = Data(sealed.utf8) as NSData
        rec["at"] = Date().timeIntervalSince1970 as NSNumber
        guard let (saved, _) = try? await db.modifyRecords(saving: [rec], deleting: [], savePolicy: .allKeys),
              case .success = saved[id] else { return false }
        return true
    }
}
