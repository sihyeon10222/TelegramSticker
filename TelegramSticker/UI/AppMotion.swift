import SwiftUI
import UIKit

/// The app's shared motion: the system's smooth spring, and none with Reduce Motion.
enum AppMotion {
    static let smooth = Animation.smooth(duration: 0.35)

    @MainActor static func perform(_ changes: () -> Void) {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : smooth, changes)
    }
}

private struct AppMotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Value
    func body(content: Content) -> some View { content.animation(reduceMotion ? nil : AppMotion.smooth, value: value) }
}

extension AnyTransition {
    /// For views that take each other's place. The old one is gone at once, so the two are never drawn over each other.
    static var replacing: AnyTransition { .asymmetric(insertion: .opacity, removal: .opacity.animation(nil)) }
}

extension View {
    /// For leading text whose width changes in an animation. Its lines break at once and it moves as one;
    /// otherwise every word takes its own way to its new line, across the others.
    func movesAsOne() -> some View { transaction { $0.animation = nil }.geometryGroup() }

    /// Animates layout, appearing and disappearing views, and text below this view when `value` changes.
    /// A text whose words change is then drawn over its successor, unless it has `.contentTransition(.identity)`.
    func appMotion<Value: Equatable>(_ value: Value) -> some View { modifier(AppMotionModifier(value: value)) }
}
