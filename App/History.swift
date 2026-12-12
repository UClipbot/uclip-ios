import Foundation

struct Clip: Decodable, Identifiable {
    let id, kind, preview, revision, capturedAt: String
    let collectionId, sourceApp: String?
    let pinned: Bool
    var version: [String: String] { ["id": id, "expectedRevision": revision] }
}
struct Page: Decodable {
    var items: [Clip]
    let total: Int
    let revision: String
}
struct Folder: Decodable, Identifiable {
    let id, name, revision: String
    let itemCount: Int
}
struct Folders: Decodable { let items: [Folder] }
struct BodyData: Codable {
    var text: String?
    var width, height: Int?
    var rgba: Data?
}
struct Change: Decodable {
    let id, revision: String
}
struct Empty: Decodable {}
struct Failure: Decodable, LocalizedError {
    let code, message: String
    var errorDescription: String? { message }
}
private struct Reply<T: Decodable>: Decodable {
    let data: T?
    let error: Failure?
}
struct Filter: Equatable {
    var query = ""
    var pinned = false
    var kind: String?
    var folder: String?
    var trash = false
}

actor History {
    static let shared = History()
    private init() {}

    private nonisolated func call<T: Decodable>(_ op: String, _ values: [String: Any], _: T.Type) throws -> T {
        var request = values
        request["op"] = op
        let bytes = try JSONSerialization.data(withJSONObject: request)
        let result = String(decoding: bytes, as: UTF8.self).withCString { uclip_call($0) }
        defer { uclip_free(result) }
        let reply = try JSONDecoder().decode(Reply<T>.self, from: Data(bytes: result, count: strlen(result)))
        if let error = reply.error { throw error }
        guard let data = reply.data else { throw CocoaError(.coderReadCorrupt) }
        return data
    }

    func open(_ url: URL) throws {
        _ = try call("open", ["path": url.path], Empty.self)
    }
    func close() throws { _ = try call("close", [:], Empty.self) }

    func page(_ filter: Filter, after page: Page? = nil) throws -> Page {
        try Task.checkCancellation()
        var args: [String: Any] = ["query": filter.query, "regex": false,
            "pinnedOnly": !filter.trash && filter.pinned, "offset": page?.items.count ?? 0]
        args["kind"] = filter.kind
        if !filter.trash { args["collectionId"] = filter.folder }
        args["expectedRevision"] = page?.revision
        return try call("page", ["args": args, "trash": filter.trash], Page.self)
    }

    func window(_ filter: Filter) throws -> Page {
        for attempt in 0...1 {
            do {
                var result = try page(filter)
                while result.items.count < min(100, result.total) {
                    let next = try page(filter, after: result)
                    guard !next.items.isEmpty else { break }
                    result.items += next.items
                }
                return result
            } catch let failure as Failure where failure.code == "conflict" && attempt == 0 {
                continue
            }
        }
        throw Failure(code: "conflict", message: "历史有更新，请刷新。")
    }

    func create(_ body: BodyData, folder: String? = nil) throws {
        var request: [String: Any] = [:]
        request["text"] = body.text
        request["collectionId"] = folder
        request["width"] = body.width
        request["height"] = body.height
        request["rgba"] = body.rgba?.base64EncodedString()
        _ = try call("create", request, Empty.self)
    }

    func read(_ clip: Clip, on page: Page) throws -> BodyData {
        try call("read", ["id": clip.id, "revision": page.revision], BodyData.self)
    }
    func used(_ clip: Clip) throws {
        _ = try call("used", ["id": clip.id], Empty.self)
    }
    func edit(_ clip: Clip, text: String) throws {
        _ = try call("edit", ["args": ["clip": clip.version, "content": ["kind": "text", "value": text]]], Empty.self)
    }
    func pin(_ clip: Clip) throws {
        var args: [String: Any] = clip.version
        args["pinned"] = !clip.pinned
        _ = try call("pin", ["args": args], Empty.self)
    }
    func trash(_ clip: Clip, deleted: Bool) throws -> Change {
        try setDeleted(Change(id: clip.id, revision: clip.revision), deleted)
    }
    func setDeleted(_ change: Change, _ deleted: Bool) throws -> Change {
        let args: [String: Any] = ["id": change.id, "expectedRevision": change.revision, "deleted": deleted]
        return try call("trash", ["args": args], Change.self)
    }
    func purge(_ clip: Clip, on page: Page) throws {
        let args: [String: Any] = ["expectedRevision": page.revision, "ids": [clip.id]]
        _ = try call("purge", ["args": args], Empty.self)
    }
    func folders() throws -> [Folder] { try call("collections", [:], Folders.self).items }
    func saveFolder(_ name: String, existing: Folder? = nil) throws {
        var args = ["name": name]
        args["id"] = existing?.id
        args["expectedRevision"] = existing?.revision
        _ = try call(existing == nil ? "addCollection" : "rename", ["args": args], Empty.self)
    }
    func move(_ clip: Clip, to folder: String?) throws {
        var args = clip.version
        args["mode"] = "move"
        args["collectionId"] = folder
        _ = try call("move", ["args": args], Empty.self)
    }
}

struct DesktopStatus: Decodable {
    let paired, remote: Bool
    let peers: Int
    let lan, dav: String?
    let lanError, davError: Failure?
}
struct Preview: Decodable, Identifiable {
    let id: String
    let verified, remote: Bool
}
struct Stamp: Decodable { let id, stamp: String }
private struct Inventory: Decodable { let items: [Stamp] }
private struct Packet: Decodable { let data: Data }

extension History {
    func desktop(_ op: String = "desktopStatus", id: String = "") throws -> DesktopStatus {
        try call(op, ["id": id], DesktopStatus.self)
    }
    nonisolated func prepare(_ code: String) throws -> Preview {
        try call("desktopPrepare", ["code": code], Preview.self)
    }
    func stop() throws { _ = try call("desktopStop", [:], Empty.self) }
    func inventory() throws -> [Stamp] { try call("inventory", [:], Inventory.self).items }
    func export(_ stamp: String) throws -> Data { try call("export", ["stamp": stamp], Packet.self).data }
    func apply(_ data: Data, stamp: String) throws {
        _ = try call("apply", ["stamp": stamp, "data": data.base64EncodedString()], Empty.self)
    }
    func importOnce(_ item: Inbox.Manifest, body: BodyData) throws {
        var args: [String: Any] = ["event": item.eventID, "digest": item.digest]
        args["text"] = body.text
        args["width"] = body.width
        args["height"] = body.height
        args["rgba"] = body.rgba?.base64EncodedString()
        _ = try call("create", args, Empty.self)
    }
}
