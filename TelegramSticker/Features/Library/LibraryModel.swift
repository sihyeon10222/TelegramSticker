import SwiftUI

@MainActor @Observable
final class LibraryModel {
    @ObservationIgnored private var contents: LibraryContents?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshRequested = false
    /// Dropped rows whose new order is not in the file yet. A refresh would put them back.
    @ObservationIgnored private var isReordering = false
    /// Every refresh shows the warnings of the library again. This one must survive that.
    @ObservationIgnored private var maintenanceFailure: String?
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
                    if !refreshRequested, !isReordering { apply(value) }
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
        message = maintenanceFailure ?? snapshot.warnings.first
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
        maintenanceFailure = nil
        do {
            try await writer.recover()
            try await writer.preparePlaybackFiles()
            await refresh()
        } catch is CancellationError {
            Self.maintainedRoots.remove(root)
        } catch {
            Self.maintainedRoots.remove(root)
            maintenanceFailure = error.localizedDescription
            await refresh()
        }
    }

    /// Returns what went wrong. The list may not even be on screen, so it cannot show it.
    func delete(ids: [String]) async -> String? {
        guard let writer, !isBusy, !ids.isEmpty, let lease = LibraryActivity.shared.beginDirectChange() else { return nil }
        isBusy = true
        defer { isBusy = false; lease.end(); LibraryActivity.shared.libraryChanged() }
        do {
            for id in ids {
                try await writer.delete(id: id)
                if let name = StickerLink.packName(libraryID: id) { await ImportFailureStore.shared.remove(name: name) }
            }
            await refresh()
            return nil
        } catch { await refresh(); return error.localizedDescription }
    }

    /// The rows move at once: with the old order still in place when a drop ends, the row could jump back first.
    /// The saving returns what went wrong; the rows are in their old order again then.
    func move(from: IndexSet, to: Int) -> Task<String?, Never>? {
        guard let writer, !isBusy, let lease = LibraryActivity.shared.beginDirectChange() else { return nil }
        var reordered = packs
        reordered.move(fromOffsets: from, toOffset: to)
        packs = reordered
        isBusy = true; isReordering = true
        return Task {
            defer { isBusy = false; lease.end() }
            var problem: String?
            do { try await writer.reorder(ids: reordered.map(\.id)) } catch { problem = error.localizedDescription }
            isReordering = false
            await refresh()
            return problem
        }
    }

    func stickers(in pack: PackManifestV1) -> [Sticker] {
        contents?.stickers[pack.id] ?? []
    }

    /// Whether any of these is still installed.
    func hasStickers(_ ids: Set<String>) -> Bool {
        contents.map { !$0.stickerIDs.isDisjoint(with: ids) } ?? false
    }

    func cover(in pack: PackManifestV1) -> Sticker? {
        contents?.covers[pack.id]
    }
}
