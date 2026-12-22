import UIKit
#if KEYBOARD_TEST_SUPPORT
@testable import TelegramSticker
#endif

final class StickerCell: UICollectionViewCell {
    static let reuseID = "StickerCell"
    private let imageView = GIFPlaybackView()
    private var playbackURL: URL?
    /// The size of the poster, so the picture stays as sharp when it starts to move.
    private var pixels = 160
    private var configuredSticker: Sticker?
    var stickerID: String? { configuredSticker?.id }
    var hasDisplayedImage: Bool { imageView.image != nil }
    var imageTask: Task<Void, Never>?
    var playbackTask: Task<Void, Never>?
    private(set) var imageToken = UUID()
    private var isCopied = false
    private let copiedBadge = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        contentView.layer.cornerRadius = 8
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)
        copiedBadge.tintColor = .systemGreen
        copiedBadge.backgroundColor = .systemBackground
        copiedBadge.layer.cornerRadius = 8
        copiedBadge.translatesAutoresizingMaskIntoConstraints = false
        copiedBadge.alpha = 0
        copiedBadge.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
        contentView.addSubview(copiedBadge)
        NSLayoutConstraint.activate([
            copiedBadge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            copiedBadge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -3),
            copiedBadge.widthAnchor.constraint(equalToConstant: 16),
            copiedBadge.heightAnchor.constraint(equalToConstant: 16),
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 1),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 1),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -1),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -1)
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    func configure(sticker: Sticker, image: UIImage?, pixels: Int, copied: Bool) {
        imageTask?.cancel(); imageTask = nil
        playbackTask?.cancel(); playbackTask = nil
        imageToken = UUID()
        setCopied(copied, animated: false)
        // Preserve a running frame only for the exact same file references.
        // The controller resolves/revalidates playback off-main for this token.
        if configuredSticker != sticker { playbackURL = nil }
        configuredSticker = sticker
        self.pixels = pixels
        imageView.configure(url: playbackURL, poster: image, pixels: pixels)
        accessibilityLabel = "\(sticker.detail), \(sticker.name)"
        accessibilityHint = sticker.isAnimated ? "탭하면 GIF를 복사해요. 길게 누르면 정적 PNG를 고를 수 있어요." : "탭하면 PNG를 복사해요."
        accessibilityIdentifier = "keyboardSticker.\(sticker.id)"
    }

    func setPoster(_ image: UIImage?) { imageView.setPoster(image) }
    func setPlaybackURL(_ url: URL?) {
        playbackURL = url
        imageView.configure(url: url, poster: imageView.image, pixels: pixels)
    }
    func setPlaybackPaused(_ value: Bool) { imageView.playbackPaused = value }
    func stopPlayback() {
        imageTask?.cancel(); imageTask = nil
        playbackTask?.cancel(); playbackTask = nil
        imageView.stop()
    }
    func resumePlayback() { imageView.configure(url: playbackURL, poster: imageView.image, pixels: pixels) }

    func setCopied(_ copied: Bool, animated: Bool = true) {
        guard copied != isCopied else { return }
        isCopied = copied
        let scaled = CGAffineTransform(scaleX: 0.3, y: 0.3)
        let show = {
            self.copiedBadge.alpha = copied ? 1 : 0
            self.copiedBadge.transform = copied || !KeyboardMotion.travels ? .identity : scaled
            self.contentView.backgroundColor = copied ? .systemBlue.withAlphaComponent(0.08) : .clear
        }
        if animated { KeyboardMotion.spring(copied ? 0.4 : 0.25, bounce: copied ? 0.35 : 0, show) }
        else { UIView.performWithoutAnimation(show) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel(); imageTask = nil
        playbackTask?.cancel(); playbackTask = nil
        imageToken = UUID()
        configuredSticker = nil
        playbackURL = nil
        imageView.stop(); imageView.image = nil
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let pressed = isHighlighted
            KeyboardMotion.spring(pressed ? 0.2 : 0.4, bounce: pressed ? 0 : 0.3) {
                self.contentView.alpha = pressed ? 0.6 : 1
                self.contentView.transform = pressed && KeyboardMotion.travels ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
            }
        }
    }
}
