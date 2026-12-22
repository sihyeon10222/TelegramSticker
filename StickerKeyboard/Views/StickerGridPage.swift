import UIKit
#if KEYBOARD_TEST_SUPPORT
@testable import TelegramSticker
#endif

protocol StickerGridPageDelegate: AnyObject {
    func gridPage(_ page: StickerGridPage, didPick sticker: Sticker, asPNG: Bool)
    func gridPageDidStopScrolling(_ page: StickerGridPage)
    func gridPageDidShowPoster(_ page: StickerGridPage)
}

/// One list of stickers. The keyboard shows one page, and a second one while a page turns.
final class StickerGridPage: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    weak var delegate: StickerGridPageDelegate?
    private(set) var sections: [[Sticker]] = []
    private var copiedID: String?
    private var isPlaybackPaused = false
    private let images: StickerImages
    private let layout = StickerGridLayout()
    private let grid: UICollectionView
    private let emptyLabel = UILabel()

    init(images: StickerImages) {
        self.images = images
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        // The keyboard has its own non-overlapping controls, so host scroll-edge blur is inappropriate.
        grid.topEdgeEffect.isHidden = true
        grid.bottomEdgeEffect.isHidden = true
        grid.dataSource = self
        grid.delegate = self
        grid.alwaysBounceVertical = true
        grid.delaysContentTouches = false
        grid.canCancelContentTouches = true
        // The grid only scrolls vertically. Do not let an initial sideways component lock out Y movement.
        grid.isDirectionalLockEnabled = false
        grid.alwaysBounceHorizontal = false
        grid.bouncesHorizontally = false
        grid.register(StickerCell.self, forCellWithReuseIdentifier: StickerCell.reuseID)
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.isHidden = true
        grid.backgroundView = emptyLabel
        addSubview(grid)
        updateRole()
    }

    required init?(coder: NSCoder) { fatalError("Not used in a storyboard") }

    /// A page that is only turning past is out of reach for VoiceOver, and for touches until it is chosen.
    var isCurrent = false { didSet { updateRole() } }

    private func updateRole() {
        isUserInteractionEnabled = isCurrent
        accessibilityElementsHidden = !isCurrent
        grid.accessibilityIdentifier = isCurrent ? "stickerGrid" : nil
        grid.showsVerticalScrollIndicator = isCurrent
    }

    var title: String? {
        get { grid.accessibilityLabel }
        set { grid.accessibilityLabel = newValue }
    }

    /// A page turn has to win over scrolling once it is clearly horizontal.
    func yieldScrolling(to gesture: UIGestureRecognizer) { grid.panGestureRecognizer.require(toFail: gesture) }

    // MARK: Place

    /// Another size can mean other columns and rows. Keep the first visible sticker in view.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard grid.frame != bounds else { return }
        let position = position
        grid.frame = bounds
        guard position.offset > 0 else { return }
        grid.layoutIfNeeded()
        scroll(to: position)
    }

    /// The place last asked for, and the offset that shows it. Reading the place back from the grid
    /// rounds to the start of a row, so each rotation would move a little further up.
    private var requested: (position: GridPosition, offset: CGFloat)?

    var position: GridPosition {
        if let requested, requested.offset == grid.contentOffset.y { return requested.position }
        return named(layout.position(at: grid.contentOffset.y))
    }

    private func remember(_ position: GridPosition) {
        requested = position.anchor == nil ? nil : (named(position), grid.contentOffset.y)
    }

    /// Adds the sticker to a place that only has numbers.
    private func named(_ position: GridPosition) -> GridPosition {
        guard let anchor = position.anchor, anchor.stickerID == nil else { return position }
        var position = position
        position.anchor?.stickerID = sticker(at: IndexPath(item: anchor.item, section: anchor.section))?.id
        return position
    }

    /// The page must be laid out.
    func scroll(to position: GridPosition) {
        isScrolling = false
        let position = GridPosition(offset: position.offset, anchor: position.anchor?.found(in: sections))
        grid.setContentOffset(CGPoint(x: 0, y: layout.offset(for: position)), animated: false)
        remember(position)
    }

    func layOutCells() {
        layoutIfNeeded()
        grid.layoutIfNeeded()
    }

    /// From the first drag until the grid rests.
    private(set) var isScrolling = false

    func stopScrolling() {
        isScrolling = false
        grid.setContentOffset(grid.contentOffset, animated: false)
    }

    func invalidateGrid() { layout.invalidateLayout() }

    // MARK: Content

    /// Fills a page that is still outside the viewport.
    func open(_ sections: [[Sticker]], emptyText: String, at position: GridPosition) {
        // The grid may still be gliding through the list it showed last.
        stopScrolling()
        self.sections = sections
        copiedID = nil
        let position = GridPosition(offset: position.offset, anchor: position.anchor?.found(in: sections))
        updateEmptyText(emptyText)
        grid.reloadData()
        // Measure without creating the top-of-pack cells before restoring Y.
        layout.prepare()
        grid.contentOffset = CGPoint(x: 0, y: layout.offset(for: position))
        // Cell tasks decode missing posters off the main thread. Never read and
        // decode the whole destination viewport inside a pan event.
        grid.layoutIfNeeded()
        remember(position)
    }

    func clear() { open([], emptyText: "", at: GridPosition()) }

    /// Updates the list in view. A list that did not change keeps its cells and running GIFs.
    /// - Parameter animated: move, insert and remove stickers in place when the change allows it.
    func update(_ next: [[Sticker]], emptyText: String, animated: Bool) {
        updateEmptyText(emptyText, isEmpty: next.allSatisfy(\.isEmpty))
        guard next != sections else { return }
        requested = nil
        if animated, let changes = GridChanges<IndexPath>(from: sections, to: next) {
            // The sticker the user acted on passes over the ones making room for it.
            let raised = changes.moved.compactMap { grid.cellForItem(at: $0.from) }
            raised.forEach { $0.layer.zPosition = 1 }
            KeyboardMotion.spring {
                self.grid.performBatchUpdates {
                    self.sections = next
                    self.grid.deleteItems(at: changes.deleted)
                    self.grid.insertItems(at: changes.inserted)
                    for move in changes.moved { self.grid.moveItem(at: move.from, to: move.to) }
                }
            } completion: { _ in raised.forEach { $0.layer.zPosition = 0 } }
        } else if window != nil, let changes = GridChanges<Int>(from: sections, to: next) {
            grid.performBatchUpdates {
                self.sections = next
                self.grid.deleteSections(IndexSet(changes.deleted))
                self.grid.insertSections(IndexSet(changes.inserted))
                for move in changes.moved { self.grid.moveSection(move.from, toSection: move.to) }
            }
        } else {
            sections = next
            grid.reloadData()
        }
    }

    private func updateEmptyText(_ text: String, isEmpty: Bool? = nil) {
        emptyLabel.text = text
        emptyLabel.isHidden = !(isEmpty ?? sections.allSatisfy(\.isEmpty))
    }

    private func sticker(at path: IndexPath) -> Sticker? {
        guard sections.indices.contains(path.section), sections[path.section].indices.contains(path.item) else { return nil }
        return sections[path.section][path.item]
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections.indices.contains(section) ? sections[section].count : 0
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: StickerCell.reuseID, for: indexPath)
        guard let cell = cell as? StickerCell, let sticker = sticker(at: indexPath) else { return cell }
        cell.configure(sticker: sticker, image: images.cachedThumbnail(for: sticker), pixels: images.maximumPixelSize,
                       copied: sticker.id == copiedID)
        cell.setPlaybackPaused(isPlaybackPaused)
        loadPlayback(for: sticker, in: cell)
        loadPoster(for: sticker, in: cell)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? StickerCell else { return }
        cell.resumePlayback()
        if let sticker = sticker(at: indexPath) {
            // A cell that only left the screen for a moment comes back as it was.
            cell.setCopied(sticker.id == copiedID, animated: false)
            loadPlayback(for: sticker, in: cell)
            loadPoster(for: sticker, in: cell)
        }
        delegate?.gridPageDidShowPoster(self)
        cell.setPlaybackPaused(isPlaybackPaused)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        // A reload may already have assigned the same cell to a new visible item.
        guard !collectionView.visibleCells.contains(where: { $0 === cell }) else { return }
        (cell as? StickerCell)?.stopPlayback()
    }

    // MARK: Posters and playback

    private var visibleCells: [StickerCell] { grid.visibleCells.compactMap { $0 as? StickerCell } }

    var showsPoster: Bool { visibleCells.contains(where: \.hasDisplayedImage) }

    /// Decodes on the main thread, so the first frame of a presentation is not an empty grid.
    /// Bounded by item count, not a deadline that exposes a partially populated page.
    func prepareVisiblePosters() {
        for path in grid.indexPathsForVisibleItems.sorted().prefix(64) {
            guard let cell = grid.cellForItem(at: path) as? StickerCell, !cell.hasDisplayedImage,
                  let sticker = sticker(at: path), let poster = images.thumbnail(for: sticker) else { continue }
            cell.imageTask?.cancel(); cell.imageTask = nil
            cell.setPoster(poster)
        }
        delegate?.gridPageDidShowPoster(self)
    }

    var hasVisibleItems: Bool { !grid.indexPathsForVisibleItems.isEmpty }

    private func loadPoster(for sticker: Sticker, in cell: StickerCell) {
        guard cell.imageTask == nil else { return }
        let token = cell.imageToken
        cell.imageTask = Task { [weak self, weak cell, images] in
            let image = await images.thumbnailAsync(for: sticker)
            guard let cell, !Task.isCancelled, cell.imageToken == token else { return }
            cell.setPoster(image)
            if let self { self.delegate?.gridPageDidShowPoster(self) }
        }
    }

    private func loadPlayback(for sticker: Sticker, in cell: StickerCell) {
        guard !isPlaybackPaused, cell.playbackTask == nil else { return }
        let token = cell.imageToken
        // Separate from imageTask: synchronous first-poster preparation cancels
        // thumbnail work, but must not cancel the pending GIF URL resolution.
        cell.playbackTask = Task { [weak cell] in
            let url = await StickerThumbnailDecoder.shared.playbackURL(for: sticker)
            guard let cell, !Task.isCancelled, cell.imageToken == token else { return }
            cell.setPlaybackURL(url)
        }
    }

    /// Scrolling and page turns must not freeze visible animations. GIFPlaybackView skips
    /// clipped and hidden views, and cells that leave the grid stop their own playback.
    func setPlaybackPaused(_ paused: Bool) {
        isPlaybackPaused = paused
        for cell in visibleCells {
            cell.setPlaybackPaused(paused)
            if paused {
                cell.playbackTask?.cancel(); cell.playbackTask = nil
            } else if let path = grid.indexPath(for: cell), let sticker = sticker(at: path) {
                loadPlayback(for: sticker, in: cell)
            }
        }
    }

    // MARK: Interaction

    /// Marks the sticker that was copied last, without rebuilding the grid under a pending scroll gesture.
    func markCopied(_ id: String?) {
        copiedID = id
        for cell in visibleCells { cell.setCopied(cell.stickerID != nil && cell.stickerID == id) }
    }

    func clearHighlights() { visibleCells.forEach { $0.isHighlighted = false } }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let sticker = sticker(at: indexPath) else { return }
        delegate?.gridPage(self, didPick: sticker, asPNG: false)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard isCurrent, let sticker = sticker(at: indexPath), sticker.isAnimated else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [("GIF로 복사", "play.rectangle", false), ("정적 PNG로 복사", "photo", true)].map { title, symbol, asPNG in
                UIAction(title: title, image: UIImage(systemName: symbol)) { _ in
                    guard let self else { return }
                    self.delegate?.gridPage(self, didPick: sticker, asPNG: asPNG)
                }
            })
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { isScrolling = true }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { didStopScrolling() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { didStopScrolling() }

    private func didStopScrolling() {
        isScrolling = false
        delegate?.gridPageDidStopScrolling(self)
    }
}
