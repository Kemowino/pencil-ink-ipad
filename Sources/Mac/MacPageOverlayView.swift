import AppKit
import QuartzCore

/// Dedicated drawing subview for committed strokes & text boxes.
/// Stays `isHidden = true` on unannotated pages so WindowServer allocates **0 bytes** of
/// Retina `CABackingStore` VRAM and skips alpha-blending completely while reading!
private final class MacCommittedInkView: NSView {
    let pageSize: CGSize
    var strokes: [InkStroke] = []
    var textBoxes: [InkTextBox] = []
    var tapes: [StudyTapeItem] = []
    var hiddenTextBoxID: String? = nil

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    init(pageSize: CGSize, frame: NSRect) {
        self.pageSize = pageSize
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        layer?.allowsEdgeAntialiasing = false
        layer?.allowsGroupOpacity = false
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !strokes.isEmpty || !textBoxes.isEmpty || !tapes.isEmpty else { return }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        guard pageSize.width > 1, pageSize.height > 1, bounds.width > 1, bounds.height > 1 else { return }

        MacOverlayMetrics.shared.totalOverlayDrawCalls &+= 1

        let sx = bounds.width / pageSize.width
        let sy = bounds.height / pageSize.height
        let pageClip = CGRect(
            x: dirtyRect.minX / sx,
            y: dirtyRect.minY / sy,
            width: dirtyRect.width / sx,
            height: dirtyRect.height / sy
        )

        ctx.saveGState()
        ctx.scaleBy(x: sx, y: sy)

        if !strokes.isEmpty {
            MacPageOverlayView.drawStrokes(strokes, in: ctx, clipRect: pageClip)
        }
        if !textBoxes.isEmpty {
            MacPageOverlayView.drawTextBoxes(textBoxes, in: ctx, clipRect: pageClip, hiddenID: hiddenTextBoxID)
        }
        if !tapes.isEmpty {
            StudyToolsEngine.drawTapes(tapes, in: ctx, clipRect: pageClip)
        }

        ctx.restoreGState()
    }
}

/// Pure AppKit flipped container `NSView` mounted per visible annotated PDF page by `PDFPageOverlayViewProvider`.
/// - Container does NOT override `draw(_:)` -> **0 bytes** of CoreAnimation backing store when unannotated!
/// - **Throttled Zoom Vector Redraw:** During trackpad pinch-to-zoom, CoreAnimation scales the existing
///   ink texture smoothly on the GPU at 0% CPU and redraws sharp vectors ONCE 160 ms after zoom settles!
final class MacPageOverlayView: NSView {
    let slot: PageSlot

    private var committedView: MacCommittedInkView?
    private var liveShapeLayer: CAShapeLayer?
    weak var activeTextEditor: MacInlineTextBoxView? = nil
    private var lastLayoutSize: CGSize = .zero
    private var zoomRedrawTimer: DispatchSourceTimer?
    private var countedVisibleInk = false

    private static let noLayerActions: [String: CAAction] = [
        "path": NSNull(),
        "strokeColor": NSNull(),
        "lineWidth": NSNull(),
        "opacity": NSNull(),
        "hidden": NSNull(),
        "bounds": NSNull(),
        "position": NSNull()
    ]

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    init(slot: PageSlot) {
        self.slot = slot
        super.init(frame: NSRect(origin: .zero, size: slot.size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        layer?.allowsEdgeAntialiasing = false
        layer?.allowsGroupOpacity = false
        MacOverlayMetrics.shared.overlaysMounted += 1
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        zoomRedrawTimer?.cancel()
        let hadVis = countedVisibleInk
        Task { @MainActor in
            MacOverlayMetrics.shared.overlaysMounted = max(0, MacOverlayMetrics.shared.overlaysMounted - 1)
            if hadVis {
                MacOverlayMetrics.shared.committedViewsVisible = max(0, MacOverlayMetrics.shared.committedViewsVisible - 1)
            }
        }
    }

    private func setVisibleInkCounted(_ visible: Bool) {
        guard visible != countedVisibleInk else { return }
        countedVisibleInk = visible
        if visible {
            MacOverlayMetrics.shared.committedViewsVisible += 1
        } else {
            MacOverlayMetrics.shared.committedViewsVisible = max(0, MacOverlayMetrics.shared.committedViewsVisible - 1)
        }
    }

    override func layout() {
        super.layout()
        let curSize = bounds.size
        guard curSize != lastLayoutSize else { return }
        let hadPrevious = (lastLayoutSize != .zero)
        lastLayoutSize = curSize
        MacOverlayMetrics.shared.totalOverlayLayoutCalls &+= 1

        if let cv = committedView {
            cv.frame = bounds
            if !cv.isHidden {
                if !hadPrevious {
                    cv.needsDisplay = true
                } else {
                    // Coalesce 60Hz pinch-to-zoom vector redraws into ONE sharp redraw 160ms after zoom settles!
                    scheduleDeferredZoomRedraw()
                }
            }
        }
        if let lsl = liveShapeLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            lsl.frame = bounds
            CATransaction.commit()
        }
        activeTextEditor?.applyStylingAndLayout()
    }

    private func scheduleDeferredZoomRedraw() {
        zoomRedrawTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(160), leeway: .milliseconds(35))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.zoomRedrawTimer?.cancel()
            self.zoomRedrawTimer = nil
            if let cv = self.committedView, !cv.isHidden {
                MacOverlayMetrics.shared.totalDeferredZoomRedraws &+= 1
                cv.needsDisplay = true
            }
        }
        zoomRedrawTimer = t
        t.resume()
    }

    /// O(1) pass-through hit testing: zero cost unless an inline `MacInlineTextBoxView` is open on this page!
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let editor = activeTextEditor, !editor.isHidden else { return nil }
        let localInSelf = convert(point, from: superview)
        return editor.hitTest(localInSelf)
    }

    // MARK: - Coordinate Conversion (Overlay View <-> `.ink.json` Page Points)

    func viewPointToPagePoint(_ pt: CGPoint) -> CGPoint {
        let bw = max(1.0, bounds.width)
        let bh = max(1.0, bounds.height)
        return CGPoint(
            x: max(0, min(slot.size.width, pt.x * (slot.size.width / bw))),
            y: max(0, min(slot.size.height, pt.y * (slot.size.height / bh)))
        )
    }

    func pageRectToViewRect(_ rect: CGRect) -> CGRect {
        let sx = bounds.width / max(1.0, slot.size.width)
        let sy = bounds.height / max(1.0, slot.size.height)
        return CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy)
    }

    func viewRectToPageRect(_ rect: CGRect) -> CGRect {
        let sx = slot.size.width / max(1.0, bounds.width)
        let sy = slot.size.height / max(1.0, bounds.height)
        return CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy)
    }

    // MARK: - Committed Content Updates (Zero Backing Store When Empty + Dirty-Rect Invalidation)

    private func ensureCommittedView() -> MacCommittedInkView {
        if let cv = committedView { return cv }
        let cv = MacCommittedInkView(pageSize: slot.size, frame: bounds)
        if let editor = activeTextEditor {
            addSubview(cv, positioned: .below, relativeTo: editor)
        } else {
            addSubview(cv)
        }
        committedView = cv
        return cv
    }

    func setContent(strokes: [InkStroke], textBoxes: [InkTextBox], tapes: [StudyTapeItem] = [], hiddenTextBoxID: String? = nil, dirtyPageRect: CGRect? = nil) {
        let nowEmpty = strokes.isEmpty && textBoxes.isEmpty && tapes.isEmpty
        if nowEmpty {
            if let cv = committedView {
                cv.strokes = []
                cv.textBoxes = []
                cv.tapes = []
                cv.hiddenTextBoxID = nil
                cv.isHidden = true
            }
            setVisibleInkCounted(false)
            return
        }

        let cv = ensureCommittedView()
        let unchanged = !cv.isHidden
            && cv.hiddenTextBoxID == hiddenTextBoxID
            && cv.strokes == strokes
            && cv.textBoxes == textBoxes
            && cv.tapes == tapes
        if unchanged { return }

        let wasHidden = cv.isHidden
        cv.strokes = strokes
        cv.textBoxes = textBoxes
        cv.tapes = tapes
        cv.hiddenTextBoxID = hiddenTextBoxID
        setVisibleInkCounted(true)
        if wasHidden {
            cv.frame = bounds
            cv.isHidden = false
            cv.needsDisplay = true
            return
        }
        if let dirty = dirtyPageRect, !dirty.isNull, !dirty.isEmpty {
            let viewDirty = pageRectToViewRect(dirty).intersection(cv.bounds)
            if !viewDirty.isNull && !viewDirty.isEmpty {
                cv.setNeedsDisplay(viewDirty)
                return
            }
        }
        cv.needsDisplay = true
    }

    func appendStroke(_ stroke: InkStroke) {
        let cv = ensureCommittedView()
        let wasHidden = cv.isHidden
        cv.strokes.append(stroke)
        setVisibleInkCounted(true)
        if wasHidden {
            cv.frame = bounds
            cv.isHidden = false
            cv.needsDisplay = true
            return
        }
        let pad = CGFloat(stroke.size) * 2.0 + 8.0
        let dirtyView = pageRectToViewRect(stroke.boundingBox().insetBy(dx: -pad, dy: -pad)).intersection(cv.bounds)
        if !dirtyView.isNull && !dirtyView.isEmpty {
            cv.setNeedsDisplay(dirtyView)
        } else {
            cv.needsDisplay = true
        }
    }

    func setHiddenTextBoxID(_ id: String?) {
        guard let cv = committedView, cv.hiddenTextBoxID != id else { return }
        cv.hiddenTextBoxID = id
        if !cv.isHidden {
            cv.needsDisplay = true
        }
    }

    // MARK: - Lazy GPU Live Highlighter Preview (CAShapeLayer — Zero Bitmap Redraws!)

    private func ensureLiveShapeLayer() -> CAShapeLayer {
        if let existing = liveShapeLayer { return existing }
        let lsl = CAShapeLayer()
        lsl.frame = bounds
        lsl.fillColor = nil
        lsl.lineCap = .round
        lsl.lineJoin = .round
        lsl.isHidden = true
        lsl.actions = Self.noLayerActions
        layer?.addSublayer(lsl)
        liveShapeLayer = lsl
        return lsl
    }

    func updateLiveHighlight(points: [InkPoint], colorHex: String, size: CGFloat, straight: Bool) {
        updateLiveStroke(points: points, colorHex: colorHex, size: size, tool: "highlighter", style: "ball", straight: straight)
    }

    /// 100% GPU `CAShapeLayer` live stroke preview for BOTH Pen (ballpoint & variable-width fountain ribbon)
    /// and Highlighter — zero bitmap redraws during active mouse/trackpad drawing!
    func updateLiveStroke(points: [InkPoint], colorHex: String, size: CGFloat, tool: String, style: String, straight: Bool) {
        guard !points.isEmpty else {
            clearLiveHighlight()
            return
        }
        let lsl = ensureLiveShapeLayer()
        let sx = bounds.width / max(1.0, slot.size.width)
        let sy = bounds.height / max(1.0, slot.size.height)
        let avgScale = (sx + sy) * 0.5
        let isHL = (tool == "highlighter")
        let isUniform = isHL || straight || (style == "ball")

        let col = NSColor.cached(hex: colorHex)
        var xform = CGAffineTransform(scaleX: sx, y: sy)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lsl.frame = bounds
        lsl.isHidden = false

        if isUniform {
            let pagePath = StrokeGeometry.buildLiveUniformPath(committed: points, predicted: [], straight: straight)
            lsl.fillColor = nil
            lsl.strokeColor = col.cgColor
            lsl.lineWidth = size * avgScale
            lsl.opacity = isHL ? 0.38 : 1.0
            lsl.path = pagePath.copy(using: &xform) ?? pagePath
        } else {
            let pageRibbon = StrokeGeometry.buildLiveVariableRibbonPath(committed: points, predicted: [], baseSize: size, style: style)
            lsl.strokeColor = nil
            lsl.lineWidth = 0
            lsl.fillColor = col.cgColor
            lsl.fillRule = .nonZero
            lsl.opacity = 1.0
            lsl.path = pageRibbon.copy(using: &xform) ?? pageRibbon
        }
        CATransaction.commit()
    }

    func updateLiveTapeRect(_ pageRect: CGRect?, colorHex: String) {
        guard let r = pageRect, r.width > 2, r.height > 2 else {
            clearLiveHighlight()
            return
        }
        let lsl = ensureLiveShapeLayer()
        let sx = bounds.width / max(1.0, slot.size.width)
        let sy = bounds.height / max(1.0, slot.size.height)
        let viewRect = CGRect(x: r.minX * sx, y: r.minY * sy, width: r.width * sx, height: r.height * sy)
        let col = NSColor.cached(hex: colorHex)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lsl.frame = bounds
        lsl.isHidden = false
        lsl.fillColor = col.withAlphaComponent(0.75).cgColor
        lsl.strokeColor = NSColor.black.withAlphaComponent(0.35).cgColor
        lsl.lineWidth = 1.0
        lsl.opacity = 1.0
        lsl.path = CGPath(roundedRect: viewRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
        CATransaction.commit()
    }

    func clearLiveHighlight() {
        guard let lsl = liveShapeLayer, !lsl.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lsl.path = nil
        lsl.isHidden = true
        CATransaction.commit()
    }

    // MARK: - CoreGraphics Vector Rendering (Exact Match to iPadOS & Obsidian)

    nonisolated static func drawStrokes(_ strokes: [InkStroke], in ctx: CGContext, clipRect: CGRect? = nil) {
        guard !strokes.isEmpty else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        var hasHighlight = false
        for s in strokes where s.tool == "highlighter" {
            hasHighlight = true
            break
        }
        if hasHighlight {
            ctx.saveGState()
            ctx.setBlendMode(.multiply)
            ctx.setAlpha(0.42)
            for s in strokes where s.tool == "highlighter" {
                if let rect = clipRect {
                    let pad = CGFloat(s.size) * 1.5 + 4
                    guard s.boundingBox().insetBy(dx: -pad, dy: -pad).intersects(rect) else { continue }
                }
                StrokeGeometry.drawCommittedStroke(s, in: ctx)
            }
            ctx.restoreGState()
        }

        ctx.setBlendMode(.normal)
        ctx.setAlpha(1.0)
        for s in strokes where s.tool != "highlighter" {
            if let rect = clipRect {
                let pad = CGFloat(s.size) * 1.8 + 4
                guard s.boundingBox().insetBy(dx: -pad, dy: -pad).intersects(rect) else { continue }
            }
            StrokeGeometry.drawCommittedStroke(s, in: ctx)
        }
        ctx.restoreGState()
    }

    nonisolated static func drawTextBoxes(
        _ boxes: [InkTextBox],
        in ctx: CGContext,
        clipRect: CGRect? = nil,
        hiddenID: String? = nil
    ) {
        guard !boxes.isEmpty else { return }
        ctx.saveGState()
        PlatformGraphics.pushFlippedContext(ctx)
        defer {
            PlatformGraphics.popFlippedContext()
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
                let bgCol = NSColor.cached(hex: bgHex).withAlphaComponent(0.85)
                let path = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
                ctx.setFillColor(bgCol.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            }

            let textColor = NSColor.cached(hex: box.color)
            let font = box.resolvedFont()
            let para = box.resolvedParagraphStyle()
            let drawRect = rect.insetBy(dx: TemplateLineGrid.padX, dy: TemplateLineGrid.padY)
            ChecklistNoteHelper.drawTextBox(box, in: ctx, font: font, textColor: textColor, para: para, drawRect: drawRect)
        }
    }
}
