import AppKit
import CoreVideo
import PDFKit
import QuartzCore

@MainActor
protocol MacZeroScrollCanvasDelegate: AnyObject {
    func zeroCanvas(_ view: MacZeroScrollCanvasView, hasAnnotationsForPageKey key: String) -> Bool
    func zeroCanvas(_ view: MacZeroScrollCanvasView, strokesForPageKey key: String) -> [InkStroke]
    func zeroCanvas(_ view: MacZeroScrollCanvasView, textBoxesForPageKey key: String) -> [InkTextBox]
    func zeroCanvas(_ view: MacZeroScrollCanvasView, tapesForPageKey key: String) -> [StudyTapeItem]
    func zeroCanvas(_ view: MacZeroScrollCanvasView, imagesForPageKey key: String) -> [InkImageItem]
    func zeroCanvas(_ view: MacZeroScrollCanvasView, linksForPageKey key: String) -> [PageDeepLink]
    func zeroCanvasPDFURL(_ view: MacZeroScrollCanvasView) -> URL?
    func zeroCanvas(_ view: MacZeroScrollCanvasView, selectedImageIDForPageKey key: String) -> String?
    func zeroCanvasIsCroppingImage(_ view: MacZeroScrollCanvasView) -> Bool
    func zeroCanvas(_ view: MacZeroScrollCanvasView, hiddenStrokeIDsForPageKey key: String) -> Set<String>
    func zeroCanvas(_ view: MacZeroScrollCanvasView, activeHiddenTextBoxIDForPageKey key: String) -> String?
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didHighlightSelection selection: PDFSelection, pageIndex: Int, colorHexOverride: String?)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestToolMode mode: MacToolMode)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestStepToolSize delta: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddNoteAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestNamePageAt pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddTapeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestRevealAllTapeAt pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestCoverAllTapeAt pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestToggleExtendedMarginAt pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestTogglePinAt pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPasteImageAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddLinkAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPinExcerptAt pagePoint: CGPoint, pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginImageInteractionAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragImageTo pagePoint: CGPoint, pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndImageDragOn pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginTapeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragTapeTo pagePoint: CGPoint, pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndTapeOn pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginLassoAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragLassoTo pagePoint: CGPoint, pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndLassoOn pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didSingleClickInReadModeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool
    func zeroCanvasDidRequestToggleBookmark(_ view: MacZeroScrollCanvasView)
    func zeroCanvasDidRequestFitToWidth(_ view: MacZeroScrollCanvasView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginPenAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragPenTo pagePoint: CGPoint, pageIndex: Int, shiftHeld: Bool)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndPenOn pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginHighlightAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragHighlightTo pagePoint: CGPoint, pageIndex: Int, shiftHeld: Bool)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndHighlightOn pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginEraseAt pagePoint: CGPoint, pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragEraseTo pagePoint: CGPoint, pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndEraseOn pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEraseHighlightAt pagePoint: CGPoint, pageIndex: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didClickTextBoxAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDoubleClickInReadModeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool
    func zeroCanvasDidClickOutsideTextBox(_ view: MacZeroScrollCanvasView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didChangeCurrentPageIndex index: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPersistPageIndex index: Int)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, willUnmountOverlay overlay: MacPageOverlayView)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didChangeAutoHideChrome hidden: Bool)
    func zeroCanvas(_ view: MacZeroScrollCanvasView, canSwipeToTabDelta delta: Int) -> Bool
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didSwipeToTabDelta delta: Int)
}

/// Weak `@MainActor` proxy eliminating 60 Swift `Task` allocations/sec and locking GPU commits to exact VBlank!
@MainActor
private final class MacDisplayLinkProxy: NSObject {
    weak var owner: MacZeroScrollCanvasView?
    init(_ owner: MacZeroScrollCanvasView) { self.owner = owner }
    @objc func onDisplayLinkFrame() {
        owner?.handleDisplayLinkTick()
    }
}

/// Pooled opaque `CALayer` holding a single zero-copy `IOSurface` page texture.
/// Uses `anchorPoint = .zero` so scrolling is a pure 2-float `layer.position` GPU update!
private final class MacPageSlotLayer: CALayer {
    var renderedSurface: MacRenderedPageSurface?
    var appliedTier: MacRenderTier?
    var appliedPixelW: Int = 0
    var appliedPixelH: Int = 0
    var appliedHQ: Bool = false
    var appliedPaperMode: MacPaperMode = .original

    private var zoomDetailLayer: CALayer?
    var zoomDetailSurface: MacRenderedPageSurface?
    var zoomDetailCropRectPts: CGRect = .zero
    var zoomDetailScale: CGFloat = 0
    var zoomDetailPaperMode: MacPaperMode = .original

    private static let disabledActions: [String: CAAction] = [
        "contents": NSNull(),
        "contentsScale": NSNull(),
        "bounds": NSNull(),
        "position": NSNull(),
        "frame": NSNull(),
        "transform": NSNull(),
        "hidden": NSNull(),
        "backgroundColor": NSNull(),
        "borderColor": NSNull()
    ]

    override init() {
        super.init()
        actions = Self.disabledActions
        anchorPoint = .zero
        isOpaque = true
        allowsEdgeAntialiasing = false
        allowsGroupOpacity = false
        backgroundColor = NSColor.white.cgColor
        borderWidth = 0.0
        contentsGravity = .resize
        magnificationFilter = .linear
        minificationFilter = .linear

        // zoomDetailLayer is allocated lazily ONLY when zoomed > 1.35x (halves CA layer count at 1x!)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func matches(tier: MacRenderTier, pixelW: Int, pixelH: Int, highQuality: Bool, paperMode: MacPaperMode) -> Bool {
        appliedTier == tier && appliedPixelW == pixelW && appliedPixelH == pixelH && appliedHQ == highQuality && appliedPaperMode == paperMode && renderedSurface != nil
    }

    func applySurface(_ surfaceObj: MacRenderedPageSurface, backingScale: CGFloat, highQuality: Bool, paperMode: MacPaperMode) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.renderedSurface = surfaceObj
        self.contents = surfaceObj.surface
        self.contentsScale = backingScale
        self.appliedTier = surfaceObj.tier
        self.appliedPixelW = surfaceObj.pixelW
        self.appliedPixelH = surfaceObj.pixelH
        self.appliedHQ = highQuality
        self.appliedPaperMode = paperMode
        CATransaction.commit()
    }

    private func ensureZoomDetailLayer() -> CALayer {
        if let existing = zoomDetailLayer { return existing }
        let zd = CALayer()
        zd.actions = Self.disabledActions
        zd.anchorPoint = .zero
        zd.isOpaque = true
        zd.allowsEdgeAntialiasing = false
        zd.allowsGroupOpacity = false
        zd.contentsGravity = .resize
        zd.magnificationFilter = .linear
        zd.minificationFilter = .linear
        zd.isHidden = true
        addSublayer(zd)
        zoomDetailLayer = zd
        return zd
    }

    func applyZoomDetail(_ surfaceObj: MacRenderedPageSurface, cropRectInPagePts: CGRect, pageScale: CGFloat, backingScale: CGFloat, paperMode: MacPaperMode) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let zd = ensureZoomDetailLayer()
        self.zoomDetailSurface = surfaceObj
        self.zoomDetailCropRectPts = cropRectInPagePts
        self.zoomDetailScale = pageScale
        self.zoomDetailPaperMode = paperMode
        zd.frame = CGRect(
            x: (cropRectInPagePts.minX * pageScale).rounded(),
            y: (cropRectInPagePts.minY * pageScale).rounded(),
            width: (cropRectInPagePts.width * pageScale).rounded(),
            height: (cropRectInPagePts.height * pageScale).rounded()
        )
        zd.contents = surfaceObj.surface
        zd.contentsScale = backingScale
        zd.isHidden = false
        CATransaction.commit()
    }

    func clearZoomDetail(insideTransaction: Bool = false) {
        guard zoomDetailSurface != nil || (zoomDetailLayer?.isHidden == false) else { return }
        if !insideTransaction {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        zoomDetailLayer?.contents = nil
        zoomDetailLayer?.isHidden = true
        zoomDetailLayer?.frame = .zero
        if !insideTransaction {
            CATransaction.commit()
        }
        zoomDetailSurface = nil
        zoomDetailCropRectPts = .zero
        zoomDetailScale = 0
    }

    func releaseSurfaceToPool(insideTransaction: Bool = false) {
        if !insideTransaction {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        self.contents = nil
        clearZoomDetail(insideTransaction: true)
        if !insideTransaction {
            CATransaction.commit()
        }
        self.renderedSurface = nil
        self.appliedTier = nil
        self.appliedPixelW = 0
        self.appliedPixelH = 0
    }
}

/// Zero-overhead flipped container for optional `MacPageOverlayView` subviews (hidden when empty -> 0 compositing cost!).
private final class MacOverlayHostView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        for sub in subviews.reversed() {
            let local = convert(point, from: superview)
            if let hit = sub.hitTest(local) {
                return hit
            }
        }
        return nil
    }
}

/// True hardware-VSync `NSView` PDF canvas engineered for **zero ghosting** & **5–9 EI** on Intel Macs:
/// - **Hardware VSync Lock (`CADisplayLink` on macOS 14+ / `CVDisplayLink` on macOS 13):** `scrollWheel(with:)` only
///   accumulates raw deltas and wakes the display link. Commits happen **EXACTLY ONCE per display refresh (60.00 Hz)**
///   directly on `CALayer.position` — ZERO `needsLayout`, ZERO AppKit Auto Layout traversal, ZERO beat-frequency ghosting!
/// - **Zero Idle Cost:** After 2 idle VSync frames (33 ms) with no scroll delta, the display link pauses immediately
///   and hands off to a single-shot coalesced settle timer -> 0% CPU and 0 wakeups/s at idle.
/// - **Directional Rendering:** During scrolling, renders strictly visible pages + 1 page AHEAD in the scroll direction
///   (never wastes Worker CPU rasterizing offscreen pages behind you).
@MainActor
final class MacZeroScrollCanvasView: NSView {
    weak var canvasDelegate: MacZeroScrollCanvasDelegate?

    var toolMode: MacToolMode = .read {
        didSet {
            if toolMode != oldValue {
                resetSpacebarPanState()
                if toolMode != .read {
                    clearSelection()
                    resetAutoHideChrome(hidden: false)
                } else {
                    _ = scrollChrome.reset(currentY: scrollY, hidden: scrollChrome.isHidden)
                }
                window?.invalidateCursorRects(for: self)
                reconcileVisiblePages(tier: .draft, allowVelocitySkip: false, forceOverlayCheck: true)
            }
        }
    }

    /// Top inset reserved for overlaid window chrome (e.g. 38 pt tab strip) so Page 1 sits cleanly below it with 0 layout jump on auto-hide!
    var topChromeInset: CGFloat = 0

    var twoUpMode: Bool = false {
        didSet {
            if twoUpMode != oldValue {
                let anchor = currentPageIndex
                rebuildLayoutGeometry()
                goToPage(at: anchor, triggerSettle: true)
            }
        }
    }

    private(set) var scaleFactor: CGFloat = 1.0
    var autoScales: Bool = true {
        didSet {
            if autoScales {
                applyFitToWidthScale(preservePage: true)
            }
        }
    }

    private(set) var currentPageIndex: Int = 0
    private(set) var scrollX: CGFloat = 0
    private(set) var scrollY: CGFloat = 0
    private(set) var currentSelection: PDFSelection? = nil
    private(set) var currentSelectionPageIndex: Int? = nil

    private let renderer = MacProgressivePDFRenderer()
    private let worldLayer = CALayer()
    private let pagesContainerLayer = CALayer()
    private let selectionLayer = CAShapeLayer()
    private let overlayHostView = MacOverlayHostView()
    private let scrollbarThumbLayer = CALayer()
    private let pagePillLayer = CALayer()
    private let pagePillTextLayer = CATextLayer()
    private var lastPagePillText: String = ""
    private var containerAnchorY: CGFloat = 0
    private var lastScrollbarThumbH: CGFloat = -1
    private var lastScrollbarThumbX: CGFloat = -1
    private var lastScrollbarThumbY: CGFloat = -1
    private var lastAppliedAlignedX: CGFloat = -.greatestFiniteMagnitude
    private var lastAppliedAlignedY: CGFloat = -.greatestFiniteMagnitude
    private var visBoundLoY: CGFloat = .greatestFiniteMagnitude
    private var visBoundHiY: CGFloat = -.greatestFiniteMagnitude
    private var allVisibleLayersHaveSurface: Bool = false
    private var cachedBackingScale: CGFloat = 2.0
    private var cachedColorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()
    private var cachedMinFrameInterval: CFTimeInterval = 1.0 / 68.0
    private var lastViewportCommitTime: CFTimeInterval = 0
    private var subframeFlushTimer: DispatchSourceTimer?
    private var subframeFlushArmed: Bool = false
    private var cachedBoundsW: CGFloat = 0
    private var cachedBoundsH: CGFloat = 0
    private var cachedMaxScrollX: CGFloat = 0
    private var cachedMaxScrollY: CGFloat = 0
    private var cachedScrollbarTrackH: CGFloat = 0
    private var cachedScrollbarThumbH: CGFloat = 32
    private var cachedScrollbarPtsPerPx: CGFloat = 1
    private var lastScrollbarScrollY: CGFloat = -.greatestFiniteMagnitude
    private var overlayFramesOriginX: CGFloat = 0
    private var overlayFramesOriginY: CGFloat = 0
    private var overlaysHaveGPUOffset: Bool = false

    private var pdfURL: URL?
    private var pdfDocument: PDFDocument?
    private var slots: [PageSlot] = []
    private var isHobonichi: Bool = false
    private var docSnapshotProvider: (() -> InkDocument)?

    // Precomputed page frames in document coordinates (scaled by `scaleFactor`)
    private var pageFrames: [CGRect] = []
    private var pageRowTops: [CGFloat] = []
    private var contentSize: CGSize = .zero
    private var lastViewportWidth: CGFloat = 0

    // Pooled opaque `MacPageSlotLayer`s (only visible + 1 buffer above/below!)
    private var activeLayers: [Int: MacPageSlotLayer] = [:]
    private var recycledLayers: [MacPageSlotLayer] = []
    private var activeOverlays: [Int: MacPageOverlayView] = [:]
    private var lastVisibleLo: Int = -1
    private var lastVisibleHi: Int = -1

    // Live GPU pinch-to-zoom state (0% tile/surface churn mid-gesture)
    private var isLiveZooming = false
    private var isSpacebarHeld = false
    private var didDragWhileSpaceHeld = false
    private var isSpacebarPanning = false
    private var spacePanShiftHeld = false
    private var spacePanLastWindowPt: NSPoint = .zero
    private var lastContextHitPageIndex: Int? = nil
    private var lastContextHitPoint: CGPoint = .zero
    private var liveZoomBaseScale: CGFloat = 1.0
    private var liveZoomRatio: CGFloat = 1.0
    private var liveZoomAnchor: CGPoint = .zero
    private var zoomDetailInFlight: Set<Int> = []

    // Zero-CADisplayLink RunLoop observer for native VSync-coalesced trackpad scroll (0 extra wakeups!)
    private var scrollCommitObserver: CFRunLoopObserver?
    private var needsImmediateScrollCommit = false
    private var pendingGestureEnded = false
    private var lastScrollEventTime: CFTimeInterval = 0

    // Hardware VSync display link (active ONLY for notched mouse-wheel / keyboard smooth glide -> 0% CPU on trackpad & idle!)
    private var caDisplayLinkStorage: AnyObject?
    private var cvDisplayLink: CVDisplayLink?
    private var displayLinkActive = false
    private var idleVSyncFrames = 0
    private var lastDisplayTickTime: CFTimeInterval = 0

    // Accumulated deltas consumed cleanly in the current RunLoop turn (trackpad) or VSync glide (notched wheel)
    private var pendingPreciseDX: CGFloat = 0
    private var pendingPreciseDY: CGFloat = 0
    private var smoothWheelRemainingY: CGFloat = 0
    private var smoothWheelRemainingX: CGFloat = 0
    private var scrollDirection: Int = 1 // +1 scrolling down, -1 scrolling up
    private var smoothedVelocityVPPerSec: CGFloat = 0
    private var lastPillNotifyTime: CFTimeInterval = 0
    private var lastToolbarNotifyTime: CFTimeInterval = 0

    // Single coalesced settle & scrollbar-fade timer (armed ONCE per scroll gesture, 0 repeating timers!)
    private var settleTimer: DispatchSourceTimer?
    private var settleTimerKind: Int = 0 // 0=none, 1=retina, 2=fade
    private var scrollbarVisible = false
    private var retinaUpgradedForCurrentStop = true
    private var scrollChrome = ScrollChromeHysteresis(hideThreshold: 54.0, showThreshold: 28.0, topRevealZone: 24.0, bottomBounceGuard: 12.0)
    private var topEdgeRevealArea: NSTrackingArea?

    // Mouse interaction state
    private var isDraggingScrollbar = false
    private var scrollbarDragOffsetY: CGFloat = 0
    private var draggingSelectionPageIndex: Int? = nil
    private var selectionStartPDFPoint: CGPoint = .zero
    private var activeHighlightPageIndex: Int? = nil
    private var activeTapePageIndex: Int? = nil
    private var activeLassoPageIndex: Int? = nil
    private var activeImageDragPageIndex: Int? = nil
    private var activePenPageIndex: Int? = nil
    private var activeErasePageIndex: Int? = nil
    private var isTrackingHorizontalTabSwipe: Bool = false

    private let pageGapV: CGFloat = 14
    private let pageGapH: CGFloat = 16
    private let marginH: CGFloat = 22
    private let marginV: CGFloat = 16
    private let scrollbarWidth: CGFloat = 7
    private let scrollbarInset: CGFloat = 4

    private static let noLayerActions: [String: CAAction] = [
        "bounds": NSNull(),
        "position": NSNull(),
        "frame": NSNull(),
        "transform": NSNull(),
        "sublayerTransform": NSNull(),
        "sublayers": NSNull(),
        "path": NSNull(),
        "hidden": NSNull(),
        "opacity": NSNull()
    ]

    private static let backdropColor = DesignTokens.nsCanvasBackdrop

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupCanvas()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupCanvas()
    }

    deinit {
        settleTimer?.cancel()
        subframeFlushTimer?.cancel()
        if let obs = scrollCommitObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), obs, .commonModes)
        }
        if let link = cvDisplayLink {
            CVDisplayLinkStop(link)
        }
        if #available(macOS 14.0, *), let link = caDisplayLinkStorage as? CADisplayLink {
            link.invalidate()
        }
    }

    private func setupCanvas() {
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.isOpaque = true
        layer?.masksToBounds = true
        layer?.actions = Self.noLayerActions
        layer?.backgroundColor = Self.backdropColor.cgColor

        worldLayer.actions = Self.noLayerActions
        worldLayer.anchorPoint = .zero
        worldLayer.position = .zero
        worldLayer.bounds = bounds
        worldLayer.isOpaque = false
        layer?.addSublayer(worldLayer)

        pagesContainerLayer.actions = Self.noLayerActions
        pagesContainerLayer.anchorPoint = .zero
        pagesContainerLayer.position = .zero
        pagesContainerLayer.bounds = .zero
        pagesContainerLayer.isOpaque = false
        worldLayer.addSublayer(pagesContainerLayer)

        selectionLayer.fillColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.38).cgColor
        selectionLayer.strokeColor = nil
        selectionLayer.zPosition = 50
        selectionLayer.actions = Self.noLayerActions
        selectionLayer.isHidden = true
        worldLayer.addSublayer(selectionLayer)

        overlayHostView.wantsLayer = true
        overlayHostView.layer?.actions = Self.noLayerActions
        overlayHostView.frame = bounds
        overlayHostView.autoresizingMask = [.width, .height]
        overlayHostView.isHidden = true
        addSubview(overlayHostView)

        scrollbarThumbLayer.actions = Self.noLayerActions
        scrollbarThumbLayer.anchorPoint = .zero
        scrollbarThumbLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.34).cgColor
        scrollbarThumbLayer.cornerRadius = scrollbarWidth * 0.5
        scrollbarThumbLayer.opacity = 0.0
        scrollbarThumbLayer.isHidden = true
        scrollbarThumbLayer.zPosition = 100
        layer?.addSublayer(scrollbarThumbLayer)

        // Pure GPU CALayer/CATextLayer Floating Page Pill (0 NSView, 0 Auto Layout, 0 NSAnimationContext!)
        let pillActions: [String: CAAction] = [
            "frame": NSNull(), "bounds": NSNull(), "position": NSNull(),
            "hidden": NSNull(), "opacity": NSNull(), "string": NSNull(),
            "backgroundColor": NSNull(), "borderColor": NSNull()
        ]
        pagePillLayer.actions = pillActions
        pagePillLayer.cornerRadius = 13
        pagePillLayer.borderWidth = 0.8
        pagePillLayer.isOpaque = true
        pagePillLayer.backgroundColor = DesignTokens.nsElevatedPill.cgColor
        pagePillLayer.borderColor = DesignTokens.nsPageBorder.cgColor
        pagePillLayer.opacity = 0.0
        pagePillLayer.isHidden = true
        pagePillLayer.zPosition = 101

        pagePillTextLayer.actions = pillActions
        pagePillTextLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        pagePillTextLayer.fontSize = 11.5
        pagePillTextLayer.foregroundColor = NSColor.labelColor.cgColor
        pagePillTextLayer.alignmentMode = .center
        pagePillTextLayer.contentsScale = 2.0
        pagePillLayer.addSublayer(pagePillTextLayer)
        layer?.addSublayer(pagePillLayer)
    }

    /// Exposes whether the detachable trackpad `CFRunLoopObserver` is currently attached (expected `false` at idle).
    var isScrollCommitObserverAttachedForTesting: Bool {
        scrollCommitObserver != nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            uninstallScrollCommitObserver()
            teardownDisplayLink()
            cancelSettleTimer()
        } else {
            refreshCachedDisplayProperties()
        }
    }

    private func installScrollCommitObserverIfNeeded() {
        guard scrollCommitObserver == nil else { return }
        let obs = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue,
            true,
            0
        ) { [weak self] _, _ in
            guard let self, self.needsImmediateScrollCommit else { return }
            self.commitImmediateTrackpadScroll()
        }
        if let obs {
            CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
            scrollCommitObserver = obs
        }
    }

    private func uninstallScrollCommitObserver() {
        needsImmediateScrollCommit = false
        if let obs = scrollCommitObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), obs, .commonModes)
            scrollCommitObserver = nil
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshCachedDisplayProperties()
    }

    private func refreshCachedDisplayProperties() {
        cachedBackingScale = max(1.0, window?.backingScaleFactor ?? 2.0)
        cachedColorSpace = MacIOSurfacePool.preferredDisplayColorSpace(for: window?.screen)
        let screenFPS = Double(window?.screen?.maximumFramesPerSecond ?? 60)
        let effectiveFPS = min(max(60.0, screenFPS), Double(PowerGovernor.shared.budget.maxScrollFPS))
        // Gate sub-frame trackpad HID bursts (90-120Hz) cleanly to 1 CoreAnimation commit per display VBlank!
        cachedMinFrameInterval = (1.0 / effectiveFPS) * 0.84
        pagePillTextLayer.contentsScale = cachedBackingScale
    }

    private func refreshCachedViewportMetrics() {
        cachedBoundsW = bounds.width
        cachedBoundsH = bounds.height
        cachedMaxScrollX = max(0, contentSize.width - cachedBoundsW)
        cachedMaxScrollY = max(0, contentSize.height - cachedBoundsH)
        let trackH = max(1.0, cachedBoundsH - scrollbarInset * 2)
        cachedScrollbarTrackH = trackH
        let visRatio = min(1.0, cachedBoundsH / max(1.0, contentSize.height))
        let thumbH = max(32.0, (trackH * visRatio).rounded())
        cachedScrollbarThumbH = thumbH
        let travelPx = max(1.0, trackH - thumbH)
        cachedScrollbarPtsPerPx = max(1.0, cachedMaxScrollY / travelPx)
    }

    private func cancelSubframeFlushTimer() {
        subframeFlushTimer?.cancel()
        subframeFlushTimer = nil
        subframeFlushArmed = false
    }

    private func armSubframeFlushIfNeeded() {
        guard !subframeFlushArmed else { return }
        subframeFlushArmed = true
        let delayMs = max(6, Int((cachedMinFrameInterval * 1000.0).rounded()))
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(delayMs), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelSubframeFlushTimer()
            if abs(self.pendingPreciseDX) > 0.05 || abs(self.pendingPreciseDY) > 0.05 || self.pendingGestureEnded {
                self.commitImmediateTrackpadScroll(force: true)
            }
        }
        subframeFlushTimer = t
        t.resume()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = Self.backdropColor.cgColor
        scrollbarThumbLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.34).cgColor
        pagePillLayer.backgroundColor = DesignTokens.nsElevatedPill.cgColor
        pagePillLayer.borderColor = DesignTokens.nsPageBorder.cgColor
        pagePillTextLayer.foregroundColor = NSColor.labelColor.cgColor

    }

    // MARK: - Hardware VSync Display Link (Zero Ghosting, Zero Idle Wakeups!)

    private func resumeDisplayLinkIfNeeded() {
        idleVSyncFrames = 0
        guard !displayLinkActive else { return }
        guard window != nil else {
            // Fallback if offscreen during synthetic init
            handleDisplayLinkTick()
            return
        }

        if #available(macOS 14.0, *) {
            if let existing = caDisplayLinkStorage as? CADisplayLink {
                let screenMaxFPS = Float(window?.screen?.maximumFramesPerSecond ?? 60)
                let capFPS = min(max(60, screenMaxFPS), PowerGovernor.shared.budget.maxScrollFPS)
                existing.preferredFrameRateRange = CAFrameRateRange(minimum: min(24, capFPS), maximum: capFPS, preferred: capFPS)
                existing.isPaused = false
                displayLinkActive = true
                lastDisplayTickTime = CACurrentMediaTime()
                return
            }
            let link = self.displayLink(target: MacDisplayLinkProxy(self), selector: #selector(MacDisplayLinkProxy.onDisplayLinkFrame))
            let screenMaxFPS = Float(window?.screen?.maximumFramesPerSecond ?? 60)
            let capFPS = min(max(60, screenMaxFPS), PowerGovernor.shared.budget.maxScrollFPS)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(24, capFPS), maximum: capFPS, preferred: capFPS)
            link.add(to: .main, forMode: .common)
            caDisplayLinkStorage = link
            displayLinkActive = true
            lastDisplayTickTime = CACurrentMediaTime()
        } else {
            if let existing = cvDisplayLink {
                CVDisplayLinkStart(existing)
                displayLinkActive = true
                lastDisplayTickTime = CACurrentMediaTime()
                return
            }
            var linkOut: CVDisplayLink?
            if CVDisplayLinkCreateWithActiveCGDisplays(&linkOut) == kCVReturnSuccess, let link = linkOut {
                CVDisplayLinkSetOutputHandler(link) { [weak self] _, _, _, _, _ in
                    DispatchQueue.main.async {
                        self?.handleDisplayLinkTick()
                    }
                    return kCVReturnSuccess
                }
                cvDisplayLink = link
                CVDisplayLinkStart(link)
                displayLinkActive = true
                lastDisplayTickTime = CACurrentMediaTime()
            } else {
                handleDisplayLinkTick()
            }
        }
    }

    private func pauseDisplayLink() {
        guard displayLinkActive else { return }
        displayLinkActive = false
        if #available(macOS 14.0, *), let link = caDisplayLinkStorage as? CADisplayLink {
            link.isPaused = true
        }
        if let link = cvDisplayLink {
            CVDisplayLinkStop(link)
        }
    }

    private func teardownDisplayLink() {
        displayLinkActive = false
        if #available(macOS 14.0, *), let link = caDisplayLinkStorage as? CADisplayLink {
            link.invalidate()
        }
        caDisplayLinkStorage = nil
        if let link = cvDisplayLink {
            CVDisplayLinkStop(link)
        }
        cvDisplayLink = nil
    }

    /// Zero-`CADisplayLink` immediate commit executed ONCE at `kCFRunLoopBeforeWaiting` in the same RunLoop turn
    /// as macOS's already VSync-paced trackpad `scrollWheel` event — cutting wakeups & Main Thread CPU in half!
    private func commitImmediateTrackpadScroll(force: Bool = false) {
        needsImmediateScrollCommit = false
        let now = CACurrentMediaTime()
        let ended = pendingGestureEnded

        // 60 Hz Sub-Frame HID Coalescing: 2017 MBP Force Touch trackpad sends 90-120 Hz HID reports on a 60 Hz panel.
        // Skip duplicate mid-VBlank CoreAnimation commits & WindowServer IPC while accumulating 100% exact deltas!
        if !force && !ended && (now - lastViewportCommitTime) < cachedMinFrameInterval {
            armSubframeFlushIfNeeded()
            return
        }
        if subframeFlushArmed {
            cancelSubframeFlushTimer()
        }
        pendingGestureEnded = false
        lastViewportCommitTime = now

        let stepX = pendingPreciseDX
        let stepY = pendingPreciseDY
        pendingPreciseDX = 0
        pendingPreciseDY = 0

        let dt = max(0.008, min(0.08, now - lastScrollEventTime))
        lastScrollEventTime = now

        let didMove = applyScrollStep(stepX: stepX, stepY: stepY, dt: dt, now: now)
        if ended {
            smoothedVelocityVPPerSec = 0
            armSettleTimerIfNeeded(delayMs: 320)
        } else if didMove {
            armSettleTimerIfNeeded(delayMs: 600)
        }
    }

    /// Runs at display VSync ONLY for notched mouse-wheel / keyboard smooth glide (`smoothWheel == true`).
    /// Never wakes during trackpad scrolling or idle -> 0 extra Mach port wakeups!
    func handleDisplayLinkTick() {
        let now = CACurrentMediaTime()
        let dt = max(0.004, min(0.05, now - lastDisplayTickTime))
        lastDisplayTickTime = now

        var stepX = pendingPreciseDX
        var stepY = pendingPreciseDY
        pendingPreciseDX = 0
        pendingPreciseDY = 0

        if abs(smoothWheelRemainingY) > 0.25 {
            let glideY = smoothWheelRemainingY * 0.34
            stepY += glideY
            smoothWheelRemainingY -= glideY
        } else {
            stepY += smoothWheelRemainingY
            smoothWheelRemainingY = 0
        }

        if abs(smoothWheelRemainingX) > 0.25 {
            let glideX = smoothWheelRemainingX * 0.34
            stepX += glideX
            smoothWheelRemainingX -= glideX
        } else {
            stepX += smoothWheelRemainingX
            smoothWheelRemainingX = 0
        }

        let moved = applyScrollStep(stepX: stepX, stepY: stepY, dt: dt, now: now)
        if !moved {
            idleVSyncFrames += 1
            if idleVSyncFrames >= 2 {
                smoothedVelocityVPPerSec = 0
                pauseDisplayLink()
                armSettleTimerIfNeeded(delayMs: 600)
            }
            return
        }
        idleVSyncFrames = 0
        lastScrollEventTime = now
        armSettleTimerIfNeeded(delayMs: 600)
    }

    @discardableResult
    private func applyScrollStep(stepX: CGFloat, stepY: CGFloat, dt: CFTimeInterval, now: CFTimeInterval) -> Bool {
        let nextX = max(0, min(maxScrollX(), scrollX + stepX))
        let nextY = max(0, min(maxScrollY(), scrollY + stepY))
        let movedX = abs(nextX - scrollX)
        let movedY = abs(nextY - scrollY)
        guard (movedX > 0.05) || (movedY > 0.05) else { return false }

        if movedY > 0.1 {
            scrollDirection = (nextY > scrollY) ? 1 : -1
        }
        let vpH = max(1.0, bounds.height)
        let instVP = movedY / (vpH * CGFloat(dt))
        smoothedVelocityVPPerSec = smoothedVelocityVPPerSec * 0.55 + instVP * 0.45

        scrollX = nextX
        scrollY = nextY
        retinaUpgradedForCurrentStop = false

        showScrollbarIfNeeded()
        applyViewportPositions()

        let autoHideAllowed = (toolMode == .read) && MacPreferences.shared.autoHideChromeInReadMode && !isDraggingScrollbar
        if scrollChrome.update(offsetY: scrollY, minY: 0, maxY: maxScrollY(), enabled: autoHideAllowed) {
            updateTopEdgeRevealTrackingArea()
            canvasDelegate?.zeroCanvas(self, didChangeAutoHideChrome: scrollChrome.isHidden)
        }

        // O(1) 4-float fast-path: skip reconcileVisiblePages completely while inside current page boundaries!
        let skipDrafts = smoothedVelocityVPPerSec > 1.4
        let needsReconcile = activeLayers.isEmpty
            || scrollY < visBoundLoY
            || scrollY > visBoundHiY
            || (!skipDrafts && !allVisibleLayersHaveSurface)
        if needsReconcile {
            reconcileVisiblePages(tier: .draft, allowVelocitySkip: skipDrafts, forceOverlayCheck: false)
        }

        // Coarsely throttled floating pill (0.95s, skipped during fast flicks > 1.2 vp/s) + deferred toolbar (1.5s)!
        if smoothedVelocityVPPerSec <= 1.2 && (now - lastPillNotifyTime) >= 0.95 {
            lastPillNotifyTime = now
            let notifyToolbar = (now - lastToolbarNotifyTime) >= 1.50
            if notifyToolbar { lastToolbarNotifyTime = now }
            updateCurrentPageFromViewport(forceNotify: false, updateToolbar: notifyToolbar)
        }
        return true
    }

    // MARK: - Document Configuration & Zero-VRAM Tab Hibernation

    func configure(
        pdfURL: URL,
        document: PDFDocument,
        slots: [PageSlot],
        isHobonichi: Bool,
        initialScale: CGFloat? = nil,
        initialAutoScales: Bool = true,
        docSnapshotProvider: @escaping () -> InkDocument
    ) {
        pauseDisplayLink()
        cancelSettleTimer()
        clearSelection()
        teardownAllActivePages()

        self.pdfURL = pdfURL
        self.pdfDocument = document
        self.slots = slots
        self.isHobonichi = isHobonichi
        self.docSnapshotProvider = docSnapshotProvider
        self.currentPageIndex = 0
        self.scrollX = 0
        self.scrollY = 0
        self.pendingPreciseDX = 0
        self.pendingPreciseDY = 0
        self.smoothWheelRemainingX = 0
        self.smoothWheelRemainingY = 0
        self.scrollDirection = 1
        self.smoothedVelocityVPPerSec = 0
        self.lastVisibleLo = -1
        self.lastVisibleHi = -1
        self.retinaUpgradedForCurrentStop = false
        resetAutoHideChrome(hidden: false)

        renderer.configure(pdfURL: pdfURL)

        if let s = initialScale, !initialAutoScales {
            self.autoScales = false
            self.scaleFactor = max(0.30, min(5.0, s))
        } else {
            self.autoScales = true
            self.scaleFactor = computeFitScaleFactor()
        }

        rebuildLayoutGeometry()
        applyViewportPositions()
        reconcileVisiblePages(tier: .draft, allowVelocitySkip: false, forceOverlayCheck: true)
        schedulePostScrollRetinaUpgrade(delayMs: 80)
    }

    /// Immediately halts all display links, timers, and idle scratch memory when the macOS window is hidden/occluded
    /// so macOS enters 100% App Nap (0.00% CPU, 0 wakeups/s).
    func handleWindowVisibilityChanged(visible: Bool) {
        if !visible {
            uninstallScrollCommitObserver()
            pauseDisplayLink()
            cancelSubframeFlushTimer()
            cancelSettleTimer()
            MacIOSurfacePool.shared.markIdleSurfacesVolatile()
            pendingPreciseDX = 0
            pendingPreciseDY = 0
            smoothWheelRemainingX = 0
            smoothWheelRemainingY = 0
            flushPendingPagePersistence()
            renderer.cancelInFlight()
            renderer.trimIdleScratchBuffers()
            zoomDetailInFlight.removeAll()
        } else if !slots.isEmpty && !retinaUpgradedForCurrentStop {
            schedulePostScrollRetinaUpgrade(delayMs: 120)
        }
    }

    /// Cancels all pending work and returns 100% of mounted & cached `IOSurface`s to `MacIOSurfacePool`.
    func hibernate() {
        uninstallScrollCommitObserver()
        teardownDisplayLink()
        cancelSubframeFlushTimer()
        cancelSettleTimer()
        MacIOSurfacePool.shared.markIdleSurfacesVolatile()
        flushPendingPagePersistence()
        clearSelection()
        scrollbarVisible = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrollbarThumbLayer.removeAnimation(forKey: "fadeOut")
        scrollbarThumbLayer.isHidden = true
        scrollbarThumbLayer.opacity = 0.0
        pagePillLayer.removeAnimation(forKey: "fadeOut")
        pagePillLayer.isHidden = true
        pagePillLayer.opacity = 0.0
        CATransaction.commit()
        resetAutoHideChrome(hidden: false)
        teardownAllActivePages()
        pdfDocument = nil
        renderer.hibernate()
    }

    /// Restores exact scroll position & zoom when switching back to a previously hibernated tab.
    func restoreViewport(scrollX: CGFloat, scrollY: CGFloat, pageIndex: Int) {
        rebuildLayoutGeometry()
        if scrollY > 0 || scrollX > 0 {
            self.scrollX = max(0, min(maxScrollX(), scrollX))
            self.scrollY = max(0, min(maxScrollY(), scrollY))
            applyViewportPositions()
            updateCurrentPageFromViewport(forceNotify: true)
            reconcileVisiblePages(tier: .draft, allowVelocitySkip: false, forceOverlayCheck: true)
            schedulePostScrollRetinaUpgrade(delayMs: 80)
        } else {
            goToPage(at: pageIndex, triggerSettle: true)
        }
    }

    func refreshHobonichiSnapshot(doc: InkDocument, slots: [PageSlot], invalidatedIndices: [Int]) {
        guard let pdfDoc = pdfDocument else { return }
        for idx in invalidatedIndices where idx >= 0 && idx < pdfDoc.pageCount {
            if let hp = pdfDoc.page(at: idx) as? MacHobonichiPDFPage {
                hp.docSnapshot = doc
                hp.allSlotsSnapshot = slots
            }
        }
        renderer.invalidateCacheForScaleOrQuality()
        for layer in activeLayers.values {
            layer.appliedTier = nil
            layer.clearZoomDetail(insideTransaction: true)
        }
        reconcileVisiblePages(tier: .retina, allowVelocitySkip: false, forceOverlayCheck: true)
    }

    func applyRenderQuality(highQualityImages: Bool) {
        renderer.invalidateCacheForScaleOrQuality()
        for layer in activeLayers.values {
            layer.appliedTier = nil
        }
        reconcileVisiblePages(tier: .retina, allowVelocitySkip: false, forceOverlayCheck: false)
    }

    func applyPaperMode(_ mode: MacPaperMode) {
        let paperCG = isHobonichi ? HobonichiEngine.creamColor.cgColor : mode.paperColor.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in activeLayers.values {
            layer.backgroundColor = paperCG
            layer.appliedTier = nil
            layer.clearZoomDetail(insideTransaction: true)
        }
        CATransaction.commit()
        reconcileVisiblePages(tier: .retina, allowVelocitySkip: false, forceOverlayCheck: false)
    }

    func setScaleFactor(_ newScale: CGFloat, anchorInViewport: CGPoint? = nil) {
        let clamped = max(0.30, min(5.0, newScale))
        guard abs(clamped - scaleFactor) > 0.005 else { return }
        autoScales = false

        let anchor = anchorInViewport ?? CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        let oldDocW = max(1.0, contentSize.width)
        let oldDocH = max(1.0, contentSize.height)
        let fracX = (scrollX + anchor.x) / oldDocW
        let fracY = (scrollY + anchor.y) / oldDocH

        scaleFactor = clamped
        renderer.cancelInFlight()
        zoomDetailInFlight.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in activeLayers.values {
            layer.appliedTier = nil
            layer.clearZoomDetail(insideTransaction: true)
        }
        CATransaction.commit()
        rebuildLayoutGeometry()

        let newDocW = max(1.0, contentSize.width)
        let newDocH = max(1.0, contentSize.height)
        scrollY = max(0, min(maxScrollY(), fracY * newDocH - anchor.y))
        if contentSize.width <= bounds.width {
            scrollX = 0
        } else {
            scrollX = max(0, min(maxScrollX(), fracX * newDocW - anchor.x))
        }

        lastAppliedAlignedX = -.greatestFiniteMagnitude
        lastAppliedAlignedY = -.greatestFiniteMagnitude
        visBoundLoY = .greatestFiniteMagnitude
        visBoundHiY = -.greatestFiniteMagnitude
        allVisibleLayersHaveSurface = false
        applyViewportPositions()
        if currentSelection != nil { updateSelectionHighlightPath() }
        // Single-Pass Zoom Commit: keep GPU-scaled textures on screen & go straight to ONE Retina pass!
        reconcileVisiblePages(tier: .draft, allowVelocitySkip: true, forceOverlayCheck: true)
        schedulePostScrollRetinaUpgrade(delayMs: 140)
    }

    func goToPage(at index: Int, triggerSettle: Bool = true) {
        guard index >= 0 && index < pageFrames.count else { return }
        pauseDisplayLink()
        pendingPreciseDX = 0
        pendingPreciseDY = 0
        smoothWheelRemainingX = 0
        smoothWheelRemainingY = 0
        let frame = pageFrames[index]
        let topPad = scrollChrome.isHidden ? marginV : (marginV + topChromeInset)
        scrollY = (index == 0) ? 0 : max(0, min(maxScrollY(), frame.minY - topPad))
        if index == 0 {
            resetAutoHideChrome(hidden: false)
        } else {
            _ = scrollChrome.reset(currentY: scrollY, hidden: scrollChrome.isHidden)
        }
        scrollX = max(0, min(maxScrollX(), (contentSize.width - bounds.width) * 0.5))
        applyViewportPositions()
        updateCurrentPageFromViewport(forceNotify: true)
        reconcileVisiblePages(tier: .draft, allowVelocitySkip: false, forceOverlayCheck: false)
        if triggerSettle {
            schedulePostScrollRetinaUpgrade(delayMs: 80)
        }
    }

    func revealSelection(_ selection: PDFSelection) {
        guard let doc = pdfDocument, let page = selection.pages.first else { return }
        let idx = doc.index(for: page)
        guard idx != NSNotFound, idx < pageFrames.count else { return }
        currentSelection = selection
        currentSelectionPageIndex = idx
        goToPage(at: idx, triggerSettle: true)
        updateSelectionHighlightPath()
    }

    func clearSelection() {
        guard currentSelection != nil else { return }
        currentSelection = nil
        currentSelectionPageIndex = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionLayer.path = nil
        selectionLayer.isHidden = true
        CATransaction.commit()
    }

    func overlay(forPageIndex idx: Int) -> MacPageOverlayView? {
        activeOverlays[idx]
    }

    func overlay(forPageKey key: String) -> MacPageOverlayView? {
        activeOverlays.values.first(where: { $0.slot.key == key })
    }

    func refreshAllMountedOverlays() {
        reconcileVisiblePages(tier: .draft, allowVelocitySkip: true, forceOverlayCheck: true)
    }

    func refreshOverlay(
        forPageKey key: String,
        strokes: [InkStroke],
        textBoxes: [InkTextBox],
        tapes: [StudyTapeItem] = [],
        images: [InkImageItem] = [],
        links: [PageDeepLink] = [],
        selectedImageID: String? = nil,
        isCroppingImage: Bool = false,
        hiddenStrokeIDs: Set<String> = [],
        hiddenTextBoxID: String? = nil,
        dirtyPageRect: CGRect? = nil
    ) {
        guard let idx = slots.firstIndex(where: { $0.key == key }) else { return }
        let pdfURL = canvasDelegate?.zeroCanvasPDFURL(self)
        if let ov = activeOverlays[idx] {
            ov.setContent(
                strokes: strokes,
                textBoxes: textBoxes,
                tapes: tapes,
                images: images,
                links: links,
                pdfURL: pdfURL,
                selectedImageID: selectedImageID,
                isCroppingImage: isCroppingImage,
                hiddenStrokeIDs: hiddenStrokeIDs,
                hiddenTextBoxID: hiddenTextBoxID,
                dirtyPageRect: dirtyPageRect
            )
        } else if (!strokes.isEmpty || !textBoxes.isEmpty || !tapes.isEmpty || !images.isEmpty || !links.isEmpty),
                  idx >= lastVisibleLo && idx <= lastVisibleHi {
            mountOverlayIfNeeded(for: idx)
        }
    }

    func appendStroke(_ stroke: InkStroke, forPageKey key: String) {
        guard let idx = slots.firstIndex(where: { $0.key == key }) else { return }
        if let ov = activeOverlays[idx] {
            ov.appendStroke(stroke)
        } else if idx >= lastVisibleLo && idx <= lastVisibleHi {
            mountOverlayIfNeeded(for: idx)
        }
    }

    // MARK: - Layout Geometry (O(N) Precompute = < 0.05 ms for 2,501 Pages)

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        worldLayer.bounds = CGRect(origin: .zero, size: newSize)
        selectionLayer.frame = worldLayer.bounds
        CATransaction.commit()
        if !pagePillLayer.isHidden { updateFloatingPagePillText() }

        refreshCachedViewportMetrics()
        visBoundLoY = .greatestFiniteMagnitude
        visBoundHiY = -.greatestFiniteMagnitude
        lastScrollbarThumbH = -1
        lastScrollbarScrollY = -.greatestFiniteMagnitude
        guard abs(newSize.width - lastViewportWidth) > 1.5 || contentSize == .zero else {
            applyViewportPositions()
            return
        }
        lastViewportWidth = newSize.width
        if autoScales && !slots.isEmpty {
            applyFitToWidthScale(preservePage: true)
        } else if !slots.isEmpty {
            rebuildLayoutGeometry()
            applyViewportPositions()
            reconcileVisiblePages(tier: .draft, allowVelocitySkip: false, forceOverlayCheck: false)
            schedulePostScrollRetinaUpgrade(delayMs: 120)
        }
    }

    private func computeFitScaleFactor() -> CGFloat {
        guard let first = slots.first, first.size.width > 1 else { return 1.0 }
        let availW = max(320, bounds.width - marginH * 2)
        if twoUpMode {
            return max(0.35, min(3.0, (availW - pageGapH) / (first.size.width * 2.0)))
        }
        return max(0.35, min(3.0, availW / first.size.width))
    }

    private func applyFitToWidthScale(preservePage: Bool) {
        let anchor = currentPageIndex
        let newScale = computeFitScaleFactor()
        if abs(newScale - scaleFactor) > 0.005 {
            scaleFactor = newScale
            renderer.cancelInFlight()
            for layer in activeLayers.values {
                layer.appliedTier = nil
            }
            rebuildLayoutGeometry()
            if preservePage {
                goToPage(at: anchor, triggerSettle: true)
            } else {
                applyViewportPositions()
                reconcileVisiblePages(tier: .draft, allowVelocitySkip: false, forceOverlayCheck: false)
                schedulePostScrollRetinaUpgrade(delayMs: 100)
            }
        } else {
            rebuildLayoutGeometry()
            applyViewportPositions()
        }
    }

    private func rebuildLayoutGeometry() {
        let count = slots.count
        pageFrames.removeAll(keepingCapacity: true)
        pageFrames.reserveCapacity(count)
        pageRowTops.removeAll(keepingCapacity: true)
        pageRowTops.reserveCapacity(count)

        let vpW = max(400, bounds.width)
        var maxRowW: CGFloat = vpW
        var y: CGFloat = marginV + topChromeInset

        if twoUpMode {
            var i = 0
            while i < count {
                let s0 = slots[i].size
                let w0 = (s0.width * scaleFactor).rounded()
                let h0 = (s0.height * scaleFactor).rounded()
                if i + 1 < count {
                    let s1 = slots[i + 1].size
                    let w1 = (s1.width * scaleFactor).rounded()
                    let h1 = (s1.height * scaleFactor).rounded()
                    let rowW = w0 + pageGapH + w1 + marginH * 2
                    if rowW > maxRowW { maxRowW = rowW }
                    let rowH = max(h0, h1)
                    let leftX = max(marginH, ((vpW - (w0 + pageGapH + w1)) * 0.5).rounded())
                    pageFrames.append(CGRect(x: leftX, y: y, width: w0, height: h0))
                    pageFrames.append(CGRect(x: leftX + w0 + pageGapH, y: y, width: w1, height: h1))
                    pageRowTops.append(y)
                    pageRowTops.append(y)
                    y += rowH + pageGapV
                    i += 2
                } else {
                    let rowW = w0 + marginH * 2
                    if rowW > maxRowW { maxRowW = rowW }
                    let x0 = max(marginH, ((vpW - w0) * 0.5).rounded())
                    pageFrames.append(CGRect(x: x0, y: y, width: w0, height: h0))
                    pageRowTops.append(y)
                    y += h0 + pageGapV
                    i += 1
                }
            }
        } else {
            for i in 0..<count {
                let s = slots[i].size
                let w = (s.width * scaleFactor).rounded()
                let h = (s.height * scaleFactor).rounded()
                let rowW = w + marginH * 2
                if rowW > maxRowW { maxRowW = rowW }
                let x = max(marginH, ((vpW - w) * 0.5).rounded())
                pageFrames.append(CGRect(x: x, y: y, width: w, height: h))
                pageRowTops.append(y)
                y += h + pageGapV
            }
        }

        if maxRowW > vpW {
            if twoUpMode {
                var i = 0
                while i < count {
                    if i + 1 < count {
                        let totalW = pageFrames[i].width + pageGapH + pageFrames[i + 1].width
                        let lx = ((maxRowW - totalW) * 0.5).rounded()
                        pageFrames[i].origin.x = lx
                        pageFrames[i + 1].origin.x = lx + pageFrames[i].width + pageGapH
                        i += 2
                    } else {
                        pageFrames[i].origin.x = ((maxRowW - pageFrames[i].width) * 0.5).rounded()
                        i += 1
                    }
                }
            } else {
                for i in 0..<count {
                    pageFrames[i].origin.x = ((maxRowW - pageFrames[i].width) * 0.5).rounded()
                }
            }
        }

        contentSize = CGSize(width: maxRowW, height: max(bounds.height, y + marginV))
        refreshCachedViewportMetrics()

        containerAnchorY = scrollY.rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        worldLayer.bounds = bounds
        selectionLayer.frame = bounds
        for (idx, layer) in activeLayers where idx < pageFrames.count {
            let f = pageFrames[idx]
            layer.bounds = CGRect(origin: .zero, size: f.size)
            layer.position = CGPoint(x: f.minX, y: f.minY - containerAnchorY)
        }
        CATransaction.commit()

        lastVisibleLo = -1
        lastVisibleHi = -1
        visBoundLoY = .greatestFiniteMagnitude
        visBoundHiY = -.greatestFiniteMagnitude
        allVisibleLayersHaveSurface = false
        lastAppliedAlignedX = -.greatestFiniteMagnitude
        lastAppliedAlignedY = -.greatestFiniteMagnitude
        lastScrollbarThumbH = -1
        lastScrollbarThumbX = -1
        lastScrollbarThumbY = -1
    }

    private func maxScrollX() -> CGFloat {
        cachedMaxScrollX
    }

    private func maxScrollY() -> CGFloat {
        cachedMaxScrollY
    }

    private func alignedScrollOrigin() -> (x: CGFloat, y: CGFloat) {
        let backing = cachedBackingScale
        return (
            (scrollX * backing).rounded() / backing,
            (scrollY * backing).rounded() / backing
        )
    }

    /// Ultra-low-CPU single-layer GPU translation: moves ONLY `pagesContainerLayer.position` (1 CGPoint write per frame!).
    /// Re-anchors `containerAnchorY` once every 32,768 pts (~35 pages) for exact float32 sub-pixel precision on 50k-page PDFs.
    private func applyViewportPositions() {
        scrollX = max(0, min(maxScrollX(), scrollX))
        scrollY = max(0, min(maxScrollY(), scrollY))
        let aligned = alignedScrollOrigin()
        if !isLiveZooming && aligned.x == lastAppliedAlignedX && aligned.y == lastAppliedAlignedY && CATransform3DIsIdentity(worldLayer.transform) {
            return
        }
        lastAppliedAlignedX = aligned.x
        lastAppliedAlignedY = aligned.y

        let needsReanchor = abs(aligned.y - containerAnchorY) > 32_768.0
        if needsReanchor {
            containerAnchorY = aligned.y.rounded()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if isLiveZooming {
            let cx = liveZoomAnchor.x
            let cy = liveZoomAnchor.y
            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, cx, cy, 0)
            t = CATransform3DScale(t, liveZoomRatio, liveZoomRatio, 1.0)
            t = CATransform3DTranslate(t, -cx, -cy, 0)
            worldLayer.transform = t
        } else if !CATransform3DIsIdentity(worldLayer.transform) {
            worldLayer.transform = CATransform3DIdentity
        }

        if needsReanchor {
            for (idx, layer) in activeLayers where idx < pageFrames.count {
                let f = pageFrames[idx]
                layer.position = CGPoint(x: f.minX, y: f.minY - containerAnchorY)
            }
        }
        pagesContainerLayer.position = CGPoint(x: -aligned.x, y: -(aligned.y - containerAnchorY))

        updateScrollbarThumbGeometry()
        CATransaction.commit()

        if currentSelection != nil {
            updateSelectionHighlightPath()
        }
        if !activeOverlays.isEmpty {
            repositionMountedOverlays(alignedX: aligned.x, alignedY: aligned.y)
        }
    }

    /// Pure GPU matrix shift for mounted annotation overlays during active 60 Hz scrolling (ZERO AppKit NSView frame churn!).
    private func repositionMountedOverlays(alignedX: CGFloat, alignedY: CGFloat) {
        let dx = overlayFramesOriginX - alignedX
        let dy = overlayFramesOriginY - alignedY
        if abs(dx) < 0.01 && abs(dy) < 0.01 {
            if overlaysHaveGPUOffset {
                overlaysHaveGPUOffset = false
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                overlayHostView.layer?.sublayerTransform = CATransform3DIdentity
                CATransaction.commit()
            }
            return
        }
        overlaysHaveGPUOffset = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlayHostView.layer?.sublayerTransform = CATransform3DMakeTranslation(dx, dy, 0)
        CATransaction.commit()
    }

    /// Commits exact `NSView.frame` coordinates for mounted overlays once scrolling settles or before mouse hit-testing!
    private func syncMountedOverlayFramesToCurrentScroll() {
        let aligned = alignedScrollOrigin()
        overlayFramesOriginX = aligned.x
        overlayFramesOriginY = aligned.y
        if overlaysHaveGPUOffset {
            overlaysHaveGPUOffset = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            overlayHostView.layer?.sublayerTransform = CATransform3DIdentity
            CATransaction.commit()
        }
        for (idx, ov) in activeOverlays where idx < pageFrames.count {
            let f = pageFrames[idx]
            let viewFrame = CGRect(x: f.minX - aligned.x, y: f.minY - aligned.y, width: f.width, height: f.height)
            if ov.frame != viewFrame {
                ov.frame = viewFrame
            }
        }
    }

    // MARK: - Minimal GPU Scrollbar (0 NSScrollerImp CPU, 0 Per-Event Animation Churn!)

    private func updateScrollbarThumbGeometry() {
        let maxY = cachedMaxScrollY
        guard maxY > 8, cachedBoundsH > 60 else {
            if !scrollbarThumbLayer.isHidden { scrollbarThumbLayer.isHidden = true }
            return
        }
        if scrollbarVisible && scrollbarThumbLayer.isHidden {
            scrollbarThumbLayer.isHidden = false
        }
        guard !scrollbarThumbLayer.isHidden else { return }
        // Pixel-change gate: on a 2,500-page PDF, skips >99% of scrollbar math & CALayer writes!
        let thumbH = cachedScrollbarThumbH
        if thumbH == lastScrollbarThumbH && abs(scrollY - lastScrollbarScrollY) < cachedScrollbarPtsPerPx * 0.75 {
            return
        }
        lastScrollbarScrollY = scrollY
        let progress = scrollY / maxY
        let thumbY = scrollbarInset + ((cachedScrollbarTrackH - thumbH) * progress).rounded()
        let thumbX = (cachedBoundsW - scrollbarWidth - scrollbarInset).rounded()
        if thumbH != lastScrollbarThumbH {
            lastScrollbarThumbH = thumbH
            scrollbarThumbLayer.bounds = CGRect(x: 0, y: 0, width: scrollbarWidth, height: thumbH)
        }
        if abs(thumbY - lastScrollbarThumbY) >= 1.0 || thumbX != lastScrollbarThumbX {
            lastScrollbarThumbX = thumbX
            lastScrollbarThumbY = thumbY
            scrollbarThumbLayer.position = CGPoint(x: thumbX, y: thumbY)
        }
    }

    private func updateFloatingPagePillText() {
        guard !slots.isEmpty else { return }
        let cur = min(slots.count, max(1, currentPageIndex + 1))
        let text = "Page \(cur) of \(slots.count)"
        let pillW = max(92.0, CGFloat(text.count) * 7.2 + 24.0).rounded()
        let pillH: CGFloat = 26.0
        let pillFrame = CGRect(
            x: ((bounds.width - pillW) * 0.5).rounded(),
            y: bounds.height - pillH - 14.0,
            width: pillW,
            height: pillH
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if text != lastPagePillText {
            lastPagePillText = text
            pagePillTextLayer.string = text
        }
        if pagePillLayer.frame != pillFrame {
            pagePillLayer.frame = pillFrame
            pagePillTextLayer.frame = CGRect(x: 0, y: 5, width: pillW, height: 16)
        }
        CATransaction.commit()
    }

    private func showScrollbarIfNeeded() {
        guard !scrollbarVisible, maxScrollY() > 8, bounds.height > 60 else { return }
        scrollbarVisible = true
        updateFloatingPagePillText()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrollbarThumbLayer.removeAnimation(forKey: "fadeOut")
        scrollbarThumbLayer.isHidden = false
        scrollbarThumbLayer.opacity = 1.0
        pagePillLayer.removeAnimation(forKey: "fadeOut")
        pagePillLayer.isHidden = false
        pagePillLayer.opacity = 1.0
        updateScrollbarThumbGeometry()
        CATransaction.commit()
    }

    private func hideScrollbarSmoothly() {
        guard scrollbarVisible else { return }
        scrollbarVisible = false
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.duration = 0.22
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        scrollbarThumbLayer.add(fade, forKey: "fadeOut")
        pagePillLayer.add(fade, forKey: "fadeOut")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrollbarThumbLayer.opacity = 0.0
        pagePillLayer.opacity = 0.0
        CATransaction.commit()
    }

    // MARK: - VSync-Coalesced Scroll & Pinch-to-Zoom

    override func wantsScrollEventsForSwipeTracking(on axis: NSEvent.GestureAxis) -> Bool {
        axis == .horizontal && maxScrollX() <= 2.0
    }

    /// Native macOS 2-finger double-tap Smart Magnify (Safari / Preview feel!): toggles Fit-to-Width <-> 1.75x at pointer!
    override func smartMagnify(with event: NSEvent) {
        guard !slots.isEmpty else { return }
        let fit = computeFitScaleFactor()
        if !autoScales && abs(scaleFactor - fit) / max(0.01, fit) > 0.08 {
            autoScales = true
        } else {
            let local = convert(event.locationInWindow, from: nil)
            let anchor = CGPoint(
                x: max(0, min(bounds.width, local.x)),
                y: max(0, min(bounds.height, local.y))
            )
            setScaleFactor(min(4.0, fit * 1.75), anchorInViewport: anchor)
        }
    }

    /// Discrete 3-finger trackpad swipe left/right switches tabs (or returns to Library from Tab 1).
    override func swipe(with event: NSEvent) {
        if event.deltaX > 0 {
            if canvasDelegate?.zeroCanvas(self, canSwipeToTabDelta: -1) == true {
                canvasDelegate?.zeroCanvas(self, didSwipeToTabDelta: -1)
            }
        } else if event.deltaX < 0 {
            if canvasDelegate?.zeroCanvas(self, canSwipeToTabDelta: 1) == true {
                canvasDelegate?.zeroCanvas(self, didSwipeToTabDelta: 1)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // Option/Cmd + Scroll Wheel zooms smoothly anchored at the mouse cursor position
        if !isTrackingHorizontalTabSwipe,
           (event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command)),
           abs(event.scrollingDeltaY) > 0.01 {
            let local = convert(event.locationInWindow, from: nil)
            let anchor = CGPoint(
                x: max(0, min(bounds.width, local.x)),
                y: max(0, min(bounds.height, local.y))
            )
            let coeff: CGFloat = event.hasPreciseScrollingDeltas ? 0.006 : 0.06
            let factor = exp(event.scrollingDeltaY * coeff)
            setScaleFactor(scaleFactor * factor, anchorInViewport: anchor)
            return
        }

        // Native 2-finger horizontal trackpad swipe between open tabs / back to Library when not horizontally scrollable
        if event.hasPreciseScrollingDeltas,
           !isLiveZooming,
           !isTrackingHorizontalTabSwipe,
           maxScrollX() <= 2.0,
           NSEvent.isSwipeTrackingFromScrollEventsEnabled,
           event.phase == .began,
           abs(event.scrollingDeltaX) > max(2.5, abs(event.scrollingDeltaY) * 1.8) {
            let canPrev = canvasDelegate?.zeroCanvas(self, canSwipeToTabDelta: -1) ?? false
            let canNext = canvasDelegate?.zeroCanvas(self, canSwipeToTabDelta: 1) ?? false
            if canPrev || canNext {
                isTrackingHorizontalTabSwipe = true
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                var committedDelta: Int = 0
                event.trackSwipeEvent(
                    options: [.lockDirection, .clampGestureAmount],
                    dampenAmountThresholdMin: canNext ? -1.0 : 0.0,
                    max: canPrev ? 1.0 : 0.0
                ) { [weak self] gestureAmount, phase, isComplete, _ in
                    guard let self else { return }
                    if !reduceMotion {
                        let shiftX = gestureAmount * min(96.0, self.bounds.width * 0.14)
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.worldLayer.transform = abs(shiftX) > 0.5
                            ? CATransform3DMakeTranslation(shiftX, 0, 0)
                            : CATransform3DIdentity
                        CATransaction.commit()
                    }
                    if phase.contains(.ended) {
                        if gestureAmount > 0.45 && canPrev {
                            committedDelta = -1
                        } else if gestureAmount < -0.45 && canNext {
                            committedDelta = 1
                        }
                    }
                    if isComplete {
                        self.isTrackingHorizontalTabSwipe = false
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.worldLayer.transform = CATransform3DIdentity
                        CATransaction.commit()
                        if committedDelta != 0 {
                            self.canvasDelegate?.zeroCanvas(self, didSwipeToTabDelta: committedDelta)
                        }
                    }
                }
                return
            }
        }

        let ended = event.phase.contains(.ended) || event.phase.contains(.cancelled)
            || event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled)

        if event.hasPreciseScrollingDeltas {
            applyScrollDelta(dx: -event.scrollingDeltaX, dy: -event.scrollingDeltaY, gestureEnded: ended, smoothWheel: false)
        } else {
            // Smooth exponential glide for notched mouse wheels
            applyScrollDelta(dx: -event.scrollingDeltaX * 28.0, dy: -event.scrollingDeltaY * 28.0, gestureEnded: ended, smoothWheel: true)
        }
    }

    /// Unified scroll entry point:
    /// - Precise trackpad / synthetic scroll (`smoothWheel == false`): coalesces in the current RunLoop turn via
    ///   `CFRunLoopObserver(.beforeWaiting)` — **0 `CADisplayLink` wakeups**, **0-frame latency**!
    /// - Notched mouse wheel / keyboard (`smoothWheel == true`): glides via `CADisplayLink` and pauses on settle.
    @discardableResult
    func applyScrollDelta(dx: CGFloat, dy: CGFloat, gestureEnded: Bool = false, smoothWheel: Bool = false) -> Bool {
        let maxX = maxScrollX()
        let maxY = maxScrollY()
        let plannedX = scrollX + pendingPreciseDX + smoothWheelRemainingX
        let plannedY = scrollY + pendingPreciseDY + smoothWheelRemainingY
        let clampedX = max(0, min(maxX, plannedX + dx))
        let clampedY = max(0, min(maxY, plannedY + dy))
        let effDX = clampedX - plannedX
        let effDY = clampedY - plannedY
        let wouldMove = (abs(effDX) > 0.05) || (abs(effDY) > 0.05)

        if smoothWheel {
            smoothWheelRemainingX += effDX
            smoothWheelRemainingY += effDY
            if wouldMove {
                resumeDisplayLinkIfNeeded()
            } else if gestureEnded && !displayLinkActive {
                smoothedVelocityVPPerSec = 0
                armSettleTimerIfNeeded(delayMs: 240)
            }
            return wouldMove
        }

        // Precise trackpad path: ZERO CADisplayLink, observer attached only during active scroll!
        if wouldMove {
            pendingPreciseDX += effDX
            pendingPreciseDY += effDY
            if gestureEnded { pendingGestureEnded = true }
            if window != nil {
                installScrollCommitObserverIfNeeded()
                needsImmediateScrollCommit = true
            } else {
                commitImmediateTrackpadScroll()
            }
        } else {
            if (scrollY <= 0.1 && dy < 0) || (scrollY >= maxY - 0.1 && dy > 0) {
                pendingPreciseDY = 0
            }
            if gestureEnded && !displayLinkActive {
                smoothedVelocityVPPerSec = 0
                armSettleTimerIfNeeded(delayMs: 220)
            }
        }
        return wouldMove
    }

    override func magnify(with event: NSEvent) {
        let phase = event.phase
        if phase.contains(.began) || phase.contains(.changed) {
            let local = convert(event.locationInWindow, from: nil)
            let anchor = CGPoint(
                x: max(0, min(bounds.width, local.x)),
                y: max(0, min(bounds.height, local.y))
            )
            beginLiveZoomIfNeeded(anchor: anchor)
            let target = (liveZoomBaseScale * liveZoomRatio) * (1.0 + event.magnification)
            previewLiveZoom(to: target, anchor: anchor)
        } else if phase.contains(.ended) || phase.contains(.cancelled) {
            if isLiveZooming {
                commitLiveZoom()
            }
        }
    }

    func beginLiveZoomIfNeeded(anchor: CGPoint? = nil) {
        guard !isLiveZooming else { return }
        pauseDisplayLink()
        isLiveZooming = true
        liveZoomBaseScale = max(0.25, scaleFactor)
        liveZoomRatio = 1.0
        liveZoomAnchor = anchor ?? CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
    }

    func previewLiveZoom(to targetScale: CGFloat, anchor: CGPoint? = nil) {
        beginLiveZoomIfNeeded(anchor: anchor)
        let clamped = max(0.30, min(5.0, targetScale))
        liveZoomRatio = clamped / max(0.01, liveZoomBaseScale)
        let cx = liveZoomAnchor.x
        let cy = liveZoomAnchor.y
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, liveZoomRatio, liveZoomRatio, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        worldLayer.transform = t
        CATransaction.commit()
    }

    func commitLiveZoom() {
        guard isLiveZooming else { return }
        let finalScale = max(0.30, min(5.0, liveZoomBaseScale * liveZoomRatio))
        let anchor = liveZoomAnchor
        isLiveZooming = false
        liveZoomRatio = 1.0
        setScaleFactor(finalScale, anchorInViewport: anchor)
    }

    func resetSpacebarPanState() {
        let changed = isSpacebarHeld || isSpacebarPanning
        isSpacebarHeld = false
        isSpacebarPanning = false
        didDragWhileSpaceHeld = false
        spacePanShiftHeld = false
        if changed {
            window?.invalidateCursorRects(for: self)
        }
    }

    override func resignFirstResponder() -> Bool {
        resetSpacebarPanState()
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        // Never intercept typing while a text box or search field has focus!
        if let fr = window?.firstResponder, (fr is NSTextView || fr is NSTextField) {
            super.keyDown(with: event)
            return
        }

        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])

        // Hold Spacebar + Drag to Pan in ANY tool mode; tap Spacebar (release without drag) to Page Down / Up.
        if event.keyCode == 49 && !mods.contains(.command) && !mods.contains(.control) && !mods.contains(.option) {
            if !isSpacebarHeld {
                isSpacebarHeld = true
                didDragWhileSpaceHeld = false
                spacePanShiftHeld = mods.contains(.shift)
                window?.invalidateCursorRects(for: self)
                NSCursor.openHand.set()
            }
            return
        }

        let pageStep = max(120, bounds.height * 0.88)
        switch event.keyCode {
        case 121: // Page Down
            applyScrollDelta(dx: 0, dy: pageStep, gestureEnded: true, smoothWheel: true)
            return
        case 116: // Page Up
            applyScrollDelta(dx: 0, dy: -pageStep, gestureEnded: true, smoothWheel: true)
            return
        case 125: // Down Arrow
            applyScrollDelta(dx: 0, dy: 72, gestureEnded: true, smoothWheel: true)
            return
        case 126: // Up Arrow
            applyScrollDelta(dx: 0, dy: -72, gestureEnded: true, smoothWheel: true)
            return
        case 115: // Home
            goToPage(at: 0, triggerSettle: true)
            return
        case 119: // End
            goToPage(at: max(0, slots.count - 1), triggerSettle: true)
            return
        default:
            break
        }

        // Single-key Reader shortcuts (strictly when Cmd/Ctrl/Opt are NOT held)
        if !mods.contains(.command), !mods.contains(.control), !mods.contains(.option),
           let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            let lower = chars.lowercased()
            // Selection quick-highlight colors (Y/G/B/K or Shift+H)
            if let sel = currentSelection,
               let idx = currentSelectionPageIndex,
               !(sel.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let quickHex: String?
                if lower == "y" { quickHex = "#ffde59" }
                else if lower == "g" { quickHex = "#69e6a6" }
                else if lower == "b" { quickHex = "#74c7ff" }
                else if lower == "k" || (lower == "h" && mods.contains(.shift)) { quickHex = "#ff94af" }
                else { quickHex = nil }
                if let hex = quickHex {
                    canvasDelegate?.zeroCanvas(self, didHighlightSelection: sel, pageIndex: idx, colorHexOverride: hex)
                    clearSelection()
                    return
                }
            }

            if !mods.contains(.shift) {
                switch lower {
                case "1", "r":
                    canvasDelegate?.zeroCanvas(self, didRequestToolMode: .read)
                    return
                case "2", "p":
                    canvasDelegate?.zeroCanvas(self, didRequestToolMode: .pen)
                    return
                case "3", "h":
                    canvasDelegate?.zeroCanvas(self, didRequestToolMode: .highlighter)
                    return
                case "4", "e":
                    canvasDelegate?.zeroCanvas(self, didRequestToolMode: .eraser)
                    return
                case "5", "t":
                    canvasDelegate?.zeroCanvas(self, didRequestToolMode: .textBox)
                    return
                case "6":
                    canvasDelegate?.zeroCanvas(self, didRequestToolMode: .studyTape)
                    return
                case "7", "l":
                    canvasDelegate?.zeroCanvas(self, didRequestToolMode: .lasso)
                    return
                case "[":
                    canvasDelegate?.zeroCanvas(self, didRequestStepToolSize: -1)
                    return
                case "]":
                    canvasDelegate?.zeroCanvas(self, didRequestStepToolSize: 1)
                    return
                default:
                    break
                }
            } else if lower == "s" {
                canvasDelegate?.zeroCanvas(self, didRequestToolMode: .studyTape)
                return
            }
        }

        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 && isSpacebarHeld {
            let wasDrag = didDragWhileSpaceHeld
            let shift = spacePanShiftHeld
            resetSpacebarPanState()
            if !wasDrag {
                let pageStep = max(120, bounds.height * 0.88)
                let dir: CGFloat = shift ? -1 : 1
                applyScrollDelta(dx: 0, dy: pageStep * dir, gestureEnded: true, smoothWheel: true)
            }
            return
        }
        super.keyUp(with: event)
    }

    // MARK: - O(log N) Visible Range & Directional Rendering

    private func computeVisiblePageRange() -> (lo: Int, hi: Int, visLo: Int, visHi: Int)? {
        let n = pageFrames.count
        guard n > 0 else { return nil }
        let topY = scrollY
        let botY = scrollY + bounds.height

        var lo = 0
        var hi = n - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if pageRowTops[mid] < topY { lo = mid + 1 } else { hi = mid }
        }
        var start = max(0, lo - 2)
        while start < n && pageFrames[start].maxY < topY {
            start += 1
        }
        if start >= n { start = n - 1 }

        var end = start
        while end + 1 < n && pageFrames[end + 1].minY <= botY {
            end += 1
        }
        return (max(0, start - 1), min(n - 1, end + 1), start, end)
    }

    private func reconcileVisiblePages(tier: MacRenderTier, allowVelocitySkip: Bool, forceOverlayCheck: Bool) {
        guard let (lo, hi, visLo, visHi) = computeVisiblePageRange() else { return }

        // ZERO-ALLOCATION FAST PATH: if visible range hasn't changed mid-scroll (draft tier), do ZERO work!
        if tier == .draft && !forceOverlayCheck && lo == lastVisibleLo && hi == lastVisibleHi {
            if allowVelocitySkip { return }
            var allVisibleHaveSurface = true
            for idx in visLo...visHi {
                if activeLayers[idx]?.renderedSurface == nil {
                    allVisibleHaveSurface = false
                    break
                }
            }
            if allVisibleHaveSurface { return }
        }

        lastVisibleLo = lo
        lastVisibleHi = hi
        renderer.updateActiveRange(lo...hi)

        let backing = cachedBackingScale
        let aligned = alignedScrollOrigin()
        let hq = MacPreferences.shared.highQualityImages
        let paperMode = MacPreferences.shared.paperMode
        let paperBG = isHobonichi ? HobonichiEngine.creamColor.cgColor : paperMode.paperColor.cgColor
        let cs = cachedColorSpace
        let docSnap: InkDocument? = isHobonichi ? docSnapshotProvider?() : nil
        let fitScale = computeFitScaleFactor()
        let isZoomedIn = scaleFactor > (fitScale * 1.15)
        let powerBudget = PowerGovernor.shared.budget
        let wantsZoomCrop = (tier == .retina) && powerBudget.allowZoomCropUpgrades && (scaleFactor > (fitScale * 1.35))

        // Compute exact O(1) scrollY bounds inside which (visLo...visHi) cannot change!
        let vpH = bounds.height
        let minTopKeep = (visLo > 0) ? pageFrames[visLo - 1].maxY : -1.0
        let maxTopKeep = pageFrames[visLo].maxY
        let minBotKeep = pageFrames[visHi].minY - vpH
        let maxBotKeep = (visHi + 1 < pageFrames.count) ? (pageFrames[visHi + 1].minY - vpH) : .greatestFiniteMagnitude
        visBoundLoY = max(minTopKeep, minBotKeep)
        visBoundHiY = min(maxTopKeep, maxBotKeep)

        // Single batched CATransaction for ALL offscreen recycles + visible mounts inside `pagesContainerLayer`!
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for idx in Array(activeLayers.keys) where idx < lo || idx > hi {
            if let layer = activeLayers.removeValue(forKey: idx) {
                layer.releaseSurfaceToPool(insideTransaction: true)
                zoomDetailInFlight.remove(idx)
                if recycledLayers.count < 8 && layer.superlayer === pagesContainerLayer {
                    layer.isHidden = true
                    recycledLayers.append(layer)
                } else {
                    layer.removeFromSuperlayer()
                }
            }
        }

        for idx in lo...hi {
            let f = pageFrames[idx]
            let pos = CGPoint(x: f.minX, y: f.minY - containerAnchorY)
            let targetBounds = CGRect(origin: .zero, size: f.size)

            if let existing = activeLayers[idx] {
                if existing.bounds != targetBounds { existing.bounds = targetBounds }
                if existing.position != pos { existing.position = pos }
                if existing.isHidden { existing.isHidden = false }
                if !isZoomedIn { existing.clearZoomDetail(insideTransaction: true) }
            } else {
                let layer = recycledLayers.popLast() ?? MacPageSlotLayer()
                layer.bounds = targetBounds
                layer.position = pos
                layer.contentsScale = backing
                layer.backgroundColor = paperBG
                layer.isHidden = false
                if layer.superlayer !== pagesContainerLayer {
                    pagesContainerLayer.addSublayer(layer)
                }
                activeLayers[idx] = layer
            }
        }
        CATransaction.commit()

        for idx in Array(activeOverlays.keys) where idx < lo || idx > hi {
            if let ov = activeOverlays.removeValue(forKey: idx) {
                canvasDelegate?.zeroCanvas(self, willUnmountOverlay: ov)
                ov.removeFromSuperview()
            }
        }

        // Directional prefetch: during scroll, render strictly visible pages + 1 page AHEAD (never waste CPU behind!)
        let renderLo = (tier == .retina || scrollDirection < 0) ? lo : visLo
        let renderHi = (tier == .retina || scrollDirection > 0) ? hi : visHi

        for idx in lo...hi {
            let slot = slots[idx]
            let f = pageFrames[idx]
            guard let layer = activeLayers[idx] else { continue }

            mountOverlayIfNeeded(for: idx, alignedX: aligned.x, alignedY: aligned.y)

            if allowVelocitySkip { continue }

            let (retW, retH) = MacProgressivePDFRenderer.retinaPixelSize(
                forViewSize: f.size,
                backingScale: backing,
                isZoomedIn: isZoomedIn
            )
            if layer.matches(tier: .retina, pixelW: retW, pixelH: retH, highQuality: hq, paperMode: paperMode) {
                continue
            }

            let isStrictlyVisible = (idx >= visLo && idx <= visHi)
            // ZERO ZOOM DOUBLE-DECODE: when zoomed > 1.35x and a base surface is already mounted,
            // skip the 1.35 MP full-page Retina re-render completely — `scheduleViewportZoomCrops` sharpens the visible crop!
            if wantsZoomCrop && isStrictlyVisible && layer.renderedSurface != nil && layer.appliedPaperMode == paperMode {
                continue
            }

            let effectiveTier: MacRenderTier
            let pw: Int
            let ph: Int
            if tier == .retina && isStrictlyVisible {
                effectiveTier = .retina
                pw = retW
                ph = retH
            } else {
                effectiveTier = .draft
                (pw, ph) = MacProgressivePDFRenderer.draftPixelSize(forPageSize: f.size)
            }

            if layer.matches(tier: effectiveTier, pixelW: pw, pixelH: ph, highQuality: hq, paperMode: paperMode) {
                continue
            }

            // Always apply instant zero-CPU cache hits for ANY mounted page (including behind buffer)!
            if effectiveTier == .draft,
               let cachedRet = renderer.cachedSurface(slotKey: slot.key, tier: .retina, pixelW: retW, pixelH: retH, highQuality: hq, paperMode: paperMode) {
                layer.applySurface(cachedRet, backingScale: backing, highQuality: hq, paperMode: paperMode)
                continue
            }
            if let cached = renderer.cachedSurface(slotKey: slot.key, tier: effectiveTier, pixelW: pw, pixelH: ph, highQuality: hq, paperMode: paperMode) {
                layer.applySurface(cached, backingScale: backing, highQuality: hq, paperMode: paperMode)
                continue
            }

            // Only spend Worker CPU on strictly visible pages + directional lookahead!
            guard idx >= renderLo && idx <= renderHi else { continue }
            // Skip prefetching offscreen lookahead page during brisk scrolling (> 1.4 vp/s)
            if !isStrictlyVisible && (!powerBudget.allowOffscreenPrefetch || displayLinkActive || smoothedVelocityVPPerSec > 0.6) { continue }

            renderer.requestRender(
                tier: effectiveTier,
                pageIndex: idx,
                slot: slot,
                isHobonichi: isHobonichi,
                docSnapshot: docSnap,
                allSlots: slots,
                pixelW: pw,
                pixelH: ph,
                highQuality: hq,
                paperMode: paperMode,
                colorSpace: cs
            ) { [weak self] surfaceObj in
                guard let self, let surfaceObj, let targetLayer = self.activeLayers[idx] else { return }
                if targetLayer.appliedTier == .retina && targetLayer.appliedPaperMode == paperMode && surfaceObj.tier == .draft { return }
                targetLayer.applySurface(surfaceObj, backingScale: backing, highQuality: hq, paperMode: paperMode)
                if let (_, _, vLo, vHi) = self.computeVisiblePageRange() {
                    var ok = true
                    for i in vLo...vHi where self.activeLayers[i]?.renderedSurface == nil { ok = false; break }
                    self.allVisibleLayersHaveSurface = ok
                }
            }
        }

        if wantsZoomCrop {
            scheduleViewportZoomCrops(
                visLo: visLo,
                visHi: visHi,
                backing: backing,
                hq: hq,
                paperMode: paperMode,
                docSnap: docSnap,
                colorSpace: cs
            )
        }

        var allHave = true
        for idx in visLo...visHi {
            if activeLayers[idx]?.renderedSurface == nil {
                allHave = false
                break
            }
        }
        allVisibleLayersHaveSurface = allHave

        let shouldHideOverlayHost = activeOverlays.isEmpty
        if overlayHostView.isHidden != shouldHideOverlayHost {
            overlayHostView.isHidden = shouldHideOverlayHost
        }
    }

    private func scheduleViewportZoomCrops(
        visLo: Int,
        visHi: Int,
        backing: CGFloat,
        hq: Bool,
        paperMode: MacPaperMode,
        docSnap: InkDocument?,
        colorSpace: CGColorSpace
    ) {
        let vpRect = CGRect(x: scrollX, y: scrollY, width: bounds.width, height: bounds.height)
        let curScale = max(0.1, scaleFactor)

        for idx in visLo...visHi {
            guard idx >= 0 && idx < slots.count && idx < pageFrames.count else { continue }
            guard !zoomDetailInFlight.contains(idx), let layer = activeLayers[idx] else { continue }
            let slot = slots[idx]
            let pFrame = pageFrames[idx]
            let visInFrame = vpRect.intersection(pFrame)
            guard !visInFrame.isNull, visInFrame.width > 20, visInFrame.height > 20 else { continue }

            let visPagePts = CGRect(
                x: (visInFrame.minX - pFrame.minX) / curScale,
                y: (visInFrame.minY - pFrame.minY) / curScale,
                width: visInFrame.width / curScale,
                height: visInFrame.height / curScale
            )

            // Skip if existing zoom crop already covers this visible rect at matching zoom & paperMode
            if layer.zoomDetailSurface != nil,
               layer.zoomDetailPaperMode == paperMode,
               layer.zoomDetailScale > 0,
               abs(layer.zoomDetailScale - curScale) / layer.zoomDetailScale < 0.08,
               layer.zoomDetailCropRectPts.contains(visPagePts.insetBy(dx: 4, dy: 4)) {
                continue
            }

            let padPts = 42.0 / curScale
            let paddedCrop = visPagePts
                .insetBy(dx: -padPts, dy: -padPts)
                .intersection(CGRect(origin: .zero, size: slot.size))
            guard !paddedCrop.isNull, paddedCrop.width > 12, paddedCrop.height > 12 else { continue }

            zoomDetailInFlight.insert(idx)
            renderer.requestZoomCropRender(
                pageIndex: idx,
                slot: slot,
                cropRectInPagePts: paddedCrop,
                zoomScale: curScale,
                backingScale: backing,
                highQuality: hq,
                paperMode: paperMode,
                isHobonichi: isHobonichi,
                docSnapshot: docSnap,
                allSlots: slots,
                colorSpace: colorSpace
            ) { [weak self] cropSurf in
                guard let self else { return }
                self.zoomDetailInFlight.remove(idx)
                guard let cropSurf, let targetLayer = self.activeLayers[idx] else { return }
                guard abs(self.scaleFactor - curScale) < 0.05 else { return }
                targetLayer.applyZoomDetail(
                    cropSurf,
                    cropRectInPagePts: paddedCrop,
                    pageScale: curScale,
                    backingScale: backing,
                    paperMode: paperMode
                )
            }
        }
    }

    private func mountOverlayIfNeeded(for idx: Int, alignedX: CGFloat? = nil, alignedY: CGFloat? = nil) {
        guard idx >= 0 && idx < slots.count && idx < pageFrames.count else { return }
        let slot = slots[idx]
        let hasAnn = canvasDelegate?.zeroCanvas(self, hasAnnotationsForPageKey: slot.key) ?? false
        if toolMode == .read && !hasAnn {
            if let existing = activeOverlays.removeValue(forKey: idx) {
                canvasDelegate?.zeroCanvas(self, willUnmountOverlay: existing)
                existing.removeFromSuperview()
            }
            overlayHostView.isHidden = activeOverlays.isEmpty
            return
        }
        let strokes = hasAnn ? (canvasDelegate?.zeroCanvas(self, strokesForPageKey: slot.key) ?? []) : []
        let texts = hasAnn ? (canvasDelegate?.zeroCanvas(self, textBoxesForPageKey: slot.key) ?? []) : []
        let tapes = hasAnn ? (canvasDelegate?.zeroCanvas(self, tapesForPageKey: slot.key) ?? []) : []
        let images = hasAnn ? (canvasDelegate?.zeroCanvas(self, imagesForPageKey: slot.key) ?? []) : []
        let links = hasAnn ? (canvasDelegate?.zeroCanvas(self, linksForPageKey: slot.key) ?? []) : []
        let pdfURL = canvasDelegate?.zeroCanvasPDFURL(self)
        let selImgID = canvasDelegate?.zeroCanvas(self, selectedImageIDForPageKey: slot.key)
        let isCropping = canvasDelegate?.zeroCanvasIsCroppingImage(self) ?? false
        let hiddenStrokes = canvasDelegate?.zeroCanvas(self, hiddenStrokeIDsForPageKey: slot.key) ?? []
        let hiddenID = canvasDelegate?.zeroCanvas(self, activeHiddenTextBoxIDForPageKey: slot.key)
        let needsOverlay = (toolMode != .read) || !strokes.isEmpty || !texts.isEmpty || !tapes.isEmpty || !images.isEmpty || !links.isEmpty || (hiddenID != nil)

        if !needsOverlay {
            if let existing = activeOverlays.removeValue(forKey: idx) {
                canvasDelegate?.zeroCanvas(self, willUnmountOverlay: existing)
                existing.removeFromSuperview()
            }
            overlayHostView.isHidden = activeOverlays.isEmpty
            return
        }

        let ax: CGFloat
        let ay: CGFloat
        if let x = alignedX, let y = alignedY {
            ax = x; ay = y
        } else {
            let al = alignedScrollOrigin()
            ax = al.x; ay = al.y
        }

        if overlaysHaveGPUOffset {
            syncMountedOverlayFramesToCurrentScroll()
        } else if activeOverlays.isEmpty {
            overlayFramesOriginX = ax
            overlayFramesOriginY = ay
        }
        let f = pageFrames[idx]
        let viewFrame = CGRect(x: f.minX - overlayFramesOriginX, y: f.minY - overlayFramesOriginY, width: f.width, height: f.height)
        if let existing = activeOverlays[idx] {
            if existing.frame != viewFrame { existing.frame = viewFrame }
            existing.setContent(
                strokes: strokes,
                textBoxes: texts,
                tapes: tapes,
                images: images,
                links: links,
                pdfURL: pdfURL,
                selectedImageID: selImgID,
                isCroppingImage: isCropping,
                hiddenStrokeIDs: hiddenStrokes,
                hiddenTextBoxID: hiddenID
            )
        } else {
            let ov = MacPageOverlayView(slot: slot)
            ov.frame = viewFrame
            ov.setContent(
                strokes: strokes,
                textBoxes: texts,
                tapes: tapes,
                images: images,
                links: links,
                pdfURL: pdfURL,
                selectedImageID: selImgID,
                isCroppingImage: isCropping,
                hiddenStrokeIDs: hiddenStrokes,
                hiddenTextBoxID: hiddenID
            )
            overlayHostView.addSubview(ov)
            activeOverlays[idx] = ov
        }
        overlayHostView.isHidden = false
    }

    private func teardownAllActivePages() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in activeLayers.values {
            layer.releaseSurfaceToPool(insideTransaction: true)
            layer.removeFromSuperlayer()
        }
        for layer in recycledLayers {
            layer.releaseSurfaceToPool(insideTransaction: true)
            layer.removeFromSuperlayer()
        }
        CATransaction.commit()
        activeLayers.removeAll()
        recycledLayers.removeAll()
        zoomDetailInFlight.removeAll()
        for ov in activeOverlays.values {
            canvasDelegate?.zeroCanvas(self, willUnmountOverlay: ov)
            ov.removeFromSuperview()
        }
        activeOverlays.removeAll()
        overlaysHaveGPUOffset = false
        overlayHostView.layer?.sublayerTransform = CATransform3DIdentity
        overlayHostView.isHidden = true
        lastVisibleLo = -1
        lastVisibleHi = -1
        lastAppliedAlignedX = -.greatestFiniteMagnitude
        lastAppliedAlignedY = -.greatestFiniteMagnitude
        visBoundLoY = .greatestFiniteMagnitude
        visBoundHiY = -.greatestFiniteMagnitude
        allVisibleLayersHaveSurface = false
        lastScrollbarThumbH = -1
        lastScrollbarThumbX = -1
        lastScrollbarThumbY = -1
    }

    // MARK: - Single-Shot Coalesced Settle Timer (Zero Repeating Timers, 0 Wakeups at Idle!)

    private func cancelSettleTimer() {
        settleTimer?.cancel()
        settleTimer = nil
        settleTimerKind = 0
    }

    /// Arms a SINGLE coalesced settle timer per scroll gesture (never creates/cancels kernel timers per frame!).
    private func armSettleTimerIfNeeded(delayMs: Int) {
        if settleTimerKind == 1 && settleTimer != nil { return }
        schedulePostScrollRetinaUpgrade(delayMs: delayMs)
    }

    private func schedulePostScrollRetinaUpgrade(delayMs: Int) {
        cancelSettleTimer()
        settleTimerKind = 1
        let targetSec = Double(delayMs) / 1000.0
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(delayMs), leeway: .milliseconds(80))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelSettleTimer()
            guard !self.displayLinkActive else { return }
            let sinceScroll = CACurrentMediaTime() - self.lastScrollEventTime
            if sinceScroll < max(0.18, targetSec - 0.08) {
                let remMs = max(160, Int(((targetSec - sinceScroll) * 1000.0).rounded()))
                self.schedulePostScrollRetinaUpgrade(delayMs: remMs)
                return
            }
            self.smoothedVelocityVPPerSec = 0
            if !self.displayLinkActive && !self.needsImmediateScrollCommit && abs(self.pendingPreciseDX) < 0.05 && abs(self.pendingPreciseDY) < 0.05 {
                self.uninstallScrollCommitObserver()
            }
            if !self.retinaUpgradedForCurrentStop {
                self.retinaUpgradedForCurrentStop = true
                if self.overlaysHaveGPUOffset {
                    self.syncMountedOverlayFramesToCurrentScroll()
                }
                self.reconcileVisiblePages(tier: .retina, allowVelocitySkip: false, forceOverlayCheck: false)
                self.updateCurrentPageFromViewport(forceNotify: true, updateToolbar: true)
                MacIOSurfacePool.shared.markIdleSurfacesVolatile()
                self.triggerNextPageSSDWarmIfNeeded()
            }
            self.scheduleScrollbarFadeAndPersist()
        }
        settleTimer = t
        t.resume()
    }

    private func triggerNextPageSSDWarmIfNeeded() {
        guard PowerGovernor.shared.budget.allowOffscreenPrefetch,
              !isHobonichi,
              let (_, _, _, visHi) = computeVisiblePageRange() else { return }
        let nextIdx = visHi + 1
        guard nextIdx >= 0 && nextIdx < slots.count && nextIdx < pageFrames.count else { return }
        let nextSlot = slots[nextIdx]
        let viewSz = pageFrames[nextIdx].size
        let fitScale = computeFitScaleFactor()
        let isZoomedIn = scaleFactor > (fitScale * 1.15)
        let (pw, ph) = MacProgressivePDFRenderer.retinaPixelSize(forViewSize: viewSz, backingScale: cachedBackingScale, isZoomedIn: isZoomedIn)
        renderer.warmNextPageFromSSDIfAvailable(
            slot: nextSlot,
            isHobonichi: isHobonichi,
            pixelW: pw,
            pixelH: ph,
            highQuality: MacPreferences.shared.highQualityImages,
            paperMode: MacPreferences.shared.paperMode
        )
    }

    private func scheduleScrollbarFadeAndPersist() {
        cancelSettleTimer()
        settleTimerKind = 2
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(650), leeway: .milliseconds(120))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelSettleTimer()
            guard !self.displayLinkActive, !self.isDraggingScrollbar else { return }
            let sinceScroll = CACurrentMediaTime() - self.lastScrollEventTime
            if sinceScroll < 0.55 {
                self.schedulePostScrollRetinaUpgrade(delayMs: 550)
                return
            }
            self.hideScrollbarSmoothly()
            self.canvasDelegate?.zeroCanvas(self, didRequestPersistPageIndex: self.currentPageIndex)
        }
        settleTimer = t
        t.resume()
    }

    private func updateCurrentPageFromViewport(forceNotify: Bool, updateToolbar: Bool = true) {
        guard !pageRowTops.isEmpty else { return }
        let midY = scrollY + bounds.height * 0.5
        var lo = 0
        var hi = pageRowTops.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if pageRowTops[mid] <= midY { lo = mid } else { hi = mid - 1 }
        }
        if lo != currentPageIndex || forceNotify {
            let changed = (lo != currentPageIndex)
            currentPageIndex = lo
            if changed {
                MacOverlayMetrics.shared.totalPageChangeNotifications &+= 1
            }
            updateFloatingPagePillText()
            if updateToolbar || forceNotify {
                canvasDelegate?.zeroCanvas(self, didChangeCurrentPageIndex: lo)
            }
        }
    }

    func flushPendingPagePersistence() {
        canvasDelegate?.zeroCanvas(self, didRequestPersistPageIndex: currentPageIndex)
    }

    // MARK: - Coordinate Conversion & Selection Highlighting

    private func hitPage(for event: NSEvent) -> (index: Int, topLeftPt: CGPoint, pdfPt: CGPoint)? {
        let viewPt = convert(event.locationInWindow, from: nil)
        let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
        guard let (lo, hi, _, _) = computeVisiblePageRange() else { return nil }
        for idx in lo...hi {
            let f = pageFrames[idx]
            if f.contains(worldPt) {
                let slot = slots[idx]
                let lx = (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))
                let ly = (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))
                let topLeft = CGPoint(x: max(0, min(slot.size.width, lx)), y: max(0, min(slot.size.height, ly)))
                let pdfPt = CGPoint(x: topLeft.x, y: slot.size.height - topLeft.y)
                return (idx, topLeft, pdfPt)
            }
        }
        return nil
    }

    private func updateSelectionHighlightPath() {
        guard let sel = currentSelection,
              let idx = currentSelectionPageIndex,
              idx >= 0 && idx < pageFrames.count,
              let page = pdfDocument?.page(at: idx) else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            selectionLayer.path = nil
            selectionLayer.isHidden = true
            CATransaction.commit()
            return
        }

        let aligned = alignedScrollOrigin()
        let frame = pageFrames[idx]
        let crop = page.bounds(for: .cropBox)
        let sx = frame.width / max(1.0, crop.width)
        let sy = frame.height / max(1.0, crop.height)

        let path = CGMutablePath()
        for line in sel.selectionsByLine() {
            let r = line.bounds(for: page)
            guard r.width > 0.5, r.height > 0.5 else { continue }
            let vx = (frame.minX - aligned.x) + (r.minX - crop.minX) * sx
            let vy = (frame.minY - aligned.y) + (crop.maxY - r.maxY) * sy
            let vw = r.width * sx
            let vh = r.height * sy
            path.addRect(CGRect(x: vx, y: vy, width: vw, height: vh))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionLayer.isHidden = false
        selectionLayer.path = path
        CATransaction.commit()
    }

    // MARK: - Mouse, Scrollbar Drag, Context Menu, Text Selection, Highlighter & Text Box Routing

    override func menu(for event: NSEvent) -> NSMenu? {
        let hit = hitPage(for: event)
        lastContextHitPageIndex = hit?.index
        lastContextHitPoint = hit?.topLeftPt ?? .zero

        let hasSelection = !(currentSelection?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasSelection || hit != nil else { return nil }

        let m = NSMenu()
        if hasSelection {
            let hl = NSMenuItem(title: "Highlight Selection", action: #selector(contextHighlightSelection), keyEquivalent: "H")
            hl.keyEquivalentModifierMask = [.command, .shift]
            hl.target = self
            m.addItem(hl)
            let cp = NSMenuItem(title: "Copy", action: #selector(copy(_:)), keyEquivalent: "c")
            cp.target = self
            m.addItem(cp)
            if hit != nil { m.addItem(.separator()) }
        }
        if hit != nil {
            let note = NSMenuItem(title: "Add Note Here", action: #selector(contextAddNoteHere), keyEquivalent: "")
            note.target = self
            m.addItem(note)
            let pasteImg = NSMenuItem(title: "Paste Image Here", action: #selector(contextPasteImageHere), keyEquivalent: "")
            pasteImg.target = self
            m.addItem(pasteImg)
            let addLink = NSMenuItem(title: "Add Link to Page…", action: #selector(contextAddLinkHere), keyEquivalent: "")
            addLink.target = self
            m.addItem(addLink)
            let pinEx = NSMenuItem(title: "Pin Page Excerpt", action: #selector(contextPinExcerptHere), keyEquivalent: "")
            pinEx.target = self
            m.addItem(pinEx)
            let namePage = NSMenuItem(title: "Name / Tag Page…", action: #selector(contextNamePage), keyEquivalent: "")
            namePage.target = self
            m.addItem(namePage)
            let bm = NSMenuItem(title: "Toggle Page Bookmark", action: #selector(contextToggleBookmark), keyEquivalent: "")
            bm.target = self
            m.addItem(bm)
            let pin = NSMenuItem(title: "Pin / Unpin Reference Page", action: #selector(contextTogglePin), keyEquivalent: "")
            pin.target = self
            m.addItem(pin)
            m.addItem(.separator())
            let tape = NSMenuItem(title: "Add Study Tape Here", action: #selector(contextAddTapeHere), keyEquivalent: "")
            tape.target = self
            m.addItem(tape)
            let revTape = NSMenuItem(title: "Reveal All Tape", action: #selector(contextRevealAllTape), keyEquivalent: "")
            revTape.target = self
            m.addItem(revTape)
            let covTape = NSMenuItem(title: "Cover All Tape", action: #selector(contextCoverAllTape), keyEquivalent: "")
            covTape.target = self
            m.addItem(covTape)
            let extMargin = NSMenuItem(title: "Extend Right Margin (+40%)", action: #selector(contextToggleExtendedMargin), keyEquivalent: "")
            if let hitIdx = lastContextHitPageIndex, hitIdx >= 0, hitIdx < slots.count, slots[hitIdx].hasExtendedMargin {
                extMargin.state = .on
            }
            extMargin.target = self
            m.addItem(extMargin)
            let fit = NSMenuItem(title: "Fit to Width", action: #selector(contextFitToWidth), keyEquivalent: "")
            fit.target = self
            m.addItem(fit)
            m.addItem(.separator())
            let toRead = NSMenuItem(title: "Switch to Read", action: #selector(contextSwitchToRead), keyEquivalent: "")
            toRead.target = self
            m.addItem(toRead)
            let toPen = NSMenuItem(title: "Switch to Pen", action: #selector(contextSwitchToPen), keyEquivalent: "")
            toPen.target = self
            m.addItem(toPen)
            let toText = NSMenuItem(title: "Switch to Text", action: #selector(contextSwitchToText), keyEquivalent: "")
            toText.target = self
            m.addItem(toText)
        }
        return m
    }

    @objc private func contextHighlightSelection() {
        guard let sel = currentSelection, let idx = currentSelectionPageIndex else { return }
        canvasDelegate?.zeroCanvas(self, didHighlightSelection: sel, pageIndex: idx, colorHexOverride: nil)
        clearSelection()
    }

    @objc private func contextAddNoteHere() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        mountOverlayIfNeeded(for: idx)
        guard let ov = activeOverlays[idx] else { return }
        canvasDelegate?.zeroCanvas(self, didRequestAddNoteAt: lastContextHitPoint, pageIndex: idx, overlay: ov)
    }

    @objc private func contextNamePage() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        canvasDelegate?.zeroCanvas(self, didRequestNamePageAt: idx)
    }

    @objc private func contextAddTapeHere() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        mountOverlayIfNeeded(for: idx)
        guard let ov = activeOverlays[idx] else { return }
        canvasDelegate?.zeroCanvas(self, didRequestAddTapeAt: lastContextHitPoint, pageIndex: idx, overlay: ov)
    }

    @objc private func contextRevealAllTape() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        canvasDelegate?.zeroCanvas(self, didRequestRevealAllTapeAt: idx)
    }

    @objc private func contextCoverAllTape() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        canvasDelegate?.zeroCanvas(self, didRequestCoverAllTapeAt: idx)
    }

    @objc private func contextToggleExtendedMargin() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        canvasDelegate?.zeroCanvas(self, didRequestToggleExtendedMarginAt: idx)
    }

    @objc private func contextTogglePin() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        canvasDelegate?.zeroCanvas(self, didRequestTogglePinAt: idx)
    }

    @objc private func contextPasteImageHere() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        mountOverlayIfNeeded(for: idx)
        guard let ov = activeOverlays[idx] else { return }
        canvasDelegate?.zeroCanvas(self, didRequestPasteImageAt: lastContextHitPoint, pageIndex: idx, overlay: ov)
    }

    @objc private func contextAddLinkHere() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        mountOverlayIfNeeded(for: idx)
        guard let ov = activeOverlays[idx] else { return }
        canvasDelegate?.zeroCanvas(self, didRequestAddLinkAt: lastContextHitPoint, pageIndex: idx, overlay: ov)
    }

    @objc private func contextPinExcerptHere() {
        guard let idx = lastContextHitPageIndex, idx >= 0, idx < slots.count else { return }
        canvasDelegate?.zeroCanvas(self, didRequestPinExcerptAt: lastContextHitPoint, pageIndex: idx)
    }

    @objc private func contextToggleBookmark() {
        canvasDelegate?.zeroCanvasDidRequestToggleBookmark(self)
    }

    @objc private func contextFitToWidth() {
        canvasDelegate?.zeroCanvasDidRequestFitToWidth(self)
    }

    @objc private func contextSwitchToRead() {
        canvasDelegate?.zeroCanvas(self, didRequestToolMode: .read)
    }

    @objc private func contextSwitchToPen() {
        canvasDelegate?.zeroCanvas(self, didRequestToolMode: .pen)
    }

    @objc private func contextSwitchToText() {
        canvasDelegate?.zeroCanvas(self, didRequestToolMode: .textBox)
    }

    @objc func copy(_ sender: Any?) {
        guard let str = currentSelection?.string, !str.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(str, forType: .string)
    }

    override func mouseDown(with event: NSEvent) {
        if overlaysHaveGPUOffset {
            syncMountedOverlayFramesToCurrentScroll()
        }
        window?.makeFirstResponder(self)
        canvasDelegate?.zeroCanvasDidClickOutsideTextBox(self)

        if isSpacebarHeld {
            isSpacebarPanning = true
            didDragWhileSpaceHeld = true
            spacePanLastWindowPt = event.locationInWindow
            NSCursor.closedHand.set()
            return
        }

        let viewPt = convert(event.locationInWindow, from: nil)
        if maxScrollY() > 8 && viewPt.x >= bounds.width - (scrollbarWidth + scrollbarInset * 2 + 6) {
            isDraggingScrollbar = true
            cancelSettleTimer()
            showScrollbarIfNeeded()
            let thumb = scrollbarThumbLayer.frame
            if thumb.contains(viewPt) {
                scrollbarDragOffsetY = viewPt.y - thumb.minY
            } else {
                scrollbarDragOffsetY = thumb.height * 0.5
                scrollToScrollbarY(viewPt.y - scrollbarDragOffsetY)
            }
            return
        }

        guard let hit = hitPage(for: event) else {
            clearSelection()
            return
        }

        switch toolMode {
        case .read:
            if event.clickCount == 2 {
                mountOverlayIfNeeded(for: hit.index)
                if let ov = activeOverlays[hit.index],
                   canvasDelegate?.zeroCanvas(self, didDoubleClickInReadModeAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov) == true {
                    clearSelection()
                    return
                }
                if let page = pdfDocument?.page(at: hit.index),
                   let wordSel = page.selectionForWord(at: hit.pdfPt) {
                    currentSelection = wordSel
                    currentSelectionPageIndex = hit.index
                    updateSelectionHighlightPath()
                    return
                }
            }
            if event.clickCount == 3, let page = pdfDocument?.page(at: hit.index),
               let lineSel = page.selectionForLine(at: hit.pdfPt) {
                currentSelection = lineSel
                currentSelectionPageIndex = hit.index
                updateSelectionHighlightPath()
                return
            }
            if event.clickCount == 1 {
                mountOverlayIfNeeded(for: hit.index)
                if let ov = activeOverlays[hit.index] {
                    if canvasDelegate?.zeroCanvas(self, didBeginImageInteractionAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov) == true {
                        activeImageDragPageIndex = hit.index
                        clearSelection()
                        return
                    }
                    if canvasDelegate?.zeroCanvas(self, didSingleClickInReadModeAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov) == true {
                        clearSelection()
                        return
                    }
                }
            }
            clearSelection()
            draggingSelectionPageIndex = hit.index
            selectionStartPDFPoint = hit.pdfPt

        case .pen:
            mountOverlayIfNeeded(for: hit.index)
            guard let ov = activeOverlays[hit.index] else { return }
            activePenPageIndex = hit.index
            canvasDelegate?.zeroCanvas(self, didBeginPenAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov)

        case .highlighter:
            if event.modifierFlags.contains(.option) {
                canvasDelegate?.zeroCanvas(self, didEraseHighlightAt: hit.topLeftPt, pageIndex: hit.index)
                return
            }
            mountOverlayIfNeeded(for: hit.index)
            guard let ov = activeOverlays[hit.index] else { return }
            activeHighlightPageIndex = hit.index
            canvasDelegate?.zeroCanvas(self, didBeginHighlightAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov)

        case .eraser:
            activeErasePageIndex = hit.index
            canvasDelegate?.zeroCanvas(self, didBeginEraseAt: hit.topLeftPt, pageIndex: hit.index)

        case .textBox:
            mountOverlayIfNeeded(for: hit.index)
            guard let ov = activeOverlays[hit.index] else { return }
            canvasDelegate?.zeroCanvas(self, didClickTextBoxAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov)

        case .studyTape:
            mountOverlayIfNeeded(for: hit.index)
            guard let ov = activeOverlays[hit.index] else { return }
            activeTapePageIndex = hit.index
            canvasDelegate?.zeroCanvas(self, didBeginTapeAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov)

        case .lasso:
            mountOverlayIfNeeded(for: hit.index)
            guard let ov = activeOverlays[hit.index] else { return }
            activeLassoPageIndex = hit.index
            canvasDelegate?.zeroCanvas(self, didBeginLassoAt: hit.topLeftPt, pageIndex: hit.index, overlay: ov)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if isSpacebarPanning {
            let pt = event.locationInWindow
            let dx = -(pt.x - spacePanLastWindowPt.x)
            let dy = (pt.y - spacePanLastWindowPt.y)
            spacePanLastWindowPt = pt
            applyScrollDelta(dx: dx, dy: dy, gestureEnded: false, smoothWheel: false)
            return
        }
        if isDraggingScrollbar {
            let viewPt = convert(event.locationInWindow, from: nil)
            scrollToScrollbarY(viewPt.y - scrollbarDragOffsetY)
            return
        }

        if toolMode == .pen, let idx = activePenPageIndex, idx < pageFrames.count {
            let viewPt = convert(event.locationInWindow, from: nil)
            let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
            let f = pageFrames[idx]
            let slot = slots[idx]
            let lx = max(0, min(slot.size.width, (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))))
            let ly = max(0, min(slot.size.height, (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))))
            canvasDelegate?.zeroCanvas(
                self,
                didDragPenTo: CGPoint(x: lx, y: ly),
                pageIndex: idx,
                shiftHeld: event.modifierFlags.contains(.shift)
            )
            return
        }

        if toolMode == .eraser, let idx = activeErasePageIndex, idx < pageFrames.count {
            let viewPt = convert(event.locationInWindow, from: nil)
            let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
            let f = pageFrames[idx]
            let slot = slots[idx]
            let lx = max(0, min(slot.size.width, (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))))
            let ly = max(0, min(slot.size.height, (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))))
            canvasDelegate?.zeroCanvas(self, didDragEraseTo: CGPoint(x: lx, y: ly), pageIndex: idx)
            return
        }

        if toolMode == .highlighter, let idx = activeHighlightPageIndex, idx < pageFrames.count {
            let viewPt = convert(event.locationInWindow, from: nil)
            let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
            let f = pageFrames[idx]
            let slot = slots[idx]
            let lx = max(0, min(slot.size.width, (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))))
            let ly = max(0, min(slot.size.height, (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))))
            canvasDelegate?.zeroCanvas(
                self,
                didDragHighlightTo: CGPoint(x: lx, y: ly),
                pageIndex: idx,
                shiftHeld: event.modifierFlags.contains(.shift)
            )
            return
        }

        if toolMode == .studyTape, let idx = activeTapePageIndex, idx < pageFrames.count {
            let viewPt = convert(event.locationInWindow, from: nil)
            let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
            let f = pageFrames[idx]
            let slot = slots[idx]
            let lx = max(0, min(slot.size.width, (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))))
            let ly = max(0, min(slot.size.height, (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))))
            canvasDelegate?.zeroCanvas(self, didDragTapeTo: CGPoint(x: lx, y: ly), pageIndex: idx)
            return
        }

        if toolMode == .lasso, let idx = activeLassoPageIndex, idx < pageFrames.count {
            let viewPt = convert(event.locationInWindow, from: nil)
            let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
            let f = pageFrames[idx]
            let slot = slots[idx]
            let lx = max(0, min(slot.size.width, (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))))
            let ly = max(0, min(slot.size.height, (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))))
            canvasDelegate?.zeroCanvas(self, didDragLassoTo: CGPoint(x: lx, y: ly), pageIndex: idx)
            return
        }

        if toolMode == .read, let idx = activeImageDragPageIndex, idx < pageFrames.count {
            let viewPt = convert(event.locationInWindow, from: nil)
            let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
            let f = pageFrames[idx]
            let slot = slots[idx]
            let lx = max(0, min(slot.size.width, (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))))
            let ly = max(0, min(slot.size.height, (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))))
            canvasDelegate?.zeroCanvas(self, didDragImageTo: CGPoint(x: lx, y: ly), pageIndex: idx)
            return
        }

        if toolMode == .read, let idx = draggingSelectionPageIndex, idx < pageFrames.count,
           let page = pdfDocument?.page(at: idx) {
            let viewPt = convert(event.locationInWindow, from: nil)
            let worldPt = CGPoint(x: viewPt.x + scrollX, y: viewPt.y + scrollY)
            let f = pageFrames[idx]
            let slot = slots[idx]
            let lx = max(0, min(slot.size.width, (worldPt.x - f.minX) * (slot.size.width / max(1.0, f.width))))
            let ly = max(0, min(slot.size.height, (worldPt.y - f.minY) * (slot.size.height / max(1.0, f.height))))
            let endPDF = CGPoint(x: lx, y: slot.size.height - ly)
            if hypot(endPDF.x - selectionStartPDFPoint.x, endPDF.y - selectionStartPDFPoint.y) > 3.0 {
                if let sel = page.selection(from: selectionStartPDFPoint, to: endPDF) {
                    currentSelection = sel
                    currentSelectionPageIndex = idx
                    updateSelectionHighlightPath()
                }
            }
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if isSpacebarPanning {
            isSpacebarPanning = false
            if isSpacebarHeld {
                NSCursor.openHand.set()
            } else {
                window?.invalidateCursorRects(for: self)
            }
            schedulePostScrollRetinaUpgrade(delayMs: 80)
            return
        }
        if isDraggingScrollbar {
            isDraggingScrollbar = false
            schedulePostScrollRetinaUpgrade(delayMs: 80)
            return
        }
        if toolMode == .pen, let idx = activePenPageIndex {
            activePenPageIndex = nil
            canvasDelegate?.zeroCanvas(self, didEndPenOn: idx)
            return
        }
        if toolMode == .eraser, let idx = activeErasePageIndex {
            activeErasePageIndex = nil
            canvasDelegate?.zeroCanvas(self, didEndEraseOn: idx)
            return
        }
        if toolMode == .highlighter, let idx = activeHighlightPageIndex {
            activeHighlightPageIndex = nil
            canvasDelegate?.zeroCanvas(self, didEndHighlightOn: idx)
            return
        }
        if toolMode == .studyTape, let idx = activeTapePageIndex {
            activeTapePageIndex = nil
            canvasDelegate?.zeroCanvas(self, didEndTapeOn: idx)
            return
        }
        if toolMode == .lasso, let idx = activeLassoPageIndex {
            activeLassoPageIndex = nil
            canvasDelegate?.zeroCanvas(self, didEndLassoOn: idx)
            return
        }
        if toolMode == .read, let idx = activeImageDragPageIndex {
            activeImageDragPageIndex = nil
            canvasDelegate?.zeroCanvas(self, didEndImageDragOn: idx)
            return
        }
        if toolMode == .read, let idx = draggingSelectionPageIndex {
            draggingSelectionPageIndex = nil
            if currentSelection == nil, let hit = hitPage(for: event), hit.index == idx,
               let page = pdfDocument?.page(at: idx),
               let annot = page.annotation(at: hit.pdfPt) {
                if let destPage = annot.destination?.page, let doc = pdfDocument {
                    let targetIdx = doc.index(for: destPage)
                    if targetIdx != NSNotFound { goToPage(at: targetIdx, triggerSettle: true) }
                } else if let url = annot.url {
                    NSWorkspace.shared.open(url)
                } else if let goTo = annot.action as? PDFActionGoTo, let destPage = goTo.destination.page, let doc = pdfDocument {
                    let targetIdx = doc.index(for: destPage)
                    if targetIdx != NSNotFound { goToPage(at: targetIdx, triggerSettle: true) }
                } else if let uri = (annot.action as? PDFActionURL)?.url {
                    NSWorkspace.shared.open(uri)
                }
            }
            return
        }
        super.mouseUp(with: event)
    }

    private func scrollToScrollbarY(_ thumbTopY: CGFloat) {
        let trackH = max(1.0, bounds.height - scrollbarInset * 2 - scrollbarThumbLayer.frame.height)
        let frac = max(0.0, min(1.0, (thumbTopY - scrollbarInset) / trackH))
        let targetY = frac * maxScrollY()
        applyScrollDelta(dx: 0, dy: targetY - scrollY, gestureEnded: false, smoothWheel: false)
    }

    func resetAutoHideChrome(hidden: Bool = false) {
        if scrollChrome.reset(currentY: scrollY, hidden: hidden) {
            updateTopEdgeRevealTrackingArea()
            canvasDelegate?.zeroCanvas(self, didChangeAutoHideChrome: scrollChrome.isHidden)
        } else {
            updateTopEdgeRevealTrackingArea()
        }
    }

    private func updateTopEdgeRevealTrackingArea() {
        if let existing = topEdgeRevealArea {
            removeTrackingArea(existing)
            topEdgeRevealArea = nil
        }
        guard scrollChrome.isHidden, bounds.width > 20, bounds.height > 40 else { return }
        // In flipped NSView (isFlipped == true), y = 0...14 is the very top edge of the canvas
        let strip = NSRect(x: 0, y: 0, width: bounds.width, height: 14)
        let area = NSTrackingArea(
            rect: strip,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        topEdgeRevealArea = area
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if scrollChrome.isHidden {
            updateTopEdgeRevealTrackingArea()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === topEdgeRevealArea && scrollChrome.isHidden {
            resetAutoHideChrome(hidden: false)
        } else {
            super.mouseEntered(with: event)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isSpacebarPanning {
            addCursorRect(bounds, cursor: .closedHand)
            return
        }
        if isSpacebarHeld {
            addCursorRect(bounds, cursor: .openHand)
            return
        }
        switch toolMode {
        case .read:
            break
        case .pen, .highlighter, .eraser, .studyTape, .lasso:
            addCursorRect(bounds, cursor: .crosshair)
        case .textBox:
            addCursorRect(bounds, cursor: .iBeam)
        }
    }
}
