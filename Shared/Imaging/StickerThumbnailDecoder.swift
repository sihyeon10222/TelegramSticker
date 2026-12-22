import Foundation
import ImageIO

/// Serializes file reads/decodes, so fast scrolling cannot launch an unbounded decoder fan-out.
/// It resolves installed paths here too, off the main thread; `StickerImages` keeps the results.
actor StickerThumbnailDecoder {
    static let shared = StickerThumbnailDecoder()

    func image(for sticker: Sticker, pixels: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return Self.decode(sticker, pixels: pixels)
    }

    nonisolated static func decode(_ sticker: Sticker, pixels: Int) -> CGImage? {
        guard let url = sticker.thumbnailURL ?? sticker.fileURL(),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    /// The small copy that is cheap to play.
    func playbackURL(for sticker: Sticker) -> URL? {
        guard !Task.isCancelled else { return nil }
        return sticker.playbackURL
    }

    /// The small copy if it has enough pixels, otherwise the original.
    func animationURL(for sticker: Sticker, preferringPlaybackFrom pixels: Int) -> URL? {
        guard !Task.isCancelled else { return nil }
        if let url = sticker.playbackURL, let size = GIFValidation.canvasPixels(of: url), size >= pixels { return url }
        return sticker.animationURL
    }
}
