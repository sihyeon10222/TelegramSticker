import Foundation

nonisolated struct BatchImportDraft: Codable, Equatable, Sendable {
    let origin: URL
    var links: [String]
    var updating = false
    var restoringOriginal: Bool? = nil
    /// Set once the batch stopped on its own terms: cancelled, or finished with
    /// failures. Its links stay available, but a launch must not restart it.
    var stopped: Bool? = nil
    /// Links an earlier, stopped installation left behind. Offered again, never started by the app.
    var earlierLinks: [String]? = nil

    var mode: ImportMode { restoringOriginal == true ? .restore : updating ? .update : .install }
    /// What the add screen offers. Updates and restores have screens of their own.
    var installLinks: [String] { (mode == .install ? links : []) + (earlierLinks ?? []) }
}

/// Remembers which packs of an import did not finish, across launches.
actor ImportDraftStore {
    private let file: URL
    private static let limit = 256 * 1024

    init(root: URL) { file = Self.file(in: root) }

    nonisolated static func file(in root: URL) -> URL { root.appendingPathComponent("batch-draft.json") }

    func load(for origin: URL) throws -> BatchImportDraft? {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.limit else { return nil }
        let draft = try JSONDecoder().decode(BatchImportDraft.self, from: Data(contentsOf: file))
        return draft.origin == origin ? draft : nil
    }

    /// A launch after a crash continues exactly these links. Links of an earlier installation are kept beside them.
    func begin(_ links: [String], mode: ImportMode, origin: URL) throws {
        try save(BatchImportDraft(origin: origin, links: links, updating: mode != .install, restoringOriginal: mode == .restore,
                                  earlierLinks: earlierLinks(than: mode == .install ? links : [], origin: origin)))
    }

    /// `remaining` are the links worth offering again.
    func finish(remaining: [String], mode: ImportMode, origin: URL) throws {
        let earlier = (try? load(for: origin))?.earlierLinks ?? []
        let current = mode == .install ? remaining : []
        try save(BatchImportDraft(origin: origin, links: current + earlier.filter { !current.contains($0) }, stopped: true))
    }

    /// Links of an add screen that made way for another one before they were started. They are offered again
    /// like those of a stopped installation, and leave a running one alone.
    func keep(_ links: [String], origin: URL) throws {
        // A damaged file only costs what it remembered. It must not cost these links too.
        var draft = (try? load(for: origin)) ?? BatchImportDraft(origin: origin, links: [], stopped: true)
        let new = links.filter { !draft.installLinks.contains($0) }
        guard !new.isEmpty else { return }
        if draft.mode == .install, draft.stopped == true { draft.links += new } else { draft.earlierLinks = (draft.earlierLinks ?? []) + new }
        try save(draft)
    }

    /// The user removed these links from the list of unfinished installations.
    func discard(_ links: Set<String>, origin: URL) throws {
        guard var draft = try load(for: origin) else { return }
        draft.earlierLinks?.removeAll(where: links.contains)
        if draft.mode == .install { draft.links.removeAll(where: links.contains) }
        if draft.links.isEmpty {
            draft = BatchImportDraft(origin: origin, links: draft.earlierLinks ?? [], stopped: true)
        }
        try save(draft)
    }

    private func earlierLinks(than links: [String], origin: URL) -> [String] {
        // A damaged file only costs the reminder. It must not block a new import.
        let known = (try? load(for: origin))?.installLinks ?? []
        return known.filter { !links.contains($0) }
    }

    private func save(_ draft: BatchImportDraft) throws {
        guard !draft.links.isEmpty else { try? FileManager.default.removeItem(at: file); return }
        let data = try JSONEncoder().encode(draft)
        guard data.count <= Self.limit else {
            throw ImportLimitFailure(check: "batch_draft_bytes", actual: String(data.count), limit: "\(Self.limit) bytes")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
