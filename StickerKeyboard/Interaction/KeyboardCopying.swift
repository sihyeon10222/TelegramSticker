import UIKit

extension KeyboardViewController {
    /// - Parameter retriesMissingFile: look for a newer revision when the file is gone.
    func copySticker(_ sticker: Sticker, asPNG: Bool, retriesMissingFile: Bool = true) {
        cancelPendingCopy()
        guard hasFullAccess, !asPNG, let url = sticker.animationURL,
              (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 > 8 * 1024 * 1024 else {
            performCopy(sticker, asPNG: asPNG, retriesMissingFile: retriesMissingFile)
            return
        }
        // Release regenerable frames before a large clipboard transfer; this is not a size limit.
        playbackSuspensions.insert(.copying); updatePlaybackState()
        let freed = StickerImages.freeMemory()
        copyTask = Task { [weak self] in
            await freed.value
            guard let self, !Task.isCancelled else { return }
            self.copyTask = nil
            self.performCopy(sticker, asPNG: asPNG, retriesMissingFile: retriesMissingFile)
            self.playbackSuspensions.remove(.copying); self.updatePlaybackState()
        }
    }

    /// A cancelled transfer never reaches its own cleanup, so the caller that
    /// cancels it also releases the playback it paused.
    func cancelPendingCopy() {
        copyTask?.cancel()
        copyTask = nil
        if playbackSuspensions.remove(.copying) != nil { updatePlaybackState() }
    }

    private func performCopy(_ sticker: Sticker, asPNG: Bool, retriesMissingFile: Bool) {
        let result = copier.copy(sticker, isAllowed: hasFullAccess, asPNG: asPNG)
        switch result {
        case .copied: acknowledgeCopy(of: sticker)
        case .fileUnavailable where retriesMissingFile: copyCurrentRevision(of: sticker, asPNG: asPNG)
        default:
            // Errors stay visible until the user chooses another action; ordinary feedback costs no layout space.
            showMessage(result.message, persistent: true)
            if result != .fullAccessRequired { reloadLibrary() }
        }
    }

    private func acknowledgeCopy(of sticker: Sticker) {
        state.recordCopy(sticker.id)
        if state.selection == .recent {
            // The copied sticker moves to the front in place.
            applySelection(animated: KeyboardMotion.travels)
        } else {
            pager.current.markCopied(sticker.id)
            updateMenus()
        }
        toast.show("✓ 복사됨 · 채팅창에서 붙여넣기", color: .label, persistent: false)
    }

    /// The app may have replaced the pack since this list was read. Sticker IDs stay the same.
    private func copyCurrentRevision(of sticker: Sticker, asPNG: Bool) {
        copyTask = Task { [weak self, known = state.libraryForReload] in
            let library = try? await LibrarySnapshotLoader.shared.loadShared(reusing: known)
            guard let self, !Task.isCancelled else { return }
            self.copyTask = nil
            self.copySticker(library?.byStickerID[sticker.id] ?? sticker, asPNG: asPNG, retriesMissingFile: false)
            self.reloadLibrary()
        }
    }
}
