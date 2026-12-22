import UIKit
import os

extension KeyboardViewController {
    @objc func handlePackDrag(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            let point = gesture.location(in: packTabs)
            guard let button = packTabs.arrangedSubviews.compactMap({ $0 as? PackTabButton })
                .first(where: { $0.packID != nil && $0.frame.contains(point) }),
                  let id = button.packID,
                  let preview = button.snapshotView(afterScreenUpdates: false) else { return }
            resetStatusTask?.cancel()
            showIdleStatus()
            preview.frame = button.convert(button.bounds, to: view)
            preview.isUserInteractionEnabled = false
            preview.layer.cornerRadius = 12
            preview.backgroundColor = .tertiarySystemFill
            preview.layer.shadowOpacity = 0
            preview.layer.shadowRadius = 6
            preview.layer.shadowOffset = CGSize(width: 0, height: 3)
            // Above the strip, which would clip a lifted tab.
            view.addSubview(preview)
            KeyboardMotion.spring(0.3, bounce: 0.2) {
                button.alpha = 0.15
                preview.layer.shadowOpacity = 0.25
                // iOS clips above the keyboard, so the tab lifts downward.
                if KeyboardMotion.travels { preview.transform = CGAffineTransform(translationX: 0, y: 3).scaledBy(x: 1.15, y: 1.15) }
            }
            tabScroll.isScrollEnabled = false
            dragSession = PackDragSession(id: id, button: button, preview: preview, originalPacks: state.packs,
                viewportX: gesture.location(in: tabScroll).x - tabScroll.bounds.minX)
            let link = CADisplayLink(target: dragProxy, selector: #selector(PackDragScrollProxy.step(_:)))
            link.add(to: .main, forMode: .common)
            dragDisplayLink = link
        case .changed:
            guard let session = dragSession else { return }
            session.viewportX = gesture.location(in: tabScroll).x - tabScroll.bounds.minX
            updatePackDragPosition()
        case .ended: finishPackDrag(commit: true, animated: true)
        case .cancelled, .failed: finishPackDrag(commit: false, animated: true)
        default: break
        }
    }

    func stepPackDrag(_ link: CADisplayLink) {
        guard let session = dragSession else { return }
        let edge: CGFloat = 30
        let width = tabScroll.bounds.width
        let velocity: CGFloat
        if session.viewportX < edge { velocity = -180 * min(1, (edge - session.viewportX) / edge) }
        else if session.viewportX > width - edge { velocity = 180 * min(1, (session.viewportX - width + edge) / edge) }
        else { return }
        let maximum = max(0, tabScroll.contentSize.width - width)
        let offset = min(maximum, max(0, tabScroll.contentOffset.x + velocity * min(link.duration, 1 / 30)))
        guard offset != tabScroll.contentOffset.x else { return }
        tabScroll.contentOffset.x = offset
        updatePackDragPosition()
    }

    func updatePackDragPosition() {
        guard let session = dragSession else { return }
        let x = tabScroll.bounds.minX + session.viewportX
        let half = session.preview.bounds.width / 2
        let visible = min(tabScroll.bounds.maxX - half, max(tabScroll.bounds.minX + half, x))
        session.preview.center.x = tabScroll.convert(CGPoint(x: visible, y: 0), to: view).x
        let point = tabScroll.convert(CGPoint(x: x, y: tabScroll.bounds.midY), to: packTabs)
        let buttons = packTabs.arrangedSubviews.compactMap { $0 as? PackTabButton }.filter { $0.packID != nil }
        guard let closest = buttons.min(by: { abs($0.center.x - point.x) < abs($1.center.x - point.x) }),
              closest !== session.button,
              let source = state.packs.firstIndex(where: { $0.id == session.id }),
              let target = state.packs.firstIndex(where: { $0.id == closest.packID }) else { return }
        state.previewPackMove(from: source, to: target)
        packTabs.removeArrangedSubview(session.button)
        packTabs.insertArrangedSubview(session.button, at: target + 2)
        // Keep the gesture's view and tab hierarchy intact while the finger moves.
        let settle = {
            self.tabScroll.layoutIfNeeded()
            self.placeSelectionPill()
        }
        if KeyboardMotion.travels { KeyboardMotion.spring(0.3, settle) } else { settle() }
    }

    func finishPackDrag(commit: Bool, animated: Bool = false) {
        dragDisplayLink?.invalidate()
        dragDisplayLink = nil
        guard let session = dragSession else { return }
        dragSession = nil
        tabScroll.isScrollEnabled = true
        if state.finishPackMove(original: session.originalPacks, commit: commit) {
            applySelection()
            showMessage("키보드 팩 순서를 변경했어요.")
        } else {
            applySelection()
        }
        dropPack(session, animated: animated)
        applyPendingLibraryIfPossible()
    }

    /// The lifted tab lands in its slot. Reordering may have replaced the button it came from.
    private func dropPack(_ session: PackDragSession, animated: Bool) {
        let preview = session.preview
        UIView.performWithoutAnimation { view.layoutIfNeeded() }
        guard animated, KeyboardMotion.travels, let button = tabButtons["packTab." + session.id] else {
            preview.removeFromSuperview()
            session.button.alpha = 1
            return
        }
        button.layer.removeAllAnimations()
        button.alpha = 0
        let slot = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: view)
        KeyboardMotion.spring(0.35, bounce: 0.15) {
            preview.transform = .identity
            preview.center = slot
            preview.backgroundColor = .clear
            preview.layer.shadowOpacity = 0
            self.placeSelectionPill()
        } completion: { _ in
            button.alpha = 1
            preview.removeFromSuperview()
        }
    }

    func clearHistoryAction() -> UIAction {
        UIAction(title: "최근 사용 내역 비우기", image: UIImage(systemName: "trash"),
                 attributes: !state.hasRecentStickers ? [.destructive, .disabled] : .destructive) { [weak self] _ in
            guard let self else { return }
            KeyboardMotion.crossFade(self.gridViewport) {
                self.state.clearHistory()
                self.applySelection()
                self.collectionView.layoutIfNeeded()
            }
            self.showMessage("최근 사용 내역을 비웠어요.")
        }
    }

    func resetOrderAction() -> UIAction {
        UIAction(title: "앱의 팩 순서로 되돌리기", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
            self?.state.resetPackOrder()
            self?.reloadLibrary(preservingStatus: "앱의 팩 순서로 되돌렸어요.", persistentStatus: false, force: true)
        }
    }

    func movePack(_ id: String, offset: Int) {
        guard state.movePack(id, offset: offset) else { return }
        KeyboardMotion.crossFade(tabScroll) {
            self.applySelection()
            self.view.layoutIfNeeded()
        }
        showMessage("키보드 팩 순서를 변경했어요.")
    }
}
