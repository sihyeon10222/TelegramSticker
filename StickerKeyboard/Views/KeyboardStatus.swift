import UIKit
import os

extension KeyboardViewController {
    func refreshPermission(resetStatus: Bool = false) {
        let allowed = hasFullAccess
        guard resetStatus || previousFullAccess != allowed else { return }
        // UI permission state is immediate; historical receipt I/O runs off-main.
        KeyboardAccessReceipt.publishObservation(allowed: allowed)
        previousFullAccess = allowed
        resetStatusTask?.cancel()
        state.clearCopiedSticker()
        collectionView.visibleCells.compactMap { $0 as? StickerCell }.forEach { $0.setCopied(false) }
        showIdleStatus()
    }

    func showIdleStatus() {
        guard toastVisible else { return }
        toastVisible = false
        KeyboardMotion.spring(0.3) {
            self.toast.alpha = 0
            if KeyboardMotion.travels { self.toast.transform = Self.hiddenToast }
        } completion: { _ in
            guard !self.toastVisible else { return }
            self.toast.isHidden = true
            self.statusLabel.text = nil
        }
    }

    private static let hiddenToast = CGAffineTransform(translationX: 0, y: 10).scaledBy(x: 0.96, y: 0.96)

    func showMessage(_ message: String, copied: Bool = false, persistent: Bool = false) {
        resetStatusTask?.cancel()
        let update = {
            self.statusLabel.text = message
            self.statusLabel.textColor = copied ? .label : .secondaryLabel
            self.view.layoutIfNeeded()
        }
        if toastVisible { KeyboardMotion.crossFade(toast, duration: 0.2, update) }
        else {
            toastVisible = true
            UIView.performWithoutAnimation {
                update()
                // A toast that is still fading out turns around from where it is.
                if toast.isHidden {
                    toast.isHidden = false
                    toast.alpha = 0
                    toast.transform = KeyboardMotion.travels ? Self.hiddenToast : .identity
                }
            }
            KeyboardMotion.spring(0.35, bounce: 0.15) {
                self.toast.alpha = 1
                self.toast.transform = .identity
            }
        }
        UIAccessibility.post(notification: .announcement, argument: message)
        guard !persistent else { return }
        resetStatusTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.state.clearCopiedSticker()
            self?.collectionView.visibleCells.compactMap { $0 as? StickerCell }.forEach { $0.setCopied(false) }
            self?.showIdleStatus()
        }
    }
}
