import SwiftUI

extension Clip {
    var icon: String { kind == "image" ? "photo" : kind == "files" ? "folder" : "text.alignleft" }
    var summary: String { kind == "image" ? "图片" : preview }
}
struct Draft: Identifiable {
    let id = UUID()
    var clip: Clip?
    var content: BodyData
}

struct RootView: View {
    @EnvironmentObject var store: Library
    @State private var showFolders = false
    @State private var draft: Draft?
    @State private var purge: Clip?
    @State private var naming = false
    @State private var folder: Folder?
    @State private var name = ""

    var body: some View {
        NavigationStack {
            history.navigationDestination(isPresented: $showFolders) { folders }
        }
        .overlay(alignment: .top) {
            if let notice = store.notice {
                Text(notice).font(.subheadline).padding(12).background(.regularMaterial, in: Capsule()).allowsHitTesting(false)
            }
        }
        .sheet(item: $draft) { item in Editor(draft: item).privacyScreen() }
        .alert("操作未完成", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
            Button("知道了") { store.problem = nil }
        } message: { Text(store.problem ?? "") }
        .onChange(of: store.filter.trash) { _ in store.page = nil }
        .task(id: store.filter) {
            do { try await Task.sleep(nanoseconds: 200_000_000); await store.reload() } catch {}
        }
    }

    var history: some View {
        List {
            Section {
                HStack {
                    PasteButtonView { providers in
                        store.perform {
                            guard providers.count == 1, let provider = providers.first else { throw InboxError.corrupt }
                            let (data, kind) = try await Media.load(provider)
                            draft = Draft(content: try BodyData.decode(data, kind: kind))
                        }
                    }.frame(width: 112, height: 44)
                    Spacer()
                    Button { draft = Draft(content: BodyData(text: "")) } label: {
                        Label("新建", systemImage: "square.and.pencil")
                    }.buttonStyle(.bordered)
                }
            }
            if let undo = store.undo {
                Button("已移到回收站 · 撤销") {
                    store.perform { _ = try await store.db.setDeleted(undo, false); store.undo = nil }
                }
            }
            if store.filter != Filter() { Button("清除筛选") { store.filter = Filter() } }
            if let page = store.page {
                Section(store.filter.trash ? "回收站" : "共 \(page.total) 条 · 点击记录复制") {
                    if page.items.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "tray").font(.largeTitle).foregroundStyle(.teal)
                            Text(store.filter == Filter() ? "粘贴或新建第一条记录" : "没有匹配的记录")
                        }.frame(maxWidth: .infinity).padding(.vertical, 36)
                    }
                    ForEach(page.items) { clip in row(clip, page) }
                }
            }
        }
        .navigationTitle(store.filter.trash ? "回收站" : "历史")
        .searchable(text: $store.filter.query, prompt: "搜索文字、网址或文件名")
        .refreshable { await store.refresh(); store.sync(manual: true) }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button { showFolders = true } label: { Label("分类", systemImage: "folder") }
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                filterMenu
                NavigationLink { SettingsView() } label: { Label("设置", systemImage: "gearshape") }
                    .accessibilityIdentifier("settings")
            }
        }
        .confirmationDialog("永久删除将影响同步设备且无法撤销", isPresented: Binding(
            get: { purge != nil }, set: { if !$0 { purge = nil } }), titleVisibility: .visible, presenting: purge) { clip in
            Button("永久删除", role: .destructive) {
                if let page = store.page { store.perform { try await store.db.purge(clip, on: page) } }
            }
        }
    }

    var filterMenu: some View {
        Menu {
            if !store.filter.trash { Toggle("仅置顶", isOn: $store.filter.pinned) }
            Picker("类型", selection: $store.filter.kind) {
                Text("全部").tag(String?.none)
                Text("文字").tag(Optional("text"))
                Text("图片").tag(Optional("image"))
                Text("文件").tag(Optional("files"))
            }
            Button(store.filter.trash ? "返回历史" : "回收站") { store.filter = Filter(trash: !store.filter.trash) }
        } label: { Label("筛选", systemImage: "line.3.horizontal.decrease.circle") }
    }

    func row(_ clip: Clip, _ page: Page) -> some View {
        HStack(spacing: 0) {
            Button { store.copy(clip, page: page) } label: {
                HStack(spacing: 12) {
                    Image(systemName: clip.pinned ? "pin.fill" : clip.icon)
                        .foregroundStyle(.teal).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(clip.summary).lineLimit(3).multilineTextAlignment(.leading)
                        if let group = store.folders.first(where: { $0.id == clip.collectionId }) {
                            Text(group.name).font(.caption).foregroundStyle(.secondary)
                        }
                        if clip.kind == "files" && !store.filter.trash {
                            Text("点击复制文件名").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.filter.trash)
            .accessibilityIdentifier("history-item")
            .accessibilityHint(store.filter.trash ? "恢复后可复制" : "复制到剪贴板")
            Menu {
                if store.filter.trash {
                    Button("恢复") { store.perform { _ = try await store.db.trash(clip, deleted: false); store.undo = nil } }
                    Button("永久删除", role: .destructive) { purge = clip }
                } else {
                    Button(clip.kind == "text" ? "查看与编辑" : "查看详情") {
                        store.perform { draft = Draft(clip: clip, content: try await store.db.read(clip, on: page)) }
                    }
                    Button(clip.pinned ? "取消置顶" : "置顶") { store.perform { try await store.db.pin(clip) } }
                    Menu("移动到") {
                        Button("移出分类") { store.perform { try await store.db.move(clip, to: nil) } }
                        ForEach(store.folders) { group in
                            Button(group.name) { store.perform { try await store.db.move(clip, to: group.id) } }
                        }
                    }
                    Button("移到回收站", role: .destructive) {
                        store.perform { store.undo = try await store.db.trash(clip, deleted: true) }
                    }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 44,height: 44) }.accessibilityLabel("更多")
        }
    }

    var folders: some View {
        List {
            Button("全部历史") { store.filter = Filter(); showFolders = false }
            ForEach(store.folders) { item in
                HStack {
                    Button { store.filter = Filter(folder: item.id); showFolders = false } label: {
                        Label(item.name,systemImage: "folder")
                    }
                    Spacer()
                    Text(String(item.itemCount)).foregroundStyle(.secondary)
                    Button("重命名") { folder = item; name = item.name; naming = true }.buttonStyle(.borderless)
                }
            }
        }.navigationTitle("分类")
        .toolbar { Button("新增") { folder = nil; name = ""; naming = true } }
        .alert("分类名称", isPresented: $naming) {
            TextField("名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") { store.perform { try await store.db.saveFolder(name, existing: folder) } }
        }
    }
}

struct Editor: View {
    @EnvironmentObject var store: Library
    @Environment(\.dismiss) var dismiss
    let draft: Draft
    @State var text: String
    @State var saving = false
    @State var error: String?
    @State var discard = false
    init(draft: Draft) {
        self.draft = draft
        _text = State(initialValue: draft.content.text ?? "")
    }
    var changed: Bool { text != (draft.content.text ?? "") || draft.clip == nil }
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                if let image = draft.content.image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if draft.clip?.kind == "files" {
                    Text(text).textSelection(.enabled)
                } else {
                    TextEditor(text: $text)
                    Text("\(text.utf8.count) 字节").font(.caption).foregroundStyle(.secondary)
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                    if draft.clip != nil { Button("另存为新记录") { save(asNew: true) } }
                }
            }.padding().navigationTitle(draft.clip == nil ? "新增" : "详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { if changed { discard = true } else { dismiss() } }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if draft.clip == nil || draft.clip?.kind == "text" {
                        Button("保存") { save(asNew: false) }
                            .disabled(saving || !changed || (draft.content.rgba == nil && text.isEmpty))
                    }
                }
            }.confirmationDialog("放弃未保存内容？", isPresented: $discard) {
                Button("放弃", role: .destructive) { dismiss() }
            }
        }.interactiveDismissDisabled(changed)
    }
    func save(asNew: Bool) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                if let clip = draft.clip, !asNew { try await store.db.edit(clip, text: text) }
                else { try await store.db.create(draft.content.rgba == nil ? BodyData(text: text) : draft.content,
                                                  folder: store.filter.folder) }
                dismiss()
                await store.reload()
            } catch { self.error = error.localizedDescription }
        }
    }
}
