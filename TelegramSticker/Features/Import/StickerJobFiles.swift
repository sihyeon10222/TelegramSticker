import Foundation

/// The files one sticker leaves in its job directory. The names are fixed: a later run,
/// even of a newer app version, continues with what an interrupted one prepared.
nonisolated struct StickerJobFiles: Sendable {
    let directory: URL
    let stickerID: String

    var source: URL { file(".source") }
    var image: URL { file(".png") }
    var animation: URL { file(".gif") }
    var playback: URL { file("-playback.gif") }
    var quality: URL { file(".quality") }
    var hasImage: Bool { FileManager.default.fileExists(atPath: image.path) }

    func remove() {
        for url in [source, image, animation, playback, quality] { try? FileManager.default.removeItem(at: url) }
    }

    private func file(_ suffix: String) -> URL { directory.appendingPathComponent(stickerID + suffix) }
}
