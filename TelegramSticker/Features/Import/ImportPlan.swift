import Foundation

/// What one run has to download, decided before it starts.
nonisolated struct ImportPlan: Sendable {
    let mode: ImportMode
    /// Every sticker that needs a new file, including those the server no longer lists.
    let requestedIDs: [String]
    let candidates: [RemoteSticker]
    /// Stickers in the pack once everything has succeeded.
    let total: Int
    /// Installed stickers whose files are complete, and which can stay when a replacement fails.
    let intactIDs: Set<String>

    init(pack: RemotePack, existing: PackManifestV1?, mode: ImportMode, intactIDs: Set<String> = [], removedIDs: Set<String> = []) {
        self.mode = mode
        self.intactIDs = intactIDs
        switch mode {
        case .install:
            requestedIDs = existing?.pendingStickerIDs ?? pack.installableStickers.map(\.id)
            total = existing?.originalCount ?? pack.stickers.count
        case .restore:
            requestedIDs = pack.installableStickers.map(\.id)
            total = pack.stickers.count
        case .update:
            let wanted = existing.map { pack.stickers(for: $0, without: removedIDs) } ?? pack.installableStickers
            let formats = Dictionary(uniqueKeysWithValues: (existing?.stickers ?? []).map { ($0.id, $0.sourceFormat) })
            requestedIDs = wanted.filter { formats[$0.id] != $0.format || !intactIDs.contains($0.id) }.map(\.id)
            total = wanted.count
        }
        let requested = Set(requestedIDs)
        candidates = pack.installableStickers.filter { requested.contains($0.id) }
    }

    /// Requested stickers that this run leaves out although the pack still lacks them.
    func skipped(attempting: Set<String>) -> Int {
        requestedIDs.filter { !attempting.contains($0) && !intactIDs.contains($0) }.count
    }

    /// Requested stickers without a new file. One that was not attempted only counts when the pack lacks it.
    func unresolved(prepared: Set<String>, attempting: Set<String>) -> [String] {
        requestedIDs.filter { !prepared.contains($0) && (attempting.contains($0) || !intactIDs.contains($0)) }
    }

    /// Known failures that this run does not try to repair.
    func failures(carriedOver previous: [ImportFailure], attempting: Set<String>) -> [ImportFailure] {
        let requested = Set(requestedIDs)
        let kept = previous.filter { requested.contains($0.id) && !attempting.contains($0.id) }
        let explained = Set(kept.map(\.id)).union(candidates.map(\.id))
        return kept + requestedIDs.filter { !explained.contains($0) }.map(ImportFailure.unavailable)
    }
}
