import SwiftUI

struct LibraryView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = LibraryModel()
    @State private var openPackID: String?
    /// What the open pack showed last. Once deleted it is no longer in the library, but still sliding away.
    @State private var lastShown: (pack: PackManifestV1, stickers: [Sticker])?
    /// The pack fills a second column nobody asked for. One column must not open into it, unless it was used.
    @State private var openedByLayout = false
    /// One column went back to the list. The open pack is only still there to slide away.
    @State private var leaving = false
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    @State private var deletion: PackDeletion?
    private var activity: LibraryActivity { .shared }

    var body: some View {
        GeometryReader { geometry in
            let wide = Self.isWide(geometry.size)
            NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
                PackListView(model: model, isSidebar: wide, openPackID: openPackID, editMode: listEditMode(wide: wide), selection: $selection,
                    actions: .init(open: open,
                        checkUpdates: { router.sheet = .updates(PackUpdatesRequest(packIDs: $0, checkOnOpen: true)); endEditing() },
                        optimize: { router.optimize(OptimizationRequest(packIDs: $0)); endEditing() },
                        delete: { deletion = PackDeletion(ids: $0, packs: model.packs) },
                        refresh: refreshUpdates))
                    .modifier(LibrarySidebarWidth(container: geometry.size, isExpanded: wide && columnVisibility != .detailOnly && router.tab == .library))
            } detail: {
                detail(wide: wide)
            }
            .navigationSplitViewStyle(.balanced)
            // The tab bar runs with a compact size class; the columns follow the real width.
            .environment(\.horizontalSizeClass, wide ? .regular : .compact)
            // Runs again whenever the tab comes back.
            .onChange(of: wide, initial: true) { _, wide in
                columnVisibility = wide ? .all : .automatic
                if wide {
                    if leaving { openPackID = nil; leaving = false }
                    openFirstPackIfNeeded()
                    return
                }
                if openedByLayout { openPackID = nil }
                compactColumn = openPackID == nil || leaving ? .sidebar : .detail
            }
            .onChange(of: compactColumn) {
                // Neither a hidden sidebar in two columns nor leaving the tab is going back.
                if compactColumn == .detail { leaving = false } else if !wide, router.tab == .library { leaving = openPackID != nil }
            }
            // Going back closes the pack, but only once it is out of sight: closed at once, it would slide away empty.
            .task(id: leaving) {
                guard leaving, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                openPackID = nil; leaving = false
            }
            .onChange(of: model.packs.map(\.id)) { _, ids in
                selection.formIntersection(ids)
                if let openPackID, !ids.contains(openPackID) {
                    if wide { self.openPackID = nil } else { compactColumn = .sidebar; leaving = true }
                }
                if wide { openFirstPackIfNeeded() }
                openRequestedPack()
            }
        }
        .packDeletionAlert($deletion) { ids in
            // Editing that starts while a swiped pack is still being deleted goes on.
            let editing = editMode != .inactive
            Task {
                if let problem = await model.delete(ids: ids) { router.problem = problem }
                if editing { endEditing() }
            }
        }
        .onChange(of: editMode) { if editMode == .inactive { selection = [] } }
        .onChange(of: router.tab) { if router.tab != .library { endEditing() } }
        .onChange(of: router.libraryHomeRequests) { endEditing(); compactColumn = .sidebar; columnVisibility = .all }
        .onChange(of: router.requestedPackID, initial: true) { openRequestedPack() }
        .onChange(of: activity.libraryChangeID) { refresh() }
        .onChange(of: activity.isBusy) { if !activity.isBusy { refresh() } }
        .onChange(of: scenePhase) { if scenePhase == .active { refresh() } }
        .task {
            #if DEBUG
            await ImportPreviewFixture.prepareLibraryIfRequested(model: model)
            #endif
            await model.start()
        }
    }

    /// Two columns on iPad and Mac windows with room for both, and on iPhone in landscape.
    private static func isWide(_ size: CGSize) -> Bool {
        #if targetEnvironment(macCatalyst)
        size.width >= 760
        #else
        size.width >= 600 && (UIDevice.current.userInterfaceIdiom == .pad || size.width > size.height)
        #endif
    }

    private var openPack: (pack: PackManifestV1, stickers: [Sticker])? {
        if let pack = model.packs.first(where: { $0.id == openPackID }) { return (pack, model.stickers(in: pack)) }
        return lastShown?.pack.id == openPackID ? lastShown : nil
    }

    /// While a pack slides in, a tap where its back button will be still reaches the list's edit button.
    /// Editing would then run unseen behind the pack and take the tab bar away from it.
    private func listEditMode(wide: Bool) -> Binding<EditMode> {
        Binding(get: { editMode }, set: { mode in
            guard mode == .inactive || wide || compactColumn == .sidebar else { return }
            editMode = mode
        })
    }

    @ViewBuilder private func detail(wide: Bool) -> some View {
        if let (pack, stickers) = openPack {
            PackDetailView(pack: pack, stickers: stickers, actions: .init(
                used: keepOpen,
                checkUpdates: { keepOpen(); router.sheet = .updates(PackUpdatesRequest(packIDs: [pack.id], checkOnOpen: true)) },
                refresh: refreshUpdates,
                retryMissing: {
                    keepOpen()
                    if let name = pack.telegramName { router.previewPack(name, title: pack.title, startingAtOnce: true) }
                },
                optimize: { keepOpen(); router.optimize(OptimizationRequest(packIDs: [pack.id], stickerIDs: $0)) },
                restoreOriginals: { keepOpen(); router.restoreOriginals([pack]) },
                delete: { keepOpen(); deletion = PackDeletion(ids: [pack.id], packs: model.packs) }))
                .onChange(of: pack.revision, initial: true) { lastShown = (pack, stickers) }
                .id(pack.id)
        } else if wide {
            ContentUnavailableView("팩을 선택하세요", systemImage: "square.stack")
        }
    }

    private func open(_ pack: PackManifestV1) {
        openedByLayout = false
        leaving = false
        openPackID = pack.id
        compactColumn = .detail
    }

    /// A pack that opened by itself is now in use, so turning the phone to one column must not close it.
    private func keepOpen() {
        guard openedByLayout else { return }
        openedByLayout = false
        compactColumn = .detail
    }

    /// Two columns with nothing selected would leave most of the screen blank.
    private func openFirstPackIfNeeded() {
        guard openPackID == nil, let first = model.packs.first else { return }
        openedByLayout = true
        openPackID = first.id
    }

    private func openRequestedPack() {
        guard let id = router.requestedPackID, let pack = model.packs.first(where: { $0.id == id }) else { return }
        router.requestedPackID = nil
        endEditing()
        open(pack)
    }

    private func refresh() { Task { await model.refresh() } }

    private func refreshUpdates() async {
        await model.refresh()
        await PackUpdateService.shared.check(packs: model.packs, notify: true)
        await model.refresh()
    }

    private func endEditing() {
        guard editMode != .inactive else { return }
        SelectionToggleButton.update { editMode = .inactive }
    }
}
