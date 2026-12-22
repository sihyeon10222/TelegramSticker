import Foundation

/// Notices when the user went from this keyboard to the emoji keyboard and straight back.
///
/// iOS does not tell an extension which keyboard came before it. It does write the keyboard in use
/// into its shared keyboard settings, though, about half a second after most switches, and every
/// process may read them. None of this is documented. Without it no detour is noticed, and the
/// keyboard is 4 pt taller after emoji.
///
/// Emoji counts only while no letters were on screen as well. From emoji, the globe key leads to
/// the keyboard before it, so after letters it leads through letters again, often too quickly to
/// be written down. That looks exactly like picking this keyboard from the list.
@MainActor final class EmojiDetour {
    /// `current` takes two seconds to name letters, and can fall back to an older keyboard.
    /// `lastTyped` names letters at once, but never the emoji keyboard.
    nonisolated struct Settings: Equatable { var current: String?, lastTyped: String? }

    static let shared = EmojiDetour(defaults: .standard, read: readSettings)

    private let defaults: UserDefaults
    private let read: () -> Settings
    /// True in a new process as well: whatever the settings say then is from before.
    private var isAway = true
    private var sawEmoji = false, sawLetters = false
    /// Still names the keyboard before this one if this one was here for less than two seconds.
    private var currentWhenLeft: String?

    init(defaults: UserDefaults, read: @escaping () -> Settings) {
        self.defaults = defaults
        self.read = read
        // Posted in every process that uses the keyboard settings.
        NotificationCenter.default.addObserver(forName: .init("AppleKeyboardsSettingsChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
    }

    /// Another keyboard takes over in this text field.
    /// - Parameter document: nil when the keyboard was closed or its app left. What comes after says nothing then.
    func leave(_ document: UUID?) {
        // Saved, because apps outlive the extension's process.
        defaults.set(document?.uuidString, forKey: Self.key)
        currentWhenLeft = read().current
        isAway = true; sawEmoji = Self.isEmoji(currentWhenLeft); sawLetters = false
    }

    /// True after a detour. In another text field iOS may have brought this keyboard back by itself.
    func comeBack(to document: UUID?) -> Bool {
        settingsChanged()
        isAway = false
        guard let document, defaults.string(forKey: Self.key) == document.uuidString else { return false }
        return sawEmoji && !sawLetters
    }

    func settingsChanged() {
        guard isAway else { return }
        let settings = read()
        if Self.isLetters(settings.lastTyped) || (Self.isLetters(settings.current) && settings.current != currentWhenLeft) { sawLetters = true }
        if Self.isEmoji(settings.current) { sawEmoji = true }
    }

    // System keyboards look like `ko_KR@sw=Korean;hw=Automatic` and `emoji@sw=Emoji`. Extensions, this one
    // included, have a bundle identifier. They leave the space above as they found it, so they do not count.
    nonisolated static func isEmoji(_ keyboard: String?) -> Bool { keyboard?.hasPrefix("emoji@") == true }
    nonisolated static func isLetters(_ keyboard: String?) -> Bool { keyboard?.contains("@") == true && !isEmoji(keyboard) }

    private static let key = "keyboard.leftDocument.v1"

    private static func readSettings() -> Settings {
        let domain = "com.apple.keyboard.preferences" as CFString
        CFPreferencesAppSynchronize(domain)
        let current = CFPreferencesCopyAppValue("KeyboardsCurrentAndNext" as CFString, domain) as? [String]
        return Settings(current: current?.first, lastTyped: CFPreferencesCopyAppValue("KeyboardLastUsed" as CFString, domain) as? String)
    }
}
