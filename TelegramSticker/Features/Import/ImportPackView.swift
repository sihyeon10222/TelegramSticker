import SwiftUI

/// Everything in one pack, before it is installed.
struct ImportPackView: View {
    let model: ImportModel
    let item: ImportItem
    @State private var showsFailures = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                if !item.failures.isEmpty { failures.contentTransition(.identity).appMotion(item.phase).transition(.replacing) }
                if let pack = item.pack {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 120), spacing: 10)], spacing: 10) {
                        ForEach(Array(pack.stickers.enumerated()), id: \.element.id) { index, sticker in
                            RemoteStickerPreview(pack: pack.name, sticker: sticker, client: model.client, index: index, paused: model.busy)
                        }
                    }
                } else if item.phase == .lookingUp || item.phase == .waiting || item.phase == .idle {
                    ProgressView().padding(.top, 60)
                }
            }
            // The stickers move when a run ends with other failures than before.
            .appMotion(item.failures.map(\.id))
            .padding(20)
            .frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(model.isSinglePack ? "" : item.title)
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text(item.title).font(.title2.bold()).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(item.phase.isFailure ? Color.red : Color.secondary)
                .multilineTextAlignment(.center)
        }
        .contentTransition(.identity)
        .appMotion(item.phase)
    }

    private var detail: String {
        let count = item.pack.map { "스티커 \($0.stickers.count)개" }
        let state = item.phase.text
        return [count, state.isEmpty || item.phase.isActive ? nil : state].compactMap { $0 }.joined(separator: " · ")
    }

    private var failures: some View {
        DisclosureGroup(isExpanded: $showsFailures) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(item.failures) { failure in
                    ButtonRow {
                        VStack(alignment: .leading, spacing: 2) {
                            if let position = item.pack?.stickers.firstIndex(where: { $0.id == failure.id }) {
                                Text("\(position + 1)번째 스티커").font(.subheadline.weight(.semibold))
                            }
                            Text(failure.message).font(.footnote).foregroundStyle(.secondary)
                        }
                    } action: {
                        if failure.retryable, case .partial = item.phase {
                            Button("다시 받기") { model.start(stickerIDs: [failure.id]) }
                                .appButton().controlSize(.small).disabled(LibraryActivity.shared.isBusy)
                                .transition(.replacing)
                        }
                    }
                    .transition(.replacing)
                }
            }
            .padding(.top, 12)
        } label: { Text("받지 못한 스티커 \(item.failures.count)개").font(.headline).foregroundStyle(.red) }
            .padding(16)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 20))
            .accessibilityIdentifier("importFailures")
    }
}
