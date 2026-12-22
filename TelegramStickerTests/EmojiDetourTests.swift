import Foundation
import Testing
@testable import TelegramSticker

/// Replays what iOS 27.3 wrote into its keyboard settings in recorded switches.
@MainActor
final class EmojiDetourTests {
    private let ours = "com.sihyeon.TelegramSticker.StickerKeyboard", emoji = "emoji@sw=Emoji"
    private let korean = "ko_KR@sw=Korean;hw=Automatic", english = "en_US@sw=QWERTY;hw=Automatic"
    private let suite = "EmojiDetourTests.\(UUID().uuidString)", field = UUID()
    private let defaults: UserDefaults
    private var settings = EmojiDetour.Settings()
    private lazy var detour = EmojiDetour(defaults: defaults) { [unowned self] in settings }

    init() { defaults = UserDefaults(suiteName: suite)! }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    private func write(_ current: String, typed: String) { settings = .init(current: current, lastTyped: typed); detour.settingsChanged() }
    /// Leaves after more than two seconds, unless `current` names an older keyboard.
    private func leave(_ field: UUID?, current: String? = nil) { settings = .init(current: current ?? ours, lastTyped: ours); detour.leave(field) }

    @Test func emojiAndStraightBack() {
        leave(field); write(emoji, typed: ours)
        #expect(detour.comeBack(to: field))
        // After a short stay here, iOS writes this keyboard down once more while emoji is on screen.
        leave(field); write(emoji, typed: ours); write(ours, typed: ours)
        #expect(detour.comeBack(to: field))
    }

    @Test func aShortStayBetweenTwoDetours() {
        leave(field, current: emoji); write(ours, typed: ours)
        #expect(detour.comeBack(to: field))
        // The older keyboard named here was before this one, not after it.
        leave(field, current: korean); write(korean, typed: ours); write(emoji, typed: ours)
        #expect(detour.comeBack(to: field))
    }

    @Test func lettersOnTheWayDoNotCountAsADetour() {
        leave(field); write(ours, typed: korean); write(korean, typed: korean); settings = .init(current: korean, lastTyped: ours)
        #expect(!detour.comeBack(to: field))
        leave(field); write(emoji, typed: ours); write(emoji, typed: korean); settings = .init(current: emoji, lastTyped: ours)
        #expect(!detour.comeBack(to: field))
        // Letters, emoji, and the same letters again for a second: nothing tells of the return.
        leave(field); write(ours, typed: english); write(english, typed: english); write(emoji, typed: english); settings = .init(current: emoji, lastTyped: ours)
        #expect(!detour.comeBack(to: field))
        // Messages does not write down what was typed with last.
        leave(field); write(emoji, typed: ours); write(korean, typed: ours)
        #expect(!detour.comeBack(to: field))
    }

    @Test func aSwitchTooShortToBeWrittenDownIsNotNoticed() {
        leave(field)
        #expect(!detour.comeBack(to: field))
    }

    /// iOS brings this keyboard back by itself in the next field, whatever was used before.
    @Test func anotherFieldOrALeftAppSaysNothing() {
        leave(field); write(emoji, typed: ours)
        #expect(!detour.comeBack(to: UUID()))
        leave(field); write(emoji, typed: ours)
        #expect(!detour.comeBack(to: nil))
        leave(nil); write(emoji, typed: ours)
        #expect(!detour.comeBack(to: field))
    }

    /// The system may end the keyboard's process while another keyboard is in use.
    @Test func aNewProcessReadsTheCurrentKeyboard() {
        func restarted(_ settings: EmojiDetour.Settings) -> Bool { EmojiDetour(defaults: defaults) { settings }.comeBack(to: field) }
        leave(field)
        #expect(restarted(.init(current: emoji, lastTyped: ours)))
        #expect(!restarted(.init(current: korean, lastTyped: ours)))
        #expect(!restarted(.init(current: ours, lastTyped: ours)))
        // Without readable settings nothing is known.
        #expect(!restarted(.init()))
    }

    @Test func extensionsAreNeitherEmojiNorLetters() {
        for name in [ours, "com.example.keys", nil] { #expect(!EmojiDetour.isEmoji(name) && !EmojiDetour.isLetters(name)) }
        #expect(EmojiDetour.isEmoji(emoji) && !EmojiDetour.isLetters(emoji))
        #expect(EmojiDetour.isLetters(korean) && !EmojiDetour.isEmoji(korean))
    }
}
