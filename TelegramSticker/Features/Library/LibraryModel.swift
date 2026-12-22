import SwiftUI

@MainActor @Observable
final class LibraryModel {
    @ObservationIgnored private var contents: LibraryContents?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshRequested = false
    private static var cachedContents: LibraryContents?
    /// Maintenance belongs to the process, not to each visit of the library tab.
    private static var maintainedRoots = Set<URL>()
    var packs: [PackManifestV1] = []
    var damagedPacks: [PackReference] = []
    var message: String?
    var isBusy = false
    var isAvailable = false
    private(set) var isLoading = true
    private(set) var reader: LibraryReader?
    private(set) var writer: LibraryWriter?

    init(reader initialReader: LibraryReader? = nil, writer initialWriter: LibraryWriter? = nil) {
        do {
            let reader = try initialReader ?? LibraryReader.shared()
            self.reader = reader
            writer = initialWriter ?? (initialReader == nil ? LibraryWriter.shared : nil)
            isAvailable = true
            if let cached = Self.cachedContents, cached.reader.root == reader.root { apply(cached) }
            else {
                // Restore installed metadata before the first SwiftUI frame.
                // This never scans PNG/GIF files or waits for maintenance/network.
                apply(try reader.contents())
            }
        } catch { message = error.localizedDescription; isLoading = false }
    }

    func refresh() async {
        guard let reader else { return }
        refreshRequested = true
        if let refreshTask { await refreshTask.value; return }
        let task = Task {
            defer { refreshTask = nil; isLoading = false }
            repeat {
                refreshRequested = false
                do {
                    let value = try await LibrarySnapshotLoader.shared.load(reader: reader, reusing: contents)
                    // A publication during this read requires a new index check before presentation.
                    if !refreshRequested { apply(value) }
                } catch {
                    if !refreshRequested { message = error.localizedDescription }
                }
            } while refreshRequested
        }
        refreshTask = task
        await task.value
    }

    private func apply(_ value: LibraryContents) {
        let snapshot = value.snapshot
        let unchanged = contents?.snapshot.revision == snapshot.revision
            && contents?.snapshot.cacheGeneration == snapshot.cacheGeneration
            && contents?.snapshot.warnings == snapshot.warnings
            && packs.map(\.id) == snapshot.packs.map(\.id)
        contents = value
        Self.cachedContents = value
        isLoading = false
        message = snapshot.warnings.first
        guard !unchanged else { return }
        let available = Set(snapshot.packs.map(\.id))
        let publish = {
            self.packs = snapshot.packs
            self.damagedPacks = snapshot.references.filter { !available.contains($0.id) }
        }
        // Later installs and deletions move rows and stickers; the first list just appears.
        if packs.isEmpty { publish() } else { AppMotion.perform(publish) }
        PackUpdateService.shared.reconcile(packs: packs)
    }

    func start() async {
        await refresh()
        await PackUpdateService.shared.restore(packs: packs)
        guard let writer, let root = reader?.root, Self.maintainedRoots.insert(root).inserted else { return }
        do {
            try await writer.recover()
            try await writer.preparePlaybackFiles()
            await refresh()
        } catch is CancellationError {
            Self.maintainedRoots.remove(root)
        } catch {
            Self.maintainedRoots.remove(root)
            message = error.localizedDescription
            await reloadPreservingMessage()
        }
    }

    func delete(ids: [String]) async {
        guard let writer, !isBusy, !ids.isEmpty, let lease = LibraryActivity.shared.beginDirectChange() else { return }
        isBusy = true
        defer { isBusy = false; lease.end(); LibraryActivity.shared.libraryChanged() }
        do {
            for id in ids {
                try await writer.delete(id: id)
                if let name = StickerLink.packName(libraryID: id) { await ImportFailureStore.shared.remove(name: name) }
            }
            await refresh()
        } catch { message = error.localizedDescription; await reloadPreservingMessage() }
    }

    func move(from: IndexSet, to: Int) async {
        guard let writer, !isBusy, let lease = LibraryActivity.shared.beginDirectChange() else { return }
        var reordered = packs
        reordered.move(fromOffsets: from, toOffset: to)
        packs = reordered
        isBusy = true
        defer { isBusy = false; lease.end() }
        do {
            try await writer.reorder(ids: reordered.map(\.id))
            await refresh()
        } catch { message = error.localizedDescription; await reloadPreservingMessage() }
    }

    private func reloadPreservingMessage() async {
        let previous = message
        await refresh()
        message = previous
    }

    func stickers(in pack: PackManifestV1) -> [Sticker] {
        contents?.stickers[pack.id] ?? []
    }

    func cover(in pack: PackManifestV1) -> Sticker? {
        contents?.covers[pack.id]
    }
}
