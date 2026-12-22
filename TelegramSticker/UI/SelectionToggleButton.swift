import SwiftUI

/// Starts and ends selection. The navigation bar draws its background; a glass effect of
/// our own collapses into a white dot while UIKit rehosts toolbar content.
struct SelectionToggleButton: View {
    let active: Bool
    let title: String
    let action: () -> Void

    var body: some View {
        Button(role: active ? .confirm : nil, action: action) {
            Group {
                if active { Image(systemName: "checkmark").fontWeight(.semibold) } else { Text(title) }
            }
            // Swapped at once. Animated, the old title stays under the checkmark until the bar
            // has finished reshaping the button.
            .transaction { $0.animation = nil }
        }
        .accessibilityLabel(active ? "완료" : title)
    }

    /// Animates content changes once; toolbar transitions belong to the system.
    static func update(_ action: () -> Void) {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .smooth(duration: 0.25), action)
    }
}
