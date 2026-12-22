import CoreGraphics
#if KEYBOARD_TEST_SUPPORT
@testable import TelegramSticker
#endif

/// A vertical place in a sticker grid.
nonisolated struct GridPosition: Equatable {
    /// The same place for any number of columns and any row height.
    struct Anchor: Codable, Equatable {
        /// The first visible sticker.
        let section: Int
        let item: Int
        /// How far its row is scrolled past the top edge, in rows. Negative while a gap is there.
        let rows: Double
        /// Numbers change when packs before it are moved or deleted. Missing in places saved by older versions.
        var stickerID: String?

        /// The same sticker's place in another list, or the start of what is left of its pack.
        func found(in sections: [[Sticker]]) -> Anchor {
            guard let stickerID else { return self }
            if sections.indices.contains(section), sections[section].indices.contains(item),
               sections[section][item].id == stickerID { return self }
            for (index, stickers) in sections.enumerated() {
                if let item = stickers.firstIndex(where: { $0.id == stickerID }) {
                    return Anchor(section: index, item: item, rows: rows, stickerID: stickerID)
                }
            }
            let pack = stickerID.prefix { $0 != "." } + "."
            guard let index = sections.firstIndex(where: { $0.first?.id.hasPrefix(pack) == true }) else { return self }
            return Anchor(section: index, item: min(item, sections[index].count - 1), rows: rows)
        }
    }

    /// Points in the grid that saved it. Used when the anchor's sticker no longer exists.
    var offset: CGFloat = 0
    var anchor: Anchor?
}
