import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum GIFValidation {
    static func isValid(_ data: Data) -> Bool {
        guard validHeader(data), data.count >= 14, data.last == 0x3b else { return false }
        return validate(CGImageSourceCreateWithData(data as CFData, nil))
    }
    static func isValid(url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 10), validHeader(header),
              let size = try? handle.seekToEnd(), size >= 14,
              (try? handle.seek(toOffset: size - 1)) != nil,
              (try? handle.read(upToCount: 1)) == Data([0x3b]) else { return false }
        return validate(CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary))
    }

    /// The longer side of the canvas, from the file's first bytes.
    static func canvasPixels(of url: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 10)).flatMap(canvas).map { max($0.width, $0.height) }
    }

    private static func validHeader(_ data: Data) -> Bool {
        guard let canvas = canvas(data) else { return false }
        return GIFTimeline.sides.contains(canvas.width) && GIFTimeline.sides.contains(canvas.height)
    }

    private static func canvas(_ data: Data) -> (width: Int, height: Int)? {
        let header = Array(data.prefix(10))
        guard header.count == 10, ["GIF87a", "GIF89a"].contains(String(data: data.prefix(6), encoding: .ascii) ?? "") else { return nil }
        return (Int(header[6]) | Int(header[7]) << 8, Int(header[8]) | Int(header[9]) << 8)
    }

    private static func validate(_ source: CGImageSource?) -> Bool {
        guard let source, CGImageSourceGetType(source) as String? == UTType.gif.identifier,
              GIFTimeline(source: source) != nil else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) != nil
    }
}
