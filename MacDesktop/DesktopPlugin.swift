import AppKit

/// Entry point of the AppKit bundle inside the Catalyst app. It only connects the parts.
@MainActor
@objc(StickerBridgeDesktopPlugin)
final class DesktopPlugin: NSObject, DesktopPluginProtocol {
    private let defaults = UserDefaults.standard
    private let hotKey = GlobalHotKey(defaults: .standard)
    private let loginItem = LoginItem()
    private let windows = ManagementWindows()
    private let statusMenu = StatusMenu()
    private let picker = PickerController(defaults: .standard)
    private weak var host: DesktopHostProtocol?
    private var activation: NSObjectProtocol?

    func start(host: DesktopHostProtocol) {
        self.host = host
        connect()
        NSApp.setActivationPolicy(.accessory)
        // Without a window macOS may quit the app, and with it the shortcut and menu bar item.
        ProcessInfo.processInfo.disableAutomaticTermination("Sticker shortcut and menu bar item")
        hotKey.register()
        if defaults.object(forKey: "mac.loginConfigured") == nil {
            defaults.set(true, forKey: "mac.loginConfigured")
            loginItem.setEnabled(true)
        }
        settingsChanged()
        windows.start()
    }

    func updateSnapshot(_ snapshot: Data) async { await picker.updateSnapshot(snapshot) }
    func setLibraryProblem(_ message: String?) { picker.setLibraryProblem(message) }
    func writeGIFToPasteboard(_ data: Data) throws { try GIFPasteboard.write(data) }
    func togglePicker() { picker.toggle() }

    func setLoginEnabled(_ enabled: Bool) {
        loginItem.setEnabled(enabled)
        settingsChanged()
    }

    func setMenuVisible(_ visible: Bool) {
        defaults.set(visible, forKey: "mac.menuVisible")
        settingsChanged()
    }

    func recordShortcut() {
        picker.dismiss()
        hotKey.unregister()
        defer { hotKey.register(); settingsChanged() }
        guard let shortcut = ShortcutRecorder.run() else { return }
        if !hotKey.save(shortcut) { ShortcutRecorder.showRegistrationFailure() }
    }

    func resetPreferences() {
        // The popup saves its state while closing, so the values go away after it.
        picker.reset()
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("mac.") { defaults.removeObject(forKey: key) }
        hotKey.unregister()
        hotKey.register()
        settingsChanged()
    }

    private func connect() {
        picker.onRefresh = { [weak self] in self?.host?.requestRefresh() }
        picker.onCopy = { [weak self] id in self?.host?.copySticker(id) }
        picker.onOpenLibrary = { [weak self] in self?.openLibrary() }
        picker.onOpenSettings = { [weak self] in self?.openSettings() }
        hotKey.onPress = { [weak self] in self?.picker.toggle() }
        windows.onReopen = { [weak self] in self?.openLibrary() }
        statusMenu.onPick = { [weak self] in self?.picker.toggle() }
        statusMenu.onOpenLibrary = { [weak self] in self?.openLibrary() }
        statusMenu.onOpenSettings = { [weak self] in self?.openSettings() }
        statusMenu.onToggleLogin = { [weak self] in
            guard let self else { return }
            self.setLoginEnabled(!self.loginItem.isEnabled)
        }
        statusMenu.onToggleIcon = { [weak self] in
            guard let self else { return }
            self.setMenuVisible(!self.menuVisible)
        }
        statusMenu.onWillOpen = { [weak self] in self?.settingsChanged() }
        // The login item may have changed in System Settings meanwhile.
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
    }

    private func openLibrary() {
        picker.dismiss()
        windows.show()
        host?.openLibrary()
    }

    private func openSettings() {
        picker.dismiss()
        windows.show()
        host?.openSettings()
    }

    private var menuVisible: Bool { defaults.object(forKey: "mac.menuVisible") as? Bool ?? true }

    /// Keeps the status menu and the app's settings screen in step with the actual state.
    private func settingsChanged() {
        // Without a working shortcut the icon is the only way to reach the app.
        if menuVisible || hotKey.problem != nil {
            statusMenu.show(shortcut: hotKey.shortcut.label, opensAtLogin: loginItem.isEnabled, showsIcon: menuVisible)
        } else {
            statusMenu.hide()
        }
        let problems = [hotKey.problem].compactMap { $0 } + loginItem.problems
        let settings = DesktopSettings(opensAtLogin: loginItem.isEnabled, showsMenuIcon: statusMenu.isShown,
                                       shortcut: hotKey.shortcut.label,
                                       problem: problems.isEmpty ? nil : problems.joined(separator: "\n"))
        if let data = try? JSONEncoder().encode(settings) { host?.settingsChanged(data) }
    }
}
