import UIKit

final class PackTabButton: UIButton {
    var tab: PackTab? {
        didSet {
            accessibilityLabel = tab?.title
            accessibilityIdentifier = tab?.identifier
            // The old picture stays until the new cover is ready.
            if tab?.cover != oldValue?.cover { cancelPoster(); posterReady = false }
            if tab?.cover == nil, oldValue?.cover != nil { configuration?.image = Self.placeholder }
        }
    }
    var posterTask: Task<Void, Never>?
    private(set) var posterReady = false

    /// Points along the longer side of a cover. Shared thumbnails carry a scale of 1,
    /// so without this a sharper decode would also grow the tab.
    static let coverPoints: CGFloat = 26
    /// Shown for a pack until its cover is decoded, and while it has no stickers.
    static let placeholder = UIImage(systemName: "square.stack")

    var packID: String? {
        guard case .pack(let id) = tab?.selection else { return nil }
        return id
    }

    func cancelPoster() { posterTask?.cancel(); posterTask = nil }

    /// - Parameter poster: nil when the cover cannot be read; the placeholder stays.
    func finishPoster(_ poster: UIImage?) {
        cancelPoster()
        posterReady = true
        guard let poster else { return }
        guard let image = poster.cgImage else { configuration?.image = poster.withRenderingMode(.alwaysOriginal); return }
        let scale = CGFloat(max(image.width, image.height)) / Self.coverPoints
        configuration?.image = UIImage(cgImage: image, scale: max(1, scale), orientation: .up).withRenderingMode(.alwaysOriginal)
    }

    deinit { posterTask?.cancel() }
}
