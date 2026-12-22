import Foundation
import Observation

/// Brings the library in line with the packs that CloudKit lists, through the ordinary import pipeline.
@MainActor @Observable
final class SyncDownloadCoordinator {
    static let shared = SyncDownloadCoordinator()
    private(set) var pendingPacks: [SyncDownloadItem] = []

    private static let retryInterval: TimeInterval = 15 * 60
    @ObservationIgnored private var states: [String: SyncDownloadItem.State] = [:]
    @ObservationIgnored private var scope: String?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherPass = false
    @ObservationIgnored private var download: (packID: String, task: Task<ImportResult, Error>)?
    private var sync: LibrarySyncService { .shared }
    private var activity: LibraryActivity { .shared }

    /// Runs every minute while the app is active. Failures wait for their next turn unless the user asks.
    func reconcile(retryFailures: Bool = false) {
        guard sync.enabled, LibraryChangeJournal.cloudKitConfigured else {
            operation?.cancel(); download?.task.cancel(); pendingPacks = []
            return
        }
        if scope != LibraryChangeJournal.scope || retryFailures { states = [:] }
        scope = LibraryChangeJournal.scope
        if let download, !sync.desiredPacks.contains(where: { $0.id == download.packID }) { download.task.cancel() }
        (activity.session as? ImportModel)?.cancelIfImporting(packIDs: sync.deletedPackIDs)
        needsAnotherPass = true
        guard operation == nil else { return }
        operation = Task {
            while needsAnotherPass, !Task.isCancelled {
                needsAnotherPass = false
                do { try await applyDesired() }
                catch is CancellationError {}
                catch { DownloadDiagnostics.shared.record("iCloud 팩 반영 실패 · " + error.localizedDescription) }
            }
            operation = nil
            if needsAnotherPass { reconcile() }
        }
    }

    private func applyDesired() async throws {
        guard let writer = LibraryWriter.shared else { throw LibraryError.unavailable }
        // A deletion cancels a matching import first. Work the user started keeps priority.
        while activity.isBusy { try await Task.sleep(for: .milliseconds(250)) }
        let library = try await librarySnapshot()
        for pack in library.references where sync.deletedPackIDs.contains(pack.id) {
            try await writer.delete(id: pack.id, syncOrigin: true)
            activity.libraryChanged()
        }
        let complete = Set(library.packs.filter { $0.missingCount == 0 || !FileManager.default.fileExists(atPath: downloadRoot($0.id).path) }.map(\.id))
        let missing = sync.desiredPacks.filter { !complete.contains($0.id) }
        for pack in missing where states[pack.id] == nil { states[pack.id] = await initialState(of: pack) }
        pendingPacks = missing.map { SyncDownloadItem(id: $0.id, title: $0.title, state: states[$0.id] ?? .waiting) }

        for pack in missing {
            try Task.checkCancellation()
            guard sync.enabled, sync.desiredPacks.contains(where: { $0.id == pack.id }) else { continue }
            var isRetry = false
            if case .failed(_, let date) = states[pack.id] {
                guard date <= Date() else { continue }
                isRetry = true
            }
            guard let lease = activity.begin(.syncing) else { needsAnotherPass = true; break }
            await install(pack, writer: writer, isRetry: isRetry)
            lease.end()
            // The pack may have been deleted on another device during the download.
            if sync.deletedPackIDs.contains(pack.id) {
                try await writer.delete(id: pack.id, syncOrigin: true)
                activity.libraryChanged()
            }
        }

        // The references include packs that cannot be read, which an order has to list as well.
        let current = try await librarySnapshot().references.map(\.id)
        let desired = sync.desiredPacks.map(\.id)
        let order = desired.filter { current.contains($0) } + current.filter { !desired.contains($0) }
        if current != order {
            try await writer.reorder(ids: order, syncOrigin: true)
            activity.libraryChanged()
        }
    }

    private func install(_ pack: SyncedPack, writer: LibraryWriter, isRetry: Bool) async {
        await GalleryPreviewStore.shared.cancelForForegroundWork()
        let title = "\(pack.title) 설치"
        var stopped = false
        let background = await BackgroundWork.shared.begin(kind: isRetry ? .automaticRetry : .download, title: title) {
            stopped = true
            self.download?.task.cancel()
        }
        let root = downloadRoot(pack.id)
        let task = Task {
            let client = WorkerClient(configuration: .production)
            let remote = try await client.pack(name: pack.telegramName, policy: .background)
            return try await ImportCoordinator(writer: writer, root: root, syncOrigin: true).install(remote, client: client) { progress in
                await self.report(progress, packID: pack.id, background: background)
            }
        }
        download = (pack.id, task)
        // The stop button works only once, and it is there while the system still decides about background time.
        if stopped { task.cancel() }
        var success = false
        do {
            let result = try await task.value
            activity.libraryChanged()
            success = result.failed == 0
            if success {
                // An existing directory marks a pack that sync still has to complete.
                try? FileManager.default.removeItem(at: root)
                states[pack.id] = nil
                pendingPacks.removeAll { $0.id == pack.id }
            } else { setState(await incompleteState(of: pack, retriesAt: Date() + Self.retryInterval), packID: pack.id) }
        } catch is CancellationError {
            setState(.failed("중단했어요", retriesAt: .distantFuture), packID: pack.id)
        } catch {
            setState(.failed(error.localizedDescription, retriesAt: Self.isTemporary(error) ? Date() + Self.retryInterval : .distantFuture), packID: pack.id)
        }
        download = nil
        BackgroundWork.shared.end(id: background, success: success, cancelled: task.isCancelled)
    }

    private func report(_ progress: ImportProgress, packID: String, background: String?) {
        setState(.downloading(progress), packID: packID)
        BackgroundWork.shared.report(id: background, completed: Int64(progress.installedCount), total: Int64(progress.total),
                                     subtitle: "\(progress.installedCount)/\(progress.total)개")
    }

    private func setState(_ state: SyncDownloadItem.State, packID: String) {
        states[packID] = state
        if let index = pendingPacks.firstIndex(where: { $0.id == packID }) { pendingPacks[index].state = state }
    }

    /// After a launch, a pack with failures continues as an automatic retry, or not at all when nothing can come of it.
    private func initialState(of pack: SyncedPack) async -> SyncDownloadItem.State {
        guard FileManager.default.fileExists(atPath: downloadRoot(pack.id).path),
              await !ImportFailureStore.shared.load(name: pack.telegramName).isEmpty else { return .waiting }
        return await incompleteState(of: pack, retriesAt: Date())
    }

    private func incompleteState(of pack: SyncedPack, retriesAt date: Date) async -> SyncDownloadItem.State {
        let failures = await ImportFailureStore.shared.load(name: pack.telegramName)
        return .failed("스티커 \(failures.count)개를 받지 못했어요", retriesAt: failures.contains(where: \.isRecoverable) ? date : .distantFuture)
    }

    private static func isTemporary(_ error: Error) -> Bool {
        switch error {
        case StickerImportError.network, StickerImportError.importInProgress, StickerImportError.server(_, retryable: true, _): true
        default: false
        }
    }

    private func librarySnapshot() async throws -> LibrarySnapshot {
        try await LibrarySnapshotLoader.shared.loadShared().snapshot
    }

    private func downloadRoot(_ id: String) -> URL {
        LibraryChangeJournal.root.appendingPathComponent("Downloads/" + LibraryChangeJournal.scope + "/" + id, isDirectory: true)
    }
}
