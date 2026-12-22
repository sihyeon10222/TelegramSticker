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

extension View {
    /// Animates layout, appearing and disappearing views, and text below this view when `value` changes.
    func appMotion<Value: Equatable>(_ value: Value) -> some View { modifier(AppMotionModifier(value: value)) }
}
