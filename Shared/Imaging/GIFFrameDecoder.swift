import Foundation
import ImageIO

/// An open, checked GIF file. Only the decoder reads the image source.
nonisolated final class GIFFile: @unchecked Sendable {
    let url: URL
    let timeline: GIFTimeline
    fileprivate let source: CGImageSource

    fileprivate init?(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let timeline = GIFTimeline(source: source) else { return nil }
        self.url = url
        self.source = source
        self.timeline = timeline
    }
}

/// One serial decoder, bounded decoded-frame cache. No array of decoded animation frames.
actor GIFFrameDecoder {
    static let shared = GIFFrameDecoder()
    /// Files that no view plays any more, newest last, for scrolling back a little.
    /// Opening a file reads the properties of all of its frames.
    private var idle: [GIFFile] = []
    private static let maximumIdleFiles = 16
    private let frames = NSCache<NSString, CGImage>()

    /// Useful for a handful of short clips only. A full grid evicts each frame before it
    /// repeats, so a larger limit just takes memory from the keyboard extension.
    init() { frames.totalCostLimit = 4 * 1024 * 1024 }

    /// The caller keeps the file while it plays, so visible files are never opened twice,
    /// however many there are.
    func open(_ url: URL) -> GIFFile? {
        guard let index = idle.firstIndex(where: { $0.url == url }) else { return GIFFile(url: url) }
        return idle.remove(at: index)
    }

    func retire(_ file: GIFFile) {
        idle.removeAll { $0.url == file.url }
        idle.append(file)
        if idle.count > Self.maximumIdleFiles { idle.removeFirst() }
    }

    func frame(of file: GIFFile, index: Int, pixels: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = "\(file.url.path):\(index):\(pixels)" as NSString
        if let image = frames.object(forKey: key) { return image }
        guard file.timeline.ends.indices.contains(index), let image = CGImageSourceCreateThumbnailAtIndex(file.source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { return nil }
        frames.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    func clear() {
        frames.removeAllObjects()
        idle.removeAll()
    }
}
