import CoreGraphics
import Testing
@testable import TelegramSticker

/// The sizes an iPhone 18 Pro Max gave the keyboard on iOS 27.3, for a field with a suggestion
/// bar (255) and one without (228).
struct SystemTopGapTests {
    private let usual: [CGFloat] = [255, 228]
    private func added(_ space: SystemTopGap.Space) -> CGFloat { SystemKeyboardHeight.added(for: space, pixel: 1 / 3) }

    private func space(at height: CGFloat, afterSwitch: Bool = false, afterEmoji: Bool = false) -> SystemTopGap.Space {
        var gap = SystemTopGap(wasSwitched: afterSwitch)
        gap.appeared(at: height, usual: usual, added: added, afterEmoji: afterEmoji)
        return gap.space
    }

    /// Also right after emoji in another app: this one still has shown nothing.
    @Test func anAppThatHasShownNoKeyboardLeavesNoSpace() {
        #expect(space(at: 224) == .none)
        #expect(space(at: 224, afterSwitch: true, afterEmoji: true) == .none)
    }

    @Test(arguments: [245, 272] as [CGFloat])
    func anAppThatShowedASystemKeyboardLeavesSpace(height: CGFloat) {
        #expect(space(at: height) == .letters)
        #expect(space(at: height, afterSwitch: true, afterEmoji: true) == .emoji)
    }

    @Test(arguments: SystemTopGap.Space.allCases)
    func closingKeepsTheSpaceAndSwitchingSetsItAnew(before: SystemTopGap.Space) {
        for height in usual.map({ $0 + added(before) }) {
            #expect(space(at: height) == before)
            #expect(space(at: height, afterSwitch: true) == .letters)
            #expect(space(at: height, afterSwitch: true, afterEmoji: true) == .emoji)
        }
    }

    @Test func onlyAnAnimatedDisappearanceIsAClosedKeyboard() {
        var gap = SystemTopGap()
        gap.disappeared(animated: true)
        gap.appeared(at: 255 + added(.none), usual: usual, added: added, afterEmoji: false)
        #expect(gap.space == .none)
        gap.disappeared(animated: false)
        gap.appeared(at: 255 + added(.none), usual: usual, added: added, afterEmoji: false)
        #expect(gap.space == .letters)
    }

    /// With what iOS leaves in each case (17, 21 and 0), the keyboard starts within a pixel of the same place.
    @Test func everyCaseEndsAtTheSameHeight() {
        for (space, left) in [(SystemTopGap.Space.letters, 17), (.emoji, 21), (.none, 0)] as [(SystemTopGap.Space, CGFloat)] {
            #expect(abs(left + added(space) - 17) < 0.34)
        }
    }

    @Test func inLandscapeOnlyEmojiIsRemembered() {
        var gap = SystemTopGap(wasSwitched: true)
        gap.appearedWithoutSpace(afterEmoji: true)
        #expect(gap.space == .emoji)
        gap.appearedWithoutSpace(afterEmoji: false)
        #expect(gap.space == .letters)
    }

    @Test func onlyIPhonesInPortraitHaveTheSpace() {
        let phone = CGSize(width: 440, height: 956)
        #expect(SystemKeyboardHeight.hasTopGap(screen: phone, landscape: false, pad: false))
        #expect(!SystemKeyboardHeight.hasTopGap(screen: phone, landscape: true, pad: false))
        #expect(!SystemKeyboardHeight.hasTopGap(screen: CGSize(width: 834, height: 1210), landscape: false, pad: true))
        #expect(!SystemKeyboardHeight.hasTopGap(screen: CGSize(width: 669, height: 951), landscape: false, pad: false))
    }
}
