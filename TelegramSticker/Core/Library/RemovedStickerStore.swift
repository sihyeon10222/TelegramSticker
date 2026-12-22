import Foundation

/// Stickers the user deleted from packs that are still installed. Updates leave them out.
actor RemovedStickerStore {
    private let file: URL
    private var records: [String: Set<String>]?

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("RemovedStickers.json")) { self.file = file }

    func all() -> [String: Set<String>] {
        if let records { return records }
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Set<String>].self, from: $0) } ?? [:]
        records = saved
        return saved
    }

    func add(_ ids: Set<String>, packID: String) throws {
        guard !ids.isEmpty else { return }
        var records = all()
        records[packID, default: []].formUnion(ids)
        try save(records)
    }

    func forget(packIDs: Set<String>) throws {
        let records = all()
        let kept = records.filter { !packIDs.contains($0.key) }
        if kept.count != records.count { try save(kept) }
    }

    /// A pack that is only unreadable is still in the index and keeps its record.
    func forgetPacks(missingFrom reader: LibraryReader) throws {
        try forget(packIDs: Set(all().keys).subtracting(reader.index().packs.map(\.id)))
    }

    private func save(_ records: [String: Set<String>]) throws {
        self.records = records
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: file, options: .atomic)
    }
}
