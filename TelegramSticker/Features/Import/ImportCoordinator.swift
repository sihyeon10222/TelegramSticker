import Foundation

nonisolated struct ImportResult: Sendable {
    let installed: Int
    let total: Int
    let failed: Int
    /// Presentation IDs of the stickers with new files.
    let downloadedStickerIDs: Set<String>
}

/// Installs, updates or restores one pack: plan, download, merge, publish, clean up.
actor ImportCoordinator {
    private let writer: LibraryWriter
    private let root: URL
    private let syncOrigin: Bool

    init(writer: LibraryWriter, root: URL = ImportJobCache.defaultRoot, syncOrigin: Bool = false) {
        self.writer = writer
        self.root = root
        self.syncOrigin = syncOrigin
    }

    func installedPack(named name: String) async throws -> PackManifestV1? {
        try await writer.pack(id: StickerLink.libraryID(name))
    }

    /// `onlyIDs` limits the downloads. `removedIDs` are stickers the user deleted, which an update leaves out.
    @discardableResult
    func install(_ pack: RemotePack, client: WorkerClient, mode: ImportMode = .install, onlyIDs: Set<String>? = nil,
                 removedIDs: Set<String> = [], expectedRevision: String? = nil,
                 progress: @escaping @Sendable (ImportProgress) async -> Void) async throws -> ImportResult {
        try pack.validate(requestedName: pack.name)
        let existing = try await installedPack(named: pack.name)
        try Self.check(pack, existing: existing, mode: mode, expectedRevision: expectedRevision)
        var intactIDs = Set<String>()
        if mode != .install, let existing { intactIDs = try await writer.reusableStickerIDs(in: existing) }
        let plan = ImportPlan(pack: pack, existing: existing, mode: mode, intactIDs: intactIDs, removedIDs: removedIDs)
        let key = try ImportJobSignature.key(pack: pack, plan: plan, origin: client.configuration.origin)
        let directory = try await ImportJobCache.shared.begin(root: root, key: key)
        do {
            let result = try await run(plan, pack: pack, existing: existing, onlyIDs: onlyIDs,
                pipeline: StickerPipeline(packName: pack.name, client: client, directory: directory), progress: progress)
            await ImportJobCache.shared.end(root: root)
            return result
        } catch {
            await ImportJobCache.shared.end(root: root)
            throw error
        }
    }

    private static func check(_ pack: RemotePack, existing: PackManifestV1?, mode: ImportMode, expectedRevision: String?) throws {
        if let expectedRevision, existing?.revision != expectedRevision { throw LibraryError.invalidOrder }
        guard pack.stickerType == "regular" else { throw StickerImportError.noStaticStickers }
        switch mode {
        case .install:
            if let existing, existing.missingCount == 0 { throw LibraryError.duplicatePack }
            if pack.stickers.isEmpty { throw StickerImportError.noStaticStickers }
        case .update, .restore:
            guard existing != nil else { throw LibraryError.invalidOrder }
            guard pack.refreshed == true, pack.fetchedAt != nil else { throw StickerImportError.refreshUnsupported }
        }
    }

    private func run(_ plan: ImportPlan, pack: RemotePack, existing: PackManifestV1?, onlyIDs: Set<String>?,
                     pipeline: StickerPipeline, progress: @escaping @Sendable (ImportProgress) async -> Void) async throws -> ImportResult {
        // A single retry still takes along what an earlier run has already prepared.
        let candidates = plan.candidates.filter {
            onlyIDs?.contains($0.id) != false || StickerJobFiles(directory: pipeline.directory, stickerID: $0.id).hasImage
        }
        let attempting = Set(candidates.map(\.id))
        var failures = plan.failures(carriedOver: await ImportFailureStore.shared.load(name: pack.name), attempting: attempting)
        var prepared: [String: PreparedSticker] = [:]
        var failed = plan.skipped(attempting: attempting)
        let ready = max(0, plan.total - candidates.count - failed)
        await progress(ImportProgress(completed: ready, total: plan.total, failed: failed))
        try await withThrowingTaskGroup(of: StickerOutcome.self) { group in
            for sticker in candidates { group.addTask { try await pipeline.prepare(sticker) } }
            for try await outcome in group {
                try Task.checkCancellation()
                switch outcome {
                case .prepared(let sticker): prepared[sticker.id] = sticker
                case .failed(let failure):
                    failed += 1
                    failures.append(failure)
                    try await ImportFailureStore.shared.save(name: pack.name, failures: failures)
                }
                await progress(ImportProgress(completed: ready + prepared.count, total: plan.total, failed: failed))
            }
        }
        try Task.checkCancellation()
        try await ImportFailureStore.shared.save(name: pack.name, failures: failures)
        if existing == nil, prepared.isEmpty { throw StickerImportError.partial(completed: 0, total: plan.total) }

        let installed = if let existing { try await writer.inputs(for: existing) } else { [LocalStickerInput]() }
        let merge = try PackMerge(pack: pack, plan: plan, installed: installed, prepared: prepared, failures: failures)
        if plan.mode != .install || !prepared.isEmpty { try await publish(merge, pack: pack, plan: plan, existing: existing) }
        // The library now has its own copies.
        for id in prepared.keys { StickerJobFiles(directory: pipeline.directory, stickerID: id).remove() }
        if merge.pendingIDs.isEmpty { try? FileManager.default.removeItem(at: pipeline.directory) }

        failed = plan.unresolved(prepared: Set(prepared.keys), attempting: attempting).count
        await progress(ImportProgress(completed: plan.total - failed, total: plan.total, failed: failed, applied: failed == 0))
        return ImportResult(installed: plan.total - failed, total: plan.total, failed: failed,
            downloadedStickerIDs: Set(prepared.keys.map { StickerLink.libraryID(pack.name) + "." + $0 }))
    }

    private func publish(_ merge: PackMerge, pack: RemotePack, plan: ImportPlan, existing: PackManifestV1?) async throws {
        let replacesPack = plan.mode != .install
        try await writer.install(id: StickerLink.libraryID(pack.name), title: pack.title, stickers: merge.stickers,
            originalCount: plan.total, telegramName: pack.name, pendingStickerIDs: merge.pendingIDs,
            replacingRevision: existing?.revision, mirroringRemote: replacesPack,
            lastCheckedAt: replacesPack ? pack.fetchedAt.map(Date.init(timeIntervalSince1970:)) : existing?.lastCheckedAt,
            syncOrigin: syncOrigin)
    }
}
