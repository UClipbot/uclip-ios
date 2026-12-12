import UIKit
import UniformTypeIdentifiers
import SwiftUI

extension BodyData {
    static func decode(_ data: Data, kind: String) throws -> BodyData {
        if kind == "text" {
            guard let text = String(data: data, encoding: .utf8) else { throw InboxError.corrupt }
            return BodyData(text: text)
        }
        guard let image = try Media.image(data).cgImage else { throw InboxError.corrupt }
        let w = image.width, h = image.height
        var rgba = Data(count: w*h*4)
        try rgba.withUnsafeMutableBytes { ptr in
            guard let context = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw InboxError.corrupt }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = ptr.bindMemory(to: UInt8.self)
            for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i+3] > 0 && bytes[i+3] < 255 {
                for c in i...i+2 { bytes[c] = UInt8(clamping: Int(bytes[c])*255/Int(bytes[i+3])) }
            }
        }
        return BodyData(width: w, height: h, rgba: rgba)
    }
    var image: UIImage? {
        guard let w = width, let h = height, let data = rgba, let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w*4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct PasteButtonView: UIViewRepresentable {
    let receive: ([NSItemProvider]) -> Void
    final class Target: UIResponder {
        var receive: (([NSItemProvider]) -> Void)?
        override func paste(itemProviders: [NSItemProvider]) { receive?(itemProviders) }
    }
    func makeCoordinator() -> Target { Target() }
    func makeUIView(context: Context) -> UIPasteControl {
        let target = context.coordinator
        target.pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers:
            [UTType.url.identifier, UTType.plainText.identifier, UTType.image.identifier])
        let control = UIPasteControl()
        control.target = target
        return control
    }
    func updateUIView(_ uiView: UIPasteControl, context: Context) { context.coordinator.receive = receive }
}

extension History {
    func drain() throws -> Int {
        let inbox = try Inbox.shared()
        var bad = 0
        for url in try inbox.pending() {
            do {
                let (info, data) = try inbox.read(url)
                try importOnce(info, body: BodyData.decode(data, kind: info.kind))
                try FileManager.default.removeItem(at: url)
            } catch {
                if error is InboxError || error is DecodingError || (error as? Failure)?.code == "conflict" {
                    try inbox.quarantine(url)
                    bad += 1
                } else { throw error }
            }
        }
        return bad
    }
}

extension History {
    func publishKeyboard() throws {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KeyboardGroup") as? String,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw InboxError.unavailable }
        let file = dir.appendingPathComponent("Pinned.json")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        guard UserDefaults.standard.bool(forKey: "keyboard") else { return }
        let pinned = try page(Filter(pinned: true, kind: "text"))
        var texts: [String] = []
        for clip in pinned.items {
            if let text = try read(clip, on: pinned).text, text.utf8.count <= 4096 { texts.append(text) }
        }
        try JSONEncoder().encode(texts).write(to: file, options: [.atomic, .completeFileProtection])
    }
}
