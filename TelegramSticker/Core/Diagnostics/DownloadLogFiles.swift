import Foundation

/// One file per operation, so a running download rewrites only its own lines.
actor DownloadLogFiles {
    struct Record: Codable, Sendable {
        var operation: DownloadLogOperation
        var entries: [DownloadLogEntry]
    }
    /// Earlier versions kept every operation in one file.
    private struct Archive: Decodable {
        let operations: [DownloadLogOperation]
        let entries: [DownloadLogEntry]
    }

    private let directory: URL
    private let archive: URL

    init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
        directory = root.appendingPathComponent("DownloadLogs", isDirectory: true)
        archive = root.appendingPathComponent("download-log.json")
    }

    func load() -> [Record] {
        splitArchive()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) } }
            .sorted { $0.operation.started < $1.operation.started }
    }

    func save(_ records: [Record]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for record in records {
            if let data = try? JSONEncoder().encode(record) { try? data.write(to: file(record.operation.id), options: .atomic) }
        }
    }

    func remove(_ ids: [UUID]) {
        for id in ids { try? FileManager.default.removeItem(at: file(id)) }
    }

    func removeAll() {
        for url in [directory, archive] { try? FileManager.default.removeItem(at: url) }
    }

    private func splitArchive() {
        guard let data = try? Data(contentsOf: archive) else { return }
        if let saved = try? JSONDecoder().decode(Archive.self, from: data) {
            let entries = Dictionary(grouping: saved.entries, by: \.operationID)
            save(saved.operations.map { Record(operation: $0, entries: entries[$0.id] ?? []) })
        }
        try? FileManager.default.removeItem(at: archive)
    }

    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }
}
