import SwiftUI

/// One import, from choosing packs to the result. A single pack is a run with one item.
@MainActor @Observable
final class ImportModel: Identifiable, LibrarySession {
    enum Stage { case editing, running, finished }

    let id = UUID()
    let mode: ImportMode
    /// Shows one pack with its stickers instead of a list of links.
    let isSinglePack: Bool
    private(set) var items: [ImportItem] = []
    private(set) var stage = Stage.editing
    private(set) var notice: ImportNotice?
    private(set) var isStopping = false
    var client: WorkerClient?
    /// What the link field holds and nobody has added yet.
    var entry = ""

    @ObservationIgnored private let writer: LibraryWriter?
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let drafts: ImportDraftStore
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var backgroundID: String?
    /// The packs of the current run. A retry leaves out the others in the list, which may still be looked up meanwhile.
    @ObservationIgnored private var running: Set<String> = []
    /// Versions the user reviewed before pressing update; the run installs exactly these.
    @ObservationIgnored private var approved: [String: RemotePack] = [:]
    private var activity: LibraryActivity { .shared }

    init(mode: ImportMode = .install, singlePack: ImportItem? = nil, writer: LibraryWriter? = nil, root: URL = ImportJobCache.defaultRoot) {
        self.mode = mode
        isSinglePack = singlePack != nil
        if let singlePack { items = [singlePack] }
        self.writer = writer ?? LibraryWriter.shared
        self.root = root
        drafts = ImportDraftStore(root: root)
    }

    var busy: Bool { stage == .running }
    var pending: [ImportItem] { items.filter { !$0.phase.isComplete && !$0.phase.isUnavailable } }
    var hasFailures: Bool { failedCount > 0 }
    var failedCount: Int { items.reduce(0) { $0 + ($1.phase.isFailure ? max(1, $1.progress?.failed ?? 0) : $1.progress?.failed ?? 0) } }
    /// Each pack counts equally, so the bar never moves back when another pack's size becomes known.
    var fraction: Double { items.isEmpty ? 0 : items.reduce(0) { $0 + $1.fraction } / Double(items.count) }
    var summary: String {
        if items.count == 1, let progress = items[0].progress { return "\(progress.installedCount)/\(progress.total)개" }
        let done = items.filter(\.phase.isComplete).count
        return items.count == 1 ? items[0].phase.text : "\(items.count)팩 중 \(done)팩 완료"
    }

    func show(_ notice: ImportNotice) { self.notice = notice }

    // MARK: Choosing packs

    /// Connects to the service. Only the plain add screen restores links that did not finish.
    func prepare(restoringDraft: Bool = false) async {
        guard client == nil else { return }
        let client = WorkerClient.standard()
        self.client = client
        guard restoringDraft, let draft = try? await drafts.load(for: client.configuration.origin) else { return }
        let names = await Self.unfinished(draft.installLinks)
        guard !names.isEmpty, items.isEmpty else { return }
        add(names: names)
        notice = ImportNotice(text: "지난번에 다 받지 못한 팩을 불러왔어요.")
    }

    /// Stores the links that were not started, for the next time the add screen opens. A run stores its own,
    /// but the list can hold others beside it, and the field another one.
    func keepLinks() async {
        guard mode == .install, !isSinglePack else { return }
        let typed = Self.items(Self.packNames(in: Self.links(in: entry)))
        let waiting = (pending.filter { !running.contains($0.name) } + typed).filter(\.isWorthOffering).map(\.link)
        // Not every link has been looked up. One of a pack that is installed would come back once that pack is deleted.
        let links = await Self.unfinished(waiting).map(StickerLink.address)
        try? await drafts.keep(links, origin: (client ?? .standard()).configuration.origin)
    }

    /// People type and copy links without the scheme, and the field's own example has none.
    private static func links(in text: String) -> [String] { PackLinkList.split(text).map { $0.contains("://") ? $0 : "https://" + $0 } }
    private static func packNames(in links: [String]) -> [String] { links.compactMap { try? StickerLink.parse($0) } }
    private static func items(_ names: [String]) -> [ImportItem] {
        names.map { $0.lowercased() }.filter(StickerLink.validName).map { ImportItem(name: $0) }
    }

    /// Accepts one link, several links or a whole message with links in it.
    @discardableResult func add(text: String) -> Bool {
        let words = Self.links(in: text), names = Self.packNames(in: words)
        guard !names.isEmpty else {
            notice = ImportNotice(text: "텔레그램 스티커 팩 링크가 아니에요. t.me/addstickers/ 로 시작하는 링크를 붙여넣으세요.", isError: true)
            return false
        }
        add(names: names)
        let unusable = words.filter { $0.contains("://t.me/") || $0.contains("://telegram.me/") }.count - names.count
        if unusable > 0 { notice = ImportNotice(text: "스티커 팩이 아닌 링크 \(unusable)개는 뺐어요.") }
        return true
    }

    func add(names: [String], lookingUp: Bool = true) {
        guard !busy else { return }
        notice = nil
        add(Self.items(names), lookingUp: lookingUp)
    }

    func add(_ added: [ImportItem], lookingUp: Bool = false) {
        guard !busy else { return }
        if stage == .finished { items.removeAll { $0.phase.isComplete }; stage = .editing }
        let known = Set(items.map(\.name))
        var seen = known
        let new = added.filter { seen.insert($0.name).inserted }
        items += new
        // Every lookup spends the per-minute request budget that the installation needs.
        guard lookingUp else { return }
        for item in new.prefix(max(0, 6 - known.count)) { Task { await lookUp(item.name) } }
    }

    func remove(_ ids: Set<String>) {
        guard !busy else { return }
        let links = Set(items.filter { ids.contains($0.id) }.map(\.link))
        items.removeAll { ids.contains($0.id) }
        guard mode == .install, let origin = client?.configuration.origin else { return }
        Task { try? await drafts.discard(links, origin: origin) }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !busy else { return }
        items.move(fromOffsets: source, toOffset: destination)
    }

    /// Reads a pack's contents for display. It changes nothing, so it does not wait for other work.
    func lookUp(_ name: String) async {
        guard !busy, let client, let item = item(name), !item.phase.isActive, item.pack == nil else { return }
        update(name) { $0.phase = .lookingUp }
        do {
            let remote = try await client.pack(name: name)
            let installed = mode == .install ? try? await writer?.pack(id: StickerLink.libraryID(name)) : nil
            // Failures of a pack that is complete belong to an update or restore that kept the old files.
            let failures = (installed?.missingCount ?? 0) > 0 ? await ImportFailureStore.shared.load(name: name) : []
            guard !running.contains(name) else { return }
            update(name) {
                $0.pack = remote; $0.title = remote.title
                $0.failures = failures
                if remote.installableStickers.isEmpty { $0.phase = .unavailable("마스크·이모지 팩은 설치할 수 없어요.") }
                else if let installed { $0.phase = installed.missingCount > 0 ? .partial(missing: installed.missingCount) : .alreadyInstalled }
                else { $0.phase = .ready }
            }
        } catch {
            guard !running.contains(name) else { return }
            update(name) { $0.phase = error is CancellationError ? .idle : ImportPhase(failure: error) }
        }
    }

    // MARK: Running

    static func beginUpdates(_ entries: [PackUpdateEntry]) async -> ImportModel? {
        guard !entries.isEmpty else { return nil }
        let model = ImportModel(mode: .update)
        await model.prepare()
        model.items = entries.map { ImportItem(name: $0.remote.name, pack: $0.remote) }
        model.approved = Dictionary(uniqueKeysWithValues: entries.map { ($0.remote.name, $0.remote) })
        return model.start() ? model : nil
    }

    /// `stickerIDs` limits a retry to the packs that failed to get those stickers.
    @discardableResult func start(stickerIDs: Set<String>? = nil) -> Bool {
        guard !busy, let client, let writer else { return false }
        let names = pending.filter { item in
            stickerIDs.map { ids in item.failures.contains { ids.contains($0.id) } } ?? true
        }.map(\.name)
        guard !names.isEmpty else { return false }
        guard let lease = activity.begin(.session(self)) else {
            notice = ImportNotice(text: "진행 중인 작업이 끝나면 다시 시도해 주세요.", isError: true)
            return false
        }
        stage = .running; notice = nil; running = Set(names)
        for name in names { update(name) { $0.phase = .waiting; $0.progress = nil } }
        operation = Task {
            await DownloadDiagnostics.shared.run(title: "\(Self.title(mode, pack: nil)) · \(names.count == 1 ? names[0] : "\(names.count)팩")") {
                await run(names, client: client, writer: writer, stickerIDs: stickerIDs)
            }
            lease.end()
            activity.libraryChanged()
        }
        return true
    }

    func cancel() {
        guard busy else { return }
        isStopping = true
        operation?.cancel()
    }

    /// A pack deleted on another device must not come back from this download.
    func cancelIfImporting(packIDs: Set<String>) {
        if busy, items.contains(where: { packIDs.contains($0.libraryID) }) { cancel() }
    }

    /// Only downloads interrupted by the process ending are resumed. A cancelled or
    /// finished batch waits for the user.
    static func resumeInterrupted() async {
        guard let draft = try? await ImportDraftStore(root: ImportJobCache.defaultRoot).load(for: WorkerConfiguration.production.origin),
              draft.stopped != true else { return }
        let model = ImportModel(mode: draft.mode)
        await model.prepare()
        let names = draft.mode == .install ? await unfinished(draft.links) : draft.links.compactMap { try? StickerLink.parse($0) }
        model.items = names.map { ImportItem(name: $0) }
        model.start()
    }

    private static func title(_ mode: ImportMode, pack: String?) -> String {
        let pack = pack ?? "스티커 팩"
        return switch mode {
        case .install: "\(pack) 설치"
        case .update: "\(pack) 업데이트"
        case .restore: "\(pack) 원본 복원"
        }
    }

    private func run(_ names: [String], client: WorkerClient, writer: LibraryWriter, stickerIDs: Set<String>?) async {
        await GalleryPreviewStore.shared.cancelForForegroundWork()
        let kind: BackgroundWork.Kind = mode == .install ? .download : mode == .update ? .update : .restoreOriginal
        let title = Self.title(mode, pack: names.count == 1 ? item(names[0])?.title : nil)
        // Stopped before it began: the rest only cleans up, and the system need not grant time for that.
        if !Task.isCancelled {
            backgroundID = await BackgroundWork.shared.begin(kind: kind, title: title, work: .session(self)) { [weak self] in self?.cancel() }
        }
        report()
        let origin = client.configuration.origin
        let known = await Self.installedNames()
        var downloaded = Set<String>()
        do {
            try await drafts.begin(names.map(StickerLink.address), mode: mode, origin: origin)
            let batch = try await ImportBatch.begin(names: names, root: root, writer: writer)
            do {
                try await withThrowingTaskGroup(of: Set<String>.self) { group in
                    for name in names {
                        group.addTask { @MainActor in
                            try await self.process(name, client: client, coordinator: batch.coordinator(for: name), stickerIDs: stickerIDs)
                        }
                    }
                    for try await stickers in group { downloaded.formUnion(stickers) }
                }
                await batch.end(finished: finishedNames(of: names))
            } catch {
                // The task group has joined all children before the batch directory is released.
                await batch.end(finished: finishedNames(of: names))
                throw error
            }
        } catch {
            for name in names { update(name) { if $0.phase.isActive { $0.phase = .stopped } } }
            if !(error is CancellationError) { notice = ImportNotice(text: error.localizedDescription, isError: true) }
        }
        // Packs the user already arranged keep their place; only new ones take the order of this list.
        if mode == .install { try? await writer.orderImported(ids: names.filter { !known.contains($0) }.map(StickerLink.libraryID)) }
        // Stopping a run that has already finished every pack changes nothing.
        await finish(origin: origin, cancelled: Task.isCancelled && pending.contains { running.contains($0.name) }, downloaded: downloaded)
    }

    private func process(_ name: String, client: WorkerClient, coordinator: ImportCoordinator, stickerIDs: Set<String>?) async throws -> Set<String> {
        do {
            let existing = try await coordinator.installedPack(named: name)
            if mode == .install, let existing, existing.missingCount == 0 {
                update(name) { $0.title = existing.title; $0.phase = .alreadyInstalled }
                report()
                return []
            }
            update(name) { $0.phase = .lookingUp }
            let remote = try await contents(of: name, client: client)
            try Task.checkCancellation()
            update(name) { $0.pack = remote; $0.title = remote.title; $0.phase = .waiting }
            if items.count == 1 { BackgroundWork.shared.rename(id: backgroundID, title: Self.title(mode, pack: remote.title)) }
            let updates = PackUpdateService.shared
            let packID = StickerLink.libraryID(name)
            let removedIDs = mode == .update ? await updates.removedStickerIDs(in: packID) : []
            if mode == .update, let existing, existing.missingCount == 0,
               !PackUpdateDifference(installed: existing, remote: remote, removedIDs: removedIDs).hasChanges {
                update(name) { $0.phase = .unchanged }
                report()
                return []
            }
            let result = try await coordinator.install(remote, client: client, mode: mode, onlyIDs: stickerIDs, removedIDs: removedIDs,
                expectedRevision: mode == .update ? existing?.revision : nil) { value in
                await self.progress(name, value)
            }
            let failures = await ImportFailureStore.shared.load(name: name)
            update(name) {
                $0.progress = ImportProgress(completed: result.installed, total: result.total, failed: result.failed, applied: true)
                $0.failures = failures
                $0.phase = result.failed > 0 ? .partial(missing: result.failed)
                    : mode == .install ? .installed : mode == .update ? .updated : .restored
            }
            if existing == nil || mode == .restore { await updates.forgetRemovedStickers(in: packID) }
            if let current = try? await coordinator.installedPack(named: name) {
                await updates.didInstall(remote: remote, installed: current)
            }
            activity.libraryChanged()
            report()
            return result.downloadedStickerIDs
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            // Without progress nothing was downloaded, and the saved failures describe an earlier run.
            let failures = item(name)?.progress == nil ? [] : await ImportFailureStore.shared.load(name: name)
            update(name) { $0.failures = failures; $0.phase = ImportPhase(failure: error) }
            DownloadDiagnostics.shared.record("FAIL pack=\(name) " + DownloadDiagnostics.errorDetails(error))
            report()
            return []
        }
    }

    private func contents(of name: String, client: WorkerClient) async throws -> RemotePack {
        if let reviewed = approved[name] { return reviewed }
        if mode == .install, let shown = item(name)?.pack { return shown }
        return try await client.pack(name: name, refresh: mode != .install, policy: .background)
    }

    private func progress(_ name: String, _ value: ImportProgress) {
        update(name) {
            $0.progress = value
            $0.phase = value.completed + value.failed >= value.total ? .applying : .downloading
        }
        report()
    }

    private func finish(origin: URL, cancelled: Bool, downloaded: Set<String>) async {
        let packs = items.filter { running.contains($0.name) }
        let unfinished = packs.filter { !$0.phase.isComplete }
        let succeeded = unfinished.isEmpty
        // The pack page still offers a retry for the others.
        try? await drafts.finish(remaining: unfinished.filter(\.isWorthOffering).map(\.link), mode: mode, origin: origin)
        stage = .finished
        if cancelled {
            let reason = BackgroundWork.shared.wasEndedBySystem(backgroundID) ? "앱 밖에서 작업이 중단됐어요." : "중단했어요."
            notice = ImportNotice(text: reason + " 다시 시작하면 받아 둔 스티커부터 이어서 진행해요.")
        }
        if mode != .restore, !downloaded.isEmpty {
            activity.optimizationSuggestion = OptimizationRequest(stickerIDs: downloaded)
        }
        report(finalized: succeeded)
        let detail = !succeeded ? "\(unfinished.count)팩을 끝내지 못했어요. 앱에서 다시 시도할 수 있어요."
            : packs.count == 1 ? "\(packs[0].title) \(packs[0].phase.text)" : "\(packs.count)팩을 모두 마쳤어요."
        BackgroundWork.shared.end(id: backgroundID, success: succeeded, detail: detail, cancelled: cancelled)
        backgroundID = nil; running = []; isStopping = false
    }

    private func report(finalized: Bool = false) {
        BackgroundWork.shared.report(id: backgroundID, completed: Int64(fraction * 1_000), total: 1_000,
            subtitle: summary, finalized: finalized)
    }

    // MARK: Helpers

    private func item(_ name: String) -> ImportItem? { items.first { $0.name == name } }
    private func update(_ name: String, _ change: (inout ImportItem) -> Void) {
        if let index = items.firstIndex(where: { $0.name == name }) { change(&items[index]) }
    }
    private func finishedNames(of names: [String]) -> [String] { names.filter { item($0)?.phase.isComplete == true } }

    private static func snapshot() async -> [PackManifestV1] {
        (try? await LibrarySnapshotLoader.shared.loadShared().snapshot.packs) ?? []
    }
    private static func installedNames() async -> Set<String> { Set(await snapshot().compactMap(\.telegramName)) }
    private static func unfinished(_ links: [String]) async -> [String] {
        let complete = Set(await snapshot().filter { $0.missingCount == 0 }.compactMap(\.telegramName))
        return links.compactMap { try? StickerLink.parse($0) }.filter { !complete.contains($0) }
    }
}
