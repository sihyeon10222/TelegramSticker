import Foundation

/// Follows child tasks, so concurrent packs stay in the log of the operation that started them.
nonisolated enum DiagnosticContext {
    @TaskLocal static var operationID: UUID?
    @TaskLocal static var packName: String?
}
