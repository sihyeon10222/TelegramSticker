import CoreGraphics
import Testing

struct PagingPhaseTests {
    private let next = PageTurn(target: .pack("b"), direction: .next)
    private let previous = PageTurn(target: .recent, direction: .previous)

    @Test func onlyADragFollowsTheFinger() {
        #expect(PagingPhase.dragging(next).dragged(to: previous) == .dragging(previous))
        // A tab was tapped, or the keyboard rotated, while another finger still dragged the grid.
        for phase in [PagingPhase.idle, .settling(next, commits: true), .settling(next, commits: false)] {
            #expect(phase.dragged(to: previous) == nil)
            #expect(phase.released(at: 300, speed: 0, width: 400) == nil)
        }
    }

    @Test func releaseCommitsByDistanceOrMomentum() {
        func commits(_ turn: PageTurn, at distance: CGFloat, speed: CGFloat = 0) -> Bool {
            PagingPhase.dragging(turn).released(at: distance, speed: speed, width: 400)?.destination != nil
        }
        #expect(commits(next, at: -120))
        #expect(!commits(next, at: -100))
        #expect(commits(next, at: -30, speed: -600), "A flick completes")
        #expect(!commits(next, at: -200, speed: 800), "A reversal cancels")
        #expect(commits(previous, at: 120))
        #expect(!commits(previous, at: -120))
    }

    /// An iPad's keyboard is up to 1368 points wide. A finger moves the same way on it.
    @Test(arguments: [432, 744, 1024, 1368] as [CGFloat])
    func aWideKeyboardTurnsWithTheSameMovement(width: CGFloat) {
        func commits(_ distance: CGFloat, _ speed: CGFloat) -> Bool {
            PagingPhase.dragging(next).released(at: distance, speed: speed, width: width)?.destination != nil
        }
        #expect(commits(-75, -912), "A short flick")
        #expect(commits(-180, -294), "A slow drag")
        #expect(!commits(-60, -200))
    }

    @Test func aNarrowKeyboardNeedsLess() {
        #expect(PagingPhase.dragging(next).released(at: -95, speed: 0, width: 320)?.destination != nil)
        #expect(PagingPhase.dragging(next).released(at: -95, speed: 0, width: 432)?.destination == nil)
    }

    @Test func endOfTheStripAndCancelledGesturesReturn() {
        let end = PageTurn(target: nil, direction: .previous)
        #expect(PagingPhase.dragging(end).released(at: 400, speed: 900, width: 400) == .settling(end, commits: false))
        #expect(PagingPhase.dragging(next).released(at: nil, speed: -900, width: 400) == .settling(next, commits: false))
    }

    @Test func onlyACommittedTurnHasADestination() {
        #expect(PagingPhase.settling(next, commits: true).destination == .pack("b"))
        #expect(PagingPhase.settling(next, commits: false).destination == nil)
        #expect(PagingPhase.dragging(next).destination == nil)
        #expect(PagingPhase.idle.destination == nil)
    }
}
