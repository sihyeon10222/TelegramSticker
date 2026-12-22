import UIKit

protocol PackPagerDelegate: AnyObject {
    func pagerShouldBeginTurning(_ pager: PackPager) -> Bool
    func pagerWillBeginTurning(_ pager: PackPager)
    func pager(_ pager: PackPager, turnToward direction: PageTurn.Direction) -> PageTurn
    func pager(_ pager: PackPager, fill page: StickerGridPage, with selection: KeyboardSelection)
    /// Follows the finger. `progress` runs from 0 to 1.
    func pager(_ pager: PackPager, didMoveToward target: KeyboardSelection?, progress: CGFloat)
    func pager(_ pager: PackPager, willSettleOn target: KeyboardSelection)
    /// Runs inside the animation that settles the page.
    func pager(_ pager: PackPager, animateSettlingCommitting commits: Bool)
    func pager(_ pager: PackPager, willReplace page: StickerGridPage)
    func pager(_ pager: PackPager, didTurnTo target: KeyboardSelection)
    func pagerDidFinishTurning(_ pager: PackPager)
}

/// Shows the current list and turns to the one beside it, after a swipe or a tap on a tab.
final class PackPager: UIView, UIGestureRecognizerDelegate {
    weak var delegate: PackPagerDelegate?
    private(set) var current: StickerGridPage
    private var incoming: StickerGridPage
    private(set) var phase = PagingPhase.idle
    /// Pages turn only while the keyboard is on screen.
    var isActive = false
    private var animator: UIViewPropertyAnimator?
    private var generation = 0
    private var isPlaybackPaused = false
    private lazy var swipe = UIPanGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))

    init(images: StickerImages, pageDelegate: StickerGridPageDelegate) {
        current = StickerGridPage(images: images)
        incoming = StickerGridPage(images: images)
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .clear
        swipe.maximumNumberOfTouches = 1
        swipe.delegate = self
        addGestureRecognizer(swipe)
        for page in [current, incoming] {
            page.delegate = pageDelegate
            // A clear horizontal swipe changes tabs; diagonals let UIKit's vertical scrolling start.
            page.yieldScrolling(to: swipe)
            page.translatesAutoresizingMaskIntoConstraints = false
            addSubview(page)
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: topAnchor), page.bottomAnchor.constraint(equalTo: bottomAnchor),
                page.leadingAnchor.constraint(equalTo: leadingAnchor), page.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        }
        current.isCurrent = true
        incoming.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("Not used in a storyboard") }

    func setPlaybackPaused(_ paused: Bool) {
        isPlaybackPaused = paused
        current.setPlaybackPaused(paused)
        incoming.setPlaybackPaused(paused)
    }

    func invalidateGrids() {
        current.invalidateGrid()
        incoming.invalidateGrid()
    }

    // MARK: Turning

    /// Opens a tapped tab with the same movement as a swipe.
    func turn(_ turn: PageTurn) {
        prepare(turn)
        settle(turn, commits: true, speed: 0)
    }

    private func prepare(_ turn: PageTurn) {
        // Prepare outside the viewport before exposing the destination page.
        incoming.transform = CGAffineTransform(translationX: -turn.direction.rawValue * max(1, bounds.width), y: 0)
        if let target = turn.target { delegate?.pager(self, fill: incoming, with: target) } else { incoming.clear() }
        incoming.isHidden = turn.target == nil
        incoming.setPlaybackPaused(isPlaybackPaused)
    }

    /// Ends a turn at once: on the new page if it was chosen, otherwise on the old one.
    func finish() {
        generation += 1
        let animator = animator
        self.animator = nil
        if animator?.state == .active { animator?.stopAnimation(true) }
        UIView.performWithoutAnimation {
            current.layer.removeAllAnimations(); incoming.layer.removeAllAnimations()
            if let target = phase.destination {
                delegate?.pager(self, willReplace: current)
                // Promote the actual page the user has been watching. Reloading
                // into a different collection discarded its cells and GIF frames.
                swap(&current, &incoming)
                current.isCurrent = true
                incoming.isCurrent = false
                delegate?.pager(self, didTurnTo: target)
            }
            current.transform = .identity
            incoming.transform = .identity
            incoming.isHidden = true
            phase = .idle
            incoming.clear()
        }
        delegate?.pagerDidFinishTurning(self)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipe else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let velocity = swipe.velocity(in: self)
        return delegate?.pagerShouldBeginTurning(self) == true && abs(velocity.x) > abs(velocity.y) * 0.85
    }

    @objc private func handleSwipe(_ gesture: UIPanGestureRecognizer) {
        guard isActive, let delegate else { finish(); return }
        let width = max(1, bounds.width)
        let distance = gesture.translation(in: self).x
        switch gesture.state {
        case .began:
            finish()
            delegate.pagerWillBeginTurning(self)
            let turn = delegate.pager(self, turnToward: gesture.velocity(in: self).x < 0 ? .next : .previous)
            prepare(turn)
            phase = .dragging(turn)
        case .changed:
            let turn = delegate.pager(self, turnToward: distance < 0 ? .next : .previous)
            guard let next = phase.dragged(to: turn) else { return }
            if next != phase { prepare(turn); phase = next }
            let offset = turn.target == nil ? distance * 0.55 * width / (width + 0.55 * abs(distance)) : min(width, max(-width, distance))
            current.transform = CGAffineTransform(translationX: offset, y: 0)
            incoming.transform = CGAffineTransform(translationX: offset - turn.direction.rawValue * width, y: 0)
            delegate.pager(self, didMoveToward: turn.target, progress: min(1, abs(offset) / width))
        case .ended, .cancelled, .failed:
            let speed = gesture.velocity(in: self).x
            guard case .settling(let turn, let commits) = phase.released(
                at: gesture.state == .ended ? distance : nil, speed: speed, width: width) else { return }
            settle(turn, commits: commits, speed: speed)
        default: break
        }
    }

    /// Finishes a page from wherever it is now, after a release or a tap on a tab.
    private func settle(_ turn: PageTurn, commits: Bool, speed: CGFloat) {
        phase = .settling(turn, commits: commits)
        let width = max(1, bounds.width)
        let direction = turn.direction.rawValue
        let generation = generation
        if let target = phase.destination {
            delegate?.pager(self, willSettleOn: target)
            // The arriving page takes touches at once; waiting for it to stop would drop a quick tap.
            incoming.isUserInteractionEnabled = true
        }
        guard KeyboardMotion.travels else { finish(); return }
        let destination = commits ? direction * width : 0
        let remaining = destination - current.transform.tx
        let velocity = abs(remaining) > 1 ? max(-20, min(20, speed / remaining)) : 0
        let timing = UISpringTimingParameters(mass: 1, stiffness: 300, damping: 34,
                                              initialVelocity: CGVector(dx: velocity, dy: 0))
        // The spring computes its own duration.
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: timing)
        animator.addAnimations {
            self.current.transform = CGAffineTransform(translationX: destination, y: 0)
            self.incoming.transform = commits ? .identity : CGAffineTransform(translationX: -direction * width, y: 0)
            self.delegate?.pager(self, animateSettlingCommitting: commits)
        }
        animator.isUserInteractionEnabled = true
        animator.isInterruptible = true
        animator.addCompletion { [weak self] _ in
            guard let self, self.isActive, self.generation == generation else { return }
            self.finish()
        }
        self.animator = animator
        animator.startAnimation()
    }
}
