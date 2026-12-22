import Foundation

/// Owns the directories of prepared files. A lease keeps other imports and cache clearing away
/// while the cancelled child tasks of the current one are still finishing.
actor ImportJobCache {
    static let shared = ImportJobCache()
    nonisolated static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ImportJobs", isDirectory: true)
    }
    private var activeRoots = Set<String>()

    func begin(root: URL, key: String) throws -> URL {
        let root = root.standardizedFileURL
        guard !activeRoots.contains(root.path) else { throw StickerImportError.importInProgress }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw StickerImportError.invalidResponse
        }
        let directory = root.appendingPathComponent(key, isDirectory: true)
        for entry in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            // Leave draft metadata and unknown files alone. Only remove our hash-named jobs.
            guard entry.lastPathComponent.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else { continue }
            let isLink = try entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true
            if entry.lastPathComponent != key || isLink { try fm.removeItem(at: entry) }
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        activeRoots.insert(root.path)
        return directory
    }

    func end(root: URL) { activeRoots.remove(root.standardizedFileURL.path) }

    /// Runs while no import uses `root`, and keeps new ones out until it returns.
    private func exclusively<Value>(_ root: URL, _ work: () async throws -> Value) async throws -> Value {
        let key = root.standardizedFileURL.path
        guard activeRoots.insert(key).inserted else { throw StickerImportError.importInProgress }
        defer { activeRoots.remove(key) }
        return try await work()
    }

    /// Everything that can be downloaded or built again: prepared files, saved links, previews and unused revisions.
    func clear(root: URL, writer: LibraryWriter) async throws {
        try await exclusively(root) {
            await GalleryPreviewStore.shared.beginMaintenance()
            // One part that cannot be deleted must not keep the others.
            var failure: Error?
            do { try await writer.clearDisposableData() } catch { failure = error }
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: root.path) {
                    for entry in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) { try fm.removeItem(at: entry) }
                }
            } catch { failure = failure ?? error }
            do { try AppDisposableCache.clear() } catch { failure = failure ?? error }
            await GalleryPreviewStore.shared.endMaintenance()
            if let failure { throw failure }
        }
    }

    func deleteInstalledData(root: URL, writer: LibraryWriter) async throws {
        try await exclusively(root) {
            try await writer.resetLibrary()
            // An interrupted download would otherwise reinstall what was just deleted.
            try? FileManager.default.removeItem(at: ImportDraftStore.file(in: root))
        }
    }

    func reset(root: URL, writer: LibraryWriter) async throws {
        guard activeRoots.isEmpty else { throw StickerImportError.importInProgress }
        try await exclusively(root) {
            await GalleryPreviewStore.shared.beginMaintenance()
            do {
                try await writer.resetLibrary()
                try AppDisposableCache.clear()
                try Self.removeOwnedFiles(root: root)
                await GalleryMetadataStore.shared.clear()
                await GalleryPreviewStore.shared.endMaintenance()
            } catch {
                await GalleryPreviewStore.shared.endMaintenance()
                throw error
            }
        }
    }

    private static func removeOwnedFiles(root: URL) throws {
        let fm = FileManager.default
        var owned = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask) + fm.urls(for: .documentDirectory, in: .userDomainMask)
        #if targetEnvironment(macCatalyst)
        // Without App Sandbox these are the user's real ~/Library/Application Support
        // and ~/Documents. A build that lost its entitlements must not empty them.
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil { owned = [root] }
        for caches in fm.urls(for: .cachesDirectory, in: .userDomainMask) {
            try? fm.removeItem(at: caches.appendingPathComponent("StickerBridgeClipboard"))
        }
        #endif
        for directory in owned where fm.fileExists(atPath: directory.path) {
            for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) { try fm.removeItem(at: file) }
        }
        if let url = KeyboardAccessReceipt.url, fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }

    /// Waits for running imports only. The writer already deletes the revisions it replaces, so links
    /// and files of an unfinished import and the gallery's previews stay.
    func optimize(root: URL, writer: LibraryWriter, packIDs: Set<String>? = nil, stickerIDs: Set<String>? = nil,
                  progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> StorageOptimizationResult {
        try await exclusively(root) {
            try await writer.optimizeStorage(packIDs: packIDs, stickerIDs: stickerIDs, progress: progress)
        }
    }
}
