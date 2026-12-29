import AppKit
import PDFKit
import Combine
import UniformTypeIdentifiers

private extension NSToolbarItem.Identifier {
    static let sidebarToggle = NSToolbarItem.Identifier("pencilink.v4.sidebarToggle")
    static let undoRedo = NSToolbarItem.Identifier("pencilink.v5.undoRedo")
    static let bookmark = NSToolbarItem.Identifier("pencilink.v4.bookmark")
    static let toolMode = NSToolbarItem.Identifier("pencilink.v4.toolMode")
    static let pageIndicator = NSToolbarItem.Identifier("pencilink.v4.pageIndicator")
    static let zoomControls = NSToolbarItem.Identifier("pencilink.v4.zoomControls")
    static let paperMode = NSToolbarItem.Identifier("pencilink.v5.paperMode")
    static let splitView = NSToolbarItem.Identifier("pencilink.v6.splitView")
    static let syncStatus = NSToolbarItem.Identifier("pencilink.v4.syncStatus")
    static let diagnostics = NSToolbarItem.Identifier("pencilink.v4.diagnostics")
}

enum MacWorkspaceUndoAction {
    case strokes(entries: [(pageKey: String, added: [InkStroke], removed: [InkStroke])])
    case texts(pageKey: String, added: [InkTextBox], removed: [InkTextBox])
    case tapes(pageKey: String, added: [StudyTapeItem], removed: [StudyTapeItem])
    case images(pageKey: String, added: [InkImageItem], removed: [InkImageItem])
    case links(pageKey: String, added: [PageDeepLink], removed: [PageDeepLink])
}

/// Lightweight per-tab state retained in memory while a background tab's `IOSurface` buffers are hibernated (0 MB VRAM, 0% CPU).
@MainActor
final class MacTabSession {
    var id: String
    let isLibrary: Bool
    var title: String
    var pdfURL: URL?
    var relativePath: String

    var inkDoc: InkDocument
    var walBaselineDoc: InkDocument? = nil
    var hasUncompactedWAL: Bool = false
    var virtualResult: MacVirtualPDFResult?
    var cachedSlots: [PageSlot] = []
    var cachedIsHobonichi: Bool = false
    var isInitialInkLoaded: Bool = false
    var pendingSaveAfterLoad: Bool = false
    var pendingSavedPageRestore: Int? = nil

    var savedPageIndex: Int = 0
    var savedScrollX: CGFloat = 0
    var savedScrollY: CGFloat = 0
    var savedScaleFactor: CGFloat = 1.0
    var savedAutoScales: Bool = true
    var savedTwoUp: Bool = false

    var undoStack: [MacWorkspaceUndoAction] = []
    var redoStack: [MacWorkspaceUndoAction] = []
    var isDirty: Bool = false
    var lastDriveCheckAt: Date? = nil

    var lastPageStorageKey: String {
        guard let url = pdfURL else { return "" }
        return "pencilink.lastpage." + url.lastPathComponent
    }

    init(id: String, isLibrary: Bool, title: String, pdfURL: URL? = nil, relativePath: String = "") {
        self.id = id
        self.isLibrary = isLibrary
        self.title = title
        self.pdfURL = pdfURL
        self.relativePath = relativePath
        self.inkDoc = InkDocument.empty(name: relativePath)
    }
}

/// Single-window unified macOS Workspace hosting:
/// - **Tab 0 (Pinned):** `MacLibraryViewController` (Vault browser, folders, search, cover thumbnails)
/// - **Tabs 1…N (In-App):** PDF Reader tabs sharing one `MacZeroScrollCanvasView` + `MacIOSurfacePool`
/// - **Zero-Cost Background Tab Hibernation:** Switching tabs detaches & recycles 100% of `IOSurface`s immediately
///   (0.0% CPU, 0 wakeups/s, 0 MB active `IOSurface` VRAM for every background tab).
/// Appearance-aware opaque tab strip container (0% live blur overhead, updates immediately on Dark/Light toggle).
private final class MacTabStripContainerView: NSView {
    let syncProgressLayer = CALayer()
    private var currentFraction: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        syncProgressLayer.backgroundColor = DesignTokens.nsAccent.cgColor
        syncProgressLayer.anchorPoint = .zero
        syncProgressLayer.zPosition = 50
        syncProgressLayer.isHidden = true
        layer?.addSublayer(syncProgressLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateProgressFrame(animated: false)
    }

    func setSyncProgress(active: Bool, fraction: Double) {
        if !active {
            currentFraction = 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            syncProgressLayer.isHidden = true
            syncProgressLayer.frame = CGRect(x: 0, y: 0, width: 0, height: 2.5)
            CATransaction.commit()
            return
        }
        let target: CGFloat = fraction < 0 ? 0.25 : max(0.04, min(1.0, CGFloat(fraction)))
        currentFraction = target
        if syncProgressLayer.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            syncProgressLayer.isHidden = false
            syncProgressLayer.backgroundColor = DesignTokens.nsAccent.cgColor
            syncProgressLayer.frame = CGRect(x: 0, y: 0, width: bounds.width * target, height: 2.5)
            CATransaction.commit()
        } else {
            updateProgressFrame(animated: true)
        }
    }

    private func updateProgressFrame(animated: Bool) {
        guard !syncProgressLayer.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        syncProgressLayer.frame = CGRect(x: 0, y: 0, width: (bounds.width * currentFraction).rounded(), height: 2.5)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = DesignTokens.nsTabTrack.cgColor
        syncProgressLayer.backgroundColor = DesignTokens.nsAccent.cgColor
    }
}

/// Tactile hover-aware Studio Craft tab pill (100% pure AppKit CALayer, zero idle timers).
private final class MacTabPillView: NSView {
    let isActiveTab: Bool
    private let accentUnderline = NSView()
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(isActive: Bool) {
        self.isActiveTab = isActive
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = isActive ? 0.9 : 0.6

        accentUnderline.translatesAutoresizingMaskIntoConstraints = false
        accentUnderline.wantsLayer = true
        accentUnderline.layer?.cornerRadius = 1.0
        accentUnderline.layer?.backgroundColor = DesignTokens.nsAccent.cgColor
        accentUnderline.isHidden = !isActive
        addSubview(accentUnderline)
        NSLayoutConstraint.activate([
            accentUnderline.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            accentUnderline.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            accentUnderline.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            accentUnderline.heightAnchor.constraint(equalToConstant: 2)
        ])
        refreshColors(animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isActiveTab else { return }
        isHovered = true
        refreshColors(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        guard !isActiveTab else { return }
        isHovered = false
        refreshColors(animated: true)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors(animated: false)
    }

    private func refreshColors(animated: Bool) {
        let bg: CGColor
        let border: CGColor
        if isActiveTab {
            bg = DesignTokens.nsChromePrimary.cgColor
            border = DesignTokens.nsElevatedBorder.cgColor
        } else if isHovered {
            bg = DesignTokens.nsControlFill.cgColor
            border = DesignTokens.nsHairline.cgColor
        } else {
            bg = NSColor.clear.cgColor
            border = NSColor.clear.cgColor
        }
        let apply = {
            self.layer?.backgroundColor = bg
            self.layer?.borderColor = border
            self.accentUnderline.layer?.backgroundColor = DesignTokens.nsAccent.cgColor
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                apply()
            }
        } else {
            apply()
        }
    }
}

private final class MacTabCloseButton: NSButton {
    private var hoverArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureStyle()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureStyle()
    }

    convenience init(image: NSImage, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.image = image
        self.target = target
        self.action = action
    }

    private func configureStyle() {
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7.5
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = hoverArea { removeTrackingArea(a) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = DesignTokens.nsControlFill.cgColor
        contentTintColor = .labelColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
        contentTintColor = .secondaryLabelColor
    }
}

@MainActor
final class MacWorkspaceWindowController: NSWindowController,
    NSWindowDelegate, NSToolbarDelegate,
    MacZeroScrollCanvasDelegate, MacSidebarDelegate {

    let vault: VaultManager
    let syncManager: DriveSyncManager
    var onRequestOpenSyncSettings: (() -> Void)?
    var onRequestOpenDiagnostics: (() -> Void)?

    private var tabs: [MacTabSession] = []
    private let maxOpenPDFTabs = 12
    private var activeTabID: String = "library"

    // Layout chrome
    private let rootView = NSView()
    private let tabStripContainer = MacTabStripContainerView()
    private let tabScroll = NSScrollView()
    private let tabStack = NSStackView()
    private let contentHost = NSView()
    private let commandPaletteView = MacCommandPaletteView()

    // Pinned Library tab VC
    private let libraryVC: MacLibraryViewController

    // Reusable Reader Workspace (Sidebar + Hobonichi Ribbon + Options Bar + Zero-Scroll Canvas)
    private let readerSplitVC = NSSplitViewController()
    private let sidebarVC = MacSidebarViewController()
    private let hobonichiRibbonBar = MacHobonichiRibbonBar()
    private var hobonichiRibbonHeightConstraint: NSLayoutConstraint?
    private let pinnedPagesBar = NSView()
    private let pinnedPagesStack = NSStackView()
    private var pinnedPagesHeightConstraint: NSLayoutConstraint?
    private var lastNonNotesPageIndex: Int = 0
    private var activeLayerID: String = StudyToolsEngine.defaultLayerID
    private var activeTapeStartPt: CGPoint? = nil
    private var activeTapeCurrentPt: CGPoint? = nil
    private weak var activeTapeOverlay: MacPageOverlayView? = nil
    private var activeTapePageIndex: Int? = nil
    private let excerptCardView = MacExcerptCardView()
    private var overviewSheet: MacPageOverviewSheet?
    private var jumpBackStack = JumpBackStack()
    private let jumpBackBtn = NSButton()
    private let imageActionBar = NSStackView()
    private let imageCropBtn = NSButton()
    private let imageResetCropBtn = NSButton()
    private var selectedImageID: String? = nil
    private var selectedImagePageKey: String? = nil
    private var selectedImagePageIndex: Int? = nil
    private var isCroppingImage: Bool = false
    private var activeImageDragMode: String? = nil
    private var activeImageDragStartPt: CGPoint = .zero
    private var activeImageOriginal: InkImageItem? = nil
    private var activeLasso: LassoSelection? = nil
    private weak var activeLassoOverlay: MacPageOverlayView? = nil
    private var lassoClipboard: LassoClipboard? = nil
    private var activeLassoHandleCorner: String? = nil
    private var shapeHoldTimer: DispatchSourceTimer? = nil
    private var shapeHoldAnchorPt: CGPoint = .zero
    private var snappedShape: DetectedShape? = nil
    // Lazy In-App Split View (strictly nil / 0 MB VRAM / 0% CPU when closed!)
    private var splitState = SplitViewState()
    private var primaryTrailingConstraint: NSLayoutConstraint?
    private var secondaryLeadingConstraint: NSLayoutConstraint?
    private let splitDividerView = MacSplitDividerView()
    private let secondaryPaneContainer = NSView()
    private let secondaryHeaderView = MacSplitPaneHeaderView()
    private var secondaryCanvasView: MacZeroScrollCanvasView? = nil
    private var secondarySession: MacTabSession? = nil
    private var secondaryOwnsSession: Bool = false
    private var secondaryDelegateProxy: MacSecondarySplitCanvasDelegateProxy? = nil
    private let splitToggleButton = NSButton()
    var isSplitViewOpenForTesting: Bool { secondaryCanvasView != nil }
    var splitRatioForTesting: Double { splitState.ratio }
    private let optionsBar = MacToolOptionsBar()
    private var optionsBarHeightConstraint: NSLayoutConstraint?
    private var isTabStripAutoHidden: Bool = false
    let canvasView = MacZeroScrollCanvasView()

    // Toolbar controls
    private let sidebarToggleBtn = NSButton()
    private let undoRedoSegment = NSSegmentedControl()
    private let modeSegment = NSSegmentedControl()
    private let bookmarkButton = NSButton()
    private let pageField = NSTextField()
    private let zoomSegment = NSSegmentedControl()
    private let paperModeButton = NSButton()
    private let syncButton = NSButton(title: "", target: nil, action: nil)

    // Static cached SF Symbols (ZERO per-scroll NSImage lookups!)
    private static let iconBookmark = NSImage(systemSymbolName: "bookmark", accessibilityDescription: "Bookmark")
    private static let iconBookmarkFilled = NSImage(systemSymbolName: "bookmark.fill", accessibilityDescription: "Bookmarked")
    private static let iconSyncOK = NSImage(systemSymbolName: "checkmark.icloud", accessibilityDescription: "Synced")
    private static let iconSyncing = NSImage(systemSymbolName: "arrow.triangle.2.circlepath.icloud", accessibilityDescription: "Syncing")
    private static let iconSyncError = NSImage(systemSymbolName: "exclamationmark.icloud", accessibilityDescription: "Sync Error")
    private static let iconSyncOff = NSImage(systemSymbolName: "icloud.slash", accessibilityDescription: "Disconnected")

    // Active-tab interaction & timer state (0 timers at idle!)
    private var activeHighlightSlot: PageSlot?
    private var activeHighlightOverlay: MacPageOverlayView?
    private var activeHighlightStart: CGPoint?
    private var activeHighlightPoints: [InkPoint] = []
    private var activePenSlot: PageSlot?
    private var activePenOverlay: MacPageOverlayView?
    private var activePenStart: CGPoint?
    private var activePenSmoother: OneEuroSmoother?
    private var activePenLastRaw: InkPoint?
    private var activePenVelPressure: CGFloat = 0.62
    private var activePenPoints: [InkPoint] = []
    private var activeErasePageKey: String?
    private var activeEraseOriginals: [InkStroke] = []
    private var activeErasePieces: [String: InkStroke] = [:]
    private var activeEraseLastPt: CGPoint?
    private var activeTextEditor: MacInlineTextBoxView?

    private var saveWorkItem: DispatchWorkItem?
    private var compactWorkItem: DispatchWorkItem?
    private let saveQueue = DispatchQueue(label: "com.pencilink.mac.save", qos: .utility)
    private var idleCheckTimer: DispatchSourceTimer?
    private var occlusionTrimTimer: DispatchSourceTimer?
    private var lastResignedAt: Date?
    private var lastDisplayedPage: Int = -1
    private var lastDisplayedTotal: Int = -1
    private var lastDisplayedBookmarked: Bool? = nil
    private var lastSyncVisualState: SyncVisualState? = nil
    private var cancellables = Set<AnyCancellable>()

    var activeReaderSession: MacTabSession? {
        tabs.first(where: { $0.id == activeTabID && !$0.isLibrary })
    }

    var canUndoDocument: Bool { !(activeReaderSession?.undoStack.isEmpty ?? true) }
    var canRedoDocument: Bool { !(activeReaderSession?.redoStack.isEmpty ?? true) }
    var hasTextSelection: Bool {
        guard activeReaderSession != nil, let s = canvasView.currentSelection?.string else { return false }
        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var openTabCount: Int { tabs.count }

    init(vault: VaultManager, syncManager: DriveSyncManager) {
        self.vault = vault
        self.syncManager = syncManager
        self.libraryVC = MacLibraryViewController(vault: vault, syncManager: syncManager)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Pencil Ink"
        win.minSize = NSSize(width: 760, height: 520)
        win.tabbingMode = .disallowed
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        win.delegate = self

        tabs = [MacTabSession(id: "library", isLibrary: true, title: "Library")]

        setupToolbar()
        setupWorkspaceHierarchy()
        setupObservers()
        wireLibraryCallbacks()
        switchToTab(id: "library")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        saveWorkItem?.cancel()
        compactWorkItem?.cancel()
        idleCheckTimer?.cancel()
        occlusionTrimTimer?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Toolbar & Single-Window Layout

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("PencilInkMacWorkspaceToolbarV4"))
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbar = toolbar
        // Opaque non-overlapping expanded toolbar (ZERO macOS 26 scroll-edge Liquid Glass blur!)
        window?.toolbarStyle = .expanded
    }

    private func setupWorkspaceHierarchy() {
        guard let contentView = window?.contentView else { return }

        rootView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rootView)

        // In-app Tab Strip (Pinned Library + Open PDF Tabs)
        tabStripContainer.translatesAutoresizingMaskIntoConstraints = false
        tabStripContainer.wantsLayer = true
        tabStripContainer.layer?.backgroundColor = DesignTokens.nsTabTrack.cgColor

        let tabBottomLine = NSBox()
        tabBottomLine.boxType = .separator
        tabBottomLine.translatesAutoresizingMaskIntoConstraints = false

        tabStack.orientation = .horizontal
        tabStack.alignment = .centerY
        tabStack.spacing = 4
        tabStack.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        tabStack.translatesAutoresizingMaskIntoConstraints = false

        tabScroll.translatesAutoresizingMaskIntoConstraints = false
        tabScroll.drawsBackground = false
        tabScroll.borderType = .noBorder
        tabScroll.hasHorizontalScroller = false
        tabScroll.hasVerticalScroller = false
        tabScroll.documentView = tabStack

        tabStripContainer.addSubview(tabScroll)
        tabStripContainer.addSubview(tabBottomLine)

        contentHost.translatesAutoresizingMaskIntoConstraints = false

        rootView.wantsLayer = true
        rootView.layer?.masksToBounds = true
        // Mount contentHost full-bleed underneath tabStripContainer so auto-hiding the tab bar
        // uses a pure GPU CALayer slide with ZERO canvas resize or relayout!
        rootView.addSubview(contentHost)
        rootView.addSubview(tabStripContainer)
        tabStripContainer.layer?.zPosition = 200
        commandPaletteView.translatesAutoresizingMaskIntoConstraints = false
        commandPaletteView.onSelectTarget = { [weak self] target in
            self?.executeCommandPaletteTarget(target)
        }
        commandPaletteView.onDismiss = { [weak self] in
            self?.restoreFocusAfterPaletteDismiss()
        }
        rootView.addSubview(commandPaletteView)
        commandPaletteView.layer?.zPosition = 400

        NSLayoutConstraint.activate([
            rootView.topAnchor.constraint(equalTo: contentView.topAnchor),
            rootView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            rootView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rootView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            commandPaletteView.topAnchor.constraint(equalTo: rootView.topAnchor),
            commandPaletteView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            commandPaletteView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            commandPaletteView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            contentHost.topAnchor.constraint(equalTo: rootView.topAnchor),
            contentHost.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentHost.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            tabStripContainer.topAnchor.constraint(equalTo: rootView.topAnchor),
            tabStripContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            tabStripContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            tabStripContainer.heightAnchor.constraint(equalToConstant: 38),

            tabScroll.topAnchor.constraint(equalTo: tabStripContainer.topAnchor),
            tabScroll.leadingAnchor.constraint(equalTo: tabStripContainer.leadingAnchor),
            tabScroll.trailingAnchor.constraint(equalTo: tabStripContainer.trailingAnchor),
            tabScroll.bottomAnchor.constraint(equalTo: tabBottomLine.topAnchor),

            tabBottomLine.leadingAnchor.constraint(equalTo: tabStripContainer.leadingAnchor),
            tabBottomLine.trailingAnchor.constraint(equalTo: tabStripContainer.trailingAnchor),
            tabBottomLine.bottomAnchor.constraint(equalTo: tabStripContainer.bottomAnchor)
        ])

        // Build Reusable Reader Split View (Sidebar + Options Bar + MacZeroScrollCanvasView)
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 220
        sidebarItem.maximumThickness = 360
        sidebarItem.canCollapse = true
        sidebarItem.isCollapsed = true
        sidebarVC.delegate = self

        let canvasHostVC = NSViewController()
        let canvasHostView = NSView(frame: NSRect(x: 0, y: 0, width: 920, height: 740))

        hobonichiRibbonBar.translatesAutoresizingMaskIntoConstraints = false
        hobonichiRibbonBar.isHidden = true
        hobonichiRibbonBar.onJumpIndex = { [weak self] in self?.jumpToHobonichiIndex() }
        hobonichiRibbonBar.onJumpThisWeek = { [weak self] in self?.jumpToTodayJournalAction() }
        hobonichiRibbonBar.onToggleNotes = { [weak self] in self?.toggleHobonichiNotes() }
        hobonichiRibbonBar.onNamePage = { [weak self] in self?.nameCurrentPageAction() }
        hobonichiRibbonBar.onExpandWeeks = { [weak self] count in self?.expandHobonichiWeeks(count) }
        hobonichiRibbonBar.onAddBackNotes = { [weak self] in self?.addHobonichiBackNotes() }

        pinnedPagesBar.translatesAutoresizingMaskIntoConstraints = false
        pinnedPagesBar.wantsLayer = true
        pinnedPagesBar.layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor
        pinnedPagesBar.isHidden = true
        pinnedPagesStack.orientation = .horizontal
        pinnedPagesStack.spacing = 6
        pinnedPagesStack.alignment = .centerY
        pinnedPagesStack.translatesAutoresizingMaskIntoConstraints = false
        pinnedPagesBar.addSubview(pinnedPagesStack)

        optionsBar.translatesAutoresizingMaskIntoConstraints = false
        optionsBar.isHidden = true
        optionsBar.alphaValue = 0.0
        optionsBar.onStyleChanged = { [weak self] in self?.updateActiveTextBoxStyle() }
        optionsBar.onDuplicateTextBox = { [weak self] in self?.duplicateActiveTextBox() }
        optionsBar.onDeleteTextBox = { [weak self] in self?.deleteActiveTextBox() }
        optionsBar.onCommitTextBox = { [weak self] in self?.commitActiveTextBox() }
        optionsBar.onApplyPreset = { [weak self] preset in
            guard let self else { return }
            let nextMode = MacPreferences.shared.applyPreset(preset)
            self.setToolMode(nextMode)
        }
        optionsBar.onSavePreset = { [weak self] idx in
            guard let self else { return }
            MacPreferences.shared.saveCurrentToolToPreset(at: idx, mode: self.canvasView.toolMode)
            self.optionsBar.syncFromPreferences()
        }
        optionsBar.onOpenLayers = { [weak self] in self?.presentLayersMenu() }
        optionsBar.onRevealAllTape = { [weak self] in self?.setAllTapeOnCurrentPage(revealed: true) }
        optionsBar.onCoverAllTape = { [weak self] in self?.setAllTapeOnCurrentPage(revealed: false) }
        optionsBar.onLassoRecolor = { [weak self] hex in self?.recolorLassoSelection(hex: hex) }
        optionsBar.onLassoCopy = { [weak self] in self?.copyLassoSelection() }
        optionsBar.onLassoPaste = { [weak self] in self?.pasteLassoSelection() }
        optionsBar.onLassoDelete = { [weak self] in self?.deleteLassoSelection() }
        optionsBar.onLassoClear = { [weak self] in self?.clearLassoSelection() }

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.topChromeInset = 38
        canvasView.canvasDelegate = self
        canvasHostView.addSubview(canvasView)

        // Lazy secondary Split View container + opaque draggable 1px divider (hidden when closed)
        splitDividerView.translatesAutoresizingMaskIntoConstraints = false
        splitDividerView.isHidden = true
        splitDividerView.onDragRatio = { [weak self] ratio in
            self?.applySplitRatio(ratio)
        }
        splitDividerView.onDoubleClick = { [weak self] in
            self?.applySplitRatio(SplitViewMath.resetRatio())
        }
        canvasHostView.addSubview(splitDividerView)

        secondaryPaneContainer.translatesAutoresizingMaskIntoConstraints = false
        secondaryPaneContainer.wantsLayer = true
        secondaryPaneContainer.layer?.backgroundColor = DesignTokens.nsCanvasBackdrop.cgColor
        secondaryPaneContainer.isHidden = true
        secondaryHeaderView.onRequestSwitchMenu = { [weak self] anchor in
            self?.presentSplitSwitchMenu(relativeTo: anchor)
        }
        secondaryHeaderView.onSwap = { [weak self] in
            self?.swapSplitPanesAction()
        }
        secondaryHeaderView.onClose = { [weak self] in
            self?.closeSplitView()
        }
        secondaryPaneContainer.addSubview(secondaryHeaderView)
        canvasHostView.addSubview(secondaryPaneContainer)
        // Ensure ribbon, pinned bar & optionsBar render above canvasView (below the 38pt tab strip)
        canvasHostView.addSubview(hobonichiRibbonBar)
        canvasHostView.addSubview(pinnedPagesBar)
        canvasHostView.addSubview(optionsBar)

        // Opaque Jump-Back pill (shown only after following a deep link)
        jumpBackBtn.translatesAutoresizingMaskIntoConstraints = false
        jumpBackBtn.bezelStyle = .rounded
        jumpBackBtn.isBordered = false
        jumpBackBtn.wantsLayer = true
        jumpBackBtn.layer?.backgroundColor = DesignTokens.nsAccent.cgColor
        jumpBackBtn.layer?.cornerRadius = 13
        jumpBackBtn.contentTintColor = .white
        jumpBackBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        jumpBackBtn.isHidden = true
        jumpBackBtn.target = self
        jumpBackBtn.action = #selector(jumpBackButtonClicked)
        canvasHostView.addSubview(jumpBackBtn)

        // Opaque Image Selection action strip (Crop / Reset Crop / Delete / Done)
        imageActionBar.orientation = .horizontal
        imageActionBar.spacing = 6
        imageActionBar.alignment = .centerY
        imageActionBar.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        imageActionBar.translatesAutoresizingMaskIntoConstraints = false
        imageActionBar.wantsLayer = true
        imageActionBar.layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor
        imageActionBar.layer?.cornerRadius = DesignTokens.radiusCard
        imageActionBar.layer?.borderWidth = 1.0
        imageActionBar.layer?.borderColor = DesignTokens.nsElevatedBorder.cgColor
        imageActionBar.isHidden = true
        imageCropBtn.title = "Crop"
        imageCropBtn.bezelStyle = .rounded; imageCropBtn.controlSize = .small
        imageCropBtn.target = self; imageCropBtn.action = #selector(toggleImageCropClicked)
        imageResetCropBtn.title = "Reset Crop"
        imageResetCropBtn.bezelStyle = .rounded; imageResetCropBtn.controlSize = .small
        imageResetCropBtn.target = self; imageResetCropBtn.action = #selector(resetImageCropClicked)
        let imgDelBtn = NSButton(title: "Delete", target: self, action: #selector(deleteSelectedImageClicked))
        imgDelBtn.bezelStyle = .rounded; imgDelBtn.controlSize = .small; imgDelBtn.contentTintColor = .systemRed
        let imgDoneBtn = NSButton(title: "Done", target: self, action: #selector(clearImageSelectionClicked))
        imgDoneBtn.bezelStyle = .rounded; imgDoneBtn.controlSize = .small
        imageActionBar.addArrangedSubview(imageCropBtn)
        imageActionBar.addArrangedSubview(imageResetCropBtn)
        imageActionBar.addArrangedSubview(imgDelBtn)
        imageActionBar.addArrangedSubview(imgDoneBtn)
        canvasHostView.addSubview(imageActionBar)

        // Opaque Draggable Corner Excerpt Card
        excerptCardView.onJumpToSource = { [weak self] pageIdx in
            guard let self, let res = self.activeReaderSession?.virtualResult, !res.slots.isEmpty else { return }
            let clamped = max(0, min(res.slots.count - 1, pageIdx))
            self.canvasView.goToPage(at: clamped, triggerSettle: true)
            self.updatePageIndicatorAndBookmarkUI()
        }
        canvasHostView.addSubview(excerptCardView)
        let exTrail = excerptCardView.trailingAnchor.constraint(equalTo: canvasHostView.trailingAnchor, constant: -18)
        let exBot = excerptCardView.bottomAnchor.constraint(equalTo: canvasHostView.bottomAnchor, constant: -18)
        excerptCardView.trailingConstraint = exTrail
        excerptCardView.bottomConstraint = exBot

        let ribbonH = hobonichiRibbonBar.heightAnchor.constraint(equalToConstant: 0)
        hobonichiRibbonHeightConstraint = ribbonH
        let pinH = pinnedPagesBar.heightAnchor.constraint(equalToConstant: 0)
        pinnedPagesHeightConstraint = pinH
        let barH = optionsBar.heightAnchor.constraint(equalToConstant: 0)
        optionsBarHeightConstraint = barH
        let pTrail = canvasView.trailingAnchor.constraint(equalTo: canvasHostView.trailingAnchor)
        primaryTrailingConstraint = pTrail
        let sLead = splitDividerView.leadingAnchor.constraint(equalTo: canvasView.trailingAnchor)
        secondaryLeadingConstraint = sLead

        NSLayoutConstraint.activate([
            canvasView.topAnchor.constraint(equalTo: canvasHostView.topAnchor),
            canvasView.leadingAnchor.constraint(equalTo: canvasHostView.leadingAnchor),
            pTrail,
            canvasView.bottomAnchor.constraint(equalTo: canvasHostView.bottomAnchor),

            sLead,
            splitDividerView.topAnchor.constraint(equalTo: canvasHostView.topAnchor, constant: 38),
            splitDividerView.bottomAnchor.constraint(equalTo: canvasHostView.bottomAnchor),
            splitDividerView.widthAnchor.constraint(equalToConstant: 6),

            secondaryPaneContainer.topAnchor.constraint(equalTo: canvasHostView.topAnchor, constant: 38),
            secondaryPaneContainer.leadingAnchor.constraint(equalTo: splitDividerView.trailingAnchor),
            secondaryPaneContainer.trailingAnchor.constraint(equalTo: canvasHostView.trailingAnchor),
            secondaryPaneContainer.bottomAnchor.constraint(equalTo: canvasHostView.bottomAnchor),

            secondaryHeaderView.topAnchor.constraint(equalTo: secondaryPaneContainer.topAnchor),
            secondaryHeaderView.leadingAnchor.constraint(equalTo: secondaryPaneContainer.leadingAnchor),
            secondaryHeaderView.trailingAnchor.constraint(equalTo: secondaryPaneContainer.trailingAnchor),

            hobonichiRibbonBar.topAnchor.constraint(equalTo: canvasHostView.topAnchor, constant: 38),
            hobonichiRibbonBar.leadingAnchor.constraint(equalTo: canvasHostView.leadingAnchor),
            hobonichiRibbonBar.trailingAnchor.constraint(equalTo: canvasView.trailingAnchor),
            ribbonH,

            pinnedPagesBar.topAnchor.constraint(equalTo: hobonichiRibbonBar.bottomAnchor),
            pinnedPagesBar.leadingAnchor.constraint(equalTo: canvasHostView.leadingAnchor),
            pinnedPagesBar.trailingAnchor.constraint(equalTo: canvasView.trailingAnchor),
            pinH,

            pinnedPagesStack.leadingAnchor.constraint(equalTo: pinnedPagesBar.leadingAnchor, constant: 12),
            pinnedPagesStack.trailingAnchor.constraint(lessThanOrEqualTo: pinnedPagesBar.trailingAnchor, constant: -12),
            pinnedPagesStack.centerYAnchor.constraint(equalTo: pinnedPagesBar.centerYAnchor),

            optionsBar.topAnchor.constraint(equalTo: pinnedPagesBar.bottomAnchor),
            optionsBar.leadingAnchor.constraint(equalTo: canvasHostView.leadingAnchor),
            optionsBar.trailingAnchor.constraint(equalTo: canvasView.trailingAnchor),
            barH,

            jumpBackBtn.topAnchor.constraint(equalTo: optionsBar.bottomAnchor, constant: 10),
            jumpBackBtn.leadingAnchor.constraint(equalTo: canvasHostView.leadingAnchor, constant: 14),
            jumpBackBtn.heightAnchor.constraint(equalToConstant: 26),

            imageActionBar.bottomAnchor.constraint(equalTo: canvasHostView.bottomAnchor, constant: -16),
            imageActionBar.centerXAnchor.constraint(equalTo: canvasHostView.centerXAnchor),

            exTrail,
            exBot
        ])

        canvasHostVC.view = canvasHostView
        let mainItem = NSSplitViewItem(viewController: canvasHostVC)
        readerSplitVC.addSplitViewItem(sidebarItem)
        readerSplitVC.addSplitViewItem(mainItem)
    }

    private func wireLibraryCallbacks() {
        libraryVC.onOpenPDF = { [weak self] item in
            self?.openPDFTab(at: item.url, relativePath: item.relativePath)
        }
        libraryVC.onOpenInSplitView = { [weak self] item in
            guard let self else { return }
            if let existingPrimary = self.tabs.first(where: { !$0.isLibrary }) {
                self.switchToTab(id: existingPrimary.id)
                self.openInSplitView(url: item.url, relativePath: item.relativePath, title: item.name)
            } else {
                self.openPDFTab(at: item.url, relativePath: item.relativePath)
            }
        }
        libraryVC.onOpenSyncSettings = { [weak self] in
            self?.onRequestOpenSyncSettings?()
        }
        libraryVC.onWillDeletePaths = { [weak self] relPaths in
            self?.closeTabsMatchingRelativePaths(relPaths)
        }
        libraryVC.onWillRelocatePath = { [weak self] relPath in
            self?.prepareForRelocate(relativePath: relPath)
        }
        libraryVC.onDidRelocateDocument = { [weak self] oldRel, newURL, newRel, newTitle in
            self?.handleRelocatedDocument(oldRelativePath: oldRel, newURL: newURL, newRelativePath: newRel, newTitle: newTitle)
        }
        syncManager.onRemoteDeletedPath = { [weak self] relPath, isFolder in
            self?.closeTabsForRemoteDelete(relativePath: relPath, isFolder: isFolder)
        }
        syncManager.onNetworkRestored = { [weak self] in
            guard let self, MacPreferences.shared.syncMode == .smart else { return }
            if let session = self.activeReaderSession {
                self.triggerDriveSync(for: session, forceFolderScan: false, silent: true)
            } else if self.vault.vaultURL != nil {
                Task { _ = await self.syncManager.syncVault(vault: self.vault, force: false) }
            }
            self.scheduleNextIdleCheck(stage: 0)
        }
    }

    private func setupObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleToolPrefsChanged),
            name: .macToolPrefsDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRenderQualityChanged),
            name: .macRenderQualityDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePaperModeChanged),
            name: .macPaperModeDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAutoHideChromePrefChanged),
            name: .macAutoHideChromeDidChange,
            object: nil
        )
        syncManager.$statusText
            .combineLatest(
                syncManager.$isTransferActive,
                syncManager.$syncProgressFraction,
                syncManager.$syncPhaseLabel
            )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] text, active, frac, phase in
                guard let self else { return }
                let speed = self.syncManager.syncSpeedText
                let tipBase = phase.isEmpty ? "Google Drive: \(text)" : phase
                self.syncButton.toolTip = speed.isEmpty ? tipBase : "\(tipBase) (\(speed)) — Click to pause/manage"

                self.tabStripContainer.setSyncProgress(active: active, fraction: frac)

                if active {
                    let pctText: String
                    if frac >= 0 {
                        let pct = Int((frac * 100.0).rounded())
                        pctText = speed.isEmpty ? " \(pct)%" : " \(pct)% · \(speed)"
                    } else {
                        pctText = " Syncing…"
                    }
                    self.syncButton.imagePosition = .imageLeading
                    self.syncButton.title = pctText
                    self.syncButton.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
                    self.syncButton.sizeToFit()
                } else {
                    if !self.syncButton.title.isEmpty {
                        self.syncButton.title = ""
                        self.syncButton.imagePosition = .imageOnly
                        self.syncButton.sizeToFit()
                    }
                }

                let st = self.syncManager.visualState
                if self.lastSyncVisualState != st {
                    self.lastSyncVisualState = st
                    switch st {
                    case .ok: self.syncButton.image = Self.iconSyncOK
                    case .syncing: self.syncButton.image = Self.iconSyncing
                    case .error: self.syncButton.image = Self.iconSyncError
                    case .disconnected: self.syncButton.image = Self.iconSyncOff
                    }
                }
            }
            .store(in: &cancellables)
    }

    @objc private func handleToolPrefsChanged() {
        optionsBar.syncFromPreferences()
    }

    @objc private func handleRenderQualityChanged() {
        if activeReaderSession != nil {
            canvasView.applyRenderQuality(highQualityImages: MacPreferences.shared.highQualityImages)
        }
    }

    @objc private func handlePaperModeChanged() {
        let mode = MacPreferences.shared.paperMode
        updatePaperModeButtonIcon()
        if activeReaderSession != nil {
            canvasView.applyPaperMode(mode)
        }
    }

    @objc private func handleAutoHideChromePrefChanged() {
        if !MacPreferences.shared.autoHideChromeInReadMode {
            canvasView.resetAutoHideChrome(hidden: false)
            setTabStripAutoHidden(false, animated: true)
        }
    }

    private func setTabStripAutoHidden(_ hidden: Bool, animated: Bool) {
        let effective = hidden && (activeReaderSession != nil) && (canvasView.toolMode == .read)
        guard isTabStripAutoHidden != effective || (!effective && tabStripContainer.isHidden) else { return }
        isTabStripAutoHidden = effective
        // Pure GPU CALayer slide in AppKit bottom-left coordinates (+38 moves up off top edge -> 0 canvas resize!)
        let targetTransform = effective ? CATransform3DMakeTranslation(0, 38, 0) : CATransform3DIdentity
        let targetAlpha: CGFloat = effective ? 0.0 : 1.0
        if !effective {
            tabStripContainer.isHidden = false
        }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                tabStripContainer.animator().alphaValue = targetAlpha
                tabStripContainer.layer?.transform = targetTransform
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.isTabStripAutoHidden {
                        self.tabStripContainer.isHidden = true
                    }
                }
            })
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tabStripContainer.layer?.transform = targetTransform
            tabStripContainer.alphaValue = targetAlpha
            tabStripContainer.isHidden = effective
            CATransaction.commit()
        }
    }

    private func updatePaperModeButtonIcon() {
        let mode = MacPreferences.shared.paperMode
        paperModeButton.image = NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: mode.title)
        paperModeButton.contentTintColor = (mode == .original) ? nil : DesignTokens.nsWarmGold
        paperModeButton.toolTip = "Paper Mode: \(mode.title)"
    }

    func setLibraryDisplayMode(_ mode: MacLibraryDisplayMode) {
        showLibraryTab(focusSearch: false)
        libraryVC.setDisplayMode(mode)
    }

    // MARK: - In-App Tab Lifecycle & Zero-VRAM Hibernation

    func showLibraryTab(focusSearch: Bool = false) {
        switchToTab(id: "library")
        if focusSearch {
            libraryVC.focusSearchField()
        }
    }

    func chooseVaultFolder() {
        showLibraryTab(focusSearch: false)
        libraryVC.chooseVaultFolder()
    }

    func openPDFTab(at url: URL, relativePath: String) {
        let tabID = url.standardizedFileURL.path
        if tabs.contains(where: { $0.id == tabID }) {
            switchToTab(id: tabID)
            return
        }

        // Bound total open PDF tabs to 12 by cleanly saving & closing the oldest inactive PDF tab
        let pdfTabCount = tabs.filter { !$0.isLibrary }.count
        if pdfTabCount >= maxOpenPDFTabs,
           let victim = tabs.first(where: { !$0.isLibrary && $0.id != activeTabID }) {
            closeTab(id: victim.id)
        }

        let title = url.deletingPathExtension().lastPathComponent
        let session = MacTabSession(
            id: tabID,
            isLibrary: false,
            title: title,
            pdfURL: url,
            relativePath: relativePath
        )
        tabs.append(session)
        vault.recordRecentlyOpened(relativePath)
        switchToTab(id: tabID)
    }

    func switchToTabAtIndex(_ index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        switchToTab(id: tabs[index].id)
    }

    func cycleTab(delta: Int) {
        guard tabs.count > 1, let curIdx = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        let nextIdx = (curIdx + delta + tabs.count) % tabs.count
        switchToTab(id: tabs[nextIdx].id)
    }

    func closeTab(id: String, discardChanges: Bool = false) {
        guard id != "library", let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closing = tabs[idx]
        let wasActive = (closing.id == activeTabID)
        if secondarySession?.id == closing.id {
            closeSplitView()
        }

        if discardChanges {
            saveWorkItem?.cancel()
            saveWorkItem = nil
            syncManager.cancelScheduledSync(for: closing.relativePath)
            closing.isDirty = false
            if wasActive {
                hibernateActiveReaderSession(flushDriveImmediately: false, discardChanges: true)
            }
        } else {
            if wasActive {
                hibernateActiveReaderSession(flushDriveImmediately: true, discardChanges: false)
            } else {
                saveSessionNow(closing, flushDriveImmediately: true)
            }
        }

        closing.virtualResult = nil
        closing.undoStack.removeAll(keepingCapacity: false)
        closing.redoStack.removeAll(keepingCapacity: false)
        tabs.remove(at: idx)
        if wasActive {
            let fallbackIdx = max(0, idx - 1)
            switchToTab(id: tabs[fallbackIdx].id)
        } else {
            rebuildTabStrip()
        }
    }

    func closeActiveTabOrWindow() {
        if activeTabID != "library" {
            closeTab(id: activeTabID)
        } else {
            window?.performClose(nil)
        }
    }

    func closeTabsMatchingRelativePaths(_ relativePaths: [String]) {
        let lowerSet = Set(relativePaths.map { $0.lowercased() })
        let matchingIDs = tabs.filter { !$0.isLibrary && lowerSet.contains($0.relativePath.lowercased()) }.map { $0.id }
        for tid in matchingIDs {
            closeTab(id: tid, discardChanges: true)
        }
    }

    func closeTabsForRemoteDelete(relativePath: String, isFolder: Bool) {
        let low = relativePath.lowercased()
        let prefix = low + "/"
        let matchingIDs = tabs.filter { tab in
            guard !tab.isLibrary else { return false }
            let tl = tab.relativePath.lowercased()
            return isFolder ? (tl.hasPrefix(prefix) || tl == low) : (tl == low)
        }.map { $0.id }
        for tid in matchingIDs {
            closeTab(id: tid, discardChanges: true)
        }
    }

    /// Flushes dirty strokes/text boxes synchronously to disk BEFORE moving or renaming an open PDF tab.
    func prepareForRelocate(relativePath: String) {
        let low = relativePath.lowercased()
        guard let session = tabs.first(where: { !$0.isLibrary && $0.relativePath.lowercased() == low }) else { return }
        if session.id == activeTabID {
            commitActiveTextBox()
        }
        if secondarySession?.id == session.id || secondarySession?.relativePath.lowercased() == low {
            closeSplitView()
        }
        saveWorkItem?.cancel()
        saveWorkItem = nil
        syncManager.cancelScheduledSync(for: session.relativePath)
        guard session.isInitialInkLoaded, session.isDirty, let url = session.pdfURL else { return }
        session.isDirty = false
        var snapshot = session.inkDoc
        snapshot.name = session.relativePath
        try? snapshot.save(for: url)
    }

    /// Keeps any open tab seamlessly synced when its file is renamed or moved into another folder.
    func handleRelocatedDocument(oldRelativePath: String, newURL: URL, newRelativePath: String, newTitle: String) {
        let low = oldRelativePath.lowercased()
        guard let session = tabs.first(where: { !$0.isLibrary && $0.relativePath.lowercased() == low }) else { return }
        let wasActive = (activeTabID == session.id)
        let newID = newURL.standardizedFileURL.path
        session.id = newID
        session.pdfURL = newURL
        session.relativePath = newRelativePath
        session.title = newTitle
        session.inkDoc.name = newRelativePath
        session.virtualResult = nil
        if wasActive {
            activeTabID = newID
            window?.title = newTitle
            loadDocumentAndInk(for: session)
        }
        rebuildTabStrip()
    }

    func switchToTab(id: String) {
        guard let target = tabs.first(where: { $0.id == id }) else { return }

        // 1. Hibernate previously active reader tab (frees 100% of IOSurfaces & stops timers!)
        if let prev = activeReaderSession, prev.id != target.id {
            hibernateActiveReaderSession(flushDriveImmediately: false)
        }

        activeTabID = target.id

        // 2. Swap contentHost view cleanly
        for sub in contentHost.subviews {
            sub.removeFromSuperview()
        }

        if target.isLibrary {
            closeSplitView()
            libraryVC.setTabActive(true)
            let libView = libraryVC.view
            libView.translatesAutoresizingMaskIntoConstraints = false
            contentHost.addSubview(libView)
            setTabStripAutoHidden(false, animated: false)
            NSLayoutConstraint.activate([
                libView.topAnchor.constraint(equalTo: contentHost.topAnchor, constant: 38),
                libView.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
                libView.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
                libView.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
            ])
            window?.title = "Pencil Ink — Library"
            updateReaderToolbarState(isReader: false)
            scheduleNextIdleCheck(stage: 0)
        } else {
            libraryVC.setTabActive(false)
            let splitView = readerSplitVC.view
            splitView.translatesAutoresizingMaskIntoConstraints = false
            contentHost.addSubview(splitView)
            NSLayoutConstraint.activate([
                splitView.topAnchor.constraint(equalTo: contentHost.topAnchor),
                splitView.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
                splitView.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
                splitView.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
            ])

            setTabStripAutoHidden(false, animated: false)
            window?.title = target.title
            updateReaderToolbarState(isReader: true)
            activateReaderSession(target)
        }

        rebuildTabStrip()
    }

    private func hibernateActiveReaderSession(flushDriveImmediately: Bool, discardChanges: Bool = false) {
        guard let session = activeReaderSession else { return }
        cancelIdleCheckTimer()
        if discardChanges {
            if let ed = activeTextEditor {
                activeTextEditor = nil
                ed.hostOverlay?.activeTextEditor = nil
                ed.removeFromSuperview()
                updateOptionsBarVisibility()
            }
            session.isDirty = false
            canvasView.hibernate()
            return
        }
        commitActiveTextBox()

        session.savedPageIndex = canvasView.currentPageIndex
        session.savedScrollX = canvasView.scrollX
        session.savedScrollY = canvasView.scrollY
        session.savedScaleFactor = canvasView.scaleFactor
        session.savedAutoScales = canvasView.autoScales
        session.savedTwoUp = canvasView.twoUpMode

        if session.savedPageIndex >= 0, !session.lastPageStorageKey.isEmpty {
            UserDefaults.standard.set(session.savedPageIndex + 1, forKey: session.lastPageStorageKey)
        }

        saveSessionNow(session, flushDriveImmediately: flushDriveImmediately, forceFullCompaction: true)
        if let res = session.virtualResult {
            session.cachedSlots = res.slots
            session.cachedIsHobonichi = res.isHobonichi
            session.virtualResult = nil
        }
        canvasView.hibernate()
    }

    private func activateReaderSession(_ session: MacTabSession) {
        lastDisplayedPage = -1
        lastDisplayedTotal = -1
        lastDisplayedBookmarked = nil
        updateOptionsBarVisibility()

        if let res = session.virtualResult, let url = session.pdfURL {
            // Wake hibernated tab cleanly from saved viewport state!
            canvasView.twoUpMode = session.savedTwoUp
            canvasView.configure(
                pdfURL: url,
                document: res.document,
                slots: res.slots,
                isHobonichi: res.isHobonichi,
                initialScale: session.savedScaleFactor,
                initialAutoScales: session.savedAutoScales,
                docSnapshotProvider: { [weak session] in session?.inkDoc ?? InkDocument.empty(name: "") }
            )
            canvasView.restoreViewport(
                scrollX: session.savedScrollX,
                scrollY: session.savedScrollY,
                pageIndex: session.savedPageIndex
            )
            sidebarVC.configure(
                document: res.document,
                bookmarks: currentBookmarkItems(for: session),
                noteSearchProvider: { [weak session] q in
                    guard let s = session, let r = s.virtualResult else { return [] }
                    return DocumentNoteSearch.search(query: q, doc: s.inkDoc, slots: r.slots, isHobonichi: r.isHobonichi)
                }
            )
            updateHobonichiRibbonState()
            updatePinnedPagesBar()
            sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
            updatePageIndicatorAndBookmarkUI()
            startSmartDriveSync(for: session)
            window?.makeFirstResponder(canvasView)
            return
        }

        if session.isInitialInkLoaded, let url = session.pdfURL {
            // Wake hibernated background tab: PDFDocument was released to 0 MB RAM on hibernate, so rebuild lazily off MainActor.
            let existingInk = session.inkDoc
            let savedX = session.savedScrollX
            let savedY = session.savedScrollY
            let savedPage = session.savedPageIndex
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak session] in
                var docCopy = existingInk
                guard let built = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) else { return }
                DispatchQueue.main.async { [weak self, weak session] in
                    guard let self, let session,
                          self.tabs.contains(where: { $0 === session }) else { return }
                    session.virtualResult = built
                    session.cachedSlots = built.slots
                    session.cachedIsHobonichi = built.isHobonichi
                    guard self.activeTabID == session.id else { return }
                    self.canvasView.twoUpMode = session.savedTwoUp
                    self.canvasView.configure(
                        pdfURL: url,
                        document: built.document,
                        slots: built.slots,
                        isHobonichi: built.isHobonichi,
                        initialScale: session.savedScaleFactor,
                        initialAutoScales: session.savedAutoScales,
                        docSnapshotProvider: { [weak session] in session?.inkDoc ?? InkDocument.empty(name: "") }
                    )
                    self.canvasView.restoreViewport(
                        scrollX: savedX,
                        scrollY: savedY,
                        pageIndex: savedPage
                    )
                    self.sidebarVC.configure(
                        document: built.document,
                        bookmarks: self.currentBookmarkItems(for: session),
                        noteSearchProvider: { [weak session] q in
                            guard let s = session, let r = s.virtualResult else { return [] }
                            return DocumentNoteSearch.search(query: q, doc: s.inkDoc, slots: r.slots, isHobonichi: r.isHobonichi)
                        }
                    )
                    self.updateHobonichiRibbonState()
                    self.updatePinnedPagesBar()
                    self.sidebarVC.updateAnnotated(self.currentAnnotatedItems(for: session))
                    self.updatePageIndicatorAndBookmarkUI()
                    self.startSmartDriveSync(for: session)
                    self.window?.makeFirstResponder(self.canvasView)
                }
            }
            return
        }

        loadDocumentAndInk(for: session)
    }

    private func rebuildTabStrip() {
        for v in tabStack.arrangedSubviews {
            tabStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        for (idx, tab) in tabs.enumerated() {
            let pill = makeTabPill(for: tab, index: idx, isActive: tab.id == activeTabID)
            tabStack.addArrangedSubview(pill)
        }
        tabStack.frame = NSRect(origin: .zero, size: NSSize(width: max(tabScroll.bounds.width, tabStack.fittingSize.width), height: 35))
    }

    private func makeTabPill(for tab: MacTabSession, index: Int, isActive: Bool) -> NSView {
        let container = MacTabPillView(isActive: isActive)
        container.translatesAutoresizingMaskIntoConstraints = false

        let displayTitle = tab.isLibrary ? "Library" : String(tab.title.prefix(28))
        let selectBtn = NSButton(title: displayTitle, target: self, action: #selector(didClickTabPill(_:)))
        selectBtn.isBordered = false
        selectBtn.font = NSFont.systemFont(ofSize: 12, weight: isActive ? .semibold : .regular)
        selectBtn.contentTintColor = isActive ? DesignTokens.nsAccent : .labelColor
        selectBtn.tag = index
        selectBtn.toolTip = tab.isLibrary ? "Library (⌘1)" : "\(tab.title) (⌘\(min(9, index + 1)))"
        selectBtn.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(selectBtn)

        if tab.isLibrary {
            selectBtn.image = NSImage(systemSymbolName: isActive ? "books.vertical.fill" : "books.vertical", accessibilityDescription: "Library")
            selectBtn.imagePosition = .imageLeading
            NSLayoutConstraint.activate([
                container.heightAnchor.constraint(equalToConstant: 28),
                selectBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
                selectBtn.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                selectBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor)
            ])
        } else {
            let closeBtn = MacTabCloseButton(
                image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab") ?? NSImage(),
                target: self,
                action: #selector(didClickCloseTabPill(_:))
            )
            closeBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
            closeBtn.contentTintColor = .secondaryLabelColor
            closeBtn.tag = index
            closeBtn.toolTip = "Close Tab (⌘W)"
            closeBtn.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(closeBtn)

            NSLayoutConstraint.activate([
                container.heightAnchor.constraint(equalToConstant: 28),
                selectBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
                selectBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),

                closeBtn.leadingAnchor.constraint(equalTo: selectBtn.trailingAnchor, constant: 6),
                closeBtn.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -7),
                closeBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                closeBtn.widthAnchor.constraint(equalToConstant: 15),
                closeBtn.heightAnchor.constraint(equalToConstant: 15)
            ])
        }

        return container
    }

    @objc private func didClickTabPill(_ sender: NSButton) {
        switchToTabAtIndex(sender.tag)
    }

    @objc private func didClickCloseTabPill(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < tabs.count else { return }
        closeTab(id: tabs[sender.tag].id)
    }

    private func syncUndoRedoToolbarState() {
        let isReader = (activeReaderSession != nil)
        undoRedoSegment.isEnabled = isReader
        undoRedoSegment.setEnabled(isReader && canUndoDocument, forSegment: 0)
        undoRedoSegment.setEnabled(isReader && canRedoDocument, forSegment: 1)
    }

    private func updateReaderToolbarState(isReader: Bool) {
        sidebarToggleBtn.isEnabled = isReader
        bookmarkButton.isEnabled = isReader
        modeSegment.isEnabled = isReader
        pageField.isEnabled = isReader
        zoomSegment.isEnabled = isReader
        paperModeButton.isEnabled = isReader
        syncUndoRedoToolbarState()
        if !isReader {
            pageField.stringValue = "—"
            bookmarkButton.image = Self.iconBookmark
            bookmarkButton.contentTintColor = nil
            hobonichiRibbonBar.isHidden = true
            hobonichiRibbonHeightConstraint?.constant = 0
            pinnedPagesBar.isHidden = true
            pinnedPagesHeightConstraint?.constant = 0
            canvasView.topChromeInset = 38
        }
    }

    private func recalculateMacTopChromeInset() {
        let tabH: CGFloat = 38
        let hoboH: CGFloat = hobonichiRibbonBar.isHidden ? 0 : DesignTokens.AdaptiveMetrics.regular.ribbonBarHeight
        let pinH: CGFloat = pinnedPagesBar.isHidden ? 0 : DesignTokens.AdaptiveMetrics.regular.pinnedBarHeight
        canvasView.topChromeInset = tabH + hoboH + pinH
    }

    private func updatePinnedPagesBar() {
        for v in pinnedPagesStack.arrangedSubviews {
            pinnedPagesStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        guard let session = activeReaderSession, let res = session.virtualResult else {
            pinnedPagesBar.isHidden = true
            pinnedPagesHeightConstraint?.constant = 0
            recalculateMacTopChromeInset()
            return
        }
        let pinned = res.slots.enumerated().filter { session.inkDoc.isPinned($0.element.key) }
        guard !pinned.isEmpty else {
            pinnedPagesBar.isHidden = true
            pinnedPagesHeightConstraint?.constant = 0
            recalculateMacTopChromeInset()
            return
        }
        let lbl = NSTextField(labelWithString: "PINNED:")
        lbl.font = NSFont.systemFont(ofSize: DesignTokens.AdaptiveMetrics.regular.badgeLabelSize, weight: .bold)
        lbl.textColor = .secondaryLabelColor
        pinnedPagesStack.addArrangedSubview(lbl)
        for (idx, slot) in pinned.prefix(8) {
            let meta = DocumentNoteSearch.getPageTitleAndTag(for: slot, in: session.inkDoc)
            let title = meta.title.isEmpty ? "P.\(idx + 1)" : "P.\(idx + 1) \(meta.title.prefix(16))"
            let btn = NSButton(title: title, target: self, action: #selector(pinnedPageChipClicked(_:)))
            btn.tag = idx
            btn.bezelStyle = .rounded
            btn.controlSize = .mini
            pinnedPagesStack.addArrangedSubview(btn)
        }
        pinnedPagesBar.isHidden = false
        pinnedPagesHeightConstraint?.constant = DesignTokens.AdaptiveMetrics.regular.pinnedBarHeight
        recalculateMacTopChromeInset()
    }

    @objc private func pinnedPageChipClicked(_ sender: NSButton) {
        canvasView.goToPage(at: sender.tag, triggerSettle: true)
        updatePageIndicatorAndBookmarkUI()
    }

    private func currentAnnotatedItems(for session: MacTabSession) -> [MacBookmarkItem] {
        guard let res = session.virtualResult else { return [] }
        let keys = session.inkDoc.annotatedPageKeys(slots: res.slots)
        var out: [MacBookmarkItem] = []
        for (idx, slot) in res.slots.enumerated() where keys.contains(slot.key) {
            let meta = DocumentNoteSearch.getPageTitleAndTag(for: slot, in: session.inkDoc)
            let base = res.isHobonichi ? HobonichiEngine.slotLabel(for: slot, doc: session.inkDoc) : "Page \(idx + 1)"
            let label = meta.title.isEmpty ? base : meta.title
            out.append(MacBookmarkItem(key: slot.key, pageIndex: idx, label: label, tag: meta.tag))
        }
        return out
    }

    private func currentNewAnnotationLayerID(in doc: InkDocument) -> String? {
        guard !doc.layers.isEmpty else { return nil }
        if activeLayerID == StudyToolsEngine.defaultLayerID { return nil }
        if doc.layers.contains(where: { $0.id == activeLayerID }) { return activeLayerID }
        return nil
    }

    private func updateHobonichiRibbonState() {
        guard let session = activeReaderSession, let res = session.virtualResult, res.isHobonichi else {
            hobonichiRibbonBar.isHidden = true
            hobonichiRibbonHeightConstraint?.constant = 0
            recalculateMacTopChromeInset()
            return
        }
        hobonichiRibbonBar.isHidden = false
        hobonichiRibbonHeightConstraint?.constant = DesignTokens.AdaptiveMetrics.regular.ribbonBarHeight
        recalculateMacTopChromeInset()
        let idx = max(0, min(res.slots.count - 1, canvasView.currentPageIndex))
        let slot = res.slots[idx]
        let kind = HobonichiEngine.slotKind(for: slot, isHobo: true)
        let meta = DocumentNoteSearch.getPageTitleAndTag(for: slot, in: session.inkDoc)
        hobonichiRibbonBar.update(
            isOnIndex: kind == "hobo-index",
            isOnNotes: kind == "hobo-notes",
            currentPageTitle: meta.title,
            currentPageTag: meta.tag
        )
    }

    private func updateOptionsBarVisibility() {
        let hasActiveBox = (activeTextEditor != nil)
        let shouldShow = (activeReaderSession != nil) && ((canvasView.toolMode != .read) || hasActiveBox)
        let targetH: CGFloat = shouldShow ? 40 : 0
        if shouldShow {
            optionsBar.isHidden = false
            optionsBar.update(for: canvasView.toolMode, hasActiveTextBox: hasActiveBox)
        }
        guard optionsBarHeightConstraint?.constant != targetH else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = DesignTokens.motionQuick
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            optionsBarHeightConstraint?.animator().constant = targetH
            optionsBar.animator().alphaValue = shouldShow ? 1.0 : 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.optionsBarHeightConstraint?.constant == 0 {
                    self.optionsBar.isHidden = true
                }
            }
        })
    }

    // MARK: - Document Loading (Single-Pass PDFDocument + Memory-Mapped CGPDFDocument)

    private func loadDocumentAndInk(for session: MacTabSession) {
        guard let pdfURL = session.pdfURL else { return }
        let rel = session.relativePath
        let baseDoc = session.inkDoc
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak session] in
            var loaded = InkDocument.load(for: pdfURL)
            if loaded.name.isEmpty { loaded.name = rel }
            let hasContent = !loaded.pages.isEmpty
                || !loaded.blanks.isEmpty
                || !loaded.bookmarks.isEmpty
                || !loaded.removed.isEmpty
                || !loaded.texts.isEmpty
                || !loaded.deleted.isEmpty
                || loaded.hasStudyExtras
            var docForBuild = hasContent ? loaded : baseDoc
            if docForBuild.name.isEmpty { docForBuild.name = rel }
            let built = MacVirtualPDFBuilder.build(from: pdfURL, inkDoc: &docForBuild)
            let walBytes = InkWALStore.walFileSize(for: pdfURL)

            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, let session else { return }
                // Guard against tabs closed while loading off the main thread.
                guard self.tabs.contains(where: { $0 === session }) else { return }

                session.isInitialInkLoaded = true
                let hasLocalEdits = session.isDirty
                    || !session.inkDoc.pages.isEmpty
                    || !session.inkDoc.texts.isEmpty
                    || session.inkDoc.hasStudyExtras
                if !hasLocalEdits {
                    session.inkDoc = docForBuild
                    session.walBaselineDoc = docForBuild
                    session.hasUncompactedWAL = (walBytes > 0)
                    if let built {
                        self.applyVirtualResult(built, to: session, preservePageIndex: nil)
                    }
                } else {
                    if session.walBaselineDoc == nil {
                        session.walBaselineDoc = hasContent ? loaded : baseDoc
                    }
                    session.hasUncompactedWAL = session.hasUncompactedWAL || (walBytes > 0)
                    if session.virtualResult == nil, let built {
                        self.applyVirtualResult(built, to: session, preservePageIndex: nil)
                    }
                    if hasContent {
                        self.applyLoadedOrRemoteInkDoc(loaded, to: session)
                    }
                }
                self.restoreSavedPageIfPossible(for: session)
                if let pendingPage = session.pendingSavedPageRestore,
                   let res = session.virtualResult,
                   pendingPage > 1 && pendingPage <= res.slots.count {
                    session.pendingSavedPageRestore = nil
                    session.savedPageIndex = pendingPage - 1
                    if self.activeTabID == session.id {
                        self.canvasView.goToPage(at: pendingPage - 1, triggerSettle: true)
                        self.updatePageIndicatorAndBookmarkUI()
                    }
                }
                if session.pendingSaveAfterLoad {
                    session.pendingSaveAfterLoad = false
                    self.saveSessionNow(session, flushDriveImmediately: false)
                }
                if self.activeTabID == session.id {
                    self.startSmartDriveSync(for: session)
                }
            }
        }
    }

    private func applyVirtualResult(_ res: MacVirtualPDFResult, to session: MacTabSession, preservePageIndex: Int?) {
        session.virtualResult = res
        guard activeTabID == session.id, let url = session.pdfURL else { return }
        commitActiveTextBox()
        canvasView.twoUpMode = session.savedTwoUp
        canvasView.configure(
            pdfURL: url,
            document: res.document,
            slots: res.slots,
            isHobonichi: res.isHobonichi,
            initialScale: session.savedScaleFactor,
            initialAutoScales: session.savedAutoScales,
            docSnapshotProvider: { [weak session] in session?.inkDoc ?? InkDocument.empty(name: "") }
        )
        if let idx = preservePageIndex, idx >= 0, idx < res.slots.count {
            canvasView.goToPage(at: idx, triggerSettle: true)
        }
        sidebarVC.configure(
            document: res.document,
            bookmarks: currentBookmarkItems(for: session),
            noteSearchProvider: { [weak session] q in
                guard let s = session, let r = s.virtualResult else { return [] }
                return DocumentNoteSearch.search(query: q, doc: s.inkDoc, slots: r.slots, isHobonichi: r.isHobonichi)
            }
        )
        lastDisplayedPage = -1
        updateHobonichiRibbonState()
        updatePinnedPagesBar()
        sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
        updatePageIndicatorAndBookmarkUI()
        if splitState.isSameBook, secondarySession === session, let sc = secondaryCanvasView {
            configureSecondaryCanvas(sc, url: url, result: res, session: session)
        }
        window?.makeFirstResponder(canvasView)
    }

    private func restoreSavedPageIfPossible(for session: MacTabSession) {
        guard let res = session.virtualResult else { return }
        let saved = UserDefaults.standard.integer(forKey: session.lastPageStorageKey)
        guard saved > 1 else { return }
        if saved <= res.slots.count {
            session.savedPageIndex = saved - 1
            session.pendingSavedPageRestore = nil
            if activeTabID == session.id {
                canvasView.goToPage(at: saved - 1, triggerSettle: true)
                updatePageIndicatorAndBookmarkUI()
            }
        } else if !session.isInitialInkLoaded {
            session.pendingSavedPageRestore = saved
        }
    }

    private func applyLoadedOrRemoteInkDoc(_ remoteMerged: InkDocument, to session: MacTabSession) {
        var combined = remoteMerged
        for (pageKey, localList) in session.inkDoc.pages {
            var cur = combined.pages[pageKey] ?? []
            let haveIDs = Set(cur.map { $0.id })
            var addedAny = false
            for s in localList where !haveIDs.contains(s.id) && combined.deleted[s.id] == nil {
                cur.append(s)
                addedAny = true
            }
            if addedAny {
                cur.sort { $0.t != $1.t ? $0.t < $1.t : $0.id < $1.id }
                combined.pages[pageKey] = cur
            }
        }
        for (pageKey, localBoxes) in session.inkDoc.texts {
            var cur = combined.texts[pageKey] ?? []
            var changed = false
            for tb in localBoxes where combined.deleted[tb.id] == nil {
                if let idx = cur.firstIndex(where: { $0.id == tb.id }) {
                    if tb.t > cur[idx].t { cur[idx] = tb; changed = true }
                } else {
                    cur.append(tb); changed = true
                }
            }
            if changed {
                cur.sort { $0.t != $1.t ? $0.t < $1.t : $0.id < $1.id }
                combined.texts[pageKey] = cur
            }
        }

        let structureChanged = (session.inkDoc.blanks != combined.blanks
            || session.inkDoc.removed != combined.removed
            || session.inkDoc.extendedMargins != combined.extendedMargins)
        let curIdx = (activeTabID == session.id) ? canvasView.currentPageIndex : session.savedPageIndex
        session.inkDoc = combined

        if structureChanged, let url = session.pdfURL {
            var docCopy = session.inkDoc
            if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                session.inkDoc = docCopy
                applyVirtualResult(rebuilt, to: session, preservePageIndex: min(curIdx, max(0, rebuilt.slots.count - 1)))
            }
        } else if activeTabID == session.id {
            canvasView.refreshAllMountedOverlays()
            sidebarVC.updateBookmarks(currentBookmarkItems(for: session))
            sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
            updatePinnedPagesBar()
            updateHobonichiRibbonState()
            updatePageIndicatorAndBookmarkUI()
        }
        session.walBaselineDoc = session.inkDoc
        if !session.isDirty {
            session.hasUncompactedWAL = false
        }
    }

    private func currentSlot() -> PageSlot? {
        guard let session = activeReaderSession, let res = session.virtualResult else { return nil }
        let idx = canvasView.currentPageIndex
        guard idx >= 0 && idx < res.slots.count else { return nil }
        return res.slots[idx]
    }

    private func currentBookmarkItems(for session: MacTabSession) -> [MacBookmarkItem] {
        guard let res = session.virtualResult else { return [] }
        var out: [MacBookmarkItem] = []
        for (idx, slot) in res.slots.enumerated() {
            let isBm = session.inkDoc.isBookmarked(slot.key)
            let meta = DocumentNoteSearch.getPageTitleAndTag(for: slot, in: session.inkDoc)
            guard isBm || !meta.title.isEmpty || !meta.tag.isEmpty else { continue }
            let baseLabel = res.isHobonichi ? HobonichiEngine.slotLabel(for: slot, doc: session.inkDoc) : "Page \(idx + 1)"
            let label = meta.title.isEmpty ? baseLabel : meta.title
            out.append(MacBookmarkItem(key: slot.key, pageIndex: idx, label: label, tag: meta.tag))
        }
        return out
    }

    // MARK: - MacZeroScrollCanvasDelegate

    func zeroCanvas(_ view: MacZeroScrollCanvasView, hasAnnotationsForPageKey key: String) -> Bool {
        guard let doc = activeReaderSession?.inkDoc else { return false }
        if let s = doc.pages[key], !s.isEmpty { return true }
        if let t = doc.texts[key], !t.isEmpty { return true }
        if let tp = doc.tapes[key], !tp.isEmpty { return true }
        if let im = doc.images[key], !im.isEmpty { return true }
        if let ln = doc.links[key], !ln.isEmpty { return true }
        return activeTextEditor?.pageKey == key
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, strokesForPageKey key: String) -> [InkStroke] {
        guard let doc = activeReaderSession?.inkDoc else { return [] }
        return StudyToolsEngine.visibleStrokes(forPageKey: key, in: doc)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, textBoxesForPageKey key: String) -> [InkTextBox] {
        guard let doc = activeReaderSession?.inkDoc else { return [] }
        return StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: doc)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, tapesForPageKey key: String) -> [StudyTapeItem] {
        activeReaderSession?.inkDoc.tapes[key] ?? []
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, imagesForPageKey key: String) -> [InkImageItem] {
        guard let doc = activeReaderSession?.inkDoc else { return [] }
        return StudyToolsEngine.visibleImages(forPageKey: key, in: doc)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, linksForPageKey key: String) -> [PageDeepLink] {
        activeReaderSession?.inkDoc.links[key] ?? []
    }

    func zeroCanvasPDFURL(_ view: MacZeroScrollCanvasView) -> URL? {
        activeReaderSession?.pdfURL
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, selectedImageIDForPageKey key: String) -> String? {
        (selectedImagePageKey == key) ? selectedImageID : nil
    }

    func zeroCanvasIsCroppingImage(_ view: MacZeroScrollCanvasView) -> Bool {
        isCroppingImage
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, hiddenStrokeIDsForPageKey key: String) -> Set<String> {
        guard let l = activeLasso, l.pageKey == key, l.hasTransform else { return [] }
        return l.hiddenStrokeIDs
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, activeHiddenTextBoxIDForPageKey key: String) -> String? {
        (activeTextEditor?.pageKey == key) ? activeTextEditor?.originalBox?.id : nil
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, willUnmountOverlay overlay: MacPageOverlayView) {
        if activeTextEditor?.hostOverlay === overlay {
            commitActiveTextBox()
        }
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didChangeAutoHideChrome hidden: Bool) {
        setTabStripAutoHidden(hidden, animated: true)
    }

    func zeroCanvasDidClickOutsideTextBox(_ view: MacZeroScrollCanvasView) {
        if activeTextEditor != nil {
            commitActiveTextBox()
        }
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didChangeCurrentPageIndex index: Int) {
        activeReaderSession?.savedPageIndex = index
        updatePageIndicatorAndBookmarkUI()
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPersistPageIndex index: Int) {
        guard let session = activeReaderSession, !session.lastPageStorageKey.isEmpty else { return }
        session.savedPageIndex = index
        UserDefaults.standard.set(index + 1, forKey: session.lastPageStorageKey)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didHighlightSelection selection: PDFSelection, pageIndex: Int, colorHexOverride: String? = nil) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count,
              let page = res.document.page(at: pageIndex) else { return }
        let slot = res.slots[pageIndex]
        let lines = selection.selectionsByLine()
        guard !lines.isEmpty else { return }

        let crop = page.bounds(for: .cropBox)
        let colorHex = colorHexOverride ?? MacPreferences.shared.activeHlColorHex
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var added: [InkStroke] = []

        for lineSel in lines {
            let pdfRect = lineSel.bounds(for: page)
            guard pdfRect.width > 1, pdfRect.height > 1 else { continue }
            let sx = slot.size.width / max(1.0, crop.width)
            let sy = slot.size.height / max(1.0, crop.height)
            let topLeftRect = CGRect(
                x: (pdfRect.minX - crop.minX) * sx,
                y: (crop.maxY - pdfRect.maxY) * sy,
                width: pdfRect.width * sx,
                height: pdfRect.height * sy
            )
            let yMid = (Double(topLeftRect.midY) * 100).rounded() / 100
            let x0 = (Double(topLeftRect.minX) * 100).rounded() / 100
            let x1 = (Double(topLeftRect.maxX) * 100).rounded() / 100
            let strokeSize = max(8.0, min(40.0, (Double(topLeftRect.height) * 1.05 * 10).rounded() / 10))

            let stroke = InkStroke(
                id: InkStroke.newID(),
                t: nowMs,
                tool: "highlighter",
                style: "ball",
                color: colorHex,
                size: strokeSize,
                pts: [x0, yMid, 0.5, x1, yMid, 0.5],
                straight: true,
                _bakedSmooth: false,
                _smoothLevel: 0,
                _sens: 1.0,
                _smartShape: nil,
                layerId: currentNewAnnotationLayerID(in: session.inkDoc)
            )
            var list = session.inkDoc.pages[slot.key] ?? []
            list.append(stroke)
            session.inkDoc.pages[slot.key] = list
            canvasView.appendStroke(stroke, forPageKey: slot.key)
            added.append(stroke)
        }

        if !added.isEmpty {
            pushUndo(.strokes(entries: [(pageKey: slot.key, added: added, removed: [])]), on: session)
            scheduleSave(for: session)
        }
    }

    // MARK: - Native macOS Pen Tool (OneEuroSmoother + Velocity Pressure + Shift Straight Line)

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginPenAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        cancelIdleCheckTimer()
        syncManager.cancelScheduledSync(for: session.relativePath)
        activePenSlot = res.slots[pageIndex]
        activePenOverlay = overlay
        activePenStart = pagePoint
        let smoother = OneEuroSmoother(scale: max(0.5, canvasView.scaleFactor), level: 3)
        activePenSmoother = smoother
        activePenVelPressure = 0.62
        let now = CACurrentMediaTime()
        let raw = InkPoint(x: pagePoint.x, y: pagePoint.y, p: 0.62, t: now)
        activePenLastRaw = raw
        let filtered = smoother.filter(raw)
        activePenPoints = [filtered]
        snappedShape = nil
        shapeHoldAnchorPt = pagePoint
        armMacShapeHoldTimer()
        overlay.updateLiveStroke(
            points: activePenPoints,
            colorHex: MacPreferences.shared.activePenColorHex,
            size: CGFloat(MacPreferences.shared.activePenSize),
            tool: "pen",
            style: MacPreferences.shared.penStyle,
            straight: false
        )
    }

    private func armMacShapeHoldTimer() {
        shapeHoldTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(450), leeway: .milliseconds(30))
        t.setEventHandler { [weak self] in
            guard let self, let overlay = self.activePenOverlay, self.activePenPoints.count >= 8 else { return }
            self.shapeHoldTimer?.cancel()
            self.shapeHoldTimer = nil
            let z = max(0.5, self.canvasView.scaleFactor)
            guard let det = ShapeDetector.detect(from: self.activePenPoints, zoomScale: z) else { return }
            self.snappedShape = det
            overlay.updateLiveStroke(
                points: det.points,
                colorHex: MacPreferences.shared.activePenColorHex,
                size: CGFloat(MacPreferences.shared.activePenSize),
                tool: "pen",
                style: "ball",
                straight: det.straight
            )
        }
        shapeHoldTimer = t
        t.resume()
    }

    private func cancelMacShapeHoldTimer() {
        shapeHoldTimer?.cancel()
        shapeHoldTimer = nil
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragPenTo pagePoint: CGPoint, pageIndex: Int, shiftHeld: Bool) {
        guard let overlay = activePenOverlay, let smoother = activePenSmoother else { return }
        if hypot(pagePoint.x - shapeHoldAnchorPt.x, pagePoint.y - shapeHoldAnchorPt.y) > 5.0 {
            snappedShape = nil
            shapeHoldAnchorPt = pagePoint
            if !shiftHeld {
                armMacShapeHoldTimer()
            } else {
                cancelMacShapeHoldTimer()
            }
        }
        if snappedShape != nil { return }
        let now = CACurrentMediaTime()
        if shiftHeld, let start = activePenStart {
            var ex = pagePoint.x
            var ey = pagePoint.y
            let ang = atan2(abs(ey - start.y), abs(ex - start.x)) * 180.0 / CGFloat.pi
            if ang < 7.0 { ey = start.y }
            else if ang > 83.0 { ex = start.x }
            activePenPoints = [
                InkPoint(x: start.x, y: start.y, p: 0.55, t: now - 0.01),
                InkPoint(x: ex, y: ey, p: 0.55, t: now)
            ]
            overlay.updateLiveStroke(
                points: activePenPoints,
                colorHex: MacPreferences.shared.activePenColorHex,
                size: CGFloat(MacPreferences.shared.activePenSize),
                tool: "pen",
                style: "ball",
                straight: true
            )
            return
        }

        let style = MacPreferences.shared.penStyle
        var pressure: CGFloat = 0.5
        if style != "ball", let prev = activePenLastRaw {
            let dt = max(1.0 / 240.0, min(0.05, now - prev.t))
            let speed = (hypot(pagePoint.x - prev.x, pagePoint.y - prev.y) * max(0.5, canvasView.scaleFactor)) / CGFloat(dt)
            let u = max(0.0, min(1.0, (speed - 40.0) / 1110.0))
            let eased = u * u * (3.0 - 2.0 * u)
            let targetP = 0.86 - eased * 0.64
            let alpha = CGFloat(1.0 - exp(-dt / 0.028))
            activePenVelPressure += (targetP - activePenVelPressure) * alpha
            pressure = activePenVelPressure
        }
        let raw = InkPoint(x: pagePoint.x, y: pagePoint.y, p: pressure, t: now)
        activePenLastRaw = raw
        let filtered = smoother.filter(raw)
        if let last = activePenPoints.last {
            let minStep = max(0.30, 0.60 / max(0.5, canvasView.scaleFactor))
            if hypot(filtered.x - last.x, filtered.y - last.y) < minStep { return }
        }
        activePenPoints.append(filtered)
        overlay.updateLiveStroke(
            points: activePenPoints,
            colorHex: MacPreferences.shared.activePenColorHex,
            size: CGFloat(MacPreferences.shared.activePenSize),
            tool: "pen",
            style: style,
            straight: false
        )
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndPenOn pageIndex: Int) {
        cancelMacShapeHoldTimer()
        let finalShape = snappedShape
        snappedShape = nil
        defer {
            activePenOverlay?.clearLiveHighlight()
            activePenOverlay = nil
            activePenSlot = nil
            activePenStart = nil
            activePenSmoother = nil
            activePenLastRaw = nil
            activePenPoints.removeAll(keepingCapacity: true)
        }
        guard let session = activeReaderSession, let slot = activePenSlot, !activePenPoints.isEmpty else { return }
        let isStraight: Bool
        let style: String
        let polished: [InkPoint]
        if let det = finalShape {
            isStraight = det.straight
            style = "ball"
            polished = det.points
        } else {
            if let rawEnd = activePenLastRaw, let smoother = activePenSmoother, activePenPoints.count >= 3 {
                let conv = smoother.convergeFinalPoint(rawEnd)
                if let last = activePenPoints.last, hypot(conv.x - last.x, conv.y - last.y) >= 0.25 {
                    activePenPoints.append(conv)
                }
            }
            isStraight = (activePenPoints.count == 2)
            style = isStraight ? "ball" : MacPreferences.shared.penStyle
            polished = isStraight
                ? activePenPoints
                : StrokeGeometry.smoothCommittedPoints(activePenPoints, isVariableWidth: style != "ball")
        }
        var flat: [Double] = []
        flat.reserveCapacity(polished.count * 3)
        for p in polished {
            flat.append((Double(p.x) * 100).rounded() / 100)
            flat.append((Double(p.y) * 100).rounded() / 100)
            flat.append(max(0.001, (Double(p.p) * 1000).rounded() / 1000))
        }
        let stroke = InkStroke(
            id: InkStroke.newID(),
            t: Int64(Date().timeIntervalSince1970 * 1000),
            tool: "pen",
            style: style,
            color: MacPreferences.shared.activePenColorHex,
            size: MacPreferences.shared.activePenSize,
            pts: flat,
            straight: isStraight,
            _bakedSmooth: finalShape != nil ? true : !isStraight,
            _smoothLevel: isStraight ? 0 : 3,
            _sens: 1.0,
            _smartShape: finalShape?.kind,
            layerId: currentNewAnnotationLayerID(in: session.inkDoc)
        )
        var list = session.inkDoc.pages[slot.key] ?? []
        list.append(stroke)
        session.inkDoc.pages[slot.key] = list
        activePenOverlay?.appendStroke(stroke)
        pushUndo(.strokes(entries: [(pageKey: slot.key, added: [stroke], removed: [])]), on: session)
        scheduleSave(for: session)
    }

    // MARK: - Native macOS Dedicated Eraser Tool (Stroke & Pixel Cut)

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginEraseAt pagePoint: CGPoint, pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        cancelIdleCheckTimer()
        syncManager.cancelScheduledSync(for: session.relativePath)
        activeErasePageKey = res.slots[pageIndex].key
        activeEraseOriginals = []
        activeErasePieces = [:]
        activeEraseLastPt = pagePoint
        let dirty = applyMacEraseAt(pagePoint, pageKey: res.slots[pageIndex].key, in: session)
        if !dirty.isNull {
            let key = res.slots[pageIndex].key
            refreshMacOverlay(forPageKey: key, on: session, dirtyPageRect: dirty)
        }
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragEraseTo pagePoint: CGPoint, pageIndex: Int) {
        guard let session = activeReaderSession, let key = activeErasePageKey else { return }
        let radius = CGFloat(MacPreferences.shared.activeEraserRadius)
        var batchDirty = CGRect.null
        if let last = activeEraseLastPt {
            let dist = hypot(pagePoint.x - last.x, pagePoint.y - last.y)
            let steps = max(1, Int(ceil(dist / max(1.5, radius * 0.45))))
            for i in 1...steps {
                let frac = CGFloat(i) / CGFloat(steps)
                let pt = CGPoint(x: last.x + (pagePoint.x - last.x) * frac, y: last.y + (pagePoint.y - last.y) * frac)
                let d = applyMacEraseAt(pt, pageKey: key, in: session)
                if !d.isNull { batchDirty = batchDirty.union(d) }
            }
        } else {
            batchDirty = applyMacEraseAt(pagePoint, pageKey: key, in: session)
        }
        activeEraseLastPt = pagePoint
        if !batchDirty.isNull {
            refreshMacOverlay(forPageKey: key, on: session, dirtyPageRect: batchDirty)
        }
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndEraseOn pageIndex: Int) {
        defer {
            activeErasePageKey = nil
            activeEraseOriginals = []
            activeErasePieces = [:]
            activeEraseLastPt = nil
        }
        guard let session = activeReaderSession, let key = activeErasePageKey else { return }
        let pieces = Array(activeErasePieces.values)
        if !activeEraseOriginals.isEmpty || !pieces.isEmpty {
            pushUndo(.strokes(entries: [(pageKey: key, added: pieces, removed: activeEraseOriginals)]), on: session)
            scheduleSave(for: session)
        }
    }

    private func applyMacEraseAt(_ pt: CGPoint, pageKey: String, in session: MacTabSession) -> CGRect {
        guard let list = session.inkDoc.pages[pageKey], !list.isEmpty else { return .null }
        let prefs = MacPreferences.shared
        let radius = CGFloat(prefs.activeEraserRadius)
        let hlOnly = prefs.eraseHlOnly
        let pixelMode = (prefs.eraserMode == "pixel")
        let hiddenLayers = StudyToolsEngine.hiddenLayerIDs(in: session.inkDoc)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        var kept: [InkStroke] = []
        kept.reserveCapacity(list.count)
        var changed = false
        var dirty = CGRect.null

        for s in list {
            if !hiddenLayers.isEmpty && hiddenLayers.contains(StudyToolsEngine.effectiveLayerID(s.layerId)) {
                kept.append(s)
                continue
            }
            if hlOnly && s.tool != "highlighter" {
                kept.append(s)
                continue
            }
            if !pixelMode {
                if StrokeGeometry.strokeHits(s, point: pt, radius: radius) {
                    let pad = CGFloat(s.size) * 2.0 + 8.0
                    dirty = dirty.union(s.boundingBox().insetBy(dx: -pad, dy: -pad))
                    if activeErasePieces[s.id] != nil {
                        activeErasePieces.removeValue(forKey: s.id)
                    } else {
                        session.inkDoc.deleted[s.id] = nowMs
                        activeEraseOriginals.append(s)
                    }
                    changed = true
                } else {
                    kept.append(s)
                }
            } else {
                if let pieces = StrokeGeometry.cutStroke(s, at: pt, radius: radius) {
                    let pad = CGFloat(s.size) * 2.0 + radius + 8.0
                    dirty = dirty.union(s.boundingBox().insetBy(dx: -pad, dy: -pad))
                    if activeErasePieces[s.id] != nil {
                        activeErasePieces.removeValue(forKey: s.id)
                    } else {
                        session.inkDoc.deleted[s.id] = nowMs
                        activeEraseOriginals.append(s)
                    }
                    for pc in pieces {
                        activeErasePieces[pc.id] = pc
                        kept.append(pc)
                    }
                    changed = true
                } else {
                    kept.append(s)
                }
            }
        }

        if changed {
            if kept.isEmpty { session.inkDoc.pages.removeValue(forKey: pageKey) }
            else { session.inkDoc.pages[pageKey] = kept }
            return dirty
        }
        return .null
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestToolMode mode: MacToolMode) {
        setToolMode(mode)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestStepToolSize delta: Int) {
        stepActiveToolSize(delta: delta)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddNoteAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        let fresh = makeNewTextBox(at: pagePoint, slot: slot, isHobonichi: res.isHobonichi)
        openTextBoxEditor(for: fresh, original: nil, on: overlay)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestNamePageAt pageIndex: Int) {
        presentNamePageDialog(forPageIndex: pageIndex)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddTapeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        let w = min(160.0, max(60.0, Double(slot.size.width) * 0.25))
        let h = 24.0
        let x = max(6.0, min(Double(slot.size.width) - w - 6.0, Double(pagePoint.x) - w * 0.5))
        let y = max(6.0, min(Double(slot.size.height) - h - 6.0, Double(pagePoint.y) - h * 0.5))
        let item = StudyTapeItem(x: x, y: y, w: w, h: h, color: MacPreferences.shared.activeTapeColorHex)
        commitNewTape(item, for: slot, on: session, overlay: overlay)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestRevealAllTapeAt pageIndex: Int) {
        setAllTape(revealed: true, pageIndex: pageIndex)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestCoverAllTapeAt pageIndex: Int) {
        setAllTape(revealed: false, pageIndex: pageIndex)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestToggleExtendedMarginAt pageIndex: Int) {
        toggleExtendedMargin(pageIndex: pageIndex)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestTogglePinAt pageIndex: Int) {
        togglePinPage(pageIndex: pageIndex)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginTapeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        activeTapeStartPt = pagePoint
        activeTapeCurrentPt = pagePoint
        activeTapeOverlay = overlay
        activeTapePageIndex = pageIndex
        overlay.updateLiveTapeRect(CGRect(origin: pagePoint, size: .zero), colorHex: MacPreferences.shared.activeTapeColorHex)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragTapeTo pagePoint: CGPoint, pageIndex: Int) {
        guard let start = activeTapeStartPt, let ov = activeTapeOverlay, activeTapePageIndex == pageIndex else { return }
        activeTapeCurrentPt = pagePoint
        let r = CGRect(
            x: min(start.x, pagePoint.x),
            y: min(start.y, pagePoint.y),
            width: abs(pagePoint.x - start.x),
            height: abs(pagePoint.y - start.y)
        )
        ov.updateLiveTapeRect(r, colorHex: MacPreferences.shared.activeTapeColorHex)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndTapeOn pageIndex: Int) {
        defer {
            activeTapeOverlay?.clearLiveHighlight()
            activeTapeStartPt = nil
            activeTapeCurrentPt = nil
            activeTapeOverlay = nil
            activeTapePageIndex = nil
        }
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count,
              let start = activeTapeStartPt, let end = activeTapeCurrentPt,
              let ov = activeTapeOverlay else { return }
        let slot = res.slots[pageIndex]
        let w = max(24.0, abs(Double(end.x - start.x)))
        let h = max(14.0, abs(Double(end.y - start.y)))
        let x = (abs(end.x - start.x) < 6) ? max(6.0, Double(start.x) - 40.0) : Double(min(start.x, end.x))
        let y = (abs(end.y - start.y) < 6) ? max(6.0, Double(start.y) - 10.0) : Double(min(start.y, end.y))
        let finalW = (abs(end.x - start.x) < 6) ? 100.0 : w
        let finalH = (abs(end.y - start.y) < 6) ? 22.0 : h
        let item = StudyTapeItem(x: x, y: y, w: finalW, h: finalH, color: MacPreferences.shared.activeTapeColorHex)
        commitNewTape(item, for: slot, on: session, overlay: ov)
    }

    private func commitNewTape(_ item: StudyTapeItem, for slot: PageSlot, on session: MacTabSession, overlay: MacPageOverlayView) {
        var list = session.inkDoc.tapes[slot.key] ?? []
        list.append(item)
        session.inkDoc.tapes[slot.key] = list
        session.inkDoc.updated = max(session.inkDoc.updated, item.t)
        pushUndo(.tapes(pageKey: slot.key, added: [item], removed: []), on: session)
        refreshMacOverlay(forPageKey: slot.key, on: session, dirtyPageRect: item.rect().insetBy(dx: -8, dy: -8))
        sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
        scheduleSave(for: session)
    }

    private func setAllTapeOnCurrentPage(revealed: Bool) {
        setAllTape(revealed: revealed, pageIndex: canvasView.currentPageIndex)
    }

    private func setAllTape(revealed: Bool, pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        let prev = session.inkDoc.tapes[slot.key] ?? []
        guard StudyToolsEngine.setAllTapeRevealed(revealed, onPageKey: slot.key, in: &session.inkDoc) > 0 else { return }
        let next = session.inkDoc.tapes[slot.key] ?? []
        pushUndo(.tapes(pageKey: slot.key, added: next, removed: prev), on: session)
        refreshMacOverlay(forPageKey: slot.key, on: session)
        scheduleSave(for: session)
    }

    private func toggleExtendedMargin(pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count, let url = session.pdfURL else { return }
        let slot = res.slots[pageIndex]
        _ = StudyToolsEngine.toggleExtendedMargin(forPageKey: slot.key, in: &session.inkDoc)
        var docCopy = session.inkDoc
        if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
            session.inkDoc = docCopy
            applyVirtualResult(rebuilt, to: session, preservePageIndex: pageIndex)
            scheduleSave(for: session)
        }
    }

    private func togglePinPage(pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        _ = StudyToolsEngine.togglePinnedPage(forPageKey: slot.key, in: &session.inkDoc)
        updatePinnedPagesBar()
        sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
        scheduleSave(for: session)
    }

    private func presentLayersMenu() {
        guard let session = activeReaderSession else { return }
        _ = StudyToolsEngine.ensureDefaultLayerIfEmpty(in: &session.inkDoc)
        let menu = NSMenu(title: "Annotation Layers")
        let sorted = session.inkDoc.layers.sorted { $0.order < $1.order }
        for ly in sorted {
            let title = ly.id == activeLayerID ? "● \(ly.name) (Active)" : ly.name
            let visItem = NSMenuItem(title: title, action: #selector(layerToggleVisibilityClicked(_:)), keyEquivalent: "")
            visItem.representedObject = ly.id
            visItem.state = ly.visible ? .on : .off
            visItem.target = self
            menu.addItem(visItem)

            let actItem = NSMenuItem(title: "    Draw on \"\(ly.name)\"", action: #selector(layerSetActiveClicked(_:)), keyEquivalent: "")
            actItem.representedObject = ly.id
            actItem.state = (ly.id == activeLayerID) ? .on : .off
            actItem.target = self
            menu.addItem(actItem)
        }
        menu.addItem(.separator())
        let addItem = NSMenuItem(title: "+ New Layer…", action: #selector(layerAddClicked), keyEquivalent: "")
        addItem.target = self
        menu.addItem(addItem)
        if let active = sorted.first(where: { $0.id == activeLayerID }) {
            let renItem = NSMenuItem(title: "Rename \"\(active.name)\"…", action: #selector(layerRenameClicked), keyEquivalent: "")
            renItem.target = self
            menu.addItem(renItem)
            if sorted.count > 1 {
                let delItem = NSMenuItem(title: "Delete \"\(active.name)\" (Keep Ink)", action: #selector(layerDeleteKeepClicked), keyEquivalent: "")
                delItem.target = self
                menu.addItem(delItem)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: optionsBar.bounds.maxX - 80, y: 0), in: optionsBar)
    }

    @objc private func layerToggleVisibilityClicked(_ sender: NSMenuItem) {
        guard let session = activeReaderSession, let id = sender.representedObject as? String else { return }
        StudyToolsEngine.toggleLayerVisibility(id: id, in: &session.inkDoc)
        canvasView.refreshAllMountedOverlays()
        scheduleSave(for: session)
    }

    @objc private func layerSetActiveClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        activeLayerID = id
    }

    @objc private func layerAddClicked() {
        guard let session = activeReaderSession else { return }
        let alert = NSAlert()
        alert.messageText = "New Annotation Layer"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.placeholderString = "Layer name (e.g. Exam Prep)"
        alert.accessoryView = tf
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let layer = StudyToolsEngine.addLayer(name: tf.stringValue, to: &session.inkDoc)
            activeLayerID = layer.id
            scheduleSave(for: session)
        }
    }

    @objc private func layerRenameClicked() {
        guard let session = activeReaderSession,
              let cur = session.inkDoc.layers.first(where: { $0.id == activeLayerID }) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Layer"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.stringValue = cur.name
        alert.accessoryView = tf
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            StudyToolsEngine.renameLayer(id: cur.id, to: tf.stringValue, in: &session.inkDoc)
            scheduleSave(for: session)
        }
    }

    @objc private func layerDeleteKeepClicked() {
        guard let session = activeReaderSession else { return }
        StudyToolsEngine.deleteLayer(id: activeLayerID, moveContentsToFallback: true, in: &session.inkDoc)
        activeLayerID = session.inkDoc.layers.first?.id ?? StudyToolsEngine.defaultLayerID
        canvasView.refreshAllMountedOverlays()
        scheduleSave(for: session)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didSingleClickInReadModeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return false }
        let slot = res.slots[pageIndex]

        // -1. Interactive Page Deep Link pill jump (pushes current page onto JumpBackStack!)
        if let links = session.inkDoc.links[slot.key],
           let lIdx = StudyToolsEngine.hitTestDeepLink(at: pagePoint, in: links) {
            followDeepLink(links[lIdx], fromSession: session, fromSlot: slot, fromPageNumber: pageIndex + 1)
            return true
        }

        // 0. Interactive Study Tape peek/cover toggle (topmost strip first!)
        if let tapes = session.inkDoc.tapes[slot.key],
           let hitIdx = StudyTapeItem.hitTest(at: pagePoint, in: tapes) {
            let oldItem = tapes[hitIdx]
            if let updated = StudyToolsEngine.toggleTapeReveal(id: oldItem.id, onPageKey: slot.key, in: &session.inkDoc) {
                pushUndo(.tapes(pageKey: slot.key, added: [updated], removed: [oldItem]), on: session)
                refreshMacOverlay(forPageKey: slot.key, on: session, dirtyPageRect: oldItem.rect().insetBy(dx: -8, dy: -8))
                scheduleSave(for: session)
                return true
            }
        }

        // 1. Check clickable checkboxes inside any visible InkTextBox on this page (skip hidden layers!)
        let visBoxes = StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: session.inkDoc)
        if !visBoxes.isEmpty, let rawBoxes = session.inkDoc.texts[slot.key] {
            for box in visBoxes.reversed() {
                if let updated = ChecklistNoteHelper.toggleCheckbox(at: pagePoint, in: box),
                   let rawIdx = rawBoxes.firstIndex(where: { $0.id == box.id }) {
                    var next = rawBoxes
                    next[rawIdx] = updated
                    session.inkDoc.texts[slot.key] = next
                    session.inkDoc.updated = max(session.inkDoc.updated, updated.t)
                    pushUndo(.texts(pageKey: slot.key, added: [updated], removed: [box]), on: session)
                    refreshMacOverlay(
                        forPageKey: slot.key,
                        on: session,
                        dirtyPageRect: box.measuredRect().union(updated.measuredRect()).insetBy(dx: -8, dy: -8)
                    )
                    scheduleSave(for: session)
                    return true
                }
            }
        }

        // 2. Interactive Hobonichi Index / Mini-Calendar hit-testing
        if res.isHobonichi,
           let target = HobonichiEngine.hitTestSpread(at: pagePoint, slot: slot, doc: session.inkDoc, allSlots: res.slots, isHobo: true) {
            handleHobonichiTapTarget(target, in: session)
            return true
        }
        return false
    }

    private func handleHobonichiTapTarget(_ target: HoboTapTarget, in session: MacTabSession) {
        guard let res = session.virtualResult else { return }
        switch target {
        case .index:
            jumpToHobonichiIndex()
        case .slotKey(let key):
            if let idx = res.slotIndexByKey[key] {
                canvasView.goToPage(at: idx, triggerSettle: true)
            }
        case .month(let ym):
            if let mIdx = res.slots.firstIndex(where: { $0.blank?.kind == "hobo-month" && $0.blank?.ym == ym }) {
                canvasView.goToPage(at: mIdx, triggerSettle: true)
                return
            }
            if let wIdx = res.slots.firstIndex(where: { $0.blank?.kind == "hobo-week" && ($0.blank?.monday ?? "").hasPrefix(ym) }) {
                canvasView.goToPage(at: wIdx, triggerSettle: true)
                return
            }
            // Auto-create the tapped month spread if not present yet
            let d = HobonichiEngine.parseDate(ym)
            let entries = HobonichiEngine.buildPlannerEntries(startDate: d, numWeeks: 1, existingBlanks: session.inkDoc.blanks, startNotePages: 0)
            if !entries.isEmpty, let url = session.pdfURL {
                for b in entries { session.inkDoc.blanks[b.id] = b }
                session.inkDoc.updated = max(session.inkDoc.updated, Int64(Date().timeIntervalSince1970 * 1000))
                var docCopy = session.inkDoc
                if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                    session.inkDoc = docCopy
                    let targetIdx = rebuilt.slots.firstIndex(where: { $0.blank?.kind == "hobo-month" && $0.blank?.ym == ym }) ?? 0
                    applyVirtualResult(rebuilt, to: session, preservePageIndex: targetIdx)
                    scheduleSave(for: session)
                }
            }
        }
    }

    private func jumpToHobonichiIndex() {
        guard let session = activeReaderSession, let res = session.virtualResult, res.isHobonichi else { return }
        canvasView.goToPage(at: 0, triggerSettle: true)
    }

    @objc func jumpToTodayJournalAction() {
        let targetSession: MacTabSession?
        if let active = activeReaderSession, active.virtualResult?.isHobonichi == true {
            targetSession = active
        } else if let openHobo = tabs.first(where: { !$0.isLibrary && $0.virtualResult?.isHobonichi == true }) {
            switchToTab(id: openHobo.id)
            targetSession = openHobo
        } else if let firstHobo = vault.pdfs.first(where: { $0.isHobonichi }) {
            openPDFTab(at: firstHobo.url, relativePath: firstHobo.relativePath)
            return
        } else {
            return
        }
        guard let session = targetSession, let url = session.pdfURL else { return }
        let ensured = HobonichiEngine.ensureCurrentWeek(in: &session.inkDoc)
        if ensured.addedAny {
            var docCopy = session.inkDoc
            if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                session.inkDoc = docCopy
                let idx = rebuilt.slotIndexByKey[ensured.targetKey] ?? 0
                applyVirtualResult(rebuilt, to: session, preservePageIndex: idx)
                scheduleSave(for: session)
                return
            }
        }
        if let idx = session.virtualResult?.slotIndexByKey[ensured.targetKey] {
            canvasView.goToPage(at: idx, triggerSettle: true)
        }
    }

    private func toggleHobonichiNotes() {
        guard let session = activeReaderSession, let res = session.virtualResult, res.isHobonichi else { return }
        let cur = max(0, min(res.slots.count - 1, canvasView.currentPageIndex))
        let kind = HobonichiEngine.slotKind(for: res.slots[cur], isHobo: true)
        if kind == "hobo-notes" {
            canvasView.goToPage(at: max(0, min(res.slots.count - 1, lastNonNotesPageIndex)), triggerSettle: true)
        } else {
            lastNonNotesPageIndex = cur
            if let nIdx = res.slots.firstIndex(where: { $0.pdfN == 2 || $0.blank?.kind == "hobo-notes" }) {
                canvasView.goToPage(at: nIdx, triggerSettle: true)
            }
        }
    }

    private func expandHobonichiWeeks(_ count: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult, res.isHobonichi, let url = session.pdfURL else { return }
        let cal = HobonichiEngine.calendar
        let existingMondays = session.inkDoc.blanks.values.compactMap { $0.kind == "hobo-week" ? $0.monday : nil }.sorted()
        let startDate: Date
        if let last = existingMondays.last {
            startDate = cal.date(byAdding: .day, value: 7, to: HobonichiEngine.parseDate(last)) ?? Date()
        } else {
            startDate = Date()
        }
        let added = HobonichiEngine.buildPlannerEntries(startDate: startDate, numWeeks: count, existingBlanks: session.inkDoc.blanks, startNotePages: 0)
        guard !added.isEmpty else { return }
        for b in added { session.inkDoc.blanks[b.id] = b }
        session.inkDoc.updated = max(session.inkDoc.updated, Int64(Date().timeIntervalSince1970 * 1000))
        let keepIdx = canvasView.currentPageIndex
        var docCopy = session.inkDoc
        if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
            session.inkDoc = docCopy
            applyVirtualResult(rebuilt, to: session, preservePageIndex: min(keepIdx, max(0, rebuilt.slots.count - 1)))
            scheduleSave(for: session)
        }
    }

    private func addHobonichiBackNotes() {
        guard let session = activeReaderSession, let res = session.virtualResult, res.isHobonichi, let url = session.pdfURL else { return }
        var maxNum = 1
        for b in session.inkDoc.blanks.values where b.kind == "hobo-notes" {
            maxNum = max(maxNum, b.noteNum ?? 1)
        }
        let nextNum = maxNum + 1
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var b = BlankPage(
            id: "hn-\(nextNum)",
            anchor: 2,
            parent: "2",
            ord: nextNum,
            w: Double(HobonichiEngine.pageWidth),
            h: Double(HobonichiEngine.pageHeight),
            t: nowMs
        )
        b.kind = "hobo-notes"
        b.noteNum = nextNum
        session.inkDoc.blanks[b.id] = b
        session.inkDoc.updated = max(session.inkDoc.updated, nowMs)
        var docCopy = session.inkDoc
        if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
            session.inkDoc = docCopy
            let idx = rebuilt.slotIndexByKey["b:\(b.id)"] ?? max(0, rebuilt.slots.count - 1)
            applyVirtualResult(rebuilt, to: session, preservePageIndex: idx)
            scheduleSave(for: session)
        }
    }

    @objc func nameCurrentPageAction() {
        presentNamePageDialog(forPageIndex: canvasView.currentPageIndex)
    }

    private func presentNamePageDialog(forPageIndex pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        let existing = DocumentNoteSearch.getPageTitleAndTag(for: slot, in: session.inkDoc)

        let alert = NSAlert()
        alert.messageText = "Name / Tag Page \(pageIndex + 1)"
        alert.informativeText = "Titles and #tags appear in Search, Bookmarks, Command Palette, and the Hobonichi Master Index."

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 64))
        let titleField = NSTextField(frame: NSRect(x: 0, y: 34, width: 320, height: 24))
        titleField.placeholderString = "Page title (e.g. Cardiology Summary)"
        titleField.stringValue = existing.title
        let tagField = NSTextField(frame: NSRect(x: 0, y: 4, width: 320, height: 24))
        tagField.placeholderString = "#tags (e.g. #study #exam)"
        tagField.stringValue = existing.tag
        container.addSubview(titleField)
        container.addSubview(tagField)
        alert.accessoryView = container
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = titleField

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        DocumentNoteSearch.setPageTitleAndTag(
            title: titleField.stringValue,
            tag: tagField.stringValue,
            for: slot,
            in: &session.inkDoc
        )
        if res.isHobonichi {
            canvasView.refreshHobonichiSnapshot(
                doc: session.inkDoc,
                slots: res.slots,
                invalidatedIndices: Array(Set([0, pageIndex]))
            )
        }
        sidebarVC.updateBookmarks(currentBookmarkItems(for: session))
        updateHobonichiRibbonState()
        updatePageIndicatorAndBookmarkUI()
        scheduleSave(for: session)
    }

    @objc func quickCaptureAction() {
        let hoboPDFs = vault.pdfs.filter { $0.isHobonichi }
        guard !hoboPDFs.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "No Hobonichi Journal Found"
            alert.informativeText = "Create a Hobonichi Weeks journal in your Library first to use Quick Daily Capture."
            alert.addButton(withTitle: "New Hobonichi Journal…")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                showLibraryTab(focusSearch: false)
                libraryVC.createJournalFromShortcut()
            }
            return
        }

        let alert = NSAlert()
        alert.messageText = "Quick Daily Capture"
        alert.informativeText = "Appends a line-snapped note to today's Hobonichi Week spread without leaving your current tab."

        let hasPicker = hoboPDFs.count > 1
        let panelH: CGFloat = hasPicker ? 118 : 86
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: panelH))
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: panelH - 28, width: 380, height: 24))
        if hasPicker {
            for item in hoboPDFs { popup.addItem(withTitle: item.name) }
            if let activeRel = activeReaderSession?.relativePath,
               let idx = hoboPDFs.firstIndex(where: { $0.relativePath == activeRel }) {
                popup.selectItem(at: idx)
            }
            container.addSubview(popup)
        }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: hasPicker ? 82 : 84))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let tv = NSTextView(frame: scroll.bounds)
        tv.font = NSFont.systemFont(ofSize: 13)
        tv.isRichText = false
        scroll.documentView = tv
        container.addSubview(scroll)

        alert.accessoryView = container
        alert.addButton(withTitle: "Capture to Today")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = tv

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let noteText = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !noteText.isEmpty else { return }
        let chosen = hoboPDFs[hasPicker ? max(0, min(hoboPDFs.count - 1, popup.indexOfSelectedItem)) : 0]

        // If the target journal is already open in a tab, update it in memory & save cleanly via serial saveQueue
        if let openSession = tabs.first(where: { !$0.isLibrary && $0.relativePath.lowercased() == chosen.relativePath.lowercased() }),
           let url = openSession.pdfURL {
            let res = HobonichiEngine.appendQuickCapture(noteText, into: &openSession.inkDoc)
            if res.addedSpreads {
                var docCopy = openSession.inkDoc
                if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                    openSession.inkDoc = docCopy
                    openSession.virtualResult = rebuilt
                    if activeTabID == openSession.id {
                        let curIdx = canvasView.currentPageIndex
                        applyVirtualResult(rebuilt, to: openSession, preservePageIndex: curIdx)
                    }
                }
            } else if activeTabID == openSession.id {
                let boxes = openSession.inkDoc.texts[res.targetKey] ?? []
                canvasView.refreshOverlay(forPageKey: res.targetKey, strokes: openSession.inkDoc.pages[res.targetKey] ?? [], textBoxes: boxes)
                if let vr = openSession.virtualResult, vr.isHobonichi {
                    var invalid = [0]
                    if let idx = vr.slotIndexByKey[res.targetKey] { invalid.append(idx) }
                    canvasView.refreshHobonichiSnapshot(doc: openSession.inkDoc, slots: vr.slots, invalidatedIndices: invalid)
                }
            }
            scheduleSave(for: openSession)
            return
        }

        // Otherwise append directly on the serial saveQueue + trigger Drive sync without switching tabs!
        let targetURL = chosen.url
        let rel = chosen.relativePath
        saveQueue.async { [weak self] in
            var loaded = InkDocument.load(for: targetURL)
            if loaded.name.isEmpty { loaded.name = rel }
            _ = HobonichiEngine.appendQuickCapture(noteText, into: &loaded)
            do {
                try loaded.save(for: targetURL)
                let savedSnapshot = loaded
                Task { @MainActor [weak self] in
                    self?.syncManager.scheduleBookSync(
                        pdfURL: targetURL,
                        relativePath: rel,
                        delaySeconds: 0.4,
                        localDocProvider: { savedSnapshot },
                        onMerged: { merged in
                            DispatchQueue.global(qos: .utility).async {
                                var m = merged
                                m.name = rel
                                try? m.save(for: targetURL)
                            }
                        }
                    )
                }
            } catch {
                NSLog("[PencilInkMac] Quick capture save failed for %@: %@", rel, error.localizedDescription)
            }
        }
    }

    func zeroCanvasDidRequestToggleBookmark(_ view: MacZeroScrollCanvasView) {
        toggleBookmarkAction()
    }

    func zeroCanvasDidRequestFitToWidth(_ view: MacZeroScrollCanvasView) {
        zoomToFitAction()
    }

    func stepActiveToolSize(delta: Int) {
        let prefs = MacPreferences.shared
        switch canvasView.toolMode {
        case .pen:
            prefs.penSizeIndex = max(0, min(prefs.penSizes.count - 1, prefs.penSizeIndex + delta))
        case .highlighter:
            prefs.hlSizeIndex = max(0, min(prefs.hlSizes.count - 1, prefs.hlSizeIndex + delta))
        case .eraser:
            prefs.eraserSizeIndex = max(0, min(prefs.eraserSizes.count - 1, prefs.eraserSizeIndex + delta))
        case .textBox:
            prefs.textSize = max(8, min(72, prefs.textSize + Double(delta * 2)))
            if activeTextEditor != nil {
                updateActiveTextBoxStyle()
            }
        case .read, .studyTape, .lasso:
            break
        }
        optionsBar.syncFromPreferences()
        optionsBar.update(for: canvasView.toolMode, hasActiveTextBox: activeTextEditor != nil)
    }

    @objc func showCommandPaletteAction() {
        if !commandPaletteView.isHidden {
            commandPaletteView.dismiss()
            return
        }
        let hasDoc = (activeReaderSession != nil)
        let maxP = activeReaderSession?.virtualResult?.slots.count
        var candidates = CommandPaletteEngine.defaultActions(hasOpenDocument: hasDoc, isPadPlatform: false)

        for tab in tabs where !tab.isLibrary {
            candidates.append(CommandPaletteCandidate(
                id: "tab:\(tab.id)",
                title: tab.title,
                subtitle: "Open Tab",
                iconName: "doc.text.fill",
                shortcutHint: "",
                target: .openTab(tab.id),
                category: .tab,
                keywords: tab.relativePath,
                baseBoost: 20
            ))
        }
        if let active = activeReaderSession, let res = active.virtualResult {
            let noteHits = DocumentNoteSearch.namedEntries(doc: active.inkDoc, slots: res.slots, isHobonichi: res.isHobonichi)
            candidates.append(contentsOf: CommandPaletteEngine.noteCandidates(from: noteHits))
        }
        for pdf in vault.pdfs {
            candidates.append(CommandPaletteCandidate(
                id: "book:\(pdf.relativePath)",
                title: pdf.name,
                subtitle: pdf.relativeFolder.isEmpty ? (pdf.isHobonichi ? "Hobonichi Journal" : "Vault Root") : pdf.relativeFolder,
                iconName: pdf.isHobonichi ? "calendar" : "doc.text",
                shortcutHint: "",
                target: .openBook(relativePath: pdf.relativePath),
                category: .book,
                keywords: pdf.relativePath,
                baseBoost: vault.isFavorite(pdf.relativePath) ? 15 : 0
            ))
        }
        commandPaletteView.present(candidates: candidates, maxPageCount: maxP)
    }

    private func restoreFocusAfterPaletteDismiss() {
        if activeReaderSession != nil {
            window?.makeFirstResponder(canvasView)
        } else {
            libraryVC.focusContentListOrGrid()
        }
    }

    private func executeCommandPaletteTarget(_ target: CommandPaletteTarget) {
        switch target {
        case .goToPage(let pageNum):
            if let res = activeReaderSession?.virtualResult {
                let idx = max(0, min(res.slots.count - 1, pageNum - 1))
                canvasView.goToPage(at: idx, triggerSettle: true)
            }
            window?.makeFirstResponder(canvasView)
        case .openTab(let id):
            switchToTab(id: id)
        case .openBook(let relPath):
            let low = relPath.lowercased()
            if let pdf = vault.pdfs.first(where: { $0.relativePath.lowercased() == low }) {
                vault.recordRecentlyOpened(pdf.relativePath)
                openPDFTab(at: pdf.url, relativePath: pdf.relativePath)
            }
        case .newRuledNotebook:
            showLibraryTab(focusSearch: false)
            libraryVC.createNotebookFromShortcut()
        case .newHobonichiJournal:
            showLibraryTab(focusSearch: false)
            libraryVC.createJournalFromShortcut()
        case .toggleBookmark:
            toggleBookmarkAction()
            window?.makeFirstResponder(canvasView)
        case .fitToWidth:
            zoomToFitAction()
            window?.makeFirstResponder(canvasView)
        case .switchTool(let name):
            switch name {
            case "read": setToolMode(.read)
            case "pen": setToolMode(.pen)
            case "highlight": setToolMode(.highlighter)
            case "eraser": setToolMode(.eraser)
            case "text": setToolMode(.textBox)
            case "tape": setToolMode(.studyTape)
            case "lasso": setToolMode(.lasso)
            default: break
            }
            window?.makeFirstResponder(canvasView)
        case .syncNow:
            syncNowAction()
        case .quickCapture:
            quickCaptureAction()
        case .toggleExtendedMargin:
            toggleExtendedMargin(pageIndex: canvasView.currentPageIndex)
        case .revealAllTape:
            setAllTapeOnCurrentPage(revealed: true)
        case .coverAllTape:
            setAllTapeOnCurrentPage(revealed: false)
        case .togglePinPage:
            togglePinPage(pageIndex: canvasView.currentPageIndex)
        case .manageLayers:
            presentLayersMenu()
        case .pasteImage:
            _ = pasteFromClipboardAction()
        case .addPageLink:
            promptAddDeepLink(at: CGPoint(x: 42, y: 52), pageIndex: canvasView.currentPageIndex)
        case .pinExcerptCard:
            pinExcerptSnapshot(around: nil, pageIndex: canvasView.currentPageIndex)
        case .jumpBack:
            _ = jumpBackIfPossible()
        case .openPageOverview:
            presentPageOverviewSheet()
        case .toggleSplitView:
            toggleSplitViewAction()
        case .swapSplitPanes:
            swapSplitPanesAction()
        case .closeSplitView:
            closeSplitView()
        }
    }

    func createNewRuledNotebookFromMenu() {
        showLibraryTab(focusSearch: false)
        libraryVC.createNotebookFromShortcut()
    }

    func createNewFolderFromMenu() {
        showLibraryTab(focusSearch: false)
        libraryVC.createFolderFromShortcut()
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, canSwipeToTabDelta delta: Int) -> Bool {
        guard let idx = tabs.firstIndex(where: { $0.id == activeTabID }) else { return false }
        let target = idx + delta
        return target >= 0 && target < tabs.count
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didSwipeToTabDelta delta: Int) {
        guard let idx = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        let target = idx + delta
        guard target >= 0 && target < tabs.count else { return }
        switchToTabAtIndex(target)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginHighlightAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        cancelIdleCheckTimer()
        syncManager.cancelScheduledSync(for: session.relativePath)
        activeHighlightSlot = res.slots[pageIndex]
        activeHighlightOverlay = overlay
        activeHighlightStart = pagePoint
        let pt = InkPoint(x: pagePoint.x, y: pagePoint.y, p: 0.5, t: CACurrentMediaTime())
        activeHighlightPoints = [pt]
        overlay.updateLiveHighlight(
            points: activeHighlightPoints,
            colorHex: MacPreferences.shared.activeHlColorHex,
            size: CGFloat(MacPreferences.shared.activeHlSize),
            straight: MacPreferences.shared.hlStraight
        )
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragHighlightTo pagePoint: CGPoint, pageIndex: Int, shiftHeld: Bool) {
        guard let overlay = activeHighlightOverlay else { return }
        let straight = MacPreferences.shared.hlStraight || shiftHeld
        let now = CACurrentMediaTime()
        if straight, let start = activeHighlightStart {
            var ex = pagePoint.x
            var ey = pagePoint.y
            let ang = atan2(abs(ey - start.y), abs(ex - start.x)) * 180.0 / CGFloat.pi
            if ang < 8.0 { ey = start.y }
            else if ang > 82.0 { ex = start.x }
            if activeHighlightPoints.count == 2,
               hypot(ex - activeHighlightPoints[1].x, ey - activeHighlightPoints[1].y) < 0.75 {
                return
            }
            activeHighlightPoints = [
                InkPoint(x: start.x, y: start.y, p: 0.5, t: now - 0.01),
                InkPoint(x: ex, y: ey, p: 0.5, t: now)
            ]
        } else {
            if let last = activeHighlightPoints.last, hypot(pagePoint.x - last.x, pagePoint.y - last.y) < 1.0 { return }
            activeHighlightPoints.append(InkPoint(x: pagePoint.x, y: pagePoint.y, p: 0.5, t: now))
        }
        overlay.updateLiveHighlight(
            points: activeHighlightPoints,
            colorHex: MacPreferences.shared.activeHlColorHex,
            size: CGFloat(MacPreferences.shared.activeHlSize),
            straight: straight
        )
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndHighlightOn pageIndex: Int) {
        defer {
            activeHighlightOverlay?.clearLiveHighlight()
            activeHighlightOverlay = nil
            activeHighlightSlot = nil
            activeHighlightStart = nil
            activeHighlightPoints.removeAll(keepingCapacity: true)
        }
        guard let session = activeReaderSession, let slot = activeHighlightSlot, !activeHighlightPoints.isEmpty else { return }
        var flat: [Double] = []
        flat.reserveCapacity(activeHighlightPoints.count * 3)
        for p in activeHighlightPoints {
            flat.append((Double(p.x) * 100).rounded() / 100)
            flat.append((Double(p.y) * 100).rounded() / 100)
            flat.append(0.5)
        }
        let stroke = InkStroke(
            id: InkStroke.newID(),
            t: Int64(Date().timeIntervalSince1970 * 1000),
            tool: "highlighter",
            style: "ball",
            color: MacPreferences.shared.activeHlColorHex,
            size: MacPreferences.shared.activeHlSize,
            pts: flat,
            straight: MacPreferences.shared.hlStraight || activeHighlightPoints.count == 2,
            _bakedSmooth: false,
            _smoothLevel: 0,
            _sens: 1.0,
            _smartShape: nil,
            layerId: currentNewAnnotationLayerID(in: session.inkDoc)
        )
        var list = session.inkDoc.pages[slot.key] ?? []
        list.append(stroke)
        session.inkDoc.pages[slot.key] = list
        activeHighlightOverlay?.appendStroke(stroke)
        pushUndo(.strokes(entries: [(pageKey: slot.key, added: [stroke], removed: [])]), on: session)
        scheduleSave(for: session)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEraseHighlightAt pagePoint: CGPoint, pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        guard let list = session.inkDoc.pages[slot.key], !list.isEmpty else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var dirty = CGRect.null
        var removed: [InkStroke] = []
        var kept: [InkStroke] = []
        for s in list {
            if s.tool == "highlighter" && StrokeGeometry.strokeHits(s, point: pagePoint, radius: 10.0) {
                let pad = CGFloat(s.size) * 2.0 + 8.0
                dirty = dirty.union(s.boundingBox().insetBy(dx: -pad, dy: -pad))
                session.inkDoc.deleted[s.id] = nowMs
                removed.append(s)
            } else {
                kept.append(s)
            }
        }
        if !removed.isEmpty {
            if kept.isEmpty { session.inkDoc.pages.removeValue(forKey: slot.key) }
            else { session.inkDoc.pages[slot.key] = kept }
            canvasView.refreshOverlay(
                forPageKey: slot.key,
                strokes: kept,
                textBoxes: session.inkDoc.texts[slot.key] ?? [],
                dirtyPageRect: dirty
            )
            pushUndo(.strokes(entries: [(pageKey: slot.key, added: [], removed: removed)]), on: session)
            scheduleSave(for: session)
        }
    }

    private func makeNewTextBox(at pagePoint: CGPoint, slot: PageSlot, isHobonichi: Bool) -> InkTextBox {
        let prefs = MacPreferences.shared
        let placement = TemplateLineGrid.placement(for: pagePoint, slot: slot, isHobonichi: isHobonichi)
        return InkTextBox(
            x: Double(placement.origin.x),
            y: Double(placement.origin.y),
            w: placement.width,
            text: "",
            fontSize: placement.recommendedFontSize ?? prefs.textSize,
            color: prefs.activeTextColorHex,
            fontName: prefs.textFont,
            bold: prefs.textBold,
            bgColor: prefs.textBgHex.isEmpty ? nil : prefs.textBgHex,
            lineHeight: placement.lineHeight,
            layerId: activeReaderSession.flatMap { currentNewAnnotationLayerID(in: $0.inkDoc) }
        )
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDoubleClickInReadModeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return false }
        let slot = res.slots[pageIndex]
        let existing = StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: session.inkDoc)
        for tb in existing.reversed() {
            if tb.measuredRect().insetBy(dx: -6, dy: -6).contains(pagePoint) {
                openTextBoxEditor(for: tb, original: tb, on: overlay)
                return true
            }
        }
        // Let double-clicking real PDF text select words normally.
        if let pdfPage = res.document.page(at: pageIndex) {
            let pdfPt = CGPoint(x: pagePoint.x, y: slot.size.height - pagePoint.y)
            if let word = pdfPage.selectionForWord(at: pdfPt)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !word.isEmpty {
                return false
            }
        }
        let fresh = makeNewTextBox(at: pagePoint, slot: slot, isHobonichi: res.isHobonichi)
        openTextBoxEditor(for: fresh, original: nil, on: overlay)
        return true
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didClickTextBoxAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        let existing = StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: session.inkDoc)
        for tb in existing.reversed() {
            if tb.measuredRect().insetBy(dx: -6, dy: -6).contains(pagePoint) {
                openTextBoxEditor(for: tb, original: tb, on: overlay)
                return
            }
        }

        let fresh = makeNewTextBox(at: pagePoint, slot: slot, isHobonichi: res.isHobonichi)
        openTextBoxEditor(for: fresh, original: nil, on: overlay)
    }

    // MARK: - Inline Text Box Lifecycle

    private func openTextBoxEditor(for box: InkTextBox, original: InkTextBox?, on overlay: MacPageOverlayView) {
        guard let session = activeReaderSession else { return }
        commitActiveTextBox()

        let prefs = MacPreferences.shared
        if let idx = prefs.textColors.firstIndex(where: { $0.caseInsensitiveCompare(box.color) == .orderedSame }) {
            prefs.textColorIndex = idx
        }
        prefs.textSize = box.fontSize
        prefs.textFont = box.fontName ?? "sans"
        prefs.textBold = (box.bold == true)
        prefs.textBgHex = box.bgColor ?? ""

        let editor = MacInlineTextBoxView(
            pageKey: overlay.slot.key,
            hostOverlay: overlay,
            box: box,
            originalBox: original,
            isHobonichi: session.virtualResult?.isHobonichi == true
        )
        editor.onChanged = { [weak self] _ in
            guard let self, let rel = self.activeReaderSession?.relativePath else { return }
            self.cancelIdleCheckTimer()
            self.syncManager.cancelScheduledSync(for: rel)
        }
        editor.onBoldToggled = { [weak self] isBold in
            guard let self else { return }
            MacPreferences.shared.textBold = isBold
            self.optionsBar.update(for: self.canvasView.toolMode, hasActiveTextBox: true)
        }
        editor.onCommitRequested = { [weak self] in
            self?.commitActiveTextBox()
        }

        cancelIdleCheckTimer()
        syncManager.cancelScheduledSync(for: session.relativePath)
        overlay.addSubview(editor)
        overlay.activeTextEditor = editor
        overlay.setHiddenTextBoxID(original?.id)
        activeTextEditor = editor
        updateOptionsBarVisibility()
        editor.focusEditor()
    }

    func updateActiveTextBoxStyle() {
        guard let ed = activeTextEditor else { return }
        let prefs = MacPreferences.shared
        ed.box.color = prefs.activeTextColorHex
        ed.box.fontSize = prefs.textSize
        ed.box.fontName = prefs.textFont
        ed.box.bold = prefs.textBold
        ed.box.bgColor = prefs.textBgHex.isEmpty ? nil : prefs.textBgHex
        ed.box.t = Int64(Date().timeIntervalSince1970 * 1000)
        ed.applyStylingAndLayout()
    }

    func commitActiveTextBox() {
        guard let ed = activeTextEditor else { return }
        activeTextEditor = nil
        let overlay = ed.hostOverlay
        overlay?.activeTextEditor = nil
        ed.removeFromSuperview()
        updateOptionsBarVisibility()

        guard let session = activeReaderSession else { return }
        let key = ed.pageKey
        let original = ed.originalBox
        var finalBox = ed.box
        let cleaned = finalBox.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = session.inkDoc.texts[key] ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        if cleaned.isEmpty {
            if let orig = original {
                list.removeAll { $0.id == orig.id }
                session.inkDoc.deleted[orig.id] = nowMs
                if list.isEmpty { session.inkDoc.texts.removeValue(forKey: key) }
                else { session.inkDoc.texts[key] = list }
                canvasView.refreshOverlay(forPageKey: key, strokes: session.inkDoc.pages[key] ?? [], textBoxes: list, hiddenTextBoxID: nil)
                pushUndo(.texts(pageKey: key, added: [], removed: [orig]), on: session)
                scheduleSave(for: session)
            } else {
                overlay?.setHiddenTextBoxID(nil)
            }
            window?.makeFirstResponder(canvasView)
            return
        }

        finalBox.t = nowMs
        if let orig = original {
            let changed = (orig.text != finalBox.text
                           || orig.x != finalBox.x || orig.y != finalBox.y || orig.w != finalBox.w
                           || orig.fontSize != finalBox.fontSize || orig.color != finalBox.color
                           || orig.fontName != finalBox.fontName || orig.bold != finalBox.bold
                           || orig.bgColor != finalBox.bgColor
                           || orig.lineHeight != finalBox.lineHeight)
            if changed {
                list.removeAll { $0.id == orig.id }
                list.append(finalBox)
                session.inkDoc.texts[key] = list
                refreshMacOverlay(forPageKey: key, on: session)
                pushUndo(.texts(pageKey: key, added: [finalBox], removed: [orig]), on: session)
                scheduleSave(for: session)
            } else {
                overlay?.setHiddenTextBoxID(nil)
            }
        } else {
            list.append(finalBox)
            session.inkDoc.texts[key] = list
            refreshMacOverlay(forPageKey: key, on: session)
            pushUndo(.texts(pageKey: key, added: [finalBox], removed: []), on: session)
            scheduleSave(for: session)
        }
        window?.makeFirstResponder(canvasView)
    }

    func duplicateActiveTextBox() {
        guard let session = activeReaderSession, let ed = activeTextEditor, let overlay = ed.hostOverlay else { return }
        var copy = ed.box
        let key = ed.pageKey
        commitActiveTextBox()
        guard !copy.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        copy.id = InkStroke.newID()
        copy.t = Int64(Date().timeIntervalSince1970 * 1000)
        copy.x = min(Double(overlay.slot.size.width) - copy.w - 6, copy.x + 16)
        copy.y = min(Double(overlay.slot.size.height) - 32, copy.y + 16)
        var list = session.inkDoc.texts[key] ?? []
        list.append(copy)
        session.inkDoc.texts[key] = list
        refreshMacOverlay(forPageKey: key, on: session)
        pushUndo(.texts(pageKey: key, added: [copy], removed: []), on: session)
        scheduleSave(for: session)
        openTextBoxEditor(for: copy, original: copy, on: overlay)
    }

    func deleteActiveTextBox() {
        guard let ed = activeTextEditor else { return }
        let key = ed.pageKey
        let orig = ed.originalBox
        let overlay = ed.hostOverlay
        activeTextEditor = nil
        overlay?.activeTextEditor = nil
        ed.removeFromSuperview()
        updateOptionsBarVisibility()

        if let session = activeReaderSession, let orig = orig {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            var list = session.inkDoc.texts[key] ?? []
            list.removeAll { $0.id == orig.id }
            session.inkDoc.deleted[orig.id] = nowMs
            if list.isEmpty { session.inkDoc.texts.removeValue(forKey: key) }
            else { session.inkDoc.texts[key] = list }
            refreshMacOverlay(forPageKey: key, on: session)
            pushUndo(.texts(pageKey: key, added: [], removed: [orig]), on: session)
            scheduleSave(for: session)
        } else {
            overlay?.setHiddenTextBoxID(nil)
        }
        window?.makeFirstResponder(canvasView)
    }

    // MARK: - Unified Document Undo / Redo

    private func pushUndo(_ action: MacWorkspaceUndoAction, on session: MacTabSession) {
        session.undoStack.append(action)
        if session.undoStack.count > 100 { session.undoStack.removeFirst() }
        session.redoStack.removeAll()
        syncUndoRedoToolbarState()
    }

    func performDocumentUndo() {
        guard let session = activeReaderSession else { return }
        commitActiveTextBox()
        guard let action = session.undoStack.popLast() else { return }
        applyUndo(action, isRedo: false, on: session)
        session.redoStack.append(action)
        syncUndoRedoToolbarState()
        scheduleSave(for: session)
    }

    func performDocumentRedo() {
        guard let session = activeReaderSession else { return }
        commitActiveTextBox()
        guard let action = session.redoStack.popLast() else { return }
        applyUndo(action, isRedo: true, on: session)
        session.undoStack.append(action)
        syncUndoRedoToolbarState()
        scheduleSave(for: session)
    }

    private func applyUndo(_ action: MacWorkspaceUndoAction, isRedo: Bool, on session: MacTabSession) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        switch action {
        case let .strokes(entries):
            for entry in entries {
                let toRemove = isRedo ? entry.removed : entry.added
                let toAdd = isRedo ? entry.added : entry.removed
                var list = session.inkDoc.pages[entry.pageKey] ?? []
                let remIDs = Set(toRemove.map { $0.id })
                if !remIDs.isEmpty {
                    list.removeAll { remIDs.contains($0.id) }
                    for id in remIDs { session.inkDoc.deleted[id] = nowMs }
                }
                for s in toAdd {
                    session.inkDoc.deleted.removeValue(forKey: s.id)
                    list.append(s)
                }
                list.sort { $0.t < $1.t }
                if list.isEmpty { session.inkDoc.pages.removeValue(forKey: entry.pageKey) }
                else { session.inkDoc.pages[entry.pageKey] = list }
                refreshMacOverlay(forPageKey: entry.pageKey, on: session)
            }

        case let .texts(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = session.inkDoc.texts[pageKey] ?? []
            let remIDs = Set(toRemove.map { $0.id })
            if !remIDs.isEmpty {
                list.removeAll { remIDs.contains($0.id) }
                for id in remIDs { session.inkDoc.deleted[id] = nowMs }
            }
            for tb in toAdd {
                session.inkDoc.deleted.removeValue(forKey: tb.id)
                list.removeAll { $0.id == tb.id }
                list.append(tb)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { session.inkDoc.texts.removeValue(forKey: pageKey) }
            else { session.inkDoc.texts[pageKey] = list }
            canvasView.refreshOverlay(
                forPageKey: pageKey,
                strokes: StudyToolsEngine.visibleStrokes(forPageKey: pageKey, in: session.inkDoc),
                textBoxes: StudyToolsEngine.visibleTextBoxes(forPageKey: pageKey, in: session.inkDoc),
                tapes: session.inkDoc.tapes[pageKey] ?? []
            )

        case let .tapes(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = session.inkDoc.tapes[pageKey] ?? []
            let remIDs = Set(toRemove.map { $0.id })
            if !remIDs.isEmpty {
                list.removeAll { remIDs.contains($0.id) }
                for id in remIDs { session.inkDoc.deleted[id] = nowMs }
            }
            for tp in toAdd {
                session.inkDoc.deleted.removeValue(forKey: tp.id)
                list.removeAll { $0.id == tp.id }
                list.append(tp)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { session.inkDoc.tapes.removeValue(forKey: pageKey) }
            else { session.inkDoc.tapes[pageKey] = list }
            refreshMacOverlay(forPageKey: pageKey, on: session)
            sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))

        case let .images(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = session.inkDoc.images[pageKey] ?? []
            let remIDs = Set(toRemove.map { $0.id })
            if !remIDs.isEmpty {
                list.removeAll { remIDs.contains($0.id) }
                for id in remIDs { session.inkDoc.deleted[id] = nowMs }
            }
            for im in toAdd {
                session.inkDoc.deleted.removeValue(forKey: im.id)
                list.removeAll { $0.id == im.id }
                list.append(im)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { session.inkDoc.images.removeValue(forKey: pageKey) }
            else { session.inkDoc.images[pageKey] = list }
            refreshMacOverlay(forPageKey: pageKey, on: session)
            sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))

        case let .links(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = session.inkDoc.links[pageKey] ?? []
            let remIDs = Set(toRemove.map { $0.id })
            if !remIDs.isEmpty {
                list.removeAll { remIDs.contains($0.id) }
                for id in remIDs { session.inkDoc.deleted[id] = nowMs }
            }
            for ln in toAdd {
                session.inkDoc.deleted.removeValue(forKey: ln.id)
                list.removeAll { $0.id == ln.id }
                list.append(ln)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { session.inkDoc.links.removeValue(forKey: pageKey) }
            else { session.inkDoc.links[pageKey] = list }
            refreshMacOverlay(forPageKey: pageKey, on: session)
            sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
        }
    }

    private func refreshMacOverlay(forPageKey pageKey: String, on session: MacTabSession, dirtyPageRect: CGRect? = nil) {
        canvasView.refreshOverlay(
            forPageKey: pageKey,
            strokes: StudyToolsEngine.visibleStrokes(forPageKey: pageKey, in: session.inkDoc),
            textBoxes: StudyToolsEngine.visibleTextBoxes(forPageKey: pageKey, in: session.inkDoc),
            tapes: session.inkDoc.tapes[pageKey] ?? [],
            images: StudyToolsEngine.visibleImages(forPageKey: pageKey, in: session.inkDoc),
            links: session.inkDoc.links[pageKey] ?? [],
            selectedImageID: (selectedImagePageKey == pageKey) ? selectedImageID : nil,
            isCroppingImage: isCroppingImage,
            hiddenStrokeIDs: (activeLasso?.pageKey == pageKey && activeLasso?.hasTransform == true) ? activeLasso!.hiddenStrokeIDs : [],
            dirtyPageRect: dirtyPageRect
        )
    }

    // MARK: - Milestone 3B: Images, Crop, Deep Links, Jump-Back, Excerpt Card, Lasso & Page Overview

    @discardableResult
    func pasteFromClipboardAction() -> Bool {
        guard let session = activeReaderSession else { return false }
        let pb = NSPasteboard.general
        if let cg = pbImageAsCGImage(pb) {
            insertCGImage(cg, at: CGPoint(x: 60, y: 80), pageIndex: canvasView.currentPageIndex, on: session)
            return true
        }
        if canvasView.toolMode == .lasso && lassoClipboard != nil {
            pasteLassoSelection()
            return true
        }
        return false
    }

    private func pbImageAsCGImage(_ pb: NSPasteboard) -> CGImage? {
        guard let img = NSImage(pasteboard: pb) else { return nil }
        var rect = NSRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPasteImageAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        guard let session = activeReaderSession else { return }
        guard let cg = pbImageAsCGImage(NSPasteboard.general) else {
            NSSound.beep()
            return
        }
        insertCGImage(cg, at: pagePoint, pageIndex: pageIndex, on: session)
    }

    private func insertCGImage(_ cg: CGImage, at pagePoint: CGPoint, pageIndex: Int, on session: MacTabSession) {
        guard let url = session.pdfURL, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        guard let saved = try? InkAssetStore.shared.saveImage(cg, for: url) else { return }
        let maxW = Double(slot.size.width) * 0.55
        let aspect = Double(saved.pixelSize.height) / max(1.0, Double(saved.pixelSize.width))
        let w = max(80.0, min(maxW, Double(saved.pixelSize.width) * 0.5))
        let h = max(50.0, min(Double(slot.size.height) * 0.65, w * aspect))
        let x = max(8.0, min(Double(slot.size.width) - w - 8.0, Double(pagePoint.x) - w * 0.5))
        let y = max(8.0, min(Double(slot.size.height) - h - 8.0, Double(pagePoint.y) - h * 0.5))
        let item = InkImageItem(
            id: saved.id,
            x: x,
            y: y,
            w: w,
            h: h,
            ext: saved.ext,
            layerId: currentNewAnnotationLayerID(in: session.inkDoc)
        )
        var list = session.inkDoc.images[slot.key] ?? []
        list.append(item)
        session.inkDoc.images[slot.key] = list
        session.inkDoc.updated = max(session.inkDoc.updated, item.t)
        pushUndo(.images(pageKey: slot.key, added: [item], removed: []), on: session)
        selectImage(item.id, pageKey: slot.key, pageIndex: pageIndex)
        refreshMacOverlay(forPageKey: slot.key, on: session)
        sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
        scheduleSave(for: session)
    }

    private func selectImage(_ id: String?, pageKey: String?, pageIndex: Int?) {
        let prevKey = selectedImagePageKey
        selectedImageID = id
        selectedImagePageKey = (id != nil) ? pageKey : nil
        selectedImagePageIndex = (id != nil) ? pageIndex : nil
        if id == nil { isCroppingImage = false }
        updateImageActionBar()
        if let session = activeReaderSession {
            if let pk = prevKey, pk != pageKey { refreshMacOverlay(forPageKey: pk, on: session) }
            if let pk = pageKey { refreshMacOverlay(forPageKey: pk, on: session) }
        }
    }

    private func updateImageActionBar() {
        guard let session = activeReaderSession, let id = selectedImageID, let pk = selectedImagePageKey,
              let item = session.inkDoc.images[pk]?.first(where: { $0.id == id }) else {
            imageActionBar.isHidden = true
            return
        }
        imageActionBar.isHidden = false
        imageCropBtn.title = isCroppingImage ? "Cropping…" : "Crop"
        imageResetCropBtn.isHidden = !item.hasCrop
    }

    @objc private func toggleImageCropClicked() {
        isCroppingImage.toggle()
        updateImageActionBar()
        if let session = activeReaderSession, let pk = selectedImagePageKey {
            refreshMacOverlay(forPageKey: pk, on: session)
        }
    }

    @objc private func resetImageCropClicked() {
        guard let session = activeReaderSession, let id = selectedImageID, let pk = selectedImagePageKey,
              var list = session.inkDoc.images[pk], let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let old = list[idx]
        var next = old
        next.cropX = nil; next.cropY = nil; next.cropW = nil; next.cropH = nil
        next.t = Int64(Date().timeIntervalSince1970 * 1000)
        list[idx] = next
        session.inkDoc.images[pk] = list
        pushUndo(.images(pageKey: pk, added: [next], removed: [old]), on: session)
        updateImageActionBar()
        refreshMacOverlay(forPageKey: pk, on: session)
        scheduleSave(for: session)
    }

    @objc private func deleteSelectedImageClicked() {
        guard let session = activeReaderSession, let id = selectedImageID, let pk = selectedImagePageKey,
              var list = session.inkDoc.images[pk], let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let old = list.remove(at: idx)
        if list.isEmpty { session.inkDoc.images.removeValue(forKey: pk) } else { session.inkDoc.images[pk] = list }
        session.inkDoc.deleted[old.id] = Int64(Date().timeIntervalSince1970 * 1000)
        pushUndo(.images(pageKey: pk, added: [], removed: [old]), on: session)
        selectImage(nil, pageKey: nil, pageIndex: nil)
        refreshMacOverlay(forPageKey: pk, on: session)
        sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
        scheduleSave(for: session)
    }

    @objc private func clearImageSelectionClicked() {
        selectImage(nil, pageKey: nil, pageIndex: nil)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginImageInteractionAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return false }
        let slot = res.slots[pageIndex]
        let images = StudyToolsEngine.visibleImages(forPageKey: slot.key, in: session.inkDoc)
        guard !images.isEmpty else {
            if selectedImageID != nil { selectImage(nil, pageKey: nil, pageIndex: nil) }
            return false
        }
        if let selID = selectedImageID, selectedImagePageKey == slot.key,
           let cur = images.first(where: { $0.id == selID }) {
            if let corner = cur.hitTestCornerHandle(at: pagePoint, tolerance: 14.0) {
                activeImageDragMode = corner
                activeImageDragStartPt = pagePoint
                activeImageOriginal = cur
                return true
            }
        }
        if let hitIdx = InkImageItem.hitTest(at: pagePoint, in: images) {
            let item = images[hitIdx]
            selectImage(item.id, pageKey: slot.key, pageIndex: pageIndex)
            activeImageDragMode = "move"
            activeImageDragStartPt = pagePoint
            activeImageOriginal = item
            return true
        }
        if selectedImageID != nil {
            selectImage(nil, pageKey: nil, pageIndex: nil)
        }
        return false
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragImageTo pagePoint: CGPoint, pageIndex: Int) {
        guard let session = activeReaderSession, let orig = activeImageOriginal,
              let pk = selectedImagePageKey, let mode = activeImageDragMode,
              var list = session.inkDoc.images[pk], let idx = list.firstIndex(where: { $0.id == orig.id }) else { return }
        let dx = Double(pagePoint.x - activeImageDragStartPt.x)
        let dy = Double(pagePoint.y - activeImageDragStartPt.y)
        var next = orig
        if mode == "move" {
            next.x = max(0, orig.x + dx)
            next.y = max(0, orig.y + dy)
        } else if isCroppingImage {
            let cx0 = orig.cropX ?? 0.0
            let cy0 = orig.cropY ?? 0.0
            let cw0 = orig.cropW ?? 1.0
            let ch0 = orig.cropH ?? 1.0
            let nx = dx / max(24.0, orig.w) * cw0
            let ny = dy / max(24.0, orig.h) * ch0
            var cx = cx0, cy = cy0, cw = cw0, ch = ch0
            if mode.contains("w") {
                let d = max(-cx0, min(cw0 - 0.1, nx))
                cx = cx0 + d; cw = cw0 - d
            }
            if mode.contains("e") {
                cw = max(0.1, min(1.0 - cx0, cw0 + nx))
            }
            if mode.contains("n") {
                let d = max(-cy0, min(ch0 - 0.1, ny))
                cy = cy0 + d; ch = ch0 - d
            }
            if mode.contains("s") {
                ch = max(0.1, min(1.0 - cy0, ch0 + ny))
            }
            next.cropX = cx; next.cropY = cy; next.cropW = cw; next.cropH = ch
        } else {
            // Proportional corner resize
            let aspect = orig.h / max(1.0, orig.w)
            let deltaW = mode.contains("w") ? -dx : dx
            let newW = max(36.0, orig.w + deltaW)
            let newH = max(24.0, newW * aspect)
            next.w = newW
            next.h = newH
            if mode.contains("w") { next.x = orig.x + (orig.w - newW) }
            if mode.contains("n") { next.y = orig.y + (orig.h - newH) }
        }
        next.t = Int64(Date().timeIntervalSince1970 * 1000)
        list[idx] = next
        session.inkDoc.images[pk] = list
        refreshMacOverlay(forPageKey: pk, on: session)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndImageDragOn pageIndex: Int) {
        defer {
            activeImageDragMode = nil
            activeImageOriginal = nil
        }
        guard let session = activeReaderSession, let orig = activeImageOriginal, let pk = selectedImagePageKey,
              let cur = session.inkDoc.images[pk]?.first(where: { $0.id == orig.id }), cur != orig else { return }
        pushUndo(.images(pageKey: pk, added: [cur], removed: [orig]), on: session)
        updateImageActionBar()
        scheduleSave(for: session)
    }

    // MARK: Deep Links & Jump-Back Stack

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddLinkAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        promptAddDeepLink(at: pagePoint, pageIndex: pageIndex)
    }

    private func promptAddDeepLink(at pagePoint: CGPoint, pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        let alert = NSAlert()
        alert.messageText = "Add Page Link"
        alert.informativeText = "Jump directly to another page in this book or another vault PDF."
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 88))
        let lblField = NSTextField(frame: NSRect(x: 0, y: 58, width: 320, height: 24))
        lblField.placeholderString = "Pill label (e.g. See Theorem 4)"
        let pageField = NSTextField(frame: NSRect(x: 0, y: 28, width: 120, height: 24))
        pageField.placeholderString = "Target page #"
        pageField.stringValue = "\(min(res.slots.count, pageIndex + 2))"
        let bookPopup = NSPopUpButton(frame: NSRect(x: 130, y: 28, width: 190, height: 24))
        bookPopup.addItem(withTitle: "This Book")
        for pdf in vault.pdfs where pdf.relativePath != session.relativePath {
            bookPopup.addItem(withTitle: pdf.name)
            bookPopup.lastItem?.representedObject = pdf.relativePath
        }
        let hint = NSTextField(labelWithString: "Tip: Click any link pill in Read mode; press Cmd+[ to Jump Back.")
        hint.frame = NSRect(x: 0, y: 2, width: 320, height: 18)
        hint.font = NSFont.systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor
        box.addSubview(lblField); box.addSubview(pageField); box.addSubview(bookPopup); box.addSubview(hint)
        alert.accessoryView = box
        alert.addButton(withTitle: "Add Link")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let targetRel = bookPopup.selectedItem?.representedObject as? String
        let targetPageNum = max(1, Int(pageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1)
        let targetKey: String
        if targetRel == nil {
            let clamped = max(1, min(res.slots.count, targetPageNum))
            targetKey = res.slots[clamped - 1].key
        } else {
            targetKey = String(targetPageNum)
        }
        let label = lblField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = PageDeepLink(
            x: Double(pagePoint.x),
            y: Double(pagePoint.y),
            label: label.isEmpty ? (targetRel == nil ? "P.\(targetPageNum)" : "\((targetRel! as NSString).lastPathComponent) P.\(targetPageNum)") : label,
            targetPageKey: targetKey,
            targetBookPath: targetRel
        )
        var list = session.inkDoc.links[slot.key] ?? []
        list.append(link)
        session.inkDoc.links[slot.key] = list
        session.inkDoc.updated = max(session.inkDoc.updated, link.t)
        pushUndo(.links(pageKey: slot.key, added: [link], removed: []), on: session)
        refreshMacOverlay(forPageKey: slot.key, on: session)
        sidebarVC.updateAnnotated(currentAnnotatedItems(for: session))
        scheduleSave(for: session)
    }

    private func followDeepLink(_ link: PageDeepLink, fromSession: MacTabSession, fromSlot: PageSlot, fromPageNumber: Int) {
        jumpBackStack.push(JumpBackEntry(bookRelativePath: fromSession.relativePath, pageKey: fromSlot.key, pageNumber: fromPageNumber))
        updateJumpBackUI()
        if let rel = link.targetBookPath, !rel.isEmpty, rel != fromSession.relativePath,
           let target = vault.pdfs.first(where: { $0.relativePath == rel }) {
            let pNum = max(1, Int(link.targetPageKey) ?? 1)
            UserDefaults.standard.set(pNum, forKey: "pencilink.lastpage." + target.url.lastPathComponent)
            openPDFTab(at: target.url, relativePath: target.relativePath)
            return
        }
        guard let res = fromSession.virtualResult else { return }
        if let idx = res.slots.firstIndex(where: { $0.key == link.targetPageKey }) {
            canvasView.goToPage(at: idx, triggerSettle: true)
            updatePageIndicatorAndBookmarkUI()
        } else if let n = Int(link.targetPageKey), n >= 1, n <= res.slots.count {
            canvasView.goToPage(at: n - 1, triggerSettle: true)
            updatePageIndicatorAndBookmarkUI()
        }
    }

    private func updateJumpBackUI() {
        guard let top = jumpBackStack.peek else {
            jumpBackBtn.isHidden = true
            return
        }
        jumpBackBtn.title = "  ← Back to P.\(top.pageNumber)  "
        jumpBackBtn.isHidden = false
    }

    @objc private func jumpBackButtonClicked() {
        _ = jumpBackIfPossible()
    }

    func jumpBackIfPossible() -> Bool {
        guard let entry = jumpBackStack.pop() else { return false }
        updateJumpBackUI()
        if let cur = activeReaderSession, cur.relativePath == entry.bookRelativePath,
           let res = cur.virtualResult {
            if let idx = res.slots.firstIndex(where: { $0.key == entry.pageKey }) {
                canvasView.goToPage(at: idx, triggerSettle: true)
            } else {
                canvasView.goToPage(at: max(0, min(res.slots.count - 1, entry.pageNumber - 1)), triggerSettle: true)
            }
            updatePageIndicatorAndBookmarkUI()
            return true
        }
        if let target = vault.pdfs.first(where: { $0.relativePath == entry.bookRelativePath }) {
            UserDefaults.standard.set(entry.pageNumber, forKey: "pencilink.lastpage." + target.url.lastPathComponent)
            openPDFTab(at: target.url, relativePath: target.relativePath)
            return true
        }
        return false
    }

    // MARK: Peek & Pin Margin Excerpt Card

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPinExcerptAt pagePoint: CGPoint, pageIndex: Int) {
        pinExcerptSnapshot(around: pagePoint, pageIndex: pageIndex)
    }

    private func pinExcerptSnapshot(around pagePoint: CGPoint?, pageIndex: Int) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              let url = session.pdfURL, pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        let outW = 580
        let cropRect: CGRect
        if let pt = pagePoint {
            let cw = min(slot.size.width, 360)
            let ch = min(slot.size.height, 260)
            let x = max(0, min(slot.size.width - cw, pt.x - cw * 0.5))
            let y = max(0, min(slot.size.height - ch, pt.y - ch * 0.5))
            cropRect = CGRect(x: x, y: y, width: cw, height: ch)
        } else {
            cropRect = CGRect(x: 0, y: 0, width: slot.size.width, height: min(slot.size.height, slot.size.width * 0.72))
        }
        let scale = CGFloat(outW) / max(1.0, cropRect.width)
        let outH = max(120, min(520, Int((cropRect.height * scale).rounded())))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

        if let pdfN = slot.pdfN, let cgDoc = CGPDFDocument(url as CFURL), let pg = cgDoc.page(at: pdfN) {
            let box = pg.getBoxRect(.cropBox)
            let origW = slot.hasExtendedMargin ? slot.originalWidth : slot.size.width
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -cropRect.minX, y: -(slot.size.height - cropRect.maxY))
            ctx.scaleBy(x: origW / max(1.0, box.width), y: slot.size.height / max(1.0, box.height))
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.drawPDFPage(pg)
            ctx.restoreGState()
        } else {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.scaleBy(x: scale, y: -scale)
            ctx.translateBy(x: -cropRect.minX, y: -cropRect.minY)
            slot.template.draw(in: ctx, size: CGSize(width: slot.originalWidth, height: slot.size.height))
            ctx.restoreGState()
        }
        // Composite strokes & text onto the static excerpt card
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -cropRect.minX, y: -cropRect.minY)
        let visStrokes = StudyToolsEngine.visibleStrokes(forPageKey: slot.key, in: session.inkDoc)
        let visTexts = StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: session.inkDoc)
        if !visStrokes.isEmpty { MacPageOverlayView.drawStrokes(visStrokes, in: ctx, clipRect: cropRect) }
        if !visTexts.isEmpty { MacPageOverlayView.drawTextBoxes(visTexts, in: ctx, clipRect: cropRect, hiddenID: nil) }
        ctx.restoreGState()

        if let cg = ctx.makeImage() {
            excerptCardView.show(image: cg, pageIndex: pageIndex, pageKey: slot.key)
        }
    }

    // MARK: Native macOS Lasso Tool (reuses Shared LassoEngine!)

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginLassoAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {
        guard let session = activeReaderSession, let res = session.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return }
        let slot = res.slots[pageIndex]
        if var sel = activeLasso, sel.pageKey == slot.key, !sel.strokes.isEmpty {
            let g = sel.handles(zoomScale: max(0.5, canvasView.scaleFactor))
            let tol = 14.0 / max(0.5, canvasView.scaleFactor)
            if hypot(pagePoint.x - g.cx, pagePoint.y - g.rotY) <= tol {
                sel.mode = .rotating
                sel.pivot = CGPoint(x: g.cx, y: g.cy)
                sel.startAngle = atan2(pagePoint.y - g.cy, pagePoint.x - g.cx) - sel.rotation
                activeLasso = sel
                activeLassoOverlay = overlay
                return
            }
            for c in g.corners {
                if hypot(pagePoint.x - c.x, pagePoint.y - c.y) <= tol {
                    sel.mode = .scaling
                    sel.pivot = CGPoint(x: c.ax, y: c.ay)
                    sel.startDistX = max(8.0, hypot(pagePoint.x - c.ax, pagePoint.y - c.ay))
                    activeLassoHandleCorner = c.id
                    activeLasso = sel
                    activeLassoOverlay = overlay
                    return
                }
            }
            let curBox = CGRect(x: g.bx0, y: g.by0, width: g.bx1 - g.bx0, height: g.by1 - g.by0)
            if curBox.contains(pagePoint) {
                sel.mode = .dragging
                sel.startPoint = CGPoint(x: pagePoint.x - sel.tx, y: pagePoint.y - sel.ty)
                sel.pivot = CGPoint(x: sel.origBox.midX, y: sel.origBox.midY)
                activeLasso = sel
                activeLassoOverlay = overlay
                refreshMacOverlay(forPageKey: slot.key, on: session)
                return
            }
            commitActiveLassoIfNeeded()
        }
        activeLasso = LassoSelection(mode: .drawing, pageKey: slot.key, poly: [pagePoint])
        activeLassoOverlay = overlay
        overlay.updateLiveLasso(selection: activeLasso, zoomScale: max(0.5, canvasView.scaleFactor))
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragLassoTo pagePoint: CGPoint, pageIndex: Int) {
        guard var sel = activeLasso, let overlay = activeLassoOverlay else { return }
        switch sel.mode {
        case .drawing:
            if let last = sel.poly.last, hypot(pagePoint.x - last.x, pagePoint.y - last.y) < 3.0 { return }
            sel.poly.append(pagePoint)
        case .dragging:
            sel.tx = pagePoint.x - sel.startPoint.x
            sel.ty = pagePoint.y - sel.startPoint.y
            sel.box = sel.origBox.offsetBy(dx: sel.tx, dy: sel.ty)
        case .scaling:
            let dist = max(8.0, hypot(pagePoint.x - sel.pivot.x, pagePoint.y - sel.pivot.y))
            sel.scale = max(0.2, min(5.0, dist / max(8.0, sel.startDistX)))
            sel.box = CGRect(
                x: sel.pivot.x + (sel.origBox.minX - sel.pivot.x) * sel.scale + sel.tx,
                y: sel.pivot.y + (sel.origBox.minY - sel.pivot.y) * sel.scale + sel.ty,
                width: sel.origBox.width * sel.scale,
                height: sel.origBox.height * sel.scale
            )
        case .rotating:
            sel.rotation = atan2(pagePoint.y - sel.pivot.y, pagePoint.x - sel.pivot.x) - sel.startAngle
        case .none:
            return
        }
        activeLasso = sel
        overlay.updateLiveLasso(selection: sel, zoomScale: max(0.5, canvasView.scaleFactor))
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndLassoOn pageIndex: Int) {
        guard let session = activeReaderSession, var sel = activeLasso, let overlay = activeLassoOverlay else { return }
        if sel.mode == .drawing {
            let candidates = StudyToolsEngine.visibleStrokes(forPageKey: sel.pageKey, in: session.inkDoc)
            let found = LassoMath.selectStrokes(in: candidates, polygon: sel.poly)
            if found.selected.isEmpty {
                clearLassoSelection()
                return
            }
            sel.mode = .none
            sel.poly = []
            sel.strokes = found.selected
            sel.origBox = found.box
            sel.box = found.box
            sel.pivot = CGPoint(x: found.box.midX, y: found.box.midY)
            activeLasso = sel
            overlay.updateLiveLasso(selection: sel, zoomScale: max(0.5, canvasView.scaleFactor))
        } else {
            sel.mode = .none
            activeLasso = sel
            commitActiveLassoIfNeeded()
        }
    }

    private func commitActiveLassoIfNeeded() {
        guard let session = activeReaderSession, let sel = activeLasso, sel.hasTransform else { return }
        let remIDs = sel.hiddenStrokeIDs
        let transformed = sel.strokes.map {
            LassoMath.transformedStroke($0, pivot: sel.pivot, tx: sel.tx, ty: sel.ty, scale: sel.scale, rotation: sel.rotation)
        }
        var list = session.inkDoc.pages[sel.pageKey] ?? []
        list.removeAll { remIDs.contains($0.id) }
        list.append(contentsOf: transformed)
        session.inkDoc.pages[sel.pageKey] = list
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        for id in remIDs { session.inkDoc.deleted[id] = nowMs }
        pushUndo(.strokes(entries: [(pageKey: sel.pageKey, added: transformed, removed: sel.strokes)]), on: session)
        let newBox = LassoMath.combinedBox(of: transformed)
        activeLasso = LassoSelection(
            mode: .none, pageKey: sel.pageKey, poly: [], strokes: transformed,
            origBox: newBox, box: newBox, tx: 0, ty: 0, scale: 1.0, rotation: 0.0,
            pivot: CGPoint(x: newBox.midX, y: newBox.midY)
        )
        refreshMacOverlay(forPageKey: sel.pageKey, on: session)
        activeLassoOverlay?.updateLiveLasso(selection: activeLasso, zoomScale: max(0.5, canvasView.scaleFactor))
        scheduleSave(for: session)
    }

    private func recolorLassoSelection(hex: String) {
        guard let session = activeReaderSession, let sel = activeLasso, !sel.strokes.isEmpty else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let remIDs = sel.hiddenStrokeIDs
        let recolored = sel.strokes.map { s -> InkStroke in
            var copy = s
            copy.id = InkStroke.newID()
            copy.t = nowMs
            copy.color = hex
            return copy
        }
        var list = session.inkDoc.pages[sel.pageKey] ?? []
        list.removeAll { remIDs.contains($0.id) }
        list.append(contentsOf: recolored)
        session.inkDoc.pages[sel.pageKey] = list
        for id in remIDs { session.inkDoc.deleted[id] = nowMs }
        pushUndo(.strokes(entries: [(pageKey: sel.pageKey, added: recolored, removed: sel.strokes)]), on: session)
        activeLasso?.strokes = recolored
        refreshMacOverlay(forPageKey: sel.pageKey, on: session)
        scheduleSave(for: session)
    }

    private func copyLassoSelection() {
        guard let sel = activeLasso, !sel.strokes.isEmpty else { return }
        let box = sel.box
        lassoClipboard = LassoClipboard(center: CGPoint(x: box.midX, y: box.midY), width: box.width, height: box.height, strokes: sel.strokes)
    }

    private func pasteLassoSelection() {
        guard let session = activeReaderSession, let clip = lassoClipboard, let res = session.virtualResult else { return }
        let idx = max(0, min(res.slots.count - 1, canvasView.currentPageIndex))
        let slot = res.slots[idx]
        let copies = clip.strokes.map { LassoMath.translatedCopy($0, dx: 18, dy: 18) }
        var list = session.inkDoc.pages[slot.key] ?? []
        list.append(contentsOf: copies)
        session.inkDoc.pages[slot.key] = list
        pushUndo(.strokes(entries: [(pageKey: slot.key, added: copies, removed: [])]), on: session)
        refreshMacOverlay(forPageKey: slot.key, on: session)
        scheduleSave(for: session)
    }

    private func deleteLassoSelection() {
        guard let session = activeReaderSession, let sel = activeLasso, !sel.strokes.isEmpty else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let remIDs = sel.hiddenStrokeIDs
        var list = session.inkDoc.pages[sel.pageKey] ?? []
        list.removeAll { remIDs.contains($0.id) }
        if list.isEmpty { session.inkDoc.pages.removeValue(forKey: sel.pageKey) }
        else { session.inkDoc.pages[sel.pageKey] = list }
        for id in remIDs { session.inkDoc.deleted[id] = nowMs }
        pushUndo(.strokes(entries: [(pageKey: sel.pageKey, added: [], removed: sel.strokes)]), on: session)
        clearLassoSelection()
        refreshMacOverlay(forPageKey: sel.pageKey, on: session)
        scheduleSave(for: session)
    }

    private func clearLassoSelection() {
        let oldKey = activeLasso?.pageKey
        activeLassoOverlay?.clearLiveLasso()
        activeLasso = nil
        activeLassoOverlay = nil
        if let session = activeReaderSession, let pk = oldKey {
            refreshMacOverlay(forPageKey: pk, on: session)
        }
    }

    // MARK: Mac Page Overview & Management Sheet (`Cmd+Shift+G`)

    func presentPageOverviewSheet() {
        guard let session = activeReaderSession, let res = session.virtualResult, let url = session.pdfURL else { return }
        if let existing = overviewSheet {
            existing.updateData(slots: res.slots, inkDoc: session.inkDoc)
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let sheet = MacPageOverviewSheet(slots: res.slots, inkDoc: session.inkDoc, pdfURL: url, currentPageIndex: canvasView.currentPageIndex)
        sheet.onAction = { [weak self] action in
            self?.handlePageOverviewAction(action)
        }
        sheet.onClose = { [weak self] in
            self?.overviewSheet = nil
        }
        overviewSheet = sheet
        sheet.showWindow(nil)
        sheet.window?.makeKeyAndOrderFront(nil)
    }

    private func handlePageOverviewAction(_ action: MacPageOverviewAction) {
        guard let session = activeReaderSession, let res = session.virtualResult, let url = session.pdfURL else { return }
        switch action {
        case .jump(let pageIndex):
            canvasView.goToPage(at: pageIndex, triggerSettle: true)
            updatePageIndicatorAndBookmarkUI()
        case let .insertAfter(pageIndex, template):
            guard pageIndex >= 0, pageIndex < res.slots.count else { return }
            let slot = res.slots[pageIndex]
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let anchor = slot.pdfN ?? slot.blank?.anchor ?? 0
            let b = BlankPage(
                id: InkStroke.newID(),
                anchor: anchor,
                parent: slot.key,
                ord: 0,
                w: Double(slot.originalWidth),
                h: Double(slot.size.height),
                t: nowMs,
                src: nil,
                pattern: template.rawValue
            )
            session.inkDoc.blanks[b.id] = b
            session.inkDoc.layoutBlanks()
            var docCopy = session.inkDoc
            if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                session.inkDoc = docCopy
                applyVirtualResult(rebuilt, to: session, preservePageIndex: pageIndex + 1)
                overviewSheet?.updateData(slots: rebuilt.slots, inkDoc: session.inkDoc)
                scheduleSave(for: session)
            }
        case .duplicate(let pageIndex):
            guard pageIndex >= 0, pageIndex < res.slots.count else { return }
            let slot = res.slots[pageIndex]
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let anchor = slot.pdfN ?? slot.blank?.anchor ?? 0
            let b = BlankPage(
                id: InkStroke.newID(),
                anchor: anchor,
                parent: slot.key,
                ord: 0,
                w: Double(slot.originalWidth),
                h: Double(slot.size.height),
                t: nowMs,
                src: slot.pdfN ?? slot.srcN,
                pattern: slot.blank?.pattern
            )
            session.inkDoc.blanks[b.id] = b
            session.inkDoc.layoutBlanks()
            let newKey = InkDocument.blankKey(b.id)
            if let ss = session.inkDoc.pages[slot.key], !ss.isEmpty {
                session.inkDoc.pages[newKey] = ss.map { LassoMath.translatedCopy($0, dx: 0, dy: 0) }
            }
            var docCopy = session.inkDoc
            if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                session.inkDoc = docCopy
                applyVirtualResult(rebuilt, to: session, preservePageIndex: pageIndex + 1)
                overviewSheet?.updateData(slots: rebuilt.slots, inkDoc: session.inkDoc)
                scheduleSave(for: session)
            }
        case .hideOrDelete(let pageIndex):
            guard pageIndex >= 0, pageIndex < res.slots.count, res.slots.count > 1 else { return }
            let slot = res.slots[pageIndex]
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            if let b = slot.blank {
                session.inkDoc.blanks.removeValue(forKey: b.id)
                session.inkDoc.pages.removeValue(forKey: slot.key)
                session.inkDoc.texts.removeValue(forKey: slot.key)
                session.inkDoc.tapes.removeValue(forKey: slot.key)
                session.inkDoc.images.removeValue(forKey: slot.key)
                session.inkDoc.links.removeValue(forKey: slot.key)
                session.inkDoc.pinnedPages.removeValue(forKey: slot.key)
                session.inkDoc.deleted[b.id] = nowMs
                session.inkDoc.layoutBlanks()
                jumpBackStack.removeEntries(bookRelativePath: session.relativePath, pageKey: slot.key)
            } else if let pdfN = slot.pdfN {
                session.inkDoc.removed[String(pdfN)] = PageMark(on: true, t: nowMs)
                if session.inkDoc.pinnedPages[slot.key]?.on == true {
                    session.inkDoc.pinnedPages[slot.key] = PageMark(on: false, t: nowMs)
                }
                jumpBackStack.removeEntries(bookRelativePath: session.relativePath, pageKey: slot.key)
            }
            updateJumpBackUI()
            updatePinnedPagesBar()
            excerptCardView.dismissAndRelease()
            var docCopy = session.inkDoc
            if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                session.inkDoc = docCopy
                applyVirtualResult(rebuilt, to: session, preservePageIndex: max(0, min(rebuilt.slots.count - 1, pageIndex)))
                overviewSheet?.updateData(slots: rebuilt.slots, inkDoc: session.inkDoc)
                scheduleSave(for: session)
            }
        case .restoreAllHidden:
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            for k in Array(session.inkDoc.removed.keys) {
                session.inkDoc.removed[k] = PageMark(on: false, t: nowMs)
            }
            var docCopy = session.inkDoc
            if let rebuilt = MacVirtualPDFBuilder.build(from: url, inkDoc: &docCopy) {
                session.inkDoc = docCopy
                applyVirtualResult(rebuilt, to: session, preservePageIndex: canvasView.currentPageIndex)
                overviewSheet?.updateData(slots: rebuilt.slots, inkDoc: session.inkDoc)
                scheduleSave(for: session)
            }
        case .toggleBookmark(let pageIndex):
            guard pageIndex >= 0, pageIndex < res.slots.count else { return }
            let slot = res.slots[pageIndex]
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let on = !session.inkDoc.isBookmarked(slot.key)
            session.inkDoc.bookmarks[slot.key] = PageMark(on: on, t: nowMs, title: session.inkDoc.bookmarks[slot.key]?.title, tag: session.inkDoc.bookmarks[slot.key]?.tag)
            updatePageIndicatorAndBookmarkUI()
            overviewSheet?.updateData(slots: res.slots, inkDoc: session.inkDoc)
            scheduleSave(for: session)
        case .togglePin(let pageIndex):
            togglePinPage(pageIndex: pageIndex)
            overviewSheet?.updateData(slots: res.slots, inkDoc: session.inkDoc)
        case .toggleExtendedMargin(let pageIndex):
            toggleExtendedMargin(pageIndex: pageIndex)
            if let updatedRes = session.virtualResult {
                overviewSheet?.updateData(slots: updatedRes.slots, inkDoc: session.inkDoc)
            }
        }
    }

    // MARK: - Export Annotated PDF (Edge-to-Edge CoreGraphics on Background Queue)

    func exportAnnotatedPDFAction() {
        guard let session = activeReaderSession, let res = session.virtualResult, let srcURL = session.pdfURL, !res.slots.isEmpty else { return }
        commitActiveTextBox()
        if session.isDirty || session.hasUncompactedWAL {
            saveSessionNow(session, flushDriveImmediately: false, scheduleDriveSync: false, forceFullCompaction: true)
        }
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.pdf]
        savePanel.nameFieldStringValue = "\(srcURL.deletingPathExtension().lastPathComponent) (Annotated).pdf"
        guard let win = window else { return }
        savePanel.beginSheetModal(for: win) { response in
            guard response == .OK, let outURL = savePanel.url else { return }
            let slots = res.slots
            let isHobo = res.isHobonichi
            let docCopy = session.inkDoc
            DispatchQueue.global(qos: .userInitiated).async {
                var cgDoc = CGPDFDocument(srcURL as CFURL)
                var drawnPDFPages = 0
                let pdfData = PlatformGraphics.makePDFData(pageSizes: slots.map { $0.size }) { idx, ctx, rect in
                    autoreleasepool {
                        let slot = slots[idx]
                        if isHobo, HobonichiEngine.slotKind(for: slot, isHobo: true) != nil {
                            HobonichiEngine.drawSpread(in: ctx, slot: slot, doc: docCopy, allSlots: slots, isHobo: true)
                        } else if let pdfN = slot.effectivePDFPageNumber {
                            drawnPDFPages += 1
                            if drawnPDFPages >= 50 {
                                cgDoc = CGPDFDocument(srcURL as CFURL)
                                drawnPDFPages = 0
                            }
                            if let cgPage = cgDoc?.page(at: pdfN) {
                                ctx.saveGState()
                                ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                                ctx.fill(rect)
                                ctx.translateBy(x: 0, y: slot.size.height)
                                ctx.scaleBy(x: 1, y: -1)
                                MacProgressivePDFRenderer.drawPDFPageEdgeToEdge(
                                    cgPage,
                                    in: ctx,
                                    pixelW: max(1, Int(slot.size.width.rounded())),
                                    pixelH: max(1, Int(slot.size.height.rounded()))
                                )
                                ctx.restoreGState()
                            }
                        } else {
                            slot.template.draw(in: ctx, size: slot.size)
                        }
                        if let strokes = docCopy.pages[slot.key], !strokes.isEmpty {
                            MacPageOverlayView.drawStrokes(strokes, in: ctx)
                        }
                        if let tBoxes = docCopy.texts[slot.key], !tBoxes.isEmpty {
                            MacPageOverlayView.drawTextBoxes(tBoxes, in: ctx)
                        }
                    }
                }
                try? pdfData.write(to: outURL, options: .atomic)
            }
        }
    }

    // MARK: - Automated v4.0 Self-Test Diagnostics Hooks

    func diagnosticsEnvironmentSummary() -> String {
        guard let session = activeReaderSession else { return "Library Tab (No active PDF)" }
        let count = session.virtualResult?.slots.count ?? 0
        let strokeTotal = session.inkDoc.pages.values.reduce(0) { $0 + $1.count }
        let textTotal = session.inkDoc.texts.values.reduce(0) { $0 + $1.count }
        let fileName = session.pdfURL?.lastPathComponent ?? session.title
        let cal = MacEnergyImpactCalibrator.shared.weights.sourceDescription
        return "\(fileName) (\(count) pages, \(strokeTotal) strokes, \(textTotal) text boxes, Engine=IOSurface-LZ4-Sub5-v5.2.2, Cal=\(cal))"
    }

    func diagnosticsPageCount() -> Int { activeReaderSession?.virtualResult?.slots.count ?? 0 }
    func diagnosticsCurrentPageIndex() -> Int { canvasView.currentPageIndex }
    func diagnosticsToolMode() -> MacToolMode { canvasView.toolMode }
    func diagnosticsScaleFactor() -> CGFloat { canvasView.scaleFactor }

    func diagnosticsGoToPage(_ idx: Int) {
        canvasView.goToPage(at: idx, triggerSettle: true)
    }

    func diagnosticsScrollBy(deltaY: CGFloat, gestureEnded: Bool = false) -> Bool {
        canvasView.applyScrollDelta(dx: 0, dy: deltaY, gestureEnded: gestureEnded)
    }

    func diagnosticsPreviewZoom(_ factor: CGFloat) {
        canvasView.previewLiveZoom(to: factor)
    }

    func diagnosticsCommitZoom() {
        canvasView.commitLiveZoom()
    }

    func diagnosticsRestore(pageIndex: Int) {
        canvasView.autoScales = true
        canvasView.goToPage(at: pageIndex, triggerSettle: true)
        updatePageIndicatorAndBookmarkUI()
    }

    // MARK: - MacSidebarDelegate

    func sidebarDidSelectPage(at index: Int) {
        canvasView.goToPage(at: index, triggerSettle: true)
        updatePageIndicatorAndBookmarkUI()
    }

    func sidebarDidSelectSearchResult(_ item: MacSearchResultItem) {
        if let sel = item.selection {
            canvasView.revealSelection(sel)
        } else {
            canvasView.goToPage(at: item.pageIndex, triggerSettle: true)
        }
        updatePageIndicatorAndBookmarkUI()
    }

    // MARK: - Toolbar & Menu Actions

    @objc func toggleSidebarAction() {
        guard activeReaderSession != nil else { return }
        readerSplitVC.toggleSidebar(nil)
        let isOpen = !(readerSplitVC.splitViewItems.first?.isCollapsed ?? true)
        sidebarVC.setSidebarVisible(isOpen)
    }

    @objc func focusSearchAction() {
        if activeReaderSession == nil {
            libraryVC.focusSearchField()
            return
        }
        commitActiveTextBox()
        if let first = readerSplitVC.splitViewItems.first, first.isCollapsed {
            readerSplitVC.toggleSidebar(nil)
        }
        sidebarVC.setSidebarVisible(true)
        sidebarVC.focusSearch()
    }

    @objc func highlightSelectionAction() {
        guard let sel = canvasView.currentSelection,
              let idx = canvasView.currentSelectionPageIndex,
              !(sel.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        zeroCanvas(canvasView, didHighlightSelection: sel, pageIndex: idx, colorHexOverride: nil)
        canvasView.clearSelection()
    }

    func setToolMode(_ mode: MacToolMode) {
        if mode != .textBox {
            commitActiveTextBox()
        }
        if mode != .lasso {
            clearLassoSelection()
        }
        if mode != .read {
            selectImage(nil, pageKey: nil, pageIndex: nil)
        }
        canvasView.toolMode = mode
        modeSegment.selectedSegment = mode.rawValue
        updateOptionsBarVisibility()
    }

    @objc private func modeSegmentChanged() {
        setToolMode(MacToolMode(rawValue: modeSegment.selectedSegment) ?? .read)
    }

    @objc private func undoRedoSegmentClicked(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            performDocumentUndo()
        } else if sender.selectedSegment == 1 {
            performDocumentRedo()
        }
    }

    func navigateLibraryBack() {
        if activeReaderSession == nil {
            libraryVC.navigateBackFolder()
        }
    }

    func navigateLibraryForward() {
        if activeReaderSession == nil {
            libraryVC.navigateForwardFolder()
        }
    }

    @objc func toggleBookmarkAction() {
        guard let session = activeReaderSession, let slot = currentSlot() else { return }
        let nowOn = !session.inkDoc.isBookmarked(slot.key)
        let prev = session.inkDoc.bookmarks[slot.key]
        session.inkDoc.bookmarks[slot.key] = PageMark(
            on: nowOn,
            t: Int64(Date().timeIntervalSince1970 * 1000),
            title: prev?.title,
            tag: prev?.tag
        )
        sidebarVC.updateBookmarks(currentBookmarkItems(for: session))
        updatePageIndicatorAndBookmarkUI()
        scheduleSave(for: session)
    }

    @objc private func zoomSegmentClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0: zoomOutAction()
        case 1: zoomToFitAction()
        case 2: zoomInAction()
        default: break
        }
    }

    @objc func zoomInAction() {
        guard activeReaderSession != nil else { return }
        canvasView.setScaleFactor(canvasView.scaleFactor * 1.2)
    }

    @objc func zoomOutAction() {
        guard activeReaderSession != nil else { return }
        canvasView.setScaleFactor(canvasView.scaleFactor / 1.2)
    }

    @objc func zoomToFitAction() {
        guard activeReaderSession != nil else { return }
        canvasView.autoScales = true
    }

    @objc func toggleTwoUpAction() {
        guard activeReaderSession != nil else { return }
        canvasView.twoUpMode.toggle()
    }

    @objc private func pageFieldSubmitted() {
        guard let session = activeReaderSession, let res = session.virtualResult else { return }
        let digits = pageField.stringValue.split(separator: "/").first.map(String.init) ?? pageField.stringValue
        if let num = Int(digits.trimmingCharacters(in: .whitespacesAndNewlines)),
           num >= 1, num <= res.slots.count {
            canvasView.goToPage(at: num - 1, triggerSettle: true)
        }
        updatePageIndicatorAndBookmarkUI()
        window?.makeFirstResponder(canvasView)
    }

    @objc func syncNowAction() {
        commitActiveTextBox()
        if !syncManager.config.isConnected {
            onRequestOpenSyncSettings?()
            return
        }
        if syncManager.isTransferActive {
            let m = NSMenu()
            let phase = syncManager.syncPhaseLabel.isEmpty ? "Sync in progress…" : syncManager.syncPhaseLabel
            let infoItem = NSMenuItem(title: phase, action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            m.addItem(infoItem)
            m.addItem(.separator())
            let pauseItem = NSMenuItem(title: "Pause Transfer (Resumes at 8 MB Chunk)", action: #selector(pauseTransferAction), keyEquivalent: "")
            pauseItem.target = self
            m.addItem(pauseItem)
            let settingsItem = NSMenuItem(title: "Google Drive Settings…", action: #selector(openSyncSettingsFromMenu), keyEquivalent: "")
            settingsItem.target = self
            m.addItem(settingsItem)
            m.popUp(positioning: nil, at: NSPoint(x: 0, y: syncButton.bounds.height + 4), in: syncButton)
            return
        }
        if let session = activeReaderSession {
            saveSessionNow(session, flushDriveImmediately: false)
            triggerDriveSync(for: session, forceFolderScan: true, silent: false)
        } else if vault.vaultURL != nil {
            Task { _ = await syncManager.syncVault(vault: vault, force: true) }
        }
    }

    @objc private func pauseTransferAction() {
        syncManager.cancelActiveTransfer()
    }

    @objc private func openSyncSettingsFromMenu() {
        onRequestOpenSyncSettings?()
    }

    @objc private func openDiagnosticsAction() {
        onRequestOpenDiagnostics?()
    }

    @objc private func showPaperModeMenu(_ sender: NSButton) {
        let m = NSMenu()
        let cur = MacPreferences.shared.paperMode
        for (idx, mode) in MacPaperMode.allCases.enumerated() {
            let item = NSMenuItem(title: mode.title, action: #selector(selectPaperModeFromMenu(_:)), keyEquivalent: "")
            item.tag = idx
            item.target = self
            item.state = (mode == cur) ? .on : .off
            item.image = NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: mode.title)
            m.addItem(item)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func selectPaperModeFromMenu(_ sender: NSMenuItem) {
        let all = MacPaperMode.allCases
        guard sender.tag >= 0 && sender.tag < all.count else { return }
        MacPreferences.shared.paperMode = all[sender.tag]
    }

    private func updatePageIndicatorAndBookmarkUI() {
        guard let session = activeReaderSession else { return }
        let total = max(1, session.virtualResult?.slots.count ?? 1)
        let cur = min(total, canvasView.currentPageIndex + 1)
        if cur != lastDisplayedPage || total != lastDisplayedTotal {
            lastDisplayedPage = cur
            lastDisplayedTotal = total
            pageField.stringValue = "\(cur) / \(total)"
        }
        let marked = currentSlot().map { session.inkDoc.isBookmarked($0.key) } ?? false
        if marked != lastDisplayedBookmarked {
            lastDisplayedBookmarked = marked
            bookmarkButton.image = marked ? Self.iconBookmarkFilled : Self.iconBookmark
            bookmarkButton.contentTintColor = marked ? .systemOrange : nil
        }
        if session.virtualResult?.isHobonichi == true {
            updateHobonichiRibbonState()
        }
    }

    // MARK: - Save & Smart Idle Google Drive Sync

    private func scheduleSave(for session: MacTabSession) {
        session.isDirty = true
        saveWorkItem?.cancel()
        cancelIdleCheckTimer()
        syncManager.cancelScheduledSync(for: session.relativePath)
        let item = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session else { return }
            self.saveSessionNow(session, flushDriveImmediately: false)
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.50, execute: item)
    }

    func saveAllDirtySessionsBeforeTerminate() {
        commitActiveTextBox()
        cancelMacShapeHoldTimer()
        closeSplitView()
        saveWorkItem?.cancel()
        saveWorkItem = nil
        compactWorkItem?.cancel()
        compactWorkItem = nil
        cancelIdleCheckTimer()
        if let active = activeReaderSession {
            active.savedPageIndex = canvasView.currentPageIndex
            if !active.lastPageStorageKey.isEmpty {
                UserDefaults.standard.set(active.savedPageIndex + 1, forKey: active.lastPageStorageKey)
            }
        }
        for session in tabs where !session.isLibrary {
            syncManager.cancelScheduledSync(for: session.relativePath)
            if session.isDirty || session.hasUncompactedWAL {
                saveSessionNow(session, flushDriveImmediately: false, synchronous: true, scheduleDriveSync: false, forceFullCompaction: true)
            }
        }
        // Drain any asynchronous save already in flight before Cmd+Q terminates.
        saveQueue.sync {}
        canvasView.hibernate()
    }

    private func scheduleWALCompaction(for session: MacTabSession) {
        compactWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session else { return }
            self.compactWorkItem = nil
            guard self.tabs.contains(where: { $0 === session }), session.hasUncompactedWAL else { return }
            self.saveSessionNow(session, flushDriveImmediately: false, scheduleDriveSync: false, forceFullCompaction: true)
        }
        compactWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 45.0, execute: item)
    }

    private func saveSessionNow(
        _ session: MacTabSession,
        flushDriveImmediately: Bool,
        synchronous: Bool = false,
        scheduleDriveSync: Bool = true,
        forceFullCompaction: Bool = false
    ) {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        let needsWork = session.isDirty || (forceFullCompaction && session.hasUncompactedWAL) || (flushDriveImmediately && session.hasUncompactedWAL)
        guard needsWork, let targetURL = session.pdfURL else { return }
        if !session.isInitialInkLoaded {
            session.pendingSaveAfterLoad = true
            return
        }
        let wasDirty = session.isDirty
        session.isDirty = false
        var snapshot = session.inkDoc
        snapshot.name = session.relativePath
        let docToSave = snapshot
        let rel = session.relativePath

        let shouldFullCompact = forceFullCompaction || flushDriveImmediately || synchronous
        if !shouldFullCompact,
           let base = session.walBaselineDoc,
           let deltas = InkWALStore.computeDelta(from: base, to: docToSave) {
            if deltas.isEmpty {
                return
            }
            session.walBaselineDoc = docToSave
            session.hasUncompactedWAL = true
            saveQueue.async { [weak self, weak session] in
                do {
                    try InkWALStore.append(deltas, for: targetURL)
                } catch {
                    NSLog("[PencilInkMac] Failed to append WAL for %@: %@", rel, error.localizedDescription)
                    Task { @MainActor [weak session] in
                        session?.isDirty = true
                        session?.walBaselineDoc = base
                    }
                    return
                }
                Task { @MainActor [weak self, weak session] in
                    guard let self, let session else { return }
                    self.scheduleWALCompaction(for: session)
                    guard scheduleDriveSync,
                          self.syncManager.config.isConnected,
                          self.syncManager.config.autoSync,
                          MacPreferences.shared.syncMode == .smart,
                          self.activeTextEditor == nil else { return }
                    self.syncManager.scheduleBookSync(
                        pdfURL: targetURL,
                        relativePath: rel,
                        delaySeconds: 1.6,
                        localDocProvider: { [weak session] in session?.inkDoc ?? docToSave },
                        onMerged: { [weak self, weak session] merged in
                            guard let self, let session else { return }
                            self.applyLoadedOrRemoteInkDoc(merged, to: session)
                        }
                    )
                    if self.activeTabID == session.id {
                        self.scheduleNextIdleCheck(stage: 0)
                    }
                }
            }
            return
        }

        compactWorkItem?.cancel()
        compactWorkItem = nil
        if synchronous {
            var writeError: Error?
            saveQueue.sync {
                do {
                    try docToSave.save(for: targetURL)
                } catch {
                    writeError = error
                }
            }
            if let error = writeError {
                NSLog("[PencilInkMac] Failed to save %@ before terminate: %@", rel, error.localizedDescription)
                if wasDirty { session.isDirty = true }
            } else {
                session.walBaselineDoc = docToSave
                session.hasUncompactedWAL = false
            }
            return
        }
        session.walBaselineDoc = docToSave
        session.hasUncompactedWAL = false
        saveQueue.async { [weak self, weak session] in
            do {
                try docToSave.save(for: targetURL)
            } catch {
                NSLog("[PencilInkMac] Failed to save %@: %@", rel, error.localizedDescription)
                Task { @MainActor [weak session] in
                    if wasDirty { session?.isDirty = true }
                    session?.hasUncompactedWAL = true
                }
                return
            }
            guard scheduleDriveSync else { return }
            Task { @MainActor [weak self, weak session] in
                guard let self, let session else { return }
                guard self.syncManager.config.isConnected,
                      self.syncManager.config.autoSync,
                      MacPreferences.shared.syncMode == .smart else { return }
                if flushDriveImmediately {
                    self.syncManager.cancelScheduledSync(for: rel)
                    self.triggerDriveSync(for: session, forceFolderScan: false)
                } else if self.activeTextEditor == nil {
                    self.syncManager.scheduleBookSync(
                        pdfURL: targetURL,
                        relativePath: rel,
                        delaySeconds: 1.6,
                        localDocProvider: { [weak session] in session?.inkDoc ?? docToSave },
                        onMerged: { [weak self, weak session] merged in
                            guard let self, let session else { return }
                            self.applyLoadedOrRemoteInkDoc(merged, to: session)
                        }
                    )
                    if self.activeTabID == session.id {
                        self.scheduleNextIdleCheck(stage: 0)
                    }
                }
            }
        }
    }

    private func startSmartDriveSync(for session: MacTabSession) {
        guard syncManager.config.isConnected,
              syncManager.config.autoSync,
              MacPreferences.shared.syncMode == .smart else { return }
        let hasPending = syncManager.hasPendingRemoteOrOfflineUpdate(for: session.relativePath)
        let recentlyChecked = session.lastDriveCheckAt.map { Date().timeIntervalSince($0) < 60.0 } ?? false
        if hasPending || !recentlyChecked {
            triggerDriveSync(for: session, forceFolderScan: false)
        }
        scheduleNextIdleCheck(stage: 0)
    }

    private func triggerDriveSync(for session: MacTabSession, forceFolderScan: Bool, silent: Bool = true, onComplete: ((Bool) -> Void)? = nil) {
        guard session.isInitialInkLoaded, syncManager.config.isConnected, syncManager.isOnline, let url = session.pdfURL else {
            onComplete?(false)
            return
        }
        if session.isDirty || session.hasUncompactedWAL {
            saveSessionNow(session, flushDriveImmediately: false, scheduleDriveSync: false, forceFullCompaction: true)
        }
        let snap = session.inkDoc
        let rel = session.relativePath
        session.lastDriveCheckAt = Date()
        Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            if let (merged, changed) = await self.syncManager.syncBook(
                pdfURL: url,
                relativePath: rel,
                localDoc: snap,
                forceFolderScan: forceFolderScan,
                pushOnly: false,
                silent: silent
            ) {
                if changed {
                    self.applyLoadedOrRemoteInkDoc(merged, to: session)
                }
                onComplete?(changed)
            } else {
                onComplete?(false)
            }
        }
    }

    private func cancelIdleCheckTimer() {
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
    }

    /// Foreground-only Adaptive Changes-API Pulse (~300 B when idle, 0 folder scans when unchanged!):
    /// - Active collaboration (stages 0..3): every 6s
    /// - Calm (stages 4..6): every 15s
    /// - Idle (stages 7..9): every 45s
    /// - Standby cutoff (stage >= 10): cancels timer completely (0.00 wakeups/hr!) until a real event wakes sync.
    private func scheduleNextIdleCheck(stage: Int) {
        cancelIdleCheckTimer()
        guard syncManager.config.isConnected,
              syncManager.config.autoSync,
              MacPreferences.shared.syncMode == .smart else { return }
        if let win = window, !win.occlusionState.contains(.visible) { return }

        guard let delaySec = SyncStandbyPolicy.nextDelaySeconds(
            stage: stage,
            multiplier: PowerGovernor.shared.budget.syncIntervalMultiplier
        ) else {
            return
        }
        let leewaySec = max(1, min(10, delaySec / 3))

        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .seconds(delaySec), leeway: .seconds(leewaySec))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelIdleCheckTimer()
            Task { @MainActor in
                guard self.window?.occlusionState.contains(.visible) == true,
                      self.syncManager.config.isConnected,
                      self.syncManager.config.autoSync,
                      MacPreferences.shared.syncMode == .smart else {
                    return
                }
                if self.activeTextEditor != nil || (self.activeReaderSession?.isDirty == true) {
                    self.scheduleNextIdleCheck(stage: 0)
                    return
                }
                let activeRel = self.activeReaderSession?.relativePath
                let check = await self.syncManager.checkDriveChangesLightly(forBookRelativePath: activeRel)
                switch check {
                case .bookChanged:
                    if let session = self.activeReaderSession {
                        self.triggerDriveSync(for: session, forceFolderScan: false) { [weak self] _ in
                            self?.scheduleNextIdleCheck(stage: 0)
                        }
                    } else {
                        self.scheduleNextIdleCheck(stage: 0)
                    }
                case .vaultStructureChanged:
                    if self.vault.vaultURL != nil {
                        _ = await self.syncManager.syncVault(vault: self.vault, force: true)
                    }
                    self.scheduleNextIdleCheck(stage: 0)
                case .noChanges, .failed:
                    self.scheduleNextIdleCheck(stage: stage + 1)
                }
            }
        }
        idleCheckTimer = t
        t.resume()
    }

    // MARK: - NSWindowDelegate

    func handleSystemSleepOrHide() {
        cancelIdleCheckTimer()
        occlusionTrimTimer?.cancel()
        occlusionTrimTimer = nil
        canvasView.handleWindowVisibilityChanged(visible: false)
        for session in tabs where !session.isLibrary && (session.isDirty || session.hasUncompactedWAL) {
            saveSessionNow(session, flushDriveImmediately: false, forceFullCompaction: true)
        }
        MacIOSurfacePool.shared.purgeAll()
        StrokePathCache.shared.purge()
        syncManager.trimInMemoryCaches(keeping: activeReaderSession?.relativePath)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = window else { return }
        let visible = win.occlusionState.contains(.visible)
        canvasView.handleWindowVisibilityChanged(visible: visible)
        if !visible {
            cancelIdleCheckTimer()
            occlusionTrimTimer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(deadline: .now() + .seconds(8), leeway: .seconds(3))
            t.setEventHandler { [weak self] in
                guard let self else { return }
                self.occlusionTrimTimer?.cancel()
                self.occlusionTrimTimer = nil
                guard self.window?.occlusionState.contains(.visible) == false else { return }
                MacIOSurfacePool.shared.purgeAll()
                StrokePathCache.shared.purge()
                self.syncManager.trimInMemoryCaches(keeping: self.activeReaderSession?.relativePath)
            }
            occlusionTrimTimer = t
            t.resume()
        } else {
            occlusionTrimTimer?.cancel()
            occlusionTrimTimer = nil
            if idleCheckTimer == nil {
                scheduleNextIdleCheck(stage: 0)
            }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard activeTextEditor == nil,
              syncManager.config.isConnected,
              syncManager.config.autoSync,
              MacPreferences.shared.syncMode == .smart else { return }
        let now = Date()
        let awaySec = lastResignedAt.map { now.timeIntervalSince($0) } ?? 0
        if awaySec >= 6.0 {
            let activeRel = activeReaderSession?.relativePath
            Task { @MainActor [weak self] in
                guard let self else { return }
                let res = await self.syncManager.checkDriveChangesLightly(forBookRelativePath: activeRel)
                switch res {
                case .bookChanged:
                    if let s = self.activeReaderSession, s.isInitialInkLoaded {
                        self.triggerDriveSync(for: s, forceFolderScan: false)
                    }
                case .vaultStructureChanged:
                    if self.vault.vaultURL != nil {
                        _ = await self.syncManager.syncVault(vault: self.vault, force: true)
                    }
                case .noChanges, .failed:
                    break
                }
                self.scheduleNextIdleCheck(stage: 0)
            }
        } else if idleCheckTimer == nil {
            scheduleNextIdleCheck(stage: 0)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        lastResignedAt = Date()
        canvasView.resetSpacebarPanState()
    }

    func windowWillClose(_ notification: Notification) {
        cancelIdleCheckTimer()
        if activeReaderSession != nil {
            hibernateActiveReaderSession(flushDriveImmediately: true)
        }
        for session in tabs where !session.isLibrary {
            saveSessionNow(session, flushDriveImmediately: true)
        }
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarToggle, .undoRedo, .bookmark, .flexibleSpace, .toolMode, .flexibleSpace, .pageIndicator, .zoomControls, .paperMode, .splitView, .syncStatus, .diagnostics]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarToggle, .undoRedo, .bookmark, .flexibleSpace, .toolMode, .flexibleSpace, .pageIndicator, .zoomControls, .paperMode, .splitView, .syncStatus, .diagnostics]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case .sidebarToggle:
            sidebarToggleBtn.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Sidebar") ?? NSImage()
            sidebarToggleBtn.bezelStyle = .texturedRounded
            sidebarToggleBtn.target = self
            sidebarToggleBtn.action = #selector(toggleSidebarAction)
            sidebarToggleBtn.toolTip = "Toggle Outline / Search Sidebar (⌘⌥S)"
            item.view = sidebarToggleBtn
            item.label = "Sidebar"

        case .undoRedo:
            undoRedoSegment.segmentCount = 2
            undoRedoSegment.trackingMode = .momentary
            undoRedoSegment.setImage(NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "Undo"), forSegment: 0)
            undoRedoSegment.setImage(NSImage(systemSymbolName: "arrow.uturn.forward", accessibilityDescription: "Redo"), forSegment: 1)
            undoRedoSegment.setToolTip("Undo (⌘Z)", forSegment: 0)
            undoRedoSegment.setToolTip("Redo (⇧⌘Z)", forSegment: 1)
            undoRedoSegment.setWidth(30, forSegment: 0)
            undoRedoSegment.setWidth(30, forSegment: 1)
            undoRedoSegment.target = self
            undoRedoSegment.action = #selector(undoRedoSegmentClicked(_:))
            syncUndoRedoToolbarState()
            item.view = undoRedoSegment
            item.label = "Undo / Redo"

        case .toolMode:
            modeSegment.segmentCount = 7
            modeSegment.trackingMode = .selectOne
            modeSegment.setLabel("Read", forSegment: 0)
            modeSegment.setLabel("Pen", forSegment: 1)
            modeSegment.setLabel("Highlight", forSegment: 2)
            modeSegment.setLabel("Eraser", forSegment: 3)
            modeSegment.setLabel("Text", forSegment: 4)
            modeSegment.setLabel("Tape", forSegment: 5)
            modeSegment.setLabel("Lasso", forSegment: 6)
            modeSegment.setImage(NSImage(systemSymbolName: "book", accessibilityDescription: "Read"), forSegment: 0)
            modeSegment.setImage(NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "Pen"), forSegment: 1)
            modeSegment.setImage(NSImage(systemSymbolName: "highlighter", accessibilityDescription: "Highlight"), forSegment: 2)
            modeSegment.setImage(NSImage(systemSymbolName: "eraser", accessibilityDescription: "Eraser"), forSegment: 3)
            modeSegment.setImage(NSImage(systemSymbolName: "textbox", accessibilityDescription: "Text"), forSegment: 4)
            modeSegment.setImage(NSImage(systemSymbolName: DesignIcons.studyTape, accessibilityDescription: "Study Tape"), forSegment: 5)
            modeSegment.setImage(NSImage(systemSymbolName: DesignIcons.lasso, accessibilityDescription: "Lasso"), forSegment: 6)
            modeSegment.setToolTip("Read Mode (⌥⌘R)", forSegment: 0)
            modeSegment.setToolTip("Pen Tool (⌥⌘P)", forSegment: 1)
            modeSegment.setToolTip("Highlighter (⌥⌘H)", forSegment: 2)
            modeSegment.setToolTip("Eraser (⌥⌘E)", forSegment: 3)
            modeSegment.setToolTip("Text Box (⌥⌘T)", forSegment: 4)
            modeSegment.setToolTip("Study Tape (6 / ⇧S)", forSegment: 5)
            modeSegment.setToolTip("Lasso Tool (7 / L)", forSegment: 6)
            modeSegment.setWidth(52, forSegment: 0)
            modeSegment.setWidth(50, forSegment: 1)
            modeSegment.setWidth(68, forSegment: 2)
            modeSegment.setWidth(58, forSegment: 3)
            modeSegment.setWidth(50, forSegment: 4)
            modeSegment.setWidth(52, forSegment: 5)
            modeSegment.setWidth(56, forSegment: 6)
            modeSegment.selectedSegment = canvasView.toolMode.rawValue
            modeSegment.target = self
            modeSegment.action = #selector(modeSegmentChanged)
            item.view = modeSegment
            item.label = "Tools"

        case .bookmark:
            bookmarkButton.bezelStyle = .texturedRounded
            bookmarkButton.image = Self.iconBookmark
            bookmarkButton.toolTip = "Toggle Bookmark (⌘D)"
            bookmarkButton.target = self
            bookmarkButton.action = #selector(toggleBookmarkAction)
            item.view = bookmarkButton
            item.label = "Bookmark"

        case .zoomControls:
            zoomSegment.segmentCount = 3
            zoomSegment.trackingMode = .momentary
            zoomSegment.setImage(NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: "Zoom Out"), forSegment: 0)
            zoomSegment.setImage(NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Fit"), forSegment: 1)
            zoomSegment.setImage(NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "Zoom In"), forSegment: 2)
            zoomSegment.target = self
            zoomSegment.action = #selector(zoomSegmentClicked(_:))
            item.view = zoomSegment
            item.label = "Zoom"

        case .paperMode:
            paperModeButton.bezelStyle = .texturedRounded
            paperModeButton.target = self
            paperModeButton.action = #selector(showPaperModeMenu(_:))
            updatePaperModeButtonIcon()
            item.view = paperModeButton
            item.label = "Paper"

        case .pageIndicator:
            pageField.alignment = .center
            pageField.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            pageField.bezelStyle = .roundedBezel
            pageField.frame = NSRect(x: 0, y: 0, width: 88, height: 24)
            pageField.target = self
            pageField.action = #selector(pageFieldSubmitted)
            item.view = pageField
            item.label = "Page"

        case .splitView:
            splitToggleButton.bezelStyle = .texturedRounded
            splitToggleButton.image = NSImage(systemSymbolName: DesignIcons.splitView, accessibilityDescription: "Split View")
            splitToggleButton.toolTip = "Toggle In-App Split View (⌘\\)"
            splitToggleButton.target = self
            splitToggleButton.action = #selector(toggleSplitViewAction)
            item.view = splitToggleButton
            item.label = "Split"

        case .syncStatus:
            syncButton.bezelStyle = .texturedRounded
            syncButton.image = Self.iconSyncOff
            syncButton.imagePosition = .imageOnly
            syncButton.target = self
            syncButton.action = #selector(syncNowAction)
            item.view = syncButton
            item.label = "Sync"

        case .diagnostics:
            let img = NSImage(systemSymbolName: "gauge.with.dots.needle.bottom.50percent", accessibilityDescription: "Self-Test") ?? NSImage()
            let btn = NSButton(image: img, target: self, action: #selector(openDiagnosticsAction))
            btn.bezelStyle = .texturedRounded
            btn.toolTip = "Performance & Battery Self-Test (⌘⌥B)"
            item.view = btn
            item.label = "Self-Test"

        default:
            return nil
        }
        return item
    }

    // MARK: - Milestone 3C: Lazy In-App Split View (0 MB VRAM / 0% CPU when closed)

    func windowDidResize(_ notification: Notification) {
        if secondaryCanvasView != nil {
            applySplitRatio(splitState.ratio)
        }
    }

    @objc func toggleSplitViewAction() {
        if secondaryCanvasView != nil {
            closeSplitView()
            return
        }
        guard let primary = activeReaderSession else { return }
        if let other = tabs.first(where: { !$0.isLibrary && $0.id != primary.id }) {
            openSplitView(withSession: other, sameBook: false, ownsSession: false)
        } else {
            openSplitView(withSession: primary, sameBook: true, ownsSession: false)
        }
    }

    func openInSplitView(url: URL, relativePath: String, title: String) {
        if let existing = tabs.first(where: { !$0.isLibrary && $0.pdfURL?.standardizedFileURL.path == url.standardizedFileURL.path }) {
            let same = (existing.id == activeReaderSession?.id)
            openSplitView(withSession: existing, sameBook: same, ownsSession: false)
            return
        }
        let tempSession = MacTabSession(
            id: url.standardizedFileURL.path,
            isLibrary: false,
            title: title,
            pdfURL: url,
            relativePath: relativePath
        )
        openSplitView(withSession: tempSession, sameBook: false, ownsSession: true)
    }

    private func openSplitView(withSession target: MacTabSession, sameBook: Bool, ownsSession: Bool) {
        // Release any previous secondary canvas if switching books
        if let prevCanvas = secondaryCanvasView {
            prevCanvas.hibernate()
            prevCanvas.removeFromSuperview()
            secondaryCanvasView = nil
        }
        if secondaryOwnsSession, let prevOwned = secondarySession, prevOwned.id != target.id {
            saveSessionNow(prevOwned, flushDriveImmediately: false)
            prevOwned.virtualResult = nil
        }

        secondarySession = target
        secondaryOwnsSession = ownsSession
        splitState.open(secondaryID: target.id, isSameBook: sameBook)

        let proxy = MacSecondarySplitCanvasDelegateProxy()
        proxy.sessionProvider = { [weak self] in self?.secondarySession }
        proxy.onPageChanged = { [weak self] idx in
            guard let self, let sec = self.secondarySession else { return }
            self.secondaryHeaderView.update(
                title: sec.title,
                pageNumber: idx + 1,
                totalPages: sec.virtualResult?.slots.count ?? 0,
                isSameBook: self.splitState.isSameBook
            )
        }
        proxy.onHighlight = { [weak self] sel, pageIdx, colorHex in
            self?.applySecondaryHighlight(selection: sel, pageIndex: pageIdx, colorHexOverride: colorHex)
        }
        proxy.onSingleClickRead = { [weak self] pt, pageIdx, _ in
            self?.handleSecondarySingleClick(at: pt, pageIndex: pageIdx) ?? false
        }
        secondaryDelegateProxy = proxy

        let secCanvas = MacZeroScrollCanvasView()
        secCanvas.translatesAutoresizingMaskIntoConstraints = false
        secCanvas.toolMode = .read
        secCanvas.canvasDelegate = proxy
        secondaryPaneContainer.addSubview(secCanvas)
        NSLayoutConstraint.activate([
            secCanvas.topAnchor.constraint(equalTo: secondaryHeaderView.bottomAnchor),
            secCanvas.leadingAnchor.constraint(equalTo: secondaryPaneContainer.leadingAnchor),
            secCanvas.trailingAnchor.constraint(equalTo: secondaryPaneContainer.trailingAnchor),
            secCanvas.bottomAnchor.constraint(equalTo: secondaryPaneContainer.bottomAnchor)
        ])
        secondaryCanvasView = secCanvas
        splitDividerView.isHidden = false
        secondaryPaneContainer.isHidden = false
        splitToggleButton.contentTintColor = DesignTokens.nsAccent
        applySplitRatio(splitState.ratio)

        secondaryHeaderView.update(title: target.title, pageNumber: 1, totalPages: target.virtualResult?.slots.count ?? 0, isSameBook: sameBook)

        if let ready = target.virtualResult, let url = target.pdfURL {
            configureSecondaryCanvas(secCanvas, url: url, result: ready, session: target)
        } else if let url = target.pdfURL {
            let targetID = target.id
            let alreadyLoaded = target.isInitialInkLoaded
            let existingInk = target.inkDoc
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var doc = alreadyLoaded ? existingInk : InkDocument.load(for: url)
                guard let built = MacVirtualPDFBuilder.build(from: url, inkDoc: &doc) else { return }
                DispatchQueue.main.async {
                    guard let self, self.secondarySession?.id == targetID, let sc = self.secondaryCanvasView else { return }
                    if !alreadyLoaded {
                        target.inkDoc = doc
                        target.walBaselineDoc = doc
                        target.isInitialInkLoaded = true
                    }
                    target.virtualResult = built
                    target.cachedSlots = built.slots
                    target.cachedIsHobonichi = built.isHobonichi
                    self.configureSecondaryCanvas(sc, url: url, result: built, session: target)
                }
            }
        }
    }

    private func configureSecondaryCanvas(_ secCanvas: MacZeroScrollCanvasView, url: URL, result: MacVirtualPDFResult, session: MacTabSession) {
        secCanvas.configure(
            pdfURL: url,
            document: result.document,
            slots: result.slots,
            isHobonichi: result.isHobonichi,
            initialScale: nil,
            initialAutoScales: true,
            docSnapshotProvider: { [weak session] in
                session?.inkDoc ?? InkDocument.empty(name: "")
            }
        )
        let saved = max(0, min(max(0, result.slots.count - 1), session.savedPageIndex))
        if saved > 0 {
            secCanvas.goToPage(at: saved, triggerSettle: false)
        }
        secondaryHeaderView.update(
            title: session.title,
            pageNumber: saved + 1,
            totalPages: result.slots.count,
            isSameBook: splitState.isSameBook
        )
    }

    private func applySecondaryHighlight(selection: PDFSelection, pageIndex: Int, colorHexOverride: String?) {
        guard let sec = secondarySession, let res = sec.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count,
              let page = res.document.page(at: pageIndex) else { return }
        let slot = res.slots[pageIndex]
        let lines = selection.selectionsByLine()
        guard !lines.isEmpty else { return }
        let crop = page.bounds(for: .cropBox)
        let colorHex = colorHexOverride ?? MacPreferences.shared.activeHlColorHex
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let sx = slot.size.width / max(1.0, crop.width)
        let sy = slot.size.height / max(1.0, crop.height)
        for lineSel in lines {
            let r = lineSel.bounds(for: page)
            guard r.width > 1, r.height > 1 else { continue }
            let yMid = (Double((crop.maxY - r.maxY) * sy + r.height * sy * 0.5) * 100).rounded() / 100
            let x0 = (Double((r.minX - crop.minX) * sx) * 100).rounded() / 100
            let x1 = (Double((r.maxX - crop.minX) * sx) * 100).rounded() / 100
            let stroke = InkStroke(
                id: InkStroke.newID(), t: nowMs, tool: "highlighter", style: "ball",
                color: colorHex, size: max(8.0, min(40.0, Double(r.height * sy) * 1.05)),
                pts: [x0, yMid, 0.5, x1, yMid, 0.5], straight: true,
                _bakedSmooth: false, _smoothLevel: 0, _sens: 1.0, _smartShape: nil
            )
            var list = sec.inkDoc.pages[slot.key] ?? []
            list.append(stroke)
            sec.inkDoc.pages[slot.key] = list
            secondaryCanvasView?.appendStroke(stroke, forPageKey: slot.key)
            if splitState.isSameBook {
                canvasView.appendStroke(stroke, forPageKey: slot.key)
            }
        }
        scheduleSave(for: sec)
    }

    private func handleSecondarySingleClick(at pagePoint: CGPoint, pageIndex: Int) -> Bool {
        guard let sec = secondarySession, let res = sec.virtualResult,
              pageIndex >= 0, pageIndex < res.slots.count else { return false }
        let slot = res.slots[pageIndex]
        if let links = sec.inkDoc.links[slot.key],
           let lIdx = StudyToolsEngine.hitTestDeepLink(at: pagePoint, in: links) {
            let ln = links[lIdx]
            if let rel = ln.targetBookPath, !rel.isEmpty, let target = vault.pdfs.first(where: { $0.relativePath == rel }) {
                openInSplitView(url: target.url, relativePath: target.relativePath, title: target.name)
            } else if let idx = res.slots.firstIndex(where: { $0.key == ln.targetPageKey }) {
                secondaryCanvasView?.goToPage(at: idx, triggerSettle: true)
            } else if let n = Int(ln.targetPageKey) {
                secondaryCanvasView?.goToPage(at: max(0, min(res.slots.count - 1, n - 1)), triggerSettle: true)
            }
            return true
        }
        if let tapes = sec.inkDoc.tapes[slot.key],
           let hitIdx = StudyTapeItem.hitTest(at: pagePoint, in: tapes) {
            if StudyToolsEngine.toggleTapeReveal(id: tapes[hitIdx].id, onPageKey: slot.key, in: &sec.inkDoc) != nil {
                secondaryCanvasView?.refreshAllMountedOverlays()
                if splitState.isSameBook { canvasView.refreshAllMountedOverlays() }
                scheduleSave(for: sec)
                return true
            }
        }
        let visBoxes = StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: sec.inkDoc)
        if !visBoxes.isEmpty, let rawBoxes = sec.inkDoc.texts[slot.key] {
            for box in visBoxes.reversed() {
                if let updated = ChecklistNoteHelper.toggleCheckbox(at: pagePoint, in: box),
                   let rawIdx = rawBoxes.firstIndex(where: { $0.id == box.id }) {
                    var next = rawBoxes
                    next[rawIdx] = updated
                    sec.inkDoc.texts[slot.key] = next
                    sec.inkDoc.updated = max(sec.inkDoc.updated, updated.t)
                    secondaryCanvasView?.refreshAllMountedOverlays()
                    if splitState.isSameBook { canvasView.refreshAllMountedOverlays() }
                    scheduleSave(for: sec)
                    return true
                }
            }
        }
        return false
    }

    func applySplitRatio(_ rawRatio: Double) {
        let clamped = SplitViewMath.clampRatio(rawRatio)
        splitState.setRatio(clamped)
        guard secondaryCanvasView != nil else {
            primaryTrailingConstraint?.constant = 0
            return
        }
        guard let hostView = canvasView.superview else { return }
        let totalW = max(200.0, Double(hostView.bounds.width))
        let rightW = totalW * (1.0 - clamped)
        primaryTrailingConstraint?.constant = -CGFloat(rightW)
        hostView.layoutSubtreeIfNeeded()
    }

    @objc func swapSplitPanesAction() {
        guard let primary = activeReaderSession, let sec = secondarySession, secondaryCanvasView != nil else { return }
        let pPage = canvasView.currentPageIndex
        let sPage = secondaryCanvasView?.currentPageIndex ?? 0
        if splitState.isSameBook {
            canvasView.goToPage(at: sPage, triggerSettle: true)
            secondaryCanvasView?.goToPage(at: pPage, triggerSettle: true)
            updatePageIndicatorAndBookmarkUI()
            return
        }
        let secOwns = secondaryOwnsSession
        if secOwns, !tabs.contains(where: { $0.id == sec.id }) {
            tabs.append(sec)
        }
        secondaryOwnsSession = false
        let prevPrimary = primary
        primary.savedPageIndex = pPage
        sec.savedPageIndex = sPage
        switchToTab(id: sec.id)
        openSplitView(withSession: prevPrimary, sameBook: false, ownsSession: false)
    }

    func closeSplitView() {
        if let sc = secondaryCanvasView {
            sc.hibernate()
            sc.removeFromSuperview()
            secondaryCanvasView = nil
        }
        if secondaryOwnsSession, let owned = secondarySession {
            saveSessionNow(owned, flushDriveImmediately: false)
            owned.virtualResult = nil
        }
        secondaryDelegateProxy = nil
        secondarySession = nil
        secondaryOwnsSession = false
        splitState.close()
        splitDividerView.isHidden = true
        secondaryPaneContainer.isHidden = true
        primaryTrailingConstraint?.constant = 0
        splitToggleButton.contentTintColor = nil
    }

    private func presentSplitSwitchMenu(relativeTo anchor: NSView) {
        let menu = NSMenu()
        if let primary = activeReaderSession {
            let sameItem = NSMenuItem(title: "Same Book (2nd View): \(primary.title)", action: #selector(splitMenuPickSameBook), keyEquivalent: "")
            sameItem.target = self
            sameItem.state = splitState.isSameBook ? .on : .off
            menu.addItem(sameItem)
        }
        let otherTabs = tabs.filter { !$0.isLibrary && $0.id != activeReaderSession?.id }
        if !otherTabs.isEmpty {
            menu.addItem(.separator())
            for tab in otherTabs {
                let mi = NSMenuItem(title: "Tab: \(tab.title)", action: #selector(splitMenuPickTab(_:)), keyEquivalent: "")
                mi.representedObject = tab.id
                mi.target = self
                mi.state = (!splitState.isSameBook && secondarySession?.id == tab.id) ? .on : .off
                menu.addItem(mi)
            }
        }
        if !vault.pdfs.isEmpty {
            menu.addItem(.separator())
            for pdf in vault.pdfs.prefix(16) {
                let mi = NSMenuItem(title: pdf.name, action: #selector(splitMenuPickVaultPDF(_:)), keyEquivalent: "")
                mi.representedObject = pdf.relativePath
                mi.target = self
                menu.addItem(mi)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: anchor)
    }

    @objc private func splitMenuPickSameBook() {
        guard let primary = activeReaderSession else { return }
        openSplitView(withSession: primary, sameBook: true, ownsSession: false)
    }

    @objc private func splitMenuPickTab(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let tab = tabs.first(where: { $0.id == id }) else { return }
        openSplitView(withSession: tab, sameBook: false, ownsSession: false)
    }

    @objc private func splitMenuPickVaultPDF(_ sender: NSMenuItem) {
        guard let rel = sender.representedObject as? String,
              let item = vault.pdfs.first(where: { $0.relativePath == rel }) else { return }
        openInSplitView(url: item.url, relativePath: item.relativePath, title: item.name)
    }
}
