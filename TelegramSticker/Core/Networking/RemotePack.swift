import Foundation

nonisolated struct RemotePack: Codable, Sendable, Equatable {
    let name: String
    let title: String
    let stickerType: String
    let stickers: [RemoteSticker]
    var fetchedAt: Double? = nil
    var refreshed: Bool? = nil
    var installableStickers: [RemoteSticker] { stickerType == "regular" ? stickers : [] }
    /// What `installed` should contain after an update: everything except the stickers the user deleted.
    func stickers(for installed: PackManifestV1, without removedIDs: Set<String>) -> [RemoteSticker] {
        let hidden = removedIDs.subtracting(installed.stickers.map(\.id)).subtracting(installed.pendingStickerIDs ?? [])
        return installableStickers.filter { !hidden.contains($0.id) }
    }
    func validate(requestedName: String) throws {
        guard fetchedAt == nil || (fetchedAt!.isFinite && fetchedAt! > 0),
              StickerLink.validName(name), name == requestedName, title.count <= 256, !title.isEmpty,
              ["regular", "mask", "custom_emoji"].contains(stickerType), stickers.count <= 1000,
              Set(stickers.map(\.id)).count == stickers.count,
              stickers.allSatisfy({ $0.id.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil &&
                  ["static", "animated", "video"].contains($0.format) && (1...4096).contains($0.width) &&
                  (1...4096).contains($0.height) && ($0.fileSize ?? 0) >= 0 }) else { throw StickerImportError.invalidResponse }
    }
}
nonisolated struct RemoteSticker: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let format: String
    let width: Int
    let height: Int
    let emoji: String?
    let fileSize: Int?
    let hasThumbnail: Bool
    var isAnimated: Bool { format != "static" }

    /// Stickers without an emoji are numbered by their place in the original pack.
    func name(at index: Int) -> String { emoji ?? "스티커 \(index + 1)" }
    /// The number itself does not count: it depends on how many stickers came before when it was installed.
    func matches(name: String) -> Bool {
        if let emoji { return name == emoji }
        return name.wholeMatch(of: /스티커 [0-9]+/) != nil
    }
}
