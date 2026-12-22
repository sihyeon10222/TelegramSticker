import Foundation

/// Results of the last update check, so they survive a relaunch.
actor PackUpdateCache {
    struct Record: Codable, Sendable { let remote: RemotePack; let checkedAt: Date }
    private static let limit = 2 * 1024 * 1024
    private let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PackUpdateChecks", isDirectory: true)

    func load(names: [String]) -> [Record] {
        names.compactMap { name in
            guard let file = try? file(name), let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.limit,
                  let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(Record.self, from: data),
                  (try? record.remote.validate(requestedName: name)) != nil,
                  record.remote.refreshed == true, record.checkedAt.timeIntervalSince1970.isFinite else { return nil }
            return record
        }
    }

    func save(_ record: Record) throws {
        let file = try file(record.remote.name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: file, options: .atomic)
    }

    func remove(name: String) throws {
        let file = try file(name)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    func clear() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func file(_ name: String) throws -> URL {
        let file = root.appendingPathComponent(name + ".json")
        guard StickerLink.validName(name), file.resolvingSymlinksInPath().path == file.path else { throw LibraryError.unsafePath }
        return file
    }
}
