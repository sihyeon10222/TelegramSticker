import CoreGraphics
import Testing
@testable import TelegramSticker

/// The sizes an iPhone 18 Pro Max gave the keyboard on iOS 27.3, for a field with a suggestion
/// bar (255) and one without (228).
struct SystemTopGapTests {
    private let usual: [CGFloat] = [255, 228], added: CGFloat = 17 - 1 / 3

    private func isMissing(at height: CGFloat, afterSwitch: Bool = false) -> Bool {
        var gap = SystemTopGap(wasSwitched: afterSwitch)
        gap.appeared(at: height, usual: usual, added: added)
        return gap.isMissing
    }

    @Test func anAppThatHasShownNoKeyboardLeavesNoSpace() { #expect(isMissing(at: 224)) }

    @Test(arguments: [245, 272] as [CGFloat])
    func anAppThatShowedALetterKeyboardLeavesSpace(height: CGFloat) { #expect(!isMissing(at: height)) }

    @Test(arguments: [255, 228] as [CGFloat])
    func theUsualHeightMeansThatTheSpaceIsThere(height: CGFloat) { #expect(!isMissing(at: height)) }

    @Test func closingKeepsTheSpaceMissingAndSwitchingBringsItBack() {
        for height in usual.map({ $0 + added }) {
            #expect(isMissing(at: height))
            #expect(!isMissing(at: height, afterSwitch: true))
        }
        var gap = SystemTopGap()
        gap.disappeared(animated: true)
        gap.appeared(at: 255 + added, usual: usual, added: added)
        #expect(gap.isMissing)
        gap.disappeared(animated: false)
        gap.appeared(at: 255 + added, usual: usual, added: added)
        #expect(!gap.isMissing)
    }

    @Test func onlyIPhonesInPortraitHaveTheSpace() {
        let phone = CGSize(width: 440, height: 956)
        #expect(SystemKeyboardHeight.topGap(screen: phone, landscape: false, pad: false) == 17)
        #expect(SystemKeyboardHeight.topGap(screen: phone, landscape: true, pad: false) == 0)
        #expect(SystemKeyboardHeight.topGap(screen: CGSize(width: 834, height: 1210), landscape: false, pad: true) == 0)
        #expect(SystemKeyboardHeight.topGap(screen: CGSize(width: 669, height: 951), landscape: false, pad: false) == 0)
    }
}
