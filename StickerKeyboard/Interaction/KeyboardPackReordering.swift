import UIKit

extension KeyboardViewController: PackTabStripDelegate {
    func tabStrip(_ strip: PackTabStrip, didSelect selection: KeyboardSelection) { slideToList(selection) }

    func tabStripWillDragPack(_ strip: PackTabStrip) {
        clearCopied()
        toast.hide()
    }

    func tabStrip(_ strip: PackTabStrip, previewMoveFrom source: Int, to target: Int) {
        state.previewPackMove(from: source, to: target)
    }

    func tabStrip(_ strip: PackTabStrip, didDragPackCommitting commit: Bool) {
        // Held and let go in the same place.
        guard state.isMovingPack else { return }
        state.savePosition(pager.current.position)
        let saved = state.finishPackMove(commit: commit)
        applyNewOrder()
        if saved { showMessage("키보드 팩 순서를 변경했어요.") }
    }

    func tabStripDidFinishDrag(_ strip: PackTabStrip) { applyPendingLibraryIfPossible() }

    func tabStrip(_ strip: PackTabStrip, movePack id: String, by offset: Int) {
        state.savePosition(pager.current.position)
        guard state.movePack(id, offset: offset) else { return }
        KeyboardMotion.crossFade(strip) {
            self.applyNewOrder()
            self.view.layoutIfNeeded()
        }
        showMessage("키보드 팩 순서를 변경했어요.")
    }

    /// The list of all packs changes its order too. Stay at the sticker that was in view.
    private func applyNewOrder() {
        applySelection()
        pendingScrollRestoration = true
        restoreScrollPositionIfNeeded()
    }

    func updateMenus() {
        moreButton.menu = UIMenu(title: "팩 탭을 길게 잡고 드래그해 순서를 바꾸세요.", children: [
            clearHistoryAction(), resetOrderAction()
        ])
        strip.setMenu(UIMenu(title: "최근 사용", children: [clearHistoryAction()]), for: .recent)
        strip.setMenu(UIMenu(title: "키보드 팩 순서", children: [resetOrderAction()]), for: .all)
    }

    func clearHistoryAction() -> UIAction {
        UIAction(title: "최근 사용 내역 비우기", image: UIImage(systemName: "trash"),
                 attributes: !state.hasRecentStickers ? [.destructive, .disabled] : .destructive) { [weak self] _ in
            guard let self else { return }
            KeyboardMotion.crossFade(self.pager) {
                self.state.clearHistory()
                self.applySelection()
                self.pager.current.layOutCells()
            }
            self.showMessage("최근 사용 내역을 비웠어요.")
        }
    }

    func resetOrderAction() -> UIAction {
        UIAction(title: "앱의 팩 순서로 되돌리기", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
            guard let self else { return }
            self.pager.finish()
            self.state.savePosition(self.pager.current.position)
            self.state.resetPackOrder()
            KeyboardMotion.crossFade(self.contentStack) {
                self.applyNewOrder()
                self.strip.setNeedsReveal()
                self.view.layoutIfNeeded()
            }
            self.showMessage("앱의 팩 순서로 되돌렸어요.")
        }
    }
}
