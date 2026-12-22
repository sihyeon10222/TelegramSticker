import SwiftUI
import UIKit

/// Persist the expanded column's width without saving compact or window-resize layouts.
struct LibrarySidebarWidth: ViewModifier {
    let containerSize: CGSize
    let minimum: CGFloat
    let maximum: CGFloat
    let isExpanded: Bool
    @AppStorage("library.sidebar.width.v1") private var savedWidth = 0.0

    private var preferredWidth: CGFloat {
        guard savedWidth.isFinite, savedWidth > 0 else { return minimum }
        return min(maximum, max(minimum, CGFloat(savedWidth)))
    }

    func body(content: Content) -> some View {
        content
            .navigationSplitViewColumnWidth(min: minimum, ideal: preferredWidth, max: maximum)
            .onGeometryChange(for: Measurement.self) { geometry in
                Measurement(width: geometry.size.width, containerSize: containerSize, isExpanded: isExpanded)
            } action: { previous, current in
                guard previous.isExpanded, current.isExpanded,
                      previous.containerSize == current.containerSize,
                      maximum > minimum,
                      current.width.isFinite,
                      current.width >= minimum - 0.5, current.width <= maximum + 0.5,
                      abs(current.width - previous.width) > 0.5 else { return }
                let width = min(maximum, max(minimum, current.width))
                // A restored width can be temporarily clamped by a smaller
                // window. Keep the original preference until the user resizes.
                guard abs(width - preferredWidth) > 0.5 else { return }
                savedWidth = Double(width)
            }
    }

    private nonisolated struct Measurement: Equatable, Sendable {
        let width: CGFloat
        let containerSize: CGSize
        let isExpanded: Bool
    }
}

/// Reassert expansion after UIKit finishes its compact-to-split transition.
struct LibraryRotationObserver: UIViewControllerRepresentable {
    let openSidebar: () -> Void
    func makeUIViewController(context: Context) -> Controller { Controller(openSidebar: openSidebar) }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.openSidebar = openSidebar
    }
    final class Controller: UIViewController {
        var openSidebar: () -> Void
        private var wasLandscape = false
        private var transitioning = false
        private var transitionGeneration = 0
        init(openSidebar: @escaping () -> Void) {
            self.openSidebar = openSidebar
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            guard !transitioning, let window = view.window else { return }
            let landscape = window.bounds.width > window.bounds.height
            if landscape && !wasLandscape {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let window = self.view.window,
                          window.bounds.width > window.bounds.height else { return }
                    self.openSidebar()
                }
            }
            wasLandscape = landscape
        }
        override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            transitioning = true
            transitionGeneration += 1
            let generation = transitionGeneration
            let enteringLandscape = size.width > size.height && !wasLandscape
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                guard let self, self.transitionGeneration == generation else { return }
                self.transitioning = false
                guard let window = self.view.window else { return }
                self.wasLandscape = window.bounds.width > window.bounds.height
                if enteringLandscape && self.wasLandscape {
                    DispatchQueue.main.async { [weak self] in self?.openSidebar() }
                }
            }
        }
    }
}

// Resolve markers from the visible navigation bar, not from retained SwiftUI
// toolbar values: UIKit can reuse those values when the selected pack changes.
struct PackTitleBoundary: UIViewRepresentable {
    let leading: Bool

    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) { view.leading = leading }

    final class Marker: UIView {
        var leading = false
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }
}

struct LandscapePackTitle: UIViewRepresentable {
    let title: String

    func makeUIView(context: Context) -> TitleView { TitleView() }

    func updateUIView(_ view: TitleView, context: Context) {
        view.label.text = title
        view.invalidateIntrinsicContentSize()
        view.setNeedsLayout()
    }

    static func dismantleUIView(_ view: TitleView, coordinator: ()) { view.stop() }

    final class TitleView: UIView {
        let label = UILabel()
        private var displayLink: CADisplayLink?
        /// The toolbar moves without laying this view out, so the title follows it. Searching
        /// the whole window is only needed until both edges are known.
        private weak var leadingAction: UIView?
        private weak var trailingMarker: PackTitleBoundary.Marker?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            label.font = .preferredFont(forTextStyle: .headline)
            label.adjustsFontForContentSizeCategory = true
            label.textAlignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.numberOfLines = 1
            label.clipsToBounds = true
            label.isUserInteractionEnabled = false
            label.accessibilityTraits = .header
            addSubview(label)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var intrinsicContentSize: CGSize { label.intrinsicContentSize }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            if window != nil {
                let link = CADisplayLink(target: WeakTarget(self), selector: #selector(WeakTarget.tick))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
                link.add(to: .main, forMode: .common)
                displayLink = link
                alignTitle()
            }
        }

        func stop() {
            displayLink?.invalidate()
            displayLink = nil
            label.removeFromSuperview()
        }

        deinit { displayLink?.invalidate() }

        override func layoutSubviews() {
            super.layoutSubviews()
            alignTitle()
        }

        private func descendants<T: UIView>(of view: UIView, matching type: T.Type) -> [T] {
            view.subviews.flatMap { child -> [T] in
                guard !child.isHidden, child.alpha > 0.01 else { return [] }
                return (child as? T).map { [$0] } ?? descendants(of: child, matching: type)
            }
        }

        private func selectionActions(in view: UIView) -> [UIView] {
            view.subviews.flatMap { child -> [UIView] in
                guard !child.isHidden, child.alpha > 0.01 else { return [] }
                let identified = child.accessibilityIdentifier == "selectionToggle"
                let labeled = (child is UIControl || child.accessibilityTraits.contains(.button))
                    && (child.accessibilityLabel == "선택" || child.accessibilityLabel == "완료")
                if identified || labeled { return [child] }
                return selectionActions(in: child)
            }
        }

        fileprivate func alignTitle() {
            guard let window else { return }
            let host = convert(bounds, to: window)
            if let leadingAction, let trailingMarker,
               isUsable(leadingAction, in: window, near: host), isUsable(trailingMarker, in: window, near: host) {
                place(between: leadingAction, and: trailingMarker)
                return
            }
            leadingAction = nil; trailingMarker = nil
            let markers = descendants(of: window, matching: PackTitleBoundary.Marker.self).filter {
                let frame = $0.convert($0.bounds, to: window)
                return frame.width > 0 && abs(frame.midY - host.midY) < 44
            }
            guard let trailing = markers.first(where: { !$0.leading }) else {
                showInHost()
                return
            }
            let trailingBounds = trailing.convert(trailing.bounds, to: window)
            // Read the native action instead of attaching a representable to
            // its label, which turns the toolbar action into custom content.
            guard let leading = selectionActions(in: window).filter({ view in
                let frame = view.convert(view.bounds, to: window)
                return frame.width > 0 && abs(frame.midY - host.midY) < 44
                    && frame.maxX < trailingBounds.minX
            }).max(by: {
                $0.convert($0.bounds, to: window).maxX < $1.convert($1.bounds, to: window).maxX
            }) else {
                showInHost()
                return
            }
            leadingAction = leading; trailingMarker = trailing
            place(between: leading, and: trailing)
        }

        private func isUsable(_ view: UIView, in window: UIWindow, near host: CGRect) -> Bool {
            guard view.window === window else { return false }
            var ancestor: UIView? = view
            while let current = ancestor {
                guard !current.isHidden, current.alpha > 0.01 else { return false }
                ancestor = current.superview
            }
            let frame = view.convert(view.bounds, to: window)
            return frame.width > 0 && abs(frame.midY - host.midY) < 44
        }

        private func place(between leading: UIView, and trailing: UIView) {
            // SwiftUI toolbar content need not descend from UINavigationBar.
            // Use the actual actions' common ancestor rather than requiring one.
            var ancestor: UIView? = leading.superview
            while let candidate = ancestor,
                  !(trailing.isDescendant(of: candidate) && isDescendant(of: candidate)) {
                ancestor = candidate.superview
            }
            guard let container = ancestor else { showInHost(); return }
            let leadingFrame = leading.convert(leading.bounds, to: container)
            let trailingFrame = trailing.convert(trailing.bounds, to: container)
            let left = leadingFrame.maxX + 8
            let right = trailingFrame.minX - 8
            guard right > left else { showInHost(); return }
            let height = label.intrinsicContentSize.height
            let centerY = (leadingFrame.midY + trailingFrame.midY) / 2
            let frame = CGRect(x: left, y: centerY - height / 2, width: right - left, height: height)
            if label.superview !== container { container.addSubview(label) }
            if label.frame != frame { label.frame = frame }
        }

        private func showInHost() {
            // Keep the title visible while toolbar actions are being mounted.
            if label.superview !== self { addSubview(label) }
            label.frame = bounds
        }

        private final class WeakTarget {
            weak var view: TitleView?
            init(_ view: TitleView) { self.view = view }
            @objc func tick() { view?.alignTitle() }
        }
    }
}
