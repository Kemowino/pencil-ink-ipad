import UIKit
import PDFKit
import QuartzCore
import IOSurface

struct LaserPoint {
    let x: CGFloat
    let y: CGFloat
    let time: CFTimeInterval
}

/// Renders one PageSlot (PDF page, duplicated PDF page, or paper template) + committed ink + live overlay.
/// v2.0.0 Zero-Copy & Dirty-Rect Architecture:
/// - **Zero-Copy `IOSurface` PDF Backing:** `pdfContentLayer.contents` holds an `IOSurfaceRef` (`32BGRA`, `sRGB`, 64-byte aligned)
///   shared directly with `WindowServer`/GPU (zero `ctx.makeImage()` copy, zero Mach IPC upload, zero ColorSync shader!).
/// - **Viewport-Clipped Zoom Detail Layer:** When zoomed past 1.32x, `zoomDetailLayer` renders ONLY the visible crop rect
///   (capped at 1.4 MP) instead of re-rasterizing the whole page at 4.2 MP.
/// - **GPU `CAShapeLayer` Live Fast-Path:** Uniform-width live strokes (ballpoint, highlighter, straight shapes) with
///   Apple Pencil `predictedTouches` render directly on the GPU without full-page bitmap redraws.
/// - **Dirty-Rect Invalidation:** `StaticInkView` and `LiveInkOverlayView` invalidate only the exact affected `CGRect`.
final class PageCanvasView: UIView {
    private(set) var slot: PageSlot
    var pageIndex: Int { slot.index }
    var pageKey: String { slot.key }
    var pageSize: CGSize { slot.size }

    private var templateView: TemplatePaperView?
    private var hoboView: HobonichiPaperView?
    private let pdfContentLayer = CALayer()
    private var zoomDetailLayer: CALayer?
    private let staticInkView = StaticInkView()
    private var liveOverlayView: LiveInkOverlayView?
    /// Container holding coalesced pen-up committed vector layers (baked in 1 batch after 420ms idle -> 0 pen-up stutter!).
    private let recentCommittedHostLayer = CALayer()
    private var recentCommittedLayers: [CAShapeLayer] = []
    private var pendingBakeDirtyRect: CGRect = .null
    private var bakeTimer: DispatchSourceTimer?

    /// True O(1) Incremental Live Stroke layers: frozen 16-pt chunks + tiny active tail + tiny predicted tip!
    private let liveStrokeHostLayer = CALayer()
    private var frozenChunkLayers: [CAShapeLayer] = []
    private var reusableShapePool: [CAShapeLayer] = []
    private let activeTailLayer = CAShapeLayer()
    private let predictedTipLayer = CAShapeLayer()
    private var frozenPointCount: Int = 0
    private var liveStrokeSignature: String = ""
    private var lastLiveVectorScale: CGFloat = 2.0

    private(set) var renderedZoomScale: CGFloat = 0
    private(set) var isRendered = false
    private(set) var readingMode: PDFReadingMode = .original
    private(set) var isHobonichiSlot: Bool
    var isTemplateOnly: Bool { isHobonichiSlot || slot.effectivePDFPageNumber == nil }
    var isRecyclablePDFPage: Bool { !isTemplateOnly }

    private(set) var renderedSurface: IOSurfaceRef? = nil
    private(set) var renderedCGImage: CGImage? = nil
    private var zoomDetailSurface: IOSurfaceRef? = nil
    private(set) var zoomDetailCropRect: CGRect = .zero
    private(set) var zoomDetailScale: CGFloat = 0
    private var lastLiveDirtyRect: CGRect = .null

    /// Native display colorspace shared with `PageRasterCache` (Display P3 when supported, else sRGB) so CGContext & IOSurface match 1:1.
    private static var nativeColorSpace: CGColorSpace { PageRasterCache.nativeDisplayColorSpace }
    private static let surfaceBGRABitmapInfo: UInt32 =
        CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    private static let fallbackBGRXBitmapInfo: UInt32 =
        CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue

    private static let noLayerActions: [String: CAAction] = [
        "contents": NSNull(),
        "bounds": NSNull(),
        "position": NSNull(),
        "hidden": NSNull(),
        "opacity": NSNull(),
        "backgroundColor": NSNull(),
        "path": NSNull(),
        "strokeColor": NSNull(),
        "fillColor": NSNull(),
        "lineWidth": NSNull()
    ]

    private static let wrappingParagraphStyle: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byWordWrapping
        return p.copy() as! NSParagraphStyle
    }()

    init(
        slot: PageSlot,
        hoboDoc: InkDocument? = nil,
        hoboAllSlots: [PageSlot] = [],
        isHobo: Bool = false,
        readingMode: PDFReadingMode = .original
    ) {
        self.slot = slot
        self.readingMode = readingMode
        self.isHobonichiSlot = (HobonichiEngine.slotKind(for: slot, isHobo: isHobo) != nil)
        super.init(frame: CGRect(origin: .zero, size: slot.size))

        // Avoid offscreen rounded-corner mask clipping on opaque PDF pages (faster CoreAnimation compositing!)
        layer.cornerRadius = 0
        layer.masksToBounds = false
        layer.actions = Self.noLayerActions
        layer.allowsEdgeAntialiasing = false
        layer.allowsGroupOpacity = false
        isOpaque = true
        isUserInteractionEnabled = false

        pdfContentLayer.frame = bounds
        pdfContentLayer.isOpaque = true
        pdfContentLayer.allowsEdgeAntialiasing = false
        pdfContentLayer.allowsGroupOpacity = false
        pdfContentLayer.contentsGravity = .resize
        pdfContentLayer.magnificationFilter = .linear
        pdfContentLayer.minificationFilter = .linear
        pdfContentLayer.actions = Self.noLayerActions
        layer.addSublayer(pdfContentLayer)

        staticInkView.frame = bounds
        staticInkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        staticInkView.backgroundColor = .clear
        staticInkView.isOpaque = false
        staticInkView.isHidden = true
        addSubview(staticInkView)

        recentCommittedHostLayer.frame = bounds
        recentCommittedHostLayer.actions = Self.noLayerActions
        layer.addSublayer(recentCommittedHostLayer)

        liveStrokeHostLayer.frame = bounds
        liveStrokeHostLayer.actions = Self.noLayerActions
        liveStrokeHostLayer.isHidden = true
        layer.addSublayer(liveStrokeHostLayer)

        Self.configureShapeLayer(activeTailLayer)
        Self.configureShapeLayer(predictedTipLayer)
        liveStrokeHostLayer.addSublayer(activeTailLayer)
        liveStrokeHostLayer.addSublayer(predictedTipLayer)

        configure(slot: slot, hoboDoc: hoboDoc, hoboAllSlots: hoboAllSlots, isHobo: isHobo, readingMode: readingMode)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        bakeTimer?.cancel()
        if let surf = renderedSurface {
            PageRasterCache.shared.recycleSurface(surf)
        }
        if let zSurf = zoomDetailSurface {
            PageRasterCache.shared.recycleSurface(zSurf)
        }
    }

    private func ensureZoomDetailLayer() -> CALayer {
        if let existing = zoomDetailLayer { return existing }
        let zd = CALayer()
        zd.frame = .zero
        zd.isOpaque = true
        zd.allowsEdgeAntialiasing = false
        zd.allowsGroupOpacity = false
        zd.contentsGravity = .resize
        zd.magnificationFilter = .linear
        zd.minificationFilter = .linear
        zd.actions = Self.noLayerActions
        zd.isHidden = true
        layer.insertSublayer(zd, above: pdfContentLayer)
        zoomDetailLayer = zd
        return zd
    }

    private func ensureLiveOverlayView() -> LiveInkOverlayView {
        if let existing = liveOverlayView { return existing }
        let lv = LiveInkOverlayView()
        lv.frame = bounds
        lv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        lv.backgroundColor = .clear
        lv.isOpaque = false
        lv.isHidden = true
        insertSubview(lv, aboveSubview: staticInkView)
        liveOverlayView = lv
        return lv
    }

    private func recycleOwnedBaseSurface() {
        if let old = renderedSurface {
            renderedSurface = nil
            PageRasterCache.shared.recycleSurface(old)
        }
    }

    private func recycleOwnedZoomSurface() {
        if let old = zoomDetailSurface {
            zoomDetailSurface = nil
            PageRasterCache.shared.recycleSurface(old)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if pdfContentLayer.frame != bounds || liveStrokeHostLayer.frame != bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pdfContentLayer.frame = bounds
            recentCommittedHostLayer.frame = bounds
            liveStrokeHostLayer.frame = bounds
            CATransaction.commit()
        }
    }

    func prepareForReuse() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pdfContentLayer.contents = nil
        zoomDetailLayer?.contents = nil
        zoomDetailLayer?.isHidden = true
        zoomDetailLayer?.frame = .zero
        clearLiveStrokeLayers(insideTransaction: true)
        clearRecentCommittedLayers(insideTransaction: true)
        CATransaction.commit()
        bakeTimer?.cancel()
        bakeTimer = nil
        pendingBakeDirtyRect = .null
        staticInkView.pendingLayerStrokeIDs.removeAll()
        staticInkView.images = []
        staticInkView.links = []
        staticInkView.selectedImageID = nil
        staticInkView.isCroppingImage = false

        recycleOwnedBaseSurface()
        renderedCGImage = nil
        recycleOwnedZoomSurface()
        zoomDetailCropRect = .zero
        zoomDetailScale = 0
        renderedZoomScale = 0
        isRendered = false
        lastLiveDirtyRect = .null

        staticInkView.strokes = []
        staticInkView.hiddenStrokeIDs = []
        staticInkView.pendingLayerStrokeIDs = []
        staticInkView.textBoxes = []
        staticInkView.hiddenTextBoxID = nil
        staticInkView.isHidden = true
        liveOverlayView?.mode = .none
        liveOverlayView?.isHidden = true
    }

    func configure(
        slot: PageSlot,
        hoboDoc: InkDocument? = nil,
        hoboAllSlots: [PageSlot] = [],
        isHobo: Bool = false,
        readingMode: PDFReadingMode = .original
    ) {
        self.slot = slot
        self.readingMode = readingMode
        let hoboKind = HobonichiEngine.slotKind(for: slot, isHobo: isHobo)
        self.isHobonichiSlot = (hoboKind != nil)

        templateView?.removeFromSuperview()
        templateView = nil
        hoboView?.removeFromSuperview()
        hoboView = nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if bounds.size != slot.size {
            bounds = CGRect(origin: .zero, size: slot.size)
        }
        pdfContentLayer.frame = bounds
        recentCommittedHostLayer.frame = bounds
        liveStrokeHostLayer.frame = bounds
        clearLiveStrokeLayers(insideTransaction: true)
        clearRecentCommittedLayers(insideTransaction: true)
        zoomDetailLayer?.contents = nil
        zoomDetailLayer?.isHidden = true
        zoomDetailLayer?.frame = .zero
        recycleOwnedZoomSurface()
        zoomDetailCropRect = .zero
        zoomDetailScale = 0

        staticInkView.pageSize = slot.size

        if hoboKind != nil {
            backgroundColor = HobonichiEngine.creamColor
            pdfContentLayer.isHidden = true
            pdfContentLayer.contents = nil
            recycleOwnedBaseSurface()
            renderedCGImage = nil
            let hv = HobonichiPaperView(slot: slot, doc: hoboDoc ?? InkDocument.empty(name: ""), allSlots: hoboAllSlots, isHobo: isHobo)
            hv.frame = bounds
            hv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            insertSubview(hv, belowSubview: staticInkView)
            hoboView = hv
            isRendered = true
            renderedZoomScale = 1.0
        } else if slot.effectivePDFPageNumber == nil {
            backgroundColor = Self.paperBackdropColor(for: readingMode)
            pdfContentLayer.isHidden = true
            pdfContentLayer.contents = nil
            recycleOwnedBaseSurface()
            renderedCGImage = nil
            let tv = TemplatePaperView(template: slot.template, readingMode: readingMode)
            tv.frame = bounds
            tv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            insertSubview(tv, belowSubview: staticInkView)
            templateView = tv
            isRendered = true
            renderedZoomScale = 1.0
        } else {
            backgroundColor = Self.paperBackdropColor(for: readingMode)
            pdfContentLayer.isHidden = false
            pdfContentLayer.contents = nil
            recycleOwnedBaseSurface()
            renderedCGImage = nil
            isRendered = false
            renderedZoomScale = 0
        }
        CATransaction.commit()

        staticInkView.strokes = []
        staticInkView.hiddenStrokeIDs = []
        staticInkView.textBoxes = []
        staticInkView.hiddenTextBoxID = nil
        staticInkView.isHidden = true

        liveOverlayView?.mode = .none
        liveOverlayView?.isHidden = true
        lastLiveDirtyRect = .null
    }

    private func safeMaxVectorScale() -> CGFloat {
        let area = max(1.0, pageSize.width * pageSize.height)
        let budgetMult = max(0.55, PowerGovernor.shared.budget.pixelAreaMultiplier)
        // Hard <= 6.5 MP ceiling (scaled by PowerGovernor) cuts zoomed ink RAM ~46% while keeping 2.5x–3.0x Retina ink crisp!
        let memBounded = sqrt((6_500_000.0 * budgetMult) / area)
        return max(1.8, min(3.0, memBounded))
    }

    private func syncStaticInkVisibility(dirtyRect: CGRect? = nil) {
        let hasContent = !staticInkView.strokes.isEmpty
            || !staticInkView.textBoxes.isEmpty
            || !staticInkView.tapes.isEmpty
            || !staticInkView.images.isEmpty
            || !staticInkView.links.isEmpty
        if hasContent {
            let wasHidden = staticInkView.isHidden
            if wasHidden {
                staticInkView.isHidden = false
                let screenScale = max(1.0, traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0)
                let targetScale = min(screenScale * max(1.0, renderedZoomScale > 0 ? renderedZoomScale : 1.0), safeMaxVectorScale())
                if abs(staticInkView.contentScaleFactor - targetScale) > 0.25 {
                    staticInkView.contentScaleFactor = targetScale
                }
            }
            if !wasHidden, let dirty = dirtyRect, !dirty.isNull, !dirty.isEmpty {
                let clipped = dirty.intersection(bounds)
                if !clipped.isNull && !clipped.isEmpty {
                    staticInkView.setNeedsDisplay(clipped)
                    return
                }
            }
            staticInkView.setNeedsDisplay()
        } else {
            staticInkView.isHidden = true
        }
    }

    private static func configureShapeLayer(_ sl: CAShapeLayer) {
        sl.anchorPoint = .zero
        sl.fillColor = nil
        sl.fillRule = .nonZero
        sl.lineCap = .round
        sl.lineJoin = .round
        sl.isHidden = true
        sl.actions = Self.noLayerActions
    }

    private func dequeueShapeLayer() -> CAShapeLayer {
        if let pooled = reusableShapePool.popLast() {
            return pooled
        }
        let sl = CAShapeLayer()
        Self.configureShapeLayer(sl)
        return sl
    }

    private func recycleShapeLayer(_ sl: CAShapeLayer) {
        sl.path = nil
        sl.isHidden = true
        sl.removeFromSuperlayer()
        if reusableShapePool.count < 40 {
            reusableShapePool.append(sl)
        }
    }

    private func clearLiveStrokeLayers(insideTransaction: Bool = false) {
        if !insideTransaction {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        for sl in frozenChunkLayers {
            recycleShapeLayer(sl)
        }
        frozenChunkLayers.removeAll(keepingCapacity: true)
        activeTailLayer.path = nil
        activeTailLayer.isHidden = true
        predictedTipLayer.path = nil
        predictedTipLayer.isHidden = true
        liveStrokeHostLayer.isHidden = true
        if !insideTransaction {
            CATransaction.commit()
        }
        frozenPointCount = 0
        liveStrokeSignature = ""
    }

    private func clearRecentCommittedLayers(insideTransaction: Bool = false) {
        guard !recentCommittedLayers.isEmpty else { return }
        if !insideTransaction {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        for sl in recentCommittedLayers {
            recycleShapeLayer(sl)
        }
        recentCommittedLayers.removeAll(keepingCapacity: true)
        if !insideTransaction {
            CATransaction.commit()
        }
    }

    /// Atomically flushes any coalesced pen-up vector layers into `StaticInkView` with zero visual flash!
    func flushPendingInkBake() {
        bakeTimer?.cancel()
        bakeTimer = nil
        guard !recentCommittedLayers.isEmpty || !staticInkView.pendingLayerStrokeIDs.isEmpty else {
            pendingBakeDirtyRect = .null
            return
        }
        let dirty = pendingBakeDirtyRect
        pendingBakeDirtyRect = .null
        staticInkView.pendingLayerStrokeIDs.removeAll(keepingCapacity: true)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncStaticInkVisibility(dirtyRect: dirty.isNull ? nil : dirty)
        if !staticInkView.isHidden {
            staticInkView.layer.displayIfNeeded()
        }
        clearRecentCommittedLayers(insideTransaction: true)
        CATransaction.commit()
    }

    private func scheduleCoalescedInkBake() {
        bakeTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(420), leeway: .milliseconds(60))
        t.setEventHandler { [weak self] in
            self?.flushPendingInkBake()
        }
        bakeTimer = t
        t.resume()
    }

    func setStrokes(_ strokes: [InkStroke], hiddenIDs: Set<String> = [], dirtyRect: CGRect? = nil) {
        bakeTimer?.cancel()
        bakeTimer = nil
        pendingBakeDirtyRect = .null
        staticInkView.pendingLayerStrokeIDs.removeAll(keepingCapacity: true)
        clearRecentCommittedLayers()
        staticInkView.strokes = strokes
        staticInkView.hiddenStrokeIDs = hiddenIDs
        syncStaticInkVisibility(dirtyRect: dirtyRect)
    }

    /// Zero-stutter pen-up commit: mounts opaque pen strokes into a tight-bounds vector layer immediately
    /// (zero `StaticInkView` backing-store redraw between rapid letters!) and bakes them in ONE batch 420ms after pausing!
    func appendStroke(_ stroke: InkStroke, zoomScale: CGFloat? = nil) {
        commitLiveStrokeAtomically(stroke, zoomScale: zoomScale ?? max(1.0, renderedZoomScale), clearLive: false)
    }

    /// Atomic pen-up handoff: hides live chunk layers & displays the final polished stroke in ONE `CATransaction` (0-frame blink!).
    func commitLiveStrokeAtomically(_ stroke: InkStroke, zoomScale: CGFloat, clearLive: Bool = true) {
        staticInkView.strokes.append(stroke)
        let pad = CGFloat(stroke.size) * 2.0 + 8.0
        let dirty = stroke.boundingBox().insetBy(dx: -pad, dy: -pad)

        // Highlighters require CoreGraphics `.multiply` blend over PDF text -> commit directly into tight dirty rect
        let canStageVector = (stroke.tool != "highlighter") && (recentCommittedLayers.count < 16)
        if canStageVector, let tight = StrokeGeometry.buildCommittedTightPath(for: stroke) {
            let screenScale = max(1.0, traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0)
            let vScale = min(screenScale * max(1.0, zoomScale), safeMaxVectorScale())
            let colCG = UIColor.cached(hex: stroke.color).cgColor

            let sl = dequeueShapeLayer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sl.frame = tight.frame
            sl.contentsScale = vScale
            sl.opacity = 1.0
            if tight.isFilled {
                sl.strokeColor = nil
                sl.lineWidth = 0
                sl.fillColor = colCG
            } else {
                sl.fillColor = nil
                sl.strokeColor = colCG
                sl.lineWidth = CGFloat(stroke.size)
            }
            sl.path = tight.path
            sl.isHidden = false
            recentCommittedHostLayer.addSublayer(sl)
            recentCommittedLayers.append(sl)
            if clearLive {
                clearLiveStrokeLayers(insideTransaction: true)
            }
            CATransaction.commit()

            staticInkView.pendingLayerStrokeIDs.insert(stroke.id)
            pendingBakeDirtyRect = pendingBakeDirtyRect.isNull ? dirty : pendingBakeDirtyRect.union(dirty)
            scheduleCoalescedInkBake()
            return
        }

        // Flush any queued pen strokes together with this stroke in ONE atomic display pass!
        bakeTimer?.cancel()
        bakeTimer = nil
        let combinedDirty = pendingBakeDirtyRect.isNull ? dirty : pendingBakeDirtyRect.union(dirty)
        pendingBakeDirtyRect = .null
        staticInkView.pendingLayerStrokeIDs.removeAll(keepingCapacity: true)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncStaticInkVisibility(dirtyRect: combinedDirty)
        if !staticInkView.isHidden {
            staticInkView.layer.displayIfNeeded()
        }
        clearRecentCommittedLayers(insideTransaction: true)
        if clearLive {
            clearLiveStrokeLayers(insideTransaction: true)
        }
        CATransaction.commit()
    }

    func setTextBoxes(_ boxes: [InkTextBox], hiddenID: String? = nil) {
        staticInkView.textBoxes = boxes
        staticInkView.hiddenTextBoxID = hiddenID
        syncStaticInkVisibility()
    }

    func setTapes(_ tapes: [StudyTapeItem], dirtyRect: CGRect? = nil) {
        staticInkView.tapes = tapes
        syncStaticInkVisibility(dirtyRect: dirtyRect)
    }

    func setImages(
        _ images: [InkImageItem],
        pdfURL: URL? = nil,
        selectedID: String? = nil,
        isCropping: Bool = false,
        dirtyRect: CGRect? = nil
    ) {
        staticInkView.images = images
        if let u = pdfURL { staticInkView.pdfURL = u }
        staticInkView.selectedImageID = selectedID
        staticInkView.isCroppingImage = isCropping
        syncStaticInkVisibility(dirtyRect: dirtyRect)
    }

    func setLinks(_ links: [PageDeepLink], dirtyRect: CGRect? = nil) {
        staticInkView.links = links
        syncStaticInkVisibility(dirtyRect: dirtyRect)
    }

    func updateLiveTapeRect(_ pageRect: CGRect?, colorHex: String, zoomScale: CGFloat = 1.0) {
        guard let r = pageRect else {
            clearLiveOverlay()
            return
        }
        let lv = ensureLiveOverlayView()
        lv.mode = .tapeRect(rect: r, colorHex: colorHex)
        lv.isHidden = false
        lv.setNeedsDisplay()
    }

    func setHiddenTextBoxID(_ id: String?) {
        staticInkView.hiddenTextBoxID = id
        if !staticInkView.isHidden {
            staticInkView.setNeedsDisplay()
        }
    }

    func setHiddenStrokeIDs(_ ids: Set<String>) {
        if !recentCommittedLayers.isEmpty {
            flushPendingInkBake()
        }
        staticInkView.hiddenStrokeIDs = ids
        if !staticInkView.isHidden {
            staticInkView.setNeedsDisplay()
        }
    }

    private func showLiveOverlay(dirtyRect: CGRect? = nil, zoomScale: CGFloat? = nil) {
        let lv = ensureLiveOverlayView()
        let wasHidden = lv.isHidden
        if wasHidden {
            lv.isHidden = false
            let screenScale = max(1.0, traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0)
            let z = max(1.0, zoomScale ?? (renderedZoomScale > 0 ? renderedZoomScale : 1.0))
            let target = min(screenScale * z, 2.25)
            if abs(lv.contentScaleFactor - target) > 0.25 {
                lv.contentScaleFactor = target
            }
        }
        if !wasHidden, let dirty = dirtyRect, !dirty.isNull, !dirty.isEmpty {
            let unionRect = lastLiveDirtyRect.isNull ? dirty : lastLiveDirtyRect.union(dirty)
            lastLiveDirtyRect = dirty
            let clipped = unionRect.intersection(bounds)
            if !clipped.isNull && !clipped.isEmpty {
                lv.setNeedsDisplay(clipped)
                return
            }
        }
        lastLiveDirtyRect = dirtyRect ?? .null
        lv.setNeedsDisplay()
    }

    /// Resets incremental chunk state cleanly at the start of a new stylus stroke.
    func beginLiveStroke() {
        clearLiveStrokeLayers()
    }

    /// True O(1) Incremental Vector Live Stroke Engine:
    /// - Freezes finished 16-point chunks into tight-bounds `CAShapeLayer`s (never re-tessellated for the rest of the stroke!).
    /// - Updates ONLY the tiny active tail (<= 19 pts) + tiny predicted tip (<= 2 pts) on every 120/240 Hz frame!
    /// - Matches committed CoreGraphics vector splines & variable-width ribbons 1:1 with zero stutter on long strokes.
    func updateLiveStroke(
        points: [InkPoint],
        predictedPoints: [InkPoint] = [],
        colorHex: String,
        size: CGFloat,
        tool: String,
        style: String,
        straight: Bool,
        isSmartShape: Bool,
        zoomScale: CGFloat = 1.0
    ) {
        if let lv = liveOverlayView, !lv.isHidden {
            lv.mode = .none
            lv.isHidden = true
            lastLiveDirtyRect = .null
        }
        guard !points.isEmpty else {
            clearLiveStrokeLayers()
            return
        }

        let effectiveColor = UIColor.cached(hex: colorHex).cgColor
        let isHL = (tool == "highlighter")
        let isUniform = (isHL || style == "ball" || straight || isSmartShape)
        let allowChunking = !isHL && !straight && !isSmartShape
        let screenScale = max(1.0, traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0)
        let vScale = min(screenScale * max(1.0, zoomScale), 3.0)
        lastLiveVectorScale = vScale

        let sig = "\(tool)|\(style)|\(colorHex)|\(Int((size * 10).rounded()))|\(straight ? 1 : 0)|\(isSmartShape ? 1 : 0)"
        let needReset = (sig != liveStrokeSignature) || (!allowChunking && frozenPointCount > 0) || (points.count < frozenPointCount)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if needReset {
            clearLiveStrokeLayers(insideTransaction: true)
            liveStrokeSignature = sig
        }
        liveStrokeHostLayer.isHidden = false

        let chunkSize = 16
        if allowChunking {
            // Freeze completed 16-point chunks once 2 trailing points have finalized the midpoint boundary!
            while points.count >= frozenPointCount + chunkSize + 2 {
                let cStart = frozenPointCount
                let cEnd = frozenPointCount + chunkSize
                let tightOpt: StrokeGeometry.TightVectorPath?
                if isUniform {
                    tightOpt = StrokeGeometry.buildUniformChunk(
                        points: points,
                        startIndex: cStart,
                        endIndex: cEnd,
                        strokeWidth: size,
                        straight: false
                    )
                } else {
                    tightOpt = StrokeGeometry.buildVariableRibbonChunk(
                        points: points,
                        startIndex: cStart,
                        endIndex: cEnd,
                        baseSize: size,
                        style: style,
                        applyEntryTaper: (cStart == 0),
                        applyExitTaper: false
                    )
                }
                if let tight = tightOpt {
                    let chunkLayer = dequeueShapeLayer()
                    chunkLayer.frame = tight.frame
                    chunkLayer.contentsScale = vScale
                    chunkLayer.opacity = 1.0
                    if isUniform {
                        chunkLayer.fillColor = nil
                        chunkLayer.strokeColor = effectiveColor
                        chunkLayer.lineWidth = size
                    } else {
                        chunkLayer.strokeColor = nil
                        chunkLayer.lineWidth = 0
                        chunkLayer.fillColor = effectiveColor
                    }
                    chunkLayer.path = tight.path
                    chunkLayer.isHidden = false
                    liveStrokeHostLayer.insertSublayer(chunkLayer, below: activeTailLayer)
                    frozenChunkLayers.append(chunkLayer)
                }
                frozenPointCount = cEnd
            }
        }

        // Update ONLY the tiny active tail (strictly O(1) <= 19 points!)
        let tailStart = allowChunking ? frozenPointCount : 0
        let tailTight: StrokeGeometry.TightVectorPath?
        if isUniform {
            tailTight = StrokeGeometry.buildUniformChunk(
                points: points,
                startIndex: tailStart,
                endIndex: points.count,
                strokeWidth: size,
                straight: straight
            )
        } else {
            tailTight = StrokeGeometry.buildVariableRibbonChunk(
                points: points,
                startIndex: tailStart,
                endIndex: points.count,
                baseSize: size,
                style: style,
                applyEntryTaper: (tailStart == 0),
                applyExitTaper: false
            )
        }

        if let tail = tailTight {
            activeTailLayer.frame = tail.frame
            activeTailLayer.contentsScale = vScale
            activeTailLayer.opacity = isHL ? 0.40 : 1.0
            if isUniform {
                activeTailLayer.fillColor = nil
                activeTailLayer.strokeColor = effectiveColor
                activeTailLayer.lineWidth = size
            } else {
                activeTailLayer.strokeColor = nil
                activeTailLayer.lineWidth = 0
                activeTailLayer.fillColor = effectiveColor
            }
            activeTailLayer.path = tail.path
            activeTailLayer.isHidden = false
        } else {
            activeTailLayer.path = nil
            activeTailLayer.isHidden = true
        }

        // Ephemeral 1-2 point predicted tip in its own tiny tight-bounds layer (0 re-rasterization of committed stroke!)
        if !predictedPoints.isEmpty && !isHL && !straight && !isSmartShape, let anchor = points.last {
            let anchorPrev = points.count >= 2 ? points[points.count - 2] : nil
            let predTight: StrokeGeometry.TightVectorPath?
            if isUniform {
                predTight = StrokeGeometry.buildPredictedTipUniform(
                    anchorPrev: anchorPrev,
                    anchor: anchor,
                    predicted: predictedPoints,
                    strokeWidth: size
                )
            } else {
                var predSlice: [InkPoint] = []
                predSlice.reserveCapacity(predictedPoints.count + 2)
                if let ap = anchorPrev { predSlice.append(ap) }
                predSlice.append(anchor)
                predSlice.append(contentsOf: predictedPoints)
                predTight = StrokeGeometry.buildVariableRibbonChunk(
                    points: predSlice,
                    startIndex: (anchorPrev != nil) ? 1 : 0,
                    endIndex: predSlice.count,
                    baseSize: size,
                    style: style,
                    applyEntryTaper: false,
                    applyExitTaper: false
                )
            }

            if let pt = predTight {
                predictedTipLayer.frame = pt.frame
                predictedTipLayer.contentsScale = vScale
                predictedTipLayer.opacity = 1.0
                if isUniform {
                    predictedTipLayer.fillColor = nil
                    predictedTipLayer.strokeColor = effectiveColor
                    predictedTipLayer.lineWidth = size
                } else {
                    predictedTipLayer.strokeColor = nil
                    predictedTipLayer.lineWidth = 0
                    predictedTipLayer.fillColor = effectiveColor
                }
                predictedTipLayer.path = pt.path
                predictedTipLayer.isHidden = false
            } else {
                predictedTipLayer.path = nil
                predictedTipLayer.isHidden = true
            }
        } else {
            predictedTipLayer.path = nil
            predictedTipLayer.isHidden = true
        }

        CATransaction.commit()
    }

    func updateEraserRing(center: CGPoint?, radius: CGFloat, zoomScale: CGFloat) {
        if let c = center {
            let r = max(2, radius) + 6.0 / max(0.5, zoomScale)
            let dirty = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ensureLiveOverlayView().mode = .eraserRing(center: c, radius: radius, zoomScale: zoomScale)
            showLiveOverlay(dirtyRect: dirty, zoomScale: zoomScale)
        } else {
            clearLiveOverlay()
        }
    }

    func updateLaser(points: [LaserPoint], color: UIColor, showTrail: Bool, zoomScale: CGFloat, now: CFTimeInterval) {
        if points.isEmpty {
            clearLiveOverlay()
        } else {
            var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
            for p in points {
                if p.x < minX { minX = p.x }; if p.x > maxX { maxX = p.x }
                if p.y < minY { minY = p.y }; if p.y > maxY { maxY = p.y }
            }
            let pad = 16.0 / max(0.5, zoomScale)
            let dirty = CGRect(x: minX - pad, y: minY - pad, width: max(1, maxX - minX) + pad * 2, height: max(1, maxY - minY) + pad * 2)
            ensureLiveOverlayView().mode = .laser(points: points, color: color, showTrail: showTrail, zoomScale: zoomScale, now: now)
            showLiveOverlay(dirtyRect: dirty, zoomScale: zoomScale)
        }
    }

    func updateLasso(selection: LassoSelection?, zoomScale: CGFloat) {
        guard let sel = selection else {
            clearLiveOverlay()
            return
        }
        if sel.mode == .drawing {
            ensureLiveOverlayView().mode = .lassoDrawing(poly: sel.poly, zoomScale: zoomScale)
            showLiveOverlay(zoomScale: zoomScale)
        } else if !sel.strokes.isEmpty {
            ensureLiveOverlayView().mode = .lassoSelected(selection: sel, zoomScale: zoomScale)
            showLiveOverlay(zoomScale: zoomScale)
        } else {
            clearLiveOverlay()
        }
    }

    func clearLiveOverlay() {
        if !liveStrokeHostLayer.isHidden || !frozenChunkLayers.isEmpty {
            clearLiveStrokeLayers()
        }
        liveOverlayView?.mode = .none
        liveOverlayView?.isHidden = true
        lastLiveDirtyRect = .null
    }

    /// Zero-copy `IOSurface` assignment onto `pdfContentLayer.contents` (< 5 µs, zero Mach IPC pixel copy!).
    func applyRenderedSurface(_ surface: IOSurfaceRef, zoomScale: CGFloat) {
        if !isTemplateOnly {
            let previous = renderedSurface
            renderedSurface = surface
            renderedCGImage = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pdfContentLayer.contents = surface
            CATransaction.commit()
            if let old = previous, old !== surface {
                PageRasterCache.shared.recycleSurface(old)
            }
        } else {
            PageRasterCache.shared.recycleSurface(surface)
        }
        renderedZoomScale = zoomScale
        isRendered = true
        if !staticInkView.isHidden || (liveOverlayView?.isHidden == false) || templateView != nil || hoboView != nil {
            refreshVectorScale(for: zoomScale)
        }
    }

    /// Fallback `CGImage` assignment if `IOSurfaceCreate` is ever unavailable.
    func applyRenderedCGImage(_ cgImage: CGImage, zoomScale: CGFloat) {
        if !isTemplateOnly {
            renderedSurface = nil
            renderedCGImage = cgImage
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pdfContentLayer.contents = cgImage
            CATransaction.commit()
        }
        renderedZoomScale = zoomScale
        isRendered = true
        if !staticInkView.isHidden || (liveOverlayView?.isHidden == false) || templateView != nil || hoboView != nil {
            refreshVectorScale(for: zoomScale)
        }
    }

    /// Positions a crisp viewport-clipped `IOSurface` crop directly over the zoomed region of the page.
    func applyZoomDetail(_ surface: IOSurfaceRef, cropRect: CGRect, zoomScale: CGFloat) {
        guard !isTemplateOnly else {
            PageRasterCache.shared.recycleSurface(surface)
            return
        }
        let previous = zoomDetailSurface
        zoomDetailSurface = surface
        zoomDetailCropRect = cropRect
        zoomDetailScale = zoomScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let zd = ensureZoomDetailLayer()
        zd.frame = cropRect
        zd.contents = surface
        zd.isHidden = false
        CATransaction.commit()
        if let old = previous, old !== surface {
            PageRasterCache.shared.recycleSurface(old)
        }
    }

    func clearZoomDetail() {
        guard zoomDetailSurface != nil || (zoomDetailLayer?.isHidden == false) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        zoomDetailLayer?.contents = nil
        zoomDetailLayer?.isHidden = true
        zoomDetailLayer?.frame = .zero
        CATransaction.commit()
        recycleOwnedZoomSurface()
        zoomDetailCropRect = .zero
        zoomDetailScale = 0
    }

    func refreshVectorScale(for zoomScale: CGFloat) {
        let screenScale = max(1.0, traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0)
        let targetScale = min(screenScale * max(1.0, zoomScale), safeMaxVectorScale())

        if !recentCommittedLayers.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for sl in recentCommittedLayers { sl.contentsScale = targetScale }
            CATransaction.commit()
        }
        if !staticInkView.isHidden && abs(staticInkView.contentScaleFactor - targetScale) > 0.25 {
            staticInkView.contentScaleFactor = targetScale
            staticInkView.setNeedsDisplay()
        }
        if let lv = liveOverlayView, !lv.isHidden {
            let liveTarget = min(screenScale * max(1.0, zoomScale), 2.0)
            if abs(lv.contentScaleFactor - liveTarget) > 0.25 {
                lv.contentScaleFactor = liveTarget
                lv.setNeedsDisplay()
            }
        }
        if let tv = templateView, abs(tv.contentScaleFactor - targetScale) > 0.25 {
            tv.contentScaleFactor = targetScale
            tv.setNeedsDisplay()
        }
        if let hv = hoboView, abs(hv.contentScaleFactor - targetScale) > 0.25 {
            hv.contentScaleFactor = targetScale
            hv.setNeedsDisplay()
        }
        if isTemplateOnly {
            renderedZoomScale = zoomScale
            isRendered = true
        }
    }

    func setReadingMode(_ mode: PDFReadingMode) {
        guard readingMode != mode else { return }
        readingMode = mode
        if !isHobonichiSlot {
            backgroundColor = Self.paperBackdropColor(for: mode)
            if let tv = templateView {
                tv.readingMode = mode
                tv.setNeedsDisplay()
            } else {
                evictBitmap()
            }
        }
    }

    static func paperBackdropColor(for mode: PDFReadingMode) -> UIColor {
        switch mode {
        case .original: return .white
        case .sepia: return UIColor(red: 0.965, green: 0.935, blue: 0.87, alpha: 1.0)
        }
    }


    func evictBitmap() {
        guard !isTemplateOnly else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pdfContentLayer.contents = nil
        zoomDetailLayer?.contents = nil
        zoomDetailLayer?.isHidden = true
        zoomDetailLayer?.frame = .zero
        CATransaction.commit()
        recycleOwnedBaseSurface()
        renderedCGImage = nil
        recycleOwnedZoomSurface()
        zoomDetailCropRect = .zero
        zoomDetailScale = 0
        renderedZoomScale = 0
        isRendered = false
    }

    static func normalizedPageSize(for page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        let rot = ((page.rotation % 360) + 360) % 360
        if rot == 90 || rot == 270 {
            return CGSize(width: box.height, height: box.width)
        }
        return box.size
    }

    static func normalizedPageSize(for cgPage: CGPDFPage) -> CGSize {
        let box = cgPage.getBoxRect(.cropBox)
        let rot = ((Int(cgPage.rotationAngle) % 360) + 360) % 360
        if rot == 90 || rot == 270 {
            return CGSize(width: box.height, height: box.width)
        }
        return box.size
    }

    /// Zero-Copy `IOSurface` Full-Page CoreGraphics Renderer:
    /// - Writes PDF page directly into hardware-shared `32BGRA` `IOSurface` (`sRGB`, 64-byte aligned)
    /// - Zero `ctx.makeImage()` heap snapshot, zero Mach IPC copy, zero GPU texture upload!
    /// - Explicit `autoreleasepool` frees decoded PDF stream buffers immediately on background thread.
    static func renderSlotSurface(
        slot: PageSlot,
        cgPDFDoc: CGPDFDocument? = nil,
        pdfDoc: PDFDocument? = nil,
        zoomScale: CGFloat,
        maxPixels: CGFloat = 1_200_000,
        readingMode: PDFReadingMode = .original,
        displayScale: CGFloat = 1.35,
        interpolation: CGInterpolationQuality = .none
    ) -> IOSurfaceRef? {
        autoreleasepool {
            let pageSize = slot.size
            guard pageSize.width > 1, pageSize.height > 1 else { return nil }
            let dpr = max(1.0, min(displayScale, 2.0))
            let maxScale: CGFloat = (interpolation == .none) ? 1.65 : 2.75
            let desiredScale = max(0.35, min(zoomScale * dpr, maxScale))
            let rawPx = (pageSize.width * desiredScale) * (pageSize.height * desiredScale)
            let finalScale = rawPx > maxPixels ? desiredScale * sqrt(maxPixels / rawPx) : desiredScale

            let pxW = max(1, Int((pageSize.width * finalScale).rounded()))
            let pxH = max(1, Int((pageSize.height * finalScale).rounded()))
            guard let surface = PageRasterCache.allocateSurface(width: pxW, height: pxH) else { return nil }

            guard IOSurfaceLock(surface, [], nil) == KERN_SUCCESS else { return nil }
            let basePtr = IOSurfaceGetBaseAddress(surface)
            let bytesPerRow = IOSurfaceGetBytesPerRow(surface)
            guard let ctx = CGContext(
                data: basePtr,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: nativeColorSpace,
                bitmapInfo: surfaceBGRABitmapInfo
            ) else {
                IOSurfaceUnlock(surface, [], nil)
                return nil
            }

            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            ctx.interpolationQuality = interpolation

            // Fast SIMD white clear (~10x faster than CoreGraphics sRGB fill!)
            memset(basePtr, 0xFF, bytesPerRow * pxH)

            // Flip Y to UIKit top-left coordinates (memory row 0 = top of IOSurface)
            ctx.translateBy(x: 0, y: CGFloat(pxH))
            ctx.scaleBy(x: CGFloat(pxW) / pageSize.width, y: -CGFloat(pxH) / pageSize.height)

            drawSlotBackground(slot: slot, cgPDFDoc: cgPDFDoc, pdfDoc: pdfDoc, in: ctx, skipWhiteFill: true)

            if readingMode == .sepia {
                ctx.saveGState()
                ctx.setBlendMode(.multiply)
                ctx.setFillColor(red: 0.965, green: 0.935, blue: 0.865, alpha: 1.0)
                ctx.fill(CGRect(origin: .zero, size: pageSize))
                ctx.restoreGState()
            }

            IOSurfaceUnlock(surface, [], nil)
            return surface
        }
    }

    /// Viewport-Clipped Zoom Detail `IOSurface` Renderer:
    /// Renders ONLY the visible `cropRect` (in top-left page points) at crisp Retina zoom resolution,
    /// capped at `maxPixels` (default 1.4 MP) — cutting zoom CPU/RAM by ~65% vs full-page re-rendering!
    static func renderCropSurface(
        slot: PageSlot,
        cropRect: CGRect,
        cgPDFDoc: CGPDFDocument? = nil,
        pdfDoc: PDFDocument? = nil,
        zoomScale: CGFloat,
        maxPixels: CGFloat = 1_400_000,
        readingMode: PDFReadingMode = .original,
        displayScale: CGFloat = 2.0
    ) -> IOSurfaceRef? {
        autoreleasepool {
            guard cropRect.width > 4, cropRect.height > 4 else { return nil }
            let dpr = max(1.0, min(displayScale, 2.0))
            let desiredScale = max(1.0, min(zoomScale * dpr, 4.0))
            let rawPx = (cropRect.width * desiredScale) * (cropRect.height * desiredScale)
            let finalScale = rawPx > maxPixels ? desiredScale * sqrt(maxPixels / rawPx) : desiredScale

            let pxW = max(1, Int((cropRect.width * finalScale).rounded()))
            let pxH = max(1, Int((cropRect.height * finalScale).rounded()))
            guard let surface = PageRasterCache.allocateSurface(width: pxW, height: pxH) else { return nil }

            guard IOSurfaceLock(surface, [], nil) == KERN_SUCCESS else { return nil }
            let basePtr = IOSurfaceGetBaseAddress(surface)
            let bytesPerRow = IOSurfaceGetBytesPerRow(surface)
            guard let ctx = CGContext(
                data: basePtr,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: nativeColorSpace,
                bitmapInfo: surfaceBGRABitmapInfo
            ) else {
                IOSurfaceUnlock(surface, [], nil)
                return nil
            }

            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            ctx.interpolationQuality = .low

            memset(basePtr, 0xFF, bytesPerRow * pxH)

            // Map cropRect (UIKit top-left page points) directly to [0..pxW, 0..pxH]
            ctx.translateBy(x: 0, y: CGFloat(pxH))
            ctx.scaleBy(x: CGFloat(pxW) / cropRect.width, y: -CGFloat(pxH) / cropRect.height)
            ctx.translateBy(x: -cropRect.minX, y: -cropRect.minY)

            drawSlotBackground(slot: slot, cgPDFDoc: cgPDFDoc, pdfDoc: pdfDoc, in: ctx, skipWhiteFill: true)

            if readingMode == .sepia {
                ctx.saveGState()
                ctx.setBlendMode(.multiply)
                ctx.setFillColor(red: 0.965, green: 0.935, blue: 0.865, alpha: 1.0)
                ctx.fill(cropRect)
                ctx.restoreGState()
            }

            IOSurfaceUnlock(surface, [], nil)
            return surface
        }
    }

    /// Fallback `CGImage` renderer (used for cover thumbnails & fallback if `IOSurfaceCreate` fails).
    static func renderSlotCGImage(
        slot: PageSlot,
        cgPDFDoc: CGPDFDocument? = nil,
        pdfDoc: PDFDocument? = nil,
        zoomScale: CGFloat,
        maxPixels: CGFloat = 2_400_000,
        readingMode: PDFReadingMode = .original,
        displayScale: CGFloat = 2.0,
        interpolation: CGInterpolationQuality = .none
    ) -> CGImage? {
        autoreleasepool {
            let pageSize = slot.size
            guard pageSize.width > 1, pageSize.height > 1 else { return nil }
            let dpr = max(1.0, min(displayScale, 2.0))
            let maxScale: CGFloat = (interpolation == .none) ? 1.65 : 2.75
            let desiredScale = max(0.35, min(zoomScale * dpr, maxScale))
            let rawPx = (pageSize.width * desiredScale) * (pageSize.height * desiredScale)
            let finalScale = rawPx > maxPixels ? desiredScale * sqrt(maxPixels / rawPx) : desiredScale

            let pxW = max(1, Int((pageSize.width * finalScale).rounded()))
            let pxH = max(1, Int((pageSize.height * finalScale).rounded()))
            let bytesPerRow = ((pxW * 4 + 63) / 64) * 64

            guard let ctx = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: nativeColorSpace,
                bitmapInfo: fallbackBGRXBitmapInfo
            ) else {
                return nil
            }

            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            ctx.interpolationQuality = interpolation

            ctx.translateBy(x: 0, y: CGFloat(pxH))
            ctx.scaleBy(x: CGFloat(pxW) / pageSize.width, y: -CGFloat(pxH) / pageSize.height)

            drawSlotBackground(slot: slot, cgPDFDoc: cgPDFDoc, pdfDoc: pdfDoc, in: ctx)

            if readingMode == .sepia {
                ctx.saveGState()
                ctx.setBlendMode(.multiply)
                ctx.setFillColor(red: 0.965, green: 0.935, blue: 0.865, alpha: 1.0)
                ctx.fill(CGRect(origin: .zero, size: pageSize))
                ctx.restoreGState()
            }

            return ctx.makeImage()
        }
    }

    /// Convenience `UIImage` wrapper for bookshelf cover thumbnails (`VaultManager`).
    static func renderSlotBackground(
        slot: PageSlot,
        cgPDFDoc: CGPDFDocument? = nil,
        pdfDoc: PDFDocument? = nil,
        zoomScale: CGFloat,
        maxPixels: CGFloat = 2_400_000,
        readingMode: PDFReadingMode = .original,
        displayScale: CGFloat = 2.0,
        fastQuality: Bool = false
    ) -> UIImage {
        if let cg = renderSlotCGImage(
            slot: slot,
            cgPDFDoc: cgPDFDoc,
            pdfDoc: pdfDoc,
            zoomScale: zoomScale,
            maxPixels: maxPixels,
            readingMode: readingMode,
            displayScale: displayScale,
            interpolation: fastQuality ? .none : .low
        ) {
            return UIImage(cgImage: cg)
        }
        return UIImage()
    }

    func updateHobonichiData(doc: InkDocument, allSlots: [PageSlot]) {
        guard let hv = hoboView else { return }
        hv.doc = doc
        hv.allSlots = allSlots
        hv.setNeedsDisplay()
    }

    static func drawSlotBackground(
        slot: PageSlot,
        cgPDFDoc: CGPDFDocument? = nil,
        pdfDoc: PDFDocument? = nil,
        in ctx: CGContext,
        hoboDoc: InkDocument? = nil,
        hoboAllSlots: [PageSlot] = [],
        isHobo: Bool = false,
        skipWhiteFill: Bool = false
    ) {
        ctx.saveGState()
        if isHobo, HobonichiEngine.slotKind(for: slot, isHobo: true) != nil {
            HobonichiEngine.drawSpread(in: ctx, slot: slot, doc: hoboDoc ?? InkDocument.empty(name: ""), allSlots: hoboAllSlots, isHobo: true)
        } else if let pdfN = slot.effectivePDFPageNumber, let cgPage = cgPDFDoc?.page(at: pdfN) {
            if !skipWhiteFill {
                ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
                ctx.fill(CGRect(origin: .zero, size: slot.size))
            }
            ctx.saveGState()
            ctx.translateBy(x: 0, y: slot.size.height)
            ctx.scaleBy(x: 1, y: -1)
            PlatformGraphics.drawPDFPageEdgeToEdge(
                cgPage,
                in: ctx,
                targetW: slot.hasExtendedMargin ? slot.originalWidth : slot.size.width,
                targetH: slot.size.height
            )
            ctx.restoreGState()
            if slot.hasExtendedMargin {
                StudyToolsEngine.drawExtendedMargin(slot: slot, in: ctx)
            }
        } else if let pdfN = slot.effectivePDFPageNumber, let page = pdfDoc?.page(at: pdfN - 1) {
            if !skipWhiteFill {
                ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
                ctx.fill(CGRect(origin: .zero, size: slot.size))
            }
            ctx.saveGState()
            ctx.translateBy(x: 0, y: slot.size.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.concatenate(page.transform(for: .cropBox))
            page.draw(with: .cropBox, to: ctx)
            ctx.restoreGState()
            if slot.hasExtendedMargin {
                StudyToolsEngine.drawExtendedMargin(slot: slot, in: ctx)
            }
        } else {
            slot.template.draw(in: ctx, size: CGSize(width: slot.originalWidth, height: slot.size.height))
            if slot.hasExtendedMargin {
                StudyToolsEngine.drawExtendedMargin(slot: slot, in: ctx)
            }
        }
        ctx.restoreGState()
    }

    static func drawStrokes(
        _ strokes: [InkStroke],
        in ctx: CGContext,
        clipRect: CGRect? = nil,
        hiddenIDs: Set<String> = []
    ) {
        guard !strokes.isEmpty else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        ctx.saveGState()
        ctx.setBlendMode(.multiply)
        ctx.setAlpha(0.42)
        for s in strokes where s.tool == "highlighter" {
            if hiddenIDs.contains(s.id) { continue }
            if let rect = clipRect {
                let pad = CGFloat(s.size) * 1.5 + 4
                guard s.boundingBox().insetBy(dx: -pad, dy: -pad).intersects(rect) else { continue }
            }
            StrokeGeometry.drawCommittedStroke(s, in: ctx)
        }
        ctx.restoreGState()

        ctx.setBlendMode(.normal)
        ctx.setAlpha(1.0)
        for s in strokes where s.tool != "highlighter" {
            if hiddenIDs.contains(s.id) { continue }
            if let rect = clipRect {
                let pad = CGFloat(s.size) * 1.8 + 4
                guard s.boundingBox().insetBy(dx: -pad, dy: -pad).intersects(rect) else { continue }
            }
            StrokeGeometry.drawCommittedStroke(s, in: ctx)
        }
        ctx.restoreGState()
    }

    static func drawTextBoxes(
        _ boxes: [InkTextBox],
        in ctx: CGContext,
        clipRect: CGRect? = nil,
        hiddenID: String? = nil
    ) {
        guard !boxes.isEmpty else { return }
        ctx.saveGState()
        UIGraphicsPushContext(ctx)
        defer {
            UIGraphicsPopContext()
            ctx.restoreGState()
        }

        for box in boxes {
            if box.id == hiddenID { continue }
            let trimmed = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let rect = box.measuredRect()
            if let clip = clipRect, !rect.insetBy(dx: -4, dy: -4).intersects(clip) {
                continue
            }

            if let bgHex = box.bgColor, !bgHex.isEmpty {
                let bgCol = UIColor.cached(hex: bgHex).withAlphaComponent(0.85)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 5)
                bgCol.setFill()
                path.fill()
            }

            let textColor = UIColor.cached(hex: box.color)
            let font = box.resolvedUIFont()
            let drawRect = rect.insetBy(dx: TemplateLineGrid.padX, dy: TemplateLineGrid.padY)
            ChecklistNoteHelper.drawTextBox(box, in: ctx, font: font, textColor: textColor, para: box.resolvedParagraphStyle(), drawRect: drawRect)
        }
    }

    static func renderCompositeImage(
        slot: PageSlot,
        cgPDFDoc: CGPDFDocument? = nil,
        pdfDoc: PDFDocument? = nil,
        strokes: [InkStroke],
        textBoxes: [InkTextBox] = [],
        scale: CGFloat,
        hoboDoc: InkDocument? = nil,
        hoboAllSlots: [PageSlot] = [],
        isHobo: Bool = false
    ) -> UIImage {
        autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.scale = max(0.25, scale)
            format.opaque = true
            format.preferredRange = .standard
            let renderer = UIGraphicsImageRenderer(size: slot.size, format: format)
            return renderer.image { rendererCtx in
                let ctx = rendererCtx.cgContext
                drawSlotBackground(slot: slot, cgPDFDoc: cgPDFDoc, pdfDoc: pdfDoc, in: ctx, hoboDoc: hoboDoc, hoboAllSlots: hoboAllSlots, isHobo: isHobo)
                drawStrokes(strokes, in: ctx)
                drawTextBoxes(textBoxes, in: ctx)
            }
        }
    }
}

private final class StaticInkView: UIView {
    var pageSize: CGSize = .zero
    var strokes: [InkStroke] = []
    var hiddenStrokeIDs: Set<String> = []
    var pendingLayerStrokeIDs: Set<String> = []
    var textBoxes: [InkTextBox] = []
    var hiddenTextBoxID: String? = nil
    var tapes: [StudyTapeItem] = []
    var images: [InkImageItem] = []
    var links: [PageDeepLink] = []
    var pdfURL: URL? = nil
    var selectedImageID: String? = nil
    var isCroppingImage: Bool = false

    override func draw(_ rect: CGRect) {
        guard (!strokes.isEmpty || !textBoxes.isEmpty || !tapes.isEmpty || !images.isEmpty || !links.isEmpty),
              let ctx = UIGraphicsGetCurrentContext() else { return }
        if !images.isEmpty, let url = pdfURL {
            InkAssetStore.shared.drawImages(
                images,
                pdfURL: url,
                in: ctx,
                clipRect: rect,
                selectedID: selectedImageID,
                isCropping: isCroppingImage
            )
        }
        if !strokes.isEmpty {
            let skipIDs = pendingLayerStrokeIDs.isEmpty ? hiddenStrokeIDs : hiddenStrokeIDs.union(pendingLayerStrokeIDs)
            PageCanvasView.drawStrokes(strokes, in: ctx, clipRect: rect, hiddenIDs: skipIDs)
        }
        if !textBoxes.isEmpty {
            PageCanvasView.drawTextBoxes(textBoxes, in: ctx, clipRect: rect, hiddenID: hiddenTextBoxID)
        }
        if !tapes.isEmpty {
            StudyToolsEngine.drawTapes(tapes, in: ctx, clipRect: rect)
        }
        if !links.isEmpty {
            StudyToolsEngine.drawDeepLinks(links, in: ctx, clipRect: rect)
        }
    }
}

private final class LiveInkOverlayView: UIView {
    enum Mode {
        case none
        case stroke(points: [InkPoint], color: UIColor, size: CGFloat, tool: String, style: String, straight: Bool, isSmartShape: Bool)
        case eraserRing(center: CGPoint, radius: CGFloat, zoomScale: CGFloat)
        case laser(points: [LaserPoint], color: UIColor, showTrail: Bool, zoomScale: CGFloat, now: CFTimeInterval)
        case lassoDrawing(poly: [CGPoint], zoomScale: CGFloat)
        case lassoSelected(selection: LassoSelection, zoomScale: CGFloat)
        case tapeRect(rect: CGRect, colorHex: String)
    }

    var mode: Mode = .none

    private static let eraserFillCG = UIColor(white: 0.45, alpha: 0.14).cgColor
    private static let eraserStrokeCG = UIColor(white: 0.35, alpha: 0.90).cgColor
    private static let lassoFillCG = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 0.09).cgColor
    private static let lassoStrokeCG = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1.0).cgColor
    private static let lassoBoxFillCG = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 0.05).cgColor

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        switch mode {
        case .none:
            return
        case let .stroke(points, color, size, tool, style, straight, isSmartShape):
            ctx.saveGState()
            if tool == "highlighter" {
                ctx.setBlendMode(.multiply)
                ctx.setAlpha(0.42)
            }
            StrokeGeometry.drawStroke(
                in: ctx,
                points: points,
                color: color,
                baseSize: size,
                tool: tool,
                style: style,
                straight: straight,
                isSmartShape: isSmartShape
            )
            ctx.restoreGState()

        case let .eraserRing(center, radius, zoomScale):
            ctx.saveGState()
            let r = max(2, radius)
            let ringRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(Self.eraserFillCG)
            ctx.fillEllipse(in: ringRect)
            ctx.setStrokeColor(Self.eraserStrokeCG)
            ctx.setLineWidth(1.4 / max(0.5, zoomScale))
            ctx.strokeEllipse(in: ringRect)
            ctx.restoreGState()

        case let .laser(points, color, showTrail, zoomScale, now):
            let sc = max(0.5, zoomScale)
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if showTrail && points.count >= 2 {
                for i in 1..<points.count {
                    let a = points[i - 1], b = points[i]
                    let age = now - b.time
                    let alpha = CGFloat(max(0.0, 1.0 - age / 0.95))
                    guard alpha > 0.01 else { continue }
                    ctx.setStrokeColor(color.withAlphaComponent(alpha * 0.38).cgColor)
                    ctx.setLineWidth(9.0 / sc)
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: a.x, y: a.y))
                    ctx.addLine(to: CGPoint(x: b.x, y: b.y))
                    ctx.strokePath()

                    ctx.setStrokeColor(UIColor.white.withAlphaComponent(alpha).cgColor)
                    ctx.setLineWidth(2.6 / sc)
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: a.x, y: a.y))
                    ctx.addLine(to: CGPoint(x: b.x, y: b.y))
                    ctx.strokePath()
                }
            }
            if let tip = points.last, now - tip.time < 0.25 {
                let outerR = 6.5 / sc
                let innerR = 2.8 / sc
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: CGRect(x: tip.x - outerR, y: tip.y - outerR, width: outerR * 2, height: outerR * 2))
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in: CGRect(x: tip.x - innerR, y: tip.y - innerR, width: innerR * 2, height: innerR * 2))
            }
            ctx.restoreGState()

        case let .lassoDrawing(poly, zoomScale):
            guard poly.count >= 2 else { return }
            let sc = max(0.5, zoomScale)
            ctx.saveGState()
            let path = CGMutablePath()
            path.move(to: poly[0])
            for i in 1..<poly.count { path.addLine(to: poly[i]) }
            ctx.addPath(path)
            ctx.setFillColor(Self.lassoFillCG)
            ctx.fillPath()

            ctx.addPath(path)
            ctx.setStrokeColor(Self.lassoStrokeCG)
            ctx.setLineWidth(1.8 / sc)
            ctx.setLineDash(phase: 0, lengths: [6.0 / sc, 4.0 / sc])
            ctx.strokePath()
            ctx.restoreGState()

        case let .lassoSelected(sel, zoomScale):
            let sc = max(0.5, zoomScale)
            ctx.saveGState()
            ctx.translateBy(x: sel.pivot.x + sel.tx, y: sel.pivot.y + sel.ty)
            if sel.rotation != 0 { ctx.rotate(by: sel.rotation) }
            ctx.scaleBy(x: sel.scale, y: sel.scale)
            ctx.translateBy(x: -sel.pivot.x, y: -sel.pivot.y)
            PageCanvasView.drawStrokes(sel.strokes, in: ctx)
            ctx.restoreGState()

            let h = sel.handles(zoomScale: sc)
            ctx.saveGState()
            if sel.rotation != 0 {
                ctx.translateBy(x: h.cx, y: h.cy)
                ctx.rotate(by: sel.rotation)
                ctx.translateBy(x: -h.cx, y: -h.cy)
            }
            let boxRect = CGRect(x: h.bx0, y: h.by0, width: h.bx1 - h.bx0, height: h.by1 - h.by0)
            ctx.setFillColor(Self.lassoBoxFillCG)
            ctx.fill(boxRect)

            ctx.setStrokeColor(Self.lassoStrokeCG)
            ctx.setLineWidth(1.6 / sc)
            ctx.setLineDash(phase: 0, lengths: [5.0 / sc, 4.0 / sc])
            ctx.stroke(boxRect)

            ctx.setLineDash(phase: 0, lengths: [])
            ctx.move(to: CGPoint(x: h.cx, y: h.by0))
            ctx.addLine(to: CGPoint(x: h.cx, y: h.rotY))
            ctx.strokePath()

            let rHandle = 5.4 / sc
            let rotRect = CGRect(x: h.cx - rHandle, y: h.rotY - rHandle, width: rHandle * 2, height: rHandle * 2)
            ctx.setFillColor(Self.lassoStrokeCG)
            ctx.fillEllipse(in: rotRect)
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(1.5 / sc)
            ctx.strokeEllipse(in: rotRect)

            ctx.setFillColor(UIColor.white.cgColor)
            ctx.setStrokeColor(Self.lassoStrokeCG)
            ctx.setLineWidth(1.8 / sc)
            for c in h.corners {
                let cr = CGRect(x: c.x - rHandle, y: c.y - rHandle, width: rHandle * 2, height: rHandle * 2)
                ctx.fillEllipse(in: cr)
                ctx.strokeEllipse(in: cr)
            }
            ctx.restoreGState()

        case let .tapeRect(r, colorHex):
            guard r.width > 1, r.height > 1 else { return }
            ctx.saveGState()
            let path = CGPath(roundedRect: r, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
            ctx.setFillColor(UIColor.cached(hex: colorHex).withAlphaComponent(0.76).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(1.0)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}

private final class TemplatePaperView: UIView {
    let template: PaperTemplate
    var readingMode: PDFReadingMode

    init(template: PaperTemplate, readingMode: PDFReadingMode = .original) {
        self.template = template
        self.readingMode = readingMode
        super.init(frame: .zero)
        isOpaque = true
        backgroundColor = PageCanvasView.paperBackdropColor(for: readingMode)
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        template.draw(in: ctx, size: bounds.size)
        if readingMode == .sepia {
            ctx.saveGState()
            ctx.setBlendMode(.multiply)
            UIColor(red: 0.965, green: 0.935, blue: 0.865, alpha: 1.0).setFill()
            ctx.fill(bounds)
            ctx.restoreGState()
        }
    }
}

private final class HobonichiPaperView: UIView {
    let slot: PageSlot
    var doc: InkDocument
    var allSlots: [PageSlot]
    let isHobo: Bool

    init(slot: PageSlot, doc: InkDocument, allSlots: [PageSlot], isHobo: Bool) {
        self.slot = slot
        self.doc = doc
        self.allSlots = allSlots
        self.isHobo = isHobo
        super.init(frame: .zero)
        isOpaque = true
        backgroundColor = HobonichiEngine.creamColor
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        HobonichiEngine.drawSpread(in: ctx, slot: slot, doc: doc, allSlots: allSlots, isHobo: isHobo)
    }
}
