import UIKit

protocol PackTabStripDelegate: AnyObject {
    func tabStrip(_ strip: PackTabStrip, didSelect selection: KeyboardSelection)
    /// VoiceOver's replacement for dragging.
    func tabStrip(_ strip: PackTabStrip, movePack id: String, by offset: Int)
    func tabStripWillDragPack(_ strip: PackTabStrip)
    /// Indices count packs only.
    func tabStrip(_ strip: PackTabStrip, previewMoveFrom source: Int, to target: Int)
    /// Saves or reverts the order. The strip must show the result before this returns.
    func tabStrip(_ strip: PackTabStrip, didDragPackCommitting commit: Bool)
    func tabStripDidFinishDrag(_ strip: PackTabStrip)
}

/// The row of tabs, the highlight behind the selected one, and dragging a pack to a new place.
final class PackTabStrip: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    weak var stripDelegate: PackTabStripDelegate?
    /// Holds a lifted tab. The strip itself would clip it.
    weak var liftContainer: UIView?
    /// Covers load only while the keyboard is on screen.
    var loadsPosters = false {
        didSet { if !loadsPosters { buttons.forEach { $0.cancelPoster() } } }
    }

    private struct Drag {
        let button: PackTabButton
        let preview: UIView
        /// The finger's place in the visible part of the strip.
        var viewportX: CGFloat
    }

    private let images: StickerImages
    private let stack = UIStackView()
    private let highlight = PackTabSelectionView()
    private lazy var reorder = UILongPressGestureRecognizer(target: self, action: #selector(handleReorder(_:)))
    private var tabs: [PackTab] = []
    private var selected: KeyboardSelection?
    private var needsReveal = true
    private var lastWidth: CGFloat = 0
    /// How far the highlight had to go when the last page turn started to settle.
    private var highlightTravel: CGFloat = 0
    private var drag: Drag?
    private var dragScrolling: CADisplayLink?
    /// A tab that was let go and is still on its way to its slot.
    private var landing: (button: PackTabButton, preview: UIView)?

    private var buttons: [PackTabButton] { stack.arrangedSubviews.compactMap { $0 as? PackTabButton } }
    private var packButtons: [PackTabButton] { buttons.filter { $0.packID != nil } }
    var isReordering: Bool { drag != nil }

    init(images: StickerImages) {
        self.images = images
        super.init(frame: .zero)
        delegate = self
        showsHorizontalScrollIndicator = false
        delaysContentTouches = false
        canCancelContentTouches = true
        contentInsetAdjustmentBehavior = .never
        for edge in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { edge.isHidden = true }
        accessibilityIdentifier = "keyboardPackStrip"
        stack.axis = .horizontal
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        highlight.isHidden = true
        addSubview(highlight)
        addSubview(stack)
        reorder.minimumPressDuration = 0.35
        reorder.delegate = self
        reorder.cancelsTouchesInView = true
        stack.addGestureRecognizer(reorder)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used in a storyboard") }

    override func touchesShouldCancel(in view: UIView) -> Bool { view is UIControl || super.touchesShouldCancel(in: view) }

    // MARK: Tabs

    /// Keeps the buttons that stay, so their pictures and VoiceOver's focus survive a new order.
    func show(_ tabs: [PackTab], selected: KeyboardSelection) {
        if tabs != self.tabs {
            if Set(tabs.map(\.identifier)) != Set(self.tabs.map(\.identifier)) { needsReveal = true }
            self.tabs = tabs
            let existing = Dictionary(uniqueKeysWithValues: buttons.map { ($0.tab?.identifier, $0) })
            let identifiers = Set(tabs.map(\.identifier))
            for (identifier, button) in existing where identifier.map(identifiers.contains) != true {
                button.cancelPoster()
                button.removeFromSuperview()
            }
            for (index, tab) in tabs.enumerated() {
                let button = existing[tab.identifier] ?? makeButton(for: tab)
                button.tab = tab
                place(button, at: index)
            }
        }
        select(selected)
    }

    private func place(_ button: PackTabButton, at index: Int) {
        let arranged = stack.arrangedSubviews
        guard !arranged.indices.contains(index) || arranged[index] !== button else { return }
        let isNew = button.superview == nil
        stack.removeArrangedSubview(button)
        stack.insertArrangedSubview(button, at: index)
        if isNew { button.widthAnchor.constraint(equalTo: stack.heightAnchor, constant: 4).isActive = true }
    }

    private func makeButton(for tab: PackTab) -> PackTabButton {
        let button = PackTabButton(type: .system)
        let isSelected = tab.selection == selected
        var config = UIButton.Configuration.plain()
        config.cornerStyle = .fixed
        config.background.cornerRadius = 10
        config.background.backgroundColor = .clear
        config.baseForegroundColor = isSelected ? .systemBlue : .secondaryLabel
        config.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)
        let symbol = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        switch tab.selection {
        case .all:
            config.image = UIImage(systemName: "square.grid.2x2", withConfiguration: symbol)
            button.accessibilityHint = "탭하면 모든 스티커를 봐요. 길게 누르면 팩 순서를 되돌릴 수 있어요."
        case .recent:
            config.image = UIImage(systemName: "clock", withConfiguration: symbol)
            button.accessibilityHint = "탭하면 최근에 쓴 스티커를 봐요. 길게 누르면 내역을 비울 수 있어요."
        case .pack(let id):
            config.image = PackTabButton.placeholder
            button.accessibilityHint = "탭하면 이 팩을 열어요. 동작 메뉴에서 순서를 바꿀 수 있어요."
            // VoiceOver has equivalent explicit actions; ordinary long press is reserved for dragging.
            button.accessibilityCustomActions = [("왼쪽으로 이동", -1), ("오른쪽으로 이동", 1)].map { name, offset in
                UIAccessibilityCustomAction(name: name) { [weak self] _ in
                    guard let self else { return false }
                    self.stripDelegate?.tabStrip(self, movePack: id, by: offset)
                    return true
                }
            }
        }
        button.configuration = config
        button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.stripDelegate?.tabStrip(self, didSelect: tab.selection)
        }, for: .touchUpInside)
        return button
    }

    func setMenu(_ menu: UIMenu, for selection: KeyboardSelection) { button(for: selection)?.menu = menu }

    /// New tabs have no frame yet, and moved ones still have their old frame, until the row is laid out.
    func layOutTabs() {
        layoutIfNeeded()
        stack.layoutIfNeeded()
    }

    func clearHighlights() { buttons.forEach { $0.isHighlighted = false } }

    private func button(for selection: KeyboardSelection?) -> PackTabButton? {
        buttons.first { $0.tab?.selection == selection }
    }

    // MARK: Selected tab

    /// Tints the tab and makes it the highlight's destination. The highlight itself moves with
    /// the page, or in the next layout pass.
    func select(_ selection: KeyboardSelection) {
        guard selected != selection else { return }
        for (button, isSelected) in [(button(for: selected), false), (button(for: selection), true)] {
            guard let button else { continue }
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
            UIView.transition(with: button, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                button.configuration?.baseForegroundColor = isSelected ? .systemBlue : .secondaryLabel
                button.layoutIfNeeded()
            }
        }
        selected = selection
        needsReveal = true
    }

    private func frame(of selection: KeyboardSelection?) -> CGRect? {
        guard let button = button(for: selection), button.bounds.width > 0 else { return nil }
        return button.convert(button.bounds, to: self)
    }

    func placeHighlight() {
        guard let frame = frame(of: selected) else { return }
        highlight.isHidden = false
        highlight.frame = frame
    }

    /// Call inside the animation that ends a page turn.
    func settleHighlight() {
        let start = highlight.center.x
        placeHighlight()
        highlightTravel = start - highlight.center.x
    }

    /// - Parameter rest: lets the highlight finish its way while it already follows the next page.
    func stopHighlight(rest: PageSpring?) {
        guard let rest else {
            highlight.layer.removeAllAnimations()
            placeHighlight()
            highlightTravel = 0
            return
        }
        // Between tabs without a spring: a finger was holding it there.
        let held = highlight.center.x
        placeHighlight()
        rest.playRest(of: highlightTravel == 0 ? held - highlight.center.x : highlightTravel, on: highlight.layer)
        highlightTravel = 0
    }

    /// Follows the finger while a page is dragged.
    func moveHighlight(toward target: KeyboardSelection?, progress: CGFloat) {
        guard let from = frame(of: selected) else { return }
        guard let target, let to = frame(of: target) else { highlight.frame = from; return }
        highlight.frame = CGRect(x: from.minX + (to.minX - from.minX) * progress, y: from.minY,
                                 width: from.width + (to.width - from.width) * progress, height: from.height)
    }

    func setNeedsReveal() { needsReveal = true }

    func revealSelectedIfNeeded() {
        guard bounds.width > 0 else { return }
        if bounds.width != lastWidth {
            lastWidth = bounds.width
            needsReveal = true
        }
        guard needsReveal, frame(of: selected) != nil else { return }
        // Someone who is looking for another tab must not be pulled back.
        guard !isDragging, !isDecelerating else { needsReveal = false; return }
        revealSelected()
    }

    /// Call inside an animation block to scroll the strip along with the highlight.
    func revealSelected() {
        guard let rect = frame(of: selected) else { return }
        needsReveal = false
        let minimum = contentOffset.x + 4
        let maximum = contentOffset.x + bounds.width - 4
        if rect.minX < minimum || rect.maxX > maximum {
            contentOffset = CGPoint(x: max(0, min(contentSize.width - bounds.width, rect.midX - bounds.width / 2)), y: 0)
        }
    }

    // MARK: Covers

    private var coverPixels: Int { Int((PackTabButton.coverPoints * max(1, traitCollection.displayScale)).rounded()) }

    private func isVisible(_ button: PackTabButton) -> Bool { button.convert(button.bounds, to: self).intersects(bounds) }

    /// Decodes on the main thread, for the first frame of a presentation.
    func prepareFirstPosters() {
        for button in buttons.filter(isVisible).prefix(24) where !button.posterReady {
            guard let cover = button.tab?.cover, let poster = images.thumbnail(for: cover, pixels: coverPixels) else { continue }
            button.finishPoster(poster)
        }
    }

    func prepareVisiblePosters() {
        guard loadsPosters, bounds.width > 0 else { return }
        for button in buttons {
            guard isVisible(button) else { button.cancelPoster(); continue }
            guard !button.posterReady, button.posterTask == nil, let cover = button.tab?.cover else { continue }
            let pixels = coverPixels
            if let cached = images.cachedThumbnail(for: cover, pixels: pixels) {
                button.finishPoster(cached)
                continue
            }
            button.posterTask = Task { [weak button, images] in
                let image = await images.thumbnailAsync(for: cover, pixels: pixels)
                guard !Task.isCancelled else { return }
                button?.finishPoster(image)
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { prepareVisiblePosters() }

    // MARK: Reordering

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === reorder else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        return pack(at: reorder.location(in: stack)) != nil
    }

    private func pack(at point: CGPoint) -> PackTabButton? { packButtons.first { $0.frame.contains(point) } }

    @objc private func handleReorder(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began: beginDrag()
        case .changed:
            guard drag != nil else { return }
            drag?.viewportX = gesture.location(in: self).x - bounds.minX
            updateDrag()
        case .ended: finishDrag(commit: true, animated: true)
        case .cancelled, .failed: finishDrag(commit: false, animated: true)
        default: break
        }
    }

    private func beginDrag() {
        // Picked up again before it landed: its button is still hidden.
        let isLanding = landing != nil
        endLanding()
        guard let button = pack(at: reorder.location(in: stack)), let liftContainer,
              let preview = button.snapshotView(afterScreenUpdates: isLanding) else { return }
        stripDelegate?.tabStripWillDragPack(self)
        preview.frame = button.convert(button.bounds, to: liftContainer)
        preview.isUserInteractionEnabled = false
        preview.layer.cornerRadius = 12
        preview.backgroundColor = .tertiarySystemFill
        preview.layer.shadowOpacity = 0
        preview.layer.shadowRadius = 6
        preview.layer.shadowOffset = CGSize(width: 0, height: 3)
        liftContainer.addSubview(preview)
        KeyboardMotion.spring(0.3, bounce: 0.2) {
            button.alpha = 0.15
            preview.layer.shadowOpacity = 0.25
            // iOS clips above the keyboard, so the tab lifts downward.
            if KeyboardMotion.travels { preview.transform = CGAffineTransform(translationX: 0, y: 3).scaledBy(x: 1.15, y: 1.15) }
        }
        isScrollEnabled = false
        drag = Drag(button: button, preview: preview, viewportX: reorder.location(in: self).x - bounds.minX)
        let link = CADisplayLink(target: self, selector: #selector(scrollWhileDragging(_:)))
        link.add(to: .main, forMode: .common)
        dragScrolling = link
    }

    @objc private func scrollWhileDragging(_ link: CADisplayLink) {
        guard let drag else { return }
        let edge: CGFloat = 30
        let velocity: CGFloat
        if drag.viewportX < edge { velocity = -180 * min(1, (edge - drag.viewportX) / edge) }
        else if drag.viewportX > bounds.width - edge { velocity = 180 * min(1, (drag.viewportX - bounds.width + edge) / edge) }
        else { return }
        let maximum = max(0, contentSize.width - bounds.width)
        let offset = min(maximum, max(0, contentOffset.x + velocity * min(link.duration, 1 / 30)))
        guard offset != contentOffset.x else { return }
        contentOffset.x = offset
        updateDrag()
    }

    private func updateDrag() {
        guard let drag, let liftContainer else { return }
        let x = bounds.minX + drag.viewportX
        let half = drag.preview.bounds.width / 2
        let visible = min(bounds.maxX - half, max(bounds.minX + half, x))
        drag.preview.center.x = convert(CGPoint(x: visible, y: 0), to: liftContainer).x
        let point = convert(CGPoint(x: x, y: bounds.midY), to: stack)
        let packs = packButtons
        guard let closest = packs.min(by: { abs($0.center.x - point.x) < abs($1.center.x - point.x) }), closest !== drag.button,
              let source = packs.firstIndex(of: drag.button), let target = packs.firstIndex(of: closest),
              let index = stack.arrangedSubviews.firstIndex(of: closest) else { return }
        stripDelegate?.tabStrip(self, previewMoveFrom: source, to: target)
        // Keep the gesture's view and tab hierarchy intact while the finger moves.
        tabs.insert(tabs.remove(at: index + source - target), at: index)
        place(drag.button, at: index)
        let settle = {
            self.layoutIfNeeded()
            self.placeHighlight()
        }
        if KeyboardMotion.travels { KeyboardMotion.spring(0.3, settle) } else { settle() }
    }

    func finishDrag(commit: Bool, animated: Bool = false) {
        dragScrolling?.invalidate()
        dragScrolling = nil
        guard let drag else { return }
        self.drag = nil
        isScrollEnabled = true
        stripDelegate?.tabStrip(self, didDragPackCommitting: commit)
        drop(drag, animated: animated)
        stripDelegate?.tabStripDidFinishDrag(self)
    }

    /// The lifted tab lands in its slot.
    private func drop(_ drag: Drag, animated: Bool) {
        let button = drag.button, preview = drag.preview
        UIView.performWithoutAnimation { liftContainer?.layoutIfNeeded() }
        button.layer.removeAllAnimations()
        guard animated, KeyboardMotion.travels, let liftContainer else {
            preview.removeFromSuperview()
            button.alpha = 1
            return
        }
        // Not zero: UIKit would stop sending it touches.
        button.alpha = 0.02
        landing = (button, preview)
        let slot = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: liftContainer)
        KeyboardMotion.spring(0.35, bounce: 0.15) {
            preview.transform = .identity
            preview.center = slot
            preview.backgroundColor = .clear
            preview.layer.shadowOpacity = 0
            self.placeHighlight()
        } completion: { [weak self] _ in
            if self?.landing?.preview === preview { self?.endLanding() } else { preview.removeFromSuperview() }
        }
    }

    private func endLanding() {
        landing?.preview.removeFromSuperview()
        landing?.button.alpha = 1
        landing = nil
    }
}
