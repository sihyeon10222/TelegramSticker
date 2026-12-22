import Foundation

/// What the last run of each pack could not install, kept for the retry screen.
actor ImportFailureStore {
    static let shared = ImportFailureStore()
    private let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ImportFailures")
    func load(name: String) -> [ImportFailure] {
        guard StickerLink.validName(name), let data = try? Data(contentsOf: root.appendingPathComponent(name + ".json")) else { return [] }
        return (try? JSONDecoder().decode([ImportFailure].self, from: data)) ?? []
    }
    func remove(name: String) {
        if StickerLink.validName(name) { try? FileManager.default.removeItem(at: root.appendingPathComponent(name + ".json")) }
    }
    func save(name: String, failures: [ImportFailure]) throws {
        guard StickerLink.validName(name) else { throw StickerImportError.invalidLink }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(failures).write(to: root.appendingPathComponent(name + ".json"), options: .atomic)
    }
}
