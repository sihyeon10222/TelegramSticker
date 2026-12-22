import AppKit

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    var onPick: (() -> Void)?
    var onOpenLibrary: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onToggleLogin: (() -> Void)?
    var onToggleIcon: (() -> Void)?
    /// Login items can also be changed in System Settings while the menu is closed.
    var onWillOpen: (() -> Void)?
    private let menu = NSMenu()
    private var item: NSStatusItem?
    var isShown: Bool { item != nil }

    func hide() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    func show(shortcut: String, opensAtLogin: Bool, showsIcon: Bool) {
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item?.button?.image = NSImage(systemSymbolName: "face.smiling", accessibilityDescription: "StickerBridge")
            item?.menu = menu
            menu.delegate = self
        }
        menu.removeAllItems()
        func add(_ title: String, _ selector: Selector, checked: Bool = false) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
            menu.addItem(item)
        }
        add("스티커 팝업  \(shortcut)", #selector(pick))
        add("스티커 팩 관리", #selector(openLibrary))
        add("설정…", #selector(openSettings))
        menu.addItem(.separator())
        add("로그인 시 실행", #selector(toggleLogin), checked: opensAtLogin)
        add("메뉴 막대 아이콘 표시", #selector(toggleIcon), checked: showsIcon)
        add("종료", #selector(quit))
    }

    func menuNeedsUpdate(_ menu: NSMenu) { onWillOpen?() }

    @objc private func pick() { onPick?() }
    @objc private func openLibrary() { onOpenLibrary?() }
    @objc private func openSettings() { onOpenSettings?() }
    @objc private func toggleLogin() { onToggleLogin?() }
    @objc private func toggleIcon() { onToggleIcon?() }
    @objc private func quit() { NSApp.terminate(nil) }
}
