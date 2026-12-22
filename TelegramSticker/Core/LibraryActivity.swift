import Observation

/// An import or an optimization that a screen can show while it runs.
@MainActor protocol LibrarySession: AnyObject {
    var hasFailures: Bool { get }
    /// Stopped by the user, but not at rest yet: a file that is being written is finished first.
    var isStopping: Bool { get }
}

/// Work that changes the installed library runs one job at a time, app-wide.
@MainActor @Observable
final class LibraryActivity {
    enum Work {
        /// A run with a screen of its own.
        case session(any LibrarySession)
        case syncing
        /// Short changes made directly from a screen, such as deleting stickers or clearing the cache.
        case maintaining
    }
    /// The exclusive right to change the library. Ending twice is harmless.
    @MainActor final class Lease {
        fileprivate weak var owner: LibraryActivity?
        fileprivate init(owner: LibraryActivity?) { self.owner = owner }
        func end() {
            if owner?.lease === self { owner?.lease = nil; owner?.work = nil }
            owner = nil
        }
    }

    static let shared = LibraryActivity()
    private(set) var work: Work?
    @ObservationIgnored private var lease: Lease?
    var isBusy: Bool { work != nil }
    private var isSyncing: Bool { if case .syncing? = work { true } else { false } }
    /// Changes whenever installed packs may have changed, so screens reload once per publication.
    private(set) var libraryChangeID = 0
    /// Stickers from the last install that could take less space. Offered in the library, never as an alert.
    var optimizationSuggestion: OptimizationRequest?
    var session: (any LibrarySession)? { if case .session(let session) = work { session } else { nil } }

    /// Nil while another job holds the library. Checking and taking it is one step on purpose.
    func begin(_ work: Work) -> Lease? {
        guard self.work == nil else { return nil }
        let new = Lease(owner: self)
        lease = new
        self.work = work
        return new
    }

    /// For deleting and reordering. A pack that sync is downloading must stay deletable, so sync does not block these.
    func beginDirectChange() -> Lease? { isSyncing ? Lease(owner: nil) : begin(.maintaining) }
    var allowsDirectChange: Bool { !isBusy || isSyncing }

    func libraryChanged() { libraryChangeID += 1 }
}
