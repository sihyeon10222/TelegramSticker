import UIKit
import os
import Darwin

/// UIScreen.main is deprecated in favor of a window's screen, which a keyboard
/// does not have yet when UIKit asks for its first height.
private protocol MainScreenProviding { static var main: UIScreen { get } }
extension UIScreen: MainScreenProviding {}

final class KeyboardViewController: UIInputViewController,
                                    UICollectionViewDataSource,
                                    UICollectionViewDelegate, UIGestureRecognizerDelegate {
    let state = KeyboardState()
    let performance = OSSignposter(subsystem: "com.sihyeon.TelegramSticker.StickerKeyboard", category: "PointsOfInterest")
    private static var recordedProcessLaunch = false
    var displayedCacheGeneration: String?
    var displayedTabsRevision = -1
    var displayedSelectionRevision = -1
    var tabButtons: [String: PackTabButton] = [:]
    var selectedTabIdentifier: String?
    struct PendingLibrary {
        let contents: LibraryContents
        let generation: Int
        let status: String?
        let persistent: Bool
    }
    var pendingLibrary: PendingLibrary?
    /// Independent reasons: finishing a copy must not restart playback that a
    /// memory warning or a hidden keyboard stopped, and the reverse.
    enum PlaybackSuspension { case hidden, memoryWarning, copying }
    var playbackSuspensions: Set<PlaybackSuspension> = []
    var playbackSuspended: Bool { !playbackSuspensions.isEmpty }
    typealias Selection = KeyboardSelection
    var dragSession: PackDragSession?
    var dragDisplayLink: CADisplayLink?
    lazy var dragProxy = PackDragScrollProxy(owner: self)
    let packTabs = UIStackView()
    lazy var packSwipe = UIPanGestureRecognizer(target: self, action: #selector(handlePackSwipe(_:)))
    let tabScroll = PackTabScrollView()
    let toast = UIView()
    var loadTask: Task<Void, Never>?
    var loadGeneration = 0
    var presentationActive = false
    var pagingGeneration = 0
    let images = StickerImages(maximumPixelSize: 160)
    let copier = StickerCopyService()
    let statusLabel = UILabel()
    let emptyLabel = UILabel()
    let nextKeyboardButton = UIButton(type: .system)
    let moreButton = UIButton(type: .system)
    let gridViewport = UIView()
    var pagingPreview = UICollectionView(frame: .zero, collectionViewLayout: StickerGridLayout())
    var visibleSections: [[Sticker]] = []
    var pagingSections: [[Sticker]] = []
    var pagingTarget: Selection?
    var pagingDirection: CGFloat = 0
    var pageAnimator: UIViewPropertyAnimator?
    var settlingSelection: Selection?
    var needsRevealSelectedTab = true
    var lastTabViewportWidth: CGFloat = 0
    var moreWidth: NSLayoutConstraint?
    let outerInset: CGFloat = 4
    var topInset: NSLayoutConstraint?
    let contentStack = UIStackView()
    let selectionPill = PackTabSelectionView()
    var toastVisible = false
    var pendingScrollRestoration = false
    var preparingPresentation = false
    var firstPosterInterval: OSSignpostIntervalState?
    var committingPage = false
    var collectionView = UICollectionView(frame: .zero,
                                                  collectionViewLayout: StickerGridLayout())
    var previousFullAccess: Bool?
    var resetStatusTask: Task<Void, Never>?
    var copyTask: Task<Void, Never>?
    var tabHeight: NSLayoutConstraint?
    var globeHeight: NSLayoutConstraint?
    var keyboardHeight: NSLayoutConstraint?

    override func loadView() {
        recordProcessLaunch()
        beginPresentationPreparation()
        let requestedHeight = preferredKeyboardHeight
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

    private func recordProcessLaunch() {
        // UIKit confines this controller to the main actor. A new controller in
        // an existing extension process must not produce another cold-start sample.
        guard !Self.recordedProcessLaunch else { return }
        Self.recordedProcessLaunch = true
        let loadViewDate = Date()
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let result = mib.withUnsafeMutableBufferPointer { buffer in
            sysctl(buffer.baseAddress, UInt32(buffer.count), &info, &size, nil, 0)
        }
        guard result == 0 else {
            let errorCode = errno
            performance.emitEvent("Launch To loadView Unavailable", "errno=\(errorCode, privacy: .public)")
            return
        }
        guard size == MemoryLayout<kinfo_proc>.stride else {
            performance.emitEvent("Launch To loadView Unavailable", "reason=incompleteProcessInfo")
            return
        }
        let start = info.kp_proc.p_un.__p_starttime
        guard start.tv_sec > 0, (0..<1_000_000).contains(start.tv_usec) else {
            performance.emitEvent("Launch To loadView Unavailable", "reason=invalidStartTime")
            return
        }
        let processStartDate = Date(timeIntervalSince1970:
            TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
        let milliseconds = loadViewDate.timeIntervalSince(processStartDate) * 1_000
        guard milliseconds.isFinite, milliseconds >= 0 else {
            performance.emitEvent("Launch To loadView Unavailable", "reason=invalidElapsedTime")
            return
        }
        // This is process age at first loadView, including any scheduling or
        // prewarming delay; it is not a measurement of dyld work alone. Capture
        // the endpoint before sysctl so querying does not inflate this sample.
        performance.emitEvent("Launch To loadView", "\(milliseconds, privacy: .public) ms")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // A nonzero backing keeps transparent sticker margins interactive in the hosted keyboard.
        view.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.01)
        view.isOpaque = false
        view.clipsToBounds = true
        view.accessibilityIdentifier = "keyboardSurface"
        state.restoreSelection()
        collectionView.backgroundColor = .clear
        collectionView.contentInsetAdjustmentBehavior = .never
        // The keyboard has its own non-overlapping controls, so host scroll-edge blur is inappropriate.
        collectionView.topEdgeEffect.isHidden = true
        collectionView.bottomEdgeEffect.isHidden = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.delaysContentTouches = false
        collectionView.canCancelContentTouches = true
        // The grid only scrolls vertically. Do not let an initial sideways component lock out Y movement.
        collectionView.isDirectionalLockEnabled = false
        collectionView.alwaysBounceHorizontal = false
        collectionView.bouncesHorizontally = false
        collectionView.contentInset.bottom = 0
        collectionView.verticalScrollIndicatorInsets.bottom = 0
        collectionView.accessibilityIdentifier = "stickerGrid"
        collectionView.accessibilityLabel = "스티커"
        collectionView.register(StickerCell.self, forCellWithReuseIdentifier: StickerCell.reuseID)
        packSwipe.maximumNumberOfTouches = 1
        packSwipe.delegate = self
        gridViewport.addGestureRecognizer(packSwipe)
        // A clear horizontal swipe changes tabs; diagonals let UIKit's vertical scrolling start.
        collectionView.panGestureRecognizer.require(toFail: packSwipe)
        emptyLabel.isHidden = true
        styleEmptyLabel(emptyLabel)
        collectionView.backgroundView = emptyLabel

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center
        statusLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        statusLabel.accessibilityIdentifier = "keyboardCopyStatus"

        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "globe")
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        nextKeyboardButton.configuration = configuration
        nextKeyboardButton.accessibilityLabel = "다음 키보드"
        nextKeyboardButton.accessibilityHint = "길게 누르면 키보드 목록을 표시합니다."
        nextKeyboardButton.accessibilityIdentifier = "nextKeyboard"
        // This single system action handles tap and long press. Do not add a second advance action.
        nextKeyboardButton.addTarget(self, action: #selector(handleInputModeList(from:with:)),
                                     for: .allTouchEvents)
        globeHeight = nextKeyboardButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        updateSwitchKey()

        tabScroll.delegate = self
        tabScroll.showsHorizontalScrollIndicator = false
        tabScroll.delaysContentTouches = false
        tabScroll.canCancelContentTouches = true
        tabScroll.contentInsetAdjustmentBehavior = .never
        tabScroll.topEdgeEffect.isHidden = true
        tabScroll.bottomEdgeEffect.isHidden = true
        tabScroll.leftEdgeEffect.isHidden = true
        tabScroll.rightEdgeEffect.isHidden = true
        tabScroll.accessibilityIdentifier = "keyboardPackStrip"
        packTabs.axis = .horizontal
        packTabs.spacing = 2
        packTabs.translatesAutoresizingMaskIntoConstraints = false
        selectionPill.isHidden = true
        tabScroll.addSubview(selectionPill)
        tabScroll.addSubview(packTabs)
        let reorder = UILongPressGestureRecognizer(target: self, action: #selector(handlePackDrag(_:)))
        reorder.minimumPressDuration = 0.35
        reorder.delegate = self
        reorder.cancelsTouchesInView = true
        packTabs.addGestureRecognizer(reorder)
        let tabsHeight = tabScroll.heightAnchor.constraint(equalToConstant: 32)
        tabHeight = tabsHeight
        NSLayoutConstraint.activate([
            packTabs.leadingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.leadingAnchor),
            packTabs.trailingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.trailingAnchor),
            packTabs.topAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.topAnchor),
            packTabs.bottomAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.bottomAnchor),
            packTabs.heightAnchor.constraint(equalTo: tabScroll.frameLayoutGuide.heightAnchor),
            tabsHeight
        ])
        var moreConfiguration = UIButton.Configuration.plain()
        moreConfiguration.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        moreConfiguration.contentInsets = .zero
        moreButton.configuration = moreConfiguration
        moreButton.accessibilityLabel = "키보드 관리"
        moreButton.accessibilityIdentifier = "keyboardManage"
        moreButton.showsMenuAsPrimaryAction = true
        moreWidth = moreButton.widthAnchor.constraint(equalToConstant: 36)
        moreWidth?.isActive = true
        let topBar = UIStackView(arrangedSubviews: [tabScroll, moreButton, nextKeyboardButton])
        topBar.axis = .horizontal
        topBar.spacing = 2
        nextKeyboardButton.setContentHuggingPriority(.required, for: .horizontal)
        gridViewport.clipsToBounds = true
        gridViewport.backgroundColor = .clear
        pagingPreview.backgroundColor = .clear
        pagingPreview.dataSource = self; pagingPreview.delegate = self
        pagingPreview.isUserInteractionEnabled = false; pagingPreview.isAccessibilityElement = false
        pagingPreview.accessibilityElementsHidden = true
        pagingPreview.topEdgeEffect.isHidden = true; pagingPreview.bottomEdgeEffect.isHidden = true
        pagingPreview.showsVerticalScrollIndicator = false
        pagingPreview.contentInsetAdjustmentBehavior = .never
        pagingPreview.contentInset = collectionView.contentInset
        pagingPreview.register(StickerCell.self, forCellWithReuseIdentifier: StickerCell.reuseID)
        pagingPreview.alwaysBounceVertical = true
        pagingPreview.delaysContentTouches = false
        pagingPreview.canCancelContentTouches = true
        pagingPreview.isDirectionalLockEnabled = false
        pagingPreview.alwaysBounceHorizontal = false
        pagingPreview.bouncesHorizontally = false
        pagingPreview.panGestureRecognizer.require(toFail: packSwipe)
        pagingPreview.isHidden = true
        for grid in [collectionView, pagingPreview] {
            grid.translatesAutoresizingMaskIntoConstraints = false
            gridViewport.addSubview(grid)
            NSLayoutConstraint.activate([
                grid.topAnchor.constraint(equalTo: gridViewport.topAnchor), grid.bottomAnchor.constraint(equalTo: gridViewport.bottomAnchor),
                grid.leadingAnchor.constraint(equalTo: gridViewport.leadingAnchor), grid.trailingAnchor.constraint(equalTo: gridViewport.trailingAnchor)
            ])
        }
        let stack = contentStack
        stack.addArrangedSubview(topBar)
        stack.addArrangedSubview(gridViewport)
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

        toast.backgroundColor = .secondarySystemBackground
        toast.layer.cornerRadius = 12
        toast.isHidden = true
        toast.isUserInteractionEnabled = false
        toast.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        toast.addSubview(statusLabel)
        view.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: collectionView.bottomAnchor, constant: -8),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: collectionView.leadingAnchor, constant: 8),
            toast.trailingAnchor.constraint(lessThanOrEqualTo: collectionView.trailingAnchor, constant: -8),
            statusLabel.leadingAnchor.constraint(equalTo: toast.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: toast.trailingAnchor, constant: -12),
            statusLabel.topAnchor.constraint(equalTo: toast.topAnchor, constant: 8),
            statusLabel.bottomAnchor.constraint(equalTo: toast.bottomAnchor, constant: -8)
        ])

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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        beginPresentationPreparation()
        state.applyAppResetIfNeeded()
        presentationActive = true
        loadGeneration += 1
        loadTask?.cancel()
        loadTask = nil
        pendingLibrary = nil
        cancelPendingCopy()
        // Restore the selected library before presentation; subsequent disk
        // changes arrive asynchronously without replacing unchanged content.
        // A retained controller may be older than another controller in this process.
        UIView.performWithoutAnimation {
            cancelPaging()
            needsRevealSelectedTab = true
            updateContentMetrics()
            let preferencesChanged = state.reloadPreferences()
            let libraryChanged = restoreInitialLibrary()
            if !libraryChanged {
                if preferencesChanged { state.restorePackOrder() }
                if preferencesChanged { applySelection() }
            }
            pendingScrollRestoration = true
            refreshPermission(resetStatus: true)
            collectionView.visibleCells.forEach { $0.isHighlighted = false }
            packTabs.arrangedSubviews.compactMap { $0 as? UIButton }.forEach { $0.isHighlighted = false }
            view.layoutIfNeeded()
            collectionView.layoutIfNeeded()
            restoreScrollPositionIfNeeded()
            revealSelectedTabIfNeeded()
            prepareFirstPresentationPosters()
            prepareVisibleTabPosters()
        }
        playbackSuspensions.removeAll()
        updatePlaybackState()
        reloadLibrary()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        prepareFirstPresentationPosters()
        preparingPresentation = false
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if keyboardHeight?.constant != preferredKeyboardHeight {
            updateContentMetrics()
        }
        updateSwitchKey()
        refreshPermission()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        restoreScrollPositionIfNeeded()
        revealSelectedTabIfNeeded()
        // A swipe, its settling animation or a dragged tab positions the highlight itself.
        if pagingTarget == nil, pageAnimator == nil, dragSession == nil { placeSelectionPill() }
        if presentationActive { prepareFirstPresentationPosters() }
        prepareVisibleTabPosters()
    }

    func restoreScrollPositionIfNeeded() {
        guard pendingScrollRestoration, collectionView.bounds.height > 0, collectionView.bounds.width > 0 else { return }
        guard state.libraryRevision != nil else { return }
        pendingScrollRestoration = false
        collectionView.layoutIfNeeded()
        let maximum = max(0, collectionView.contentSize.height - collectionView.bounds.height)
        collectionView.setContentOffset(CGPoint(x: 0, y: min(CGFloat(state.scrollOffset(for: state.selection)), maximum)), animated: false)
        // Realize the restored viewport before choosing which posters to prepare.
        collectionView.layoutIfNeeded()
    }

    func revealSelectedTabIfNeeded() {
        guard tabScroll.bounds.width > 0 else { return }
        if tabScroll.bounds.width != lastTabViewportWidth {
            lastTabViewportWidth = tabScroll.bounds.width
            needsRevealSelectedTab = true
        }
        guard needsRevealSelectedTab, selectedTabFrame != nil else { return }
        needsRevealSelectedTab = false
        revealSelectedTab()
    }

    /// Call inside an animation block to scroll the strip along with the highlight.
    func revealSelectedTab() {
        guard let rect = selectedTabFrame else { return }
        let minimum = tabScroll.contentOffset.x + 4
        let maximum = tabScroll.contentOffset.x + tabScroll.bounds.width - 4
        if rect.minX < minimum || rect.maxX > maximum {
            let offset = max(0, min(tabScroll.contentSize.width - tabScroll.bounds.width,
                                   rect.midX - tabScroll.bounds.width / 2))
            tabScroll.contentOffset = CGPoint(x: offset, y: 0)
        }
    }

    func updateSwitchKey() {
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

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        finishPackDrag(commit: false)
        cancelPaging()
        collectionView.collectionViewLayout.invalidateLayout()
        pagingPreview.collectionViewLayout.invalidateLayout()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        preparingPresentation = false
        finishFirstPosterMeasurement(outcome: "disappearedBeforePoster")
        presentationActive = false
        pendingLibrary = nil
        cancelPaging()
        if state.libraryRevision != nil, !pendingScrollRestoration { state.saveScrollOffset(Double(collectionView.contentOffset.y)) }
        for button in tabButtons.values { button.posterTask?.cancel(); button.posterTask = nil }
        loadGeneration += 1
        playbackSuspensions.insert(.hidden)
        updatePlaybackState()
        cancelPendingCopy()
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        tabScroll.setContentOffset(tabScroll.contentOffset, animated: false)
        cancelPaging()
        resetStatusTask?.cancel()
        loadTask?.cancel()
        finishPackDrag(commit: false)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        images.removeAll()
        playbackSuspensions.insert(.memoryWarning)
        updatePlaybackState()
        Task { await GIFFrameDecoder.shared.clear(); await StickerThumbnailDecoder.shared.clear() }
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

    var preferredKeyboardHeight: CGFloat {
        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let geometry = screenGeometry
        // The system keyboard drops its suggestion bar only when a field turns off both.
        let proxy = textDocumentProxy
        let suggestions = proxy.autocorrectionType != .no || proxy.spellCheckingType != .no
        let height = SystemKeyboardHeight.requested(screen: geometry.size, landscape: geometry.landscape,
                                                    pad: geometry.pad, suggestions: suggestions)
        return accessible ? max(380, height) : height
    }

    func updateContentMetrics() {
        if keyboardHeight?.constant != preferredKeyboardHeight {
            keyboardHeight?.constant = preferredKeyboardHeight
        }
        // In portrait, iOS already leaves 17 pt above an iPhone extension and clips anything
        // drawn there. Do not add to it.
        let geometry = screenGeometry
        topInset?.constant = geometry.pad || geometry.landscape ? outerInset : 0
        images.setMaximumPixelSize(traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 256 : 160)
        updateSwitchKey()
        collectionView.collectionViewLayout.invalidateLayout()
        pagingPreview.collectionViewLayout.invalidateLayout()
    }
}
