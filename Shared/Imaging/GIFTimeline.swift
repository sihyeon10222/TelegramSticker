import Foundation
import ImageIO

/// The frame timing of an animated GIF. Creating one enforces the limits that installing,
/// resampling and playing a sticker share.
nonisolated struct GIFTimeline: Sendable {
    static let frameCounts = 2...300
    static let sides = 1...512
    static let delays = 0.01...10.2
    static let longestDuration = 10.2

    /// When each frame ends, in seconds from the start.
    let ends: [Double]
    /// Repetitions after the first run. Zero repeats forever.
    let loops: Int
    var duration: Double { ends.last ?? 0 }

    init?(source: CGImageSource) {
        guard CGImageSourceGetStatus(source) == .statusComplete,
              Self.frameCounts.contains(CGImageSourceGetCount(source)) else { return nil }
        var ends: [Double] = [], time = 0.0
        for index in 0..<CGImageSourceGetCount(source) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, Self.sides.contains(width),
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, Self.sides.contains(height),
                  let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] else { return nil }
            let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            guard Self.delays.contains(delay) else { return nil }
            time += delay
            ends.append(time)
        }
        guard time <= Self.longestDuration else { return nil }
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        self.ends = ends
        loops = (properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int ?? 0
    }

    func frame(at elapsed: Double) -> Int {
        guard duration > 0 else { return 0 }
        if loops > 0, elapsed >= duration * Double(loops + 1) { return ends.count - 1 }
        let time = elapsed.truncatingRemainder(dividingBy: duration)
        return ends.firstIndex { $0 > time } ?? ends.count - 1
    }
}
