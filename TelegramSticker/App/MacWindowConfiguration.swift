#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// Configure the actual Catalyst scene as well as SwiftUI's content sizing policy.
struct MacWindowConfiguration: UIViewRepresentable {
    static let minimumSize = CGSize(width: 640, height: 480)

    func makeUIView(context: Context) -> AnchorView { AnchorView() }
    func updateUIView(_ view: AnchorView, context: Context) { view.configureWindow() }

    final class AnchorView: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            registerForTraitChanges([UITraitActiveAppearance.self]) { (view: AnchorView, _) in view.recordActivation() }
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            configureWindow()
            recordActivation()
            // SwiftUI may finish applying its scene preferences after attachment.
            DispatchQueue.main.async { [weak self] in self?.configureWindow() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            configureWindow()
        }
        private func recordActivation() {
            guard traitCollection.activeAppearance == .active, let scene = window?.windowScene else { return }
            MacDesktopCoordinator.shared.lastActiveScene = scene
        }
        func configureWindow() {
            window?.windowScene?.titlebar?.titleVisibility = .hidden
            guard let restrictions = window?.windowScene?.sizeRestrictions else { return }
            let maximum = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            if restrictions.maximumSize != maximum { restrictions.maximumSize = maximum }
            if restrictions.minimumSize != MacWindowConfiguration.minimumSize {
                restrictions.minimumSize = MacWindowConfiguration.minimumSize
            }
            if !restrictions.allowsFullScreen { restrictions.allowsFullScreen = true }
        }
    }
}

/// Runs its action when the settings are requested for the window that contains it.
struct MacSettingsRequestReader: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> ReaderView { ReaderView() }
    func updateUIView(_ view: ReaderView, context: Context) { view.action = action }

    final class ReaderView: UIView {
        var action: (() -> Void)?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            NotificationCenter.default.addObserver(self, selector: #selector(requested(_:)), name: .macOpenManagement, object: nil)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        @objc private func requested(_ notification: Notification) {
            if let scene = window?.windowScene, notification.object as? UIWindowScene === scene { action?() }
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, MacDesktopCoordinator.shared.managementPending else { return }
            MacDesktopCoordinator.shared.managementPending = false
            // SwiftUI is still building the window's content.
            DispatchQueue.main.async { [weak self] in self?.action?() }
        }
    }
}
#endif
