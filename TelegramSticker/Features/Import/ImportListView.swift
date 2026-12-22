import SwiftUI
import UniformTypeIdentifiers

/// Any number of packs: links are added at the top, every pack shows its own state below.
struct ImportListView: View {
    @Bindable var model: ImportModel
    @State private var choosesFile = false
    /// The pack whose contents are on screen.
    @State private var opened: String?
    @FocusState private var editing: Bool

    var body: some View {
        List {
            // Blocked during a run rather than removed: the packs below would jump when it starts and when it ends.
            if model.mode == .install { entry.disabled(model.busy) }
            if model.mode == .restore {
                Section { Text("텔레그램에서 원본을 다시 받아 바꿔요. 준비가 끝날 때까지 지금 팩은 그대로 둬요.").foregroundStyle(.secondary) }
            }
            if !model.items.isEmpty {
                Section {
                    ForEach(model.items) { item in
                        row(item)
                            .deleteDisabled(model.busy).moveDisabled(model.busy || model.mode != .install)
                    }
                    .onDelete { offsets in model.remove(Set(offsets.map { model.items[$0].id })) }
                    .onMove { model.move(fromOffsets: $0, toOffset: $1) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .appMotion(model.items.map(\.id))
        // A row changes its height with its phase, which moves every row below it.
        .appMotion(model.items.map(\.phase))
        .navigationTitle(title)
        .navigationDestination(item: $opened) { OpenedPack(model: model, name: $0) }
        // While a pack is open, only a link file from outside the app changes the list. Show what it added.
        .onChange(of: model.items.map(\.id)) { opened = nil }
        .onChange(of: model.busy) { if model.busy { editing = false } }
        .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.stickerBridgeLinks, .plainText]) { result in
            guard case .success(let url) = result else { return }
            Task {
                do { model.add(names: try await AppRouter.packNames(inLinkFile: url)) }
                catch { model.show(ImportNotice(text: AppRouter.unreadableLinkFile, isError: true)) }
            }
        }
        .toolbar {
            if model.mode == .install {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("더 보기", systemImage: "ellipsis") {
                        Button("링크 목록 파일 열기", systemImage: "doc.badge.plus") { choosesFile = true }
                    }
                    .disabled(model.busy)
                    .accessibilityIdentifier("importMenu")
                }
            }
        }
    }

    private var title: String {
        switch model.mode {
        case .install: "팩 추가"
        case .update: "팩 업데이트"
        case .restore: "원본으로 되돌리기"
        }
    }

    /// The same row before and after the lookup. Turning it into a link would make it a new row,
    /// drawn over the old one while the list moves.
    private func row(_ item: ImportItem) -> some View {
        // Nothing to look into until the pack's contents are known.
        let opens = item.pack != nil
        return Button { if opens { opened = item.name } } label: {
            HStack(spacing: 12) {
                ImportItemRow(item: item, client: model.client, showsStickers: model.items.count <= 6 && model.mode != .restore)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .opacity(opens ? 1 : 0).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRemoveTraits(opens ? [] : .isButton)
        .accessibilityIdentifier("import.\(item.name)")
    }

    private var entry: some View {
        Section {
            HStack(spacing: 12) {
                TextField("t.me/addstickers/…", text: $model.entry)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .submitLabel(.done).focused($editing)
                    .onSubmit(add)
                    .accessibilityLabel("팩 링크")
                    .accessibilityIdentifier("packLink")
                // Both stay. The system draws the paste button itself, and grows it from a plain
                // rectangle whenever it comes back.
                ZStack(alignment: .trailing) {
                    // Reads the clipboard without the system's permission prompt.
                    PasteButton(payloadType: String.self) { texts in
                        Task { @MainActor in model.add(text: texts.joined(separator: "\n")) }
                    }
                    .labelStyle(.titleOnly).buttonBorderShape(.capsule).controlSize(.small).fixedSize()
                    .opacity(model.entry.isEmpty ? 1 : 0).allowsHitTesting(model.entry.isEmpty).accessibilityHidden(!model.entry.isEmpty)
                    if !model.entry.isEmpty {
                        Button("추가", action: add).appButton().controlSize(.small).fixedSize().accessibilityIdentifier("addPackLink")
                            .transition(.identity)
                    }
                }
                .transaction { $0.animation = nil }
            }
            .frame(minHeight: 36)
        } footer: {
            Text("텔레그램에서 스티커 팩을 열고 공유 → 링크 복사를 누르세요. 링크를 여러 개 한 번에 붙여넣어도 돼요.")
        }
    }

    private func add() {
        guard !model.entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if model.add(text: model.entry) { model.entry = ""; editing = false }
    }
}

private struct OpenedPack: View {
    let model: ImportModel
    let name: String
    var body: some View {
        if let item = model.items.first(where: { $0.name == name }) { ImportPackView(model: model, item: item) }
    }
}

private struct ImportItemRow: View {
    let item: ImportItem
    let client: WorkerClient?
    let showsStickers: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.headline).lineLimit(1)
                    // Keeps its line while there is nothing to say.
                    Text(detail.isEmpty ? " " : detail).font(.subheadline.monospacedDigit())
                        .foregroundStyle(item.phase.isFailure ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentTransition(.identity)
                // Moves as one. New words would otherwise take their own way to the new place.
                .geometryGroup()
                Spacer(minLength: 0)
                if item.phase == .lookingUp { ProgressView() }
                else if item.phase.isComplete {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                }
            }
            if item.phase == .downloading || item.phase == .applying, let progress = item.progress {
                ProgressView(value: progress.fraction).tint(progress.failed > 0 ? .red : .accentColor).appMotion(progress.fraction)
            } else if showsStickers, [.idle, .lookingUp, .ready, .alreadyInstalled].contains(item.phase) {
                // There from the start. A row that grows while the list still moves it in keeps its old
                // height until the end, with its contents pushed over each other.
                StickerStrip(items: slots, size: 52) { slot in
                    if let pack = item.pack, let client, pack.stickers.indices.contains(slot.id) {
                        RemoteStickerPreview(pack: pack.name, sticker: pack.stickers[slot.id], client: client)
                    } else {
                        RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .quaternarySystemFill))
                    }
                }
                .accessibilityHidden(true)
                .transition(.replacing)
            }
        }
        .padding(.vertical, 4)
        .appMotion(item.phase)
        .accessibilityElement(children: .combine)
    }

    private struct Slot: Identifiable { let id: Int }
    private var slots: [Slot] { (0..<min(8, item.pack?.stickers.count ?? 8)).map(Slot.init) }

    private var detail: String {
        switch item.phase {
        case .ready: item.pack.map { "\($0.stickers.count)개" } ?? ""
        case .downloading, .applying: item.progress.map { "\($0.installedCount)/\($0.total)개" + ($0.failed > 0 ? " · \($0.failed)개 실패" : "") } ?? item.phase.text
        default: item.phase.text
        }
    }
}
