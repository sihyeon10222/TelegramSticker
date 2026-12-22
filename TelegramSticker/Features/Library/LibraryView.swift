import SwiftUI

struct LibraryView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = LibraryModel()
    @State private var openPackID: String?
    /// The pack fills a second column nobody asked for. One column must not open into it.
    @State private var openedByLayout = false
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
                PackListView(model: model, isSidebar: wide, openPackID: openPackID, editMode: $editMode, selection: $selection,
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
            .onChange(of: wide, initial: true) { _, wide in
                columnVisibility = wide ? .all : .automatic
                if wide { openFirstPackIfNeeded(); return }
                if openedByLayout { openPackID = nil }
                compactColumn = openPackID == nil ? .sidebar : .detail
            }
            .onChange(of: compactColumn) { previous, current in
                // Going back in one column closes the pack. A hidden sidebar in two columns does not.
                if !wide, router.tab == .library, previous == .detail, current == .sidebar { openPackID = nil }
            }
            .onChange(of: model.packs.map(\.id)) { _, ids in
                selection.formIntersection(ids)
                if let openPackID, !ids.contains(openPackID) {
                    self.openPackID = nil
                    if !wide { compactColumn = .sidebar }
                }
                if wide { openFirstPackIfNeeded() }
                openRequestedPack()
            }
        }
        .packDeletionAlert($deletion) { ids in
            Task { await model.delete(ids: ids); endEditing() }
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

    @ViewBuilder private func detail(wide: Bool) -> some View {
        if let pack = model.packs.first(where: { $0.id == openPackID }) {
            PackDetailView(pack: pack, stickers: model.stickers(in: pack), actions: .init(
                checkUpdates: { router.sheet = .updates(PackUpdatesRequest(packIDs: [pack.id], checkOnOpen: true)) },
                refresh: refreshUpdates,
                retryMissing: { if let name = pack.telegramName { router.previewPack(name, title: pack.title, startingAtOnce: true) } },
                optimize: { router.optimize(OptimizationRequest(packIDs: [pack.id], stickerIDs: $0)) },
                restoreOriginals: { router.restoreOriginals([pack]) },
                delete: { deletion = PackDeletion(ids: [pack.id], packs: model.packs) }))
                .id(pack.id)
        } else if wide {
            ContentUnavailableView("팩을 선택하세요", systemImage: "square.stack")
        }
    }

    private func open(_ pack: PackManifestV1) {
        openedByLayout = false
        openPackID = pack.id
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
