import UIKit
import os

extension KeyboardViewController {
    func beginPresentationPreparation() {
        guard !preparingPresentation else { return }
        preparingPresentation = true
        let cachedLibrary = state.libraryForReload != nil
        firstPosterInterval = performance.beginInterval("Keyboard First Poster", id: performance.makeSignpostID(),
            "cachedLibrary=\(cachedLibrary)")
    }

    func finishFirstPosterMeasurement(outcome: String) {
        guard let interval = firstPosterInterval else { return }
        performance.endInterval("Keyboard First Poster", interval, "outcome=\(outcome, privacy: .public)")
        firstPosterInterval = nil
    }

    func recordFirstPoster() {
        guard firstPosterInterval != nil, presentationActive, pager.current.showsPoster else { return }
        finishFirstPosterMeasurement(outcome: "visibleCellImageAssigned")
    }

    @discardableResult
    func restoreInitialLibrary() -> Bool {
        let interval = performance.beginInterval("Initial Library Restore", id: performance.makeSignpostID())
        defer { performance.endInterval("Initial Library Restore", interval) }
        let restored = state.restoreLibrary()
        releaseStaleImages()
        if restored || state.libraryRevision == nil { applySelection() }
        return restored
    }

    /// The app cleared its caches, so pictures in memory may belong to files that are gone.
    private func releaseStaleImages() {
        guard state.takeImageInvalidation() else { return }
        StickerImages.freeMemory()
    }

    func acceptLibrary(_ contents: LibraryContents) {
        let previousSelection = state.selection
        let previousPosition = pager.current.position
        let shouldSaveOffset = state.libraryRevision != nil && !pendingScrollRestoration
        // An initial loading surface has no meaningful offset to persist.
        if shouldSaveOffset { state.savePosition(previousPosition, for: previousSelection) }
        let changed = state.acceptLibrary(contents)
        // The first off-main check usually confirms the library already shown.
        // Keep its cells, GIF playback and scroll position intact in that case.
        guard changed else { return }
        releaseStaleImages()
        let display = {
            self.applySelection()
            if self.state.stickerCount == 0 { self.finishFirstPosterMeasurement(outcome: "emptySelection") }
            self.pendingScrollRestoration = true
            self.restoreScrollPositionIfNeeded()
            // The files have new names, so no picture is in memory. Fade from the old ones to the
            // new ones, not to an empty grid.
            self.pager.current.prepareVisiblePosters()
            self.strip.layOutTabs()
            self.strip.prepareFirstPosters()
        }
        guard presentationActive, !preparingPresentation else { display(); return }
        KeyboardMotion.crossFade(contentStack) {
            display()
            self.view.layoutIfNeeded()
        }
    }

    func prepareFirstPresentationPosters() {
        guard preparingPresentation, state.libraryRevision != nil,
              pager.bounds.width > 0, pager.bounds.height >= 44 else { return }
        // Repeat for the actual viewport until appearance completes: restoration
        // and host layout can replace the first set of cells. On later appearances
        // NSCache may have evicted posters even while the library stays in memory.
        let isEmpty = state.stickerCount == 0
        guard pager.current.hasVisibleItems || isEmpty else { return }
        let interval = performance.beginInterval("Presentation Posters", id: performance.makeSignpostID())
        defer { performance.endInterval("Presentation Posters", interval) }
        pager.current.prepareVisiblePosters()
        if isEmpty { finishFirstPosterMeasurement(outcome: "emptySelection") }
        strip.prepareFirstPosters()
    }

    /// A grid, page or tab that is moving keeps its content until it rests.
    func applyPendingLibraryIfPossible() {
        guard presentationActive, !strip.isReordering, pager.phase == .idle, !pager.current.isScrolling,
              let contents = pendingLibrary else { return }
        pendingLibrary = nil
        acceptLibrary(contents)
    }

    /// - Parameter restarting: a read that is under way may have missed a newer publication.
    func reloadLibrary(restarting: Bool = false) {
        guard loadTask == nil || restarting else { return }
        loadTask?.cancel()
        loadTask = Task { [weak self, known = state.libraryForReload] in
            let result: Result<LibraryContents, any Error>
            do { result = .success(try await LibrarySnapshotLoader.shared.loadShared(reusing: known)) }
            catch { result = .failure(error) }
            guard let self, !Task.isCancelled else { return }
            self.loadTask = nil
            switch result {
            case .success(let contents):
                self.pendingLibrary = contents
                self.applyPendingLibraryIfPossible()
            case .failure:
                let note = self.state.reportReloadFailure()
                if self.state.libraryRevision == nil { self.applySelection() }
                self.finishFirstPosterMeasurement(outcome: "libraryReadFailed")
                self.showMessage(note, persistent: true)
            }
        }
    }

    func cancelReload() {
        loadTask?.cancel()
        loadTask = nil
        pendingLibrary = nil
    }
}
