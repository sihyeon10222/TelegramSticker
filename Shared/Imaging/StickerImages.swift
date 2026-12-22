import UIKit

/// The posters in memory, shared by every view of the process.
@MainActor
final class StickerImages {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // iOS ends a keyboard that uses much memory. The app can keep several screens.
        let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")
        cache.totalCostLimit = (isExtension ? 8 : 48) * 1_024 * 1_024
        return cache
    }()
    var maximumPixelSize: Int

    init(maximumPixelSize: Int = 256) { self.maximumPixelSize = maximumPixelSize }

    private func key(for sticker: Sticker, pixels: Int) -> NSString {
        "\(sticker.thumbnailIdentity):\(pixels)" as NSString
    }

    private func store(_ image: CGImage, for sticker: Sticker, pixels: Int) -> UIImage {
        let poster = UIImage(cgImage: image)
        Self.cache.setObject(poster, forKey: key(for: sticker, pixels: pixels), cost: image.bytesPerRow * image.height)
        return poster
    }

    /// No I/O or decode: safe to use while configuring a cell's first frame.
    func cachedThumbnail(for sticker: Sticker, pixels: Int? = nil) -> UIImage? {
        Self.cache.object(forKey: key(for: sticker, pixels: pixels ?? maximumPixelSize))
    }

    /// Decodes on the main thread, for a frame that must not appear without its posters.
    func thumbnail(for sticker: Sticker, pixels: Int? = nil) -> UIImage? {
        let pixels = pixels ?? maximumPixelSize
        if let poster = cachedThumbnail(for: sticker, pixels: pixels) { return poster }
        return StickerThumbnailDecoder.decode(sticker, pixels: pixels).map { store($0, for: sticker, pixels: pixels) }
    }

    func thumbnailAsync(for sticker: Sticker, pixels: Int? = nil) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let pixels = pixels ?? maximumPixelSize
        if let poster = cachedThumbnail(for: sticker, pixels: pixels) { return poster }
        let image = await StickerThumbnailDecoder.shared.image(for: sticker, pixels: pixels)
        guard !Task.isCancelled, let image else { return nil }
        return store(image, for: sticker, pixels: pixels)
    }

    /// Drops everything that can be decoded again. Await the result before memory is needed.
    @discardableResult
    static func freeMemory() -> Task<Void, Never> {
        cache.removeAllObjects()
        return Task { await GIFFrameDecoder.shared.clear() }
    }
}
