import Foundation

/// The prepared files of one run. A single lease protects the packs from cache clearing and other
/// imports, and each pack has its own directory, so its cleanup cannot delete a sibling's files.
nonisolated struct ImportBatch: Sendable {
    let directory: URL
    private let root: URL
    private let writer: LibraryWriter
    private static let retention: TimeInterval = 3 * 86_400

    /// Every batch uses the same directory: resuming a single install as part of a longer list must
    /// still find its files. What other packs left there stays for a few days.
    static func begin(names: [String], root: URL, writer: LibraryWriter, now: Date = Date()) async throws -> ImportBatch {
        let directory = try await ImportJobCache.shared.begin(root: root, key: ImportJobSignature.batchKey)
        for entry in contents(of: directory) where StickerLink.validName(entry.lastPathComponent) && !names.contains(entry.lastPathComponent) {
            let used = ([entry] + contents(of: entry)).compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
            if let used, now.timeIntervalSince(used) > retention { try? FileManager.default.removeItem(at: entry) }
        }
        return ImportBatch(directory: directory, root: root, writer: writer)
    }

    func coordinator(for name: String) -> ImportCoordinator {
        ImportCoordinator(writer: writer, root: directory.appendingPathComponent(name, isDirectory: true))
    }

    /// Call after every pack has stopped working.
    func end(finished names: [String]) async {
        for name in names { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name, isDirectory: true)) }
        if Self.contents(of: directory).isEmpty { try? FileManager.default.removeItem(at: directory) }
        await ImportJobCache.shared.end(root: root)
    }

    private static func contents(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    }
}
