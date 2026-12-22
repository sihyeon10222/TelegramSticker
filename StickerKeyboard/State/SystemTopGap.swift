import CoreGraphics
import Foundation

/// The space iOS puts above this keyboard, on an iPhone in portrait. It belongs to the keyboard's
/// background, and an extension cannot draw there.
///
/// iOS computes it from the system keyboard the app showed last: 17 pt after letters, 21 pt after
/// emoji, and none when the app has not shown one yet. It then stays like that until the next
/// switch. Left alone, the keyboard is a different height each time.
///
/// iOS does not tell the extension, but it gives itself away. Each app first tries the height of
/// the keyboard it showed last, and a smaller default when there was none. And a keyboard that is
/// closed leaves with an animation, while one that is switched away does not.
///
/// One case stays hidden: leaving an app after closing the keyboard also takes the space away.
nonisolated struct SystemTopGap: Equatable {
    enum Space: CaseIterable { case letters, emoji, none }
    private(set) var space = Space.letters
    /// The keyboard was switched away, or its app was left, since it was last on screen.
    private var wasSwitched: Bool

    /// - Parameters:
    ///   - height: the first size of an appearance.
    ///   - usual: the heights this keyboard asks for, with and without a suggestion bar beside it.
    ///   - added: what it asks for on top in each case. See `SystemKeyboardHeight.added`.
    ///   - afterEmoji: whether the user just came back from the emoji keyboard. See `EmojiDetour`.
    mutating func appeared(at height: CGFloat, usual: [CGFloat], added: (Space) -> CGFloat, afterEmoji: Bool) {
        let current: Space = afterEmoji ? .emoji : .letters
        if let remembered = Space.allCases.first(where: { space in usual.contains { abs($0 + added(space) - height) < 0.2 } }) {
            // How this app showed the keyboard last. A switch has brought the space back since.
            space = wasSwitched ? current : remembered
        } else {
            // Less than any system keyboard leaves: this app has not shown one yet.
            space = height < (usual.min() ?? 0) + added(.none) - 4 ? .none : current
        }
    }

    /// In landscape there is no space, and the first size says nothing. It may be back once the phone is turned.
    mutating func appearedWithoutSpace(afterEmoji: Bool) { space = afterEmoji ? .emoji : .letters }

    mutating func disappeared(animated: Bool) { wasSwitched = !animated }

    // MARK: Saving

    // Apps outlive the extension's process.
    private static let key = "keyboard.wasSwitchedAway.v1"
    init(wasSwitched: Bool = false) { self.wasSwitched = wasSwitched }
    init(saved defaults: UserDefaults) { wasSwitched = defaults.bool(forKey: Self.key) }
    func save(in defaults: UserDefaults) { defaults.set(wasSwitched, forKey: Self.key) }
}
