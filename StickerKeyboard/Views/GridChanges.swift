import UIKit
#if KEYBOARD_TEST_SUPPORT
@testable import TelegramSticker
#endif

/// What to insert, remove and move to turn one version of a list into another, so that
/// everything else keeps its cells and running GIFs.
nonisolated struct GridChanges<Position> {
    private(set) var deleted: [Position] = []
    private(set) var inserted: [Position] = []
    private(set) var moved: [(from: Position, to: Position)] = []

    fileprivate mutating func add<Key: Hashable>(from old: [Key], to new: [Key], position: (Int) -> Position) {
        for change in new.difference(from: old).inferringMoves() {
            switch change {
            case .remove(let offset, _, let destination):
                if destination == nil { deleted.append(position(offset)) }
            case .insert(let offset, _, let origin):
                if let origin { moved.append((position(origin), position(offset))) } else { inserted.append(position(offset)) }
            }
        }
    }
}

nonisolated extension GridChanges where Position == IndexPath {
    /// Changes within each section, or nil when they cannot be applied in place.
    init?(from old: [[Sticker]], to new: [[Sticker]]) {
        guard old.count == new.count, !old.isEmpty else { return nil }
        for section in old.indices {
            let before = old[section].map(\.id), after = new[section].map(\.id)
            guard Set(before).count == before.count, Set(after).count == after.count else { return nil }
            add(from: before, to: after) { IndexPath(item: $0, section: section) }
        }
    }
}

nonisolated extension GridChanges where Position == Int {
    /// Changes of whole sections, when packs were added, replaced, removed or reordered.
    /// Nil when no section stays the same.
    init?(from old: [[Sticker]], to new: [[Sticker]]) {
        let origins = Dictionary(old.enumerated().map { ($1.first?.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A section that is new or has other files gets a key that no old section has.
        let keys = new.enumerated().map { index, section in
            origins[section.first?.id].flatMap { old[$0] == section ? $0 : nil } ?? old.count + index
        }
        guard Set(keys).count == keys.count, keys.contains(where: old.indices.contains) else { return nil }
        add(from: Array(old.indices), to: keys) { $0 }
    }
}
