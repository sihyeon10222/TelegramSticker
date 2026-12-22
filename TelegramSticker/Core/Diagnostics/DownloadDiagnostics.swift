import Foundation
import Observation

nonisolated enum DiagnosticContext {
    @TaskLocal static var operationID: UUID?
    @TaskLocal static var packName: String?
}

nonisolated struct DownloadLogEntry: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let detail: String
    var operationID: UUID?
    var packName: String?
    var isIssue: Bool {
        detail.contains("FAIL") || detail.contains("실패") || detail.contains("errorType=") || detail.hasPrefix("CONVERSION")
    }
    var pack: String? {
        if let packName { return packName }
        for marker in ["pack=", "/v1/packs/"] {
            if let range = detail.range(of: marker) {
                return String(detail[range.upperBound...].prefix { !$0.isWhitespace && $0 != "/" && $0 != "?" })
            }
        }
        return nil
    }
}

nonisolated struct DownloadLogOperation: Codable, Identifiable {
    var id = UUID()
    var started = Date()
    var ended: Date?
    var title: String
    var outcome = "진행 중"
    var summary: String?
}

nonisolated private struct DownloadLogArchive: Codable, Sendable {
    var operations: [DownloadLogOperation]
    var entries: [DownloadLogEntry]
}

/// Encoding tens of thousands of entries takes long enough to drop frames, and
/// every download reschedules it. Only this actor reads or writes the file.
private actor DownloadLogFile {
    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("download-log.json")
    func load() -> DownloadLogArchive? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let saved = try? JSONDecoder().decode(DownloadLogArchive.self, from: data) { return saved }
        guard let legacy = try? JSONDecoder().decode([DownloadLogEntry].self, from: data), let first = legacy.first, let last = legacy.last else { return nil }
        let operation = DownloadLogOperation(started: first.date, ended: last.date, title: "이전 버전 로그", outcome: "이전 기록")
        return DownloadLogArchive(operations: [operation], entries: legacy.map { var entry = $0; entry.operationID = operation.id; return entry })
    }
    private var savedSequence = 0
    func save(_ archive: DownloadLogArchive, sequence: Int) {
        guard sequence > savedSequence else { return }
        savedSequence = sequence
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(archive) { try? data.write(to: url, options: .atomic) }
    }
}

@MainActor @Observable
final class DownloadDiagnostics {
    static let shared = DownloadDiagnostics()
    private static let entriesPerOperation = 3000
    private(set) var entries: [DownloadLogEntry] = []
    private(set) var operations: [DownloadLogOperation] = []
    @ObservationIgnored private let file = DownloadLogFile()
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var entryCounts: [UUID: Int] = [:]
    /// Nothing is written until the previous log is merged, so an early record cannot replace it.
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var discardsPreviousLog = false
    @ObservationIgnored private var saveSequence = 0
    private init() { Task { await restore() } }
    private func restore() async {
        let saved = await file.load()
        if !discardsPreviousLog, var saved {
            for index in saved.operations.indices where saved.operations[index].ended == nil && saved.operations[index].outcome == "진행 중" {
                saved.operations[index].ended = Date()
                saved.operations[index].outcome = "중단 · 앱 종료"
            }
            operations = saved.operations + operations
            entries = saved.entries + entries
            for case let id? in saved.entries.map(\.operationID) { entryCounts[id, default: 0] += 1 }
        }
        restored = true
        trim()
        persist()
    }
    /// Task-local identity follows child tasks, keeping concurrent packs in their parent batch.
    func run(title: String, body: @MainActor () async -> Void) async {
        let operation = DownloadLogOperation(title: Self.redact(title))
        operations.append(operation)
        trim()
        persist()
        await DiagnosticContext.$operationID.withValue(operation.id) { await body() }
        if let index = operations.firstIndex(where: { $0.id == operation.id }), operations[index].ended == nil {
            operations[index].ended = Date()
            operations[index].outcome = Task.isCancelled ? "취소" : entries.contains { $0.operationID == operation.id && $0.isIssue } ? "종료 · 오류 확인" : "완료"
        }
        persist()
    }
    func finish(success: Bool, summary: String?, cancelled: Bool) {
        guard let id = DiagnosticContext.operationID,
              let index = operations.firstIndex(where: { $0.id == id }) else { return }
        operations[index].ended = Date()
        operations[index].outcome = cancelled ? "취소" : success ? "완료" : "종료 · 오류 확인"
        operations[index].summary = summary.map(Self.redact)
        persist()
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
    func record(_ detail: String) {
        let detail = Self.redact(detail)
        var operationID = DiagnosticContext.operationID
        if operationID == nil {
            let title = detail.hasPrefix("GALLERY") ? "갤러리 미리보기·목록" : "서비스·기타 진단"
            if let existing = operations.last(where: { $0.title == title && Date().timeIntervalSince($0.started) < 300 }) {
                operationID = existing.id
            } else {
                let operation = DownloadLogOperation(title: title, outcome: "진단 기록")
                operations.append(operation); operationID = operation.id
            }
        }
        entries.append(DownloadLogEntry(detail: detail, operationID: operationID, packName: DiagnosticContext.packName))
        // Bound each operation independently; one large pack cannot erase another operation.
        // Trim in blocks, so a long download does not rescan the whole log for every line.
        if let operationID {
            entryCounts[operationID, default: 0] += 1
            if entryCounts[operationID, default: 0] >= Self.entriesPerOperation + 300 {
                var excess = 300
                entries.removeAll { entry in
                    guard excess > 0, entry.operationID == operationID else { return false }
                    excess -= 1
                    return true
                }
                entryCounts[operationID, default: 0] -= 300
            }
        }
        trim()
        // Coalesce bursts of HTTP/frame diagnostics rather than rewriting on every entry.
        if pendingSave == nil {
            pendingSave = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                pendingSave = nil; persist()
            }
        }
    }
    private func trim() {
        let completed = operations.filter { $0.ended != nil || $0.outcome == "진단 기록" }
        if completed.count > 40 {
            let removed = Set(completed.prefix(completed.count - 40).map(\.id))
            operations.removeAll { removed.contains($0.id) }
            entries.removeAll { $0.operationID.map(removed.contains) == true }
            for id in removed { entryCounts[id] = nil }
        }
    }
    func clear() {
        pendingSave?.cancel(); pendingSave = nil
        // Keep active identities so subsequent events still belong to the same work.
        operations.removeAll { $0.ended != nil || $0.outcome != "진행 중" }
        entries.removeAll(); entryCounts.removeAll()
        discardsPreviousLog = true
        persist()
    }
    var text: String { entries.map { "[\($0.date.ISO8601Format())] \($0.detail)" }.joined(separator: "\n") }
    func export(_ ids: Set<UUID>) -> String {
        operations.filter { ids.contains($0.id) }.map { operation in
            let header = "=== \(operation.title) | \(operation.outcome) | \(operation.started.ISO8601Format()) | id=\(operation.id) ===\n" + (operation.summary ?? "")
            return header + "\n" + entries.filter { $0.operationID == operation.id }.map {
                "[\($0.date.ISO8601Format())] \($0.detail)"
            }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
    private func persist() {
        guard restored else { return }
        let archive = DownloadLogArchive(operations: operations, entries: entries)
        saveSequence += 1
        Task { [file, saveSequence] in await file.save(archive, sequence: saveSequence) }
    }
}
