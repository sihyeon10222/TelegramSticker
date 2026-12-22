import SwiftUI

struct PackDetailView: View {
    struct Actions {
        /// The user does something with the stickers, not just look at a pack that opened by itself.
        let used: () -> Void
        let checkUpdates: () -> Void
        let refresh: () async -> Void
        let retryMissing: () -> Void
        let optimize: (Set<String>?) -> Void
        let restoreOriginals: () -> Void
        let delete: () -> Void
    }

    let pack: PackManifestV1
    let stickers: [Sticker]
    let actions: Actions

    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @AppStorage("library.stickerGrid.columns.v1") private var savedColumns = 0
    @FocusState private var commandFocus: Bool

    /// Nil outside selection mode.
    @State private var selection: Set<String>?
    @State private var frames: [String: CGRect] = [:]
    @State private var gestureGeneration = 0
    @State private var suppressTapUntil = Date.distantPast
    @State private var pinchStartColumns: Int?
    @State private var position = ScrollPosition(idType: String.self)
    @State private var viewport = Viewport()
    @GestureState private var pinching = false

    @State private var sizes = PackStorageSizes()
    @State private var hasRemovedStickers = false
    @State private var copyGenerations: [String: Int] = [:]
    @State private var focusedStickerID: String?
    @State private var sharing: ShareRequest?
    @State private var pendingDeletion: Set<String>?
    @State private var problem: String?

    private static let columnRange = 2...10
    private static let spacing: CGFloat = 8
    private static let margin: CGFloat = 12
    private var activity: LibraryActivity { .shared }
    private var selecting: Bool { selection != nil }
    private var columns: Int {
        Self.columnRange.contains(savedColumns) ? savedColumns : (horizontalSizeClass == .regular ? 5 : 4)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 12) {
                    notices
                    grid(cellWidth: cellWidth(in: geometry.size.width, columns: columns))
                }
                // A check that ends while the pack is open must not make the grid jump under the finger.
                .appMotion([pack.missingCount > 0, update != nil])
                .padding(.horizontal, Self.margin).padding(.vertical, 8)
            }
            .scrollPosition($position)
            .coordinateSpace(name: "stickerViewport")
            .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport.size = $0 }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { viewport.offset = $1 }
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting, !pinching { viewport.anchor = nil }
                // SwiftUI keeps holding the sticker it scrolled to and pulls the grid back to it, so tapping
                // the status bar could do nothing. The same place as a plain offset holds nothing.
                if phase == .idle, viewport.anchor != nil {
                    position.scrollTo(y: context.geometry.contentOffset.y + context.geometry.contentInsets.top)
                }
            }
            .simultaneousGesture(pinch)
            .refreshable { await actions.refresh() }
            .onChange(of: geometry.size) { gestureGeneration += 1 }
            .onChange(of: GridShape(width: geometry.size.width, columns: columns)) { old, new in keepPlace(from: old, width: new.width) }
            .task(id: geometry.size.width) { await letGo() }
        }
        .navigationTitle(selection.map { $0.isEmpty ? "스티커 선택" : "\($0.count)개 선택됨" } ?? pack.title)
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        // Two leading buttons push the title out of the middle.
        .navigationBarBackButtonHidden(selecting)
        .selectionBar(selecting)
        .modifier(MacGridCommands(active: router.tab == .library, focus: $commandFocus,
            zoom: zoom, copy: copyFocused, selectAll: selectAll))
        .task(id: pack.revision) {
            let measured = await PackStorageSizes.measure(pack)
            let removed = await PackUpdateService.shared.removedStickerIDs(in: pack.id)
            if !Task.isCancelled { sizes = measured; hasRemovedStickers = !removed.isEmpty }
        }
        .onChange(of: columns) { gestureGeneration += 1 }
        .onChange(of: selecting || pendingDeletion != nil) { if selecting || pendingDeletion != nil { actions.used() } }
        // A cancelled pinch never reaches onEnded.
        .onChange(of: pinching) { if !pinching { pinchStartColumns = nil } }
        .onChange(of: router.tab) { if router.tab != .library { endSelection() } }
        // An update can remove stickers that are still selected here.
        .onChange(of: stickers.map(\.id)) { _, ids in selection?.formIntersection(ids); pendingDeletion?.formIntersection(ids) }
        // Alerts, not popover dialogs: dismissing a popover inside this split view leaves
        // the next pack without its navigation title.
        .alert("스티커 \(pendingDeletion?.count ?? 0)개를 삭제할까요?", isPresented: presence($pendingDeletion), presenting: pendingDeletion) { ids in
            Button("삭제", role: .destructive) { deleteStickers(ids) }
            Button("취소", role: .cancel) {}
        } message: { _ in Text("이 기기에서만 사라져요. 업데이트해도 다시 생기지 않아요.") }
        .alert("문제가 생겼어요", isPresented: presence($problem), presenting: problem) { _ in
            Button("확인", role: .cancel) {}
        } message: { Text($0) }
        .shareSheet($sharing)
    }

    private var isOptimized: Bool {
        pack.stickers.contains { $0.conversionQuality?.hasPrefix(StickerStorageOptimizer.label) == true }
    }

    private var lastChecked: Date? { PackUpdateService.shared.entries[pack.id]?.checkedAt ?? pack.lastCheckedAt }

    private var subtitle: String {
        let count = "\(pack.stickers.count)개"
        return sizes.total > 0 ? count + " · " + sizes.total.formatted(.byteCount(style: .file)) : count
    }

    // MARK: Notices

    private var update: PackUpdateDifference? {
        PackUpdateService.shared.entries[pack.id].map(\.difference).flatMap { $0.hasChanges ? $0 : nil }
    }

    @ViewBuilder private var notices: some View {
        if pack.missingCount > 0 {
            PackNotice(title: "스티커 \(pack.missingCount)개를 받지 못했어요", detail: "\(pack.originalCount)개 중 \(pack.stickers.count)개를 설치했어요.",
                       button: "다시 받기", action: actions.retryMissing)
                // Not during the moment it takes to delete a sticker: the button would fade to grey and back.
                .disabled(activity.session != nil)
                .accessibilityIdentifier("retryMissingStickers")
        }
        if let update {
            PackNotice(title: "새 버전이 있어요", detail: update.summary, button: "보기", action: actions.checkUpdates)
                .accessibilityIdentifier("installedPackUpdates")
        }
    }

    // MARK: Grid

    private func cellWidth(in width: CGFloat, columns: Int) -> CGFloat {
        max(1, (width - 2 * Self.margin - CGFloat(columns - 1) * Self.spacing) / CGFloat(columns))
    }

    /// Stepped, so pinching between column counts does not restart every animation.
    private func previewPixels(for width: CGFloat) -> Int {
        [128, 192].first { Int(width * displayScale) <= $0 } ?? 256
    }

    private func grid(cellWidth: CGFloat) -> some View {
        let pixels = previewPixels(for: cellWidth)
        let paused = router.tab != .library || scenePhase != .active || reduceMotion
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns), spacing: Self.spacing) {
            ForEach(stickers) { sticker in
                InstalledStickerCell(sticker: sticker, pixels: pixels, paused: paused,
                    selected: selection?.contains(sticker.id), copyGeneration: copyGenerations[sticker.id, default: 0])
                    .background { if selecting { selectionFrame(sticker.id) } }
                    .onTapGesture { tap(sticker) }
                    .accessibilityIdentifier("installedCopy.\(sticker.id)")
                    .contextMenu { if !selecting { menu(for: sticker) } }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("stickerViewport")).minY } action: { viewport.gridTop = $0 }
        .coordinateSpace(name: "stickerSelectionGrid")
        .onPreferenceChange(StickerSelectionFrames.self) { if frames != $0 { frames = $0 } }
        .background {
            if selecting {
                StickerDragSelection(active: !pinching, generation: gestureGeneration, frames: frames,
                    orderedIDs: stickers.map(\.id),
                    selection: Binding(get: { selection ?? [] }, set: { if selecting { selection = $0 } }),
                    began: { suppressTapUntil = .distantFuture },
                    ended: { suppressTapUntil = Date().addingTimeInterval(0.35) })
            }
        }
    }

    private func selectionFrame(_ id: String) -> some View {
        GeometryReader { cell in
            Color.clear.preference(key: StickerSelectionFrames.self, value: [id: cell.frame(in: .named("stickerSelectionGrid"))])
        }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .updating($pinching) { _, pinching, _ in pinching = true }
            .onChanged { value in
                suppressTapUntil = Date().addingTimeInterval(0.35)
                let start = pinchStartColumns ?? columns
                if pinchStartColumns == nil { chooseAnchor(at: value.startLocation) }
                pinchStartColumns = start
                setColumns(Int((Double(start) / max(0.05, value.magnification)).rounded()))
            }
            .onEnded { _ in
                pinchStartColumns = nil
                suppressTapUntil = Date().addingTimeInterval(0.35)
            }
    }

    private func setColumns(_ value: Int) {
        let value = min(Self.columnRange.upperBound, max(Self.columnRange.lowerBound, value))
        guard value != columns else { return }
        actions.used()
        viewport.zoomed = Date()
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)) {
            savedColumns = value
            if let anchor = viewport.anchor { position.scrollTo(id: anchor.id, anchor: UnitPoint(x: 0.5, y: anchor.y)) }
        }
    }

    /// From the menu or a shortcut, without fingers on the grid.
    private func zoom(_ change: Int) {
        chooseAnchor()
        setColumns(columns + change)
    }

    /// Picks what stays in place while the columns change: the sticker under the fingers, or else in the middle.
    /// - Parameter shape: the grid as it was, when that has just changed.
    private func chooseAnchor(at fingers: CGPoint? = nil, in shape: GridShape? = nil) {
        guard viewport.size.height > 0 else { return }
        // Until the last change has come to rest, the scroll offset does not belong to the new columns yet.
        if viewport.anchor != nil, Date() < viewport.zoomed.addingTimeInterval(0.5) { return }
        let columns = shape?.columns ?? columns, width = shape?.width ?? viewport.size.width
        let point = fingers ?? CGPoint(x: width / 2, y: viewport.size.height / 2)
        let spot = CGPoint(x: point.x - Self.margin, y: point.y - viewport.gridTop)
        let metrics = StickerGridMetrics(columns: columns, cell: cellWidth(in: width, columns: columns), spacing: Self.spacing, count: stickers.count)
        // Many columns can fit on one screen, which loses the place. The last choice brings it back,
        // unless the fingers are on another sticker or it has been scrolled away since.
        if fingers == nil || spot.y > metrics.height, let id = viewport.anchor?.id,
           let index = stickers.firstIndex(where: { $0.id == id }) {
            let top = viewport.gridTop + metrics.top(of: index)
            if top < viewport.size.height, top + metrics.cell > 0 { return }
        }
        viewport.anchor = nil
        // Someone at the start of a pack stays there.
        if fingers == nil, viewport.gridTop >= 0 { return }
        guard let index = metrics.index(nearest: spot) else { return }
        viewport.anchor = (stickers[index].id, min(1, max(0, point.y / viewport.size.height)))
    }

    private struct GridShape: Equatable {
        let width: CGFloat
        let columns: Int
    }

    /// Turning the screen, hiding the list, resizing the window and zooming in another window all change
    /// the height of the rows. The same distance from the top would then show other stickers.
    private func keepPlace(from old: GridShape, width: CGFloat) {
        // Zooming in this window has already chosen its sticker.
        guard Date() >= viewport.zoomed.addingTimeInterval(0.5) else { return }
        chooseAnchor(in: old)
        guard let anchor = viewport.anchor else { return }
        // Rows change their size over time when the list slides away, but at once under a finger on the window's corner.
        withAnimation(reduceMotion || abs(width - old.width) < 60 ? nil : .smooth(duration: 0.4)) {
            position.scrollTo(id: anchor.id, anchor: UnitPoint(x: 0.5, y: anchor.y))
        }
    }

    /// A new width comes without a scroll whose end would let go of the sticker.
    private func letGo() async {
        guard (try? await Task.sleep(for: .seconds(0.6))) != nil, viewport.anchor != nil else { return }
        position.scrollTo(y: viewport.offset)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let selection {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == stickers.count ? "전체 해제" : "전체 선택") {
                    self.selection = selection.count == stickers.count ? [] : Set(stickers.map(\.id))
                }
            }
            ToolbarItem(placement: .topBarTrailing) { selectionToggle }
            ToolbarItem(placement: .bottomBar) {
                Button("용량 최적화") { actions.optimize(selection); endSelection() }
                    .disabled(selection.isEmpty || activity.isBusy)
                    .accessibilityIdentifier("optimizeSelectedStickers")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("삭제", systemImage: "trash", role: .destructive) { pendingDeletion = selection }
                    .tint(.red)
                    .disabled(selection.isEmpty || activity.isBusy)
                    .accessibilityIdentifier("deleteSelectedStickers")
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) { selectionToggle }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { packMenu }
        }
    }

    private var selectionToggle: some View {
        SelectionToggleButton(active: selecting, title: "선택") {
            SelectionToggleButton.update { selection = selecting ? nil : [] }
        }
        .disabled(stickers.isEmpty)
        .accessibilityIdentifier("selectionToggle")
    }

    private var packMenu: some View {
        Menu {
            ControlGroup {
                Button("작게 보기", systemImage: "minus.magnifyingglass") { zoom(1) }
                    .disabled(columns >= Self.columnRange.upperBound)
                Button("크게 보기", systemImage: "plus.magnifyingglass") { zoom(-1) }
                    .disabled(columns <= Self.columnRange.lowerBound)
            }
            if pack.telegramName != nil {
                Button("팩 링크 공유", systemImage: "square.and.arrow.up") { actions.used(); sharing = try? ShareRequest.packs([pack]) }
                Button(action: actions.checkUpdates) {
                    Text("업데이트 확인")
                    if let lastChecked { Text("\(lastChecked, format: .dateTime.month().day().hour().minute())에 확인함") }
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(activity.isBusy)
                .accessibilityIdentifier("updatePack")
            }
            Button("용량 최적화", systemImage: "slider.horizontal.3") { actions.optimize(nil) }
                .disabled(activity.isBusy)
                .accessibilityIdentifier("optimizePack")
            if isOptimized || hasRemovedStickers, pack.telegramName != nil {
                Button("원본으로 되돌리기", systemImage: "arrow.uturn.backward", action: actions.restoreOriginals)
                    .disabled(activity.isBusy)
                    .accessibilityIdentifier("restoreOriginals")
            }
            Divider()
            Button("팩 삭제", systemImage: "trash", role: .destructive, action: actions.delete)
                .disabled(activity.isBusy)
                .accessibilityIdentifier("deletePack")
        } label: { Label("더 보기", systemImage: "ellipsis") }
            .accessibilityIdentifier("packOptions")
    }

    @ViewBuilder private func menu(for sticker: Sticker) -> some View {
        Section(sizes.stickers[sticker.id].map { $0.formatted(.byteCount(style: .file)) } ?? "") {
            Button("복사", systemImage: "doc.on.doc") { copy(sticker) }
            if sticker.isAnimated { Button("PNG로 복사", systemImage: "photo") { copy(sticker, asPNG: true) } }
            Button("공유", systemImage: "square.and.arrow.up") { share(sticker) }
        }
        Button("용량 최적화", systemImage: "slider.horizontal.3") { actions.optimize([sticker.id]) }
            .disabled(activity.isBusy)
        Button("삭제", systemImage: "trash", role: .destructive) { pendingDeletion = [sticker.id] }
            .disabled(activity.isBusy)
    }

    // MARK: Actions

    private func tap(_ sticker: Sticker) {
        guard !pinching, Date() >= suppressTapUntil else { return }
        commandFocus = true
        focusedStickerID = sticker.id
        guard selecting else { copy(sticker); return }
        if selection?.remove(sticker.id) == nil { selection?.insert(sticker.id) }
    }

    private func copyFocused() {
        if let sticker = stickers.first(where: { $0.id == focusedStickerID }) { copy(sticker) }
    }

    private func selectAll() { selection = Set(stickers.map(\.id)) }

    private func endSelection() {
        gestureGeneration += 1
        SelectionToggleButton.update { selection = nil }
    }

    private func copy(_ sticker: Sticker, asPNG: Bool = false) {
        actions.used()
        let result = StickerCopyService().copy(sticker, isAllowed: true, asPNG: asPNG)
        if result == .copied {
            copyGenerations[sticker.id, default: 0] += 1
            AccessibilityNotification.Announcement(result.message).post()
        } else { problem = result.message }
    }

    private func share(_ sticker: Sticker) {
        actions.used()
        do { sharing = try ShareRequest.sticker(sticker) }
        catch { problem = "이미지를 공유할 수 없어요. 팩을 다시 받아 주세요." }
    }

    private func deleteStickers(_ ids: Set<String>) {
        guard let lease = activity.begin(.maintaining) else { return }
        let records = Set(pack.stickers.filter { ids.contains(pack.id + "." + $0.id) }.map(\.id))
        Task {
            defer { lease.end() }
            do {
                guard let writer = LibraryWriter.shared else { throw LibraryError.unavailable }
                try await writer.deleteStickers(packID: pack.id, revision: pack.revision, ids: records)
                await PackUpdateService.shared.didDeleteStickers(records, packID: pack.id, telegramName: pack.telegramName)
                endSelection()
            } catch { problem = error.localizedDescription }
            activity.libraryChanged()
        }
    }

    private func presence<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

/// A class, because it changes with every step of a scroll and nothing has to be drawn again for that.
private final class Viewport {
    var size = CGSize.zero
    /// The top of the grid as seen on screen, negative once it is scrolled away.
    var gridTop: CGFloat = 0
    /// How far the pack is scrolled.
    var offset: CGFloat = 0
    /// The sticker that zooming or a new width keeps in place, and how far down the screen. Scrolling lets go of it.
    var anchor: (id: String, y: CGFloat)?
    var zoomed = Date.distantPast
}

/// Equal squares in rows, as the grid lays them out.
nonisolated struct StickerGridMetrics {
    let columns: Int
    let cell: CGFloat
    let spacing: CGFloat
    let count: Int

    var height: CGFloat {
        let rows = CGFloat((count + columns - 1) / columns)
        return max(0, rows * (cell + spacing) - spacing)
    }

    func top(of index: Int) -> CGFloat { CGFloat(index / columns) * (cell + spacing) }

    /// The sticker at a point of the grid, or the closest one to a point outside. Nil only without stickers.
    func index(nearest point: CGPoint) -> Int? {
        guard count > 0 else { return nil }
        let step = cell + spacing
        let column = min(columns - 1, Int(max(0, point.x) / step))
        return min(count - 1, Int(max(0, point.y) / step) * columns + column)
    }
}

private struct PackNotice: View {
    let title: String
    let detail: String
    let button: String
    let action: () -> Void
    var body: some View {
        ButtonRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } action: {
            Button(button, action: action).appButton(.primary).controlSize(.small)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 20))
    }
}

/// Bytes on disk for one pack revision, keyed by presentation sticker ID.
nonisolated struct PackStorageSizes: Sendable {
    var total: Int64 = 0
    var stickers: [String: Int64] = [:]

    static func measure(_ pack: PackManifestV1) async -> PackStorageSizes {
        await Task.detached(priority: .utility) {
            var sizes = PackStorageSizes()
            guard let reader = try? LibraryReader.shared() else { return sizes }
            var checked = Set<String>()
            var counted = Set<String>()
            for record in pack.stickers {
                var bytes: Int64 = 0
                for path in Set([record.pngPath, record.thumbnailPath, record.animationPath, record.playbackPath].compactMap { $0 }) {
                    guard let url = try? reader.file(path, checkedDirectories: &checked),
                          let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { continue }
                    bytes += Int64(size)
                    if counted.insert(path).inserted { sizes.total += Int64(size) }
                }
                sizes.stickers[pack.id + "." + record.id] = bytes
            }
            return sizes
        }.value
    }
}

/// ⌘C, ⌘A and zoom shortcuts for the focused grid on the Mac.
private struct MacGridCommands: ViewModifier {
    let active: Bool
    let focus: FocusState<Bool>.Binding
    let zoom: (Int) -> Void
    let copy: () -> Void
    let selectAll: () -> Void
    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
            .focusedSceneValue(\.stickerGridZoom, active ? StickerGridZoomActions(zoomIn: { zoom(-1) }, zoomOut: { zoom(1) }) : nil)
            .focusable().focusEffectDisabled().focused(focus)
            .focusedValue(\.stickerCommands, StickerCommandActions(copy: copy, selectAll: selectAll))
        #else
        content
        #endif
    }
}
