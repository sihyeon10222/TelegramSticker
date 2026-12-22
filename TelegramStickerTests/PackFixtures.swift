import Foundation
@testable import TelegramSticker

/// Metadata without files, for tests of pure decisions.
nonisolated enum PackFixtures {
    static let origin = URL(string: "https://fixture.example")!

    static func id(_ letter: Character) -> String { String(repeating: letter, count: 64) }

    static func sticker(_ letter: Character, format: String = "static", emoji: String? = "🙂") -> RemoteSticker {
        RemoteSticker(id: id(letter), format: format, width: 512, height: 512, emoji: emoji, fileSize: nil, hasThumbnail: true)
    }

    static func remote(_ stickers: [RemoteSticker], title: String = "팩") -> RemotePack {
        RemotePack(name: "testpack", title: title, stickerType: "regular", stickers: stickers, fetchedAt: 1, refreshed: true)
    }

    static func installed(_ stickers: [RemoteSticker], pending: [String] = [], title: String = "팩") -> PackManifestV1 {
        let records = stickers.enumerated().map { index, sticker in
            StickerRecord(id: sticker.id, name: sticker.name(at: index), format: "png", pngPath: sticker.id + ".png",
                          thumbnailPath: sticker.id + "-thumb.png", sha256: "", sourceFormat: sticker.format)
        }
        return PackManifestV1(id: "telegram-testpack", title: title, revision: "one", originalCount: stickers.count + pending.count,
                              stickers: records, telegramName: "testpack", pendingStickerIDs: pending)
    }

    static func inputs(_ pack: PackManifestV1) -> [LocalStickerInput] {
        pack.stickers.map { LocalStickerInput(id: $0.id, name: $0.name, url: URL(filePath: "/library/" + $0.id), sourceFormat: $0.sourceFormat ?? "png") }
    }

    static func prepared(_ letters: Character...) -> [String: PreparedSticker] {
        Dictionary(uniqueKeysWithValues: letters.map { (id($0), PreparedSticker(id: id($0), image: URL(filePath: "/job/" + id($0)))) })
    }

    static func failure(_ letter: Character, _ error: Error) -> ImportFailure {
        .record(sticker: sticker(letter), stage: .download, error: error)
    }
}
