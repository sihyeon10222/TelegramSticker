import AppKit
import Carbon.HIToolbox

/// Owns the popup window: its life cycle, position, and the library it shows.
@MainActor
final class PickerController: NSObject, NSWindowDelegate {
    var onRefresh: (() -> Void)?
    var onCopy: ((String) -> String?)?
    var onOpenSettings: (() -> Void)?
    var onOpenLibrary: (() -> Void)?
    private let defaults: UserDefaults
    private var panel: PickerPanel?
    private var pickerContent: PickerContentView?
    private var isOpen = false
    private var monitors: [Any] = []
    /// Nil until the app has sent its first snapshot.
    private var library: DesktopSnapshot?
    /// Newer than what the popup shows.
    private var pendingLibrary: DesktopSnapshot?
    private var libraryProblem: String?
    private var libraryUpdate: Task<Void, Never>?

    init(defaults: UserDefaults) { self.defaults = defaults }

    /// Drops the window so the next opening starts from the stored preferences.
    func reset() {
        dismiss()
        // Leaving the window saves the zoom level; do it here, before the caller clears it.
        panel?.contentView = nil
        panel?.close(); panel = nil; pickerContent = nil
        pendingLibrary = library
    }

    func updateSnapshot(_ data: Data) async {
        let decoded = await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(DesktopSnapshot.self, from: data)
        }.value
        guard let decoded, decoded != library else { return }
        if library?.cacheGeneration != decoded.cacheGeneration { PickerPosterCache.shared.clear() }
        library = decoded
        pendingLibrary = decoded
        applyLibraryWhenIdle()
    }

    func setLibraryProblem(_ message: String?) {
        libraryProblem = message
        pickerContent?.setLibraryProblem(message)
    }

    private func applyLibraryWhenIdle() {
        guard isOpen, libraryUpdate == nil else { return }
        libraryUpdate = Task { [weak self] in
            while let self, self.pickerContent?.isInteracting == true || self.panel?.inLiveResize == true {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            self.libraryUpdate = nil
            self.applyPendingLibrary()
        }
    }

    private func applyPendingLibrary() {
        guard let pendingLibrary else { return }
        self.pendingLibrary = nil
        pickerContent?.load(pendingLibrary)
    }

    func toggle() {
        if isOpen { dismiss(); return }
        onRefresh?() // Starts an asynchronous refresh while retaining the current page.
        if panel == nil { buildPicker() }
        applyPendingLibrary()
        // The display in use may have changed since the panel was last shown.
        panel?.setFrame(restoredPickerFrame(), display: false)
        guard let panel else { return }
        pickerContent?.resumePreviews()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(pickerContent)
        isOpen = true
        panel.makeKeyAndOrderFront(nil)
        installPickerMonitors()
    }

    private func buildPicker() {
        // Keep the compact tab row inside the content hit-testing area, without an overlaid titlebar.
        let panel = PickerPanel(contentRect: NSRect(origin: .zero, size: PickerPlacement.defaultSize), styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true; panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        // Otherwise opening the popup after ⌘H also brings back the management window.
        panel.canHide = false
        panel.title = "StickerBridge"
        panel.isMovableByWindowBackground = true
        panel.minSize = PickerPlacement.minimumSize
        panel.delegate = self
        let content = PickerContentView(model: PickerModel(defaults: defaults))
        content.onCopy = { [weak self] id in self?.onCopy?(id) }
        content.onCopied = { [weak self] in self?.dismiss() }
        content.onOpenLibrary = { [weak self] in self?.onOpenLibrary?() }
        content.setLibraryProblem(libraryProblem)
        pickerContent = content
        let glass = NSGlassEffectView(frame: panel.contentView!.bounds)
        glass.style = .regular
        glass.cornerRadius = 24
        glass.contentView = content
        content.frame = glass.bounds; content.autoresizingMask = [.width, .height]
        panel.contentView = glass
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            glass.wantsLayer = true; glass.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        self.panel = panel
    }

    private func installPickerMonitors() {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            guard self?.pickerContent?.isTrackingTabInteraction != true else { return }
            self?.dismiss()
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            guard let self, self.pickerContent?.isTrackingTabInteraction != true else { return event }
            if event.type == .keyDown { return event.window === self.panel && self.handleKey(event) ? nil : event }
            if event.window !== self.panel { self.dismiss() }
            return event
        }) { monitors.append(monitor) }
    }

    /// Runs before the app's menu, which would otherwise take ⌘, and the zoom keys.
    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers ?? ""
        if event.keyCode == kVK_Escape { dismiss(); return true }
        if event.keyCode == kVK_Tab, modifiers.subtracting(.shift) == .control {
            pickerContent?.changePack(by: modifiers.contains(.shift) ? -1 : 1)
            return true
        }
        guard modifiers.subtracting(.shift) == .command else { return false }
        if key == ",", modifiers == .command { onOpenSettings?(); return true }
        if ["+", "="].contains(key) || event.keyCode == kVK_ANSI_KeypadPlus { pickerContent?.zoom(by: 1); return true }
        if ["-", "−"].contains(key) || event.keyCode == kVK_ANSI_KeypadMinus { pickerContent?.zoom(by: -1); return true }
        return false
    }

    /// Switching apps or spaces leaves the popup without the keyboard, so Esc could not close it.
    func windowDidResignKey(_ notification: Notification) {
        guard pickerContent?.isTrackingTabInteraction != true else { return }
        dismiss()
    }
    func windowDidMove(_ notification: Notification) { savePickerFrame() }
    func windowDidResize(_ notification: Notification) { savePickerFrame() }

    private func savePickerFrame() {
        guard let panel, isOpen else { return }
        let frame = panel.frame
        defaults.set([frame.origin.x, frame.origin.y, frame.width, frame.height], forKey: "mac.pickerFrame.v1")
    }

    private func restoredPickerFrame() -> NSRect {
        let target = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        var saved: CGRect?
        if let values = defaults.array(forKey: "mac.pickerFrame.v1") as? [Double],
           values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 {
            saved = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        }
        return PickerPlacement.frame(saved: saved, screens: NSScreen.screens.map(\.visibleFrame),
                                     target: target?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900))
    }

    func dismiss() {
        guard isOpen else { return }
        libraryUpdate?.cancel(); libraryUpdate = nil
        savePickerFrame()
        isOpen = false
        pickerContent?.suspendPreviews()
        panel?.orderOut(nil)
        monitors.forEach(NSEvent.removeMonitor); monitors.removeAll()
    }
}
