import CoreGraphics

/// The page beside the current one, or no page at either end of the strip.
nonisolated struct PageTurn: Equatable {
    /// The sign of the horizontal movement that brings the page in.
    enum Direction: CGFloat { case next = -1, previous = 1 }
    let target: KeyboardSelection?
    let direction: Direction
}

/// Only a drag follows the finger. Pan events that arrive after a tab tap, a rotation or a
/// dismissal find another phase, so they cannot replace the page that is already settling.
nonisolated enum PagingPhase: Equatable {
    case idle
    case dragging(PageTurn)
    case settling(PageTurn, commits: Bool)

    /// The list that is current once the movement stops, when that is not the present one.
    var destination: KeyboardSelection? {
        guard case .settling(let turn, commits: true) = self else { return nil }
        return turn.target
    }

    /// Nil when this phase does not follow the finger.
    func dragged(to turn: PageTurn) -> PagingPhase? {
        guard case .dragging = self else { return nil }
        return .dragging(turn)
    }

    /// Nil when this phase does not follow the finger.
    /// - Parameter distance: nil when the system cancelled the gesture.
    func released(at distance: CGFloat?, speed: CGFloat, width: CGFloat) -> PagingPhase? {
        guard case .dragging(let turn) = self else { return nil }
        guard let distance, turn.target != nil else { return .settling(turn, commits: false) }
        // Project the release momentum, so a flick completes and a deliberate
        // reversal can cancel even after dragging beyond the distance threshold.
        let projected = distance + speed * 0.18
        // A finger moves no farther on a wide keyboard than on a narrow one.
        return .settling(turn, commits: projected * turn.direction.rawValue > min(width * 0.28, 120))
    }
}
