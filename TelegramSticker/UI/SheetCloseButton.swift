import SwiftUI

struct SheetCloseButton: ToolbarContent {
    var accessibilityID = "closeSheet"
    let action: () -> Void
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("닫기", systemImage: "xmark", action: action).accessibilityIdentifier(accessibilityID)
        }
    }
}

extension View {
    /// Keeps Catalyst sheets from sampling the presenting window through a second translucent surface.
    @ViewBuilder func appSheetBackground() -> some View {
        #if targetEnvironment(macCatalyst)
        presentationBackground(Color(uiColor: .systemGroupedBackground))
        #else
        self
        #endif
    }
}
