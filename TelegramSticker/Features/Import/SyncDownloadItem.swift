import Foundation

/// A pack from another device that this one does not have completely yet.
struct SyncDownloadItem: Identifiable {
    enum State {
        case waiting
        case downloading(ImportProgress)
        case failed(String, retriesAt: Date)
    }
    let id: String
    let title: String
    var state: State

    var failed: Bool { if case .failed = state { true } else { false } }
    var status: String {
        switch state {
        case .waiting: "기다리는 중"
        case .downloading(let progress): "\(progress.installedCount)/\(progress.total)개"
        case .failed(let reason, _): reason
        }
    }
}
