import Foundation
import CloudKit
import Security

private func lookup(_ key: UnsafePointer<UInt8>, _ size: Int) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "UClip.DesktopProfile",
     kSecAttrAccount as String: String(decoding: UnsafeBufferPointer(start: key, count: size), as: UTF8.self)]
}

@_cdecl("mobile_save")
func mobileSave(_ key: UnsafePointer<UInt8>, _ size: Int, _ data: UnsafePointer<UInt8>, _ count: Int) -> Bool {
    var request = lookup(key, size)
    request[kSecValueData as String] = Data(bytes: data, count: count)
    request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
}

@_cdecl("mobile_load")
func mobileLoad(_ key: UnsafePointer<UInt8>, _ size: Int, _ buffer: UnsafeMutablePointer<UInt8>) -> Int {
    var request = lookup(key, size)
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
          let data = result as? Data, data.count <= 16384 else { return 0 }
    data.copyBytes(to: buffer, count: data.count)
    return data.count
}

actor CloudMirror {
    static let shared = CloudMirror()
    private let history = History.shared
    private var busy = false
    private let type = "UClipReplica"
    func run() async throws {
        guard !busy else { throw Failure(code: "busy", message: "iCloud 正在同步。") }
        busy = true
        defer { busy = false }
        let container = CKContainer.default()
        let user = try await container.userRecordID().recordName
        let defaults = UserDefaults.standard
        if let previous = defaults.string(forKey: "cloudIdentity"), previous != user {
            throw Failure(code: "account", message: "iCloud 账号已改变，已暂停同步。")
        }
        defaults.set(user, forKey: "cloudIdentity")
        let db = container.privateCloudDatabase
        let keys = ["stamp"]
        var records: [String: CKRecord] = [:]
        let query = CKQuery(recordType: type, predicate: NSPredicate(value: true))
        do {
            var batch = try await db.records(matching: query, desiredKeys: keys)
            while true {
                for (id, result) in batch.matchResults { records[id.recordName] = try result.get() }
                guard let cursor = batch.queryCursor else { break }
                batch = try await db.records(continuingMatchFrom: cursor, desiredKeys: keys)
            }
        } catch let error as CKError where error.code == .unknownItem && records.isEmpty {
            // The development database may not have a record type before the first save.
        }
        let local = try await history.inventory()
        let versions = Dictionary(local.map { ($0.id, $0.stamp) }, uniquingKeysWith: { first, _ in first })
        // Apply collections before clips. Core validates and resolves competing versions.
        for key in records.keys.sorted(by: >) {
            try Task.checkCancellation()
            guard let record = records[key], let stamp = record["stamp"] as? String else { throw InboxError.corrupt }
            if versions[key] == stamp { continue }
            let full = try await db.record(for: record.recordID)
            guard let asset = full["payload"] as? CKAsset, let url = asset.fileURL,
                  let current = full["stamp"] as? String,
                  let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= 48 * 1024 * 1024 else { throw InboxError.corrupt }
            try await history.apply(Data(contentsOf: url), stamp: current)
            records[key] = full
        }
        for item in try await history.inventory() {
            try Task.checkCancellation()
            if records[item.id]?["stamp"] as? String == item.stamp { continue }
            let record = records[item.id] ?? CKRecord(recordType: type, recordID: .init(recordName: item.id))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            let packet = try await history.export(item.stamp)
            try packet.write(to: file, options: [.atomic, .completeFileProtection])
            record["stamp"] = item.stamp as CKRecordValue
            record["payload"] = CKAsset(fileURL: file)
            // A stale change tag must abort this pass and trigger a fresh download.
            let result = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            _ = try result.saveResults[record.recordID]?.get()
        }
    }
}
