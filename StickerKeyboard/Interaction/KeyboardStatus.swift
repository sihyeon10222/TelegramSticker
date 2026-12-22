import UIKit

extension KeyboardViewController {
    func refreshPermission(resetStatus: Bool = false) {
        let allowed = hasFullAccess
        guard resetStatus || previousFullAccess != allowed else { return }
        // UI permission state is immediate; historical receipt I/O runs off-main.
        KeyboardAccessReceipt.publishObservation(allowed: allowed)
        previousFullAccess = allowed
        clearCopied()
        toast.hide()
    }

    /// The mark's own message would clear it later, possibly after another copy.
    func clearCopied() {
        toast.cancelExpiry()
        state.clearCopiedSticker()
        pager.current.markCopied(nil)
    }

    func showMessage(_ message: String, persistent: Bool = false) {
        // A copy's mark expires with its own message, which this one replaces.
        clearCopied()
        toast.show(message, color: .secondaryLabel, persistent: persistent)
    }
}
