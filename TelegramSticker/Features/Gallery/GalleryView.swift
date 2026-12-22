import SwiftUI

struct GalleryView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    /// Nil until the library has been read. Installed packs must not offer a download until then.
    @State private var installed: Set<String>?
    @State private var client: WorkerClient?
    /// Nil outside selection mode.
    @State private var selection: Set<String>?
    @State private var frames: [String: CGRect] = [:]
    @State private var suppressTapUntil = Date.distantPast
    @State private var gestureGeneration = 0
    private var catalog: GalleryCatalogStore { .shared }
    private var activity: LibraryActivity { .shared }
    private var visible: Bool { router.tab == .gallery && router.sheet == nil && scenePhase == .active }
    private var selectable: [String] {
        guard let installed else { return [] }
        return catalog.packs.map(\.id).filter { !installed.contains($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let notice = catalog.notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                    if let installed, catalog.restored { cards(installed: installed) }
                }
                .appMotion(catalog.packs.map(\.id))
                .appMotion(catalog.notice)
                .padding(16)
                .frame(maxWidth: 1_080).frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .refreshable {
                GalleryPreviewState.shared.retryFailed()
                if let client { await catalog.refresh(client: client, force: true) }
            }
            .navigationTitle(selection.map { $0.isEmpty ? "팩 선택" : "\($0.count)개 선택됨" } ?? "갤러리")
            .navigationBarTitleDisplayMode(.large)
            .toolbar { toolbar }
            .selectionBar(selection != nil)
        }
        .task(id: visible) {
            guard visible else { return }
            await catalog.restore()
            if client == nil { client = .standard() }
            await refreshInstalled()
            if let client { await catalog.refresh(client: client) }
        }
        .onChange(of: scenePhase) { if scenePhase != .active { GalleryPreviewState.shared.cancelLoading() } }
        .onChange(of: router.tab) {
            guard router.tab != .gallery else { return }
            GalleryPreviewState.shared.cancelLoading()
            selection = nil
        }
        .onChange(of: selectable) { selection?.formIntersection(selectable) }
        .onChange(of: activity.libraryChangeID) { Task { await refreshInstalled() } }
    }

    private func cards(installed: Set<String>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(catalog.packs) { pack in
                let isInstalled = installed.contains(pack.id)
                GalleryPackCard(entry: pack, client: client, active: visible,
                    state: state(of: pack.id, installed: isInstalled),
                    open: { open(pack, installed: isInstalled) },
                    act: { isInstalled ? router.openPack(StickerLink.libraryID(pack.id)) : router.previewPack(pack.id, startingAtOnce: true) })
                    .background { if selection != nil, !isInstalled { frame(of: pack.id) } }
            }
        }
        .coordinateSpace(name: "gallerySelectionGrid")
        .onPreferenceChange(StickerSelectionFrames.self) { if frames != $0 { frames = $0 } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in gestureGeneration += 1 }
        .background {
            if selection != nil {
                StickerDragSelection(active: visible, generation: gestureGeneration, frames: frames, orderedIDs: selectable,
                    selection: Binding(get: { selection ?? [] }, set: { if selection != nil { selection = $0 } }),
                    began: { suppressTapUntil = .distantFuture },
                    ended: { suppressTapUntil = Date().addingTimeInterval(0.35) })
            }
        }
    }

    private func state(of id: String, installed: Bool) -> GalleryPackCard.State {
        guard let selection else { return installed ? .installed : .available(blocked: activity.isBusy) }
        return installed ? .unselectable : .selectable(selection.contains(id))
    }

    private func frame(of id: String) -> some View {
        GeometryReader { cell in
            Color.clear.preference(key: StickerSelectionFrames.self, value: [id: cell.frame(in: .named("gallerySelectionGrid"))])
        }
    }

    private func open(_ pack: GalleryRecommendation, installed: Bool) {
        guard Date() >= suppressTapUntil else { return }
        if selection == nil {
            if installed { router.openPack(StickerLink.libraryID(pack.id)) } else { router.previewPack(pack.id) }
        } else if !installed {
            if selection?.remove(pack.id) == nil { selection?.insert(pack.id) }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            SelectionToggleButton(active: selection != nil, title: "선택") {
                SelectionToggleButton.update { selection = selection == nil ? [] : nil }
            }
            .disabled(selection == nil && selectable.isEmpty)
            .accessibilityIdentifier("selectionToggle")
        }
        if let selection {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == selectable.count ? "전체 해제" : "전체 선택") {
                    self.selection = selection.count == selectable.count ? [] : Set(selectable)
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Button(selection.isEmpty ? "받기" : "\(selection.count)개 받기") {
                    let names = catalog.packs.map(\.id).filter(selection.contains)
                    self.selection = nil
                    router.install(names)
                }
                .fontWeight(.semibold)
                .disabled(selection.isEmpty || activity.isBusy)
                .accessibilityIdentifier("installSelectedPacks")
            }
        }
    }

    private func refreshInstalled() async {
        guard let packs = try? await LibrarySnapshotLoader.shared.loadShared().snapshot.packs else {
            // A failed read must not mark installed packs as missing, nor keep the gallery empty.
            if installed == nil, !Task.isCancelled { installed = [] }
            return
        }
        installed = Set(packs.filter { $0.missingCount == 0 }.compactMap(\.telegramName))
    }
}
