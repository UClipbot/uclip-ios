import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Library
    @AppStorage("keyboard") var keyboard = false
    @AppStorage("universal") var universal = false
    @AppStorage("desktop") var desktop = false
    @AppStorage("cloud") var cloud = false
    @State var code = ""
    @State var pairing = false
    @State var preview: Preview?
    @State var confirmCloud = false
    @State var confirmDesktop = false
    var body: some View {
        Form {
            Section("本机") {
                Toggle("向 UClip 键盘开放置顶短文本", isOn: $keyboard)
                    .onChange(of: keyboard) { _ in store.perform { try await store.db.publishKeyboard() } }
                Text("键盘仅显示首批最多 25 条、每条不超过 4 KiB 的置顶文本。关闭会移除共享快照。").font(.footnote)
                Toggle("允许通用剪贴板", isOn: $universal)
                LabeledContent("活动历史", value: "100 条，置顶优先")
                Text("点击历史记录即可复制。在其他应用中点分享，选择 UClip 暂存内容。").font(.footnote)
            }
            Section("桌面 UClip") {
                if desktop {
                    if let status = store.desktop, status.paired {
                        LabeledContent("局域网设备", value: String(status.peers))
                        Text(status.lan == nil ? "等待局域网同步" : "局域网已同步")
                        if let issue = status.lanError { Text(issue.message).foregroundStyle(.red) }
                        if status.remote {
                            Text(status.dav == nil ? "等待 WebDAV 同步" : "WebDAV 已同步")
                            if let issue = status.davError { Text(issue.message).foregroundStyle(.red) }
                        }
                    } else {
                        SecureField("桌面端 8 位配对码", text: $code).keyboardType(.numberPad)
                        Button(pairing ? "验证中…" : "验证配对码") {
                            let pin = code
                            code = ""
                            pairing = true
                            Task {
                                defer { pairing = false }
                                do {
                                    let result = try await Task.detached { try History.shared.prepare(pin) }.value
                                    if desktop && store.foreground { preview = result }
                                }
                                catch { store.problem = error.localizedDescription }
                            }
                        }.disabled(pairing || code.count != 8)
                    }
                    if let error = store.desktopProblem { Text(error).foregroundStyle(.red) }
                    Button("暂停桌面同步") { desktop = false; Task { try? await store.db.stop() } }
                } else { Button("启用桌面同步") { confirmDesktop = true } }
            }
            Section("iCloud 私有数据库") {
                if cloud {
                    Text(store.cloud)
                    Button("暂停 iCloud 同步") { cloud = false; store.stopCloud() }
                } else { Button("启用 iCloud 同步") { confirmCloud = true } }
            }
            Section {
                Button(store.busy ? "同步中…" : "立即同步") { store.sync(manual: true) }
                    .disabled(store.busy || !(cloud || desktop))
            } footer: {
                Text("两条通道共用同一资料库，同时开启会互传内容。同步副本可能超过 100 条，移出活动历史不会删除远端记录。暂停不会清空已有副本。")
            }
        }.navigationTitle("设置")
        .confirmationDialog("将本机历史与同账号 iCloud 私有数据库合并？已连接的桌面组也会收到内容。", isPresented: $confirmCloud, titleVisibility: .visible) {
            Button("合并并同步") { cloud = true; store.sync() }
        }
        .confirmationDialog("允许在前台发现局域网设备或恢复已配对的桌面同步？启用 iCloud 时两端数据将互传。", isPresented: $confirmDesktop, titleVisibility: .visible) {
            Button("启用") { desktop = true; store.sync() }
        }
        .alert(item: $preview) { pending in
            Alert(title: Text("合并并加入桌面组？"),
                  message: Text("本机历史会上传，已启用的 iCloud 也会接收桌面内容。" + (pending.remote ? "组内已配置 WebDAV。" : "")),
                  primaryButton: .default(Text("确认合并")) {
                      store.perform { store.desktop = try await store.db.desktop("desktopJoin", id: pending.id) }
                  }, secondaryButton: .cancel {
                      Task { _ = try? await store.db.desktop("desktopCancel", id: pending.id) }
                  })
        }
    }
}
