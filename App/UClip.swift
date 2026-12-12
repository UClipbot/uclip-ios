import SwiftUI
import UniformTypeIdentifiers

@main struct UClipApp: App {
    @StateObject private var store = Library()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Group {
                if store.ready {
                    RootView()
                } else if let problem = store.problem {
                    VStack(spacing: 16) {
                        Text(problem)
                        Button("重新打开") { Task { await store.open() } }
                    }.padding()
                } else { ProgressView("打开本地历史") }
            }
            .environmentObject(store)
            .task { await store.open() }
            .onChange(of: phase) { value in
                store.foreground = value == .active
                if value == .active { store.resume() }
                if value == .background { store.pause() }
            }
            .privacyScreen()
        }
    }
}

extension View {
    func privacyScreen() -> some View { modifier(Privacy()) }
}
struct Privacy: ViewModifier {
    @Environment(\.scenePhase) var phase
    func body(content: Content) -> some View {
        content.overlay {
            if phase != .active {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                    .overlay(Image(systemName: "lock.fill").font(.title).foregroundStyle(.secondary))
            }
        }
    }
}

@MainActor final class Library: ObservableObject {
    let db = History.shared
    @Published var ready = false
    @Published var problem: String?
    @Published var notice: String?
    @Published var page: Page?
    private var keyboardRevision: String?
    @Published var folders: [Folder] = []
    @Published var filter = Filter()
    @Published var undo: Change?
    @Published var desktop: DesktopStatus?
    @Published var cloud = "尚未同步"
    @Published var desktopProblem: String?
    @Published var busy = false
    var foreground = true
    private var generation = 0
    private var timer: Task<Void,Never>?
    private var syncTask: Task<Void,Never>?
    private var toast: Task<Void,Never>?
    private var opening = false

    func open() async {
        guard !opening && !ready else { return }
        opening = true
        defer { opening = false }
        problem = nil
        do {
            var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true).appendingPathComponent("History")
            #if DEBUG && targetEnvironment(simulator)
            if let test = UserDefaults.standard.string(forKey: "UITestLibrary"), test.hasPrefix("UClip-"),
               UUID(uuidString: String(test.dropFirst(6))) != nil { dir.appendPathComponent(test) }
            #endif
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete])
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try dir.setResourceValues(flags)
            try await db.open(dir.appendingPathComponent("mobile.sqlite"))
            ready = true
            resume()
        } catch { problem = error.localizedDescription }
    }

    func resume() {
        guard ready else { return }
        timer?.cancel()
        timer = Task {
            await refresh()
            guard !Task.isCancelled else { return }
            sync()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { break }
                sync()
            }
        }
    }
    func pause() {
        timer?.cancel()
        syncTask?.cancel()
        Task { try? await db.stop() }
    }
    func refresh() async {
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.string(forKey: "UITestLibrary") != nil { await reload(); return }
        #endif
        do {
            if try await db.drain() > 0 { problem = "有损坏的分享已隔离，请重新分享。" }
        } catch { problem = error.localizedDescription }
        await reload()
    }
    func sync(manual: Bool = false) {
        guard ready, foreground, !busy,
              UserDefaults.standard.bool(forKey: "desktop") || UserDefaults.standard.bool(forKey: "cloud") else { return }
        busy = true
        syncTask = Task {
            defer { busy = false }
            if UserDefaults.standard.bool(forKey: "desktop") {
                do {
                    let current = try await db.desktop()
                    if manual && current.remote { desktop = try await db.desktop("desktopRefresh") }
                    else { desktop = current }
                    desktopProblem = nil
                } catch { desktopProblem = error.localizedDescription }
            }
            if UserDefaults.standard.bool(forKey: "cloud") && !Task.isCancelled {
                cloud = "正在同步…"
                do {
                    try await CloudMirror.shared.run()
                    cloud = "上次完成 " + Date().formatted(date: .omitted, time: .shortened)
                } catch { cloud = error.localizedDescription }
            }
            if !Task.isCancelled { await reload() }
        }
    }
    func stopCloud() { syncTask?.cancel(); cloud = "已暂停" }

    func reload() async {
        generation += 1
        let token = generation, key = filter
        do {
            let snapshot = try await db.window(key)
            let groups = try await db.folders()
            guard token == generation, filter == key, !Task.isCancelled else { return }
            page = snapshot
            folders = groups
            if keyboardRevision != snapshot.revision && UserDefaults.standard.bool(forKey: "keyboard") {
                try await db.publishKeyboard()
                keyboardRevision = snapshot.revision
            }
        } catch is CancellationError {} catch {
            if token == generation && !Task.isCancelled { problem = error.localizedDescription }
        }
    }
    func perform(_ operation: @escaping () async throws -> Void) {
        Task {
            do { try await operation() } catch { problem = error.localizedDescription }
            await reload()
        }
    }
    func notify(_ message: String) {
        toast?.cancel()
        notice = message
        toast = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { notice = nil }
        }
    }
    func copy(_ clip: Clip, page: Page) {
        perform {
            let body = try await self.db.read(clip, on: page)
            guard self.foreground else { return }
            var item: [String: Any] = [:]
            if let text = body.text { item[UTType.utf8PlainText.identifier] = text }
            else if let png = body.image?.pngData() { item[UTType.png.identifier] = png }
            else { throw InboxError.corrupt }
            let board = UIPasteboard.general
            let before = board.changeCount
            board.setItems([item], options: [.localOnly: !UserDefaults.standard.bool(forKey: "universal")])
            guard board.changeCount != before else { throw Failure(code: "clipboard", message: "复制失败，请重试。") }
            do { try await self.db.used(clip); self.notify("已复制") }
            catch { self.notify("已复制，使用时间未更新") }
        }
    }
}
