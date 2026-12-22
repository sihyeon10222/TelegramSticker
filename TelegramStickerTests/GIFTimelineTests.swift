import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TelegramSticker

struct GIFTimelineTests {
    /// A GIF whose frames are flat colors, so every frame differs from the one before.
    private func gif(delays: [Double], side: Int = 8, loops: Int = 0) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, delays.count, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loops]] as CFDictionary)
        for (index, delay) in delays.enumerated() {
            let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(red: index.isMultiple(of: 2) ? 1 : 0, green: CGFloat(index % 7) / 7, blue: 0.5, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay
            ]] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func timeline(_ data: Data) -> GIFTimeline? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(GIFTimeline.init(source:))
    }

    @Test func readsDelaysAndFindsFrames() throws {
        let timeline = try #require(timeline(gif(delays: [0.1, 0.3, 0.2])))
        #expect(timeline.ends.count == 3)
        #expect(abs(timeline.duration - 0.6) < 0.001)
        #expect(timeline.frame(at: 0) == 0)
        #expect(timeline.frame(at: 0.2) == 1)
        #expect(timeline.frame(at: 0.5) == 2)
        #expect(timeline.frame(at: 0.65) == 0, "A GIF without a loop count repeats")
    }

    @Test func rejectsFilesOutsideTheLimits() throws {
        #expect(try timeline(gif(delays: [0.1])) == nil, "One frame is not an animation")
        #expect(try timeline(gif(delays: Array(repeating: 0.02, count: 300))) != nil)
        #expect(try timeline(gif(delays: Array(repeating: 0.02, count: 301))) == nil)
        #expect(try timeline(gif(delays: [5, 5.2])) != nil)
        #expect(try timeline(gif(delays: [5, 5.3])) == nil)
        #expect(try timeline(gif(delays: [0.1, 0.1], side: 512)) != nil)
        #expect(try timeline(gif(delays: [0.1, 0.1], side: 513)) == nil)
    }

    @Test func validationAcceptsWhatPlaybackCanPlay() throws {
        for data in try [gif(delays: [0.1, 0.1]), gif(delays: [5, 5.3]), gif(delays: [0.1])] {
            #expect(GIFValidation.isValid(data) == (timeline(data) != nil))
        }
    }

    @Test func playbackCopiesAreTheirNominalSizeAndReportIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("original.gif"), copy = folder.appendingPathComponent("copy.gif")
        try gif(delays: [0.1, 0.3, 0.2], side: 512, loops: 3).write(to: original)
        try KeyboardPlaybackBuilder.build(from: original, to: copy)
        #expect(GIFValidation.canvasPixels(of: original) == 512)
        #expect(GIFValidation.canvasPixels(of: copy) == KeyboardPlaybackBuilder.pixels)
        let timeline = try #require(timeline(Data(contentsOf: copy)))
        #expect(abs(timeline.duration - 0.6) < 0.011)
        #expect(try timeline.loops == self.timeline(Data(contentsOf: original))?.loops)
    }
}
