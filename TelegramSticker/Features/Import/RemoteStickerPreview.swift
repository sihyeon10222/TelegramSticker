import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO

struct RemoteStickerPreview: View {
    let pack: String
    let sticker: RemoteSticker
    let client: WorkerClient?
    /// Position in the grid. Lower positions load first.
    var index = 0
    /// Thumbnails share the per-minute request budget with the installation itself.
    var paused = false
    @State private var image: UIImage?
    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFit().transition(.opacity) }
                else { Image(systemName: sticker.format == "static" ? "photo" : "play.square").foregroundStyle(.secondary) }
            }.appMotion(image != nil).padding(6).frame(height: 64).frame(maxWidth: .infinity)
                .background(Color(uiColor: .tertiarySystemFill).opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .bottomTrailing) {
                    if sticker.format != "static" {
                        Text("GIF").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary).padding(4)
                    }
                }
            Text(sticker.emoji ?? "스티커").font(.caption2).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .task(id: sticker.id + (paused ? ".paused" : "")) {
            // Runs again whenever the lazy grid brings the cell back on screen.
            guard !paused, image == nil, sticker.hasThumbnail, let client else { return }
            do {
                try await PreviewTurns.shared.acquire(index: index)
                defer { PreviewTurns.shared.release() }
                let data = try await client.asset(pack: pack, sticker: sticker, thumbnail: true)
                let decoded = await Task.detached { () -> CGImage? in
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          CGImageSourceGetCount(source) == 1,
                          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                          let width = properties[kCGImagePropertyPixelWidth] as? Int,
                          let height = properties[kCGImagePropertyPixelHeight] as? Int,
                          width > 0, height > 0, width <= 1024, height <= 1024 else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 160
                    ] as CFDictionary)
                }.value
                guard !Task.isCancelled else { return }
                image = decoded.map { UIImage(cgImage: $0) }
            } catch { }
        }
    }
}

/// SwiftUI starts the tasks of a lazy grid from its last cell to its first, and creates
/// cells far below the screen. Without an order of our own a large pack fills in from
/// the bottom, and the visible rows stay empty for twenty seconds.
@MainActor private final class PreviewTurns {
    static let shared = PreviewTurns()
    private let limit = 6
    private var active = 0
    private var scheduled = false
    private var waiting: [UUID: (index: Int, continuation: CheckedContinuation<Void, Error>)] = [:]

    func acquire(index: Int) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                waiting[id] = (index, continuation)
                schedule()
            }
        } onCancel: { Task { @MainActor in self.cancel(id) } }
    }
    func release() { active -= 1; schedule() }
    private func cancel(_ id: UUID) {
        waiting.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError())
    }
    /// Deferred, so every cell of one update is waiting before the first turn is given.
    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        Task {
            scheduled = false
            while active < limit, let next = waiting.min(by: { $0.value.index < $1.value.index }) {
                waiting[next.key] = nil
                active += 1
                next.value.continuation.resume()
            }
        }
    }
}
