import UIKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

enum Media {
    static func image(_ data: Data) throws -> UIImage {
        guard data.count <= 40 * 1024 * 1024,
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(src) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { throw InboxError.corrupt }
        guard w <= 8388608 / h else { throw InboxError.oversize }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(w,h)]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { throw InboxError.corrupt }
        return UIImage(cgImage: cg)
    }
    static func load(_ provider: NSItemProvider) async throws -> (Data, String) {
        for type in [UTType.url, .plainText, .image] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? InboxError.corrupt) }
                }
            }
            if type == .image {
                guard let png = try image(data).pngData() else { throw InboxError.corrupt }
                return (png, "image")
            }
            if type == .url {
                guard let url = URL(dataRepresentation: data, relativeTo: nil), !url.isFileURL else { throw InboxError.corrupt }
                return (Data(url.absoluteString.utf8), "text")
            }
            guard String(data: data, encoding: .utf8) != nil else { throw InboxError.corrupt }
            return (data, "text")
        }
        throw InboxError.corrupt
    }
}
