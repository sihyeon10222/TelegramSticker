import UIKit
import os

/// Shows the selected list, and opens another one by tapping a tab or turning the page.
extension KeyboardViewController {
    /// Brings the grid, the tabs and the menus in line with the state.
    /// - Parameter animated: lets stickers move to their new places.
    func applySelection(animated: Bool = false) {
        let interval = performance.beginInterval("Pack Selection")
        defer { performance.endInterval("Pack Selection", interval) }
        let show = {
            let page = self.pager.current
            page.title = self.selectionDescription
            page.update(self.state.sections(for: self.state.selection), emptyText: self.emptyText(for: self.state.selection),
                        animated: animated)
            page.markCopied(self.state.lastCopiedID)
            // While a page settles, the tabs already belong to the next list.
            self.strip.show(self.state.tabs, selected: self.pager.phase.destination ?? self.state.selection)
            self.updateMenus()
            self.view.setNeedsLayout()
        }
        if animated { show() } else { UIView.performWithoutAnimation(show) }
    }

    private var selectionDescription: String {
        let title = state.tabs.first { $0.selection == state.selection }?.title ?? "스티커"
        return "\(title) · \(state.stickerCount)개"
    }

    private func emptyText(for selection: KeyboardSelection) -> String {
        state.libraryNote ?? (selection == .recent
            ? "최근 사용한 스티커가 없어요. 전체에서 스티커를 복사해 보세요."
            : "설치한 스티커가 없어요. 앱에서 Telegram 팩을 추가해 주세요.")
    }

    /// Opens a list without a page movement.
    private func selectList(_ id: KeyboardSelection) {
        state.persistSelection(id)
        strip.setNeedsReveal()
        guard state.selection != id else { view.setNeedsLayout(); return }
        state.savePosition(pager.current.position)
        showList(id)
        pendingScrollRestoration = true
        restoreScrollPositionIfNeeded()
    }

    private func showList(_ id: KeyboardSelection) {
        state.select(id)
        clearCopied()
        applySelection()
        toast.hide()
        resumeAfterMemoryWarning()
    }

    /// Only when the user goes on, so a keyboard that is still short of memory does not start again by itself.
    private func resumeAfterMemoryWarning() {
        if playbackSuspensions.remove(.memoryWarning) != nil { updatePlaybackState() }
    }

    func updatePlaybackState() { pager.setPlaybackPaused(!playbackSuspensions.isEmpty) }
}

extension KeyboardViewController: PackPagerDelegate {
    /// A tapped tab opens with the same page movement as a swipe, toward the tab's side.
    func slideToList(_ id: KeyboardSelection) {
        guard pager.phase.destination != id else { return }
        pager.finishKeepingMotion()
        let lists = state.tabs.map(\.selection)
        // Ending the last turn may have shown a newer library without this pack.
        guard let next = lists.firstIndex(of: id) else { return }
        guard state.selection != id, presentationActive, pager.bounds.width > 0,
              let current = lists.firstIndex(of: state.selection) else {
            selectList(id); return
        }
        guard KeyboardMotion.travels else {
            KeyboardMotion.crossFade(pager) {
                self.selectList(id)
                self.pager.current.layOutCells()
                self.pager.current.prepareVisiblePosters()
            }
            // Opening the list ended any scroll that a newer library was waiting for.
            applyPendingLibraryIfPossible()
            return
        }
        toast.hide()
        pager.turn(PageTurn(target: id, direction: next > current ? .next : .previous))
    }

    func pagerShouldBeginTurning(_ pager: PackPager) -> Bool { !strip.isReordering }

    func pagerWillBeginTurning(_ pager: PackPager) { toast.hide() }

    func pager(_ pager: PackPager, turnToward direction: PageTurn.Direction) -> PageTurn {
        let lists = state.tabs.map(\.selection)
        let next = lists.firstIndex(of: state.selection).map { $0 + (direction == .next ? 1 : -1) }
        return PageTurn(target: next.flatMap { lists.indices.contains($0) ? lists[$0] : nil }, direction: direction)
    }

    func pager(_ pager: PackPager, fill page: StickerGridPage, with selection: KeyboardSelection) {
        page.open(state.sections(for: selection), emptyText: emptyText(for: selection), at: state.position(for: selection))
    }

    func pager(_ pager: PackPager, didMoveToward target: KeyboardSelection?, progress: CGFloat) {
        strip.moveHighlight(toward: target, progress: progress)
    }

    func pager(_ pager: PackPager, willSettleOn target: KeyboardSelection) {
        state.persistSelection(target)
        strip.select(target)
    }

    func pager(_ pager: PackPager, animateSettlingCommitting commits: Bool) {
        strip.settleHighlight()
        if commits { strip.revealSelected() }
    }

    func pagerFinishesWithoutTravel(_ pager: PackPager) {
        // The highlight sits outside the pager and has to fade along.
        KeyboardMotion.crossFade(contentStack) {
            pager.finish()
            self.view.layoutIfNeeded()
        }
    }

    func pager(_ pager: PackPager, willReplace page: StickerGridPage) { state.savePosition(page.position) }

    func pager(_ pager: PackPager, didTurnTo target: KeyboardSelection) {
        // Persisted on release; do not overwrite a newer host's selection.
        showList(target)
    }

    func pagerDidFinishTurning(_ pager: PackPager, rest: PageSpring?) {
        UIView.performWithoutAnimation { strip.stopHighlight(rest: rest) }
        updatePlaybackState()
        applyPendingLibraryIfPossible()
    }
}

extension KeyboardViewController: StickerGridPageDelegate {
    func gridPage(_ page: StickerGridPage, didPick sticker: Sticker, asPNG: Bool) {
        // Tapped while its page was still sliding in: finish the page first.
        if page !== pager.current, pager.phase.destination != nil { pager.finishKeepingMotion() }
        guard page === pager.current else { return }
        copySticker(sticker, asPNG: asPNG)
    }

    func gridPageDidStopScrolling(_ page: StickerGridPage) {
        guard page === pager.current else { return }
        state.savePosition(page.position)
        resumeAfterMemoryWarning()
        applyPendingLibraryIfPossible()
    }

    func gridPageDidShowPoster(_ page: StickerGridPage) { recordFirstPoster() }
}
