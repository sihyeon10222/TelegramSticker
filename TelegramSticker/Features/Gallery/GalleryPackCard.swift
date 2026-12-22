import SwiftUI

struct GalleryPackCard: View {
    enum State: Equatable {
        case available(blocked: Bool), installed
        case selectable(Bool), unselectable
    }
    let entry: GalleryRecommendation
    let client: WorkerClient?
    let active: Bool
    let state: State
    let open: () -> Void
    let act: () -> Void
    @SwiftUI.State private var onScreen = false
    private var previews: GalleryPreviewState { .shared }
    private var pack: RemotePack? { previews.metadata[entry.id] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack?.title ?? entry.title).font(.headline).lineLimit(1)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                accessory
            }
            HStack(spacing: 8) {
                ForEach(0..<GalleryCatalog.previewCount, id: \.self) { index in
                    if let pack, let client, pack.stickers.indices.contains(index) {
                        GalleryStickerPreview(pack: pack.name, sticker: pack.stickers[index], client: client, visible: onScreen && active)
                    } else {
                        RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .quaternarySystemFill)).aspectRatio(1, contentMode: .fit)
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .padding(16)
        .opacity(state == .unselectable ? 0.45 : 1)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
        .overlay {
            if state == .selectable(true) { RoundedRectangle(cornerRadius: 22).strokeBorder(Color.accentColor, lineWidth: 2) }
        }
        .contentShape(.rect(cornerRadius: 22))
        .onTapGesture(perform: open)
        .appMotion(state)
        .appMotion(pack != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(pack?.title ?? entry.title), \(detail)")
        .accessibilityAddTraits(state == .selectable(true) ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, open)
        .accessibilityActions {
            if state == .available(blocked: false) { Button("받기", action: act) }
            if state == .installed { Button("열기", action: act) }
        }
        .accessibilityIdentifier("gallery.\(entry.id)")
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task(id: "\(onScreen && active)-\(client != nil)-\(previews.generation)") { await loadMetadata() }
    }

    /// Buttons and circles take each other's place. Fading both, the old one would stay under the new one.
    private var accessory: some View {
        ZStack(alignment: .trailing) {
            switch state {
            case .available(let blocked):
                Button("받기", action: act).appButton().controlSize(.small).fixedSize().disabled(blocked).transition(.replacing)
            case .installed:
                Button("열기", action: act).appButton().controlSize(.small).fixedSize().transition(.replacing)
            case .selectable(let selected):
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                    .transition(.replacing)
            case .unselectable:
                EmptyView()
            }
        }
    }

    private var detail: String {
        let count = pack.map { "\($0.stickers.count)개" }
        return state == .installed || state == .unselectable ? [count, "설치됨"].compactMap { $0 }.joined(separator: " · ") : count ?? "텔레그램 공개 팩"
    }

    private func loadMetadata() async {
        guard onScreen, active, !previews.maintaining else { return }
        await previews.restore(name: entry.id)
        guard !Task.isCancelled, let client else { return }
        // Show the stored title and stickers before waiting for a freshness check.
        if let cached = await GalleryMetadataStore.shared.cached(name: entry.id) { previews.setMetadata(cached, for: entry.id) }
        if let fresh = try? await GalleryMetadataStore.shared.pack(name: entry.id, client: client), !Task.isCancelled {
            previews.setMetadata(fresh, for: entry.id)
        }
    }
}
