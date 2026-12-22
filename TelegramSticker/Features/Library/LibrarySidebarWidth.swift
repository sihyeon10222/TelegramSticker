import SwiftUI

/// Remembers the width the user dragged the pack list to, but not widths that come from
/// collapsing it or resizing the window.
struct LibrarySidebarWidth: ViewModifier {
    let container: CGSize
    let isExpanded: Bool
    @AppStorage("library.sidebar.width.v1") private var savedWidth = 0.0
    private var minimum: CGFloat { min(280, container.width / 2) }
    private var maximum: CGFloat { max(minimum, min(400, container.width / 2)) }
    private var preferred: CGFloat { savedWidth > 0 ? min(maximum, max(minimum, savedWidth)) : min(maximum, 320) }

    func body(content: Content) -> some View {
        content
            .navigationSplitViewColumnWidth(min: minimum, ideal: preferred, max: maximum)
            .onGeometryChange(for: Measurement.self) { [container, isExpanded] geometry in
                Measurement(width: geometry.size.width, container: container, isExpanded: isExpanded)
            } action: { previous, current in
                guard previous.isExpanded, current.isExpanded, previous.container == current.container,
                      (minimum...maximum).contains(current.width.rounded()),
                      abs(current.width - previous.width) > 0.5, abs(current.width - preferred) > 0.5 else { return }
                savedWidth = current.width
            }
    }

    private nonisolated struct Measurement: Equatable, Sendable {
        let width: CGFloat
        let container: CGSize
        let isExpanded: Bool
    }
}
