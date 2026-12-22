import Foundation
#if KEYBOARD_TEST_SUPPORT
@testable import TelegramSticker
#endif

/// Library and preference state. UIKit views and interaction tasks stay in the controller.
@MainActor
final class KeyboardState {
    private(set) var packs: [PackManifestV1] = []
    private(set) var selection = KeyboardSelection.all
    private(set) var lastCopiedID: String?
    private(set) var libraryRevision: String?
    private(set) var libraryNote: String?
    private var cacheGeneration: String?
    /// The app's order, before the keyboard's own order is applied.
    private var libraryPacks: [PackManifestV1] = []
    private var stickers: [String: [Sticker]] = [:]
    private var byStickerID: [String: Sticker] = [:]
    private var allSections: [[Sticker]] = []
    private var canPrune = false
    /// Set while a dragged pack is shown in a place that is not saved yet.
    private var packsBeforeMove: [PackManifestV1]?

    private let defaults: UserDefaults
    private let selectionStore: KeyboardSelectionStore
    private let recent: RecentStickerStore
    private let packOrder: KeyboardPackOrderStore
    private let scroll: KeyboardScrollStore
    private let cache: KeyboardLibraryCache

    init(defaults: UserDefaults = .standard, selectionStore: KeyboardSelectionStore? = nil,
         cache: KeyboardLibraryCache? = nil) {
        self.defaults = defaults
        self.selectionStore = selectionStore ?? KeyboardSelectionStore()
        self.cache = cache ?? .shared
        recent = RecentStickerStore(defaults: defaults)
        packOrder = KeyboardPackOrderStore(defaults: defaults)
        scroll = KeyboardScrollStore(defaults: defaults)
    }

    var hasRecentStickers: Bool { !recent.ids.isEmpty }
    var libraryForReload: LibraryContents? { cache.contents }

    // MARK: Lists

    var tabs: [PackTab] {
        [PackTab(selection: .all, title: "전체"), PackTab(selection: .recent, title: "최근 사용")]
            + packs.map { PackTab(selection: .pack($0.id), title: $0.title, cover: stickers[$0.id]?.first) }
    }

    func sections(for selection: KeyboardSelection) -> [[Sticker]] {
        switch selection {
        case .all: allSections
        case .recent: [recent.ids.compactMap { byStickerID[$0] }]
        case .pack(let id): [stickers[id] ?? []]
        }
    }

    var stickerCount: Int { sections(for: selection).reduce(0) { $0 + $1.count } }

    private func updateAllSections() {
        allSections = packs.compactMap { stickers[$0.id] }.filter { !$0.isEmpty }
    }

    // MARK: Selection and position

    func select(_ selection: KeyboardSelection) { self.selection = selection }

    func persistSelection(_ selection: KeyboardSelection) { selectionStore.save(selection) }

    func restoreSelection() { selection = selectionStore.selection }

    func savePosition(_ position: GridPosition, for selection: KeyboardSelection? = nil) {
        scroll.save(position, for: selection ?? self.selection)
    }

    func position(for selection: KeyboardSelection) -> GridPosition { scroll.position(for: selection) }

    // MARK: Preferences

    @discardableResult
    func applyAppResetIfNeeded() -> Bool {
        guard let epoch = UserDefaults(suiteName: LibraryReader.appGroup)?.string(forKey: "appResetEpoch"),
              defaults.string(forKey: "appliedResetEpoch") != epoch else { return false }
        recent.clear()
        packOrder.reset()
        scroll.reset()
        persistSelection(.all)
        select(.all)
        defaults.set(epoch, forKey: "appliedResetEpoch")
        return true
    }

    @discardableResult
    func reloadPreferences() -> Bool {
        let restored = selectionStore.selection
        let selectionChanged = selection != restored
        selection = restored
        let historyChanged = recent.reload()
        let orderChanged = packOrder.reload()
        return selectionChanged || historyChanged || orderChanged
    }

    // MARK: Library

    @discardableResult
    func restoreLibrary() -> Bool {
        let contents: LibraryContents
        let allowPruning: Bool
        if let cached = cache.contents {
            // The app may have changed the packs while the keyboard was away. An unchanged library
            // costs one small file. With warnings every pack would be read again; that waits.
            let fresh = cached.snapshot.warnings.isEmpty ? try? LibraryReader.shared().contents(reusing: cached) : nil
            contents = fresh ?? cached
            allowPruning = contents.snapshot.revision != cached.snapshot.revision
        } else {
            // A failed first read must fall back to reloadLibrary's off-main
            // retry, including when viewWillAppear follows viewDidLoad.
            guard !cache.attemptedFirstRead else { reportReloadFailure(); return false }
            cache.attemptedFirstRead = true
            // Restore metadata before presentation without scanning every asset.
            // Sticker validates only the files requested by the visible UI/copy.
            // Later appearances reuse memory and check publications off-main.
            do { contents = try LibraryReader.shared().contents() }
            catch { reportReloadFailure(); return false }
            allowPruning = true
        }
        guard libraryRevision != contents.snapshot.revision || cacheGeneration != contents.snapshot.cacheGeneration
                || libraryNote != note(for: contents.snapshot) else { return false }
        return acceptLibrary(contents, allowPruning: allowPruning)
    }

    private func note(for snapshot: LibrarySnapshot) -> String? {
        snapshot.warnings.first ?? (snapshot.packs.isEmpty
            ? "설치한 스티커가 없어요. 앱에서 Telegram 팩을 추가해 주세요." : nil)
    }

    /// Returns whether anything on screen can differ.
    @discardableResult
    func acceptLibrary(_ contents: LibraryContents, allowPruning: Bool = true) -> Bool {
        let snapshot = contents.snapshot
        let previousNote = libraryNote, previousSelection = selection
        let previousRecent = recent.ids, previousOrder = packs.map(\.id)
        let changed = libraryRevision != snapshot.revision || cacheGeneration != snapshot.cacheGeneration
        cache.contents = contents
        libraryRevision = snapshot.revision
        cacheGeneration = snapshot.cacheGeneration
        libraryNote = note(for: snapshot)
        libraryPacks = snapshot.packs
        stickers = contents.stickers
        byStickerID = contents.byStickerID
        // An unreadable pack is missing from this snapshot but still installed.
        canPrune = allowPruning && snapshot.warnings.isEmpty
        if canPrune {
            recent.prune(available: contents.stickerIDs)
            if changed { scroll.prune(keeping: Set(snapshot.packs.map(\.id))) }
        }
        restorePackOrder()
        return changed || libraryNote != previousNote || selection != previousSelection
            || recent.ids != previousRecent || packs.map(\.id) != previousOrder
    }

    @discardableResult
    func reportReloadFailure() -> String {
        let note = "공유 목록을 갱신하지 못했어요. 메인 앱에서 확인해 주세요."
        libraryNote = note
        return note
    }

    /// True once after the app cleared its caches.
    func takeImageInvalidation() -> Bool {
        defer { cache.imageGeneration = cacheGeneration }
        return cache.imageGeneration != nil && cache.imageGeneration != cacheGeneration
    }

    // MARK: Copies

    func recordCopy(_ id: String) { recent.record(id); lastCopiedID = id }
    func clearCopiedSticker() { lastCopiedID = nil }
    func clearHistory() { recent.clear(); clearCopiedSticker() }

    // MARK: Pack order

    func restorePackOrder() {
        let byID = Dictionary(uniqueKeysWithValues: libraryPacks.map { ($0.id, $0) })
        packs = packOrder.orderedIDs(available: libraryPacks.map(\.id), prune: canPrune).compactMap { byID[$0] }
        updateAllSections()
        if canPrune, case .pack(let id) = selection, byID[id] == nil {
            persistSelection(.all)
            select(.all)
        }
    }

    func resetPackOrder() {
        packOrder.reset()
        restorePackOrder()
    }

    /// Shows a dragged pack in its new place. `finishPackMove` keeps or reverts it.
    func previewPackMove(from source: Int, to target: Int) {
        if packsBeforeMove == nil { packsBeforeMove = packs }
        let pack = packs.remove(at: source)
        packs.insert(pack, at: target)
    }

    var isMovingPack: Bool { packsBeforeMove != nil }

    /// Returns whether a new order was saved.
    @discardableResult
    func finishPackMove(commit: Bool) -> Bool {
        guard let original = packsBeforeMove else { return false }
        packsBeforeMove = nil
        let order = packs.map(\.id), previous = original.map(\.id)
        guard commit, order != previous, packOrder.reorder(order, available: previous) else {
            packs = original
            return false
        }
        updateAllSections()
        return true
    }

    @discardableResult
    func movePack(_ id: String, offset: Int) -> Bool {
        guard packOrder.move(id, offset: offset, available: packs.map(\.id)) else { return false }
        restorePackOrder()
        return true
    }
}
