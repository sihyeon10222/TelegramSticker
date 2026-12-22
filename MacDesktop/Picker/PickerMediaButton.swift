import AppKit
import QuartzCore

/// Clicks continue to the enclosing button.
private final class PickerPreviewImage: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One sticker: its poster first, then its animation in a resolution that suits the size shown.
@MainActor
class PickerMediaButton: NSButton {
    /// Up to this size the small playback copy is sharp enough, as in the app's own grid.
    private static let playbackPixels = 128
    private let preview = PickerPreviewImage()
    private var sticker: DesktopSticker?
    private var previewVisible = false
    private var suspended = false
    private var posterTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var clip: PickerClip?
    /// Kept while paused, so an animation continues where it stopped.
    private var position = 0.0
    var showsFocusRing = false {
        didSet {
            guard showsFocusRing != oldValue else { return }
            wantsLayer = true
            layer?.cornerRadius = 8
            layer?.borderWidth = showsFocusRing ? 3 : 0
            layer?.borderColor = NSColor.keyboardFocusIndicatorColor.cgColor
        }
    }

    init(sticker: DesktopSticker?, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.target = target; self.action = action
        title = ""; isBordered = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        preview.setAccessibilityElement(false)
        addSubview(preview)
        if let sticker { configure(sticker: sticker) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        preview.frame = NSRect(x: 1, y: 1, width: max(0, bounds.width - 2), height: max(0, bounds.height - 2))
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        stopPlayback(); startPlayback()
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { setPreviewVisible(false) }
        super.viewWillMove(toWindow: newWindow)
    }

    func configure(sticker: DesktopSticker) {
        guard self.sticker != sticker else { return }
        setPreviewVisible(false)
        self.sticker = sticker
        clip = nil; position = 0
        preview.image = sticker.thumbnail.flatMap(PickerPosterCache.shared.cached)
        identifier = NSUserInterfaceItemIdentifier(sticker.id)
        toolTip = sticker.name
        setAccessibilityLabel(sticker.animation == nil ? sticker.name : "\(sticker.name), 움직이는 스티커")
    }

    func setPreviewVisible(_ visible: Bool) {
        guard previewVisible != visible else { return }
        previewVisible = visible
        if visible {
            loadPosterIfNeeded()
            startPlayback()
        } else {
            posterTask?.cancel(); posterTask = nil
            stopPlayback()
        }
    }

    /// Resuming picks the source again, so call it after the size has changed.
    func setPlaybackSuspended(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        if value { stopPlayback() } else { startPlayback() }
    }

    private func loadPosterIfNeeded() {
        guard preview.image == nil, posterTask == nil, let path = sticker?.thumbnail else { return }
        posterTask = Task { [weak self] in
            let poster = await PickerPosterCache.shared.load(path)
            guard let self, !Task.isCancelled else { return }
            self.posterTask = nil
            if self.preview.image == nil { self.preview.image = poster }
        }
    }

    private func startPlayback() {
        guard previewVisible, !suspended, playbackTask == nil, let sticker,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pixels = Int((max(bounds.width, bounds.height) * (window?.backingScaleFactor ?? 2)).rounded(.up))
        let paths = pixels <= Self.playbackPixels ? [sticker.playback, sticker.animation] : [sticker.animation, sticker.playback]
        playbackTask = Task { [weak self] in
            guard let clip = await self?.openClip(paths.compactMap { $0 }) else { return }
            while !Task.isCancelled, let position = self?.position {
                let started = CACurrentMediaTime()
                guard let frame = await clip.frame(at: position, pixels: pixels), !Task.isCancelled else { return }
                self?.preview.image = NSImage(cgImage: frame.image, size: .zero)
                let remaining = frame.duration - (CACurrentMediaTime() - started)
                if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
                self?.position += CACurrentMediaTime() - started
            }
        }
    }
    private func stopPlayback() { playbackTask?.cancel(); playbackTask = nil }

    private func openClip(_ paths: [String]) async -> PickerClip? {
        for path in paths {
            if let clip, clip.path == path { return clip }
            guard let opened = await PickerClip.open(path) else { continue }
            guard !Task.isCancelled else { return nil }
            clip = opened
            return opened
        }
        return nil
    }
}
