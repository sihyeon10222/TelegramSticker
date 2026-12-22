import Foundation

/// Limits how many tasks do the same kind of work at once. Cancellation removes queued work immediately.
actor RequestGate {
    private let limit: Int
    private var active = 0
    private var waiting: [(UUID, CheckedContinuation<Void, Error>)] = []

    init(limit: Int) { self.limit = max(1, limit) }

    /// Holds one permit for exactly as long as `work` runs.
    nonisolated func withPermit<Value: Sendable>(_ work: @Sendable () async throws -> Value) async throws -> Value {
        try await acquire()
        do {
            try Task.checkCancellation()
            let value = try await work()
            await release()
            return value
        } catch {
            await release()
            throw error
        }
    }

    func acquire() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                if active < limit { active += 1; continuation.resume() }
                else { waiting.append((id, continuation)) }
            }
        } onCancel: { Task { await self.cancel(id) } }
    }

    func release() {
        if waiting.isEmpty { active -= 1 }
        else { waiting.removeFirst().1.resume() }
    }

    private func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.0 == id }) {
            waiting.remove(at: index).1.resume(throwing: CancellationError())
        }
    }
}
