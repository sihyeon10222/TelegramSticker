import UIKit

/// Plays one GIF while it is visible. The poster stays until the first frame is decoded.
@MainActor
final class GIFPlaybackView: UIImageView {
    private var url: URL?
    private var file: GIFFile?
    private var started = CACurrentMediaTime()
    private var shown = -1
    /// The frame on screen comes from an older file or size than the one to play now.
    private var outdated = false
    private var task: Task<Void, Never>?
    private var opening: Task<Void, Never>?
    private var generation = UUID()
    private var pixels = 96
    private var repeatForever = false
    private var failedFrames = 0
    var playbackPaused = false {
        didSet {
            if oldValue, !playbackPaused { tick(CACurrentMediaTime()) }
        }
    }
    func configure(url: URL?, poster: UIImage?, pixels: Int = 96, repeatForever: Bool = false) {
        self.repeatForever = repeatForever
        // willDisplay can run again for an unchanged cell during host transitions.
        // Keep the current decoded frame and timeline instead of flashing the poster.
        if let url, self.url == url, self.pixels == pixels, file != nil || task != nil {
            if shown < 0, image == nil, let poster { image = poster }
            return
        }
        stop(); started = CACurrentMediaTime(); image = poster; self.url = url; self.pixels = pixels
        guard let url else { return }
        let generation = generation
        task = Task { [weak self] in
            let file = await GIFFrameDecoder.shared.open(url)
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.file = file; self.task = nil
            if file != nil, self.window != nil {
                GIFPlaybackClock.shared.add(self)
                self.tick(CACurrentMediaTime())
            }
        }
    }
    /// A frame of the GIF is on screen, not just the poster.
    var showsFrame: Bool { shown >= 0 }
    /// Goes on with another revision or size of the GIF that is playing. The old file plays until
    /// the new one is open, and time goes on, so nothing on screen stops or starts over.
    func continuePlaying(with url: URL, pixels: Int) {
        if self.pixels != pixels { self.pixels = pixels; outdated = true }
        guard self.url != url else { return }
        self.url = url
        opening?.cancel()
        opening = Task { [weak self] in
            guard let file = await GIFFrameDecoder.shared.open(url), let self, !Task.isCancelled else { return }
            release()
            self.file = file; outdated = true; failedFrames = 0
            if window != nil { GIFPlaybackClock.shared.add(self) }
        }
    }
    /// Fills an empty view. A frame that is already shown stays.
    func setPoster(_ poster: UIImage?) { if shown < 0, image == nil { image = poster } }
    /// Swaps in a sharper poster while no frame is shown yet.
    func replacePoster(_ poster: UIImage?) { if shown < 0 { image = poster } }
    func stop() {
        generation = UUID(); task?.cancel(); task = nil; url = nil; shown = -1; failedFrames = 0
        opening?.cancel(); opening = nil; outdated = false
        release()
    }
    private func release() {
        GIFPlaybackClock.shared.remove(self)
        guard let file else { return }
        self.file = nil
        Task { await GIFFrameDecoder.shared.retire(file) }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { GIFPlaybackClock.shared.remove(self) }
        else if file != nil {
            GIFPlaybackClock.shared.add(self)
            tick(CACurrentMediaTime())
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        // Initial bounds can be empty when decoding finishes. Layout is sufficient
        // to start the first visible frame; no scroll/visibility callback is needed.
        if shown < 0 { tick(CACurrentMediaTime()) }
    }
    /// Test visibility through every clipping ancestor, including the paging viewport.
    /// A cell can still have a window while its page is hidden or translated offscreen.
    var isPlaybackVisible: Bool {
        guard let window, !bounds.isEmpty else { return false }
        var visible = convert(bounds, to: window)
        // A page that slides away already has its last place, but is still on screen until it gets there.
        var isSliding = false
        var ancestor: UIView? = self
        while let view = ancestor {
            guard !view.isHidden, view.alpha > 0.01 else { return false }
            isSliding = isSliding || view.layer.animationKeys()?.contains { $0.hasPrefix("transform") } == true
            if isSliding { ancestor = view.superview; continue }
            if view.clipsToBounds {
                visible = visible.intersection(view.convert(view.bounds, to: window))
            }
            guard !visible.isNull, !visible.isEmpty else { return false }
            ancestor = view.superview
        }
        return isSliding || visible.intersects(window.bounds)
    }

    fileprivate func tick(_ time: Double) {
        guard !playbackPaused, isPlaybackVisible,
              let file, task == nil else { return }
        let timeline = file.timeline
        let elapsed = max(0, time - started)
        let playbackTime = repeatForever && timeline.duration > 0 ? elapsed.truncatingRemainder(dividingBy: timeline.duration) : elapsed
        let index = UIAccessibility.isReduceMotionEnabled ? 0 : timeline.frame(at: playbackTime)
        guard index != shown || outdated else { return }
        outdated = false
        let generation = generation, pixels = pixels
        task = Task { [weak self] in
            let frame = await GIFFrameDecoder.shared.frame(of: file, index: index, pixels: pixels)
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.task = nil
            if let frame { self.image = UIImage(cgImage: frame); self.shown = index; self.failedFrames = 0; return }
            // The pack was replaced or removed while visible. Keep the last frame
            // instead of reading a broken file on every tick.
            self.failedFrames += 1
            if self.failedFrames >= 3 { self.release() }
        }
    }
}

@MainActor
private final class GIFPlaybackClock: NSObject {
    static let shared = GIFPlaybackClock()
    private let views = NSHashTable<GIFPlaybackView>.weakObjects()
    private var link: CADisplayLink?
    func add(_ view: GIFPlaybackView) {
        views.add(view)
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
            link.add(to: .main, forMode: .common); self.link = link
        }
    }
    func remove(_ view: GIFPlaybackView) {
        views.remove(view)
        if views.allObjects.isEmpty { link?.invalidate(); link = nil }
    }
    @objc private func step(_ link: CADisplayLink) {
        let views = views.allObjects
        if views.isEmpty { self.link?.invalidate(); self.link = nil }
        for view in views { view.tick(link.timestamp) }
    }
}
