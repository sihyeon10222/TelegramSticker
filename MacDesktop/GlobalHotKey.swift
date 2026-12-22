import Carbon
import Foundation

/// The system-wide shortcut that opens the popup. Works without Accessibility permission.
@MainActor
final class GlobalHotKey {
    struct Shortcut {
        let code: UInt32
        let modifiers: UInt32
        let label: String
    }

    var onPress: (() -> Void)?
    private(set) var problem: String?
    private let defaults: UserDefaults
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(defaults: UserDefaults) { self.defaults = defaults }

    var shortcut: Shortcut {
        Shortcut(code: UInt32(defaults.object(forKey: "mac.shortcutKeyCode") as? Int ?? kVK_ANSI_S),
                 modifiers: UInt32(defaults.object(forKey: "mac.shortcutModifiers") as? Int ?? (optionKey | shiftKey)),
                 label: defaults.string(forKey: "mac.shortcutLabel") ?? "⌥⇧S")
    }

    func register() {
        let installed = installHandler()
        let registered = Self.register(shortcut, as: &registration)
        problem = installed == noErr && registered == noErr
            ? nil : "\(shortcut.label) 단축키를 등록하지 못했어요. 다른 조합을 지정해 주세요."
    }

    func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
    }

    /// Saves `shortcut` only when macOS accepts it. The caller registers again afterwards.
    func save(_ shortcut: Shortcut) -> Bool {
        var trial: EventHotKeyRef?
        guard Self.register(shortcut, as: &trial) == noErr else { return false }
        if let trial { UnregisterEventHotKey(trial) }
        defaults.set(Int(shortcut.code), forKey: "mac.shortcutKeyCode")
        defaults.set(Int(shortcut.modifiers), forKey: "mac.shortcutModifiers")
        defaults.set(shortcut.label, forKey: "mac.shortcutLabel")
        return true
    }

    private static func register(_ shortcut: Shortcut, as reference: inout EventHotKeyRef?) -> OSStatus {
        RegisterEventHotKey(shortcut.code, shortcut.modifiers, EventHotKeyID(signature: 0x53425354, id: 1),
                            GetApplicationEventTarget(), 0, &reference)
    }

    private func installHandler() -> OSStatus {
        guard handler == nil else { return noErr }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // The plugin keeps this object until the process ends, so the handler never outlives it.
        return InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue().onPress?() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
