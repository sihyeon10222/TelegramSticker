import CoreGraphics

/// A vertical place in a sticker grid.
nonisolated struct GridPosition: Equatable {
    /// The same place for any number of columns and any row height.
    struct Anchor: Codable, Equatable {
        /// The first visible sticker.
        let section: Int
        let item: Int
        /// How far its row is scrolled past the top edge, in rows. Negative while a gap is there.
        let rows: Double
    }

    /// Points in the grid that saved it. Used when the anchor's sticker no longer exists.
    var offset: CGFloat = 0
    var anchor: Anchor?
}
