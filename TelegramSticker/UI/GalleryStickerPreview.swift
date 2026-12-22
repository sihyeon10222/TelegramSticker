import SwiftUI

/// A remote sticker from the preview cache: its poster first, then its animation.
struct GalleryStickerPreview: View {
    let pack: String
    let sticker: RemoteSticker
    let client: WorkerClient
    let visible: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var cache: GalleryPreviewState { .shared }
    private var key: String { GalleryPreviewStore.key(pack: pack, sticker: sticker) }
    private var item: GalleryPreviewItem { cache.item(key: key) }
    // Previews share the per-minute request budget with an installation.
    private var runnable: Bool { visible && scenePhase == .active && !LibraryActivity.shared.isBusy && !cache.maintaining }

    var body: some View {
        ZStack {
            if let files = item.files, files.poster != nil || files.animation != nil {
                GalleryPlayback(files: files, poster: item.poster, paused: !runnable || reduceMotion)
                    .clipShape(.rect(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .quaternarySystemFill))
            }
        }
        .appMotion(item.files?.poster != nil || item.files?.animation != nil)
        .aspectRatio(1, contentMode: .fit)
        // The key too: newer pack information can put another sticker into this very view.
        .task(id: "\(key)-\(runnable)-\(reduceMotion)-\(cache.generation)") {
            await GalleryPreviewStore.shared.setVisible(key, runnable)
            guard runnable else { return }
            item.load(pack: pack, sticker: sticker, client: client, animate: !reduceMotion)
        }
        // Only visible files are safe from trimming, so the sticker that was here must not stay listed.
        .onChange(of: key) { previous, _ in Task { await GalleryPreviewStore.shared.setVisible(previous, false) } }
        // Loading outlives the cell: scrolling away and back must not download and convert again.
        .onDisappear { Task { await GalleryPreviewStore.shared.setVisible(key, false) } }
        .accessibilityHidden(true)
    }
}

private struct GalleryPlayback: UIViewRepresentable {
    let files: GalleryPreviewFiles
    let poster: UIImage?
    let paused: Bool
    func makeUIView(context: Context) -> GIFPlaybackView {
        let view = GIFPlaybackView()
        view.contentMode = .scaleAspectFit; view.clipsToBounds = true
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: GIFPlaybackView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 64, height: proposal.height ?? 64)
    }
    func updateUIView(_ view: GIFPlaybackView, context: Context) {
        view.playbackPaused = paused
        view.setPoster(poster)
        let id = (files.poster?.path ?? "") + "|" + (files.animation?.path ?? "")
        guard context.coordinator.id != id else { return }
        context.coordinator.id = id
        view.configure(url: files.animation, poster: poster, pixels: GalleryPreviewStore.animationPixels, repeatForever: true)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var id: String? }
    static func dismantleUIView(_ view: GIFPlaybackView, coordinator: Coordinator) { view.stop() }
}
