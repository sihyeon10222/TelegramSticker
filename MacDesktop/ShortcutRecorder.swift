import AppKit
import Carbon

@MainActor
enum ShortcutRecorder {
    /// Returns the combination the user saved, or nil after cancelling.
    static func run() -> GlobalHotKey.Shortcut? {
        let alert = NSAlert()
        alert.messageText = "스티커 팝업 단축키 지정"
        alert.informativeText = "Command, Option, Control 중 하나를 포함한 단축키를 누르세요. Esc로 취소할 수 있어요."
        alert.addButton(withTitle: "저장")
        alert.addButton(withTitle: "취소")
        let field = ShortcutField(frame: NSRect(x: 0, y: 40, width: 320, height: 40))
        field.stringValue = "여기를 누르고 단축키 입력"
        field.isEditable = false; field.isSelectable = false
        field.alignment = .center; field.font = .systemFont(ofSize: 18)
        field.isBezeled = true
        let refusal = NSTextField(wrappingLabelWithString: "")
        refusal.frame = NSRect(x: 0, y: 0, width: 320, height: 34)
        refusal.alignment = .center; refusal.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        refusal.textColor = .secondaryLabelColor
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 80))
        accessory.addSubview(field); accessory.addSubview(refusal)
        alert.accessoryView = accessory
        let save = alert.buttons.first
        save?.isEnabled = false
        field.onInput = { [weak save] input in
            switch input {
            case .accepted: save?.isEnabled = true; refusal.stringValue = ""
            case .refused(let reason): save?.isEnabled = false; refusal.stringValue = reason
            }
        }
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, case .accepted(let shortcut) = field.input else { return nil }
        return shortcut
    }

    static func showRegistrationFailure() {
        let alert = NSAlert()
        alert.messageText = "이 단축키를 등록할 수 없어요."
        alert.informativeText = "다른 조합을 지정해 주세요. 기존 단축키는 그대로 쓸 수 있어요."
        alert.runModal()
    }
}

@MainActor
private final class ShortcutField: NSTextField {
    enum Input {
        case accepted(GlobalHotKey.Shortcut)
        case refused(String)
    }

    private(set) var input: Input?
    var onInput: ((Input) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        return capture(event)
    }
    override func keyDown(with event: NSEvent) {
        if !capture(event) { super.keyDown(with: event) }
    }

    /// The active input source would label S as "ㄴ", and function or arrow keys as invisible characters.
    private static func keyName(_ event: NSEvent) -> String? {
        let named: [Int: String] = [kVK_Space: "Space", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
            kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = named[Int(event.keyCode)] { return name }
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
            var deadKeys: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
            let status = data.withUnsafeBytes { bytes -> OSStatus in
                guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
                return UCKeyTranslate(layout, event.keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters)
            }
            if status == noErr, length > 0 { return String(utf16CodeUnits: characters, count: length).uppercased() }
        }
        return event.characters(byApplyingModifiers: [])?.uppercased()
    }

    private func capture(_ event: NSEvent) -> Bool {
        if event.keyCode == kVK_Escape { NSApp.abortModal(); return true }
        // These operate the dialog itself.
        guard ![kVK_Return, kVK_Tab, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)),
              let key = Self.keyName(event), !key.isEmpty else { return false }
        let input = input(for: event, key: key)
        self.input = input
        onInput?(input)
        return true
    }

    private func input(for event: NSEvent, key: String) -> Input {
        let flags = event.modifierFlags
        var modifiers = 0
        var label = ""
        if flags.contains(.control) { modifiers |= controlKey; label += "⌃" }
        if flags.contains(.option) { modifiers |= optionKey; label += "⌥" }
        if flags.contains(.shift) { modifiers |= shiftKey; label += "⇧" }
        if flags.contains(.command) { modifiers |= cmdKey; label += "⌘" }
        stringValue = label + key
        guard !flags.isDisjoint(with: [.command, .option, .control]) else {
            return .refused("Command, Option, Control 중 하나를 함께 눌러 주세요.")
        }
        let shortcut = GlobalHotKey.Shortcut(code: UInt32(event.keyCode), modifiers: UInt32(modifiers), label: stringValue)
        return ReservedShortcuts.reason(against: shortcut, key: key, withFunctionKey: flags.contains(.function))
            .map(Input.refused) ?? .accepted(shortcut)
    }
}
