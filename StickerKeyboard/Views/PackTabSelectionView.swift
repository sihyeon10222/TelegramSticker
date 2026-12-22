import UIKit

/// The highlight behind the selected tab. One view moves between tabs, so it can follow
/// a swipe and slide after a tap instead of switching off and on.
final class PackTabSelectionView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .systemBlue.withAlphaComponent(0.12)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        updateBorder()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PackTabSelectionView, _: UITraitCollection) in
            view.updateBorder()
        }
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    private func updateBorder() {
        layer.borderColor = UIColor.systemBlue.withAlphaComponent(0.35).resolvedColor(with: traitCollection).cgColor
    }
}
