import SwiftUI

/// Text with a button beside it. The button is never squeezed by the text: at accessibility
/// sizes, where both no longer fit, it moves below.
struct ButtonRow<Content: View, Action: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            content.frame(maxWidth: .infinity, alignment: .leading)
            action.fixedSize()
        }
    }
}

/// Buttons side by side, or stacked when their titles do not fit on one line.
struct ButtonGroup<Buttons: View>: View {
    @ViewBuilder var buttons: Buttons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { buttons }
            VStack(alignment: .leading, spacing: 12) { buttons }
        }
    }
}
