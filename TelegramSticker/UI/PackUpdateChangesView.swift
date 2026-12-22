import SwiftUI

/// Which stickers an update adds, removes or changes. The counts are in `PackUpdateDifference.summary`.
struct PackUpdateChangesView: View {
    let entry: PackUpdateEntry
    let client: WorkerClient?
    private let columns = [GridItem(.adaptive(minimum: 64, maximum: 96), spacing: 8)]

    var body: some View {
        let difference = entry.difference
        VStack(alignment: .leading, spacing: 16) {
            if difference.titleChanged {
                Text("이름이 ‘\(entry.remote.title)’(으)로 바뀌어요.").font(.subheadline)
            }
            group("새 스티커", difference.added) { remote($0) }
            group("사라지는 스티커", difference.removed) { installed($0).opacity(0.45) }
            group("바뀌는 스티커", difference.changed) { remote($0) }
            group("다시 받는 스티커", difference.recovery) { remote($0) }
        }
    }

    @ViewBuilder private func group<Item: Identifiable>(_ title: String, _ items: [Item], @ViewBuilder cell: @escaping (Item) -> some View) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.subheadline.weight(.semibold))
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) { ForEach(items) { cell($0) } }
            }
        }
    }

    @ViewBuilder private func remote(_ sticker: RemoteSticker) -> some View {
        if let client { GalleryStickerPreview(pack: entry.remote.name, sticker: sticker, client: client, visible: true) }
        else { RemoteStickerPreview(pack: entry.remote.name, sticker: sticker, client: nil) }
    }

    private func installed(_ record: StickerRecord) -> some View {
        Group {
            if let reader = try? LibraryReader.shared() {
                StickerThumbnail(sticker: Sticker(id: entry.id + "." + record.id, name: record.name, detail: entry.installed.title,
                    reader: reader, thumbnailPath: record.thumbnailPath))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
