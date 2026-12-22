import SwiftUI

struct PackRow: View {
    enum Style { case cover, strip }
    let pack: PackManifestV1
    let stickers: [Sticker]
    let cover: Sticker?
    let style: Style
    var hasUpdate = false

    private var missing: Int { pack.pendingStickerIDs?.count ?? 0 }

    var body: some View {
        switch style {
        case .cover:
            HStack(spacing: 12) {
                if let cover { StickerThumbnail(sticker: cover, pixels: 128).frame(width: 44, height: 44) }
                VStack(alignment: .leading, spacing: 2) { title; detail }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        case .strip:
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    Spacer(minLength: 0)
                    detail
                }
                StickerStrip(items: stickers) { StickerThumbnail(sticker: $0) }
            }
            .padding(.vertical, 6)
        }
    }

    private var title: some View {
        Text(pack.title).font(.headline).lineLimit(1)
    }

    @ViewBuilder private var detail: some View {
        if missing > 0 {
            Text("\(missing)개 못 받음").font(.subheadline).foregroundStyle(.red)
                .accessibilityIdentifier("partial.\(pack.id)")
        } else if hasUpdate {
            Text("업데이트 있음").font(.subheadline).foregroundStyle(.tint)
        } else {
            Text("\(pack.stickers.count)개").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
