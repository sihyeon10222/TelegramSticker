import UIKit
import os

/// UIScreen.main is deprecated in favor of a window's screen, which a keyboard
/// does not have yet when UIKit asks for its first height.
private protocol MainScreenProviding { static var main: UIScreen { get } }
extension UIScreen: MainScreenProviding {}

final class KeyboardViewController: UIInputViewController {
    let state = KeyboardState()
    let performance = OSSignposter(subsystem: "com.sihyeon.TelegramSticker.StickerKeyboard", category: "PointsOfInterest")
    let images = StickerImages(maximumPixelSize: 160)
    let copier = StickerCopyService()

    lazy var pager = PackPager(images: images, pageDelegate: self)
    lazy var strip = PackTabStrip(images: images)
    let toast = KeyboardToast()
    let moreButton = UIButton(type: .system)
    let contentStack = UIStackView()
    private let nextKeyboardButton = UIButton(type: .system)
    private let outerInset: CGFloat = 4
    private var moreWidth: NSLayoutConstraint?
    private var topInset: NSLayoutConstraint?
    private var tabHeight: NSLayoutConstraint?
    private var globeHeight: NSLayoutConstraint?
    private var keyboardHeight: NSLayoutConstraint?
    private var topGap = SystemTopGap(saved: .standard)
    /// Until iOS gives the view its first keyboard size. Before that it has the size of the screen.
    private var awaitsFirstSize = true
    /// The app is going to the background or the switcher, and takes the keyboard along.
    private var hostIsLeaving = false

    var presentationActive = false
    /// From the start of an appearance until its first frame is complete.
    var preparingPresentation = false
    var firstPosterInterval: OSSignpostIntervalState?
    var pendingScrollRestoration = false
    var previousFullAccess: Bool?

    /// Independent reasons: finishing a copy must not restart playback that a
    /// memory warning or a hidden keyboard stopped, and the reverse.
    enum PlaybackSuspension { case hidden, memoryWarning, copying }
    var playbackSuspensions: Set<PlaybackSuspension> = []

    /// Read, but not shown yet because the grid, a page or a tab is moving.
    var pendingLibrary: LibraryContents?
    var loadTask: Task<Void, Never>?
    private var publications: LibraryPublication.Observer?
    var copyTask: Task<Void, Never>?

    override func loadView() {
        beginPresentationPreparation()
        // Without the missing space, so that the first size iOS answers with cannot be mistaken for this one.
        let requestedHeight = systemKeyboardHeight
        let keyboard = UIInputView(
            frame: CGRect(x: 0, y: 0, width: 0, height: requestedHeight),
            inputViewStyle: .keyboard
        )
        keyboard.allowsSelfSizing = true
        keyboard.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        keyboard.clipsToBounds = true
        // Install the height before UIKit's first fitting pass, including the
        // interval before viewDidLoad builds the collection view hierarchy.
        let height = keyboard.heightAnchor.constraint(equalToConstant: requestedHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        keyboardHeight = height
        inputView = keyboard
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // A nonzero backing keeps transparent sticker margins interactive in the hosted keyboard.
        view.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.01)
        view.isOpaque = false
        view.clipsToBounds = true
        view.accessibilityIdentifier = "keyboardSurface"
        state.restoreSelection()
        pager.delegate = self

        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "globe")
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        nextKeyboardButton.configuration = configuration
        nextKeyboardButton.accessibilityLabel = "다음 키보드"
        nextKeyboardButton.accessibilityHint = "길게 누르면 키보드 목록이 나와요."
        nextKeyboardButton.accessibilityIdentifier = "nextKeyboard"
        // This single system action handles tap and long press. Do not add a second advance action.
        nextKeyboardButton.addTarget(self, action: #selector(handleInputModeList(from:with:)),
                                     for: .allTouchEvents)
        globeHeight = nextKeyboardButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        updateSwitchKey()

        strip.stripDelegate = self
        strip.liftContainer = view
        let tabsHeight = strip.heightAnchor.constraint(equalToConstant: 32)
        tabHeight = tabsHeight
        tabsHeight.isActive = true
        var moreConfiguration = UIButton.Configuration.plain()
        moreConfiguration.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        moreConfiguration.contentInsets = .zero
        moreButton.configuration = moreConfiguration
        moreButton.accessibilityLabel = "키보드 관리"
        moreButton.accessibilityIdentifier = "keyboardManage"
        moreButton.showsMenuAsPrimaryAction = true
        moreWidth = moreButton.widthAnchor.constraint(equalToConstant: 36)
        moreWidth?.isActive = true
        let topBar = UIStackView(arrangedSubviews: [strip, moreButton, nextKeyboardButton])
        topBar.axis = .horizontal
        topBar.spacing = 2
        nextKeyboardButton.setContentHuggingPriority(.required, for: .horizontal)
        let stack = contentStack
        stack.addArrangedSubview(topBar)
        stack.addArrangedSubview(pager)
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let topInset = stack.topAnchor.constraint(equalTo: view.topAnchor, constant: outerInset)
        self.topInset = topInset
        NSLayoutConstraint.activate([
            topInset,
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: outerInset),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -outerInset),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        toast.onExpire = { [weak self] in self?.clearCopied() }
        toast.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: pager.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: pager.bottomAnchor, constant: -8),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: pager.leadingAnchor, constant: 8),
            toast.trailingAnchor.constraint(lessThanOrEqualTo: pager.trailingAnchor, constant: -8)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(hostWillLeave), name: .NSExtensionHostWillResignActive, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(hostIsBack), name: .NSExtensionHostDidBecomeActive, object: nil)
        // One root height request; the grid fills the actual assigned bounds.
        updateContentMetrics()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitVerticalSizeClass.self]) {
            (controller: KeyboardViewController, _: UITraitCollection) in
            controller.updateContentMetrics()
        }
        // Build the actual selected library before UIKit measures/presents the
        // hierarchy. A cold process must not first publish the empty loading UI.
        state.applyAppResetIfNeeded()
        state.reloadPreferences()
        restoreInitialLibrary()
        pendingScrollRestoration = true
    }

    @objc private func hostWillLeave() { hostIsLeaving = true }
    @objc private func hostIsBack() { hostIsLeaving = false }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        beginPresentationPreparation()
        let wasReset = state.applyAppResetIfNeeded()
        presentationActive = true
        pager.isActive = true
        strip.loadsPosters = true
        cancelReload()
        cancelPendingCopy()
        // Restore the selected library before presentation; subsequent disk
        // changes arrive asynchronously without replacing unchanged content.
        // A retained controller may be older than another controller in this process.
        UIView.performWithoutAnimation {
            pager.finish()
            strip.setNeedsReveal()
            updateContentMetrics()
            let preferencesChanged = state.reloadPreferences() || wasReset
            let libraryChanged = restoreInitialLibrary()
            if !libraryChanged {
                if preferencesChanged { state.restorePackOrder() }
                if preferencesChanged { applySelection() }
            }
            pendingScrollRestoration = true
            refreshPermission(resetStatus: true)
            pager.current.clearHighlights()
            strip.clearHighlights()
            view.layoutIfNeeded()
            pager.current.layOutCells()
            restoreScrollPositionIfNeeded()
            strip.revealSelectedIfNeeded()
            prepareFirstPresentationPosters()
            strip.prepareVisiblePosters()
        }
        playbackSuspensions.removeAll()
        updatePlaybackState()
        publications = LibraryPublication.Observer { [weak self] in self?.reloadLibrary(restarting: true) }
        reloadLibrary()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        prepareFirstPresentationPosters()
        preparingPresentation = false
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        noticeFirstSize()
        if keyboardHeight?.constant != preferredKeyboardHeight {
            updateContentMetrics()
        }
        updateSwitchKey()
        refreshPermission()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        restoreScrollPositionIfNeeded()
        strip.layOutTabs()
        strip.revealSelectedIfNeeded()
        // A swipe, its settling animation or a dragged tab positions the highlight itself.
        if pager.phase == .idle, !strip.isReordering { strip.placeHighlight() }
        if presentationActive { prepareFirstPresentationPosters() }
        strip.prepareVisiblePosters()
    }

    func restoreScrollPositionIfNeeded() {
        guard pendingScrollRestoration, pager.bounds.height > 0, pager.bounds.width > 0,
              state.libraryRevision != nil else { return }
        pendingScrollRestoration = false
        pager.current.layOutCells()
        pager.current.scroll(to: state.position(for: state.selection))
        // Realize the restored viewport before choosing which posters to prepare.
        pager.current.layOutCells()
    }

    private func updateSwitchKey() {
        let needed = needsInputModeSwitchKey
        moreWidth?.constant = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 44 : 36
        let height: CGFloat = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 56 : (needed ? 44 : 32)
        guard nextKeyboardButton.isHidden == needed || tabHeight?.constant != height || globeHeight?.isActive != needed else { return }
        UIView.performWithoutAnimation {
            globeHeight?.isActive = needed
            nextKeyboardButton.isHidden = !needed
            tabHeight?.constant = height
        }
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        // Another field may have no suggestion bar. Follow at once, not at the next layout.
        if keyboardHeight?.constant != preferredKeyboardHeight { view.setNeedsLayout() }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        strip.finishDrag(commit: false)
        // The new size ends the scroll without a callback that would show a waiting library.
        pager.current.stopScrolling()
        pager.finish()
        pager.invalidateGrids()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // The view can disappear twice. After the first time it has no window.
        if view.window != nil {
            topGap.disappeared(animated: animated)
            topGap.save(in: .standard)
            EmojiDetour.shared.leave(animated || hostIsLeaving ? nil : documentID)
        }
        awaitsFirstSize = true
        preparingPresentation = false
        finishFirstPosterMeasurement(outcome: "disappearedBeforePoster")
        presentationActive = false
        pager.isActive = false
        strip.loadsPosters = false
        publications = nil
        cancelReload()
        pager.finish()
        if state.libraryRevision != nil, !pendingScrollRestoration { state.savePosition(pager.current.position) }
        playbackSuspensions.insert(.hidden)
        updatePlaybackState()
        cancelPendingCopy()
        pager.current.stopScrolling()
        strip.setContentOffset(strip.contentOffset, animated: false)
        toast.cancelExpiry()
        strip.finishDrag(commit: false)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        playbackSuspensions.insert(.memoryWarning)
        updatePlaybackState()
        StickerImages.freeMemory()
    }

    private static var mainScreenSize: CGSize { (UIScreen.self as MainScreenProviding.Type).main.bounds.size }

    private var screenGeometry: (size: CGSize, landscape: Bool, pad: Bool) {
        // Initial traits and the host's provisional keyboard width can describe
        // the previous keyboard. Neither should select a temporary smaller size.
        // Before a window exists (loadView, the first fitting pass) only the main
        // screen is known. The view's own bounds are the keyboard, not the screen:
        // using them requested the portrait height first in landscape.
        let screenSize = viewIfLoaded?.window?.windowScene?.screen.bounds.size
            ?? Self.mainScreenSize
        let orientation = viewIfLoaded?.window?.windowScene?.effectiveGeometry.interfaceOrientation
        let landscape = orientation.map { $0 == .unknown
            ? screenSize.width > screenSize.height : $0.isLandscape }
            ?? (screenSize.width > screenSize.height)
        let idiom = traitCollection.userInterfaceIdiom == .unspecified
            ? UIDevice.current.userInterfaceIdiom : traitCollection.userInterfaceIdiom
        return (screenSize, landscape, idiom == .pad)
    }

    /// The text field. UIKit declares it as always present, but it is missing while a keyboard opens,
    /// and reading the property would then end the process.
    private var documentID: UUID? {
        (textDocumentProxy as AnyObject).perform(#selector(getter: UITextDocumentProxy.documentIdentifier))?.takeUnretainedValue() as? UUID
    }

    private func added(for space: SystemTopGap.Space) -> CGFloat {
        SystemKeyboardHeight.added(for: space, pixel: 1 / max(1, traitCollection.displayScale))
    }

    /// What makes up for the space iOS leaves above: more when there is none, less when there is too much.
    private var addedHeight: CGFloat {
        let geometry = screenGeometry
        guard !awaitsFirstSize, SystemKeyboardHeight.hasTopGap(screen: geometry.size, landscape: geometry.landscape, pad: geometry.pad) else { return 0 }
        return added(for: topGap.space)
    }

    private func noticeFirstSize() {
        let height = view.bounds.height, geometry = screenGeometry
        guard awaitsFirstSize, view.window != nil, height > 0, height < geometry.size.height * 0.9 else { return }
        awaitsFirstSize = false
        let afterEmoji = EmojiDetour.shared.comeBack(to: documentID)
        guard SystemKeyboardHeight.hasTopGap(screen: geometry.size, landscape: geometry.landscape, pad: geometry.pad) else {
            topGap.appearedWithoutSpace(afterEmoji: afterEmoji)
            return
        }
        topGap.appeared(at: height, usual: [true, false].map(systemKeyboardHeight), added: added, afterEmoji: afterEmoji)
    }

    /// Known from the first size on. Before that the view can still have the width of another keyboard.
    private var isFloating: Bool {
        !awaitsFirstSize && SystemKeyboardHeight.isFloating(width: view.bounds.width, pad: screenGeometry.pad)
    }

    private var preferredKeyboardHeight: CGFloat { systemKeyboardHeight + addedHeight }

    private var systemKeyboardHeight: CGFloat {
        // The system keyboard drops its suggestion bar when a field turns off both. For links,
        // turning off autocorrection is enough.
        let proxy = textDocumentProxy
        return systemKeyboardHeight(suggestions: proxy.autocorrectionType != .no || (proxy.spellCheckingType != .no && proxy.keyboardType != .URL))
    }

    private func systemKeyboardHeight(suggestions: Bool) -> CGFloat {
        let geometry = screenGeometry
        let height = SystemKeyboardHeight.requested(screen: geometry.size, landscape: geometry.landscape,
                                                    pad: geometry.pad, floating: isFloating, suggestions: suggestions)
        return traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? max(380, height) : height
    }

    private func updateContentMetrics() {
        if keyboardHeight?.constant != preferredKeyboardHeight {
            keyboardHeight?.constant = preferredKeyboardHeight
        }
        // In portrait, iOS leaves space above an iPhone extension. Only add it when it is missing.
        let geometry = screenGeometry
        topInset?.constant = geometry.pad || geometry.landscape ? outerInset : max(0, addedHeight)
        images.maximumPixelSize = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 256 : 160
        updateSwitchKey()
        pager.invalidateGrids()
    }
}
