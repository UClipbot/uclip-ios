import Foundation

func rejected(_ action: () async throws -> Void) async throws {
    do { try await action(); fatalError("Unexpected success") }
    catch is Failure {}
}

@main struct Contract {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("test.sqlite")
        let h = History.shared
        try await h.open(path)
        let sample = "  中文👩🏽‍💻e\u{301}\r\n\0 "
        try await h.create(BodyData(text: sample))
        try await h.close()
        try await h.open(path)
        var page = try await h.page(Filter())
        let initial = page.items[0]
        let saved = try await h.read(initial, on: page)
        precondition(saved.text!.utf8.elementsEqual(sample.utf8))
        try await h.edit(initial, text: "edited")
        try await rejected { try await h.edit(initial, text: "overwrite") }
        try await h.saveFolder("工作")
        let folder = try await h.folders()[0]
        try await h.saveFolder("项目", existing: folder)
        page = try await h.page(Filter())
        try await h.pin(page.items[0])
        page = try await h.page(Filter(pinned: true))
        try await h.move(page.items[0], to: folder.id)
        page = try await h.page(Filter(folder: folder.id))
        precondition(page.items[0].pinned)
        let change = try await h.trash(page.items[0], deleted: true)
        _ = try await h.setDeleted(change, false)
        try await rejected { _ = try await h.setDeleted(change, false) }
        page = try await h.page(Filter())
        _ = try await h.trash(page.items[0], deleted: true)
        page = try await h.page(Filter(trash: true))
        try await h.purge(page.items[0], on: page)
        let trash = try await h.page(Filter(trash: true))
        precondition(trash.total == 0)
        print("PASS restart, edit conflict, folders, pin, move, undo, purge")
        for i in 0..<63 { try await h.create(BodyData(text: "record \(i)")) }
        let search = Filter(query: "record")
        page = try await h.page(search)
        precondition(page.total == 63 && page.items.count == 25)
        try await h.create(BodyData(text: "new"))
        try await rejected { _ = try await h.page(search, after: page) }
        page = try await h.page(search)
        while page.items.count < page.total {
            let next = try await h.page(search, after: page)
            precondition(!next.items.isEmpty)
            page.items += next.items
        }
        precondition(Set(page.items.map(\.id)).count == 63)
        print("PASS search, stale page, pagination")
        let limit = String(repeating: "a", count: 4194304)
        try await rejected { try await h.create(BodyData(text: "")) }
        try await h.create(BodyData(text: limit))
        try await rejected { try await h.create(BodyData(text: limit + "a")) }
        let bytes = Data([255, 0, 0, 255])
        try await h.create(BodyData(width: 1, height: 1, rgba: bytes))
        page = try await h.page(Filter(kind: "image"))
        let image = try await h.read(page.items[0], on: page)
        precondition(image.rgba == bytes)
        try await h.used(page.items[0])
        try await rejected { try await h.create(BodyData(width: 2, height: 1, rgba: bytes)) }
        try await h.close()
        print("PASS text limits, image, mark used")
        try await h.open(directory.appendingPathComponent("mobile.sqlite"))
        try await h.create(BodyData(text: "pinned"))
        page = try await h.page(Filter())
        try await h.pin(page.items[0])
        for i in 1...100 { try await h.create(BodyData(text: "row-\(i)!")) }
        page = try await h.page(Filter())
        precondition(page.total == 100 && page.items.first?.pinned == true)
        let expired = try await h.page(Filter(query: "row-1!"))
        precondition(expired.total == 0)
        print("PASS 101 entries, retained 100 with pin")
        let inbox = Inbox(root: directory.appendingPathComponent("Inbox"))
        try inbox.publish(Data("import-me".utf8), kind: "text")
        let url = try inbox.pending()[0]
        let (info,data) = try inbox.read(url)
        let body = BodyData(text: String(decoding: data, as: UTF8.self))
        try await h.importOnce(info, body: body)
        try await h.close()
        try await h.open(directory.appendingPathComponent("mobile.sqlite"))
        try await h.importOnce(info, body: body)
        let imported = try await h.page(Filter(query: "import-me"))
        precondition(imported.total == 1)
        try Data("wrong".utf8).write(to: url.appendingPathComponent("payload"))
        do { _ = try inbox.read(url); fatalError("tamper") } catch InboxError.corrupt {}
        print("PASS import replay and tamper rejection")
        let inventory = try await h.inventory()
        var packets: [(String,Data)] = []
        for item in inventory {
            packets.append((item.stamp, try await h.export(item.stamp)))
        }
        try await h.close()
        try await h.open(directory.appendingPathComponent("second.sqlite"))
        _ = try await h.inventory()
        for (stamp, data) in packets {
            try await h.apply(data, stamp: stamp)
            try await h.apply(data, stamp: stamp)
        }
        let replica = try await h.page(Filter())
        precondition(replica.total == 100 && replica.items[0].pinned)
        let selected = replica.items[0]
        _ = try await h.trash(selected, deleted: true)
        let removed = try await h.page(Filter(trash: true))
        try await h.purge(removed.items[0], on: removed)
        let tombstone = try await h.inventory().first { $0.id == "clip-" + selected.id }!
        let tombstoneData = try await h.export(tombstone.stamp)
        let status = try await h.desktop()
        precondition(!status.paired)
        try await h.stop()
        try await h.close()
        try await h.open(directory.appendingPathComponent("mobile.sqlite"))
        try await h.apply(tombstoneData, stamp: tombstone.stamp)
        let old = inventory.firstIndex { $0.id == tombstone.id }!
        try await h.apply(packets[old].1, stamp: packets[old].0)
        let afterDelete = try await h.page(Filter())
        precondition(afterDelete.total == 99 && !afterDelete.items.contains { $0.id == selected.id })
        try await h.close()
        print("PASS two isolated replicas, repeated deliveries, unpaired desktop status, permanent deletion")
        try await h.open(directory.appendingPathComponent("capacity.sqlite"))
        for i in 0..<100 { try await h.create(BodyData(text: "keep-\(i)!")) }
        let before = try await h.page(Filter())
        let deleted = try await h.trash(before.items[0], deleted: true)
        try await h.create(BodyData(text: "extra"))
        try await rejected { _ = try await h.setDeleted(deleted, false) }
        for _ in 0..<100 {
            let current = try await h.page(Filter())
            var chunk = current
            while !chunk.items.contains(where: { !$0.pinned }) && chunk.items.count < chunk.total {
                let next = try await h.page(Filter(), after: chunk)
                chunk.items += next.items
            }
            try await h.pin(chunk.items.first { !$0.pinned }!)
        }
        try await rejected { try await h.create(BodyData(text: "overflow")) }
        let pins = try await h.page(Filter(pinned: true))
        precondition(pins.total == 100)
        try await h.close()
        print("PASS restore at capacity and all-pinned overflow")
    }
}
