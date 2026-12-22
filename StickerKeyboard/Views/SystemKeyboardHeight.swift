import CoreGraphics

/// The height to request so that this keyboard is exactly as tall as the system letter
/// keyboards, and the host's text field does not move when the user switches between them.
///
/// Extensions cannot ask for that height and are not told how tall the previous keyboard was.
/// The values are the keyboard frames iOS 27.3 reports to apps, minus the strip that UIKit
/// adds to an extension itself (globe and dictation keys, rounded top).
nonisolated enum SystemKeyboardHeight {
    private struct Metrics {
        /// Height without the suggestion bar, and the height of that bar.
        let letters: CGFloat, suggestions: CGFloat
    }

    /// The small keyboard that an iPad floats above the app. It looks and measures the same however
    /// large the iPad is and whichever way it is turned.
    static func isFloating(width: CGFloat, pad: Bool) -> Bool { pad && width > 0 && width < 400 }

    /// - Parameter suggestions: whether the system keyboard shows its suggestion bar.
    static func requested(screen: CGSize, landscape: Bool, pad: Bool, floating: Bool = false, suggestions: Bool) -> CGFloat {
        let width = min(screen.width, screen.height), height = max(screen.width, screen.height)
        if floating { return 225.5 + (suggestions ? 44 : 0) }
        if pad { // Docked, the shortcut bar stays, whatever the field asks for.
            return width >= 1000 ? (landscape ? 423 : 328) : (landscape ? 353 : 265)
        }
        let metrics = phone(width: width, height: height, landscape: landscape)
        return metrics.letters + (suggestions ? metrics.suggestions : 0)
    }

    /// What to add to the requested height so that the keyboard starts where it does after letters.
    ///
    /// Each amount is one pixel short, so that no sum can be mistaken for the height of a system
    /// keyboard or for the default of an app that has not shown any.
    static func added(for space: SystemTopGap.Space, pixel: CGFloat) -> CGFloat {
        switch space {
        case .letters: 0
        case .emoji: 17 - 21 + pixel
        case .none: 17 - pixel
        }
    }

    /// Where iOS leaves the space that `SystemTopGap` is about: above iPhones in portrait, except
    /// the wide inner screen of an iPhone Duo.
    static func hasTopGap(screen: CGSize, landscape: Bool, pad: Bool) -> Bool {
        !pad && !landscape && min(screen.width, screen.height) < 600
    }

    private static func phone(width: CGFloat, height: CGFloat, landscape: Bool) -> Metrics {
        switch height / width {
        case ..<1.6: // iPhone Duo: inner screen when wide, outer screen otherwise
            if width >= 600 {
                landscape ? Metrics(letters: 204, suggestions: 37) : Metrics(letters: 236, suggestions: 39)
            } else {
                landscape ? Metrics(letters: 170, suggestions: 37) : Metrics(letters: 228, suggestions: 39)
            }
        case ..<1.9: // Home button
            landscape ? Metrics(letters: 162, suggestions: 44) : Metrics(letters: 216, suggestions: 27)
        default:
            if landscape { Metrics(letters: width < 390 ? 167 : 160, suggestions: 44) }
            else { Metrics(letters: width < 390 ? 218 : width < 414 ? 209 : 228, suggestions: 27) }
        }
    }
}
