import Foundation
import Observation
import UIKit

/// The download log: what each operation did, for the log screen and for bug reports.
@MainActor @Observable
final class DownloadDiagnostics {
    static let shared = DownloadDiagnostics()
    private static let maximumOperations = 40
    private static let entriesPerOperation = 3_000
    private static let trimmedAtOnce = 300
    private static let saveInterval = Duration.seconds(30)

    private(set) var entries: [DownloadLogEntry] = []
    private(set) var operations: [DownloadLogOperation] = []
    @ObservationIgnored private let files = DownloadLogFiles()
    @ObservationIgnored private var entryCounts: [UUID: Int] = [:]
    /// Operations whose file is out of date.
    @ObservationIgnored private var changed = Set<UUID>()
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var clearedBeforeRestoring = false

    private init() {
        Task { await restore() }
        Task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification).map({ _ in () }) { save() }
        }
    }

    private func restore() async {
        let loaded = await files.load()
        guard !clearedBeforeRestoring else { return }
        // Work that started meanwhile may already have a file of its own.
        let current = Set(operations.map(\.id))
        let saved = loaded.filter { !current.contains($0.operation.id) }
        operations = saved.map(\.operation) + operations
        entries = saved.flatMap(\.entries) + entries
        for record in saved { entryCounts[record.operation.id, default: 0] += record.entries.count }
        for index in operations.indices.prefix(saved.count) where operations[index].state == .running {
            operations[index].ended = Date()
            operations[index].state = .interrupted
            changed.insert(operations[index].id)
        }
        trim()
        save()
    }

    // MARK: Recording

    func run(title: String, body: @MainActor () async -> Void) async {
        let operation = DownloadLogOperation(title: Self.redact(title))
        operations.append(operation)
        changed.insert(operation.id)
        trim()
        save()
        await DiagnosticContext.$operationID.withValue(operation.id) { await body() }
        // `finish` already recorded the result of work that reports one.
        guard operations.contains(where: { $0.id == operation.id && $0.ended == nil }) else { return }
        let hasIssues = entries.contains { $0.operationID == operation.id && $0.isIssue }
        end(operation.id, state: Task.isCancelled ? .cancelled : hasIssues ? .failed : .finished, summary: nil)
    }

    func finish(success: Bool, summary: String?, cancelled: Bool) {
        guard let id = DiagnosticContext.operationID else { return }
        end(id, state: cancelled ? .cancelled : success ? .finished : .failed, summary: summary)
    }

    private func end(_ id: UUID, state: DownloadLogOperation.State, summary: String?) {
        guard let index = operations.firstIndex(where: { $0.id == id }) else { return }
        operations[index].ended = Date()
        operations[index].state = state
        operations[index].summary = summary.map(Self.redact)
        changed.insert(id)
        save()
    }

    func record(_ detail: String) {
        let detail = Self.redact(detail)
        let id = DiagnosticContext.operationID ?? notes(for: detail)
        entries.append(DownloadLogEntry(detail: detail, operationID: id, packName: DiagnosticContext.packName))
        entryCounts[id, default: 0] += 1
        changed.insert(id)
        // Each operation is bounded by itself; one large pack cannot erase another operation.
        // Trimming in blocks keeps a long download from scanning the whole log for every line.
        if entryCounts[id, default: 0] >= Self.entriesPerOperation + Self.trimmedAtOnce {
            var excess = Self.trimmedAtOnce
            entries.removeAll { entry in
                guard excess > 0, entry.operationID == id else { return false }
                excess -= 1
                return true
            }
            entryCounts[id, default: 0] -= Self.trimmedAtOnce
        }
        guard pendingSave == nil else { return }
        pendingSave = Task {
            try? await Task.sleep(for: Self.saveInterval)
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func notes(for detail: String) -> UUID {
        let title = detail.hasPrefix("GALLERY") ? "갤러리 미리보기·목록" : "서비스·기타 진단"
        if let open = operations.last(where: { $0.title == title && Date().timeIntervalSince($0.started) < 300 }) { return open.id }
        let operation = DownloadLogOperation(title: title, state: .notes)
        operations.append(operation)
        trim()
        return operation.id
    }

    private func trim() {
        let closed = operations.filter { $0.state != .running }
        guard closed.count > Self.maximumOperations else { return }
        let ids = closed.prefix(closed.count - Self.maximumOperations).map(\.id)
        let removed = Set(ids)
        operations.removeAll { removed.contains($0.id) }
        entries.removeAll { $0.operationID.map(removed.contains) == true }
        for id in ids { entryCounts[id] = nil }
        changed.subtract(removed)
        write { await $0.remove(ids) }
    }

    func clear() {
        // Keep active identities so subsequent events still belong to the same work.
        operations.removeAll { $0.state != .running }
        entries.removeAll(); entryCounts.removeAll()
        clearedBeforeRestoring = true
        write { await $0.removeAll() }
        changed = Set(operations.map(\.id))
        save()
    }

    // MARK: Saving

    private func save() {
        pendingSave?.cancel(); pendingSave = nil
        guard !changed.isEmpty else { return }
        let ids = changed
        changed = []
        let lines = Dictionary(grouping: entries.filter { $0.operationID.map(ids.contains) == true }, by: \.operationID)
        let records = operations.filter { ids.contains($0.id) }.map { DownloadLogFiles.Record(operation: $0, entries: lines[$0.id] ?? []) }
        write { await $0.save(records) }
    }

    /// In order, so an older state never replaces a newer one.
    private func write(_ change: @escaping @Sendable (DownloadLogFiles) async -> Void) {
        let previous = lastWrite
        lastWrite = Task { [files] in
            await previous?.value
            await change(files)
        }
    }

    // MARK: Text

    func export(_ ids: Set<UUID>) -> String {
        operations.filter { ids.contains($0.id) }.map { operation in
            let header = "=== \(operation.title) | \(operation.outcome) | \(operation.started.ISO8601Format()) | id=\(operation.id) ===\n" + (operation.summary ?? "")
            return header + "\n" + entries.filter { $0.operationID == operation.id }.map {
                "[\($0.date.ISO8601Format())] \($0.detail)"
            }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    nonisolated static func redact(_ value: String) -> String {
        var result = value
        for pattern in ["(?i)Bearer[ \t]+[^ \r\n]+", "[0-9]{5,}:[A-Za-z0-9_-]{20,}"] {
            result = result.replacingOccurrences(of: pattern, with: "[REDACTED]", options: .regularExpression)
        }
        return result
    }

    nonisolated static func errorDetails(_ error: Error) -> String {
        let ns = error as NSError
        var result = "errorType=\(String(reflecting: type(of: error))) domain=\(ns.domain) code=\(ns.code) description=\(error.localizedDescription)"
        if let limit = error as? ImportLimitFailure { result += " " + limit.diagnostic }
        if let server = error as? StickerImportError, case let .server(code, retryable, after) = server {
            result += " serverCode=\(code) retryable=\(retryable) retryAfter=\(after)s"
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            result += " underlyingDomain=\(underlying.domain) underlyingCode=\(underlying.code) underlyingDescription=\(underlying.localizedDescription)"
        }
        return redact(result)
    }
}
