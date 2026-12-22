import Foundation
import Observation

/// App-only metadata checks. No installed files are validated, converted or published here.
@MainActor @Observable
final class PackUpdateService {
    static let shared = PackUpdateService()
    private(set) var entries: [String: PackUpdateEntry] = [:]
    private(set) var errors: [String: String] = [:]

    private struct Scan { let ids: Set<String>; let task: Task<Void, Never>; var notify: Bool; var done = 0 }
    private var scans: [UUID: Scan] = [:]
    @ObservationIgnored private var requests: [String: Task<RemotePack, Error>] = [:]
    @ObservationIgnored private lazy var client = WorkerClient.standard()
    @ObservationIgnored private var installedPacks: [String: PackManifestV1] = [:]
    @ObservationIgnored private var removedIDs: [String: Set<String>] = [:]
    @ObservationIgnored private var resetting = false
    @ObservationIgnored private let cache = PackUpdateCache()
    @ObservationIgnored private let removedStickers = RemovedStickerStore()

    var isChecking: Bool { !scans.isEmpty }
    /// Nil while nothing is being checked.
    var status: String? {
        guard isChecking else { return nil }
        let (done, total) = scans.values.reduce((0, 0)) { ($0.0 + $1.done, $0.1 + $1.ids.count) }
        return Self.progressText(done, total)
    }

    // MARK: Following the library

    /// Shows the results of the last check again.
    func restore(packs: [PackManifestV1]) async {
        reconcile(packs: packs)
        removedIDs = await removedStickers.all()
        let saved = await cache.load(names: packs.compactMap(\.telegramName))
        guard !resetting else { return }
        for record in saved {
            // A check may have finished, or the pack may have been deleted, during the read.
            guard let pack = installedPacks[StickerLink.libraryID(record.remote.name)], entries[pack.id] == nil else { continue }
            entries[pack.id] = entry(pack, remote: record.remote, checkedAt: record.checkedAt)
        }
    }

    func reconcile(packs: [PackManifestV1]) {
        installedPacks = Dictionary(uniqueKeysWithValues: packs.map { ($0.id, $0) })
        entries = entries.compactMapValues { old in
            guard let pack = installedPacks[old.id], pack.telegramName == old.remote.name else { return nil }
            return pack.revision == old.installed.revision ? old : entry(pack, remote: old.remote, checkedAt: old.checkedAt)
        }
        errors = errors.filter { installedPacks[$0.key] != nil }
        if removedIDs.keys.contains(where: { installedPacks[$0] == nil }) { Task { await forgetDeletedPacks() } }
    }

    /// Imports and restores may fetch newer metadata without opening the review screen.
    /// Keep a newer check if an older, already reviewed version was applied meanwhile.
    func didInstall(remote: RemotePack, installed: PackManifestV1) async {
        installedPacks[installed.id] = installed
        errors[installed.id] = nil
        let fetchedAt = remote.fetchedAt.map(Date.init(timeIntervalSince1970:)) ?? .distantPast
        if let newer = entries[installed.id], newer.checkedAt > fetchedAt {
            entries[installed.id] = entry(installed, remote: newer.remote, checkedAt: newer.checkedAt)
        } else {
            entries[installed.id] = remote.refreshed == true ? entry(installed, remote: remote, checkedAt: fetchedAt) : nil
        }
        await save(entries[installed.id], name: remote.name)
    }

    // MARK: Stickers the user deleted

    func removedStickerIDs(in packID: String) async -> Set<String> { await removedStickers.all()[packID] ?? [] }

    /// Call after publishing. What disappeared since the last known version is what the user deleted.
    func didDeleteStickers(_ deleted: Set<String>, packID: String, telegramName: String?) async {
        guard telegramName != nil, let after = try? await LibraryWriter.shared?.pack(id: packID) else { return }
        await changeRemovedStickers { try await $0.add(deleted, packID: packID) }
        installedPacks[packID] = after
        if let old = entries[packID] { entries[packID] = entry(after, remote: old.remote, checkedAt: old.checkedAt) }
    }

    /// The pack has every sticker of the original again.
    func forgetRemovedStickers(in packID: String) async {
        await changeRemovedStickers { try await $0.forget(packIDs: [packID]) }
    }

    private func forgetDeletedPacks() async {
        await changeRemovedStickers { try await $0.forgetPacks(missingFrom: LibraryReader.shared()) }
    }

    private func changeRemovedStickers(_ change: (RemovedStickerStore) async throws -> Void) async {
        do { try await change(removedStickers) }
        catch { DownloadDiagnostics.shared.record("삭제한 스티커 기록 저장 실패 · " + error.localizedDescription) }
        removedIDs = await removedStickers.all()
    }

    // MARK: Checking

    /// The work continues when the screen that asked for it disappears.
    func check(packs: [PackManifestV1], notify: Bool = false) async {
        let candidates = packs.filter { $0.telegramName != nil }
        guard !resetting, !candidates.isEmpty else { return }
        let ids = Set(candidates.map(\.id))
        if let running = scans.first(where: { $0.value.ids == ids && !$0.value.task.isCancelled }) {
            if notify { scans[running.key]?.notify = true }
            await running.value.task.value
            return
        }
        let id = UUID()
        let task = Task {
            await DownloadDiagnostics.shared.run(title: "스티커 팩 업데이트 확인") { await scan(candidates, id: id) }
            scans[id] = nil
        }
        scans[id] = Scan(ids: ids, task: task, notify: notify)
        await task.value
    }

    func cancel() {
        for scan in scans.values { scan.task.cancel() }
        for request in requests.values { request.cancel() }
    }

    func reset() async throws {
        resetting = true
        defer { resetting = false }
        cancel()
        for scan in scans.values { await scan.task.value }
        requests = [:]; entries = [:]; errors = [:]; installedPacks = [:]; removedIDs = [:]
        try await removedStickers.forget(packIDs: Set(removedStickers.all().keys))
        try await cache.clear()
    }

    private func scan(_ packs: [PackManifestV1], id: UUID) async {
        let background = await BackgroundWork.shared.begin(kind: .updateCheck, title: "스티커 팩 업데이트 확인") { self.cancel() }
        removedIDs = await removedStickers.all()
        var answers: [Answer] = []
        await withTaskGroup(of: Answer?.self) { group in
            for pack in packs { group.addTask { await self.check(pack) } }
            for await answer in group {
                if let answer { answers.append(answer) }
                scans[id]?.done += 1
                let done = scans[id]?.done ?? 0
                BackgroundWork.shared.report(id: background, completed: Int64(done), total: Int64(packs.count),
                                             subtitle: Self.progressText(done, packs.count))
            }
        }
        publish(answers)
        let failed = packs.filter { errors[$0.id] != nil }.count
        let available = packs.filter { errors[$0.id] == nil && entries[$0.id]?.difference.hasChanges == true }.count
        var result = available > 0 ? "업데이트할 팩이 \(available)개 있어요." : "업데이트할 내용이 없어요."
        if failed > 0 { result = (available > 0 ? result + " " : "") + "\(failed)팩은 확인하지 못했어요." }
        if scans[id]?.notify == true, available > 0, !Task.isCancelled {
            await WorkNotifications.shared.requestAuthorizationIfNeeded()
            await WorkNotifications.shared.deliver(title: "스티커 팩 업데이트", body: "업데이트할 팩이 \(available)개 있어요.",
                                                   identifier: "packUpdates", userInfo: ["packUpdates": "true"])
        }
        BackgroundWork.shared.end(id: background, success: failed == 0, detail: Task.isCancelled ? "업데이트 확인을 중단했어요." : result,
                                  cancelled: Task.isCancelled)
    }

    private enum Answer { case found(PackUpdateEntry), failed(packID: String, reason: String) }

    /// All answers of a scan at once. Shown one by one, they would keep moving the lists that show them.
    private func publish(_ answers: [Answer]) {
        for answer in answers {
            switch answer {
            // The pack may have been deleted, or updated from a newer version, since it was checked.
            case .failed(let packID, let reason): if installedPacks[packID] != nil { errors[packID] = reason }
            case .found(let found):
                errors[found.id] = nil
                guard let installed = installedPacks[found.id],
                      entries[found.id].map({ $0.checkedAt <= found.checkedAt }) ?? true else { continue }
                entries[found.id] = entry(installed, remote: found.remote, checkedAt: found.checkedAt)
            }
        }
    }

    private func check(_ pack: PackManifestV1) async -> Answer? {
        guard let name = pack.telegramName else { return nil }
        // Scans of different selections may overlap; one lookup serves both.
        let running = requests[name].flatMap { $0.isCancelled ? nil : $0 }
        let request = running ?? Task { try await client.pack(name: name, refresh: true, policy: .background) }
        requests[name] = request
        defer { if requests[name] == request { requests[name] = nil } }
        do {
            let remote = try await request.value
            try Task.checkCancellation()
            guard remote.stickerType == "regular" else { throw StickerImportError.noStaticStickers }
            // The pack may have been deleted during the request.
            guard let installed = installedPacks[pack.id] else { return nil }
            let found = entry(installed, remote: remote, checkedAt: remote.fetchedAt.map(Date.init(timeIntervalSince1970:)) ?? Date())
            await save(found, name: name)
            return .found(found)
        } catch {
            guard !(error is CancellationError), !Task.isCancelled else { return nil }
            DownloadDiagnostics.shared.record("업데이트 조회 실패 · \(name) · " + error.localizedDescription)
            return .failed(packID: pack.id, reason: error.localizedDescription)
        }
    }

    private func entry(_ installed: PackManifestV1, remote: RemotePack, checkedAt: Date) -> PackUpdateEntry {
        PackUpdateEntry(installed: installed, remote: remote, checkedAt: checkedAt, removedIDs: removedIDs[installed.id] ?? [])
    }

    private func save(_ entry: PackUpdateEntry?, name: String) async {
        do {
            if let entry { try await cache.save(.init(remote: entry.remote, checkedAt: entry.checkedAt)) }
            else { try await cache.remove(name: name) }
        } catch { DownloadDiagnostics.shared.record("업데이트 조회 결과 저장 실패 · " + error.localizedDescription) }
    }

    private static func progressText(_ done: Int, _ total: Int) -> String { "업데이트 확인 \(done)/\(total)팩" }
}
