import SwiftUI
import UniformTypeIdentifiers

/// Any number of packs: links are added at the top, every pack shows its own state below.
struct ImportListView: View {
    let model: ImportModel
    @State private var link = ""
    @State private var choosesFile = false
    @FocusState private var editing: Bool

    var body: some View {
        List {
            if model.mode == .install, model.stage != .running { entry }
            if model.mode == .restore, model.stage == .editing {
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
        .navigationTitle(title)
        .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.stickerBridgeLinks, .plainText]) { result in
            guard case .success(let url) = result else { return }
            Task {
                do { model.add(names: try await AppRouter.packNames(inLinkFile: url)) }
                catch { model.show(ImportNotice(text: AppRouter.unreadableLinkFile, isError: true)) }
            }
        }
        .toolbar {
            if model.mode == .install, !model.busy {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("더 보기", systemImage: "ellipsis") {
                        Button("링크 목록 파일 열기", systemImage: "doc.badge.plus") { choosesFile = true }
                    }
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

    @ViewBuilder private func row(_ item: ImportItem) -> some View {
        let content = ImportItemRow(item: item, client: model.client, showsStickers: model.items.count <= 6)
        // Nothing to look into until the pack's contents are known.
        if item.pack == nil { content } else { NavigationLink { ImportPackView(model: model, item: current(item)) } label: { content } }
    }

    private func current(_ item: ImportItem) -> ImportItem { model.items.first { $0.id == item.id } ?? item }

    private var entry: some View {
        Section {
            HStack(spacing: 12) {
                TextField("t.me/addstickers/…", text: $link)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .submitLabel(.done).focused($editing)
                    .onSubmit(add)
                    .accessibilityLabel("팩 링크")
                    .accessibilityIdentifier("packLink")
                if link.isEmpty {
                    // Reads the clipboard without the system's permission prompt.
                    PasteButton(payloadType: String.self) { texts in
                        Task { @MainActor in model.add(text: texts.joined(separator: "\n")) }
                    }
                    .labelStyle(.titleOnly).buttonBorderShape(.capsule).controlSize(.small).fixedSize()
                } else {
                    Button("추가", action: add).appButton().controlSize(.small).fixedSize().accessibilityIdentifier("addPackLink")
                }
            }
            .frame(minHeight: 36)
        } footer: {
            Text("텔레그램에서 스티커 팩을 열고 공유 → 링크 복사를 누르세요. 링크를 여러 개 한 번에 붙여넣어도 돼요.")
        }
    }

    private func add() {
        guard !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if model.add(text: link) { link = ""; editing = false }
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
                    if !detail.isEmpty {
                        Text(detail).font(.subheadline.monospacedDigit())
                            .foregroundStyle(item.phase.isFailure ? Color.red : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                if item.phase == .lookingUp { ProgressView() }
                else if item.phase.isComplete {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                }
            }
            if item.phase == .downloading || item.phase == .applying, let progress = item.progress {
                ProgressView(value: progress.fraction).tint(progress.failed > 0 ? .red : .accentColor).appMotion(progress.fraction)
            } else if showsStickers, let pack = item.pack, let client, item.phase == .ready {
                StickerStrip(items: Array(pack.stickers.prefix(8)), size: 52) { RemoteStickerPreview(pack: pack.name, sticker: $0, client: client) }
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .appMotion(item.phase)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("import.\(item.name)")
    }

    private var detail: String {
        switch item.phase {
        case .ready: item.pack.map { "\($0.stickers.count)개" } ?? ""
        case .downloading, .applying: item.progress.map { "\($0.installedCount)/\($0.total)개" + ($0.failed > 0 ? " · \($0.failed)개 실패" : "") } ?? item.phase.text
        default: item.phase.text
        }
    }
}
