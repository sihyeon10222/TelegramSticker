import SwiftUI

enum AppTab: Hashable { case library, gallery, settings }

/// One window shows one of these at a time, whichever screen asked for it.
enum AppSheet: Identifiable {
    case importing(ImportModel)
    case updates(PackUpdatesRequest)
    case optimization(OptimizationSession)
    var id: UUID {
        switch self {
        case .importing(let model): model.id
        case .updates(let request): request.id
        case .optimization(let session): session.id
        }
    }
}

/// Navigation and sheets of one window. Work itself lives in shared objects and outlives them.
@MainActor @Observable
final class AppRouter {
    var tab = AppTab.library
    var sheet: AppSheet?
    var choosesLinkFile = false
    /// Shown as an alert.
    var problem: String?
    /// Set to open an installed pack; the library clears it once the pack is on screen.
    var requestedPackID: String?
    /// Screens that show their own buttons at the bottom right now. See `selectionBar(_:)`.
    var selectionBars = Set<UUID>()
    /// Changes when the user taps the library tab again to return to the pack list.
    private(set) var libraryHomeRequests = 0

    func openPack(_ id: String) {
        tab = .library
        sheet = nil
        requestedPackID = id
    }

    func openLibraryHome() {
        tab = .library
        libraryHomeRequests += 1
    }

    // MARK: Importing

    /// The link screen, filled with `names` or with links that did not finish last time.
    func addPacks(_ names: [String] = []) {
        // The screen that shows running work is more useful than a second, blocked form.
        if names.isEmpty, let work = LibraryActivity.shared.work, show(work) { return }
        let model = ImportModel()
        sheet = .importing(model)
        Task {
            await model.prepare(restoringDraft: names.isEmpty)
            if !names.isEmpty { model.add(names: names) }
        }
    }

    /// One pack with its stickers, before or instead of installing it.
    func previewPack(_ name: String, title: String? = nil, startingAtOnce: Bool = false) {
        let model = ImportModel(singlePack: ImportItem(name: name, title: title))
        sheet = .importing(model)
        Task {
            await model.prepare()
            if startingAtOnce { model.start() } else { await model.lookUp(name) }
        }
    }

    func install(_ names: [String]) {
        let model = ImportModel()
        sheet = .importing(model)
        Task {
            await model.prepare()
            model.add(names: names, lookingUp: false)
            model.start()
        }
    }

    func restoreOriginals(_ packs: [PackManifestV1]) {
        let model = ImportModel(mode: .restore)
        model.add(packs.compactMap { pack in pack.telegramName.map { ImportItem(name: $0, title: pack.title) } })
        sheet = .importing(model)
        Task { await model.prepare() }
    }

    func applyUpdates(_ entries: [PackUpdateEntry]) {
        Task {
            if let model = await ImportModel.beginUpdates(entries) { sheet = .importing(model) }
            else { problem = "업데이트를 시작하지 못했어요. 진행 중인 작업과 인터넷 연결을 확인해 주세요." }
        }
    }

    func openLinkFile(_ url: URL) async {
        guard url.isFileURL else { return }
        do { addPacks(try await Self.packNames(inLinkFile: url)) }
        catch { problem = Self.unreadableLinkFile }
    }

    static let unreadableLinkFile = "링크 목록을 열 수 없어요. 텔레그램 스티커 링크만 담긴 파일인지 확인해 주세요."

    static func packNames(inLinkFile url: URL) async throws -> [String] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let links = try await Task.detached { try PackLinkList.read(url) }.value
        return links.compactMap { try? StickerLink.parse($0) }
    }

    // MARK: Other work

    func optimize(_ request: OptimizationRequest) {
        if let running = LibraryActivity.shared.session as? OptimizationSession { sheet = .optimization(running); return }
        let session = OptimizationCenter.shared.start(request)
        sheet = .optimization(session)
    }

    @discardableResult func show(_ work: LibraryActivity.Work) -> Bool {
        guard case .session(let session) = work else { return false }
        if let model = session as? ImportModel { sheet = .importing(model) }
        else if let session = session as? OptimizationSession { sheet = .optimization(session) }
        return true
    }
}
