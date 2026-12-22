import AppKit
import ImageIO

/// Still pictures shown until an animation is ready, and instead of it with Reduce Motion.
@MainActor
final class PickerPosterCache {
    static let shared = PickerPosterCache()
    private let images = NSCache<NSString, NSImage>()
    private let decoder = Decoder()

    private init() { images.totalCostLimit = 32 * 1024 * 1024 }

    func cached(_ path: String) -> NSImage? { images.object(forKey: path as NSString) }

    func load(_ path: String) async -> NSImage? {
        guard let decoded = await decoder.decode(path) else { return nil }
        let image = NSImage(cgImage: decoded, size: .zero)
        images.setObject(image, forKey: path as NSString, cost: decoded.bytesPerRow * decoded.height)
        return image
    }

    func clear() { images.removeAllObjects() }

    /// One file at a time, so a fast scroll drops cancelled posters before reading them.
    private actor Decoder {
        func decode(_ path: String) -> CGImage? {
            guard !Task.isCancelled,
                  let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }
    }
}
