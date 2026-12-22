import SwiftUI
import UIKit

/// Tells a view which window it is in. SwiftUI only says whether that window is in use.
struct WindowReader: UIViewRepresentable {
    @Binding var scene: UIWindowScene?

    func makeUIView(context: Context) -> ReaderView { ReaderView() }
    func updateUIView(_ view: ReaderView, context: Context) { view.moved = { scene = $0 } }

    final class ReaderView: UIView {
        var moved: ((UIWindowScene?) -> Void)?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("Not used in a storyboard") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let scene = window?.windowScene
            // SwiftUI is still building the window's content.
            DispatchQueue.main.async { [weak self] in self?.moved?(scene) }
        }
    }
}
