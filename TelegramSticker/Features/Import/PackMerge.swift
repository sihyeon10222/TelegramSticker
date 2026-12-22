import Foundation

/// The pack that results from a finished run: new files, installed ones that stay, and what is still missing.
nonisolated struct PackMerge: Sendable {
    let stickers: [LocalStickerInput]
    let pendingIDs: [String]

    init(pack: RemotePack, plan: ImportPlan, installed: [LocalStickerInput], prepared: [String: PreparedSticker],
         failures: [ImportFailure]) throws {
        let replacesPack = plan.mode != .install
        let missing = plan.requestedIDs.filter { prepared[$0] == nil }
        // An update waits for a sticker that another try can bring, but not for one that never will.
        if replacesPack, failures.contains(where: { $0.isRecoverable && missing.contains($0.id) }) {
            throw StickerImportError.updateFailed
        }
        // A damaged file cannot be published again. That sticker is missing, not kept.
        let kept = Dictionary(uniqueKeysWithValues: installed.filter { !replacesPack || plan.intactIDs.contains($0.id) }.map { ($0.id, $0) })
        var result: [LocalStickerInput] = []
        for (index, sticker) in pack.stickers.enumerated() {
            let name = sticker.name(at: index)
            if let new = prepared[sticker.id] {
                result.append(LocalStickerInput(id: sticker.id, name: name, url: new.image, sourceFormat: sticker.format,
                    animationURL: new.animation, playbackURL: new.playback, conversionQuality: new.quality))
            } else if let old = kept[sticker.id] {
                result.append(LocalStickerInput(id: old.id, name: replacesPack ? name : old.name, url: old.url, sourceFormat: old.sourceFormat,
                    animationURL: old.animationURL, conversionQuality: old.conversionQuality, reusableFiles: old.reusableFiles))
            }
        }
        if !replacesPack {
            let listed = Set(pack.stickers.map(\.id))
            result += installed.filter { !listed.contains($0.id) }
        }
        let published = Set(result.map(\.id))
        stickers = result
        pendingIDs = missing.filter { !published.contains($0) }
        if replacesPack, stickers.isEmpty, !pendingIDs.isEmpty { throw StickerImportError.updateFailed }
    }
}
