import AppKit

/// Tracks horizontal displacement through finger lift; vertical scrolling stays native.
@MainActor
final class PickerSwipeHandler {
    var onVerticalScroll: ((NSEvent) -> Void)?
    var onDrag: ((CGFloat) -> Void)?
    var onEndDrag: ((CGFloat, CGFloat, Bool) -> Void)?
    var onChangePack: ((Int) -> Void)?
    private enum Axis { case horizontal, vertical }
    private var axis: Axis?
    private var horizontal: CGFloat = 0
    private var vertical: CGFloat = 0
    private var finished = false
    private var lastEventTime: TimeInterval = 0
    private var releaseVelocity: CGFloat = 0
    private var lastMotionTime: TimeInterval = 0
    private var lastTurnTime: TimeInterval = -.infinity
    private var wheelEnd: DispatchWorkItem?
    private var routingVertical = false

    private func scrollVertically(_ event: NSEvent) {
        guard !routingVertical else { return }
        routingVertical = true
        defer { routingVertical = false }
        onVerticalScroll?(event)
    }
    func scrollWheel(with event: NSEvent) {
        guard !routingVertical else { return }
        let phased = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) || (!phased && event.timestamp - lastEventTime > 0.25) {
            axis = nil; horizontal = 0; vertical = 0; finished = false
            releaseVelocity = 0; lastMotionTime = event.timestamp
        }
        let interval = event.timestamp - lastMotionTime
        if event.momentumPhase.isEmpty, abs(event.scrollingDeltaX) > 0.01 {
            let sample = event.scrollingDeltaX / CGFloat(max(1.0 / 120, min(0.05, interval)))
            releaseVelocity = interval > 0.08 ? sample : releaseVelocity * 0.25 + sample * 0.75
            lastMotionTime = event.timestamp
        } else if event.timestamp - lastMotionTime > 0.08 { releaseVelocity = 0 }
        lastEventTime = event.timestamp
        if !event.momentumPhase.isEmpty {
            if axis != .horizontal { scrollVertically(event) }
            return
        }
        horizontal += event.scrollingDeltaX
        vertical += event.scrollingDeltaY
        if axis == nil, max(abs(horizontal), abs(vertical)) > 6 {
            axis = abs(horizontal) > abs(vertical) * 0.85 ? .horizontal : .vertical
        }
        guard axis == .horizontal else { scrollVertically(event); return }
        if !finished { onDrag?(horizontal) }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            finish(cancelled: event.phase.contains(.cancelled))
        } else if !phased {
            wheelEnd?.cancel()
            let end = DispatchWorkItem { [weak self] in self?.finish(cancelled: false) }
            wheelEnd = end
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: end)
        }
    }
    private func finish(cancelled: Bool) {
        guard !finished else { return }
        finished = true; lastTurnTime = lastEventTime
        wheelEnd?.cancel(); wheelEnd = nil
        onEndDrag?(horizontal, releaseVelocity, cancelled)
    }
    func swipe(with event: NSEvent) {
        guard event.deltaX != 0 else { return }
        guard event.timestamp - lastTurnTime > 0.06 else { return }
        lastTurnTime = event.timestamp
        onChangePack?(event.deltaX > 0 ? -1 : 1)
    }
}
