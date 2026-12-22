import Foundation
import Observation

/// Shrinks installed stickers and applies the result at once.
@MainActor @Observable
final class OptimizationSession: Identifiable, LibrarySession {
    enum State {
        case running
        case finished(StorageOptimizationResult)
        case failed(String)
    }
    let id = UUID()
    let request: OptimizationRequest
    private(set) var state = State.failed("")
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var isStopping = false
    /// Telegram packs in this session, for going back to the originals.
    private(set) var packs: [PackManifestV1] = []
    @ObservationIgnored private var operation: Task<Void, Never>?
    var hasFailures: Bool { false }
    var isRunning: Bool { if case .running = state { true } else { false } }
    var fraction: Double { total > 0 ? Double(completed) / Double(total) : 0 }

    init(request: OptimizationRequest) { self.request = request }

    func start() {
        guard !isRunning else { return }
        guard let lease = LibraryActivity.shared.begin(.session(self)) else {
            state = .failed("다른 작업이 끝나면 다시 시도해 주세요.")
            return
        }
        state = .running; completed = 0; total = 0
        operation = Task {
            await DownloadDiagnostics.shared.run(title: "용량 최적화") { await run() }
            lease.end()
            LibraryActivity.shared.libraryChanged()
        }
    }

    func cancel() {
        guard isRunning else { return }
        isStopping = true
        operation?.cancel()
    }

    private func run() async {
        await GalleryPreviewStore.shared.cancelForForegroundWork()
        // Stopped before it began: the system need not grant time for work that will not happen.
        let background = Task.isCancelled ? nil
            : await BackgroundWork.shared.begin(kind: .optimizationApply, title: "용량 최적화", work: .session(self)) { [weak self] in self?.cancel() }
        do {
            try Task.checkCancellation()
            guard let writer = LibraryWriter.shared else { throw LibraryError.unavailable }
            packs = await telegramPacks()
            let (updates, progress) = AsyncStream.makeStream(of: (Int, Int).self, bufferingPolicy: .bufferingNewest(1))
            let display = Task {
                for await (done, total) in updates {
                    completed = done; self.total = total
                    BackgroundWork.shared.report(id: background, completed: Int64(done), total: Int64(max(1, total)), subtitle: "\(done)/\(total)개")
                }
            }
            defer { progress.finish(); display.cancel() }
            let result = try await ImportJobCache.shared.optimize(root: ImportJobCache.defaultRoot, writer: writer,
                packIDs: request.packIDs, stickerIDs: request.stickerIDs) { progress.yield(($0, $1)) }
            state = .finished(result)
        } catch {
            state = .failed(error is CancellationError ? "중단했어요. 끝난 팩은 줄어든 상태로, 나머지는 그대로 남아 있어요." : error.localizedDescription)
        }
        let success = if case .finished(let result) = state { result.failures.isEmpty } else { false }
        BackgroundWork.shared.end(id: background, success: success, detail: summary, cancelled: Task.isCancelled,
            notificationInfo: ["optimizationSession": id.uuidString])
        isStopping = false
    }

    var summary: String {
        switch state {
        case .running: "\(completed)/\(total)개"
        case .finished(let result) where result.isTotalFailure: "스티커를 줄이지 못했어요."
        case .finished(let result) where result.saved > 0: "\(result.saved.formatted(.byteCount(style: .file)))를 줄였어요."
        case .finished: "더 줄일 수 있는 스티커가 없어요."
        case .failed(let reason): reason
        }
    }

    private func telegramPacks() async -> [PackManifestV1] {
        let packs = (try? await LibrarySnapshotLoader.shared.loadShared().snapshot.packs) ?? []
        return packs.filter { pack in
            guard pack.telegramName != nil else { return false }
            if let ids = request.packIDs { return ids.contains(pack.id) }
            if let ids = request.stickerIDs { return pack.stickers.contains { ids.contains(pack.id + "." + $0.id) } }
            return true
        }
    }
}
