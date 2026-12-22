import Foundation
import notify

/// Lets a keyboard that is on screen know that the app published a new index.
nonisolated enum LibraryPublication {
    private static let name = "com.sihyeon.TelegramSticker.library.published"

    static func announce() { notify_post(name) }

    /// Runs its action after every publication, for as long as it is kept.
    @MainActor
    final class Observer {
        private let token: Int32

        init(_ action: @escaping @MainActor () -> Void) {
            var token = NOTIFY_TOKEN_INVALID
            notify_register_dispatch(LibraryPublication.name, &token, .main) { _ in
                MainActor.assumeIsolated(action)
            }
            self.token = token
        }

        deinit { notify_cancel(token) }
    }
}
