import CoreGraphics
import Testing
@testable import TelegramSticker

/// Keyboard frame heights measured on iOS 27.3 with the Korean and English system keyboards.
/// `strip` is what UIKit adds to the height an extension requests on that device.
struct SystemKeyboardHeightTests {
    struct Device: Sendable {
        let name: String, screen: CGSize, pad: Bool
        /// (with suggestions, without, strip)
        let portrait: (CGFloat, CGFloat, CGFloat), landscape: (CGFloat, CGFloat, CGFloat)?
    }
    static let devices = [
        Device(name: "iPhone 18 Pro Max", screen: CGSize(width: 440, height: 956), pad: false, portrait: (347, 320, 92), landscape: (224, 180, 20)),
        Device(name: "iPhone Air", screen: CGSize(width: 420, height: 912), pad: false, portrait: (347, 320, 92), landscape: (224, 180, 20)),
        Device(name: "iPhone 18 Pro", screen: CGSize(width: 402, height: 874), pad: false, portrait: (328, 301, 92), landscape: (224, 180, 20)),
        Device(name: "iPhone 15 Pro", screen: CGSize(width: 393, height: 852), pad: false, portrait: (328, 301, 92), landscape: (224, 180, 20)),
        Device(name: "iPhone 17e", screen: CGSize(width: 390, height: 844), pad: false, portrait: (328, 301, 92), landscape: (224, 180, 20)),
        Device(name: "iPhone 13 mini", screen: CGSize(width: 375, height: 812), pad: false, portrait: (337, 310, 92), landscape: (231, 187, 20)),
        Device(name: "iPhone SE", screen: CGSize(width: 375, height: 667), pad: false, portrait: (260, 233, 17), landscape: (206, 162, 0)),
        Device(name: "iPhone Duo, outer", screen: CGSize(width: 466, height: 678), pad: false, portrait: (304, 265, 37), landscape: (230, 193, 23)),
        Device(name: "iPhone Duo, inner", screen: CGSize(width: 669, height: 951), pad: false, portrait: (350, 311, 75), landscape: (264, 227, 23)),
        Device(name: "iPad mini", screen: CGSize(width: 756, height: 1158), pad: true, portrait: (340, 340, 75), landscape: (428, 428, 75)),
        Device(name: "iPad Pro 11", screen: CGSize(width: 834, height: 1210), pad: true, portrait: (340, 340, 75), landscape: (428, 428, 75)),
        Device(name: "iPad Pro 13", screen: CGSize(width: 1032, height: 1376), pad: true, portrait: (403, 403, 75), landscape: (498, 498, 75))
    ]

    @Test(arguments: devices) func matchesTheSystemKeyboard(device: Device) {
        func total(_ landscape: Bool, _ suggestions: Bool, _ strip: CGFloat) -> CGFloat {
            // Rotation swaps the screen's sides; the result must not depend on their order.
            let size = landscape ? CGSize(width: device.screen.height, height: device.screen.width) : device.screen
            return SystemKeyboardHeight.requested(screen: size, landscape: landscape, pad: device.pad, suggestions: suggestions) + strip
        }
        #expect(total(false, true, device.portrait.2) == device.portrait.0, "\(device.name)")
        #expect(total(false, false, device.portrait.2) == device.portrait.1, "\(device.name)")
        guard let landscape = device.landscape else { return }
        #expect(total(true, true, landscape.2) == landscape.0, "\(device.name)")
        #expect(total(true, false, landscape.2) == landscape.1, "\(device.name)")
    }

    /// Measured on an iPad Pro 13: the small keyboard is as tall lying down as upright.
    @Test(arguments: [false, true]) func theFloatingKeyboardIsAsTallAsTheSystems(landscape: Bool) {
        for device in Self.devices where device.pad {
            for (suggestions, height) in [(true, 269.5), (false, 225.5)] as [(Bool, CGFloat)] {
                #expect(SystemKeyboardHeight.requested(screen: device.screen, landscape: landscape, pad: true, floating: true, suggestions: suggestions) == height)
            }
        }
    }

    @Test func onlyTheSmallKeyboardOfAnIPadFloats() {
        #expect(SystemKeyboardHeight.isFloating(width: 320, pad: true))
        #expect(!SystemKeyboardHeight.isFloating(width: 744, pad: true))
        #expect(!SystemKeyboardHeight.isFloating(width: 320, pad: false))
        #expect(!SystemKeyboardHeight.isFloating(width: 0, pad: true), "Not laid out yet")
    }
}
