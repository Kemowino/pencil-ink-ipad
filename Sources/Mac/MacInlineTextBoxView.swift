import AppKit
import QuartzCore

/// Pure AppKit `NSTextView` subclass handling `Esc` / `Cmd+Return` commit,
/// `Cmd+B` bold toggle, and `Tab` / `Shift+Tab` 4-space indentation cleanly.
private final class MacCommitTextView: NSTextView {
    var onCommitShortcut: (() -> Void)?
    var onToggleBoldShortcut: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Escape (keyCode 53) or Cmd+Return (keyCode 36 / 76 with .command) commits the text box!
        if event.keyCode == 53 {
            onCommitShortcut?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76) && mods.contains(.command) {
            onCommitShortcut?()
            return
        }
        if mods == .command && event.charactersIgnoringModifiers?.lowercased() == "b" {
            onToggleBoldShortcut?()
            return
        }
        if mods == [.command, .shift] && event.charactersIgnoringModifiers?.lowercased() == "l" {
            let res = ChecklistNoteHelper.toggleChecklistPrefix(text: string, selectedRange: selectedRange())
            let fullRange = NSRange(location: 0, length: (string as NSString).length)
            insertText(res.newText, replacementRange: fullRange)
            setSelectedRange(res.newSelectedRange)
            return
        }
        if event.keyCode == 48 && !mods.contains(.command) && !mods.contains(.control) {
            if mods.contains(.shift) {
                let sel = selectedRange()
                let ns = string as NSString
                let lineRange = ns.lineRange(for: sel)
                let lineStr = ns.substring(with: lineRange)
                var removeCount = 0
                for ch in lineStr {
                    if ch == " " && removeCount < 4 { removeCount += 1 } else { break }
                }
                if removeCount > 0 {
                    let removeRange = NSRange(location: lineRange.location, length: removeCount)
                    insertText("", replacementRange: removeRange)
                    let maxLoc = (string as NSString).length
                    let newLoc = min(maxLoc, max(lineRange.location, sel.location - removeCount))
                    let newLen = max(0, min(sel.length, maxLoc - newLoc))
                    setSelectedRange(NSRange(location: newLoc, length: newLen))
                }
                return
            } else {
                insertText("    ", replacementRange: selectedRange())
                return
            }
        }
        super.keyDown(with: event)
    }
}

/// Top drag bar for moving an inline text box smoothly across the PDF page.
private final class MacTextBoxDragBar: NSView {
    var onDragBegan: ((NSPoint) -> Void)?
    var onDragMoved: ((NSPoint) -> Void)?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onDragBegan?(event.locationInWindow)
    }

    override func mouseDragged(with event: NSEvent) {
        onDragMoved?(event.locationInWindow)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

/// Right-edge circular resize handle for adjusting text box width cleanly.
private final class MacTextBoxResizeHandle: NSView {
    var onResizeBegan: ((NSPoint) -> Void)?
    var onResizeMoved: ((NSPoint) -> Void)?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onResizeBegan?(event.locationInWindow)
    }

    override func mouseDragged(with event: NSEvent) {
        onResizeMoved?(event.locationInWindow)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }
}

/// Pure AppKit inline Text Box editor mounted directly inside `MacPageOverlayView`.
/// Scales cleanly with `PDFView` zoom so live typing matches committed `.ink.json` text 1:1.
final class MacInlineTextBoxView: NSView, NSTextViewDelegate {
    let pageKey: String
    let isHobonichi: Bool
    weak var hostOverlay: MacPageOverlayView?
    var box: InkTextBox
    let originalBox: InkTextBox?

    var onChanged: ((InkTextBox) -> Void)?
    var onCommitRequested: (() -> Void)?
    var onBoldToggled: ((Bool) -> Void)?

    private let dragBar = MacTextBoxDragBar()
    private let gripPill = NSView()
    private let textView = MacCommitTextView()
    private let resizeHandle = MacTextBoxResizeHandle()
    private let borderLayer = CAShapeLayer()

    private let dragBarHeight: CGFloat = 16
    private let handleSize: CGFloat = 14
    private var dragStartWindowPt: NSPoint = .zero
    private var dragStartBoxOrigin: CGPoint = .zero
    private var resizeStartWindowPt: NSPoint = .zero
    private var resizeStartWidth: CGFloat = 220
    private var lastStyleKey: String = ""
    private var lastBorderSize: CGSize = .zero

    private static let noActions: [String: CAAction] = [
        "path": NSNull(),
        "bounds": NSNull(),
        "position": NSNull()
    ]

    override var isFlipped: Bool { true }

    init(pageKey: String, hostOverlay: MacPageOverlayView, box: InkTextBox, originalBox: InkTextBox?, isHobonichi: Bool = false) {
        self.pageKey = pageKey
        self.isHobonichi = isHobonichi
        self.hostOverlay = hostOverlay
        self.box = box
        self.originalBox = originalBox
        super.init(frame: .zero)
        setupUI()
        applyStylingAndLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func currentOverlayScale() -> CGFloat {
        guard let ov = hostOverlay, ov.slot.size.width > 1 else { return 1.0 }
        return max(0.25, ov.bounds.width / ov.slot.size.width)
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false

        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.strokeColor = NSColor.systemBlue.cgColor
        borderLayer.lineWidth = 1.4
        borderLayer.lineDashPattern = [5, 3]
        borderLayer.actions = Self.noActions
        layer?.addSublayer(borderLayer)

        dragBar.wantsLayer = true
        dragBar.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.18).cgColor
        dragBar.layer?.cornerRadius = 4
        dragBar.onDragBegan = { [weak self] winPt in
            guard let self else { return }
            self.dragStartWindowPt = winPt
            self.dragStartBoxOrigin = CGPoint(x: CGFloat(self.box.x), y: CGFloat(self.box.y))
        }
        dragBar.onDragMoved = { [weak self] winPt in
            guard let self, let ov = self.hostOverlay else { return }
            let sc = self.currentOverlayScale()
            let dx = (winPt.x - self.dragStartWindowPt.x) / sc
            // Window Y is bottom-up while flipped page Y is top-down
            let dy = -(winPt.y - self.dragStartWindowPt.y) / sc
            let nx = max(4, min(ov.slot.size.width - CGFloat(self.box.w) - 4, self.dragStartBoxOrigin.x + dx))
            let rawNY = max(4, min(ov.slot.size.height - 24, self.dragStartBoxOrigin.y + dy))
            let ny = TemplateLineGrid.snappedDragY(
                rawY: rawNY,
                referenceX: nx,
                slot: ov.slot,
                isHobonichi: self.isHobonichi,
                lineHeight: self.box.lineHeight
            )
            self.box.x = (Double(nx) * 100).rounded() / 100
            self.box.y = (Double(ny) * 100).rounded() / 100
            self.box.t = Int64(Date().timeIntervalSince1970 * 1000)
            self.repositionForOverlayBounds()
            self.onChanged?(self.box)
        }
        addSubview(dragBar)

        gripPill.wantsLayer = true
        gripPill.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.75).cgColor
        gripPill.layer?.cornerRadius = 1.5
        dragBar.addSubview(gripPill)

        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.drawsBackground = true
        textView.string = box.text
        textView.onCommitShortcut = { [weak self] in
            self?.onCommitRequested?()
        }
        textView.onToggleBoldShortcut = { [weak self] in
            guard let self else { return }
            let nextBold = !(self.box.bold == true)
            self.box.bold = nextBold
            self.box.t = Int64(Date().timeIntervalSince1970 * 1000)
            self.applyStylingAndLayout()
            self.onBoldToggled?(nextBold)
            self.onChanged?(self.box)
        }
        addSubview(textView)

        resizeHandle.wantsLayer = true
        resizeHandle.layer?.backgroundColor = NSColor.white.cgColor
        resizeHandle.layer?.borderColor = NSColor.systemBlue.cgColor
        resizeHandle.layer?.borderWidth = 2.0
        resizeHandle.layer?.cornerRadius = handleSize * 0.5
        resizeHandle.onResizeBegan = { [weak self] winPt in
            guard let self else { return }
            self.resizeStartWindowPt = winPt
            self.resizeStartWidth = CGFloat(self.box.w)
        }
        resizeHandle.onResizeMoved = { [weak self] winPt in
            guard let self, let ov = self.hostOverlay else { return }
            let sc = self.currentOverlayScale()
            let dx = (winPt.x - self.resizeStartWindowPt.x) / sc
            let maxAvail = max(84, ov.slot.size.width - CGFloat(self.box.x) - 6)
            let nw = max(72, min(maxAvail, self.resizeStartWidth + dx))
            self.box.w = (Double(nw) * 100).rounded() / 100
            self.box.t = Int64(Date().timeIntervalSince1970 * 1000)
            self.repositionForOverlayBounds()
            self.onChanged?(self.box)
        }
        addSubview(resizeHandle)
    }

    func focusEditor() {
        window?.makeFirstResponder(textView)
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))
    }

    func applyStylingAndLayout() {
        let sc = currentOverlayScale()
        let scaledSize = max(8, CGFloat(box.fontSize) * sc)
        let lhBucket = Int(((box.lineHeight ?? 0) * 10).rounded())
        let styleKey = "\(Int((scaledSize * 10).rounded()))|\(box.fontName ?? "sans")|\(box.bold == true ? 1 : 0)|\(box.color)|\(box.bgColor ?? "")|\(lhBucket)"
        if styleKey != lastStyleKey {
            lastStyleKey = styleKey
            let isBold = (box.bold == true)
            let font: NSFont
            switch box.fontName ?? "sans" {
            case "serif":
                font = NSFont(name: isBold ? "Georgia-Bold" : "Georgia", size: scaledSize)
                    ?? NSFont.systemFont(ofSize: scaledSize, weight: isBold ? .bold : .regular)
            case "mono":
                font = NSFont.monospacedSystemFont(ofSize: scaledSize, weight: isBold ? .bold : .regular)
            default:
                font = NSFont.systemFont(ofSize: scaledSize, weight: isBold ? .bold : .regular)
            }
            let textColor = NSColor.cached(hex: box.color)
            let para = box.resolvedParagraphStyle(scale: sc)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: para
            ]
            textView.font = font
            textView.textColor = textColor
            textView.defaultParagraphStyle = para
            textView.typingAttributes = attrs
            if let ts = textView.textStorage, ts.length > 0 {
                let sel = textView.selectedRange()
                ts.beginEditing()
                ts.addAttributes(attrs, range: NSRange(location: 0, length: ts.length))
                ts.endEditing()
                textView.setSelectedRange(sel)
            }
            textView.insertionPointColor = NSColor.systemBlue
            textView.textContainerInset = NSSize(width: TemplateLineGrid.padX * sc, height: TemplateLineGrid.padY * sc)
            let isLineSnappedClear = (box.lineHeight ?? 0) > 0 && (box.bgColor == nil || box.bgColor!.isEmpty)
            if isLineSnappedClear {
                textView.drawsBackground = false
                textView.backgroundColor = .clear
            } else if let bgHex = box.bgColor, !bgHex.isEmpty {
                textView.drawsBackground = true
                textView.backgroundColor = NSColor.cached(hex: bgHex).withAlphaComponent(0.90)
            } else {
                textView.drawsBackground = true
                textView.backgroundColor = NSColor.white.withAlphaComponent(0.92)
            }
        }
        repositionForOverlayBounds()
    }

    func repositionForOverlayBounds() {
        guard let ov = hostOverlay else { return }
        box.text = textView.string
        let measured = box.measuredRect()
        let viewRect = ov.pageRectToViewRect(measured)
        let sc = currentOverlayScale()

        let bodyW = max(72, viewRect.width)
        let bodyH = max(28, viewRect.height)
        let totalW = bodyW + handleSize * 0.5
        let totalH = bodyH + dragBarHeight

        frame = NSRect(
            x: viewRect.minX,
            y: viewRect.minY - dragBarHeight,
            width: totalW,
            height: totalH
        )
        dragBar.frame = NSRect(x: 0, y: 0, width: bodyW, height: dragBarHeight)
        gripPill.frame = NSRect(x: (bodyW - 28) * 0.5, y: (dragBarHeight - 3) * 0.5, width: 28, height: 3)
        textView.frame = NSRect(x: 0, y: dragBarHeight, width: bodyW, height: bodyH)
        textView.textContainer?.containerSize = NSSize(width: max(36, bodyW - 12 * sc), height: 10000)
        resizeHandle.frame = NSRect(
            x: bodyW - handleSize * 0.5,
            y: dragBarHeight + (bodyH - handleSize) * 0.5,
            width: handleSize,
            height: handleSize
        )
        let newBorderSize = CGSize(width: bodyW, height: totalH)
        if newBorderSize != lastBorderSize {
            lastBorderSize = newBorderSize
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            borderLayer.path = CGPath(
                roundedRect: CGRect(origin: .zero, size: newBorderSize),
                cornerWidth: 5,
                cornerHeight: 5,
                transform: nil
            )
            CATransaction.commit()
        }
    }

    func textDidChange(_ notification: Notification) {
        if (box.lineHeight ?? 0) > 0, let ts = textView.textStorage, ts.length > 0 {
            let para = box.resolvedParagraphStyle(scale: currentOverlayScale())
            ts.beginEditing()
            ts.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: ts.length))
            ts.endEditing()
        }
        box.text = textView.string
        box.t = Int64(Date().timeIntervalSince1970 * 1000)
        repositionForOverlayBounds()
        onChanged?(box)
    }
}
