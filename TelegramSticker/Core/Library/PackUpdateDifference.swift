import Foundation

/// What an update would change in an installed pack.
nonisolated struct PackUpdateDifference: Sendable {
    let added: [RemoteSticker]
    let removed: [StickerRecord]
    let changed: [RemoteSticker]
    /// Stickers the pack already waits for. The pack screen offers them, so alone they are not an update:
    /// one that can never be converted would announce a new version for ever.
    let recovery: [RemoteSticker]
    let titleChanged: Bool
    let orderChanged: Bool
    let countChanged: Bool

    /// `removedIDs` are stickers the user deleted. They are neither new nor missing.
    init(installed: PackManifestV1, remote: RemotePack, removedIDs: Set<String>) {
        let old = Dictionary(uniqueKeysWithValues: installed.stickers.map { ($0.id, $0) })
        let pending = Set(installed.pendingStickerIDs ?? [])
        let remoteIDs = Set(remote.stickers.map(\.id))
        let wanted = remote.stickers(for: installed, without: removedIDs)
        added = wanted.filter { old[$0.id] == nil && !pending.contains($0.id) }
        recovery = wanted.filter { old[$0.id] == nil && pending.contains($0.id) }
        removed = installed.stickers.filter { !remoteIDs.contains($0.id) }
        changed = wanted.filter { sticker in
            guard let record = old[sticker.id] else { return false }
            return record.sourceFormat != sticker.format || !sticker.matches(name: record.name)
        }
        titleChanged = installed.title != remote.title
        orderChanged = installed.stickers.filter { remoteIDs.contains($0.id) }.map(\.id) != wanted.filter { old[$0.id] != nil }.map(\.id)
        countChanged = installed.originalCount != wanted.count
    }

    var hasChanges: Bool {
        !added.isEmpty || !removed.isEmpty || !changed.isEmpty || titleChanged || orderChanged || countChanged
    }

    var summary: String {
        var parts: [String] = []
        if !added.isEmpty { parts.append("추가 \(added.count)개") }
        if !removed.isEmpty { parts.append("삭제 \(removed.count)개") }
        if !changed.isEmpty { parts.append("변경 \(changed.count)개") }
        if !recovery.isEmpty { parts.append("다시 받기 \(recovery.count)개") }
        if titleChanged { parts.append("팩 이름 변경") }
        if orderChanged { parts.append("순서 변경") }
        return parts.isEmpty ? (hasChanges ? "팩 정보 변경" : "업데이트할 내용이 없어요") : parts.joined(separator: " · ")
    }
}
