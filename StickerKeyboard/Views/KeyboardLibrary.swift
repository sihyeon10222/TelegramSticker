import UIKit
import os

extension KeyboardViewController {
    func applySelection() {
        let interval = performance.beginInterval("Pack Selection")
        defer { performance.endInterval("Pack Selection", interval) }
        UIView.performWithoutAnimation { renderSelection() }
    }

    func emptyText(for selection: Selection) -> String {
        state.libraryNote ?? (selection == .recent
            ? "최근 사용한 스티커가 없어요. 전체에서 스티커를 복사해 보세요."
            : "설치한 스티커가 없어요. 앱에서 Telegram 팩을 추가해 주세요.")
    }

    func styleEmptyLabel(_ label: UILabel) {
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .secondaryLabel
    }

    /// - Parameter animated: move, insert and remove stickers in place when the change allows it.
    func renderSelection(animated: Bool = false) {
        state.prepareSelection()
        emptyLabel.text = emptyText(for: state.selection)
        emptyLabel.isHidden = state.stickerCount > 0
        let nextSections = state.selectedSections
        updateSelectionDescription()
        if displayedSelectionRevision != state.selectionRevision {
            displayedSelectionRevision = state.selectionRevision
            if animated, !committingPage, let changes = GridChanges(from: visibleSections, to: nextSections) {
                // The sticker the user acted on passes over the ones making room for it.
                let raised = changes.moved.compactMap { collectionView.cellForItem(at: $0.from) }
                raised.forEach { $0.layer.zPosition = 1 }
                KeyboardMotion.spring {
                    self.collectionView.performBatchUpdates {
                        self.visibleSections = nextSections
                        self.collectionView.deleteItems(at: changes.deleted)
                        self.collectionView.insertItems(at: changes.inserted)
                        for move in changes.moved { self.collectionView.moveItem(at: move.from, to: move.to) }
                    }
                } completion: { _ in raised.forEach { $0.layer.zPosition = 0 } }
            } else {
                visibleSections = nextSections
                if !committingPage { collectionView.reloadData() }
            }
        }
        collectionView.visibleCells.compactMap { $0 as? StickerCell }.forEach {
            $0.setCopied($0.accessibilityIdentifier == state.lastCopiedID.map { "keyboardSticker." + $0 })
        }
        if displayedTabsRevision == state.tabsRevision, !packTabs.arrangedSubviews.isEmpty {
            selectTab(state.selection)
            moreButton.menu = manageMenu()
            view.setNeedsLayout()
            return
        }
        displayedTabsRevision = state.tabsRevision
        for button in tabButtons.values { button.posterTask?.cancel() }
        tabButtons.removeAll()
        selectedTabIdentifier = nil
        for child in packTabs.arrangedSubviews { packTabs.removeArrangedSubview(child); child.removeFromSuperview() }
        let choices: [(Selection, String, String?)] = [(.all, "전체", "square.grid.2x2"),
                                                        (.recent, "최근 사용", "clock")]
            + state.packs.map { (.pack($0.id), $0.title, nil) }
        moreButton.menu = manageMenu()
        for (id, title, symbol) in choices {
            let button = PackTabButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.cornerStyle = .fixed
            config.background.cornerRadius = 10
            config.background.backgroundColor = .clear
            config.baseForegroundColor = id == state.selection ? .systemBlue : .secondaryLabel
            config.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)
            if let symbol {
                config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium))
            } else { config.image = UIImage(systemName: "square.stack") }
            button.configuration = config
            button.accessibilityLabel = title
            button.accessibilityHint = id == .recent
                ? "탭해 최근 스티커를 엽니다. 길게 눌러 최근 사용 내역을 비울 수 있습니다."
                : "탭해 팩을 선택합니다. 길게 잡고 좌우로 드래그해 순서를 변경합니다."
            button.addAction(UIAction { [weak self] _ in
                self?.slideToList(id)
            }, for: .touchUpInside)
            switch id {
            case .all: button.accessibilityIdentifier = "packTab.all"
            case .recent: button.accessibilityIdentifier = "packTab.recent"
            case .pack(let packID): button.accessibilityIdentifier = "packTab.\(packID)"
            }
            switch id {
            case .recent:
                button.menu = UIMenu(title: "최근 사용", children: [clearHistoryAction()])
            case .pack(let packID):
                button.packID = packID
                // VoiceOver has equivalent explicit actions; ordinary long press is reserved for dragging.
                button.accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: "왼쪽으로 이동") { [weak self] _ in
                        self?.movePack(packID, offset: -1); return true
                    },
                    UIAccessibilityCustomAction(name: "오른쪽으로 이동") { [weak self] _ in
                        self?.movePack(packID, offset: 1); return true
                    }
                ]
            case .all:
                button.menu = UIMenu(title: "키보드 팩 순서", children: [resetOrderAction()])
            }
            button.accessibilityTraits = id == state.selection ? [.button, .selected] : .button
            if let identifier = button.accessibilityIdentifier { tabButtons[identifier] = button }
            packTabs.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: packTabs.heightAnchor, constant: 4).isActive = true
        }
        selectedTabIdentifier = selectionIdentifier()
        needsRevealSelectedTab = true
        view.setNeedsLayout()
    }

    func manageMenu() -> UIMenu {
        UIMenu(title: "팩 탭을 길게 잡고 드래그해 순서를 바꾸세요.", children: [
            clearHistoryAction(), resetOrderAction()
        ])
    }

    /// Tints the tab and makes it the highlight's destination. The highlight itself moves with
    /// the page, or in the next layout pass.
    func selectTab(_ selection: Selection) {
        let identifier = tabIdentifier(for: selection)
        guard selectedTabIdentifier != identifier else { return }
        for id in [selectedTabIdentifier, identifier].compactMap({ $0 }) {
            guard let button = tabButtons[id] else { continue }
            let selected = id == identifier
            button.accessibilityTraits = selected ? [.button, .selected] : .button
            UIView.transition(with: button, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                button.configuration?.baseForegroundColor = selected ? .systemBlue : .secondaryLabel
                button.layoutIfNeeded()
            }
        }
        selectedTabIdentifier = identifier
        needsRevealSelectedTab = true
    }

    private func tabFrame(_ identifier: String?) -> CGRect? {
        guard let button = identifier.flatMap({ tabButtons[$0] }), button.bounds.width > 0 else { return nil }
        return button.convert(button.bounds, to: tabScroll)
    }

    var selectedTabFrame: CGRect? { tabFrame(selectedTabIdentifier) }

    func placeSelectionPill() {
        guard let frame = selectedTabFrame else { return }
        selectionPill.isHidden = false
        selectionPill.frame = frame
    }

    /// Follows the finger while a page is dragged.
    func moveSelectionPill(toward target: Selection?, progress: CGFloat) {
        guard let from = selectedTabFrame else { return }
        guard let to = target.flatMap({ tabFrame(tabIdentifier(for: $0)) }) else { selectionPill.frame = from; return }
        selectionPill.frame = CGRect(x: from.minX + (to.minX - from.minX) * progress, y: from.minY,
                                     width: from.width + (to.width - from.width) * progress, height: from.height)
    }
}

/// Item changes between two versions of the same list, or nil when a reload is the only safe option.
private struct GridChanges {
    var deleted: [IndexPath] = [], inserted: [IndexPath] = [], moved: [(from: IndexPath, to: IndexPath)] = []

    init?(from old: [[Sticker]], to new: [[Sticker]]) {
        guard old.count == new.count, !old.isEmpty else { return nil }
        for section in old.indices {
            let before = old[section].map(\.id), after = new[section].map(\.id)
            guard Set(before).count == before.count, Set(after).count == after.count else { return nil }
            for change in after.difference(from: before).inferringMoves() {
                switch change {
                case .remove(let offset, _, let destination):
                    if destination == nil { deleted.append(IndexPath(item: offset, section: section)) }
                case .insert(let offset, _, let origin):
                    let path = IndexPath(item: offset, section: section)
                    if let origin { moved.append((IndexPath(item: origin, section: section), path)) } else { inserted.append(path) }
                }
            }
        }
    }
}
