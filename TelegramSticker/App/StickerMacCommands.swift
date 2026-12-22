#if targetEnvironment(macCatalyst)
import SwiftUI

struct StickerCommandActions {
    var copy: (() -> Void)?
    var selectAll: () -> Void
}
struct StickerGridZoomActions {
    var zoomIn: () -> Void
    var zoomOut: () -> Void
}
private struct StickerGridZoomKey: FocusedValueKey { typealias Value = StickerGridZoomActions }
private struct AppRouterKey: FocusedValueKey { typealias Value = AppRouter }
private struct StickerCommandsKey: FocusedValueKey { typealias Value = StickerCommandActions }
extension FocusedValues {
    var appRouter: AppRouter? {
        get { self[AppRouterKey.self] }
        set { self[AppRouterKey.self] = newValue }
    }
    var stickerGridZoom: StickerGridZoomActions? {
        get { self[StickerGridZoomKey.self] }
        set { self[StickerGridZoomKey.self] = newValue }
    }
    var stickerCommands: StickerCommandActions? {
        get { self[StickerCommandsKey.self] }
        set { self[StickerCommandsKey.self] = newValue }
    }
}

struct StickerMacCommands: Commands {
    @FocusedValue(\.stickerCommands) private var actions
    @FocusedValue(\.stickerGridZoom) private var gridZoom
    @FocusedValue(\.appRouter) private var router
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("설정…") {
                if let router { router.tab = .settings } else { MacDesktopCoordinator.shared.openSettings() }
            }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .pasteboard) {
            Button("잘라내기") { UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.cut(_:)), to: nil, from: nil, for: nil) }
                .keyboardShortcut("x")
            Button("복사") {
                if MacTextResponder.current() != nil {
                    UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.copy(_:)), to: nil, from: nil, for: nil)
                } else { actions?.copy?() }
            }.keyboardShortcut("c")
            Button("붙여넣기") { UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.paste(_:)), to: nil, from: nil, for: nil) }
                .keyboardShortcut("v")
        }
        CommandGroup(replacing: .textEditing) {
            Button("전체 선택") {
                if MacTextResponder.current() != nil {
                    UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.selectAll(_:)), to: nil, from: nil, for: nil)
                } else { actions?.selectAll() }
            }.keyboardShortcut("a")
        }
        CommandGroup(after: .toolbar) {
            Button("스티커 확대") { gridZoom?.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(gridZoom == nil)
            Button("스티커 확대 (=)") { gridZoom?.zoomIn() }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(gridZoom == nil)
            Button("스티커 축소") { gridZoom?.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(gridZoom == nil)
        }
        CommandGroup(after: .newItem) {
            Button("링크 목록 파일 열기…") { router?.choosesLinkFile = true }.keyboardShortcut("o").disabled(router == nil)
        }
    }
}

private enum MacTextResponder {
    @MainActor static func current() -> UIView? {
        func find(_ view: UIView) -> UIView? {
            if view.isFirstResponder, view is any UIKeyInput { return view }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).lazy.compactMap { find($0) }.first
    }
}
#endif
