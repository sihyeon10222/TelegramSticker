import SwiftUI

/// An installed sticker that plays its GIF. It fills the space it is given.
struct StickerLargePreview: View {
    let sticker: Sticker
    var pixels: Int = 256
    var paused = false
    /// Up to this width, in points, the playback copy is sharp enough. Three columns on
    /// the widest phone stay below it and two columns on the narrowest one do not.
    private static let playbackWidth: CGFloat = 150

    var body: some View {
        GeometryReader { proxy in
            StickerPlayback(request: .init(sticker: sticker, pixels: pixels,
                                           prefersPlaybackCopy: proxy.size.width <= Self.playbackWidth), paused: paused)
        }
    }
}

private struct StickerPlayback: UIViewRepresentable {
    /// Includes the file paths, so a new installed revision cannot keep an old poster or GIF.
    struct Request: Equatable {
        let sticker: Sticker
        let pixels: Int
        let prefersPlaybackCopy: Bool
    }
    let request: Request
    let paused: Bool

    func makeUIView(context: Context) -> GIFPlaybackView {
        let view = GIFPlaybackView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.isAccessibilityElement = false
        return view
    }

    // UIImageView's intrinsic size changes as posters and GIF frames arrive.
    // Keep that size from overriding the preview area proposed by SwiftUI.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: GIFPlaybackView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateUIView(_ view: GIFPlaybackView, context: Context) {
        view.playbackPaused = paused
        let coordinator = context.coordinator
        guard coordinator.request != request else { return }
        let sticker = request.sticker, pixels = request.pixels
        // The same sticker at another size keeps its picture until the sharper one is ready.
        let current = coordinator.request?.sticker == sticker ? view.image : nil
        coordinator.request = request
        coordinator.cancel()
        let images = coordinator.images
        view.configure(url: nil, poster: images.cachedThumbnail(for: sticker, pixels: pixels) ?? current)
        // Poster and GIF are independent, so neither scrolling nor a later SwiftUI update starts playback.
        if sticker.isAnimated {
            // Copies from before 160 px have 96, which is still enough for the smallest cells.
            let playbackPixels = request.prefersPlaybackCopy ? min(pixels * 3 / 4, KeyboardPlaybackBuilder.pixels) : .max
            coordinator.playback = Task { [weak view] in
                let url = await StickerThumbnailDecoder.shared.animationURL(for: sticker, preferringPlaybackFrom: playbackPixels)
                guard !Task.isCancelled, let view else { return }
                view.configure(url: url, poster: view.image, pixels: pixels, repeatForever: true)
            }
        }
        coordinator.poster = Task { [weak view] in
            let poster = await images.thumbnailAsync(for: sticker, pixels: pixels)
            guard !Task.isCancelled, let view else { return }
            if let poster { view.replacePoster(poster) }
            else { view.setPoster(UIImage(systemName: "exclamationmark.triangle")) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        let images = StickerImages()
        var request: Request?
        var playback: Task<Void, Never>?
        var poster: Task<Void, Never>?
        func cancel() { playback?.cancel(); poster?.cancel() }
    }

    static func dismantleUIView(_ view: GIFPlaybackView, coordinator: Coordinator) { coordinator.cancel(); view.stop() }
}
