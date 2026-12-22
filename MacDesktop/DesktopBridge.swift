import Foundation

/// Everything the Catalyst app and its AppKit plugin share. The two are separate modules that
/// meet at run time, so values cross as encoded data and calls as Objective-C messages.
@MainActor
@objc(SBDesktopPluginProtocol)
protocol DesktopPluginProtocol {
    func start(host: DesktopHostProtocol)
    /// `snapshot` is an encoded `DesktopSnapshot`.
    func updateSnapshot(_ snapshot: Data) async
    /// Nil once the library could be read again.
    func setLibraryProblem(_ message: String?)
    func writeGIFToPasteboard(_ data: Data) throws
    func togglePicker()
    func setLoginEnabled(_ enabled: Bool)
    func setMenuVisible(_ visible: Bool)
    func recordShortcut()
    /// Reapplies defaults after the app erased its preferences.
    func resetPreferences()
}

/// What the plugin asks of the app.
@MainActor
@objc(SBDesktopHostProtocol)
protocol DesktopHostProtocol {
    /// The answer arrives later through `updateSnapshot` when something changed.
    func requestRefresh()
    /// Returns what went wrong, or nil after a successful copy.
    func copySticker(_ id: String) -> String?
    /// Shows a window as the user left it.
    func openLibrary()
    /// Shows a window on its settings tab.
    func openSettings()
    /// `settings` is an encoded `DesktopSettings`.
    func settingsChanged(_ settings: Data)
}

nonisolated struct DesktopSnapshot: Codable, Equatable, Sendable {
    let packs: [DesktopPack]
    /// False when some packs could not be read; saved order and history are then kept.
    let isComplete: Bool
    let cacheGeneration: String?
}

nonisolated struct DesktopPack: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let stickers: [DesktopSticker]
}

/// File paths are already validated by the app; a missing or unsafe file is nil.
nonisolated struct DesktopSticker: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let thumbnail: String?
    let playback: String?
    let animation: String?
}

nonisolated struct DesktopSettings: Codable, Equatable, Sendable {
    let opensAtLogin: Bool
    let showsMenuIcon: Bool
    let shortcut: String
    let problem: String?
}

nonisolated enum DesktopClipboard {
    /// Inside the caches folder. Holds the GIF files that copied stickers refer to.
    static let folder = "StickerBridgeClipboard"
}
