import UIKit

/// The spring that ends a page turn. When the next turn interrupts it, its remaining part plays on
/// with the same values and start, under the new movement. So nothing jumps to where it was going.
struct PageSpring {
    /// Relative to the distance, as UIKit and Core Animation both expect it.
    var velocity: CGFloat = 0
    var start = CACurrentMediaTime()

    var timing: UISpringTimingParameters {
        UISpringTimingParameters(mass: 1, stiffness: 300, damping: 34, initialVelocity: CGVector(dx: velocity, dy: 0))
    }

    /// - Parameter distance: how far from its final place the view was when the spring started.
    func playRest(of distance: CGFloat, on layer: CALayer) {
        guard abs(distance) > 0.5 else { return }
        let rest = CASpringAnimation(keyPath: "position.x")
        rest.mass = 1
        rest.stiffness = 300
        rest.damping = 34
        rest.initialVelocity = velocity
        rest.fromValue = distance
        rest.toValue = 0
        rest.isAdditive = true
        rest.duration = rest.settlingDuration
        rest.beginTime = start
        rest.fillMode = .backwards
        layer.add(rest, forKey: nil)
    }
}

/// Motion shared by the keyboard's interactions. It uses UIKit's own duration and bounce
/// springs, so changes start and settle like the system's, and stay interruptible.
@MainActor
enum KeyboardMotion {
    /// With Reduce Motion nothing travels or scales. Content cross-fades instead.
    static var travels: Bool { !UIAccessibility.isReduceMotionEnabled }

    static func spring(_ duration: TimeInterval = 0.35, bounce: CGFloat = 0,
                       _ changes: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        UIView.animate(springDuration: duration, bounce: bounce, initialSpringVelocity: 0, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState],
                       animations: changes, completion: completion)
    }

    static func crossFade(_ view: UIView, duration: TimeInterval = 0.25, _ changes: @escaping () -> Void) {
        UIView.transition(with: view, duration: duration, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            UIView.performWithoutAnimation(changes)
        }
    }
}
