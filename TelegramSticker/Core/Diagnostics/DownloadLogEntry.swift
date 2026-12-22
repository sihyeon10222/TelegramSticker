import Foundation

nonisolated struct DownloadLogEntry: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    let detail: String
    var operationID: UUID?
    var packName: String?

    var isIssue: Bool { detail.contains("FAIL") || detail.contains("실패") || detail.contains("errorType=") }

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
