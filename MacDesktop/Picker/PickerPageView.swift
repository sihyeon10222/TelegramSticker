import AppKit

/// A lightweight document owns geometry; only viewport cells exist as AppKit controls.
private final class PickerGridDocument: NSView {
    override var isFlipped: Bool { true }
}

/// One tab of the popup: a scrolling grid that keeps views only for what is visible.
@MainActor
final class PickerPageView: NSScrollView {
    /// Restored at the first layout with a real size.
    var pendingScrollOffset: Double?
    var onScrollPosition: ((CGFloat) -> Void)?
    var onScrollEvent: ((NSEvent) -> Void)?
    var onSwipeEvent: ((NSEvent) -> Void)?
    var onMagnifyEvent: ((NSEvent) -> Void)?
    private let sections: [PickerSection]
    private let stickers: [DesktopSticker]
    private let copy: (String) -> Void
    private let document = PickerGridDocument()
    private var geometry: PickerGridGeometry?
    private var cellTarget: CGFloat = 72
    private var cells: [Int: PickerMediaButton] = [:]
    private var titles: [Int: NSTextField] = [:]
    private var spare: [PickerMediaButton] = []
    /// The sticker the arrow keys have reached. A number, because cells are reused while scrolling.
    private var focused: Int?
    private var scrolling = false
    private var zooming = false
    private var resizing = false
    private var updating = false
    private var scrollResume: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    var stickerIDs: [String] { stickers.map(\.id) }
    var focusedCell: NSView? { focused.flatMap { cells[$0] } }
    private var playbackSuspended: Bool { scrolling || zooming || resizing }

    init(sections: [PickerSection], copy: @escaping (String) -> Void) {
        self.sections = sections; self.stickers = sections.flatMap(\.stickers); self.copy = copy
        super.init(frame: .zero)
        wantsLayer = true
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        scrollerStyle = .overlay
        documentView = document
        contentView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updatePreviews()
                if !self.scrolling { self.saveScrollPosition() }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func showEmpty(_ view: PickerEmptyView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            view.centerYAnchor.constraint(equalTo: document.centerYAnchor),
            view.widthAnchor.constraint(lessThanOrEqualTo: document.widthAnchor, constant: -32)
        ])
    }

    // MARK: Events

    override func magnify(with event: NSEvent) { onMagnifyEvent?(event) }
    override func scrollWheel(with event: NSEvent) { onScrollEvent?(event) }
    override func swipe(with event: NSEvent) { onSwipeEvent?(event) }

    func scrollVertically(with event: NSEvent) {
        scrolling = true
        scrollResume?.cancel()
        updatePlayback()
        super.scrollWheel(with: event)
        scrollResume = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let self else { return }
            self.scrolling = false
            self.saveScrollPosition()
            self.updatePreviews()
        }
    }

    // MARK: Keyboard

    /// The first key press starts at the first sticker that is fully visible.
    func moveFocus(_ direction: PickerGridGeometry.Direction) {
        let next = focused.map { geometry?.sticker(direction, of: $0) ?? $0 } ?? firstVisibleSticker
        guard let next, let frame = geometry?.frame(ofSticker: next) else { return }
        focused = next
        // The first row brings its pack title along.
        document.scrollToVisible(frame.insetBy(dx: 0, dy: next < (geometry?.columns ?? 0) ? -20 : -PickerGridGeometry.spacing))
        updatePreviews()
        if let cell = cells[next] { NSAccessibility.post(element: cell, notification: .focusedUIElementChanged) }
    }

    func copyFocused() {
        if let focused { copy(stickers[focused].id) }
    }

    func clearFocus() {
        focused = nil
        cells.values.forEach { $0.showsFocusRing = false }
    }

    private var firstVisibleSticker: Int? {
        let visible = documentVisibleRect
        return cells.filter { visible.contains($0.value.frame) }.keys.min() ?? cells.keys.min()
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        if let offset = pendingScrollOffset, contentView.bounds.width > 1, contentView.bounds.height > 1 {
            measure()
            pendingScrollOffset = nil
            scroll(to: offset.isFinite ? offset : 0)
        }
        updatePreviews()
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updatePreviews() }
    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        resizing = true
        updatePlayback()
    }
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        resizing = false
        updatePreviews()
    }

    func saveScrollPosition() {
        if pendingScrollOffset == nil { onScrollPosition?(contentView.bounds.minY) }
    }

    func setCellTarget(_ value: CGFloat) {
        guard cellTarget != value else { return }
        cellTarget = value
        guard let geometry,
              PickerGridGeometry.columns(width: geometry.width, cellTarget: value) != geometry.columns else { return }
        // Preserve the first visible sticker and its position within the viewport.
        let visible = documentVisibleRect
        let anchor = cells.filter { $0.value.frame.intersects(visible) }.min { $0.key < $1.key }
        let offset = anchor.map { $0.value.frame.minY - visible.minY } ?? 0
        self.geometry = nil
        measure()
        if let anchor, let frame = self.geometry?.frame(ofSticker: anchor.key) { scroll(to: frame.minY - offset) }
        updatePreviews()
    }

    private func scroll(to offset: CGFloat) {
        let limit = max(0, (geometry?.height ?? 0) - contentView.bounds.height)
        contentView.scroll(to: NSPoint(x: 0, y: min(max(0, offset), limit)))
        reflectScrolledClipView(contentView)
    }

    private func measure() {
        let width = max(1, contentView.bounds.width)
        if geometry?.width != width {
            geometry = PickerGridGeometry(sections: sections, width: width, cellTarget: cellTarget)
        }
        let size = NSSize(width: width, height: max(geometry?.height ?? 0, contentView.bounds.height))
        if document.frame.size != size { document.setFrameSize(size) }
    }

    // MARK: Visible cells

    func setZooming(_ value: Bool) {
        zooming = value
        updatePlayback()
        if !value { updatePreviews() }
    }

    func stopPreviews() {
        saveScrollPosition()
        scrollResume?.cancel()
        cells.values.forEach { $0.setPreviewVisible(false) }
    }

    private func updatePlayback() {
        cells.values.forEach { $0.setPlaybackSuspended(playbackSuspended) }
    }

    func updatePreviews() {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        measure()
        guard window != nil, let geometry else { return }
        let visible = documentVisibleRect.insetBy(dx: 0, dy: -(geometry.cellSide + PickerGridGeometry.spacing))
        updateCells(geometry.stickers(from: visible.minY, to: visible.maxY))
        updateTitles(geometry.titles(from: visible.minY, to: visible.maxY))
    }

    private func updateCells(_ frames: [Int: CGRect]) {
        for index in Array(cells.keys) where frames[index] == nil {
            guard let cell = cells.removeValue(forKey: index) else { continue }
            cell.setPreviewVisible(false); cell.removeFromSuperview()
            if spare.count < 24 { spare.append(cell) }
        }
        for (index, frame) in frames {
            let cell = cells[index] ?? addCell(index)
            cell.frame = frame
            cell.showsFocusRing = index == focused
            cell.setPlaybackSuspended(playbackSuspended)
            cell.setPreviewVisible(true)
        }
    }

    private func addCell(_ index: Int) -> PickerMediaButton {
        let cell = spare.popLast() ?? PickerMediaButton(sticker: nil, target: self, action: #selector(copySelected(_:)))
        // The page moves the focus itself, also to stickers that have no view yet.
        cell.refusesFirstResponder = true
        cell.configure(sticker: stickers[index])
        cells[index] = cell
        document.addSubview(cell)
        return cell
    }

    private func updateTitles(_ frames: [Int: CGRect]) {
        for index in Array(titles.keys) where frames[index] == nil {
            titles.removeValue(forKey: index)?.removeFromSuperview()
        }
        for (index, frame) in frames { (titles[index] ?? addTitle(index)).frame = frame }
    }

    private func addTitle(_ index: Int) -> NSTextField {
        let label = NSTextField(labelWithString: sections[index].title ?? "")
        label.font = .boldSystemFont(ofSize: 12); label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        titles[index] = label
        document.addSubview(label)
        return label
    }

    @objc private func copySelected(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { copy(id) }
    }
}
