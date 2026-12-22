import AppKit
import Carbon

/// The app's own windows. UIKit owns them, so its application delegate is never replaced.
@MainActor
final class ManagementWindows: NSObject {
    var onReopen: (() -> Void)?
    private var observer: NSObjectProtocol?
    private var requested = false
    private var isLoginLaunch: Bool {
        NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func start() {
        if isLoginLaunch { hideLaunchWindows() }
        // Finder reopen is delivered by AppKit even while no UIKit window is visible.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(reopen(_:reply:)), forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
    }

    /// Only the windows opened by the login launch itself stay hidden. A link file or
    /// notification opened later must show its window.
    private func hideLaunchWindows() {
        let deadline = Date().addingTimeInterval(10)
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, !(window is NSPanel),
                      Date() < deadline, !self.requested else { return }
                window.orderOut(nil)
            }
        }
        DispatchQueue.main.async { NSApp.windows.filter { !($0 is NSPanel) }.forEach { $0.orderOut(nil) } }
    }

    /// Brings the most recently used window forward. The app opens one when there is none.
    func show() {
        requested = true
        NSApp.activate(ignoringOtherApps: true)
        // Windows hidden after a login launch are missing from the ordered list.
        (NSApp.orderedWindows + NSApp.windows).first { !($0 is NSPanel) && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
    }

    @objc private func reopen(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) { onReopen?() }
}
