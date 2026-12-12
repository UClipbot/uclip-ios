import SwiftUI
import UIKit

final class ShareController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        guard let context = extensionContext else { return }
        let providers = context.inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        let host = UIHostingController(rootView: Composer(providers: providers, context: context))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}
struct Composer: View {
    let providers: [NSItemProvider]
    let context: NSExtensionContext
    @State var payload: (Data, String)?
    @State var problem: String?
    @State var saved = false
    @State var saving = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if saved {
                    Label("已暂存，打开 UClip 后入库", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
                    Button("完成") { context.completeRequest(returningItems: nil) }
                } else {
                    if let (data, kind) = payload {
                        if kind == "image", let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else { ScrollView { Text(String(decoding: data, as: UTF8.self)) } }
                        Button("保存到 UClip") {
                            saving = true
                            Task {
                                defer { saving = false }
                                do {
                                    try await Task.detached { try Inbox.shared().publish(data, kind: kind) }.value
                                    saved = true
                                } catch { problem = error.localizedDescription }
                            }
                        }.buttonStyle(.borderedProminent).disabled(saving)
                    } else if problem == nil { ProgressView() }
                    if let problem { Text(problem).foregroundStyle(.red) }
                    Button("取消") { context.cancelRequest(withError: CocoaError(.userCancelled)) }.disabled(saving)
                }
            }.padding().navigationTitle("UClip").navigationBarTitleDisplayMode(.inline)
        }.task {
            guard providers.count == 1, let provider = providers.first else {
                problem = "一次请选择一段文字、一个网址或一张静态图片。"; return
            }
            do { payload = try await Media.load(provider) }
            catch { problem = error.localizedDescription }
        }
    }
}
