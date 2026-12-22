import UIKit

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
