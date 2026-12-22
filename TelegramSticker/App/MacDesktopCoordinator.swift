#if targetEnvironment(macCatalyst)
import Observation
import UIKit

/// The app's side of the AppKit plugin: prepares the library for the popup, copies stickers,
/// and brings the right window forward.
@MainActor @Observable
final class MacDesktopCoordinator: NSObject, DesktopHostProtocol {
    static let shared = MacDesktopCoordinator()
    /// Nil when the plugin could not be loaded.
    private(set) var desktopSettings: DesktopSettings?
    /// The settings were requested while no window was open; the next window shows them.
    @ObservationIgnored var managementPending = false
    /// The window used last, also while another app is in front.
    @ObservationIgnored weak var lastActiveScene: UIWindowScene?
    @ObservationIgnored private var plugin: DesktopPluginProtocol?
    @ObservationIgnored private var stickers: [String: Sticker] = [:]
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var sent: LibraryVersion?

    /// What the popup last received.
    private struct LibraryVersion: Equatable {
        let revision: String
        let cacheGeneration: String?
        let warnings: [String]
    }

    func start() {
        guard plugin == nil, let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("StickerBridgeDesktop.bundle"),
              let bundle = Bundle(url: url), bundle.load(),
              let type = bundle.principalClass as? NSObject.Type,
              let plugin = type.init() as? DesktopPluginProtocol else { return }
        self.plugin = plugin
        StickerCopyService.macGIFWriter = { data in try plugin.writeGIFToPasteboard(data) }
        plugin.start(host: self)
        requestRefresh()
    }

    func togglePicker() { plugin?.togglePicker() }
    func recordShortcut() { plugin?.recordShortcut() }
    func setLogin(_ enabled: Bool) { plugin?.setLoginEnabled(enabled) }
    func setMenu(_ visible: Bool) { plugin?.setMenuVisible(visible) }
    func resetPreferences() { plugin?.resetPreferences() }

    // MARK: DesktopHostProtocol

    func requestRefresh() {
        guard refreshTask == nil else { return }
        refreshTask = Task {
            defer { refreshTask = nil }
            do { try await refresh() }
            catch { plugin?.setLibraryProblem("스티커 목록을 읽지 못했어요. 앱에서 확인해 주세요.") }
        }
    }

    func copySticker(_ id: String) -> String? {
        guard let sticker = stickers[id] else { return "스티커 파일을 찾을 수 없어요." }
        let result = StickerCopyService().copy(sticker, isAllowed: true)
        return result == .copied ? nil : result.message
    }

    func openLibrary() { openWindow(showingSettings: false) }
    func openSettings() { openWindow(showingSettings: true) }

    func settingsChanged(_ settings: Data) {
        let settings = try? JSONDecoder().decode(DesktopSettings.self, from: settings)
        if desktopSettings != settings { desktopSettings = settings }
    }

    // MARK: Library

    private func refresh() async throws {
        let contents = try await LibrarySnapshotLoader.shared.loadShared()
        let snapshot = contents.snapshot
        plugin?.setLibraryProblem(snapshot.warnings.first)
        let version = LibraryVersion(revision: snapshot.revision, cacheGeneration: snapshot.cacheGeneration, warnings: snapshot.warnings)
        guard sent != version else { return }
        let data = try await Task.detached(priority: .userInitiated) {
            try JSONEncoder().encode(DesktopSnapshot(contents))
        }.value
        stickers = contents.byStickerID
        await plugin?.updateSnapshot(data)
        sent = version
    }

    // MARK: Windows

    private func openWindow(showingSettings: Bool) {
        // Called from inside AppKit's own event handling, where UIKit cannot open a scene yet.
        DispatchQueue.main.async { [self] in
            let scene = currentScene
            UIApplication.shared.requestSceneSessionActivation(scene?.session, userActivity: nil, options: nil)
            guard showingSettings else { return }
            // A new window does not exist yet and would miss the notification.
            managementPending = scene == nil
            if let scene { NotificationCenter.default.post(name: .macOpenManagement, object: scene) }
        }
    }

    /// The window used last, or any open one. `connectedScenes` has no order of its own.
    private var currentScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0 === lastActiveScene } ?? scenes.first
    }
}

private extension DesktopSnapshot {
    /// Checks every file once and each directory once for the whole snapshot.
    nonisolated init(_ contents: LibraryContents) {
        var checkedDirectories = Set<String>()
        func path(_ relative: String?) -> String? {
            relative.flatMap { try? contents.reader.file($0, checkedDirectories: &checkedDirectories).path }
        }
        let packs = contents.snapshot.packs.map { pack in
            DesktopPack(id: pack.id, title: pack.title, stickers: pack.stickers.map { sticker in
                DesktopSticker(id: pack.id + "." + sticker.id, name: sticker.name, thumbnail: path(sticker.thumbnailPath),
                               playback: path(sticker.playbackPath), animation: path(sticker.animationPath))
            })
        }
        self.init(packs: packs, isComplete: contents.snapshot.warnings.isEmpty, cacheGeneration: contents.snapshot.cacheGeneration)
    }
}

extension Notification.Name {
    /// The settings were requested. `object` is the one window scene that should show them.
    static let macOpenManagement = Notification.Name("macOpenManagement")
}
#endif
