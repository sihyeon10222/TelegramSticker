import SwiftUI

struct PackListView: View {
    struct Actions {
        let open: (PackManifestV1) -> Void
        let checkUpdates: (Set<String>) -> Void
        let optimize: (Set<String>) -> Void
        let delete: (Set<String>) -> Void
        let refresh: () async -> Void
    }

    let model: LibraryModel
    /// Beside a detail column rows stay compact; on their own they show what is inside each pack.
    let isSidebar: Bool
    let isOnScreen: Bool
    let openPackID: String?
    @Binding var editMode: EditMode
    @Binding var selection: Set<String>
    let actions: Actions

    @Environment(AppRouter.self) private var router
    @FocusState private var commandFocus: Bool
    @State private var sharing: ShareRequest?
    @State private var savesSlowly = false
    private var activity: LibraryActivity { .shared }
    private var updates: PackUpdateService { .shared }
    private var pendingSync: [SyncDownloadItem] { SyncDownloadCoordinator.shared.pendingPacks }
    private var editing: Bool { editMode.isEditing }
    private var available: [PackUpdateEntry] {
        model.packs.compactMap { updates.entries[$0.id] }.filter { $0.difference.hasChanges }
    }
    /// Stays through short changes such as reordering: only an import or an optimization answers it.
    private var optimization: OptimizationRequest? {
        guard activity.session == nil, let suggestion = activity.optimizationSuggestion,
              suggestion.stickerIDs.map(model.hasStickers) ?? true else { return nil }
        return suggestion
    }
    /// What comes and goes above the packs. It moves every row, so it must not do so at once.
    private struct Header: Equatable {
        let message: String?
        let updates: [String]
        let failedChecks: Int
        let optimization: OptimizationRequest?
        let syncing: [String]
    }
    private var header: Header {
        Header(message: model.message, updates: available.map(\.id), failedChecks: updates.errors.count,
               optimization: optimization, syncing: pendingSync.map(\.id))
    }
    /// iPad and Mac draw their own sidebar material; two columns on an iPhone would run together.
    private var tintsSidebar: Bool { isSidebar && UIDevice.current.userInterfaceIdiom == .phone }
    private var isEmpty: Bool { model.packs.isEmpty && model.damagedPacks.isEmpty && pendingSync.isEmpty && model.message == nil && !model.isLoading }

    var body: some View {
        List(selection: listSelection) {
            if let message = model.message {
                Section { Text(message).foregroundStyle(.secondary).accessibilityIdentifier("libraryMessage") }
            }
            // In a sidebar the rows are transparent, so packs moving up would run through these texts.
            if !editing || isSidebar {
                Group {
                    #if !targetEnvironment(macCatalyst)
                    KeyboardTip()
                    #endif
                    updateSection
                    optimizationSection
                    syncSection
                    damagedSection
                }
                .disabled(editing)
                .selectionDisabled()
            }
            Section { ForEach(model.packs) { row($0) }.onMove(perform: move) }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(tintsSidebar ? .hidden : .automatic)
        .background { if tintsSidebar { Color(uiColor: .secondarySystemBackground).ignoresSafeArea() } }
        .environment(\.editMode, $editMode)
        .appMotion(header)
        .overlay { if isEmpty { emptyState } else if model.isBusy, savesSlowly { ProgressView("저장 중") } }
        // Most changes are over within a few frames; naming them would only flash.
        .task(id: model.isBusy) {
            savesSlowly = false
            guard model.isBusy, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            savesSlowly = true
        }
        .refreshable { await actions.refresh() }
        .navigationTitle(editing ? (selection.isEmpty ? "팩 선택" : "\(selection.count)개 선택됨") : "내 스티커")
        // Never changed on an iPhone, neither for editing nor for turning it: a large title that was
        // inline once stays collapsed when it comes back. Lying down, iOS keeps it small by itself.
        .navigationBarTitleDisplayMode(isSidebar && UIDevice.current.userInterfaceIdiom != .phone ? .inline : .large)
        .toolbar { toolbar }
        // Hidden together with its buttons, or no other tab could be reached.
        .selectionBar(editing && isOnScreen)
        // The card at the top already says it; a banner would only cover the buttons above.
        .workNotificationScreen("packUpdates")
        .shareSheet($sharing)
        #if targetEnvironment(macCatalyst)
        .focusable().focusEffectDisabled().focused($commandFocus)
        .focusedValue(\.stickerCommands, StickerCommandActions(selectAll: { editMode = .active; selectAll() }))
        #endif
    }

    // MARK: Rows

    private func row(_ pack: PackManifestV1) -> some View {
        Button { tap(pack) } label: {
            HStack(spacing: 12) {
                #if targetEnvironment(macCatalyst)
                if editing {
                    Image(systemName: selection.contains(pack.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selection.contains(pack.id) ? Color.accentColor : Color.secondary)
                        .font(.title3).accessibilityHidden(true)
                }
                #endif
                PackRow(pack: pack, stickers: model.stickers(in: pack), cover: model.cover(in: pack),
                        style: isSidebar ? .cover : .strip, hasUpdate: updates.entries[pack.id]?.difference.hasChanges == true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tag(pack.id)
        .listRowBackground(rowBackground(pack))
        .listRowSeparator(isSidebar ? .hidden : .automatic)
        // Editing is for bulk selection; keep reordering in normal mode.
        .moveDisabled(editing || model.isBusy || !model.damagedPacks.isEmpty || activity.isBusy)
        .accessibilityAddTraits(selection.contains(pack.id) ? .isSelected : [])
        .accessibilityIdentifier("pack.\(pack.id)")
        .contextMenu { if !editing { menu(pack) } }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // A destructive role makes the list remove the row at once, which
            // also dismisses the confirmation attached to that row.
            Button("삭제", systemImage: "trash") { actions.delete([pack.id]) }
                .tint(.red).disabled(activity.isBusy)
            Button("공유", systemImage: "square.and.arrow.up") { share([pack]) }
                .tint(.gray).disabled(pack.telegramName == nil)
        }
    }

    /// A sidebar has no cards; only the open pack is marked.
    private func rowBackground(_ pack: PackManifestV1) -> some View {
        RoundedRectangle(cornerRadius: isSidebar ? 16 : 0)
            .fill(!isSidebar ? Color(uiColor: .secondarySystemGroupedBackground)
                  : !editing && openPackID == pack.id ? Color.accentColor.opacity(0.15) : Color.clear)
    }

    @ViewBuilder private func menu(_ pack: PackManifestV1) -> some View {
        Button("팩 링크 공유", systemImage: "square.and.arrow.up") { share([pack]) }.disabled(pack.telegramName == nil)
        Button("업데이트 확인", systemImage: "arrow.clockwise") { actions.checkUpdates([pack.id]) }
            .disabled(pack.telegramName == nil || activity.isBusy)
        Button("용량 최적화", systemImage: "slider.horizontal.3") { actions.optimize([pack.id]) }.disabled(activity.isBusy)
        Divider()
        Button("팩 삭제", systemImage: "trash", role: .destructive) { actions.delete([pack.id]) }.disabled(activity.isBusy)
    }

    private func tap(_ pack: PackManifestV1) {
        commandFocus = true
        // This button takes the tap before the list does; the list's own
        // selection only reacts to its circle.
        guard editing else { actions.open(pack); return }
        if selection.remove(pack.id) == nil { selection.insert(pack.id) }
    }

    private var listSelection: Binding<Set<String>>? {
        #if targetEnvironment(macCatalyst)
        // Catalyst uses explicit toggles so an unmodified click adds to the
        // selection instead of replacing it with the native desktop selection.
        return nil
        #else
        return Binding(get: { selection }, set: { ids in
            // List can report a normal row tap as selection while inactive. Only accept
            // it after an edit action or the system's two-finger gesture (.transient).
            guard editMode.isEditing else { return }
            selection = ids
            if editMode == .transient, !ids.isEmpty { editMode = .active }
        })
        #endif
    }

    private func move(_ source: IndexSet, _ destination: Int) {
        guard !editing, !model.isBusy, model.damagedPacks.isEmpty, !activity.isBusy else { return }
        let saving = model.move(from: source, to: destination)
        Task { if let problem = await saving?.value { router.problem = problem } }
    }

    // MARK: Sections

    private func reviewUpdates() { router.sheet = .updates(PackUpdatesRequest()) }

    /// Checked here instead of disabling the button, which would fade to grey and back during every short change.
    private func optimize(_ request: OptimizationRequest) {
        if activity.isBusy { router.problem = "다른 작업이 끝나면 다시 시도해 주세요." } else { router.optimize(request) }
    }

    @ViewBuilder private var optimizationSection: some View {
        if let optimization {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("방금 받은 스티커의 용량을 줄일까요?").font(.headline)
                        Text("최대 256px로 줄여 바로 적용해요. 팩 메뉴에서 원본으로 되돌릴 수 있어요.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ButtonGroup {
                        Button("용량 줄이기") { optimize(optimization) }.appButton(.primary)
                        Button("나중에") { activity.optimizationSuggestion = nil }.appButton()
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder private var updateSection: some View {
        if !available.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("새 버전이 나온 팩이 \(available.count)개 있어요").font(.headline)
                        Text(available.map(\.installed.title).formatted(.list(type: .and)))
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    ButtonGroup {
                        Button("모두 업데이트") { router.applyUpdates(available) }
                            .appButton(.primary)
                            .disabled(activity.session != nil || updates.isChecking || available.contains { updates.errors[$0.id] != nil })
                        Button("바뀐 내용 보기", action: reviewUpdates).appButton()
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
        } else if !updates.errors.isEmpty {
            Section { Button("업데이트를 확인하지 못한 팩 \(updates.errors.count)개", action: reviewUpdates) }
        }
    }

    @ViewBuilder private var syncSection: some View {
        if !pendingSync.isEmpty {
            Section("iCloud에서 받는 중") {
                ForEach(pendingSync) { pack in
                    ButtonRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pack.title).font(.headline).lineLimit(1)
                            Text(pack.status).font(.subheadline).foregroundStyle(pack.failed ? Color.red : Color.secondary)
                        }
                    } action: {
                        if pack.failed {
                            Button("다시 시도") { SyncDownloadCoordinator.shared.reconcile(retryFailures: true) }
                                .appButton().controlSize(.small)
                        }
                    }
                    .contextMenu {
                        Button("모든 기기에서 팩 삭제", systemImage: "trash", role: .destructive) { actions.delete([pack.id]) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var damagedSection: some View {
        if !model.damagedPacks.isEmpty {
            Section {
                ForEach(model.damagedPacks) { pack in
                    LabeledContent(pack.id) {
                        Button("삭제", role: .destructive) { actions.delete([pack.id]) }
                            .buttonStyle(.borderless).disabled(activity.isBusy)
                    }
                }
            } header: { Text("읽을 수 없는 팩") } footer: { Text("삭제한 뒤 링크나 갤러리에서 다시 받을 수 있어요.") }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text("아직 스티커가 없어요")
            } icon: {
                Image("BrandSticker").resizable().scaledToFit().frame(width: 88, height: 88)
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            }
        } description: {
            Text("갤러리에서 고르거나 텔레그램 팩 링크를 붙여넣으세요.")
        } actions: {
            Button("갤러리 둘러보기") { router.tab = .gallery }.appButton(.primary)
            Button("링크로 추가", action: { router.addPacks() }).appButton().disabled(!model.isAvailable)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            SelectionToggleButton(active: editing, title: "편집") {
                SelectionToggleButton.update { editMode = editing ? .inactive : .active }
            }
            .disabled(model.packs.isEmpty)
            .accessibilityIdentifier("selectionToggle")
        }
        if editing {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selection.count == model.packs.count ? "전체 해제" : "전체 선택") {
                    if selection.count == model.packs.count { selection = [] } else { selectAll() }
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("링크 공유", systemImage: "square.and.arrow.up") { share(selectedPacks) }
                    .disabled(!selectedPacks.contains { $0.telegramName != nil })
                    .accessibilityIdentifier("shareSelectedPacks")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            // Short titles: with the full ones, four buttons are too wide for smaller iPhones.
            ToolbarItem(placement: .bottomBar) {
                Button("업데이트") { actions.checkUpdates(selection) }
                    .disabled(!selectedPacks.contains { $0.telegramName != nil } || activity.isBusy)
                    .accessibilityLabel("업데이트 확인")
                    .accessibilityIdentifier("updateSelectedPacks")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("최적화") { actions.optimize(selection) }
                    .disabled(selection.isEmpty || activity.isBusy)
                    .accessibilityLabel("용량 최적화")
                    .accessibilityIdentifier("optimizeSelectedPacks")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(selection) }
                    .tint(.red)
                    .disabled(selection.isEmpty || activity.isBusy)
                    .accessibilityIdentifier("deleteSelectedPacks")
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button("팩 추가", systemImage: "plus", action: { router.addPacks() })
                    .accessibilityIdentifier("addPack")
                    .disabled(!model.isAvailable)
            }
        }
    }

    private var selectedPacks: [PackManifestV1] { model.packs.filter { selection.contains($0.id) } }
    private func selectAll() { selection = Set(model.packs.map(\.id)) }
    private func share(_ packs: [PackManifestV1]) {
        do { sharing = try ShareRequest.packs(packs) } catch { router.problem = error.localizedDescription }
    }
}
