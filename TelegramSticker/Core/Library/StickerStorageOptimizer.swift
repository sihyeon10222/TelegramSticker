import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum StorageOptimizationError: Error { case noSavings }
nonisolated struct StorageOptimizationResult: Sendable {
    var saved: Int64 = 0
    var optimizedPacks = 0
    var failures: [String] = []
    var isTotalFailure: Bool { optimizedPacks == 0 && !failures.isEmpty }
}

nonisolated enum StickerStorageOptimizer {
    static let pixels = 256
    static let fps = 15
    static let label = "용량 최적화 · \(pixels)px · 최대 \(fps)fps"
    static func bytes(_ url: URL) throws -> Int64 {
        let fm = FileManager.default
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true else { throw LibraryError.unsafePath }
        if values.isDirectory != true { return Int64(values.fileSize ?? 0) }
        return try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil).reduce(0) { try $0 + bytes($1) }
    }
    static func png(from url: URL, to output: URL, pixels: Int = 256) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCache: false
              ] as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw LibraryError.invalidImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), PNGValidation.isValid(try Data(contentsOf: output)) else { throw LibraryError.invalidImage }
    }
}

extension LibraryWriter {
    /// No await: publication, deletion, updates and optimization cannot race this transaction.
    func optimizeStorage(packIDs: Set<String>? = nil, stickerIDs: Set<String>? = nil, progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> StorageOptimizationResult {
        let snapshot = try reader.snapshot()
        guard snapshot.warnings.isEmpty else { throw LibraryError.invalidIndex }
        let packs = snapshot.packs.filter { packIDs?.contains($0.id) ?? true }
        func isSelected(_ sticker: StickerRecord, in pack: PackManifestV1) -> Bool {
            stickerIDs?.contains(pack.id + "." + sticker.id) ?? true
        }
        func selectedCount(_ pack: PackManifestV1) -> Int { pack.stickers.count { isSelected($0, in: pack) } }
        let total = packs.reduce(0) { $0 + selectedCount($1) }
        var result = StorageOptimizationResult()
        var completed = 0
        progress(0, total)
        for pack in packs where !pack.stickers.isEmpty {
            try Task.checkCancellation()
            let packEnd = completed + selectedCount(pack)
            // A pack that fails halfway still counts as processed.
            defer { completed = packEnd; progress(completed, total) }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("StickerOptimization-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temporary) }
            do {
                let inputs = try pack.stickers.map { sticker in
                    try Task.checkCancellation()
                    guard isSelected(sticker, in: pack) else { return try input(for: sticker, of: pack) }
                    defer { completed += 1; progress(completed, total) }
                    return try autoreleasepool { try optimizedInput(for: sticker, of: pack, temporary: temporary) }
                }
                // Every input still points at the installed files: nothing got smaller.
                guard inputs.contains(where: { $0.reusableFiles == nil }) else { continue }
                let before = try StickerStorageOptimizer.bytes(reader.file("packs/\(pack.id)/\(pack.revision)"))
                try install(id: pack.id, title: pack.title, stickers: inputs, originalCount: pack.originalCount,
                    telegramName: pack.telegramName, pendingStickerIDs: pack.pendingStickerIDs,
                    replacingRevision: pack.revision, lastCheckedAt: pack.lastCheckedAt, maximumStoredBytes: before)
                guard let current = try self.pack(id: pack.id) else { throw LibraryError.invalidIndex }
                result.optimizedPacks += 1
                if try removeUnreferencedRevisions(of: pack.id) == nil {
                    result.saved += max(0, before - (try StickerStorageOptimizer.bytes(reader.file("packs/\(pack.id)/\(current.revision)"))))
                } else {
                    result.failures.append("\(pack.title): 용량 최적화는 완료했지만 이전 파일을 정리하지 못했어요. 캐시 삭제로 다시 정리해 주세요.")
                }
            } catch is CancellationError { throw CancellationError() }
            catch StorageOptimizationError.noSavings { continue }
            catch { result.failures.append("\(pack.title): \(error.localizedDescription)") }
        }
        return result
    }

    /// The smaller of each installed and optimized file. Keeps the installed input when neither shrinks.
    private func optimizedInput(for sticker: StickerRecord, of pack: PackManifestV1, temporary: URL) throws -> LocalStickerInput {
        let installed = try input(for: sticker, of: pack)
        guard sticker.conversionQuality?.hasPrefix(StickerStorageOptimizer.label) != true else { return installed }
        let png = temporary.appendingPathComponent(sticker.id + ".png")
        try StickerStorageOptimizer.png(from: installed.url, to: png, pixels: StickerStorageOptimizer.pixels)
        let pngShrinks = try StickerStorageOptimizer.bytes(png) < StickerStorageOptimizer.bytes(installed.url)
        var gif = installed.animationURL
        var gifShrinks: Bool?
        if let original = installed.animationURL {
            let candidate = temporary.appendingPathComponent(sticker.id + ".gif")
            try KeyboardPlaybackBuilder.build(from: original, to: candidate, pixels: StickerStorageOptimizer.pixels, fps: StickerStorageOptimizer.fps)
            let shrinks = try StickerStorageOptimizer.bytes(candidate) < StickerStorageOptimizer.bytes(original)
            if shrinks { gif = candidate }
            gifShrinks = shrinks
        }
        guard pngShrinks || gifShrinks == true else { return installed }
        let keepsOriginal = !pngShrinks || gifShrinks == false
        return LocalStickerInput(id: sticker.id, name: sticker.name, url: pngShrinks ? png : installed.url,
            sourceFormat: installed.sourceFormat, animationURL: gif,
            conversionQuality: StickerStorageOptimizer.label + (keepsOriginal ? " · 일부 원본 유지" : ""))
    }
}
