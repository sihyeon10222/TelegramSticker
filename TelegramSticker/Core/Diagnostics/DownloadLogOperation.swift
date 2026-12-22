import Foundation

nonisolated struct DownloadLogOperation: Codable, Identifiable, Sendable {
    /// Saved as the text the log screen shows, which is also what earlier versions wrote.
    enum State: String, Codable, Sendable {
        case running = "진행 중"
        /// Lines that belong to no operation, collected for a few minutes each.
        case notes = "진단 기록"
        case finished = "완료"
        case failed = "종료 · 오류 확인"
        case cancelled = "취소"
        case interrupted = "중단 · 앱 종료"
        case imported = "이전 기록"
    }

    var id = UUID()
    var started = Date()
    var ended: Date?
    var title: String
    var state = State.running
    var summary: String?
    var outcome: String { state.rawValue }

    private enum CodingKeys: String, CodingKey {
        case id, started, ended, title, state = "outcome", summary
    }
}
