import Foundation

@MainActor
@objc(SBDesktopPluginProtocol)
protocol DesktopPluginProtocol {
    func start(snapshot: @escaping () -> [NSDictionary], copy: @escaping (String) -> String?, openManagement: @escaping () -> Void)
    /// `complete` is false when some packs could not be read; saved order and history are then kept.
    func updateSnapshot(_ snapshot: [NSDictionary], complete: Bool)
    func setLibraryStatus(_ message: String?)
    func writeGIFToPasteboard(_ data: Data) throws
    func showManagement()
    func togglePicker()
    func settings() -> NSDictionary
    func setLoginEnabled(_ enabled: Bool)
    func recordShortcut()
    func setMenuVisible(_ visible: Bool)
    /// Reapply defaults after the app erased its preferences.
    func resetPreferences()
}
