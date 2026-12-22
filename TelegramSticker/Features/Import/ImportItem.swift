import Foundation

nonisolated enum ImportMode: Equatable, Sendable { case install, update, restore }

/// Where one pack is on its way into the library. Text and colour derive from the case,
/// so rewording a status can never change what the app does.
nonisolated enum ImportPhase: Equatable, Sendable {
    case idle, lookingUp, ready
    case waiting, downloading, applying
    case installed, updated, restored, alreadyInstalled, unchanged
    case partial(missing: Int), failed(String), stopped
    /// Trying again cannot help: the pack does not exist or cannot be installed.
    case unavailable(String)

    init(failure error: Error) {
        let permanent = (error as? StickerImportError)?.isPermanent == true
        self = permanent ? .unavailable(error.localizedDescription) : .failed(error.localizedDescription)
    }

    var isActive: Bool {
        switch self {
        case .lookingUp, .waiting, .downloading, .applying: true
        default: false
        }
    }
    /// Nothing is left to do for this pack.
    var isComplete: Bool {
        switch self {
        case .installed, .updated, .restored, .alreadyInstalled, .unchanged: true
        default: false
        }
    }
    var isUnavailable: Bool { if case .unavailable = self { true } else { false } }
    var isFailure: Bool {
        switch self {
        case .partial, .failed, .unavailable: true
        default: false
        }
    }
    var text: String {
        switch self {
        case .idle, .ready: ""
        case .lookingUp: "팩을 찾는 중"
        case .waiting: "기다리는 중"
        case .downloading: "받는 중"
        case .applying: "저장하는 중"
        case .installed: "설치했어요"
        case .updated: "업데이트했어요"
        case .restored: "원본으로 되돌렸어요"
        case .alreadyInstalled: "이미 설치한 팩이에요"
        case .unchanged: "이미 최신이에요"
        case .partial(let missing): "\(missing)개를 받지 못했어요"
        case .failed(let reason), .unavailable(let reason): reason
        case .stopped: "중단했어요"
        }
    }
}

nonisolated struct ImportItem: Identifiable, Sendable {
    /// Telegram pack names are unique, and a run never lists one twice.
    var id: String { name }
    let name: String
    var title: String
    var pack: RemotePack?
    var phase = ImportPhase.idle
    var progress: ImportProgress?
    var failures: [ImportFailure] = []

    init(name: String, title: String? = nil, pack: RemotePack? = nil) {
        self.name = name
        self.title = title ?? pack?.title ?? name
        self.pack = pack
        if pack != nil { phase = .ready }
    }

    /// False when trying again cannot succeed. The add screen does not offer such a link again.
    var isWorthOffering: Bool {
        !phase.isUnavailable && (phase == .stopped || failures.isEmpty || failures.contains(where: \.isRecoverable))
    }

    var link: String { StickerLink.address(name) }
    var libraryID: String { StickerLink.libraryID(name) }
    var fraction: Double { phase.isComplete ? 1 : progress?.fraction ?? 0 }
}

nonisolated struct ImportNotice: Equatable, Sendable {
    let text: String
    var isError = false
}
