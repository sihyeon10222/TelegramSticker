import AppKit
import QuartzCore

/// AppKit-only UI: Catalyst's SwiftUI image cannot host macOS NSHostingView.
@MainActor
final class PickerContentView: NSView, NSMenuDelegate {
    /// Returns what went wrong, or nil after a successful copy.
    var onCopy: ((String) -> String?)?
    var onCopied: (() -> Void)?
    var onOpenLibrary: (() -> Void)?
    private let model: PickerModel
    private let tabs = PickerPackTabStrip(frame: .zero)
    private let tabScroll = NSScrollView()
    private let viewport = PickerViewport()
    private let gestures = PickerSwipeHandler()
    private var tabObserver: NSObjectProtocol?
    private let problem = NSTextField(wrappingLabelWithString: "")
    private var libraryProblem: String?
    private var copyProblem: String? { didSet { updateProblem() } }
    private var current: PickerPageView!
    private var incoming: PickerPageView?
    private var incomingID: String?
    private var incomingStep = 0
    private var dragging = false
    private var settling = false
    private var transitionToken = 0
    private var settlementCommits = false
    private var needsRevealTab = true
    private var dragConsumed: CGFloat = 0
    private var pinching = false
    private var pinchStart: CGFloat = 72
    private var pinchScale: CGFloat = 1
    private var reorderingPacks = false
    private var packOrderChanged = false
    private var trackingRecentMenu = false

    init(model: PickerModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        tabs.orientation = .horizontal; tabs.spacing = 6
        tabs.onBeginDrag = { [weak self] in self?.beginPackReordering() }
        tabs.onEndDrag = { [weak self] in self?.endPackReordering() }
        tabs.onMovePack = { [weak self] id, index in
            guard let self else { return false }
            let previous = self.model.packs.map(\.id)
            guard self.model.movePack(id, to: index) else { return false }
            self.packOrderChanged = previous != self.model.packs.map(\.id)
            return true
        }
        tabScroll.drawsBackground = false; tabScroll.hasHorizontalScroller = false
        tabScroll.documentView = tabs
        tabs.translatesAutoresizingMaskIntoConstraints = false
        viewport.wantsLayer = true; viewport.layer?.masksToBounds = true
        problem.font = .systemFont(ofSize: 11); problem.textColor = .systemOrange
        problem.isHidden = true
        let stack = NSStackView(views: [tabScroll, viewport, problem])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PickerGridGeometry.spacing),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PickerGridGeometry.spacing),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: PickerGridGeometry.spacing),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -PickerGridGeometry.spacing),
            tabScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tabScroll.heightAnchor.constraint(equalToConstant: 40),
            tabs.heightAnchor.constraint(equalTo: tabScroll.contentView.heightAnchor),
            tabs.leadingAnchor.constraint(equalTo: tabScroll.contentView.leadingAnchor),
            tabs.topAnchor.constraint(equalTo: tabScroll.contentView.topAnchor),
            viewport.widthAnchor.constraint(equalTo: stack.widthAnchor),
            viewport.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            problem.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        current = makePage(id: model.selected)
        viewport.addSubview(current)
        gestures.onDrag = { [weak self] offset in self?.dragPage(offset: offset) }
        gestures.onEndDrag = { [weak self] offset, velocity, cancelled in self?.endDrag(offset: offset, velocity: velocity, cancelled: cancelled) }
        gestures.onChangePack = { [weak self] step in self?.changePack(by: step) }
        gestures.onVerticalScroll = { [weak self] event in self?.current.scrollVertically(with: event) }
        viewport.onScrollEvent = { [weak self] event in self?.gestures.scrollWheel(with: event) }
        viewport.onSwipeEvent = { [weak self] event in self?.gestures.swipe(with: event) }
        viewport.onMagnifyEvent = { [weak self] event in self?.magnify(with: event) }
        tabScroll.contentView.postsBoundsChangedNotifications = true
        tabObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: tabScroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTabPreviews() }
        }
        buildTabs()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let tabObserver { NotificationCenter.default.removeObserver(tabObserver) } }
    override func layout() {
        super.layout()
        if current.frame.size != viewport.bounds.size {
            // Resizing cancels an unfinished turn and preserves the selected pack.
            transitionToken += 1
            current.layer?.removeAllAnimations()
            incoming?.removeFromSuperview(); incoming = nil; incomingID = nil
            dragging = false; settling = false
            current.frame = viewport.bounds
            current.setZooming(pinching)
        }
        if !dragging && !settling { current.frame = viewport.bounds }
        current.layoutSubtreeIfNeeded()
        current.updatePreviews()
        updateTabPreviews()
        if needsRevealTab && tabScroll.bounds.width > 0 {
            tabs.layoutSubtreeIfNeeded()
            revealSelectedTab(); needsRevealTab = false
        }
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { true }
    /// VoiceOver follows the arrow keys to the sticker they reached.
    override var accessibilityFocusedUIElement: Any? { current.focusedCell ?? super.accessibilityFocusedUIElement }
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { super.keyDown(with: event); return }
        switch event.specialKey {
        case .leftArrow: moveFocus(.left)
        case .rightArrow: moveFocus(.right)
        case .upArrow: moveFocus(.up)
        case .downArrow: moveFocus(.down)
        case .carriageReturn, .enter: copyFocused(event)
        default:
            if event.characters == " " { copyFocused(event) } else { super.keyDown(with: event) }
        }
    }
    private func moveFocus(_ direction: PickerGridGeometry.Direction) {
        interruptSettlement()
        current.moveFocus(direction)
    }
    private func copyFocused(_ event: NSEvent) {
        if !event.isARepeat { current.copyFocused() }
    }

    // MARK: State

    var isTrackingTabInteraction: Bool { reorderingPacks || trackingRecentMenu }
    var isInteracting: Bool { dragging || settling || pinching || isTrackingTabInteraction }

    private func beginPackReordering() {
        interruptSettlement()
        reorderingPacks = true; packOrderChanged = false
        needsRevealTab = false
        current.setZooming(true)
        tabs.arrangedSubviews.forEach { ($0 as? PickerMediaButton)?.setPlaybackSuspended(true) }
    }
    private func endPackReordering() {
        let tabOrigin = tabScroll.contentView.bounds.origin
        reorderingPacks = false
        if packOrderChanged {
            packOrderChanged = false
            buildTabs()
            if model.selected == "all" { reloadCurrentPage() }
        }
        // The shortcut can close the popup during the drag; the new page and tabs must not play unseen.
        guard window?.isVisible == true else { suspendPreviews(); return }
        resumePreviews()
        needsRevealTab = false
        tabs.layoutSubtreeIfNeeded()
        tabScroll.contentView.scroll(to: tabOrigin)
        tabScroll.reflectScrolledClipView(tabScroll.contentView)
    }
    private func reloadCurrentPage() {
        current.stopPreviews(); current.removeFromSuperview()
        current = makePage(id: model.selected)
        viewport.addSubview(current)
        needsLayout = true
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items.first?.isEnabled = !model.recent.isEmpty
    }
    func menuWillOpen(_ menu: NSMenu) {
        trackingRecentMenu = true
        interruptSettlement()
    }
    func menuDidClose(_ menu: NSMenu) { trackingRecentMenu = false }
    @objc private func clearRecentStickers(_ sender: NSMenuItem) {
        interruptSettlement()
        let showingRecent = model.selected == "recent"
        if showingRecent { current.stopPreviews(); current.removeFromSuperview() }
        model.clearRecent()
        if showingRecent {
            current = makePage(id: "recent")
            viewport.addSubview(current)
            needsLayout = true
        }
    }

    func setLibraryProblem(_ text: String?) {
        guard libraryProblem != text else { return }
        libraryProblem = text
        updateProblem()
        // Before the first load the page itself explains the problem.
        if !model.isLoaded { reloadCurrentPage() }
    }
    private func updateProblem() {
        let text = copyProblem ?? (model.isLoaded ? libraryProblem : nil)
        problem.stringValue = text ?? ""
        problem.isHidden = text == nil
    }
    private func copy(_ id: String) {
        copyProblem = onCopy?(id)
        guard copyProblem == nil else { return }
        model.record(id)
        if let window {
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                .announcement: "복사했어요", .priority: NSAccessibilityPriorityLevel.high.rawValue
            ])
        }
        onCopied?()
    }
    private func select(_ id: String) {
        model.select(id)
        copyProblem = nil
    }

    func load(_ library: DesktopSnapshot) {
        interruptSettlement()
        current.stopPreviews()
        current.removeFromSuperview()
        incoming?.stopPreviews(); incoming?.removeFromSuperview(); incoming = nil; incomingID = nil
        model.load(library)
        updateProblem()
        current = makePage(id: model.selected)
        viewport.addSubview(current)
        buildTabs()
        resumePreviews()
    }

    func suspendPreviews() {
        let destination = tabDestination
        interruptSettlement()
        // Closing mid-gesture delivers no end event. Unfinished state would keep the
        // next opening misplaced and block library updates.
        if dragging {
            incoming?.stopPreviews(); incoming?.removeFromSuperview()
            incoming = nil; incomingID = nil
            current.frame = viewport.bounds
            dragging = false; dragConsumed = 0
        }
        pinching = false
        // A tab click passes through the packs in between; keep the one that was clicked.
        if let destination, destination != model.selected, model.choices.contains(destination) {
            current.stopPreviews(); current.removeFromSuperview()
            select(destination)
            current = makePage(id: destination)
            viewport.addSubview(current)
            updateTabs()
            needsLayout = true
        }
        copyProblem = nil
        current.saveScrollPosition()
        current.clearFocus()
        current.setZooming(true)
        tabs.arrangedSubviews.forEach { ($0 as? PickerMediaButton)?.setPlaybackSuspended(true) }
    }
    func resumePreviews() {
        if model.selected == "recent", current.stickerIDs != model.sections(for: "recent").flatMap(\.stickers).map(\.id) {
            current.removeFromSuperview()
            current = makePage(id: model.selected)
            viewport.addSubview(current)
        }
        current.setZooming(false)
        tabs.arrangedSubviews.forEach { ($0 as? PickerMediaButton)?.setPlaybackSuspended(false) }
        needsRevealTab = true
        needsLayout = true
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            model.setCellTarget(model.cellTarget, persist: true)
            current?.stopPreviews(); incoming?.stopPreviews()
        }
        super.viewWillMove(toWindow: newWindow)
    }
    func zoom(by step: Int) {
        interruptSettlement()
        pinching = false
        current.setZooming(true)
        applyCellTarget(model.cellTarget * pow(1.15, CGFloat(step)), persist: true)
        current.setZooming(false)
    }
    override func magnify(with event: NSEvent) {
        if !pinching {
            interruptSettlement()
            pinching = true; pinchStart = model.cellTarget; pinchScale = 1
            current.setZooming(true)
        }
        let sizes = PickerModel.cellSizes
        pinchScale = min(sizes.upperBound / pinchStart, max(sizes.lowerBound / pinchStart, pinchScale * max(0.1, 1 + event.magnification)))
        let ending = event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.phase.isEmpty
        applyCellTarget(event.phase.contains(.cancelled) ? pinchStart : pinchStart * pinchScale, persist: ending)
        if ending { pinching = false; current.setZooming(false) }
    }
    private func applyCellTarget(_ size: CGFloat, persist: Bool) {
        model.setCellTarget(size, persist: persist)
        current.setCellTarget(model.cellTarget)
        incoming?.setCellTarget(model.cellTarget)
    }
    private func makePage(id: String) -> PickerPageView {
        let page = PickerPageView(sections: model.sections(for: id), copy: { [weak self] id in self?.copy(id) })
        var emptyState = model.emptyState(for: id)
        if emptyState == .loading, let libraryProblem { emptyState = .unavailable(libraryProblem) }
        if let emptyState {
            page.showEmpty(PickerEmptyView(state: emptyState, openLibrary: { [weak self] in self?.onOpenLibrary?() }))
        }
        page.setCellTarget(model.cellTarget)
        page.frame = viewport.bounds
        page.pendingScrollOffset = model.defaults.double(forKey: "mac.pickerScroll.v1." + id)
        page.onScrollPosition = { [weak model] offset in
            guard let model, model.isLoaded else { return }
            model.defaults.set(Double(offset), forKey: "mac.pickerScroll.v1." + id)
        }
        page.onMagnifyEvent = { [weak self] event in self?.magnify(with: event) }
        page.onScrollEvent = { [weak self] event in self?.gestures.scrollWheel(with: event) }
        page.onSwipeEvent = { [weak self] event in self?.gestures.swipe(with: event) }
        return page
    }
    func changePack(by step: Int) {
        interruptSettlement()
        if let id = model.choice(step) { selectPack(id: id) }
    }
    private func prepareIncoming(step: Int, suspendPlayback: Bool = false) -> Bool {
        guard let id = model.choice(step) else { return false }
        if incomingID != id {
            incoming?.removeFromSuperview()
            incoming = makePage(id: id); incomingID = id; incomingStep = step
            if let incoming {
                incoming.setZooming(suspendPlayback)
                incoming.frame.origin.x = CGFloat(step) * viewport.bounds.width
                viewport.addSubview(incoming)
                incoming.layoutSubtreeIfNeeded(); incoming.updatePreviews()
            }
        }
        return true
    }
    private func dragPage(offset: CGFloat) {
        interruptSettlement()
        if !dragging { dragConsumed = 0 }
        dragging = true
        let width = max(1, viewport.bounds.width)
        var residual = offset - dragConsumed
        // Consume complete pages while contact continues; preserve the remaining
        // displacement so the next page follows the same continuous gesture.
        while abs(residual) >= width {
            let step = residual < 0 ? 1 : -1
            guard prepareIncoming(step: step), let next = incoming, let id = incomingID else { break }
            current.stopPreviews(); current.removeFromSuperview()
            current = next; current.frame = viewport.bounds
            select(id)
            incoming = nil; incomingID = nil
            dragConsumed -= CGFloat(step) * width
            residual = offset - dragConsumed
            updateTabs()
        }
        let step = residual < 0 ? 1 : -1
        let available = prepareIncoming(step: step)
        let movement = available ? max(-width, min(width, residual)) : residual * 0.55 * width / (width + 0.55 * abs(residual))
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        current.frame.origin.x = reduced ? 0 : movement
        if available { incoming?.frame.origin.x = reduced ? CGFloat(step) * width : movement + CGFloat(step) * width }
        else { incoming?.removeFromSuperview(); incoming = nil; incomingID = nil }
    }
    private func endDrag(offset: CGFloat, velocity: CGFloat, cancelled: Bool) {
        guard !settling else { return }
        let residual = offset - dragConsumed
        dragging = false; dragConsumed = 0
        let step = residual < 0 ? 1 : -1
        let projected = residual + velocity * 0.18
        let commit = !cancelled && projected * CGFloat(-step) > viewport.bounds.width * 0.28
        if commit, prepareIncoming(step: step) { settle(commit: true, velocity: velocity) }
        else { settle(commit: false, velocity: velocity) }
    }
    private func selectPack(id: String, viaTab: Bool = false) {
        interruptSettlement()
        guard id != model.selected, let new = model.choices.firstIndex(of: id) else { return }
        let old = model.choices.firstIndex(of: model.selected) ?? 0
        let distance = abs(new - old)
        if viaTab, distance > 1, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Traverse each intervening pack without a spring stop at every page.
            let duration = max(0.024, min(0.07, 0.42 / Double(distance - 1)))
            advanceTabSelection(to: id, duration: duration)
            return
        }
        incoming?.removeFromSuperview()
        incoming = makePage(id: id); incomingID = id; incomingStep = new > old ? 1 : -1
        incoming!.frame.origin.x = CGFloat(incomingStep) * viewport.bounds.width
        viewport.addSubview(incoming!)
        incoming!.layoutSubtreeIfNeeded(); incoming!.updatePreviews()
        settle(commit: true, duration: viaTab ? 0.18 : nil)
    }
    /// Set only while a tab click still has packs to pass before its target.
    private var tabDestination: String?
    private func advanceTabSelection(to id: String, duration: TimeInterval) {
        guard let old = model.choices.firstIndex(of: model.selected),
              let new = model.choices.firstIndex(of: id), old != new,
              prepareIncoming(step: new > old ? 1 : -1, suspendPlayback: true) else { return }
        current.setZooming(true)
        incoming?.setZooming(true)
        let last = abs(new - old) == 1
        tabDestination = last ? nil : id
        settle(commit: true, duration: last ? 0.14 : duration, continuation: last ? nil : { [weak self] in
            self?.advanceTabSelection(to: id, duration: duration)
        })
    }
    private func interruptSettlement() {
        guard settling else { return }
        tabDestination = nil
        transitionToken += 1
        current.layer?.removeAllAnimations()
        incoming?.layer?.removeAllAnimations()
        if settlementCommits, let incoming, let id = incomingID {
            current.stopPreviews(); current.removeFromSuperview()
            current = incoming
            select(id)
            updateTabs()
        } else { incoming?.stopPreviews(); incoming?.removeFromSuperview() }
        incoming = nil; incomingID = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            current.animator().setFrameOrigin(.zero)
        }
        current.frame = viewport.bounds
        current.setZooming(false)
        settling = false; dragging = false
    }
    private func settle(commit: Bool, velocity: CGFloat = 0, duration: TimeInterval? = nil, continuation: (() -> Void)? = nil) {
        settlementCommits = commit
        settling = true
        transitionToken += 1
        let token = transitionToken
        let width = viewport.bounds.width
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let finish: () -> Void = { [weak self] in
            guard let self, token == self.transitionToken else { return }
            if commit, let incoming = self.incoming, let id = self.incomingID {
                self.current.stopPreviews(); self.current.removeFromSuperview()
                self.current = incoming
                self.select(id)
                self.updateTabs()
            } else { self.incoming?.stopPreviews(); self.incoming?.removeFromSuperview() }
            self.incoming = nil; self.incomingID = nil
            self.current.frame = self.viewport.bounds
            if continuation == nil { self.current.setZooming(false) }
            self.current.updatePreviews()
            self.settling = false; self.dragging = false
            continuation?()
        }
        if reduced { finish(); return }
        // Clicks pass intermediate pages at constant speed; swipes retain their release spring.
        let destination = commit ? -CGFloat(incomingStep) * width : 0
        let start = current.frame.origin.x
        let animation: CABasicAnimation
        if let duration {
            animation = CABasicAnimation(keyPath: "position.x")
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: continuation == nil ? .easeOut : .linear)
        } else {
            let spring = CASpringAnimation(keyPath: "position.x")
            spring.mass = 1; spring.stiffness = 300; spring.damping = 34
            let remaining = destination - start
            spring.initialVelocity = abs(remaining) > 1 ? max(-20, min(20, velocity / remaining)) : 0
            spring.duration = spring.settlingDuration
            animation = spring
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let currentPosition = current.layer?.position.x ?? 0
        let incomingPosition = incoming?.layer?.position.x ?? 0
        current.setFrameOrigin(NSPoint(x: destination, y: 0))
        incoming?.setFrameOrigin(NSPoint(x: destination + CGFloat(incomingStep) * width, y: 0))
        CATransaction.commit()
        animation.fromValue = currentPosition
        animation.toValue = currentPosition + destination - start
        current.layer?.add(animation, forKey: "pageSpring")
        if let incoming {
            let next = animation.copy() as! CABasicAnimation
            next.fromValue = incomingPosition
            next.toValue = incomingPosition + destination - start
            incoming.layer?.add(next, forKey: "pageSpring")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + animation.duration) {
            MainActor.assumeIsolated { finish() }
        }
    }
    private func buildTabs() {
        for view in tabs.arrangedSubviews { tabs.removeArrangedSubview(view); view.removeFromSuperview() }
        for (id, label, symbol) in [("all", "전체", "square.grid.2x2"), ("recent", "최근 사용", "clock")] {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: #selector(selectTab(_:)))
            configureTab(button, id: id, label: label)
            if id == "recent" {
                let menu = NSMenu()
                menu.autoenablesItems = false; menu.delegate = self
                let clear = NSMenuItem(title: "최근 사용 내역 지우기", action: #selector(clearRecentStickers(_:)), keyEquivalent: "")
                clear.target = self
                clear.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
                menu.addItem(clear)
                button.menu = menu
            }
        }
        for pack in model.packs {
            let button = PickerPackTabButton(sticker: pack.stickers.first, target: self, action: #selector(selectTab(_:)))
            button.tabStrip = tabs
            configureTab(button, id: pack.id, label: pack.title)
        }
        updateTabs()
    }
    private func configureTab(_ button: NSButton, id: String, label: String) {
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.toolTip = label; button.setAccessibilityLabel(label)
        button.setAccessibilityRole(.radioButton)
        button.isBordered = false; button.wantsLayer = true
        button.layer?.cornerRadius = 10
        tabs.addArrangedSubview(button)
        button.widthAnchor.constraint(equalToConstant: 40).isActive = true
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
    }
    private func updateTabs() {
        for button in tabs.arrangedSubviews.compactMap({ $0 as? NSButton }) {
            let selected = button.identifier?.rawValue == model.selected
            button.state = selected ? .on : .off
            button.setAccessibilityValue(selected ? 1 : 0)
            button.contentTintColor = selected ? .controlAccentColor : .secondaryLabelColor
            button.layer?.backgroundColor = selected ? NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor : nil
            button.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor
            button.layer?.borderWidth = selected ? 1 : 0
        }
        needsRevealTab = true; needsLayout = true
    }
    private func updateTabPreviews() {
        guard window != nil else { return }
        let visible = tabScroll.documentVisibleRect
        for button in tabs.arrangedSubviews.compactMap({ $0 as? PickerMediaButton }) {
            button.setPreviewVisible(button.frame.intersects(visible))
        }
    }
    private func revealSelectedTab() {
        if let selected = tabs.arrangedSubviews.first(where: { $0.identifier?.rawValue == model.selected }) {
            tabs.scrollToVisible(selected.frame.insetBy(dx: -6, dy: 0))
        }
    }
    @objc private func selectTab(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { selectPack(id: id, viaTab: true) }
    }
}

/// A stationary event surface keeps gesture tracking stable as pages slide under the pointer.
private final class PickerViewport: NSView {
    var onScrollEvent: ((NSEvent) -> Void)?
    var onSwipeEvent: ((NSEvent) -> Void)?
    var onMagnifyEvent: ((NSEvent) -> Void)?
    override func magnify(with event: NSEvent) { onMagnifyEvent?(event) }
    override func scrollWheel(with event: NSEvent) { onScrollEvent?(event) }
    override func swipe(with event: NSEvent) { onSwipeEvent?(event) }
}
