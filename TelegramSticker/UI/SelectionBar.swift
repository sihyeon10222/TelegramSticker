import SwiftUI

extension View {
    /// Selection modes put their buttons where the tab bar was. Everything else that lives
    /// down there has to make room: the tab bar, the bar of running work, and the content
    /// scrolling behind the buttons.
    func selectionBar(_ active: Bool) -> some View { modifier(SelectionBar(active: active)) }
}

private struct SelectionBar: ViewModifier {
    let active: Bool
    @Environment(AppRouter.self) private var router
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .toolbarVisibility(active ? .hidden : .automatic, for: .tabBar)
            .scrollEdgeEffectStyle(active ? .hard : .automatic, for: .bottom)
            .onAppear { if active { router.selectionBars.insert(token) } }
            .onChange(of: active) { if active { router.selectionBars.insert(token) } else { router.selectionBars.remove(token) } }
            .onDisappear { router.selectionBars.remove(token) }
    }
}
