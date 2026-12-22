import Carbon

/// Combinations that would take a key away from macOS or from every app.
enum ReservedShortcuts {
    /// Plain ⌘ keys, by the letter on the current layout.
    private static let editing = ["C": "복사하기", "V": "붙여넣기", "X": "잘라내기", "A": "전체 선택", "Z": "실행 취소", "Q": "앱 종료", "W": "창 닫기"]

    /// Nil when the shortcut can be used. macOS offers no way to ask about other apps' shortcuts.
    static func reason(against shortcut: GlobalHotKey.Shortcut, key: String, withFunctionKey: Bool) -> String? {
        if shortcut.modifiers == UInt32(cmdKey), let use = editing[key] {
            return "\(shortcut.label)는 모든 앱에서 \(use)에 쓰여요. 다른 조합을 눌러 주세요."
        }
        let modifiers = Int(shortcut.modifiers) | (withFunctionKey ? kEventKeyModifierFnMask : 0)
        guard systemShortcuts().contains(where: { $0.code == Int(shortcut.code) && $0.modifiers == modifiers }) else { return nil }
        return "macOS에서 이미 쓰는 단축키예요. 다른 조합을 눌러 주세요."
    }

    /// The enabled shortcuts from System Settings, with Carbon modifiers.
    private static func systemShortcuts() -> [(code: Int, modifiers: Int)] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled] as? Bool == true, let code = entry[kHISymbolicHotKeyCode] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers] as? Int else { return nil }
            return (code, modifiers)
        }
    }
}
