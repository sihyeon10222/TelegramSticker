import CoreGraphics
import Foundation

/// The space iOS puts above this keyboard, on an iPhone in portrait. It belongs to the keyboard's
/// background, and an extension cannot draw there.
///
/// iOS takes it over from the keyboard that was on screen before: 17 pt after a system letter
/// keyboard, and none when this keyboard is the first one an app shows. It then stays like that
/// until the next switch. Left alone, the keyboard is a different height each time.
///
/// iOS does not tell the extension, but it gives itself away. Each app first tries the height of
/// the keyboard it showed last, and a smaller default when there was none. And a keyboard that is
/// closed leaves with an animation, while one that is switched away does not.
nonisolated struct SystemTopGap: Equatable {
    /// True while iOS leaves no space, so the keyboard has to ask for it and keep it free.
    private(set) var isMissing = false
    /// The keyboard was switched away, or its app was left, since it was last on screen.
    private var wasSwitched: Bool

    /// - Parameters:
    ///   - height: the first size of an appearance.
    ///   - usual: the heights this keyboard asks for, with and without a suggestion bar beside it.
    ///   - added: what it asks for on top while the space is missing. One pixel less than the space,
    ///     so that the sum cannot be mistaken for the height of a system keyboard.
    mutating func appeared(at height: CGFloat, usual: [CGFloat], added: CGFloat) {
        func isOne(of heights: [CGFloat]) -> Bool { heights.contains { abs($0 - height) < 0.2 } }
        if isOne(of: usual) {
            isMissing = false
        } else if isOne(of: usual.map { $0 + added }) {
            // This app remembers the keyboard without the space. After a switch it has it again.
            isMissing = !wasSwitched
        } else {
            // Less than any system keyboard leaves: this app has not shown one yet.
            isMissing = height < (usual.min() ?? 0) + added - 4
        }
    }

    mutating func disappeared(animated: Bool) { wasSwitched = !animated }

    // MARK: Saving

    // Apps outlive the extension's process.
    private static let key = "keyboard.wasSwitchedAway.v1"
    init(wasSwitched: Bool = false) { self.wasSwitched = wasSwitched }
    init(saved defaults: UserDefaults) { wasSwitched = defaults.bool(forKey: Self.key) }
    func save(in defaults: UserDefaults) { defaults.set(wasSwitched, forKey: Self.key) }
}
