import Foundation
#if KEYBOARD_TEST_SUPPORT
@testable import TelegramSticker
#endif

/// The library every keyboard controller of this process starts from.
@MainActor
final class KeyboardLibraryCache {
    static let shared = KeyboardLibraryCache()
    var contents: LibraryContents?
    /// The first read of a process happens on the main thread, once.
    var attemptedFirstRead = false
    /// The app's cache generation that the posters and frames in memory belong to.
    var imageGeneration: String?
}
