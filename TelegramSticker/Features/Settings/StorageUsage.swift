import Foundation

/// Sizes shown in Settings. Measuring walks every file, so callers run it off the main actor.
nonisolated struct StorageUsage: Equatable, Sendable {
    var installed: Int64 = 0
    var disposable: Int64 = 0

    static func measure(jobs: URL) async -> StorageUsage? {
        await Task.detached(priority: .utility) {
            guard let reader = try? LibraryReader.shared() else { return nil }
            let packs = reader.root.appendingPathComponent("packs")
            var usage = StorageUsage()
            usage.disposable = AppDisposableCache.bytes(at: reader.root.appendingPathComponent("staging"))
                + AppDisposableCache.bytes(at: jobs) + AppDisposableCache.bytes()
            // A damaged library is exactly when its data has to stay deletable.
            guard let index = try? reader.index() else {
                usage.installed = AppDisposableCache.bytes(at: packs)
                return usage
            }
            let current = Set(index.packs.map { String($0.manifestPath.dropLast("/manifest.json".count)) })
            let files = FileManager.default
            for pack in (try? files.contentsOfDirectory(at: packs, includingPropertiesForKeys: nil)) ?? [] {
                for revision in (try? files.contentsOfDirectory(at: pack, includingPropertiesForKeys: nil)) ?? [] {
                    let relative = "packs/\(pack.lastPathComponent)/\(revision.lastPathComponent)"
                    guard (try? reader.file(relative)) != nil else { continue }
                    let bytes = AppDisposableCache.bytes(at: revision)
                    if current.contains(relative) { usage.installed += bytes } else { usage.disposable += bytes }
                }
            }
            return usage
        }.value
    }
}
