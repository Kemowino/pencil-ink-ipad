import AppKit
import PDFKit

/// Compact opaque header bar for the lazy secondary Split View pane on macOS.
/// Zero blur, zero shadow, zero timers.
final class MacSplitPaneHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "Split View")
    private let pageLabel = NSTextField(labelWithString: "")
    private let switchBtn = NSButton()
    private let swapBtn = NSButton()
    private let closeBtn = NSButton()
    private let bottomHairline = NSBox()

    var onRequestSwitchMenu: ((NSView) -> Void)?
    var onSwap: (() -> Void)?
    var onClose: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        pageLabel.translatesAutoresizingMaskIntoConstraints = false
        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        pageLabel.textColor = .secondaryLabelColor
        addSubview(pageLabel)

        switchBtn.translatesAutoresizingMaskIntoConstraints = false
        switchBtn.title = "Switch…"
        switchBtn.bezelStyle = .rounded
        switchBtn.controlSize = .mini
        switchBtn.target = self
        switchBtn.action = #selector(switchClicked)
        addSubview(switchBtn)

        swapBtn.translatesAutoresizingMaskIntoConstraints = false
        swapBtn.image = NSImage(systemSymbolName: DesignIcons.swapPanes, accessibilityDescription: "Swap Panes")
        swapBtn.isBordered = false
        swapBtn.contentTintColor = .secondaryLabelColor
        swapBtn.toolTip = "Swap Split Panes (⌥⌘\\)"
        swapBtn.target = self
        swapBtn.action = #selector(swapClicked)
        addSubview(swapBtn)

        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.image = NSImage(systemSymbolName: DesignIcons.close, accessibilityDescription: "Close Split View")
        closeBtn.isBordered = false
        closeBtn.contentTintColor = .secondaryLabelColor
        closeBtn.toolTip = "Close Split View (⌘\\)"
        closeBtn.target = self
        closeBtn.action = #selector(closeClicked)
        addSubview(closeBtn)

        bottomHairline.translatesAutoresizingMaskIntoConstraints = false
        bottomHairline.boxType = .separator
        addSubview(bottomHairline)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: pageLabel.leadingAnchor, constant: -6),

            pageLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            pageLabel.trailingAnchor.constraint(lessThanOrEqualTo: switchBtn.leadingAnchor, constant: -8),

            closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            closeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 18),
            closeBtn.heightAnchor.constraint(equalToConstant: 18),

            swapBtn.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -4),
            swapBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            swapBtn.widthAnchor.constraint(equalToConstant: 20),
            swapBtn.heightAnchor.constraint(equalToConstant: 18),

            switchBtn.trailingAnchor.constraint(equalTo: swapBtn.leadingAnchor, constant: -6),
            switchBtn.centerYAnchor.constraint(equalTo: centerYAnchor),

            bottomHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomHairline.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, pageNumber: Int, totalPages: Int, isSameBook: Bool) {
        titleLabel.stringValue = isSameBook ? "\(title) (2nd View)" : title
        pageLabel.stringValue = totalPages > 0 ? "P.\(pageNumber)/\(totalPages)" : ""
    }

    @objc private func switchClicked() {
        onRequestSwitchMenu?(switchBtn)
    }

    @objc private func swapClicked() {
        onSwap?()
    }

    @objc private func closeClicked() {
        onClose?()
    }
}

/// Crisp 1px opaque vertical divider inside a 6pt hit target. Drag to resize (`0.28...0.72`),
/// double-click to reset to `0.50`. Zero blur, zero shadow.
final class MacSplitDividerView: NSView {
    private let hairline = NSView()
    var onDragRatio: ((Double) -> Void)?
    var onDoubleClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        hairline.translatesAutoresizingMaskIntoConstraints = false
        hairline.wantsLayer = true
        hairline.layer?.backgroundColor = DesignTokens.nsHairline.cgColor
        addSubview(hairline)

        NSLayoutConstraint.activate([
            hairline.centerXAnchor.constraint(equalTo: centerXAnchor),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 1)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let parent = superview else { return }
        let pt = parent.convert(event.locationInWindow, from: nil)
        let ratio = SplitViewMath.ratioForDividerX(Double(pt.x), totalWidth: Double(parent.bounds.width))
        onDragRatio?(ratio)
    }
}

/// Lightweight read/study delegate proxy for the secondary Split View `MacZeroScrollCanvasView`.
/// Supports scrolling, zoom, text selection/highlight, clickable checkboxes, Study Tape peek/cover,
/// and Deep Link jumps without touching primary editor state.
@MainActor
final class MacSecondarySplitCanvasDelegateProxy: MacZeroScrollCanvasDelegate {
    var sessionProvider: (() -> MacTabSession?)?
    var onPageChanged: ((Int) -> Void)?
    var onHighlight: ((PDFSelection, Int, String?) -> Void)?
    var onSingleClickRead: ((CGPoint, Int, MacPageOverlayView) -> Bool)?
    var onRequestSwap: (() -> Void)?

    private var activeDoc: InkDocument? { sessionProvider?()?.inkDoc }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, hasAnnotationsForPageKey key: String) -> Bool {
        guard let doc = activeDoc else { return false }
        if let s = doc.pages[key], !s.isEmpty { return true }
        if let t = doc.texts[key], !t.isEmpty { return true }
        if let tp = doc.tapes[key], !tp.isEmpty { return true }
        if let im = doc.images[key], !im.isEmpty { return true }
        if let ln = doc.links[key], !ln.isEmpty { return true }
        return false
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, strokesForPageKey key: String) -> [InkStroke] {
        guard let doc = activeDoc else { return [] }
        return StudyToolsEngine.visibleStrokes(forPageKey: key, in: doc)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, textBoxesForPageKey key: String) -> [InkTextBox] {
        guard let doc = activeDoc else { return [] }
        return StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: doc)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, tapesForPageKey key: String) -> [StudyTapeItem] {
        activeDoc?.tapes[key] ?? []
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, imagesForPageKey key: String) -> [InkImageItem] {
        guard let doc = activeDoc else { return [] }
        return StudyToolsEngine.visibleImages(forPageKey: key, in: doc)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, linksForPageKey key: String) -> [PageDeepLink] {
        activeDoc?.links[key] ?? []
    }

    func zeroCanvasPDFURL(_ view: MacZeroScrollCanvasView) -> URL? { sessionProvider?()?.pdfURL }
    func zeroCanvas(_ view: MacZeroScrollCanvasView, selectedImageIDForPageKey key: String) -> String? { nil }
    func zeroCanvasIsCroppingImage(_ view: MacZeroScrollCanvasView) -> Bool { false }
    func zeroCanvas(_ view: MacZeroScrollCanvasView, hiddenStrokeIDsForPageKey key: String) -> Set<String> { [] }
    func zeroCanvas(_ view: MacZeroScrollCanvasView, activeHiddenTextBoxIDForPageKey key: String) -> String? { nil }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didHighlightSelection selection: PDFSelection, pageIndex: Int, colorHexOverride: String?) {
        onHighlight?(selection, pageIndex, colorHexOverride)
    }

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestToolMode mode: MacToolMode) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestStepToolSize delta: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddNoteAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestNamePageAt pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddTapeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestRevealAllTapeAt pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestCoverAllTapeAt pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestToggleExtendedMarginAt pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestTogglePinAt pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPasteImageAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestAddLinkAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPinExcerptAt pagePoint: CGPoint, pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginImageInteractionAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool { false }
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragImageTo pagePoint: CGPoint, pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndImageDragOn pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginTapeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragTapeTo pagePoint: CGPoint, pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndTapeOn pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginLassoAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragLassoTo pagePoint: CGPoint, pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndLassoOn pageIndex: Int) {}

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didSingleClickInReadModeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool {
        onSingleClickRead?(pagePoint, pageIndex, overlay) ?? false
    }

    func zeroCanvasDidRequestToggleBookmark(_ view: MacZeroScrollCanvasView) {}
    func zeroCanvasDidRequestFitToWidth(_ view: MacZeroScrollCanvasView) { view.autoScales = true }
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginPenAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragPenTo pagePoint: CGPoint, pageIndex: Int, shiftHeld: Bool) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndPenOn pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginHighlightAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragHighlightTo pagePoint: CGPoint, pageIndex: Int, shiftHeld: Bool) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndHighlightOn pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didBeginEraseAt pagePoint: CGPoint, pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDragEraseTo pagePoint: CGPoint, pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEndEraseOn pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didEraseHighlightAt pagePoint: CGPoint, pageIndex: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didClickTextBoxAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) {}

    func zeroCanvas(_ view: MacZeroScrollCanvasView, didDoubleClickInReadModeAt pagePoint: CGPoint, pageIndex: Int, overlay: MacPageOverlayView) -> Bool {
        false
    }

    func zeroCanvasDidClickOutsideTextBox(_ view: MacZeroScrollCanvasView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didChangeCurrentPageIndex index: Int) { onPageChanged?(index) }
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didRequestPersistPageIndex index: Int) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, willUnmountOverlay overlay: MacPageOverlayView) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didChangeAutoHideChrome hidden: Bool) {}
    func zeroCanvas(_ view: MacZeroScrollCanvasView, canSwipeToTabDelta delta: Int) -> Bool { false }
    func zeroCanvas(_ view: MacZeroScrollCanvasView, didSwipeToTabDelta delta: Int) {}
}
