import Foundation
import ImageIO

/// One GIF, decoded away from the main thread at the size it is shown.
actor PickerClip {
    struct Frame: Sendable {
        let image: CGImage
        /// Seconds until the next frame is due.
        let duration: Double
    }

    nonisolated let path: String
    private let source: CGImageSource
    /// End time of each frame.
    private let ends: [Double]
    /// A grid of originals at their own rate would keep several cores busy.
    private static let framesPerSecond = 15.0

    @concurrent static func open(_ path: String) async -> PickerClip? {
        guard !Task.isCancelled else { return nil }
        return PickerClip(path: path)
    }

    private init?(path: String) {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                      [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        var end = 0.0
        let ends = (0..<CGImageSourceGetCount(source)).map { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0
            end += delay > 0 ? delay : 0.1
            return end
        }
        guard ends.count > 1 else { return nil }
        self.path = path
        self.source = source
        self.ends = ends
    }

    func frame(at position: Double, pixels: Int) -> Frame? {
        guard !Task.isCancelled, let total = ends.last else { return nil }
        let time = position.truncatingRemainder(dividingBy: total)
        let index = ends.firstIndex { $0 > time } ?? ends.count - 1
        return autoreleasepool {
            CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }.map { Frame(image: $0, duration: max(ends[index] - time, 1 / Self.framesPerSecond)) }
    }
}
