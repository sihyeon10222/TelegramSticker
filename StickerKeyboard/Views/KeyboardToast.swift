import UIKit

/// A short message over the grid. It costs no layout space and lets touches through.
final class KeyboardToast: UIView {
    /// Runs when a message has been on screen long enough, just before it leaves.
    var onExpire: (() -> Void)?
    private let label = UILabel()
    private var isShown = false
    private var expiry: Task<Void, Never>?
    private static let hidden = CGAffineTransform(translationX: 0, y: 10).scaledBy(x: 0.96, y: 0.96)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 12
        isHidden = true
        isUserInteractionEnabled = false
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.accessibilityIdentifier = "keyboardCopyStatus"
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used in a storyboard") }

    /// - Parameter persistent: stays until the user does something else.
    func show(_ message: String, color: UIColor, persistent: Bool) {
        cancelExpiry()
        let update = {
            self.label.text = message
            self.label.textColor = color
            self.superview?.layoutIfNeeded()
        }
        if isShown { KeyboardMotion.crossFade(self, duration: 0.2, update) }
        else {
            isShown = true
            UIView.performWithoutAnimation {
                update()
                // A toast that is still fading out turns around from where it is.
                if isHidden {
                    isHidden = false
                    alpha = 0
                    transform = KeyboardMotion.travels ? Self.hidden : .identity
                }
            }
            KeyboardMotion.spring(0.35, bounce: 0.15) {
                self.alpha = 1
                self.transform = .identity
            }
        }
        UIAccessibility.post(notification: .announcement, argument: message)
        guard !persistent else { return }
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            // The wait can end in the same moment as the next message arrives.
            guard let self, !Task.isCancelled else { return }
            self.onExpire?()
            self.hide()
        }
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        KeyboardMotion.spring(0.3) {
            self.alpha = 0
            if KeyboardMotion.travels { self.transform = Self.hidden }
        } completion: { _ in
            guard !self.isShown else { return }
            self.isHidden = true
            self.label.text = nil
        }
    }

    func cancelExpiry() { expiry?.cancel() }
}
