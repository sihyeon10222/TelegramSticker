import AppKit

/// Only pack tabs participate; the all/recent controls keep their fixed positions.
@MainActor
final class PickerPackTabStrip: NSStackView {
    static let pasteboardType = NSPasteboard.PasteboardType("com.sihyeon.TelegramSticker.picker-pack")
    var onBeginDrag: (() -> Void)?
    var onEndDrag: (() -> Void)?
    var onMovePack: ((String, Int) -> Bool)?
    private var insertionX: CGFloat? { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([Self.pasteboardType])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let x = insertionX else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 1, y: 3, width: 2, height: max(0, bounds.height - 6)),
                     xRadius: 1, yRadius: 1).fill()
    }
    private func source(for sender: NSDraggingInfo) -> PickerPackTabButton? {
        guard let source = sender.draggingSource as? PickerPackTabButton, source.tabStrip === self,
              let id = source.identifier?.rawValue,
              sender.draggingPasteboard.string(forType: Self.pasteboardType) == id,
              sender.draggingSourceOperationMask.contains(.move) else { return nil }
        return source
    }
    private func insertion(for sender: NSDraggingInfo, source: PickerPackTabButton) -> Int {
        let point = convert(sender.draggingLocation, from: nil)
        let others = arrangedSubviews.compactMap { $0 as? PickerPackTabButton }.filter { $0 !== source }
        let index = others.firstIndex(where: { point.x < $0.frame.midX }) ?? others.count
        if index < others.count { insertionX = others[index].frame.minX - spacing / 2 }
        else { insertionX = (others.last ?? source).frame.maxX + spacing / 2 }
        return index
    }
    private func updateDrop(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let source = source(for: sender) else { insertionX = nil; return [] }
        if let scroll = enclosingScrollView {
            let clip = scroll.contentView
            let point = convert(sender.draggingLocation, from: nil)
            let visible = visibleRect
            let delta: CGFloat = point.x < visible.minX + 22 ? -12 : point.x > visible.maxX - 22 ? 12 : 0
            let x = min(max(0, clip.bounds.minX + delta), max(0, bounds.width - clip.bounds.width))
            if x != clip.bounds.minX {
                clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
                scroll.reflectScrolledClipView(clip)
            }
        }
        _ = insertion(for: sender, source: source)
        return .move
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func wantsPeriodicDraggingUpdates() -> Bool { true }
    override func draggingExited(_ sender: NSDraggingInfo?) { insertionX = nil }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { source(for: sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { insertionX = nil }
        guard let source = source(for: sender), let id = source.identifier?.rawValue,
              visibleRect.contains(convert(sender.draggingLocation, from: nil)) else { return false }
        return onMovePack?(id, insertion(for: sender, source: source)) ?? false
    }
    func finishDragging() {
        insertionX = nil
        onEndDrag?()
    }
}

@MainActor
final class PickerPackTabButton: PickerMediaButton, NSDraggingSource {
    weak var tabStrip: PickerPackTabStrip?
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window, let tabStrip, let id = identifier?.rawValue else {
            super.mouseDown(with: event); return
        }
        highlight(true)
        defer { highlight(false) }
        let start = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                          inMode: .eventTracking, dequeue: true) {
            guard self.window === window, window.isVisible else { return }
            if next.type == .leftMouseUp {
                if bounds.contains(convert(next.locationInWindow, from: nil)) { performClick(nil) }
                return
            }
            let point = next.locationInWindow
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { continue }
            highlight(false)
            let image = NSImage(size: bounds.size)
            if let bitmap = bitmapImageRepForCachingDisplay(in: bounds) {
                cacheDisplay(in: bounds, to: bitmap)
                image.addRepresentation(bitmap)
            }
            let item = NSPasteboardItem()
            item.setString(id, forType: PickerPackTabStrip.pasteboardType)
            let draggingItem = NSDraggingItem(pasteboardWriter: item)
            draggingItem.setDraggingFrame(bounds, contents: image)
            tabStrip.onBeginDrag?()
            alphaValue = 0.35
            beginDraggingSession(with: [draggingItem], event: event, source: self)
            return
        }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        alphaValue = 1
        tabStrip?.finishDragging()
    }
}
