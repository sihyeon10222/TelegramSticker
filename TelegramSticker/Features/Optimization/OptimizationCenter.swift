import Observation

/// Keeps the last session so that a notification or a second window can open its result.
@MainActor @Observable
final class OptimizationCenter {
    static let shared = OptimizationCenter()
    private(set) var current: OptimizationSession?

    func start(_ request: OptimizationRequest) -> OptimizationSession {
        LibraryActivity.shared.optimizationSuggestion = nil
        let session = OptimizationSession(request: request)
        current = session
        session.start()
        return session
    }
    func forget() { current = nil }
}
