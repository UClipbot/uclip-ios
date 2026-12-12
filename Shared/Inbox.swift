import Foundation
import CryptoKit

enum InboxError: Error, LocalizedError {
    case corrupt, unavailable, oversize
    var errorDescription: String? {
        switch self {
        case .corrupt: return "分享内容损坏，请重新分享。"
        case .unavailable: return "共享容器不可用，请检查 App Group 配置。"
        case .oversize: return "内容过大，请先缩小图片或缩短文字。"
        }
    }
}
struct Inbox {
    struct Manifest: Codable {
        let format: Int
        let eventID, kind, digest: String
        let byteCount: Int
        let createdAt: Date
    }
    let root: URL
    private let fm = FileManager.default
    #if os(iOS)
    static func shared() throws -> Inbox {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
              let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
        else { throw InboxError.unavailable }
        return Inbox(root: url.appendingPathComponent("Inbox"))
    }
    #endif
    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw InboxError.corrupt }
        return url
    }
    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private func check(_ bytes: Int, _ kind: String) throws {
        guard ["text","image"].contains(kind), bytes > 0 else { throw InboxError.corrupt }
        guard bytes <= (kind == "text" ? 4 : 40) * 1024 * 1024 else { throw InboxError.oversize }
    }
    func publish(_ data: Data, kind: String) throws {
        try check(data.count, kind)
        let id = UUID().uuidString
        let dir = try folder("staging").appendingPathComponent(id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let info = Manifest(format: 1, eventID: id, kind: kind, digest: digest(data),
                            byteCount: data.count, createdAt: Date())
        #if os(iOS)
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dir.path)
        #endif
        try data.write(to: dir.appendingPathComponent("payload"))
        try JSONEncoder().encode(info).write(to: dir.appendingPathComponent("manifest.json"))
        try fm.moveItem(at: dir, to: folder("ready").appendingPathComponent(id))
    }
    func pending() throws -> [URL] {
        try fm.contentsOfDirectory(at: folder("ready"), includingPropertiesForKeys: [.creationDateKey])
            .sorted { a,b in
                let date: (URL) -> Date = { (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
                return (date(a),a.lastPathComponent) < (date(b),b.lastPathComponent)
            }
    }
    func read(_ url: URL) throws -> (Manifest, Data) {
        guard url.deletingLastPathComponent().standardizedFileURL.path == (try folder("ready")).path,
              UUID(uuidString: url.lastPathComponent) != nil,
              try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw InboxError.corrupt }
        func load(_ name: String, limit: Int) throws -> Data {
            let file = url.appendingPathComponent(name)
            let attr = try fm.attributesOfItem(atPath: file.path)
            guard attr[.type] as? FileAttributeType == .typeRegular, let size = attr[.size] as? Int,
                  size <= limit else { throw InboxError.corrupt }
            return try Data(contentsOf: file)
        }
        let info = try JSONDecoder().decode(Manifest.self, from: load("manifest.json", limit: 4096))
        try check(info.byteCount, info.kind)
        let data = try load("payload", limit: info.byteCount)
        guard info.format == 1, info.eventID == url.lastPathComponent, info.byteCount == data.count,
              digest(data) == info.digest else { throw InboxError.corrupt }
        return (info, data)
    }
    func quarantine(_ url: URL) throws {
        try fm.moveItem(at: url, to: folder("quarantine").appendingPathComponent(UUID().uuidString))
    }
}
