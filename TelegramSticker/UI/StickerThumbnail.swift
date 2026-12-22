import SwiftUI

/// A still poster. Lists and strips use it so that many stickers cost one small decode each.
struct StickerThumbnail: View {
    let sticker: Sticker
    var pixels = 160
    @State private var image: UIImage?
    private static let images = StickerImages()

    var body: some View {
        ZStack {
            if let image = image ?? Self.images.cachedThumbnail(for: sticker, pixels: pixels) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 8).fill(Color(uiColor: .quaternarySystemFill))
            }
        }
        .task(id: sticker.thumbnailIdentity) {
            let loaded = await Self.images.thumbnailAsync(for: sticker, pixels: pixels)
            // Cancelled when newer files replace these. The picture stays until theirs is ready.
            if !Task.isCancelled { image = loaded }
        }
        .accessibilityHidden(true)
    }
}

/// As many stickers as fit; the last one fades out at the edge to show there are more.
struct StickerStrip<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    var size: CGFloat = 56
    var spacing: CGFloat = 8
    @ViewBuilder let cell: (Item) -> Cell
    /// Stickers past the edge would only take decoding time and cache space.
    @State private var capacity = 7

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(items.prefix(capacity)) { cell($0).frame(width: size, height: size) }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: size)
        .onGeometryChange(for: Int.self) { [size, spacing] in Int($0.size.width / (size + spacing)) + 1 } action: { capacity = $0 }
        .clipped()
        .mask {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: size * 0.5)
            }
        }
    }
}
