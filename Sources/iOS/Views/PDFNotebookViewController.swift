import UIKit
import SwiftUI
import PDFKit
import QuartzCore
import Combine
import IOSurface

struct PDFOutlineEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let pageNumber: Int     // 1-based slot index
    let depth: Int
}

struct PDFSearchHit: Identifiable, Hashable {
    let id: String
    let pageNumber: Int     // 1-based slot index
    let snippet: String
}

/// Lightweight thread-safe cancellation token for overview thumbnails (zero DispatchWorkItem retain cycles!).
final class OverviewThumbToken {
    private let lock = NSLock()
    private var _cancelled = false

    var isCancelled: Bool {
        lock.lock()
        let v = _cancelled
        lock.unlock()
        return v
    }

    func cancel() {
        lock.lock()
        _cancelled = true
        lock.unlock()
    }
}

enum DrawingTool: String, CaseIterable, Identifiable {
    case pen
    case eraser
    case highlighter
    case hand
    case lasso
    case text
    case laser
    case tape

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hand: return "Scroll / Hand Mode"
        case .pen: return "Pen"
        case .eraser: return "Eraser"
        case .highlighter: return "Highlighter"
        case .lasso: return "Lasso Select"
        case .text: return "Text Box"
        case .laser: return "Laser Pointer"
        case .tape: return "Study Tape"
        }
    }

    var settingsIcon: String {
        switch self {
        case .hand: return "hand.raised"
        case .pen: return "pencil.tip"
        case .eraser: return "eraser"
        case .highlighter: return "highlighter"
        case .lasso: return "lasso"
        case .text: return "textbox"
        case .laser: return "scope"
        case .tape: return "rectangle.fill.on.rectangle.fill"
        }
    }
}

enum TextFontOption: String, CaseIterable, Identifiable {
    case sans = "sans"
    case serif = "serif"
    case mono = "mono"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sans: return "Sans"
        case .serif: return "Serif"
        case .mono: return "Mono"
        }
    }
}

enum PenStyleOption: String, CaseIterable, Identifiable {
    case ball = "ball"
    case fountain = "fountain"
    case brush = "brush"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ball: return "Ballpoint"
        case .fountain: return "Fountain"
        case .brush: return "Brush"
        }
    }
}

enum EraserModeOption: String, CaseIterable, Identifiable {
    case stroke = "stroke"
    case pixel = "pixel"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .stroke: return "Stroke"
        case .pixel: return "Pixel"
        }
    }
}

/// Ultra-minimal HUD observer: contains ONLY 3 rarely-changing booleans so scrolling across
/// 2,500 pages triggers ZERO SwiftUI `AG::Graph::UpdateStack::update()` evaluations!
extension Notification.Name {
    static let pencilInkOpenLinkedBook = Notification.Name("com.pencilink.openLinkedBook")
}

@MainActor
final class NotebookHUDState: ObservableObject {
    @Published var isCurrentPageBookmarked: Bool = false
    @Published var isOnHoboIndex: Bool = true
    @Published var isOnHoboNotes: Bool = false
    @Published var currentPageTitle: String = ""
    @Published var currentPageTag: String = ""
    @Published var pinnedPages: [(index: Int, key: String, title: String)] = []
    @Published var jumpBackPageNumber: Int? = nil
    @Published var hasSelectedImage: Bool = false
    @Published var isCroppingSelectedImage: Bool = false
    @Published var selectedImageHasCrop: Bool = false
    @Published var excerptImage: UIImage? = nil
    @Published var excerptPageIndex: Int? = nil
    /// Auto-hides top/side chrome while scrolling down in Hand / Scroll mode (flips at most once per direction change!).
    @Published var isScrollChromeHidden: Bool = false
}

@MainActor
final class NotebookToolState: ObservableObject {
    @Published var tool: DrawingTool = .pen

    // Rarely-changing boolean HUD observer (0 publications during normal PDF scrolling!)
    let hud = NotebookHUDState()

    // Direct UIKit HUD callbacks (2 µs UILabel update, ZERO SwiftUI AttributeGraph work!)
    var onHUDChanged: (() -> Void)?
    var onShowToast: ((String) -> Void)?

    // Low-frequency Per-Tab Toolbar State
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    @Published var hasLassoSelection: Bool = false
    @Published var lassoSelectedCount: Int = 0
    @Published var hasLassoClipboard: Bool = false
    @Published var hasActiveTextBox: Bool = false
    /// Stored without `@Published` so updating metadata on a 2,500-page PDF NEVER triggers SwiftUI diffing!
    var pageSlots: [PageSlot] = []
    @Published var layoutRevision: Int = 0
    @Published var bookmarkedKeys: Set<String> = [] {
        didSet { syncCurrentBookmarkFlag() }
    }
    @Published var removedPagesCount: Int = 0
    @Published var isHobonichi: Bool = false
    @Published var layersSnapshot: [AnnotationLayer] = []
    @Published var activeLayerID: String = StudyToolsEngine.defaultLayerID
    var previousTool: DrawingTool = .pen

    // Plain non-@Published high-frequency properties (updated directly in native UIKit!)
    var currentPage: Int = 1 {
        didSet {
            if currentPage != oldValue {
                syncCurrentBookmarkFlag()
                let isIdx = (currentPage == 1)
                if hud.isOnHoboIndex != isIdx { hud.isOnHoboIndex = isIdx }
                onHUDChanged?()
            }
        }
    }
    var totalPages: Int = 1 {
        didSet { if totalPages != oldValue { onHUDChanged?() } }
    }
    var saveStatus: String = "Saved"
    var currentSlotLabel: String = "" {
        didSet { if currentSlotLabel != oldValue { onHUDChanged?() } }
    }
    var isOnHoboNotes: Bool {
        get { hud.isOnHoboNotes }
        set { if hud.isOnHoboNotes != newValue { hud.isOnHoboNotes = newValue } }
    }
    var isWriting: Bool = false
    var isCurrentPageBookmarked: Bool {
        hud.isCurrentPageBookmarked
    }

    func syncCurrentBookmarkFlag() {
        let idx = currentPage - 1
        let marked = (idx >= 0 && idx < pageSlots.count) && bookmarkedKeys.contains(pageSlots[idx].key)
        if hud.isCurrentPageBookmarked != marked {
            hud.isCurrentPageBookmarked = marked
        }
    }

    // Shared Cross-File Palette Proxies (all tabs & future files share these seamlessly!)
    var palette: ToolPaletteStore { ToolPaletteStore.shared }

    var penStyle: PenStyleOption { get { palette.penStyle } set { palette.penStyle = newValue } }
    var penSmooth: Int { get { palette.penSmooth } set { palette.penSmooth = newValue } }
    var penColors: [String] { get { palette.penColors } set { palette.penColors = newValue } }
    var penColorIndex: Int { get { palette.penColorIndex } set { palette.penColorIndex = newValue } }
    var penSizes: [Double] { get { palette.penSizes } set { palette.penSizes = newValue } }
    var penSizeIndex: Int { get { palette.penSizeIndex } set { palette.penSizeIndex = newValue } }
    var holdToShape: Bool { get { palette.holdToShape } set { palette.holdToShape = newValue } }

    var hlColors: [String] { get { palette.hlColors } set { palette.hlColors = newValue } }
    var hlColorIndex: Int { get { palette.hlColorIndex } set { palette.hlColorIndex = newValue } }
    var hlSizes: [Double] { get { palette.hlSizes } set { palette.hlSizes = newValue } }
    var hlSizeIndex: Int { get { palette.hlSizeIndex } set { palette.hlSizeIndex = newValue } }
    var hlStraight: Bool { get { palette.hlStraight } set { palette.hlStraight = newValue } }

    var eraserMode: EraserModeOption { get { palette.eraserMode } set { palette.eraserMode = newValue } }
    var eraserSizes: [Double] { get { palette.eraserSizes } set { palette.eraserSizes = newValue } }
    var eraserSizeIndex: Int { get { palette.eraserSizeIndex } set { palette.eraserSizeIndex = newValue } }
    var eraseHlOnly: Bool { get { palette.eraseHlOnly } set { palette.eraseHlOnly = newValue } }

    var textColors: [String] { get { palette.textColors } set { palette.textColors = newValue } }
    var textColorIndex: Int { get { palette.textColorIndex } set { palette.textColorIndex = newValue } }
    var textSize: Double { get { palette.textSize } set { palette.textSize = newValue } }
    var textFont: TextFontOption { get { palette.textFont } set { palette.textFont = newValue } }
    var textBold: Bool { get { palette.textBold } set { palette.textBold = newValue } }
    var textBgHex: String { get { palette.textBgHex } set { palette.textBgHex = newValue } }

    var laserColorHex: String { palette.activeLaserColorHex }
    var laserTrail: Bool { get { palette.laserTrail } set { palette.laserTrail = newValue } }

    var activePenColorHex: String { palette.activePenColorHex }
    var activePenSize: Double { palette.activePenSize }
    var activeHlColorHex: String { palette.activeHlColorHex }
    var activeHlSize: Double { palette.activeHlSize }
    var activeEraserRadius: Double { palette.activeEraserRadius }
    var activeTextColorHex: String { palette.activeTextColorHex }

    init() {}

    func showToast(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onShowToast?(message)
        }
    }
}

private enum UndoAction {
    case strokes(pageKey: String, added: [InkStroke], removed: [InkStroke])
    case texts(pageKey: String, added: [InkTextBox], removed: [InkTextBox])
    case addBlank(blank: BlankPage, strokes: [InkStroke])
    case deleteBlank(blank: BlankPage, strokes: [InkStroke])
    case setRemoved(pdfN: Int, newRemoved: Bool)
    case tapes(pageKey: String, added: [StudyTapeItem], removed: [StudyTapeItem])
    case images(pageKey: String, added: [InkImageItem], removed: [InkImageItem])
    case links(pageKey: String, added: [PageDeepLink], removed: [PageDeepLink])
}


private final class DisplayLinkProxy: NSObject {
    weak var owner: PDFNotebookViewController?
    init(_ owner: PDFNotebookViewController) { self.owner = owner }
    @objc func tick() { owner?.onLaserTick() }
}

/// Custom UIScrollView that keeps `isScrollEnabled = true` permanently and cleanly
/// ignores finger pan/pinch ONLY while the stylus tip is actively writing.
private final class InkScrollView: UIScrollView {
    var isPencilWriting: (() -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer || gestureRecognizer === pinchGestureRecognizer {
            if isPencilWriting?() == true {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}


/// Hardware-keyboard-aware `UITextView` subclass supporting `Cmd+B` bold toggle,
/// `Tab` / `Shift+Tab` 4-space indentation, and `Esc` / `Cmd+Return` commit.
private final class LineSnappedUITextView: UITextView {
    var onCommitShortcut: (() -> Void)?
    var onToggleBoldShortcut: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        var cmds: [UIKeyCommand] = []
        let bold = UIKeyCommand(input: "b", modifierFlags: .command, action: #selector(handleBoldKey))
        bold.wantsPriorityOverSystemBehavior = true
        cmds.append(bold)

        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(handleTabKey))
        tab.wantsPriorityOverSystemBehavior = true
        cmds.append(tab)

        let shiftTab = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(handleShiftTabKey))
        shiftTab.wantsPriorityOverSystemBehavior = true
        cmds.append(shiftTab)

        let esc = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleCommitKey))
        esc.wantsPriorityOverSystemBehavior = true
        cmds.append(esc)

        let cmdEnter = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(handleCommitKey))
        cmdEnter.wantsPriorityOverSystemBehavior = true
        cmds.append(cmdEnter)

        let checklist = UIKeyCommand(input: "l", modifierFlags: [.command, .shift], action: #selector(handleChecklistToggleKey))
        checklist.wantsPriorityOverSystemBehavior = true
        cmds.append(checklist)

        return cmds + (super.keyCommands ?? [])
    }

    @objc private func handleBoldKey() {
        onToggleBoldShortcut?()
    }

    @objc private func handleChecklistToggleKey() {
        let curText = text ?? ""
        let res = ChecklistNoteHelper.toggleChecklistPrefix(text: curText, selectedRange: selectedRange)
        text = res.newText
        selectedRange = res.newSelectedRange
        delegate?.textViewDidChange?(self)
    }

    @objc private func handleCommitKey() {
        onCommitShortcut?()
    }

    @objc private func handleTabKey() {
        insertText("    ")
    }

    @objc private func handleShiftTabKey() {
        let sel = selectedRange
        let ns = (text ?? "") as NSString
        let lineRange = ns.lineRange(for: sel)
        let lineStr = ns.substring(with: lineRange)
        var removeCount = 0
        for ch in lineStr {
            if ch == " " && removeCount < 4 { removeCount += 1 } else { break }
        }
        guard removeCount > 0,
              let startPos = position(from: beginningOfDocument, offset: lineRange.location),
              let endPos = position(from: startPos, offset: removeCount),
              let rng = textRange(from: startPos, to: endPos) else { return }
        replace(rng, withText: "")
    }
}

/// Interactive Goodnotes-style inline text box editor hosted directly on `documentContainer`.
private final class InlineTextBoxEditorView: UIView, UITextViewDelegate {
    var pageKey: String
    var pageFrame: CGRect
    var slot: PageSlot?
    var isHobonichi: Bool
    var box: InkTextBox
    var originalBox: InkTextBox?

    var onChanged: ((InkTextBox) -> Void)?
    var onCommitRequested: (() -> Void)?
    var onBoldToggled: ((Bool) -> Void)?

    private let dragBar = UIView()
    private let gripPill = UIView()
    private let textView = LineSnappedUITextView()
    private let resizeHandle = UIView()
    private let borderLayer = CAShapeLayer()
    private let dragBarHeight: CGFloat = 18

    private var dragStartOrigin: CGPoint = .zero
    private var resizeStartWidth: CGFloat = 220

    init(pageKey: String, pageFrame: CGRect, slot: PageSlot?, isHobonichi: Bool, box: InkTextBox, originalBox: InkTextBox?) {
        self.pageKey = pageKey
        self.pageFrame = pageFrame
        self.slot = slot
        self.isHobonichi = isHobonichi
        self.box = box
        self.originalBox = originalBox
        super.init(frame: .zero)
        setupUI()
        applyStyling()
        updateFrameFromBox()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        backgroundColor = .clear
        clipsToBounds = false

        borderLayer.fillColor = UIColor.clear.cgColor
        borderLayer.strokeColor = UIColor.systemBlue.cgColor
        borderLayer.lineWidth = 1.4
        borderLayer.lineDashPattern = [5, 3]
        layer.addSublayer(borderLayer)

        // Top drag bar to reposition text box smoothly
        dragBar.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.16)
        dragBar.layer.cornerRadius = 5
        dragBar.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        dragBar.isUserInteractionEnabled = true
        addSubview(dragBar)

        gripPill.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.7)
        gripPill.layer.cornerRadius = 1.5
        dragBar.addSubview(gripPill)

        let dragPan = UIPanGestureRecognizer(target: self, action: #selector(handleDragPan(_:)))
        dragPan.maximumNumberOfTouches = 1
        dragBar.addGestureRecognizer(dragPan)

        // Live UITextView
        textView.delegate = self
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.textContainerInset = UIEdgeInsets(
            top: TemplateLineGrid.padY,
            left: TemplateLineGrid.padX,
            bottom: TemplateLineGrid.padY,
            right: TemplateLineGrid.padX
        )
        textView.textContainer.lineFragmentPadding = 0
        textView.autocorrectionType = .default
        textView.spellCheckingType = .default
        textView.text = box.text
        textView.onCommitShortcut = { [weak self] in
            self?.onCommitRequested?()
        }
        textView.onToggleBoldShortcut = { [weak self] in
            guard let self else { return }
            let nextBold = !(self.box.bold == true)
            self.box.bold = nextBold
            self.box.t = Int64(Date().timeIntervalSince1970 * 1000)
            self.applyStyling()
            self.onBoldToggled?(nextBold)
            self.onChanged?(self.box)
        }
        addSubview(textView)

        // Right-edge circular resize handle
        resizeHandle.backgroundColor = .white
        resizeHandle.layer.borderColor = UIColor.systemBlue.cgColor
        resizeHandle.layer.borderWidth = 2.0
        resizeHandle.layer.cornerRadius = 8
        resizeHandle.isUserInteractionEnabled = true
        addSubview(resizeHandle)

        let resizePan = UIPanGestureRecognizer(target: self, action: #selector(handleResizePan(_:)))
        resizePan.maximumNumberOfTouches = 1
        resizeHandle.addGestureRecognizer(resizePan)
    }

    func focusTextView() {
        textView.becomeFirstResponder()
    }

    func applyStyling() {
        let font = box.resolvedUIFont()
        let textColor = UIColor.cached(hex: box.color)
        let para = box.resolvedParagraphStyle(scale: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: para
        ]
        textView.font = font
        textView.textColor = textColor
        textView.typingAttributes = attrs
        if let raw = textView.text, !raw.isEmpty {
            let sel = textView.selectedRange
            textView.attributedText = NSAttributedString(string: raw, attributes: attrs)
            let maxLen = (textView.text ?? "").utf16.count
            textView.selectedRange = NSRange(location: min(sel.location, maxLen), length: min(sel.length, max(0, maxLen - min(sel.location, maxLen))))
        }
        textView.tintColor = UIColor.systemBlue
        let isLineSnappedClear = (box.lineHeight ?? 0) > 0 && (box.bgColor == nil || box.bgColor!.isEmpty)
        if isLineSnappedClear {
            textView.backgroundColor = .clear
            textView.layer.cornerRadius = 5
        } else if let bgHex = box.bgColor, !bgHex.isEmpty {
            textView.backgroundColor = UIColor.cached(hex: bgHex).withAlphaComponent(0.88)
            textView.layer.cornerRadius = 5
        } else {
            textView.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.04)
            textView.layer.cornerRadius = 5
        }
        updateFrameFromBox()
    }

    func updateFrameFromBox() {
        box.text = textView.text ?? ""
        let measured = box.measuredRect()
        let totalW = max(72, measured.width)
        let bodyH = max(32, measured.height)
        frame = CGRect(
            x: pageFrame.minX + CGFloat(box.x),
            y: pageFrame.minY + CGFloat(box.y) - dragBarHeight,
            width: totalW,
            height: bodyH + dragBarHeight
        )
        dragBar.frame = CGRect(x: 0, y: 0, width: totalW, height: dragBarHeight)
        gripPill.frame = CGRect(x: (totalW - 28) * 0.5, y: (dragBarHeight - 3) * 0.5, width: 28, height: 3)
        textView.frame = CGRect(x: 0, y: dragBarHeight, width: totalW, height: bodyH)
        resizeHandle.frame = CGRect(x: totalW - 8, y: dragBarHeight + (bodyH - 16) * 0.5, width: 16, height: 16)
        borderLayer.path = UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: totalW, height: bodyH + dragBarHeight), cornerRadius: 5).cgPath
    }

    func textViewDidChange(_ textView: UITextView) {
        if (box.lineHeight ?? 0) > 0, textView.textStorage.length > 0 {
            let para = box.resolvedParagraphStyle(scale: 1.0)
            let sel = textView.selectedRange
            textView.textStorage.beginEditing()
            textView.textStorage.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: textView.textStorage.length))
            textView.textStorage.endEditing()
            textView.selectedRange = sel
        }
        box.text = textView.text ?? ""
        box.t = Int64(Date().timeIntervalSince1970 * 1000)
        updateFrameFromBox()
        onChanged?(box)
    }

    @objc private func handleDragPan(_ gr: UIPanGestureRecognizer) {
        guard let parent = superview else { return }
        switch gr.state {
        case .began:
            dragStartOrigin = CGPoint(x: CGFloat(box.x), y: CGFloat(box.y))
        case .changed:
            let tr = gr.translation(in: parent)
            let nx = max(4, min(pageFrame.width - CGFloat(box.w) - 4, dragStartOrigin.x + tr.x))
            let rawNY = max(4, min(pageFrame.height - 28, dragStartOrigin.y + tr.y))
            let ny: CGFloat
            if let s = slot {
                ny = TemplateLineGrid.snappedDragY(
                    rawY: rawNY,
                    referenceX: nx,
                    slot: s,
                    isHobonichi: isHobonichi,
                    lineHeight: box.lineHeight
                )
            } else {
                ny = rawNY
            }
            box.x = (Double(nx) * 100).rounded() / 100
            box.y = (Double(ny) * 100).rounded() / 100
            box.t = Int64(Date().timeIntervalSince1970 * 1000)
            updateFrameFromBox()
            onChanged?(box)
        default:
            break
        }
    }

    @objc private func handleResizePan(_ gr: UIPanGestureRecognizer) {
        guard let parent = superview else { return }
        switch gr.state {
        case .began:
            resizeStartWidth = CGFloat(box.w)
        case .changed:
            let tr = gr.translation(in: parent)
            let maxAvail = max(90, pageFrame.width - CGFloat(box.x) - 6)
            let nw = max(76, min(maxAvail, resizeStartWidth + tr.x))
            box.w = (Double(nw) * 100).rounded() / 100
            box.t = Int64(Date().timeIntervalSince1970 * 1000)
            updateFrameFromBox()
            onChanged?(box)
        default:
            break
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Allow tapping/dragging the protruding right-edge resize handle cleanly
        if resizeHandle.frame.insetBy(dx: -10, dy: -10).contains(point) {
            return resizeHandle
        }
        return super.hitTest(point, with: event)
    }
}

final class PDFNotebookViewController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let pdfURL: URL
    let relativePath: String
    let toolState: NotebookToolState
    let syncManager: DriveSyncManager?

    /// Heavy PDFKit document is loaded LAZILY only when Outline (TOC) or Text Search is used!
    private var lazyPDFDoc: PDFDocument?
    private var pdfPageSizes: [CGSize] = []
    private var inkDoc: InkDocument
    private var pageSlots: [PageSlot] = []
    private var slotIndexByKey: [String: Int] = [:]
    private var mountedPageViews: [String: PageCanvasView] = [:]
    /// Recycling pool for PDF `PageCanvasView`s — eliminates UIView/CALayer churn during 2,500-page scrolling!
    private var reusablePagePool: [PageCanvasView] = []
    private var pageFrames: [CGRect] = []
    /// Stable fingerprint `(path, size, mtime)` for Two-Tier LZ4 RAM + Persistent SSD PageRasterCache!
    private var docFingerprint: String = ""

    // Native pure-UIKit floating Page Pill & Toast Banner (0% SwiftUI AttributeGraph CPU while scrolling!)
    private let pagePillButton = UIButton(type: .system)
    private let toastPillLabel = UILabel()
    private var toastHideWorkItem: DispatchWorkItem?
    private var lastPillText: String = ""
    private var lastPillDark: Bool? = nil

    private let scrollView = InkScrollView()
    private let documentContainer = UIView()
    private let pencilRecognizer = PencilDrawingGestureRecognizer()

    /// Race-to-Sleep serial queue for strictly visible pages (recycles `renderQueueCGDoc` every 50 cold decodes!).
    private let renderQueue = DispatchQueue(label: "com.pencilink.pdfrender", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var renderQueueCGDoc: CGPDFDocument?
    private var coldDecodeCount: Int = 0
    private let coldDecodeRecycleInterval: Int = 50

    /// Dedicated `.background` QoS queue for offscreen lookahead prefetch — pins prefetch strictly to Apple Silicon E-cores (~1/5th power)!
    private let prefetchQueue = DispatchQueue(label: "com.pencilink.pdfprefetch", qos: .background, autoreleaseFrequency: .workItem)
    private var prefetchQueueCGDoc: CGPDFDocument?
    private var prefetchColdDecodeCount: Int = 0

    /// Dedicated `.utility` queue for PageOverviewSheet thumbnails (zero contention with active reading!).
    private let overviewThumbQueue = DispatchQueue(label: "com.pencilink.overviewthumbs", qos: .background, autoreleaseFrequency: .workItem)
    /// Dedicated queue for full-text PDF search so searching a 2,000-page textbook NEVER stalls page rendering!
    private let searchQueue = DispatchQueue(label: "com.pencilink.pdfsearch", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var overviewThumbCGDoc: CGPDFDocument?
    private var overviewThumbColdCount: Int = 0
    private let overviewGenLock = NSLock()
    private var overviewThumbGeneration: Int = 0

    private var renderingKeys = Set<String>()
    private var zoomDetailRenderingKeys = Set<String>()
    private var layoutGeneration: Int = 0
    private let renderWindowLock = NSLock()
    private var activeRenderWindow: Range<Int> = 0..<0
    private var activeLayoutGenSnapshot: Int = 0
    private var isInitialInkLoaded: Bool = false
    private var pendingSaveAfterInitialLoad: Bool = false
    private var pendingSavedPageRestore: Int? = nil
    private var textTapRecognizer: UITapGestureRecognizer?
    private var handDoubleTapRecognizer: UITapGestureRecognizer?
    private var handSingleTapRecognizer: UITapGestureRecognizer?
    private var scrollChrome = ScrollChromeHysteresis(hideThreshold: 44.0, showThreshold: 26.0, topRevealZone: 28.0, bottomBounceGuard: 12.0)
    private var topChromeInset: CGFloat = 0
    var onScrollChromeHiddenChanged: ((Bool) -> Void)?
    var onRequestReturnToLibrary: (() -> Void)?
    private var leftEdgeBackRecognizer: UIScreenEdgePanGestureRecognizer?
    private var twoFingerTapRecognizer: UITapGestureRecognizer?
    private var threeFingerTapRecognizer: UITapGestureRecognizer?
    private var isRebuildingPages: Bool = false
    private var isSnappingZoom: Bool = false
    private var zoomSettleWorkItem: DispatchWorkItem?
    private var scrollSettleTimer: DispatchSourceTimer?
    private var scrollSettleScheduled: Bool = false
    private var pagePersistWorkItem: DispatchWorkItem?
    private var lastScrollSampleTime: CFTimeInterval = 0
    private var lastScrollOffsetY: CGFloat = 0
    private var lastProcessedScrollY: CGFloat = -99999
    private var scrollVelocityPtsPerSec: CGFloat = 0
    private var deferredDueToVelocity: Bool = false
    private var lastHUDPagePublishTime: CFTimeInterval = 0
    private var pendingHUDPage: Int = 1
    private var lastMountedKeepRange: Range<Int> = 0..<0
    private var lastRenderedVisRange: Range<Int> = 0..<0
    private var cachedDisplayScale: CGFloat = 2.0
    private var currentRenderQuality: PDFRenderQuality = AppSettings.shared.pdfRenderQuality
    private var baseFitScale: CGFloat = 1.0
    private var didInitialLayout = false
    private var lastLayoutWidth: CGFloat = 0

    // Active stroke state
    private var activePageView: PageCanvasView?
    private var activePoints: [InkPoint] = []
    private var activeSmoother: OneEuroSmoother?
    private var activeStartPoint: CGPoint?
    private var activeStrokeStartTime: CFTimeInterval = 0
    private var activeLastRawPoint: InkPoint?
    private var activeVelPressure: CGFloat = 0.55
    private var lastPencilUpTime: CFTimeInterval = 0

    // Hold-to-Shape state
    private var holdAnchor: CGPoint?
    private var holdTimer: DispatchWorkItem?
    private var snappedShape: DetectedShape?
    private var rawPointsBeforeSnap: [InkPoint]?
    private var shapeSnapTipPoint: CGPoint?

    // Active Eraser state
    private var activeErasePageKey: String?
    private var activeEraseOriginals: [InkStroke] = []
    private var activeErasePieces: [String: InkStroke] = [:]
    private var activeEraseLastPoint: CGPoint?

    // Lasso state
    private var lassoSelection: LassoSelection?
    private var lassoClipboard: LassoClipboard?

    // Active Inline Text Box Editor
    private var activeTextEditor: InlineTextBoxEditorView?

    // Laser Pointer state
    private var laserPageView: PageCanvasView?
    private var laserPoints: [LaserPoint] = []
    private var laserDown = false
    private var activeTapeStartPt: CGPoint? = nil
    private var activeTapeCurrentPt: CGPoint? = nil
    private weak var activeTapePV: PageCanvasView? = nil
    private var jumpBackStack = JumpBackStack()
    private var selectedImageID: String? = nil
    private var selectedImagePageKey: String? = nil
    private var isCroppingImage: Bool = false
    private var imageDragMode: String? = nil
    private var imageDragStartPt: CGPoint = .zero
    private var imageDragOriginal: InkImageItem? = nil
    private lazy var imageDragRecognizer: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleImageDragPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.delegate = self
        return pan
    }()
    private var laserDisplayLink: CADisplayLink?

    // Undo / Redo + debounced save + live Drive poll
    private var undoStack: [UndoAction] = []
    private var redoStack: [UndoAction] = []
    private var saveWorkItem: DispatchWorkItem?
    private var compactWorkItem: DispatchWorkItem?
    private var walBaselineDoc: InkDocument?
    private var hasUncompactedWAL: Bool = false
    private let saveQueue = DispatchQueue(label: "com.pencilink.ios.save", qos: .utility)
    private var inFlightSaveCount = 0
    private var isDirty = false
    private var idleCheckTimer: DispatchSourceTimer?
    private var lastBackgroundedAt: Date?
    private var lastDriveSyncCheckAt: Date?
    private var pendingRemoteDoc: InkDocument?
    private var foregroundObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var resignActiveObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var memoryWarningObserver: NSObjectProtocol?
    private var settingsCancellables = Set<AnyCancellable>()
    fileprivate var isTabActive: Bool = true
    private var currentReadingMode: PDFReadingMode = .original
    private var isHoboDoc: Bool = false
    private var lastHoboPlannerKey: String? = nil

    private var lastPageStorageKey: String {
        "pencilink.lastpage." + pdfURL.lastPathComponent
    }

    init(
        pdfURL: URL,
        relativePath: String,
        toolState: NotebookToolState,
        syncManager: DriveSyncManager?,
        isActive: Bool = true
    ) {
        self.pdfURL = pdfURL
        self.relativePath = relativePath
        self.toolState = toolState
        self.syncManager = syncManager
        self.isTabActive = isActive
        self.inkDoc = InkDocument.empty(name: relativePath)
        self.docFingerprint = PageRasterCache.documentFingerprint(for: pdfURL)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopLaserLoop()
        compactWorkItem?.cancel()
        compactWorkItem = nil
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        zoomSettleWorkItem?.cancel()
        scrollSettleTimer?.cancel()
        scrollSettleTimer = nil
        pagePersistWorkItem?.cancel()
        toastHideWorkItem?.cancel()
        if let obs = foregroundObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = activeObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = resignActiveObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = backgroundObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = memoryWarningObserver { NotificationCenter.default.removeObserver(obs) }
    }

    private func resolvedCanvasBackdropColor() -> UIColor {
        DesignTokens.uiCanvasBackdrop.resolvedColor(with: traitCollection)
    }

    private func applyOpaqueCanvasBackdrop() {
        let bg = resolvedCanvasBackdropColor()
        view.backgroundColor = bg
        scrollView.backgroundColor = bg
        // Keep documentContainer clear with no backing store so CoreAnimation doesn't fill a 1.7M-pt redundant layer!
        documentContainer.backgroundColor = nil
        applyNativeHUDTheme()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyOpaqueCanvasBackdrop()
        currentReadingMode = AppSettings.shared.pdfReadingMode
        setupScrollView()
        setupNativeFloatingHUD()
        setupTapUndoGestures()
        scrollView.addGestureRecognizer(imageDragRecognizer)
        scrollView.panGestureRecognizer.require(toFail: imageDragRecognizer)
        setupPencilInteraction()
        bindAppSettings()
        loadPDF()
        loadInitialInkDocumentAsync()

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleReturnedToApp()
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleReturnedToApp()
        }
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.lastBackgroundedAt = Date()
            self.idleCheckTimer?.cancel()
            self.idleCheckTimer = nil
            // Flush any finished work when leaving the app without interrupting open text mid-typing
            if self.isDirty && self.activeTextEditor == nil {
                self.saveNow(flushDriveImmediately: true)
            }
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleEnteredBackground()
        }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.evictOffscreenBitmaps(keepOnlyVisible: true)
        }
    }

    private func setupPencilInteraction() {
        let interaction = UIPencilInteraction()
        interaction.delegate = self
        view.addInteraction(interaction)
    }



    // MARK: - Mac & iPad Hardware Keyboard Shortcuts

    override var canBecomeFirstResponder: Bool { true }

    private static func containsTextInputFirstResponder(in root: UIView) -> Bool {
        if (root is UITextView || root is UITextField) && root.isFirstResponder {
            return true
        }
        for sub in root.subviews {
            if containsTextInputFirstResponder(in: sub) { return true }
        }
        return false
    }

    private func isTextInputFirstResponder() -> Bool {
        if activeTextEditor != nil { return true }
        if presentedViewController != nil { return true }
        guard let win = viewIfLoaded?.window else { return false }
        return Self.containsTextInputFirstResponder(in: win)
    }

    override var keyCommands: [UIKeyCommand]? {
        if isTextInputFirstResponder() {
            return [
                UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(kbEscape)),
                UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(kbEscape))
            ]
        }

        let scrollDown = UIKeyCommand(input: " ", modifierFlags: [], action: #selector(kbScrollPageDown))
        scrollDown.wantsPriorityOverSystemBehavior = true
        let scrollUp = UIKeyCommand(input: " ", modifierFlags: .shift, action: #selector(kbScrollPageUp))
        scrollUp.wantsPriorityOverSystemBehavior = true
        let pageDown = UIKeyCommand(input: UIKeyCommand.inputPageDown, modifierFlags: [], action: #selector(kbScrollPageDown))
        pageDown.wantsPriorityOverSystemBehavior = true
        let pageUp = UIKeyCommand(input: UIKeyCommand.inputPageUp, modifierFlags: [], action: #selector(kbScrollPageUp))
        pageUp.wantsPriorityOverSystemBehavior = true
        let arrowDown = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(kbScrollLineDown))
        arrowDown.wantsPriorityOverSystemBehavior = true
        let arrowUp = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(kbScrollLineUp))
        arrowUp.wantsPriorityOverSystemBehavior = true

        return [
            UIKeyCommand(input: "z", modifierFlags: .command, action: #selector(kbUndo)),
            UIKeyCommand(input: "z", modifierFlags: [.command, .shift], action: #selector(kbRedo)),
            UIKeyCommand(input: "=", modifierFlags: .command, action: #selector(kbZoomIn)),
            UIKeyCommand(input: "+", modifierFlags: .command, action: #selector(kbZoomIn)),
            UIKeyCommand(input: "-", modifierFlags: .command, action: #selector(kbZoomOut)),
            UIKeyCommand(input: "0", modifierFlags: .command, action: #selector(kbResetZoom)),
            UIKeyCommand(input: "d", modifierFlags: .command, action: #selector(kbToggleBookmark)),
            UIKeyCommand(input: "v", modifierFlags: .command, action: #selector(kbPasteImage)),
            UIKeyCommand(input: "[", modifierFlags: .command, action: #selector(kbJumpBack)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(kbEscape)),
            UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(kbEscape)),
            // Single-key tool switches (strictly disabled while editing text)
            UIKeyCommand(input: "1", modifierFlags: [], action: #selector(kbToolHand)),
            UIKeyCommand(input: "r", modifierFlags: [], action: #selector(kbToolHand)),
            UIKeyCommand(input: "2", modifierFlags: [], action: #selector(kbToolPen)),
            UIKeyCommand(input: "p", modifierFlags: [], action: #selector(kbToolPen)),
            UIKeyCommand(input: "3", modifierFlags: [], action: #selector(kbToolHighlighter)),
            UIKeyCommand(input: "h", modifierFlags: [], action: #selector(kbToolHighlighter)),
            UIKeyCommand(input: "4", modifierFlags: [], action: #selector(kbToolEraser)),
            UIKeyCommand(input: "e", modifierFlags: [], action: #selector(kbToolEraser)),
            UIKeyCommand(input: "5", modifierFlags: [], action: #selector(kbToolText)),
            UIKeyCommand(input: "t", modifierFlags: [], action: #selector(kbToolText)),
            UIKeyCommand(input: "6", modifierFlags: [], action: #selector(kbToolLaser)),
            UIKeyCommand(input: "l", modifierFlags: [], action: #selector(kbToolLaser)),
            // Size stepping
            UIKeyCommand(input: "[", modifierFlags: [], action: #selector(kbSizeDown)),
            UIKeyCommand(input: "]", modifierFlags: [], action: #selector(kbSizeUp)),
            // Keyboard scrolling
            scrollDown, scrollUp, pageDown, pageUp, arrowDown, arrowUp
        ]
    }

    @objc private func kbUndo() {
        guard !isTextInputFirstResponder() else { return }
        performUndo()
    }

    @objc private func kbPasteImage() {
        guard !isTextInputFirstResponder() else { return }
        pasteImageFromClipboard()
    }

    @objc private func kbJumpBack() {
        guard !isTextInputFirstResponder() else { return }
        _ = jumpBackIfPossible()
    }

    @objc private func kbRedo() {
        guard !isTextInputFirstResponder() else { return }
        performRedo()
    }

    @objc private func kbZoomIn() {
        let next = min(scrollView.maximumZoomScale, scrollView.zoomScale * 1.25)
        scrollView.setZoomScale(next, animated: true)
    }

    @objc private func kbZoomOut() {
        let next = max(scrollView.minimumZoomScale, scrollView.zoomScale / 1.25)
        scrollView.setZoomScale(next, animated: true)
    }

    @objc private func kbResetZoom() {
        resetZoom()
    }

    @objc private func kbToggleBookmark() {
        guard !isTextInputFirstResponder() else { return }
        toggleBookmarkForCurrentPage()
    }

    @objc private func kbToolHand() { guard !isTextInputFirstResponder() else { return }; selectToolFromShortcut(.hand) }
    @objc private func kbToolPen() { guard !isTextInputFirstResponder() else { return }; selectToolFromShortcut(.pen) }
    @objc private func kbToolHighlighter() { guard !isTextInputFirstResponder() else { return }; selectToolFromShortcut(.highlighter) }
    @objc private func kbToolEraser() { guard !isTextInputFirstResponder() else { return }; selectToolFromShortcut(.eraser) }
    @objc private func kbToolText() { guard !isTextInputFirstResponder() else { return }; selectToolFromShortcut(.text) }
    @objc private func kbToolLaser() { guard !isTextInputFirstResponder() else { return }; selectToolFromShortcut(.laser) }

    @objc private func kbSizeDown() {
        guard !isTextInputFirstResponder() else { return }
        stepActiveToolSize(delta: -1)
    }

    @objc private func kbSizeUp() {
        guard !isTextInputFirstResponder() else { return }
        stepActiveToolSize(delta: 1)
    }

    @objc private func kbScrollPageDown() {
        guard !isTextInputFirstResponder() else { return }
        scrollBy(dy: max(180, scrollView.bounds.height * 0.85))
    }

    @objc private func kbScrollPageUp() {
        guard !isTextInputFirstResponder() else { return }
        scrollBy(dy: -max(180, scrollView.bounds.height * 0.85))
    }

    @objc private func kbScrollLineDown() {
        guard !isTextInputFirstResponder() else { return }
        scrollBy(dy: 120)
    }

    @objc private func kbScrollLineUp() {
        guard !isTextInputFirstResponder() else { return }
        scrollBy(dy: -120)
    }

    func selectToolFromShortcut(_ newTool: DrawingTool) {
        toolState.tool = newTool
        onToolChanged(to: newTool)
        let label: String
        switch newTool {
        case .hand: label = "Read / Hand"
        case .pen: label = "Pen"
        case .highlighter: label = "Highlighter"
        case .eraser: label = "Eraser"
        case .text: label = "Text"
        case .laser: label = "Laser"
        case .lasso: label = "Lasso"
        case .tape: label = "Study Tape"
        }
        toolState.showToast(label)
    }

    func stepActiveToolSize(delta: Int) {
        guard delta != 0 else { return }
        switch toolState.tool {
        case .pen:
            guard !toolState.penSizes.isEmpty else { return }
            let next = max(0, min(toolState.penSizes.count - 1, toolState.penSizeIndex + delta))
            guard next != toolState.penSizeIndex else { return }
            toolState.penSizeIndex = next
            toolState.showToast(String(format: "Pen %.1f pt", toolState.penSizes[next]))
        case .highlighter:
            guard !toolState.hlSizes.isEmpty else { return }
            let next = max(0, min(toolState.hlSizes.count - 1, toolState.hlSizeIndex + delta))
            guard next != toolState.hlSizeIndex else { return }
            toolState.hlSizeIndex = next
            toolState.showToast(String(format: "Highlighter %.0f pt", toolState.hlSizes[next]))
        case .eraser:
            guard !toolState.eraserSizes.isEmpty else { return }
            let next = max(0, min(toolState.eraserSizes.count - 1, toolState.eraserSizeIndex + delta))
            guard next != toolState.eraserSizeIndex else { return }
            toolState.eraserSizeIndex = next
            toolState.showToast(String(format: "Eraser %.0f pt", toolState.eraserSizes[next]))
        case .text:
            let next = max(10.0, min(64.0, toolState.textSize + Double(delta * 2)))
            guard next != toolState.textSize else { return }
            toolState.textSize = next
            toolState.showToast("Text \(Int(next)) pt")
        default:
            break
        }
    }

    private func scrollBy(dy: CGFloat) {
        let minY = -scrollView.contentInset.top
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        let targetY = max(minY, min(maxY, scrollView.contentOffset.y + dy))
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: targetY), animated: true)
    }

    @objc private func kbEscape() {
        if activeTextEditor != nil {
            commitActiveTextBox()
        } else if lassoSelection != nil {
            clearLassoSelection(commitFirst: true)
        }
    }

    private func bindAppSettings() {
        let settings = AppSettings.shared
        pencilRecognizer.pencilOnly = !settings.drawWithFinger

        settings.$drawWithFinger
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] allowFinger in
                self?.pencilRecognizer.pencilOnly = !allowFinger
            }
            .store(in: &settingsCancellables)

        settings.$pdfReadingMode
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newMode in
                self?.applyReadingMode(newMode)
            }
            .store(in: &settingsCancellables)

        settings.$pdfRenderQuality
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newQuality in
                self?.applyRenderQuality(newQuality)
            }
            .store(in: &settingsCancellables)

        settings.$autoHideToolbarInScrollMode
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                if !enabled {
                    self?.setScrollChromeHidden(false)
                }
            }
            .store(in: &settingsCancellables)

        settings.$syncMode
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mode in
                guard let self, self.isTabActive else { return }
                if mode == .smart {
                    self.startLiveDriveSync()
                } else {
                    self.idleCheckTimer?.cancel()
                    self.idleCheckTimer = nil
                    self.syncManager?.cancelScheduledSync(for: self.relativePath)
                }
            }
            .store(in: &settingsCancellables)
    }

    func applyReadingMode(_ mode: PDFReadingMode) {
        guard currentReadingMode != mode else { return }
        currentReadingMode = mode
        layoutGeneration += 1
        renderWindowLock.lock()
        activeLayoutGenSnapshot = layoutGeneration
        renderWindowLock.unlock()
        renderingKeys.removeAll()
        zoomDetailRenderingKeys.removeAll()
        for pv in mountedPageViews.values {
            pv.setReadingMode(mode)
        }
        lastRenderedVisRange = 0..<0
        updateVisiblePages(forceSharp: true)
    }

    func applyRenderQuality(_ quality: PDFRenderQuality) {
        guard currentRenderQuality != quality else { return }
        currentRenderQuality = quality
        layoutGeneration += 1
        renderWindowLock.lock()
        activeLayoutGenSnapshot = layoutGeneration
        renderWindowLock.unlock()
        renderingKeys.removeAll()
        zoomDetailRenderingKeys.removeAll()
        for pv in mountedPageViews.values where !pv.isTemplateOnly {
            pv.evictBitmap()
        }
        lastRenderedVisRange = 0..<0
        updateVisiblePages(forceSharp: true)
    }

    /// Called by `TabManager` when switching between open document tabs.
    func setTabActive(_ active: Bool) {
        guard isTabActive != active else { return }
        isTabActive = active
        if active {
            if currentReadingMode != AppSettings.shared.pdfReadingMode {
                applyReadingMode(AppSettings.shared.pdfReadingMode)
            }
            if currentRenderQuality != AppSettings.shared.pdfRenderQuality {
                applyRenderQuality(AppSettings.shared.pdfRenderQuality)
            }
            pencilRecognizer.pencilOnly = !AppSettings.shared.drawWithFinger
            updateVisiblePages(forceSharp: true)
            startLiveDriveSync()
            if activeTextEditor == nil {
                becomeFirstResponder()
            }
        } else {
            idleCheckTimer?.cancel()
            idleCheckTimer = nil
            cancelScrollSettleTimer()
            deferredDueToVelocity = false
            layoutGeneration += 1
            renderWindowLock.lock()
            activeLayoutGenSnapshot = layoutGeneration
            renderWindowLock.unlock()
            renderingKeys.removeAll()
            zoomDetailRenderingKeys.removeAll()
            cancelOverviewThumbnails()
            cancelHoldTimer()
            commitActiveTextBox()
            clearLassoSelection(commitFirst: true)
            saveNow(flushDriveImmediately: true)
            evictOffscreenBitmaps(keepOnlyVisible: false)
        }
    }

    private func evictOffscreenBitmaps(keepOnlyVisible: Bool) {
        PageRasterCache.shared.removeAllRAM()
        StrokePathCache.shared.purge()
        syncManager?.trimInMemoryCaches(keeping: relativePath)
        renderQueue.async { [weak self] in
            self?.renderQueueCGDoc = nil
            self?.coldDecodeCount = 0
        }
        prefetchQueue.async { [weak self] in
            self?.prefetchQueueCGDoc = nil
            self?.prefetchColdDecodeCount = 0
        }
        overviewThumbQueue.async { [weak self] in
            self?.overviewThumbCGDoc = nil
            self?.overviewThumbColdCount = 0
        }
        for pv in mountedPageViews.values {
            pv.flushPendingInkBake()
            pv.clearZoomDetail()
        }
        for pv in reusablePagePool {
            pv.prepareForReuse()
            pv.removeFromSuperview()
        }
        reusablePagePool.removeAll()
        lastRenderedVisRange = 0..<0
        if !isTabActive {
            lazyPDFDoc = nil
        }
        guard !mountedPageViews.isEmpty else { return }
        if !keepOnlyVisible && !isTabActive {
            for (key, pv) in mountedPageViews where pv !== activePageView && pv !== laserPageView {
                pv.prepareForReuse()
                pv.removeFromSuperview()
                mountedPageViews.removeValue(forKey: key)
            }
            lastMountedKeepRange = 0..<0
            return
        }
        let zoom = max(0.1, scrollView.zoomScale)
        let visibleInDoc = CGRect(
            x: scrollView.contentOffset.x / zoom,
            y: scrollView.contentOffset.y / zoom,
            width: scrollView.bounds.width / zoom,
            height: scrollView.bounds.height / zoom
        )
        let visRange = visibleIndexRange(for: visibleInDoc)
        for (key, pv) in mountedPageViews where pv !== activePageView && pv !== laserPageView {
            if let idx = slotIndexByKey[key], !visRange.contains(idx) {
                pv.prepareForReuse()
                pv.removeFromSuperview()
                mountedPageViews.removeValue(forKey: key)
            }
        }
        lastMountedKeepRange = 0..<0
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let ds = traitCollection.displayScale
        if ds > 0 { cachedDisplayScale = ds }
        if isTabActive && activeTextEditor == nil {
            becomeFirstResponder()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let ds = traitCollection.displayScale
        if ds > 0 { cachedDisplayScale = ds }
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            applyOpaqueCanvasBackdrop()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !didInitialLayout && view.bounds.width > 0 && !pageSlots.isEmpty {
            didInitialLayout = true
            lastLayoutWidth = view.bounds.width
            fitToWidth()
            let savedPage = UserDefaults.standard.integer(forKey: lastPageStorageKey)
            if savedPage > 1 {
                if savedPage <= pageSlots.count {
                    jumpToPage(savedPage, animated: false)
                    if !isInitialInkLoaded {
                        pendingSavedPageRestore = savedPage
                    }
                } else if !isInitialInkLoaded {
                    // Hobonichi journals or PDFs with inserted blank pages: jump once async inkDoc finishes loading!
                    pendingSavedPageRestore = savedPage
                }
            }
            updateVisiblePages(forceSharp: true)
        } else if didInitialLayout {
            if abs(view.bounds.width - lastLayoutWidth) > 4 {
                let wasNearFit = baseFitScale <= 0 || abs(scrollView.zoomScale - baseFitScale) / max(0.01, baseFitScale) < 0.08
                let keepPage = toolState.currentPage
                lastLayoutWidth = view.bounds.width
                if wasNearFit {
                    fitToWidth()
                    jumpToPage(keepPage, animated: false)
                } else if documentContainer.bounds.width > 0 {
                    let fit = view.bounds.width / documentContainer.bounds.width
                    baseFitScale = fit
                    scrollView.minimumZoomScale = fit * 0.55
                    scrollView.maximumZoomScale = fit * 6.0
                    centerContentIfNeeded()
                }
                updateVisiblePages(forceSharp: true)
            } else {
                centerContentIfNeeded()
            }
        }
    }

    func cancelAllPendingIO() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        isDirty = false
        syncManager?.cancelScheduledSync(for: relativePath)
    }

    /// Synchronously commits any pending edits to disk BEFORE moving/renaming the file on disk.
    func saveSynchronouslyBeforeRename() {
        commitActiveTextBox()
        clearLassoSelection(commitFirst: true)
        saveWorkItem?.cancel()
        saveWorkItem = nil
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        syncManager?.cancelScheduledSync(for: relativePath)
        guard isInitialInkLoaded, isDirty else { return }
        isDirty = false
        var snapshot = inkDoc
        snapshot.name = relativePath
        try? snapshot.save(for: pdfURL)
        toolState.saveStatus = "Saved"
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        cancelHoldTimer()
        commitActiveTextBox()
        clearLassoSelection(commitFirst: true)
        stopLaserLoop()
        saveNow(flushDriveImmediately: true)
    }

    private func setupScrollView() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.backgroundColor = resolvedCanvasBackdropColor()
        scrollView.isOpaque = true
        scrollView.delegate = self
        scrollView.isScrollEnabled = true
        scrollView.alwaysBounceVertical = true
        scrollView.minimumZoomScale = 0.5
        scrollView.maximumZoomScale = 6.0
        scrollView.bouncesZoom = true
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.isPencilWriting = { [weak self] in
            guard let self else { return false }
            return self.pencilRecognizer.isActivelyDrawing || self.activePageView != nil || self.laserDown
        }

        // Scroll pan touch types adapt automatically: Hand Mode lets stylus/mouse/finger pan smoothly!
        scrollView.panGestureRecognizer.minimumNumberOfTouches = 1
        scrollView.panGestureRecognizer.maximumNumberOfTouches = 1
        scrollView.pinchGestureRecognizer?.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        updateScrollPanTouchTypes()
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        documentContainer.backgroundColor = nil
        documentContainer.isOpaque = false
        documentContainer.isMultipleTouchEnabled = true
        scrollView.addSubview(documentContainer)

        pencilRecognizer.pencilOnly = true
        pencilRecognizer.delegate = self
        pencilRecognizer.shouldAcceptTouch = { [weak self] touch in
            guard let self else { return false }
            // Never steal touches inside an active inline Text Box editor!
            if let ed = self.activeTextEditor {
                let pt = touch.location(in: ed)
                if ed.bounds.insetBy(dx: -16, dy: -16).contains(pt) {
                    return false
                }
            }
            // Hand / Scrolling mode & Text tool let scroll/tap gestures handle touches directly!
            if self.toolState.tool == .hand || self.toolState.tool == .text {
                return false
            }
            return true
        }
        pencilRecognizer.onPencilBegan = { [weak self] touch, event in
            self?.handlePencilBegan(touch, event: event)
        }
        pencilRecognizer.onPencilMoved = { [weak self] touch, event in
            self?.handlePencilMoved(touch, event: event)
        }
        pencilRecognizer.onPencilEnded = { [weak self] touch, event in
            self?.handlePencilEnded(touch, event: event)
        }
        pencilRecognizer.onPencilCancelled = { [weak self] touch, event in
            self?.handlePencilCancelled(touch, event: event)
        }
        pencilRecognizer.onPencilReset = { [weak self] in
            self?.handlePencilResetFallback()
        }
        scrollView.addGestureRecognizer(pencilRecognizer)
    }

    // MARK: - Pure UIKit Floating Page Pill & Toast (ZERO SwiftUI AttributeGraph Overhead!)

    private func setupNativeFloatingHUD() {
        var cfg = UIButton.Configuration.plain()
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 5.5, leading: 13, bottom: 5.5, trailing: 13)
        pagePillButton.configuration = cfg
        pagePillButton.translatesAutoresizingMaskIntoConstraints = false
        pagePillButton.layer.cornerRadius = 13
        pagePillButton.layer.borderWidth = 0.8
        pagePillButton.clipsToBounds = true
        pagePillButton.addTarget(self, action: #selector(handleTapPagePill), for: .touchUpInside)
        view.addSubview(pagePillButton)

        toastPillLabel.translatesAutoresizingMaskIntoConstraints = false
        toastPillLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        toastPillLabel.textAlignment = .center
        toastPillLabel.layer.cornerRadius = 14
        toastPillLabel.layer.borderWidth = 0.8
        toastPillLabel.clipsToBounds = true
        toastPillLabel.isHidden = true
        toastPillLabel.isUserInteractionEnabled = false
        view.addSubview(toastPillLabel)

        NSLayoutConstraint.activate([
            pagePillButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pagePillButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),

            toastPillLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastPillLabel.bottomAnchor.constraint(equalTo: pagePillButton.topAnchor, constant: -10),
            toastPillLabel.heightAnchor.constraint(equalToConstant: 28)
        ])

        toolState.onHUDChanged = { [weak self] in
            self?.updateNativePagePill()
        }
        toolState.onShowToast = { [weak self] msg in
            self?.showNativeToast(msg)
        }
        applyNativeHUDTheme()
        updateNativePagePill()
    }

    private func applyNativeHUDTheme() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        let pillBg = DesignTokens.uiElevatedPill.resolvedColor(with: traitCollection).withAlphaComponent(0.96)
        let borderCol = DesignTokens.uiElevatedBorder.resolvedColor(with: traitCollection).cgColor
        let textCol = isDark
            ? UIColor(white: 0.95, alpha: 0.94)
            : UIColor(white: 0.12, alpha: 0.90)

        pagePillButton.backgroundColor = pillBg
        pagePillButton.layer.borderColor = borderCol
        pagePillButton.tintColor = textCol

        toastPillLabel.backgroundColor = pillBg
        toastPillLabel.layer.borderColor = borderCol
        toastPillLabel.textColor = textCol
    }

    private func updateNativePagePill() {
        let text: String
        if isHoboDoc && !toolState.currentSlotLabel.isEmpty {
            text = "\(toolState.currentSlotLabel) · \(toolState.currentPage)/\(toolState.totalPages)"
        } else {
            text = "Page \(toolState.currentPage) of \(toolState.totalPages)"
        }
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        if text != lastPillText || isDark != lastPillDark {
            lastPillText = text
            lastPillDark = isDark
            let font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            let fg = isDark ? UIColor(white: 0.94, alpha: 0.92) : UIColor(white: 0.10, alpha: 0.88)
            var container = AttributeContainer()
            container.font = font
            container.foregroundColor = fg
            if var cfg = pagePillButton.configuration {
                cfg.attributedTitle = AttributedString(text, attributes: container)
                pagePillButton.configuration = cfg
            }
        }
        if pagePillButton.alpha != 1.0 {
            pagePillButton.alpha = 1.0
        }
    }

    private func showNativeToast(_ message: String) {
        toastHideWorkItem?.cancel()
        if message.isEmpty {
            toastPillLabel.isHidden = true
            return
        }
        toastPillLabel.text = "   \(message)   "
        toastPillLabel.isHidden = false
        let item = DispatchWorkItem { [weak self] in
            self?.toastPillLabel.isHidden = true
        }
        toastHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: item)
    }

    @objc private func handleTapPagePill() {
        Haptics.selection()
        presentJumpToPageAlert()
    }

    func presentJumpToPageAlert() {
        let total = max(1, pageSlots.count)
        let alert = UIAlertController(
            title: "Go to Page",
            message: "Enter a page number (1–\(total))",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.keyboardType = .numberPad
            tf.placeholder = "\(self.toolState.currentPage)"
            tf.text = "\(self.toolState.currentPage)"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Go", style: .default) { [weak self, weak alert] _ in
            guard let self, let raw = alert?.textFields?.first?.text,
                  let num = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
            self.jumpToPage(num, animated: true)
        })
        present(alert, animated: true)
    }

    private func setupTapUndoGestures() {
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.delaysTouchesBegan = false
        twoFingerTap.delaysTouchesEnded = false
        twoFingerTap.delegate = self

        let threeFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerTap))
        threeFingerTap.numberOfTouchesRequired = 3
        threeFingerTap.numberOfTapsRequired = 1
        threeFingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        threeFingerTap.cancelsTouchesInView = false
        threeFingerTap.delaysTouchesBegan = false
        threeFingerTap.delaysTouchesEnded = false
        threeFingerTap.delegate = self

        twoFingerTap.require(toFail: threeFingerTap)
        scrollView.addGestureRecognizer(twoFingerTap)
        scrollView.addGestureRecognizer(threeFingerTap)
        twoFingerTapRecognizer = twoFingerTap
        threeFingerTapRecognizer = threeFingerTap

        let textTap = UITapGestureRecognizer(target: self, action: #selector(handleTextToolTap(_:)))
        textTap.numberOfTouchesRequired = 1
        textTap.numberOfTapsRequired = 1
        textTap.cancelsTouchesInView = false
        textTap.delaysTouchesBegan = false
        textTap.delaysTouchesEnded = false
        textTap.delegate = self
        scrollView.addGestureRecognizer(textTap)
        textTapRecognizer = textTap

        let handDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleHandDoubleTap(_:)))
        handDoubleTap.numberOfTouchesRequired = 1
        handDoubleTap.numberOfTapsRequired = 2
        handDoubleTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        handDoubleTap.cancelsTouchesInView = false
        handDoubleTap.delaysTouchesBegan = false
        handDoubleTap.delaysTouchesEnded = false
        handDoubleTap.delegate = self
        scrollView.addGestureRecognizer(handDoubleTap)
        handDoubleTapRecognizer = handDoubleTap

        let handSingleTap = UITapGestureRecognizer(target: self, action: #selector(handleHandSingleTap(_:)))
        handSingleTap.numberOfTouchesRequired = 1
        handSingleTap.numberOfTapsRequired = 1
        handSingleTap.cancelsTouchesInView = false
        handSingleTap.delaysTouchesBegan = false
        handSingleTap.delaysTouchesEnded = false
        // Strictly finger-only: never intercepts Apple Pencil / 3rd-party stylus input!
        handSingleTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        handSingleTap.require(toFail: handDoubleTap)
        handSingleTap.delegate = self
        scrollView.addGestureRecognizer(handSingleTap)
        handSingleTapRecognizer = handSingleTap

        // Natural iPadOS left-edge finger swipe to return to Library Home (strictly finger-only: never fires for Apple Pencil!)
        let edgeBack = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleLeftEdgeBackPan(_:)))
        edgeBack.edges = .left
        edgeBack.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        edgeBack.cancelsTouchesInView = false
        edgeBack.delegate = self
        view.addGestureRecognizer(edgeBack)
        scrollView.panGestureRecognizer.require(toFail: edgeBack)
        leftEdgeBackRecognizer = edgeBack
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === leftEdgeBackRecognizer {
            // Never trigger during Pencil drawing, text editing, or when zoomed in horizontally
            guard activePageView == nil, !pencilRecognizer.isActivelyDrawing, activeTextEditor == nil else { return false }
            if baseFitScale > 0 && scrollView.zoomScale > baseFitScale * 1.08 {
                let minX = -scrollView.contentInset.left
                if scrollView.contentOffset.x > minX + 4.0 { return false }
            }
            return onRequestReturnToLibrary != nil
        }
        if gestureRecognizer === handDoubleTapRecognizer {
            return toolState.tool == .hand && activeTextEditor == nil
        }
        if gestureRecognizer === imageDragRecognizer {
            guard toolState.tool == .hand, activeTextEditor == nil,
                  let selID = selectedImageID, let pk = selectedImagePageKey,
                  let pv = pageView(forKey: pk) else { return false }
            let pt = gestureRecognizer.location(in: pv)
            guard let item = StudyToolsEngine.visibleImages(forPageKey: pk, in: inkDoc).first(where: { $0.id == selID }) else { return false }
            return item.rect().insetBy(dx: -16, dy: -16).contains(pt)
        }
        if gestureRecognizer === handSingleTapRecognizer {
            return toolState.tool == .hand && activeTextEditor == nil
        }
        if gestureRecognizer === textTapRecognizer {
            return toolState.tool == .text || activeTextEditor != nil
        }
        if gestureRecognizer === twoFingerTapRecognizer || gestureRecognizer === threeFingerTapRecognizer {
            return AppSettings.shared.fingerTapUndoRedo && activePageView == nil
        }
        return true
    }

    @objc private func handleHandDoubleTap(_ gr: UITapGestureRecognizer) {
        guard toolState.tool == .hand, activeTextEditor == nil, baseFitScale > 0 else { return }
        let cur = scrollView.zoomScale
        if abs(cur - baseFitScale) / max(0.01, baseFitScale) > 0.08 {
            // Snap cleanly back to Fit-to-Width
            isSnappingZoom = true
            scrollView.setZoomScale(baseFitScale, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                guard let self else { return }
                self.isSnappingZoom = false
                self.centerContentIfNeeded()
                self.updateVisiblePages(forceSharp: true)
            }
            Haptics.light()
            toolState.showToast("Fit to width")
        } else {
            // Zoom cleanly to 1.75x centered on the tapped point
            let targetScale = min(scrollView.maximumZoomScale, baseFitScale * 1.75)
            let tapPt = gr.location(in: documentContainer)
            let w = scrollView.bounds.width / targetScale
            let h = scrollView.bounds.height / targetScale
            let zoomRect = CGRect(x: tapPt.x - w * 0.5, y: tapPt.y - h * 0.5, width: w, height: h)
            scrollView.zoom(to: zoomRect, animated: true)
            Haptics.light()
        }
    }

    @objc private func handleHandSingleTap(_ gr: UITapGestureRecognizer) {
        guard gr.state == .ended,
              toolState.tool == .hand,
              activeTextEditor == nil else { return }
        let ptInView = gr.location(in: view)
        // Ignore taps on the bottom page pill button
        if pagePillButton.frame.insetBy(dx: -12, dy: -12).contains(ptInView) { return }

        // Check clickable checkboxes & interactive Hobonichi spread targets BEFORE chrome toggle!
        let docPt = gr.location(in: documentContainer)
        let idx = firstPageIndex(withMaxYAtLeast: docPt.y)
        if idx < pageFrames.count, pageFrames[idx].contains(docPt), let slot = pageSlots[safe: idx] {
            let frame = pageFrames[idx]
            let localPt = CGPoint(x: docPt.x - frame.minX, y: docPt.y - frame.minY)
            // -1. Interactive Page Deep Link pill jump (finger-only!)
            if let links = inkDoc.links[slot.key],
               let lIdx = StudyToolsEngine.hitTestDeepLink(at: localPt, in: links) {
                followDeepLink(links[lIdx], fromSlot: slot, fromPageNumber: idx + 1)
                Haptics.selection()
                return
            }
            // -0.5. Finger-only image select / deselect in Hand mode
            let visImages = StudyToolsEngine.visibleImages(forPageKey: slot.key, in: inkDoc)
            if let imgIdx = InkImageItem.hitTest(at: localPt, in: visImages) {
                selectImage(visImages[imgIdx].id, pageKey: slot.key)
                Haptics.selection()
                return
            } else if selectedImageID != nil {
                selectImage(nil, pageKey: nil)
            }
            // 0. Study Tape peek/cover toggle (topmost strip first — finger-only!)
            if let tapes = inkDoc.tapes[slot.key],
               let hitIdx = StudyTapeItem.hitTest(at: localPt, in: tapes) {
                let oldItem = tapes[hitIdx]
                if let updated = StudyToolsEngine.toggleTapeReveal(id: oldItem.id, onPageKey: slot.key, in: &inkDoc) {
                    pageView(forKey: slot.key)?.setTapes(inkDoc.tapes[slot.key] ?? [], dirtyRect: oldItem.rect().insetBy(dx: -8, dy: -8))
                    pushUndo(.tapes(pageKey: slot.key, added: [updated], removed: [oldItem]))
                    scheduleSave()
                    Haptics.selection()
                    return
                }
            }
            let visBoxes = StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: inkDoc)
            if !visBoxes.isEmpty, let rawBoxes = inkDoc.texts[slot.key] {
                for box in visBoxes.reversed() {
                    if let updated = ChecklistNoteHelper.toggleCheckbox(at: localPt, in: box),
                       let rawIdx = rawBoxes.firstIndex(where: { $0.id == box.id }) {
                        var next = rawBoxes
                        next[rawIdx] = updated
                        inkDoc.texts[slot.key] = next
                        inkDoc.updated = max(inkDoc.updated, updated.t)
                        pageView(forKey: slot.key)?.setTextBoxes(StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: inkDoc))
                        pushUndo(.texts(pageKey: slot.key, added: [updated], removed: [box]))
                        scheduleSave()
                        Haptics.selection()
                        return
                    }
                }
            }
            if isHoboDoc,
               let target = HobonichiEngine.hitTestSpread(at: localPt, slot: slot, doc: inkDoc, allSlots: pageSlots, isHobo: true) {
                handleHoboTapTarget(target)
                Haptics.selection()
                return
            }
        }

        guard AppSettings.shared.autoHideToolbarInScrollMode else { return }
        if toolState.hud.isScrollChromeHidden {
            setScrollChromeHidden(false)
        } else {
            let minY = -scrollView.contentInset.top
            if scrollView.contentOffset.y > minY + 24.0 {
                setScrollChromeHidden(true)
            }
        }
    }

    @objc private func handleLeftEdgeBackPan(_ gr: UIScreenEdgePanGestureRecognizer) {
        let tx = max(0, gr.translation(in: view).x)
        let vx = gr.velocity(in: view).x
        switch gr.state {
        case .changed:
            let shift = min(84.0, tx * 0.35)
            view.transform = CGAffineTransform(translationX: shift, y: 0)
        case .ended:
            let shouldReturn = (tx > 72.0) || (vx > 420.0 && tx > 24.0)
            UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
                self.view.transform = .identity
            }
            if shouldReturn {
                Haptics.light()
                onRequestReturnToLibrary?()
            }
        case .cancelled, .failed:
            UIView.animate(withDuration: 0.16) {
                self.view.transform = .identity
            }
        default:
            break
        }
    }

    func setScrollChromeHidden(_ hidden: Bool) {
        let curY = scrollView.contentOffset.y
        _ = scrollChrome.setHidden(hidden, currentY: curY)
        if toolState.hud.isScrollChromeHidden != hidden {
            toolState.hud.isScrollChromeHidden = hidden
        }
        onScrollChromeHiddenChanged?(hidden)
    }

    func updateTopChromeInset(_ inset: CGFloat) {
        let clamped = max(0, inset)
        guard abs(clamped - topChromeInset) > 0.5 else { return }
        let wasAtTop = didInitialLayout && (scrollView.contentOffset.y <= -scrollView.contentInset.top + 8.0)
        topChromeInset = clamped
        centerContentIfNeeded()
        if wasAtTop {
            scrollView.contentOffset.y = -scrollView.contentInset.top
            _ = scrollChrome.reset(currentY: scrollView.contentOffset.y, hidden: false)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UITapGestureRecognizer && otherGestureRecognizer is UITapGestureRecognizer {
            return false
        }
        return true
    }

    @objc private func handleTwoFingerTap() {
        guard AppSettings.shared.fingerTapUndoRedo, activePageView == nil, CACurrentMediaTime() - lastPencilUpTime > 0.22 else { return }
        if !undoStack.isEmpty {
            performUndo()
            Haptics.light()
            toolState.showToast("Undo")
        }
    }

    @objc private func handleThreeFingerTap() {
        guard AppSettings.shared.fingerTapUndoRedo, activePageView == nil, CACurrentMediaTime() - lastPencilUpTime > 0.22 else { return }
        if !redoStack.isEmpty {
            performRedo()
            Haptics.light()
            toolState.showToast("Redo")
        }
    }

    func updateScrollPanTouchTypes() {
        if toolState.tool == .hand {
            scrollView.panGestureRecognizer.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue),
                NSNumber(value: UITouch.TouchType.pencil.rawValue),
                NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
            ]
        } else {
            scrollView.panGestureRecognizer.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue)
            ]
        }
    }

    func onToolChanged(to newTool: DrawingTool) {
        updateScrollPanTouchTypes()
        if newTool != .hand {
            setScrollChromeHidden(false)
        } else {
            _ = scrollChrome.reset(currentY: scrollView.contentOffset.y, hidden: toolState.hud.isScrollChromeHidden)
        }
        if newTool != .lasso && lassoSelection != nil {
            clearLassoSelection(commitFirst: true)
        }
        if newTool != .text && activeTextEditor != nil {
            commitActiveTextBox()
        }
    }

    func resetZoom() {
        fitToWidth()
        updateVisiblePages(forceSharp: true)
        toolState.showToast("Fit to width")
    }

    func jumpToPage(_ pageNumber: Int, animated: Bool = true) {
        let idx = max(0, min(pageFrames.count - 1, pageNumber - 1))
        guard idx >= 0, idx < pageFrames.count else { return }
        let zoom = max(0.1, scrollView.zoomScale)
        let minY = -scrollView.contentInset.top
        let visibleTopPad: CGFloat = toolState.hud.isScrollChromeHidden ? 0 : topChromeInset
        let targetY: CGFloat = (idx == 0)
            ? minY
            : max(minY, pageFrames[idx].minY * zoom - 16 - visibleTopPad)
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        let clampedY = min(targetY, maxY)
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: clampedY), animated: animated)
        if idx == 0 {
            setScrollChromeHidden(false)
        } else {
            _ = scrollChrome.reset(currentY: clampedY, hidden: toolState.hud.isScrollChromeHidden)
        }
        updateCurrentPageLabel()
        updateVisiblePages(forceSharp: true)
    }

    // MARK: - PDF Loading & Page Slot Rebuilding

    private func ensurePDFKitDocument() -> PDFDocument? {
        if let doc = lazyPDFDoc { return doc }
        let opened = PDFDocument(url: pdfURL)
        lazyPDFDoc = opened
        return opened
    }

    private func loadPDF() {
        guard let cgDoc = CGPDFDocument(pdfURL as CFURL) else {
            // Fallback to PDFKit only if CGPDFDocument fails (e.g., encrypted edge case)
            guard let doc = PDFDocument(url: pdfURL) else { return }
            lazyPDFDoc = doc
            let count = doc.pageCount
            pdfPageSizes = (0..<count).map { i in
                doc.page(at: i).map { PageCanvasView.normalizedPageSize(for: $0) } ?? CGSize(width: 595, height: 842)
            }
            rebuildPageViews(focusKey: nil)
            return
        }

        // Local CGPDFDocument lives only for loadPDF() page-size extraction, then frees immediately!
        let count = cgDoc.numberOfPages
        guard count > 0 else { return }

        let firstSize = cgDoc.page(at: 1).map { PageCanvasView.normalizedPageSize(for: $0) } ?? CGSize(width: 595, height: 842)

        if count <= 250 {
            pdfPageSizes.removeAll()
            pdfPageSizes.reserveCapacity(count)
            for i in 1...count {
                let sz = cgDoc.page(at: i).map { PageCanvasView.normalizedPageSize(for: $0) } ?? firstSize
                pdfPageSizes.append(sz)
            }
            rebuildPageViews(focusKey: nil)
        } else {
            // Instant <5ms open for 2,000+ page medical textbooks:
            // Sample 7 stratified pages synchronously (<2ms). If uniform (99.5% of textbooks), skip full scan completely!
            let sampleIndices = [1, 2, 3, max(1, count / 4), max(1, count / 2), max(1, (count * 3) / 4), count]
            var hasMixedSizes = false
            for si in sampleIndices {
                if let p = cgDoc.page(at: si) {
                    let sz = PageCanvasView.normalizedPageSize(for: p)
                    if abs(sz.width - firstSize.width) > 2.0 || abs(sz.height - firstSize.height) > 2.0 {
                        hasMixedSizes = true
                        break
                    }
                }
            }
            pdfPageSizes = Array(repeating: firstSize, count: count)
            rebuildPageViews(focusKey: nil)

            if hasMixedSizes {
                let url = pdfURL
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    guard let bgDoc = CGPDFDocument(url as CFURL), bgDoc.numberOfPages == count else { return }
                    var exactSizes: [CGSize] = []
                    exactSizes.reserveCapacity(count)
                    for i in 1...count {
                        let sz = bgDoc.page(at: i).map { PageCanvasView.normalizedPageSize(for: $0) } ?? firstSize
                        exactSizes.append(sz)
                    }
                    DispatchQueue.main.async {
                        guard let self, self.pdfPageSizes.count == count else { return }
                        self.pdfPageSizes = exactSizes
                        self.rebuildPageViews(focusKey: nil)
                    }
                }
            }
        }
    }

    /// Loads `.ink.json` off the main thread so opening heavily annotated textbooks has ZERO UI stall.
    private func loadInitialInkDocumentAsync() {
        let url = pdfURL
        let rel = relativePath
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var loaded = InkDocument.load(for: url)
            if loaded.name.isEmpty { loaded.name = rel }
            let walBytes = InkWALStore.walFileSize(for: url)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isInitialInkLoaded = true
                let hasLoadedContent = !loaded.pages.isEmpty
                    || !loaded.blanks.isEmpty
                    || !loaded.bookmarks.isEmpty
                    || !loaded.removed.isEmpty
                    || !loaded.texts.isEmpty
                    || !loaded.deleted.isEmpty
                    || loaded.hasStudyExtras
                if hasLoadedContent {
                    self.applyRemoteMergedDocument(loaded)
                }
                self.walBaselineDoc = self.inkDoc
                self.hasUncompactedWAL = (walBytes > 0)
                if let restorePage = self.pendingSavedPageRestore {
                    self.pendingSavedPageRestore = nil
                    if restorePage > 1 && restorePage <= self.pageSlots.count && self.toolState.currentPage != restorePage {
                        self.jumpToPage(restorePage, animated: false)
                    }
                }
                if self.pendingSaveAfterInitialLoad {
                    self.pendingSaveAfterInitialLoad = false
                    self.saveNow(flushDriveImmediately: false)
                }
                self.startLiveDriveSync()
            }
        }
    }

    /// Returns a thread-safe `CGPDFDocument` strictly owned by `renderQueue`, automatically recycling
    /// the handle every 50 cold page decodes to reclaim CoreGraphics' internal XObject/font caches!
    private func acquireRenderQueueCGDoc(incrementColdDecode: Bool) -> CGPDFDocument? {
        if incrementColdDecode {
            coldDecodeCount += 1
            if coldDecodeCount >= coldDecodeRecycleInterval {
                renderQueueCGDoc = nil
                coldDecodeCount = 0
            }
        }
        if renderQueueCGDoc == nil {
            renderQueueCGDoc = CGPDFDocument(pdfURL as CFURL)
        }
        return renderQueueCGDoc
    }

    private func acquirePrefetchQueueCGDoc(incrementColdDecode: Bool) -> CGPDFDocument? {
        if incrementColdDecode {
            prefetchColdDecodeCount += 1
            if prefetchColdDecodeCount >= coldDecodeRecycleInterval {
                prefetchQueueCGDoc = nil
                prefetchColdDecodeCount = 0
            }
        }
        if prefetchQueueCGDoc == nil {
            prefetchQueueCGDoc = CGPDFDocument(pdfURL as CFURL)
        }
        return prefetchQueueCGDoc
    }

    private func pageCacheKey(for pageKey: String, mode: PDFReadingMode, quality: PDFRenderQuality) -> String {
        PageRasterCache.cacheKey(
            docFingerprint: docFingerprint,
            pageKey: pageKey,
            readingMode: mode,
            quality: quality
        )
    }

    /// Virtualized layout: computes pure `CGRect` frames for all pages in O(N) with ZERO upfront UIViews!
    /// Only pages within the active viewport window are mounted as subviews — locking 2,000+ page PDFs to 60/120 FPS.
    private func rebuildPageViews(focusKey: String?) {
        let wasLaidOut = didInitialLayout
        let prevZoom = wasLaidOut ? scrollView.zoomScale : 1.0
        let keepKey = focusKey ?? pageSlots[safe: toolState.currentPage - 1]?.key

        isRebuildingPages = true
        layoutGeneration += 1
        renderWindowLock.lock()
        activeLayoutGenSnapshot = layoutGeneration
        renderWindowLock.unlock()
        renderingKeys.removeAll()
        zoomDetailRenderingKeys.removeAll()
        cancelScrollSettleTimer()
        lastMountedKeepRange = 0..<0
        lastRenderedVisRange = 0..<0

        if wasLaidOut && abs(scrollView.zoomScale - 1.0) > 0.0001 {
            scrollView.minimumZoomScale = min(scrollView.minimumZoomScale, 1.0)
            scrollView.maximumZoomScale = max(scrollView.maximumZoomScale, 1.0)
            scrollView.setZoomScale(1.0, animated: false)
        }

        for pv in mountedPageViews.values { recycleOrRemove(pv) }
        mountedPageViews.removeAll()
        pageFrames.removeAll()
        slotIndexByKey.removeAll()

        let defSize = pdfPageSizes.first ?? CGSize(width: 595, height: 842)
        isHoboDoc = HobonichiEngine.isHobonichi(doc: inkDoc, pdfPageCount: pdfPageSizes.count, firstPageSize: pdfPageSizes.first)
        pageSlots = inkDoc.buildPageSlots(pdfPageSizes: pdfPageSizes, defaultSize: defSize)

        let gap: CGFloat = 18
        let topPad: CGFloat = 22
        let bottomPad: CGFloat = 76
        var maxW: CGFloat = 595
        for s in pageSlots {
            if s.size.width > maxW { maxW = s.size.width }
        }
        let sidePad: CGFloat = 16
        let containerW = maxW + sidePad * 2
        var y = topPad

        pageFrames.reserveCapacity(pageSlots.count)
        for (idx, slot) in pageSlots.enumerated() {
            let x = (containerW - slot.size.width) * 0.5
            pageFrames.append(CGRect(x: x, y: y, width: slot.size.width, height: slot.size.height))
            slotIndexByKey[slot.key] = idx
            y += slot.size.height + gap
        }

        let totalH = max(200, y - gap + bottomPad)
        documentContainer.transform = .identity
        documentContainer.frame = CGRect(x: 0, y: 0, width: containerW, height: totalH)
        scrollView.contentSize = CGSize(width: containerW, height: totalH)

        if wasLaidOut && view.bounds.width > 0 {
            let fit = view.bounds.width / max(1, containerW)
            baseFitScale = fit
            scrollView.minimumZoomScale = fit * 0.55
            scrollView.maximumZoomScale = fit * 6.0
            let clampedZoom = max(scrollView.minimumZoomScale, min(scrollView.maximumZoomScale, prevZoom))
            scrollView.setZoomScale(clampedZoom, animated: false)
            centerContentIfNeeded()
        }

        isRebuildingPages = false
        syncDocumentMetadataToUI()

        if wasLaidOut {
            if let fk = keepKey, let targetIdx = slotIndexByKey[fk] {
                jumpToPage(targetIdx + 1, animated: false)
            } else {
                updateCurrentPageLabel()
                updateVisiblePages(forceSharp: true)
            }
        }
    }

    /// Keeps recycled PDF views permanently attached to `documentContainer` with `isHidden = true`
    /// so scrolling across 2,500 pages performs ZERO `addSubview`/`removeFromSuperview` calls.
    private func recycleOrRemove(_ pv: PageCanvasView) {
        let recyclable = pv.isRecyclablePDFPage
        pv.prepareForReuse()
        if recyclable && reusablePagePool.count < 8 && pv.superview === documentContainer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pv.isHidden = true
            CATransaction.commit()
            reusablePagePool.append(pv)
        } else {
            pv.removeFromSuperview()
        }
    }

    @discardableResult
    private func mountPageView(at idx: Int) -> PageCanvasView {
        let slot = pageSlots[idx]
        if let existing = mountedPageViews[slot.key] {
            return existing
        }
        let pv: PageCanvasView
        let alreadyAttached: Bool
        if !isHoboDoc && slot.effectivePDFPageNumber != nil, let pooled = reusablePagePool.popLast() {
            pv = pooled
            pv.configure(
                slot: slot,
                hoboDoc: inkDoc,
                hoboAllSlots: pageSlots,
                isHobo: isHoboDoc,
                readingMode: currentReadingMode
            )
            alreadyAttached = (pv.superview === documentContainer)
        } else {
            pv = PageCanvasView(
                slot: slot,
                hoboDoc: inkDoc,
                hoboAllSlots: pageSlots,
                isHobo: isHoboDoc,
                readingMode: currentReadingMode
            )
            alreadyAttached = false
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pv.frame = pageFrames[idx]
        pv.isHidden = false
        CATransaction.commit()

        let hiddenStrokes = (lassoSelection?.pageKey == slot.key) ? (lassoSelection?.hiddenStrokeIDs ?? []) : []
        let visStrokes = StudyToolsEngine.visibleStrokes(forPageKey: slot.key, in: inkDoc)
        if !visStrokes.isEmpty {
            pv.setStrokes(visStrokes, hiddenIDs: hiddenStrokes)
        }
        let hiddenTextID = (activeTextEditor?.pageKey == slot.key) ? activeTextEditor?.originalBox?.id : nil
        let visTexts = StudyToolsEngine.visibleTextBoxes(forPageKey: slot.key, in: inkDoc)
        if !visTexts.isEmpty {
            pv.setTextBoxes(visTexts, hiddenID: hiddenTextID)
        }
        if let tapes = inkDoc.tapes[slot.key], !tapes.isEmpty {
            pv.setTapes(tapes)
        }
        let visImages = StudyToolsEngine.visibleImages(forPageKey: slot.key, in: inkDoc)
        if !visImages.isEmpty {
            pv.setImages(visImages, pdfURL: pdfURL, selectedID: (selectedImagePageKey == slot.key) ? selectedImageID : nil, isCropping: isCroppingImage)
        }
        if let links = inkDoc.links[slot.key], !links.isEmpty {
            pv.setLinks(links)
        }
        if !pv.isTemplateOnly {
            let syncInflateCap: CGFloat = 1800
            if scrollVelocityPtsPerSec <= syncInflateCap {
                let ck = pageCacheKey(for: slot.key, mode: currentReadingMode, quality: currentRenderQuality)
                if let hit = PageRasterCache.shared.inflateFromRAM(key: ck) {
                    pv.applyRenderedSurface(hit.surface, zoomScale: hit.zoomScale)
                }
            }
        } else if pv.isTemplateOnly {
            pv.refreshVectorScale(for: max(0.5, scrollView.zoomScale))
        }
        if !alreadyAttached {
            documentContainer.addSubview(pv)
        }
        if let ed = activeTextEditor {
            documentContainer.bringSubviewToFront(ed)
        }
        mountedPageViews[slot.key] = pv
        return pv
    }

    /// O(log N) binary search for the first page whose `maxY >= y`.
    private func firstPageIndex(withMaxYAtLeast y: CGFloat) -> Int {
        var lo = 0
        var hi = pageFrames.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if pageFrames[mid].maxY < y {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    /// O(log N) binary search for the index range of pages intersecting `rect`.
    private func visibleIndexRange(for rect: CGRect) -> Range<Int> {
        guard !pageFrames.isEmpty else { return 0..<0 }
        let start = firstPageIndex(withMaxYAtLeast: rect.minY)
        if start >= pageFrames.count { return pageFrames.count..<pageFrames.count }
        var lo = start
        var hi = pageFrames.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if pageFrames[mid].minY <= rect.maxY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return start..<lo
    }

    private func syncDocumentMetadataToUI() {
        let slotsCopy = pageSlots
        let marked = Set(inkDoc.bookmarks.filter { $0.value.on }.keys)
        let removedCount = inkDoc.removedCount
        let hobo = isHoboDoc
        let curIdx = max(0, min(slotsCopy.count - 1, toolState.currentPage - 1))
        let curSlot = slotsCopy[safe: curIdx]
        let label = (hobo && curSlot != nil) ? HobonichiEngine.slotLabel(for: curSlot!, doc: inkDoc) : ""
        let onNotes = hobo && curSlot != nil && (curSlot!.pdfN == 2 || curSlot!.blank?.kind == "hobo-notes")
        let curMeta: (title: String, tag: String) = curSlot.map { DocumentNoteSearch.getPageTitleAndTag(for: $0, in: inkDoc) } ?? (title: "", tag: "")
        var nextPinned: [(index: Int, key: String, title: String)] = []
        if !inkDoc.pinnedPages.isEmpty {
            for (idx, s) in slotsCopy.enumerated() where inkDoc.isPinned(s.key) {
                let m = DocumentNoteSearch.getPageTitleAndTag(for: s, in: inkDoc)
                nextPinned.append((index: idx, key: s.key, title: m.title))
            }
        }
        let layersSnap = inkDoc.layers.sorted { $0.order < $1.order }
        if hobo, let firstSlot = slotsCopy.first, firstSlot.pdfN == 1, let pv0 = mountedPageViews[firstSlot.key] {
            pv0.updateHobonichiData(doc: inkDoc, allSlots: slotsCopy)
        }
        if hobo, let cs = curSlot, cs.pdfN != 1, let pvc = mountedPageViews[cs.key] {
            pvc.updateHobonichiData(doc: inkDoc, allSlots: slotsCopy)
        }
        DispatchQueue.main.async {
            let countChanged = self.toolState.pageSlots.count != slotsCopy.count
            self.toolState.pageSlots = slotsCopy
            if countChanged {
                self.toolState.layoutRevision &+= 1
            }
            self.toolState.totalPages = max(1, slotsCopy.count)
            if self.toolState.bookmarkedKeys != marked {
                self.toolState.bookmarkedKeys = marked
            }
            if self.toolState.removedPagesCount != removedCount {
                self.toolState.removedPagesCount = removedCount
            }
            if self.toolState.isHobonichi != hobo {
                self.toolState.isHobonichi = hobo
            }
            self.toolState.currentSlotLabel = label
            self.toolState.isOnHoboNotes = onNotes
            if self.toolState.hud.currentPageTitle != curMeta.title {
                self.toolState.hud.currentPageTitle = curMeta.title
            }
            if self.toolState.hud.currentPageTag != curMeta.tag {
                self.toolState.hud.currentPageTag = curMeta.tag
            }
            let samePinned = self.toolState.hud.pinnedPages.count == nextPinned.count && zip(self.toolState.hud.pinnedPages, nextPinned).allSatisfy { $0.0.key == $0.1.key && $0.0.title == $0.1.title && $0.0.index == $0.1.index }
            if !samePinned {
                self.toolState.hud.pinnedPages = nextPinned
            }
            if self.toolState.layersSnapshot != layersSnap {
                self.toolState.layersSnapshot = layersSnap
            }
            if self.toolState.currentPage > slotsCopy.count {
                self.toolState.currentPage = max(1, slotsCopy.count)
            }
        }
    }

    private func fitToWidth() {
        guard documentContainer.bounds.width > 0, view.bounds.width > 0 else { return }
        let fit = view.bounds.width / documentContainer.bounds.width
        baseFitScale = fit
        scrollView.minimumZoomScale = fit * 0.55
        scrollView.maximumZoomScale = fit * 6.0
        scrollView.setZoomScale(fit, animated: false)
        scrollView.showsHorizontalScrollIndicator = false
        centerContentIfNeeded()
        scrollView.contentOffset.x = -scrollView.contentInset.left
        if scrollView.contentOffset.y < 1.0 && topChromeInset > 0 {
            scrollView.contentOffset.y = -scrollView.contentInset.top
        }
        _ = scrollChrome.reset(currentY: scrollView.contentOffset.y, hidden: toolState.hud.isScrollChromeHidden)
    }

    private func centerContentIfNeeded() {
        let boundsSize = scrollView.bounds.size
        let contentSize = scrollView.contentSize
        let insetX = max(0, (boundsSize.width - contentSize.width) * 0.5)
        let insetY = max(0, (boundsSize.height - contentSize.height) * 0.5)
        let topInset = max(insetY, topChromeInset)
        let target = UIEdgeInsets(top: topInset, left: insetX, bottom: insetY, right: insetX)
        if abs(scrollView.contentInset.left - target.left) > 0.5 || abs(scrollView.contentInset.top - target.top) > 0.5 || abs(scrollView.contentInset.bottom - target.bottom) > 0.5 {
            scrollView.contentInset = target
        }
    }

    /// Magnetic Snap-to-Fit-Width for both iPad pinch and macOS trackpad pinch!
    private func finishZoomInteraction() {
        zoomSettleWorkItem?.cancel()
        zoomSettleWorkItem = nil
        guard !isRebuildingPages, !isSnappingZoom, baseFitScale > 0 else { return }

        let cur = scrollView.zoomScale
        let lowerSnap = baseFitScale * 0.78
        let upperSnap = baseFitScale * 1.12
        let needsSnap = (cur >= lowerSnap && cur <= upperSnap && abs(cur - baseFitScale) / baseFitScale > 0.004)

        if needsSnap {
            isSnappingZoom = true
            let keepY = scrollView.contentOffset.y * (baseFitScale / max(0.01, cur))
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                usingSpringWithDamping: 0.92,
                initialSpringVelocity: 0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.scrollView.zoomScale = self.baseFitScale
                self.centerContentIfNeeded()
                let maxY = max(-self.scrollView.contentInset.top, self.scrollView.contentSize.height - self.scrollView.bounds.height + self.scrollView.contentInset.bottom)
                let clampedY = max(-self.scrollView.contentInset.top, min(maxY, keepY))
                self.scrollView.contentOffset = CGPoint(x: -self.scrollView.contentInset.left, y: clampedY)
            } completion: { [weak self] _ in
                guard let self else { return }
                self.isSnappingZoom = false
                self.centerContentIfNeeded()
                self.updateVisiblePages(forceSharp: true)
                if let sel = self.lassoSelection, let pv = self.pageView(forKey: sel.pageKey) {
                    pv.updateLasso(selection: sel, zoomScale: self.scrollView.zoomScale)
                }
            }
            Haptics.light()
            return
        }

        centerContentIfNeeded()
        updateVisiblePages(forceSharp: true)
        if let sel = lassoSelection, let pv = pageView(forKey: sel.pageKey) {
            pv.updateLasso(selection: sel, zoomScale: scrollView.zoomScale)
        }
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        documentContainer
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !isRebuildingPages else { return }
        let needHBar = baseFitScale > 0 && scrollView.zoomScale > baseFitScale * 1.06
        if scrollView.showsHorizontalScrollIndicator != needHBar {
            scrollView.showsHorizontalScrollIndicator = needHBar
        }
        if baseFitScale > 0 && scrollView.zoomScale <= baseFitScale * 1.15 {
            for pv in mountedPageViews.values {
                pv.clearZoomDetail()
            }
        }
        centerContentIfNeeded()
        guard !isSnappingZoom else { return }
        // Debounced settle check ensures macOS trackpad pinch-to-zoom ALSO snaps cleanly to Fit-to-Width & sharpens!
        zoomSettleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.scrollView.isZooming, !self.scrollView.isZoomBouncing else { return }
            self.finishZoomInteraction()
        }
        zoomSettleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
    }

    private func cancelScrollSettleTimer() {
        scrollSettleTimer?.cancel()
        scrollSettleTimer = nil
        scrollSettleScheduled = false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isRebuildingPages else { return }
        let now = CACurrentMediaTime()
        let curY = scrollView.contentOffset.y
        let dt = now - lastScrollSampleTime
        if dt > 0.004 && dt < 0.25 {
            let inst = abs(curY - lastScrollOffsetY) / CGFloat(dt)
            scrollVelocityPtsPerSec = scrollVelocityPtsPerSec * 0.45 + inst * 0.55
        } else {
            scrollVelocityPtsPerSec = 0
        }
        lastScrollSampleTime = now
        lastScrollOffsetY = curY

        // Auto-hide toolbar in Scroll / Hand Mode (pure 5-float hysteresis, emits ONLY on state transition!)
        if !scrollView.isZooming && !isSnappingZoom && activeTextEditor == nil {
            let allowAutoHide = (toolState.tool == .hand) && AppSettings.shared.autoHideToolbarInScrollMode
            let minY = -scrollView.contentInset.top
            let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
            if scrollChrome.update(offsetY: curY, minY: minY, maxY: maxY, enabled: allowAutoHide) {
                let hidden = scrollChrome.isHidden
                if toolState.hud.isScrollChromeHidden != hidden {
                    toolState.hud.isScrollChromeHidden = hidden
                }
                onScrollChromeHiddenChanged?(hidden)
            }
        }

        let minDelta: CGFloat = 14.0
        if abs(curY - lastProcessedScrollY) < minDelta {
            return
        }
        lastProcessedScrollY = curY

        updateCurrentPageLabel(forceImmediate: false)
        updateVisiblePages(forceSharp: false)

        // Zero-timer cached scroll: ONLY arm the 50ms-leeway coalesced settle timer if flick/peek deferred a page or HUD is pending!
        if deferredDueToVelocity || pendingHUDPage != toolState.currentPage || anyVisiblePageNeedsRender() {
            scheduleCoalescedScrollSettle()
        }
    }

    private func anyVisiblePageNeedsRender() -> Bool {
        let zoom = max(0.1, scrollView.zoomScale)
        let isZoomedIn = baseFitScale > 0 && zoom > baseFitScale * 1.32
        let visibleInDoc = isZoomedIn ? CGRect(
            x: scrollView.contentOffset.x / zoom,
            y: scrollView.contentOffset.y / zoom,
            width: scrollView.bounds.width / zoom,
            height: scrollView.bounds.height / zoom
        ) : .zero
        for idx in lastRenderedVisRange {
            guard idx >= 0 && idx < pageSlots.count else { continue }
            let key = pageSlots[idx].key
            guard let pv = mountedPageViews[key] else { return true }
            if pv.isTemplateOnly { continue }
            if !pv.isRendered { return true }
            if isZoomedIn {
                if pv.zoomDetailScale <= 0 || abs(pv.zoomDetailScale - zoom) / pv.zoomDetailScale > 0.16 {
                    return true
                }
                let pFrame = pageFrames[idx]
                let visInPage = visibleInDoc.intersection(pFrame).offsetBy(dx: -pFrame.minX, dy: -pFrame.minY)
                if !visInPage.isNull && visInPage.width > 12 && visInPage.height > 12 {
                    if pv.zoomDetailCropRect.isEmpty || !pv.zoomDetailCropRect.contains(visInPage.insetBy(dx: 4, dy: 4)) {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// Single coalesced `DispatchSourceTimer` with 50ms leeway so XNU aligns wakeups with existing system ticks (minimal IDLEW!).
    private func scheduleCoalescedScrollSettle() {
        guard !scrollSettleScheduled else { return }
        scrollSettleScheduled = true
        let settleDelayMs = 110
        let settleSec = Double(settleDelayMs) / 1000.0
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(settleDelayMs), leeway: .milliseconds(40))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelScrollSettleTimer()
            guard !self.isRebuildingPages else { return }
            let elapsed = CACurrentMediaTime() - self.lastScrollSampleTime
            if elapsed < settleSec - 0.03 {
                self.scheduleCoalescedScrollSettle()
                return
            }
            self.scrollVelocityPtsPerSec = 0
            self.deferredDueToVelocity = false
            self.lastProcessedScrollY = self.scrollView.contentOffset.y
            self.updateCurrentPageLabel(forceImmediate: true)
            self.updateVisiblePages(forceSharp: true)
            PageRasterCache.shared.markIdleSurfacesVolatile()
        }
        scrollSettleTimer = timer
        timer.resume()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard !isRebuildingPages else { return }
        finishZoomInteraction()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !isRebuildingPages, !decelerate else { return }
        cancelScrollSettleTimer()
        scrollVelocityPtsPerSec = 0
        deferredDueToVelocity = false
        updateCurrentPageLabel(forceImmediate: true)
        updateVisiblePages(forceSharp: true)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard !isRebuildingPages else { return }
        cancelScrollSettleTimer()
        scrollVelocityPtsPerSec = 0
        deferredDueToVelocity = false
        updateCurrentPageLabel(forceImmediate: true)
        updateVisiblePages(forceSharp: true)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard !isRebuildingPages else { return }
        cancelScrollSettleTimer()
        scrollVelocityPtsPerSec = 0
        deferredDueToVelocity = false
        updateCurrentPageLabel(forceImmediate: true)
        updateVisiblePages(forceSharp: true)
    }

    private func updateCurrentPageLabel(forceImmediate: Bool = true) {
        guard !pageFrames.isEmpty else { return }
        let zoom = max(0.01, scrollView.zoomScale)
        let midY = (scrollView.contentOffset.y + scrollView.bounds.height * 0.4) / zoom
        let idx = min(pageFrames.count - 1, firstPageIndex(withMaxYAtLeast: midY))
        let current = idx + 1
        pendingHUDPage = current

        let now = CACurrentMediaTime()
        if !forceImmediate && (now - lastHUDPagePublishTime) < 0.25 {
            return
        }
        if toolState.currentPage != current {
            lastHUDPagePublishTime = now
            // Debounce UserDefaults disk IPC by 1.8s so scrolling 100 pages does ZERO disk writes mid-scroll!
            pagePersistWorkItem?.cancel()
            let key = lastPageStorageKey
            let pItem = DispatchWorkItem {
                UserDefaults.standard.set(current, forKey: key)
            }
            pagePersistWorkItem = pItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: pItem)

            let slot = pageSlots[safe: idx]
            let label = (isHoboDoc && slot != nil) ? HobonichiEngine.slotLabel(for: slot!, doc: inkDoc) : ""
            let onNotes = isHoboDoc && slot != nil && (slot!.pdfN == 2 || slot!.blank?.kind == "hobo-notes")
            if isHoboDoc, let s = slot, s.blank?.anchor == 1 {
                lastHoboPlannerKey = s.key
            }
            self.toolState.currentPage = current
            self.toolState.currentSlotLabel = label
            self.toolState.isOnHoboNotes = onNotes
        }
    }

    private func updateVisiblePages(forceSharp: Bool) {
        guard isTabActive, !isRebuildingPages, !pageSlots.isEmpty else { return }
        let zoom = max(0.1, scrollView.zoomScale)
        let visibleInDoc = CGRect(
            x: scrollView.contentOffset.x / zoom,
            y: scrollView.contentOffset.y / zoom,
            width: scrollView.bounds.width / zoom,
            height: scrollView.bounds.height / zoom
        )

        let visRange = visibleIndexRange(for: visibleInDoc)
        let keepPad = 2
        let keepLo = max(0, visRange.lowerBound - keepPad)
        let keepHi = min(pageSlots.count, visRange.upperBound + keepPad)
        let keepRange = keepLo..<keepHi

        // Fast-path recycle of offscreen views ONLY when the keep window actually moved!
        if keepRange != lastMountedKeepRange {
            lastMountedKeepRange = keepRange
            let kActive = activePageView?.pageKey
            let kLaser = laserPageView?.pageKey
            let kLasso = lassoSelection?.pageKey
            let kText = activeTextEditor?.pageKey

            for (key, pv) in mountedPageViews {
                if key == kActive || key == kLaser || key == kLasso || key == kText { continue }
                if let idx = slotIndexByKey[key], keepRange.contains(idx) { continue }
                mountedPageViews.removeValue(forKey: key)
                recycleOrRemove(pv)
            }

            for idx in keepRange {
                _ = mountPageView(at: idx)
            }
        }

        let gen = layoutGeneration
        renderWindowLock.lock()
        activeRenderWindow = keepRange
        activeLayoutGenSnapshot = gen
        renderWindowLock.unlock()

        let flickThreshold: CGFloat = 1800
        if !forceSharp && scrollVelocityPtsPerSec > flickThreshold {
            deferredDueToVelocity = true
            lastRenderedVisRange = visRange
            return
        }

        if !forceSharp && !deferredDueToVelocity && visRange == lastRenderedVisRange && renderingKeys.isEmpty && !anyVisiblePageNeedsRender() {
            return
        }

        lastRenderedVisRange = visRange
        pumpNextVisibleRenderIfNeeded(visRange: visRange, visibleInDoc: visibleInDoc, zoom: zoom, isSettled: forceSharp)
    }

    /// v2.0.0 Zero-Copy `IOSurface` + Two-Tier LZ4 Cache + Viewport-Clipped Zoom Render Pump:
    /// 1. Base page lookup checks Tier-1 LZ4 RAM + Tier-2 Persistent SSD (~1.2–2.0 ms inflate, 0% PDF decode CPU!).
    /// 2. Cold misses render ONCE directly into a zero-copy `IOSurface` and recycle `renderQueueCGDoc` every 50 decodes.
    /// 3. Zooming past 1.32x NEVER re-renders the whole page — it renders ONLY the visible viewport crop (<= 1.4 MP)!
    private func pumpNextVisibleRenderIfNeeded(visRange: Range<Int>, visibleInDoc: CGRect, zoom: CGFloat, isSettled: Bool) {
        guard isTabActive, !isRebuildingPages, !pageSlots.isEmpty else { return }

        let quality = currentRenderQuality
        let isZoomedIn = baseFitScale > 0 && zoom > baseFitScale * 1.32
        if !isZoomedIn {
            for pv in mountedPageViews.values {
                pv.clearZoomDetail()
            }
        }

        let powerBudget = PowerGovernor.shared.budget
        let baseZoomForCache = max(0.5, baseFitScale > 0 ? baseFitScale : zoom)
        let targetMaxPx: CGFloat = quality.baseMaxPixels * powerBudget.pixelAreaMultiplier
        let dScale: CGFloat = min(cachedDisplayScale, quality.displayScaleCap)
        let interp = quality.interpolationQuality

        let maxConcurrentRenders = powerBudget.allowOffscreenPrefetch ? 2 : 1
        let renderRange: Range<Int> = (isSettled && powerBudget.allowOffscreenPrefetch)
            ? max(0, visRange.lowerBound - 1)..<min(pageSlots.count, visRange.upperBound + 1)
            : visRange

        if renderingKeys.count < maxConcurrentRenders {
            let visibleMidY = visibleInDoc.midY
            var bestIdx: Int? = nil
            var bestDist: CGFloat = .greatestFiniteMagnitude

            for idx in renderRange {
                guard idx >= 0 && idx < pageSlots.count else { continue }

                if !isSettled {
                    let pFrame = pageFrames[idx]
                    let overlapH = max(0, min(pFrame.maxY, visibleInDoc.maxY) - max(pFrame.minY, visibleInDoc.minY))
                    if overlapH < min(140, pFrame.height * 0.28) {
                        continue
                    }
                }

                let pv = mountPageView(at: idx)
                if pv.isTemplateOnly {
                    if isSettled { pv.refreshVectorScale(for: zoom) }
                    continue
                }
                if renderingKeys.contains(pv.pageKey) { continue }
                if !pv.isRendered {
                    let dist = abs(pageFrames[idx].midY - visibleMidY)
                    if dist < bestDist {
                        bestDist = dist
                        bestIdx = idx
                    }
                }
            }

            if let targetIdx = bestIdx {
                let pv = mountPageView(at: targetIdx)
                renderingKeys.insert(pv.pageKey)

                let fallbackPDFDoc = lazyPDFDoc
                let gen = layoutGeneration
                let mode = currentReadingMode
                let slot = pv.slot
                let cacheKey = pageCacheKey(for: slot.key, mode: mode, quality: quality)
                let isOffscreenPrefetch = !visRange.contains(targetIdx)
                let targetQueue = isOffscreenPrefetch ? prefetchQueue : renderQueue

                targetQueue.async { [weak self] in
                    guard let self else { return }
                    self.renderWindowLock.lock()
                    let stillRelevant = (self.activeLayoutGenSnapshot == gen) && self.activeRenderWindow.contains(targetIdx)
                    self.renderWindowLock.unlock()
                    guard stillRelevant else {
                        DispatchQueue.main.async {
                            if self.layoutGeneration == gen {
                                self.renderingKeys.remove(slot.key)
                            }
                        }
                        return
                    }

                    // Tier-1 LZ4 RAM + Tier-2 Persistent SSD Cache Lookup (~1.2–2.0 ms, ZERO PDF decode CPU!)
                    var outSurface: IOSurfaceRef? = nil
                    var outCGImage: CGImage? = nil
                    var outZoom: CGFloat = baseZoomForCache
                    var shouldStoreAsync = false

                    if let cached = PageRasterCache.shared.lookupAndInflate(key: cacheKey) {
                        outSurface = cached.surface
                        outZoom = cached.zoomScale
                    } else {
                        let cgDoc = isOffscreenPrefetch
                            ? self.acquirePrefetchQueueCGDoc(incrementColdDecode: true)
                            : self.acquireRenderQueueCGDoc(incrementColdDecode: true)
                        if let surf = PageCanvasView.renderSlotSurface(
                            slot: slot,
                            cgPDFDoc: cgDoc,
                            pdfDoc: fallbackPDFDoc,
                            zoomScale: baseZoomForCache,
                            maxPixels: targetMaxPx,
                            readingMode: mode,
                            displayScale: dScale,
                            interpolation: interp
                        ) {
                            outSurface = surf
                            shouldStoreAsync = true
                        } else {
                            outCGImage = PageCanvasView.renderSlotCGImage(
                                slot: slot,
                                cgPDFDoc: cgDoc,
                                pdfDoc: fallbackPDFDoc,
                                zoomScale: baseZoomForCache,
                                maxPixels: targetMaxPx,
                                readingMode: mode,
                                displayScale: dScale,
                                interpolation: interp
                            )
                        }
                    }

                    DispatchQueue.main.async {
                        guard self.layoutGeneration == gen else { return }
                        self.renderingKeys.remove(slot.key)
                        if let surf = outSurface {
                            if shouldStoreAsync {
                                PageRasterCache.shared.storeAsync(surface: surf, zoomScale: outZoom, key: cacheKey)
                            }
                            if let mounted = self.mountedPageViews[slot.key] {
                                mounted.applyRenderedSurface(surf, zoomScale: outZoom)
                            } else {
                                PageRasterCache.shared.recycleSurface(surf)
                            }
                        } else if let cgImg = outCGImage {
                            self.mountedPageViews[slot.key]?.applyRenderedCGImage(cgImg, zoomScale: outZoom)
                        }
                        if self.isTabActive && !self.isRebuildingPages {
                            let curZoom = max(0.1, self.scrollView.zoomScale)
                            let curVisRect = CGRect(
                                x: self.scrollView.contentOffset.x / curZoom,
                                y: self.scrollView.contentOffset.y / curZoom,
                                width: self.scrollView.bounds.width / curZoom,
                                height: self.scrollView.bounds.height / curZoom
                            )
                            let curVis = self.visibleIndexRange(for: curVisRect)
                            let settledNow = isSettled && self.scrollVelocityPtsPerSec < 50
                            if settledNow || !self.deferredDueToVelocity {
                                self.pumpNextVisibleRenderIfNeeded(
                                    visRange: curVis,
                                    visibleInDoc: curVisRect,
                                    zoom: curZoom,
                                    isSettled: settledNow
                                )
                            }
                        }
                    }
                }
                return
            }
        }

        // All visible base pages are rendered — opportunistically warm ONLY Page N+1 from SSD into RAM (0% PDF decode CPU!)
        if isSettled && powerBudget.allowOffscreenPrefetch && visRange.upperBound < pageSlots.count {
            let nextSlot = pageSlots[visRange.upperBound]
            let nextKey = pageCacheKey(for: nextSlot.key, mode: currentReadingMode, quality: quality)
            prefetchQueue.async {
                PageRasterCache.shared.warmFromSSDIntoRAMIfPresent(key: nextKey)
            }
        }

        // If settled & zoomed in (>1.32x), sharpen ONLY the visible crop!
        if isSettled && isZoomedIn && powerBudget.allowZoomCropUpgrades {
            pumpZoomDetailIfNeeded(visRange: visRange, visibleInDoc: visibleInDoc, zoom: zoom)
        }
    }

    /// Viewport-clipped Zoom Detail Coordinator: renders ONLY the visible screen crop of zoomed pages (<= 1.4 MP)
    /// into a zero-copy `IOSurface` overlay, avoiding 4.2 MP full-page re-rasterization!
    private func pumpZoomDetailIfNeeded(visRange: Range<Int>, visibleInDoc: CGRect, zoom: CGFloat) {
        guard zoomDetailRenderingKeys.isEmpty else { return }
        let visibleMidY = visibleInDoc.midY
        var targetIdx: Int? = nil
        var targetCrop: CGRect = .zero
        var bestDist: CGFloat = .greatestFiniteMagnitude

        for idx in visRange {
            guard idx >= 0 && idx < pageSlots.count else { continue }
            let slot = pageSlots[idx]
            guard let pv = mountedPageViews[slot.key], !pv.isTemplateOnly, pv.isRendered else { continue }
            let pFrame = pageFrames[idx]
            let visInPage = visibleInDoc.intersection(pFrame).offsetBy(dx: -pFrame.minX, dy: -pFrame.minY)
            guard !visInPage.isNull, visInPage.width > 12, visInPage.height > 12 else { continue }

            // Check if existing zoom detail already covers the visible crop at matching scale
            let scaleMatches = pv.zoomDetailScale > 0 && abs(pv.zoomDetailScale - zoom) / pv.zoomDetailScale < 0.16
            let cropCovers = !pv.zoomDetailCropRect.isEmpty && pv.zoomDetailCropRect.contains(visInPage.insetBy(dx: 4, dy: 4))
            if scaleMatches && cropCovers { continue }

            let paddedCrop = visInPage.insetBy(dx: -36, dy: -36).intersection(CGRect(origin: .zero, size: slot.size))
            guard !paddedCrop.isNull, paddedCrop.width > 12, paddedCrop.height > 12 else { continue }

            let dist = abs(pFrame.midY - visibleMidY)
            if dist < bestDist {
                bestDist = dist
                targetIdx = idx
                targetCrop = paddedCrop
            }
        }

        guard let idx = targetIdx else { return }
        let slot = pageSlots[idx]
        zoomDetailRenderingKeys.insert(slot.key)
        let gen = layoutGeneration
        let mode = currentReadingMode
        let fallbackPDFDoc = lazyPDFDoc
        let dScale = min(cachedDisplayScale, 2.0)

        renderQueue.async { [weak self] in
            guard let self else { return }
            self.renderWindowLock.lock()
            let stillRelevant = (self.activeLayoutGenSnapshot == gen) && self.activeRenderWindow.contains(idx)
            self.renderWindowLock.unlock()
            guard stillRelevant else {
                DispatchQueue.main.async {
                    if self.layoutGeneration == gen {
                        self.zoomDetailRenderingKeys.remove(slot.key)
                    }
                }
                return
            }
            let cgDoc = self.acquireRenderQueueCGDoc(incrementColdDecode: true)
            let cropSurf = PageCanvasView.renderCropSurface(
                slot: slot,
                cropRect: targetCrop,
                cgPDFDoc: cgDoc,
                pdfDoc: fallbackPDFDoc,
                zoomScale: zoom,
                maxPixels: 1_400_000 * PowerGovernor.shared.budget.pixelAreaMultiplier,
                readingMode: mode,
                displayScale: dScale
            )
            DispatchQueue.main.async {
                guard self.layoutGeneration == gen else { return }
                self.zoomDetailRenderingKeys.remove(slot.key)
                let curZoom = max(0.1, self.scrollView.zoomScale)
                if let cropSurf, self.baseFitScale > 0, curZoom > self.baseFitScale * 1.25 {
                    self.mountedPageViews[slot.key]?.applyZoomDetail(cropSurf, cropRect: targetCrop, zoomScale: zoom)
                    if self.isTabActive && !self.isRebuildingPages && self.scrollVelocityPtsPerSec < 50 {
                        let curVisRect = CGRect(
                            x: self.scrollView.contentOffset.x / curZoom,
                            y: self.scrollView.contentOffset.y / curZoom,
                            width: self.scrollView.bounds.width / curZoom,
                            height: self.scrollView.bounds.height / curZoom
                        )
                        let curVis = self.visibleIndexRange(for: curVisRect)
                        self.pumpZoomDetailIfNeeded(visRange: curVis, visibleInDoc: curVisRect, zoom: curZoom)
                    }
                }
            }
        }
    }

    // MARK: - Page Management & Bookmarks

    func insertBlankPage(after slotIndex: Int, template: PaperTemplate) {
        clearLassoSelection(commitFirst: true)
        let ref = pageSlots[safe: max(0, min(pageSlots.count - 1, slotIndex))]
        let defSz = pdfPageSizes.first ?? CGSize(width: 595, height: 842)
        let w = Double(ref?.size.width ?? defSz.width)
        let h = Double(ref?.size.height ?? defSz.height)
        let pos = InkDocument.placeBlankTree(after: ref)
        let blank = BlankPage(
            id: InkStroke.newID(),
            anchor: pos.anchor,
            parent: pos.parent,
            ord: 0,
            w: w,
            h: h,
            t: pos.t,
            src: nil,
            pattern: template.rawValue
        )
        inkDoc.blanks[blank.id] = blank
        inkDoc.layoutBlanks()
        pushUndo(.addBlank(blank: blank, strokes: []))
        rebuildPageViews(focusKey: InkDocument.blankKey(blank.id))
        scheduleSave()
        toolState.showToast("Added \(template.title) page")
    }

    func duplicatePage(at slotIndex: Int) {
        clearLassoSelection(commitFirst: true)
        guard let slot = pageSlots[safe: slotIndex] else { return }
        let pos = InkDocument.placeBlankTree(after: slot)
        let blank = BlankPage(
            id: InkStroke.newID(),
            anchor: pos.anchor,
            parent: pos.parent,
            ord: 0,
            w: Double(slot.size.width),
            h: Double(slot.size.height),
            t: pos.t,
            src: slot.effectivePDFPageNumber,
            pattern: slot.blank?.pattern
        )
        inkDoc.blanks[blank.id] = blank
        inkDoc.layoutBlanks()

        let srcStrokes = inkDoc.pages[slot.key] ?? []
        let copiedStrokes: [InkStroke] = srcStrokes.map { s in
            var c = s
            c.id = InkStroke.newID()
            return c
        }
        if !copiedStrokes.isEmpty {
            inkDoc.pages[InkDocument.blankKey(blank.id)] = copiedStrokes
        }
        let srcTexts = inkDoc.texts[slot.key] ?? []
        if !srcTexts.isEmpty {
            let copiedTexts: [InkTextBox] = srcTexts.map { tb in
                var c = tb
                c.id = InkStroke.newID()
                return c
            }
            inkDoc.texts[InkDocument.blankKey(blank.id)] = copiedTexts
        }
        pushUndo(.addBlank(blank: blank, strokes: copiedStrokes))
        rebuildPageViews(focusKey: InkDocument.blankKey(blank.id))
        scheduleSave()
        toolState.showToast("Page duplicated")
    }

    func deletePage(at slotIndex: Int) {
        clearLassoSelection(commitFirst: true)
        guard pageSlots.count > 1, let slot = pageSlots[safe: slotIndex] else {
            toolState.showToast("Cannot delete the last page")
            return
        }
        let focusAfter = pageSlots[safe: max(0, slotIndex - 1)]?.key
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        if let blank = slot.blank {
            let strokes = inkDoc.pages[slot.key] ?? []
            inkDoc.blanks.removeValue(forKey: blank.id)
            inkDoc.pages.removeValue(forKey: slot.key)
            inkDoc.pinnedPages.removeValue(forKey: slot.key)
            inkDoc.deleted[blank.id] = nowMs
            jumpBackStack.removeEntries(bookRelativePath: relativePath, pageKey: slot.key)
            toolState.hud.jumpBackPageNumber = jumpBackStack.peek?.pageNumber
            pushUndo(.deleteBlank(blank: blank, strokes: strokes))
            rebuildPageViews(focusKey: focusAfter)
            scheduleSave()
            toolState.showToast("Page deleted (Undo to restore)")
        } else if let pdfN = slot.pdfN {
            inkDoc.removed[String(pdfN)] = PageMark(on: true, t: nowMs)
            if inkDoc.pinnedPages[slot.key]?.on == true {
                inkDoc.pinnedPages[slot.key] = PageMark(on: false, t: nowMs)
            }
            jumpBackStack.removeEntries(bookRelativePath: relativePath, pageKey: slot.key)
            toolState.hud.jumpBackPageNumber = jumpBackStack.peek?.pageNumber
            pushUndo(.setRemoved(pdfN: pdfN, newRemoved: true))
            rebuildPageViews(focusKey: focusAfter)
            scheduleSave()
            toolState.showToast("Page hidden (Restore in Overview)")
        }
    }

    func restoreAllRemovedPages() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var restored = 0
        for (k, mark) in inkDoc.removed where mark.on {
            inkDoc.removed[k] = PageMark(on: false, t: nowMs)
            restored += 1
        }
        guard restored > 0 else { return }
        rebuildPageViews(focusKey: nil)
        scheduleSave()
        toolState.showToast("Restored \(restored) page\(restored == 1 ? "" : "s")")
    }

    func toggleBookmarkForCurrentPage() {
        guard let slot = pageSlots[safe: toolState.currentPage - 1] else { return }
        toggleBookmark(for: slot.key)
    }

    func toggleBookmark(for pageKey: String) {
        let nowOn = !inkDoc.isBookmarked(pageKey)
        let prev = inkDoc.bookmarks[pageKey]
        inkDoc.bookmarks[pageKey] = PageMark(
            on: nowOn,
            t: Int64(Date().timeIntervalSince1970 * 1000),
            title: prev?.title,
            tag: prev?.tag
        )
        syncDocumentMetadataToUI()
        scheduleSave()
        toolState.showToast(nowOn ? "Page bookmarked" : "Bookmark removed")
    }

    func clearCurrentPageStrokes() {
        clearLassoSelection(commitFirst: true)
        guard let slot = pageSlots[safe: toolState.currentPage - 1],
              let existing = inkDoc.pages[slot.key], !existing.isEmpty else {
            toolState.showToast("Page is already clear")
            return
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        for s in existing { inkDoc.deleted[s.id] = nowMs }
        inkDoc.pages.removeValue(forKey: slot.key)
        pageView(forKey: slot.key)?.setStrokes([])
        pushUndo(.strokes(pageKey: slot.key, added: [], removed: existing))
        scheduleSave()
        toolState.showToast("Cleared page writing")
    }


    // MARK: - Hobonichi Techo Weeks Navigation & Auto-Expansion

    func pageTitleAndTag(for slot: PageSlot) -> (title: String, tag: String) {
        DocumentNoteSearch.getPageTitleAndTag(for: slot, in: inkDoc)
    }

    func searchNotesAndTags(_ query: String) -> [NoteSearchHit] {
        DocumentNoteSearch.search(query: query, doc: inkDoc, slots: pageSlots, isHobonichi: isHoboDoc)
    }

    func namedNoteEntriesForPalette() -> [NoteSearchHit] {
        DocumentNoteSearch.namedEntries(doc: inkDoc, slots: pageSlots, isHobonichi: isHoboDoc)
    }

    // MARK: - Study Superpowers (Tape, Layers, Extended Margin, Pinned Pages, Annotated Filter)

    func annotatedPageKeys() -> Set<String> {
        inkDoc.annotatedPageKeys(slots: pageSlots)
    }

    func isPinned(forKey key: String) -> Bool {
        inkDoc.isPinned(key)
    }

    func hasExtendedMargin(forKey key: String) -> Bool {
        inkDoc.extendedMargins[key]?.enabled == true
    }

    private func currentNewAnnotationLayerID() -> String? {
        guard !inkDoc.layers.isEmpty else { return nil }
        let lid = toolState.activeLayerID
        if lid == StudyToolsEngine.defaultLayerID { return nil }
        return inkDoc.layers.contains(where: { $0.id == lid }) ? lid : nil
    }

    func revealAllTapeOnCurrentPage() {
        setAllTapeOnCurrentPage(revealed: true)
    }

    func coverAllTapeOnCurrentPage() {
        setAllTapeOnCurrentPage(revealed: false)
    }

    private func setAllTapeOnCurrentPage(revealed: Bool) {
        guard let slot = pageSlots[safe: toolState.currentPage - 1] else { return }
        let prev = inkDoc.tapes[slot.key] ?? []
        guard StudyToolsEngine.setAllTapeRevealed(revealed, onPageKey: slot.key, in: &inkDoc) > 0 else {
            toolState.showToast(revealed ? "No covered tape on page" : "No revealed tape on page")
            return
        }
        let next = inkDoc.tapes[slot.key] ?? []
        pageView(forKey: slot.key)?.setTapes(next)
        pushUndo(.tapes(pageKey: slot.key, added: next, removed: prev))
        scheduleSave()
        toolState.showToast(revealed ? "Revealed all tape" : "Covered all tape")
    }

    func toggleExtendedMarginOnCurrentPage() {
        toggleExtendedMargin(forSlotIndex: toolState.currentPage - 1)
    }

    func toggleExtendedMargin(forSlotIndex slotIndex: Int) {
        guard let slot = pageSlots[safe: slotIndex] else { return }
        let on = StudyToolsEngine.toggleExtendedMargin(forPageKey: slot.key, in: &inkDoc)
        rebuildPageViews(focusKey: slot.key)
        scheduleSave()
        toolState.showToast(on ? "Extended right margin (+40%)" : "Margin reset")
    }

    func togglePinForCurrentPage() {
        togglePin(forSlotIndex: toolState.currentPage - 1)
    }

    func togglePin(forSlotIndex slotIndex: Int) {
        guard let slot = pageSlots[safe: slotIndex] else { return }
        let nowPinned = StudyToolsEngine.togglePinnedPage(forPageKey: slot.key, in: &inkDoc)
        syncDocumentMetadataToUI()
        scheduleSave()
        toolState.showToast(nowPinned ? "Page pinned" : "Page unpinned")
    }

    func addLayer(name: String) {
        let layer = StudyToolsEngine.addLayer(name: name, to: &inkDoc)
        toolState.activeLayerID = layer.id
        syncDocumentMetadataToUI()
        scheduleSave()
    }

    func toggleLayerVisibility(id: String) {
        StudyToolsEngine.toggleLayerVisibility(id: id, in: &inkDoc)
        refreshAllMountedStudyOverlays()
        syncDocumentMetadataToUI()
        scheduleSave()
    }

    func deleteLayer(id: String, moveContents: Bool = true) {
        StudyToolsEngine.deleteLayer(id: id, moveContentsToFallback: moveContents, in: &inkDoc)
        toolState.activeLayerID = inkDoc.layers.first?.id ?? StudyToolsEngine.defaultLayerID
        refreshAllMountedStudyOverlays()
        syncDocumentMetadataToUI()
        scheduleSave()
    }

    func setActiveLayer(id: String) {
        _ = StudyToolsEngine.ensureDefaultLayerIfEmpty(in: &inkDoc)
        toolState.activeLayerID = id
        syncDocumentMetadataToUI()
    }

    func refreshAllMountedStudyOverlays() {
        for (key, pv) in mountedPageViews {
            let visStrokes = StudyToolsEngine.visibleStrokes(forPageKey: key, in: inkDoc)
            let visTexts = StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: inkDoc)
            pv.setStrokes(visStrokes)
            pv.setTextBoxes(visTexts, hiddenID: (activeTextEditor?.pageKey == key) ? activeTextEditor?.originalBox?.id : nil)
            pv.setTapes(inkDoc.tapes[key] ?? [])
        }
    }

    func presentQuickLayersAlert() {
        _ = StudyToolsEngine.ensureDefaultLayerIfEmpty(in: &inkDoc)
        syncDocumentMetadataToUI()
        let alert = UIAlertController(title: "Layers", message: "Tap a layer to toggle visibility, or add a new layer.", preferredStyle: .actionSheet)
        for ly in inkDoc.layers.sorted(by: { $0.order < $1.order }) {
            let mark = ly.visible ? "👁 " : "○ "
            let active = (ly.id == toolState.activeLayerID) ? " (Active)" : ""
            alert.addAction(UIAlertAction(title: "\(mark)\(ly.name)\(active)", style: .default) { [weak self] _ in
                self?.toggleLayerVisibility(id: ly.id)
            })
        }
        alert.addAction(UIAlertAction(title: "+ Add Layer…", style: .default) { [weak self] _ in
            guard let self else { return }
            let prompt = UIAlertController(title: "New Layer", message: nil, preferredStyle: .alert)
            prompt.addTextField { $0.placeholder = "Layer name (e.g. Exam Prep)" }
            prompt.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            prompt.addAction(UIAlertAction(title: "Add", style: .default) { [weak self, weak prompt] _ in
                self?.addLayer(name: prompt?.textFields?.first?.text ?? "")
            })
            self.present(prompt, animated: true)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = alert.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: 100, width: 1, height: 1)
        }
        present(alert, animated: true)
    }

    func presentNamePageAlert(forSlotIndex slotIndex: Int? = nil) {
        let idx = slotIndex ?? (toolState.currentPage - 1)
        guard let slot = pageSlots[safe: idx] else { return }
        let existing = DocumentNoteSearch.getPageTitleAndTag(for: slot, in: inkDoc)

        let alert = UIAlertController(
            title: "Name / Tag Page \(idx + 1)",
            message: "Appears in Search, Bookmarks, Command Palette, and the Hobonichi Master Index.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "Page title (e.g. Cardiology Summary)"
            tf.text = existing.title
            tf.autocapitalizationType = .sentences
            tf.clearButtonMode = .whileEditing
        }
        alert.addTextField { tf in
            tf.placeholder = "#tags (e.g. #study #exam)"
            tf.text = existing.tag
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self, let fields = alert?.textFields else { return }
            let newTitle = fields.first?.text ?? ""
            let newTag = fields.count > 1 ? (fields[1].text ?? "") : ""
            DocumentNoteSearch.setPageTitleAndTag(title: newTitle, tag: newTag, for: slot, in: &self.inkDoc)
            self.syncDocumentMetadataToUI()
            self.scheduleSave()
            self.toolState.showToast("Page updated")
        })
        if let presenter = presentedViewController {
            presenter.present(alert, animated: true)
        } else {
            present(alert, animated: true)
        }
    }

    func appendQuickCaptureInMemory(_ text: String) {
        let res = HobonichiEngine.appendQuickCapture(text, into: &inkDoc)
        if res.addedSpreads {
            inkDoc.layoutBlanks()
            rebuildPageViews(focusKey: nil)
        } else {
            pageView(forKey: res.targetKey)?.setTextBoxes(StudyToolsEngine.visibleTextBoxes(forPageKey: res.targetKey, in: inkDoc))
            syncDocumentMetadataToUI()
        }
        scheduleSave()
        toolState.showToast("Captured to today's journal")
    }

    private func handleHoboTapTarget(_ target: HoboTapTarget) {
        switch target {
        case .index:
            jumpToHoboIndex()
        case .slotKey(let key):
            if let idx = pageSlots.firstIndex(where: { $0.key == key }) {
                jumpToPage(idx + 1, animated: true)
            }
        case .month(let ym):
            if let mIdx = pageSlots.firstIndex(where: { $0.blank?.kind == "hobo-month" && $0.blank?.ym == ym }) {
                jumpToPage(mIdx + 1, animated: true)
                return
            }
            if let wIdx = pageSlots.firstIndex(where: { $0.blank?.kind == "hobo-week" && ($0.blank?.monday ?? "").hasPrefix(ym) }) {
                jumpToPage(wIdx + 1, animated: true)
                return
            }
            let added = HobonichiEngine.buildPlannerEntries(
                startDate: HobonichiEngine.parseDate(ym),
                numWeeks: 1,
                existingBlanks: inkDoc.blanks,
                startNotePages: 0
            )
            if !added.isEmpty {
                for b in added { inkDoc.blanks[b.id] = b }
                inkDoc.layoutBlanks()
                rebuildPageViews(focusKey: InkDocument.blankKey("hm-\(ym)"))
                scheduleSave()
            }
        }
    }

    func jumpToHoboIndex() {
        guard isHoboDoc else { return }
        if let cur = pageSlots[safe: toolState.currentPage - 1], cur.blank?.anchor == 1 {
            lastHoboPlannerKey = cur.key
        }
        jumpToPage(1, animated: true)
    }

    func jumpToHoboCurrentWeek() {
        guard isHoboDoc else { return }
        let monStr = HobonichiEngine.dateStr(HobonichiEngine.mondayOf(Date()))
        let targetKey = InkDocument.blankKey("hw-\(monStr)")
        if let idx = pageSlots.firstIndex(where: { $0.key == targetKey }) {
            lastHoboPlannerKey = targetKey
            jumpToPage(idx + 1, animated: true)
            return
        }
        // Auto-expand current week + next 4 weeks so "This Week" always lands on today's spread!
        let added = HobonichiEngine.buildPlannerEntries(
            startDate: Date(),
            numWeeks: 4,
            existingBlanks: inkDoc.blanks,
            startNotePages: 0
        )
        if !added.isEmpty {
            for b in added { inkDoc.blanks[b.id] = b }
            inkDoc.layoutBlanks()
            rebuildPageViews(focusKey: targetKey)
            scheduleSave()
            toolState.showToast("Expanded journal to this week")
        }
    }

    func toggleHoboNotesRibbon() {
        guard isHoboDoc else { return }
        let curSlot = pageSlots[safe: toolState.currentPage - 1]
        let onNotes = (curSlot?.pdfN == 2 || curSlot?.blank?.kind == "hobo-notes")
        if onNotes {
            if let key = lastHoboPlannerKey, let idx = pageSlots.firstIndex(where: { $0.key == key }) {
                jumpToPage(idx + 1, animated: true)
            } else {
                jumpToHoboCurrentWeek()
            }
        } else {
            if let cur = curSlot, cur.blank?.anchor == 1 {
                lastHoboPlannerKey = cur.key
            }
            if let notesIdx = pageSlots.firstIndex(where: { $0.pdfN == 2 || $0.blank?.kind == "hobo-notes" }) {
                jumpToPage(notesIdx + 1, animated: true)
            }
        }
    }

    func expandHoboWeeks(_ count: Int) {
        guard isHoboDoc else { return }
        var latestDate = HobonichiEngine.mondayOf(Date())
        for b in inkDoc.blanks.values where b.kind == "hobo-week" {
            let d = HobonichiEngine.parseDate(b.monday)
            if d > latestDate { latestDate = d }
        }
        let nextStart = HobonichiEngine.calendar.date(byAdding: .day, value: 7, to: latestDate) ?? latestDate
        let added = HobonichiEngine.buildPlannerEntries(
            startDate: nextStart,
            numWeeks: count,
            existingBlanks: inkDoc.blanks,
            startNotePages: 0
        )
        guard !added.isEmpty else { return }
        for b in added { inkDoc.blanks[b.id] = b }
        inkDoc.layoutBlanks()
        let firstNewKey = InkDocument.blankKey(added[0].id)
        rebuildPageViews(focusKey: firstNewKey)
        scheduleSave()
        toolState.showToast("Added +\(count) weeks to journal")
    }

    func addHoboBackNotesPage() {
        guard isHoboDoc else { return }
        var maxNum = 1
        for b in inkDoc.blanks.values where b.kind == "hobo-notes" {
            if let n = b.noteNum, n > maxNum { maxNum = n }
        }
        let nextNum = maxNum + 1
        let id = "hn-\(nextNum)-\(Int(Date().timeIntervalSince1970) % 10000)"
        var b = BlankPage(
            id: id,
            anchor: 2,
            parent: "2",
            ord: nextNum,
            w: Double(HobonichiEngine.pageWidth),
            h: Double(HobonichiEngine.pageHeight),
            t: Int64(1000 + nextNum)
        )
        b.kind = "hobo-notes"
        b.noteNum = nextNum
        inkDoc.blanks[b.id] = b
        inkDoc.layoutBlanks()
        let key = InkDocument.blankKey(b.id)
        rebuildPageViews(focusKey: key)
        scheduleSave()
        toolState.showToast("Added Back Notes N-\(nextNum)")
    }


    // MARK: - PDF Outline (Table of Contents) & Text Search

    func extractPDFOutlineAsync(completion: @escaping ([PDFOutlineEntry]) -> Void) {
        let keyIndexMap = slotIndexByKey
        let totalSlots = pageSlots.count
        let url = pdfURL
        let existingDoc = lazyPDFDoc
        searchQueue.async {
            let doc = existingDoc ?? PDFDocument(url: url)
            guard let doc, let root = doc.outlineRoot else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            var out: [PDFOutlineEntry] = []
            var counter = 0
            func walk(_ node: PDFOutline, depth: Int) {
                let count = node.numberOfChildren
                for i in 0..<count {
                    guard let child = node.child(at: i) else { continue }
                    let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let destPage = child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page
                    if !label.isEmpty, let page = destPage {
                        let pdfIdx = doc.index(for: page)
                        if pdfIdx != NSNotFound {
                            let pdfN = pdfIdx + 1
                            let slotIdx = keyIndexMap[String(pdfN)] ?? min(max(0, pdfIdx), max(0, totalSlots - 1))
                            counter += 1
                            out.append(PDFOutlineEntry(
                                id: "\(counter)-\(pdfN)",
                                title: label,
                                pageNumber: slotIdx + 1,
                                depth: min(depth, 3)
                            ))
                        }
                    }
                    if child.numberOfChildren > 0 && out.count < 800 {
                        walk(child, depth: depth + 1)
                    }
                }
            }
            walk(root, depth: 0)
            DispatchQueue.main.async { [weak self] in
                if self?.lazyPDFDoc == nil { self?.lazyPDFDoc = doc }
                completion(out)
            }
        }
    }

    func extractPDFOutline() -> [PDFOutlineEntry] {
        guard let doc = ensurePDFKitDocument(), let root = doc.outlineRoot else { return [] }
        var out: [PDFOutlineEntry] = []
        var counter = 0

        func walk(_ node: PDFOutline, depth: Int) {
            let count = node.numberOfChildren
            for i in 0..<count {
                guard let child = node.child(at: i) else { continue }
                let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let destPage = child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page
                if !label.isEmpty, let page = destPage {
                    let pdfIdx = doc.index(for: page)
                    if pdfIdx != NSNotFound {
                        let pdfN = pdfIdx + 1
                        let slotIdx = slotIndexByKey[String(pdfN)] ?? min(max(0, pdfIdx), max(0, pageSlots.count - 1))
                        counter += 1
                        out.append(PDFOutlineEntry(
                            id: "\(counter)-\(pdfN)",
                            title: label,
                            pageNumber: slotIdx + 1,
                            depth: min(depth, 3)
                        ))
                    }
                }
                if child.numberOfChildren > 0 && out.count < 800 {
                    walk(child, depth: depth + 1)
                }
            }
        }

        walk(root, depth: 0)
        return out
    }

    func searchPDFText(_ query: String, completion: @escaping ([PDFSearchHit]) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let doc = ensurePDFKitDocument() else {
            completion([])
            return
        }
        let keyIndexMap = slotIndexByKey
        let totalSlots = pageSlots.count
        searchQueue.async {
            let matches = doc.findString(trimmed, withOptions: [.caseInsensitive])
            var hits: [PDFSearchHit] = []
            var seenPages = Set<Int>()
            for (idx, sel) in matches.enumerated() {
                if hits.count >= 80 { break }
                guard let page = sel.pages.first else { continue }
                let pdfIdx = doc.index(for: page)
                guard pdfIdx != NSNotFound else { continue }
                let pdfN = pdfIdx + 1
                if seenPages.contains(pdfN) { continue }
                seenPages.insert(pdfN)

                let slotIdx = keyIndexMap[String(pdfN)] ?? min(max(0, pdfIdx), max(0, totalSlots - 1))
                let snippet: String
                if let ext = sel.copy() as? PDFSelection {
                    ext.extend(atStart: 28)
                    ext.extend(atEnd: 48)
                    snippet = (ext.string ?? trimmed)
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    snippet = sel.string ?? trimmed
                }
                hits.append(PDFSearchHit(id: "\(pdfN)-\(idx)", pageNumber: slotIdx + 1, snippet: snippet))
            }
            DispatchQueue.main.async {
                completion(hits)
            }
        }
    }

    // MARK: - Thumbnails & Share / Export

    func cancelOverviewThumbnails() {
        overviewGenLock.lock()
        overviewThumbGeneration &+= 1
        overviewGenLock.unlock()
    }

    @discardableResult
    func renderThumbnailAsync(for slot: PageSlot, targetWidth: CGFloat, completion: @escaping (UIImage?) -> Void) -> OverviewThumbToken {
        overviewGenLock.lock()
        let gen = overviewThumbGeneration
        overviewGenLock.unlock()

        let token = OverviewThumbToken()
        let doc = lazyPDFDoc
        let strokes = inkDoc.pages[slot.key] ?? []
        let tBoxes = inkDoc.texts[slot.key] ?? []
        let hDoc = inkDoc
        let hSlots = pageSlots
        let hobo = isHoboDoc
        let scale = max(0.25, targetWidth / max(1, slot.size.width))
        let url = pdfURL

        overviewThumbQueue.async { [weak self] in
            guard let self, !token.isCancelled else { return }
            self.overviewGenLock.lock()
            let valid = (self.overviewThumbGeneration == gen)
            self.overviewGenLock.unlock()
            guard valid else { return }

            self.overviewThumbColdCount += 1
            if self.overviewThumbColdCount >= 60 {
                self.overviewThumbCGDoc = nil
                self.overviewThumbColdCount = 0
            }
            if self.overviewThumbCGDoc == nil {
                self.overviewThumbCGDoc = CGPDFDocument(url as CFURL)
            }
            let img = PageCanvasView.renderCompositeImage(
                slot: slot,
                cgPDFDoc: self.overviewThumbCGDoc,
                pdfDoc: doc,
                strokes: strokes,
                textBoxes: tBoxes,
                scale: scale,
                hoboDoc: hDoc,
                hoboAllSlots: hSlots,
                isHobo: hobo
            )
            DispatchQueue.main.async {
                guard !token.isCancelled else { return }
                completion(img)
            }
        }
        return token
    }

    func exportCurrentPagePNG() {
        commitActiveTextBox()
        clearLassoSelection(commitFirst: true)
        guard let slot = pageSlots[safe: toolState.currentPage - 1] else { return }
        let strokes = inkDoc.pages[slot.key] ?? []
        let tBoxes = inkDoc.texts[slot.key] ?? []
        let doc = lazyPDFDoc
        let hDoc = inkDoc
        let hSlots = pageSlots
        let hobo = isHoboDoc
        let pageNum = toolState.currentPage
        let baseName = pdfURL.deletingPathExtension().lastPathComponent
        toolState.showToast("Rendering PNG…")
        renderQueue.async { [weak self] in
            guard let self else { return }
            let cgDoc = self.acquireRenderQueueCGDoc(incrementColdDecode: false)
            let img = PageCanvasView.renderCompositeImage(slot: slot, cgPDFDoc: cgDoc, pdfDoc: doc, strokes: strokes, textBoxes: tBoxes, scale: 2.0, hoboDoc: hDoc, hoboAllSlots: hSlots, isHobo: hobo)
            guard let data = img.pngData() else { return }
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(baseName) - Page \(pageNum).png")
            do {
                try data.write(to: outURL, options: .atomic)
                DispatchQueue.main.async {
                    self.presentShareSheet(items: [outURL])
                }
            } catch {
                DispatchQueue.main.async { self.toolState.showToast("PNG export failed") }
            }
        }
    }

    func exportAnnotatedPDF() {
        commitActiveTextBox()
        clearLassoSelection(commitFirst: true)
        if isDirty || hasUncompactedWAL {
            saveNow(flushDriveImmediately: false, forceFullCompaction: true)
        }
        let slots = pageSlots
        guard !slots.isEmpty else { return }
        let doc = lazyPDFDoc
        let hDoc = inkDoc
        let hobo = isHoboDoc
        let pagesCopy = inkDoc.pages
        let textsCopy = inkDoc.texts
        let baseName = pdfURL.deletingPathExtension().lastPathComponent
        toolState.showToast("Exporting PDF (\(slots.count) pages)…")
        renderQueue.async { [weak self] in
            guard let self else { return }
            let cgDoc = self.acquireRenderQueueCGDoc(incrementColdDecode: false)
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(baseName) (Annotated).pdf")
            let firstBounds = CGRect(origin: .zero, size: slots[0].size)
            let renderer = UIGraphicsPDFRenderer(bounds: firstBounds)
            do {
                try renderer.writePDF(to: outURL) { pdfCtx in
                    for slot in slots {
                        let pageRect = CGRect(origin: .zero, size: slot.size)
                        pdfCtx.beginPage(withBounds: pageRect, pageInfo: [:])
                        let cg = pdfCtx.cgContext
                        PageCanvasView.drawSlotBackground(slot: slot, cgPDFDoc: cgDoc, pdfDoc: doc, in: cg, hoboDoc: hDoc, hoboAllSlots: slots, isHobo: hobo)
                        if let strokes = pagesCopy[slot.key], !strokes.isEmpty {
                            PageCanvasView.drawStrokes(strokes, in: cg)
                        }
                        if let tBoxes = textsCopy[slot.key], !tBoxes.isEmpty {
                            PageCanvasView.drawTextBoxes(tBoxes, in: cg)
                        }
                    }
                }
                DispatchQueue.main.async {
                    self.presentShareSheet(items: [outURL])
                }
            } catch {
                DispatchQueue.main.async { self.toolState.showToast("PDF export failed") }
            }
        }
    }

    private func presentShareSheet(items: [Any]) {
        let avc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = avc.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: 76, width: 1, height: 1)
            pop.permittedArrowDirections = .up
        }
        present(avc, animated: true)
    }


    // MARK: - Text Box Tool (Create, Inline Edit, Drag, Resize, Style, Duplicate, Delete)

    private func syncTextBoxUIState() {
        let active = (activeTextEditor != nil)
        DispatchQueue.main.async {
            self.toolState.hasActiveTextBox = active
        }
    }

    @objc private func handleTextToolTap(_ gr: UITapGestureRecognizer) {
        guard gr.state == .ended else { return }

        // If an editor is open and user tapped inside it, let UITextView handle cursor placement
        if let ed = activeTextEditor {
            let ptInEd = gr.location(in: ed)
            if ed.bounds.insetBy(dx: -16, dy: -16).contains(ptInEd) {
                return
            }
            // Tapped outside the open text box -> commit it cleanly!
            commitActiveTextBox()
            if toolState.tool != .text { return }
        }

        guard toolState.tool == .text else { return }
        let docPt = gr.location(in: documentContainer)
        let idx = firstPageIndex(withMaxYAtLeast: docPt.y)
        guard idx < pageFrames.count, pageFrames[idx].contains(docPt) else { return }
        let pv = mountPageView(at: idx)
        let frame = pageFrames[idx]
        let localPt = CGPoint(x: docPt.x - frame.minX, y: docPt.y - frame.minY)

        // Check if user tapped an existing visible text box on this page (skip hidden layers!)
        let existing = StudyToolsEngine.visibleTextBoxes(forPageKey: pv.pageKey, in: inkDoc)
        for tb in existing.reversed() {
            if tb.measuredRect().insetBy(dx: -8, dy: -8).contains(localPt) {
                openTextBoxEditor(for: tb, original: tb, on: pv, pageFrame: frame)
                return
            }
        }

        // Otherwise create a brand new text box snapped cleanly to the page's printed line grid!
        let slot = pageSlots[idx]
        let placement = TemplateLineGrid.placement(for: localPt, slot: slot, isHobonichi: isHoboDoc)
        let fresh = InkTextBox(
            x: Double(placement.origin.x),
            y: Double(placement.origin.y),
            w: placement.width,
            text: "",
            fontSize: placement.recommendedFontSize ?? toolState.textSize,
            color: toolState.activeTextColorHex,
            fontName: toolState.textFont.rawValue,
            bold: toolState.textBold,
            bgColor: toolState.textBgHex.isEmpty ? nil : toolState.textBgHex,
            lineHeight: placement.lineHeight,
            layerId: currentNewAnnotationLayerID()
        )
        openTextBoxEditor(for: fresh, original: nil, on: pv, pageFrame: frame)
    }

    private func openTextBoxEditor(for box: InkTextBox, original: InkTextBox?, on pv: PageCanvasView, pageFrame: CGRect) {
        setScrollChromeHidden(false)
        commitActiveTextBox()
        clearLassoSelection(commitFirst: true)

        // Sync toolbar controls to the selected text box's properties
        if let idx = toolState.textColors.firstIndex(where: { $0.caseInsensitiveCompare(box.color) == .orderedSame }) {
            toolState.textColorIndex = idx
        }
        toolState.textSize = box.fontSize
        toolState.textFont = TextFontOption(rawValue: box.fontName ?? "sans") ?? .sans
        toolState.textBold = (box.bold == true)
        toolState.textBgHex = box.bgColor ?? ""

        let slot = slotIndexByKey[pv.pageKey].flatMap { pageSlots.indices.contains($0) ? pageSlots[$0] : nil }
        let editor = InlineTextBoxEditorView(
            pageKey: pv.pageKey,
            pageFrame: pageFrame,
            slot: slot,
            isHobonichi: isHoboDoc,
            box: box,
            originalBox: original
        )
        editor.onChanged = { [weak self] _ in
            // User is actively typing/moving text box -> never sync mid-typing!
            guard let self else { return }
            self.idleCheckTimer?.cancel()
            self.syncManager?.cancelScheduledSync(for: self.relativePath)
        }
        editor.onBoldToggled = { [weak self] isBold in
            self?.toolState.textBold = isBold
        }
        editor.onCommitRequested = { [weak self] in
            self?.commitActiveTextBox()
        }
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        syncManager?.cancelScheduledSync(for: relativePath)
        documentContainer.addSubview(editor)
        activeTextEditor = editor
        pv.setHiddenTextBoxID(original?.id)
        syncTextBoxUIState()
        editor.focusTextView()
    }

    func updateActiveTextBoxStyle() {
        guard let ed = activeTextEditor else { return }
        ed.box.color = toolState.activeTextColorHex
        ed.box.fontSize = toolState.textSize
        ed.box.fontName = toolState.textFont.rawValue
        ed.box.bold = toolState.textBold
        ed.box.bgColor = toolState.textBgHex.isEmpty ? nil : toolState.textBgHex
        ed.box.t = Int64(Date().timeIntervalSince1970 * 1000)
        ed.applyStyling()
    }

    func commitActiveTextBox() {
        guard let ed = activeTextEditor else { return }
        activeTextEditor = nil
        ed.resignFirstResponder()
        ed.removeFromSuperview()
        syncTextBoxUIState()
        if isTabActive {
            becomeFirstResponder()
        }

        let key = ed.pageKey
        let original = ed.originalBox
        var finalBox = ed.box
        let cleaned = finalBox.text.trimmingCharacters(in: .whitespacesAndNewlines)

        var list = inkDoc.texts[key] ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        if cleaned.isEmpty {
            // Empty box: discard if new, or delete if editing an existing box
            if let orig = original {
                list.removeAll { $0.id == orig.id }
                inkDoc.deleted[orig.id] = nowMs
                if list.isEmpty { inkDoc.texts.removeValue(forKey: key) }
                else { inkDoc.texts[key] = list }
                pageView(forKey: key)?.setTextBoxes(StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: inkDoc), hiddenID: nil)
                pushUndo(.texts(pageKey: key, added: [], removed: [orig]))
                scheduleSave()
            } else {
                pageView(forKey: key)?.setHiddenTextBoxID(nil)
            }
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
                inkDoc.texts[key] = list
                pageView(forKey: key)?.setTextBoxes(StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: inkDoc), hiddenID: nil)
                pushUndo(.texts(pageKey: key, added: [finalBox], removed: [orig]))
                scheduleSave()
            } else {
                pageView(forKey: key)?.setHiddenTextBoxID(nil)
            }
        } else {
            list.append(finalBox)
            inkDoc.texts[key] = list
            pageView(forKey: key)?.setTextBoxes(StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: inkDoc), hiddenID: nil)
            pushUndo(.texts(pageKey: key, added: [finalBox], removed: []))
            scheduleSave()
        }
    }

    func duplicateActiveTextBox() {
        guard let ed = activeTextEditor else { return }
        let key = ed.pageKey
        let pFrame = ed.pageFrame
        var copy = ed.box
        commitActiveTextBox()
        guard !copy.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let pv = pageView(forKey: key) else { return }
        copy.id = InkStroke.newID()
        copy.t = Int64(Date().timeIntervalSince1970 * 1000)
        copy.x = min(Double(pv.pageSize.width) - copy.w - 6, copy.x + 16)
        copy.y = min(Double(pv.pageSize.height) - 32, copy.y + 16)
        var list = inkDoc.texts[key] ?? []
        list.append(copy)
        inkDoc.texts[key] = list
        pv.setTextBoxes(StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: inkDoc))
        pushUndo(.texts(pageKey: key, added: [copy], removed: []))
        scheduleSave()
        openTextBoxEditor(for: copy, original: copy, on: pv, pageFrame: pFrame)
        toolState.showToast("Text box duplicated")
    }

    func deleteActiveTextBox() {
        guard let ed = activeTextEditor else { return }
        let key = ed.pageKey
        let orig = ed.originalBox
        activeTextEditor = nil
        ed.removeFromSuperview()
        syncTextBoxUIState()

        if let orig = orig {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            var list = inkDoc.texts[key] ?? []
            list.removeAll { $0.id == orig.id }
            inkDoc.deleted[orig.id] = nowMs
            if list.isEmpty { inkDoc.texts.removeValue(forKey: key) }
            else { inkDoc.texts[key] = list }
            pageView(forKey: key)?.setTextBoxes(StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: inkDoc), hiddenID: nil)
            pushUndo(.texts(pageKey: key, added: [], removed: [orig]))
            scheduleSave()
            toolState.showToast("Text box deleted")
        } else {
            pageView(forKey: key)?.setHiddenTextBoxID(nil)
        }
    }

    // MARK: - Lasso Operations (Called from Floating Action Bar & Pencil)

    private func syncLassoUIState() {
        let count = lassoSelection?.strokes.count ?? 0
        let hasClip = lassoClipboard != nil
        DispatchQueue.main.async {
            self.toolState.hasLassoSelection = count > 0
            self.toolState.lassoSelectedCount = count
            self.toolState.hasLassoClipboard = hasClip
        }
    }

    func clearLassoSelection(commitFirst: Bool = true) {
        if commitFirst { commitLassoTransformIfNeeded() }
        guard let sel = lassoSelection else {
            syncLassoUIState()
            return
        }
        lassoSelection = nil
        if let pv = pageView(forKey: sel.pageKey) {
            pv.setHiddenStrokeIDs([])
            pv.clearLiveOverlay()
        }
        syncLassoUIState()
    }

    private func commitLassoTransformIfNeeded() {
        guard var sel = lassoSelection, !sel.strokes.isEmpty, sel.hasTransform else {
            if var sel = lassoSelection {
                sel.tx = 0; sel.ty = 0; sel.scale = 1.0; sel.rotation = 0.0
                lassoSelection = sel
            }
            return
        }
        let selIds = Set(sel.strokes.map { $0.id })
        let list = inkDoc.pages[sel.pageKey] ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var removed: [InkStroke] = []
        var added: [InkStroke] = []

        let nextList: [InkStroke] = list.map { item in
            guard selIds.contains(item.id) else { return item }
            removed.append(item)
            inkDoc.deleted[item.id] = nowMs
            let moved = LassoMath.transformedStroke(
                item,
                pivot: sel.pivot,
                tx: sel.tx,
                ty: sel.ty,
                scale: sel.scale,
                rotation: sel.rotation
            )
            added.append(moved)
            return moved
        }

        inkDoc.pages[sel.pageKey] = nextList
        let newBox = LassoMath.combinedBox(of: added)
        sel.strokes = added
        sel.origBox = newBox
        sel.box = newBox
        sel.pivot = CGPoint(x: newBox.midX, y: newBox.midY)
        sel.tx = 0; sel.ty = 0; sel.scale = 1.0; sel.rotation = 0.0
        lassoSelection = sel

        if let pv = pageView(forKey: sel.pageKey) {
            pv.setStrokes(StudyToolsEngine.visibleStrokes(forPageKey: sel.pageKey, in: inkDoc), hiddenIDs: sel.hiddenStrokeIDs)
            pv.updateLasso(selection: sel, zoomScale: scrollView.zoomScale)
        }
        pushUndo(.strokes(pageKey: sel.pageKey, added: added, removed: removed))
        scheduleSave()
    }

    func lassoRecolor(hex: String) {
        commitLassoTransformIfNeeded()
        guard var sel = lassoSelection, !sel.strokes.isEmpty else { return }
        let selIds = Set(sel.strokes.map { $0.id })
        let list = inkDoc.pages[sel.pageKey] ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var removed: [InkStroke] = []
        var added: [InkStroke] = []

        let nextList: [InkStroke] = list.map { item in
            guard selIds.contains(item.id) else { return item }
            removed.append(item)
            inkDoc.deleted[item.id] = nowMs
            var copy = item
            copy.id = InkStroke.newID()
            copy.t = nowMs
            copy.color = hex
            added.append(copy)
            return copy
        }

        inkDoc.pages[sel.pageKey] = nextList
        sel.strokes = added
        lassoSelection = sel
        if let pv = pageView(forKey: sel.pageKey) {
            pv.setStrokes(StudyToolsEngine.visibleStrokes(forPageKey: sel.pageKey, in: inkDoc), hiddenIDs: sel.hiddenStrokeIDs)
            pv.updateLasso(selection: sel, zoomScale: scrollView.zoomScale)
        }
        pushUndo(.strokes(pageKey: sel.pageKey, added: added, removed: removed))
        scheduleSave()
    }

    func lassoCopy() {
        commitLassoTransformIfNeeded()
        guard let sel = lassoSelection, !sel.strokes.isEmpty else { return }
        lassoClipboard = LassoClipboard(
            center: CGPoint(x: sel.box.midX, y: sel.box.midY),
            width: sel.box.width,
            height: sel.box.height,
            strokes: sel.strokes
        )
        syncLassoUIState()
        toolState.showToast("Copied \(sel.strokes.count) stroke\(sel.strokes.count == 1 ? "" : "s") — tap page to paste")
    }

    func lassoCut() {
        lassoCopy()
        lassoDelete()
    }

    func lassoDuplicate() {
        commitLassoTransformIfNeeded()
        guard var sel = lassoSelection, !sel.strokes.isEmpty else { return }
        let offset: CGFloat = 14.0
        let added = sel.strokes.map { LassoMath.translatedCopy($0, dx: offset, dy: offset) }
        var list = inkDoc.pages[sel.pageKey] ?? []
        list.append(contentsOf: added)
        inkDoc.pages[sel.pageKey] = list

        let newBox = LassoMath.combinedBox(of: added)
        sel.strokes = added
        sel.origBox = newBox
        sel.box = newBox
        sel.pivot = CGPoint(x: newBox.midX, y: newBox.midY)
        sel.tx = 0; sel.ty = 0; sel.scale = 1.0; sel.rotation = 0.0
        lassoSelection = sel

        if let pv = pageView(forKey: sel.pageKey) {
            pv.setStrokes(list, hiddenIDs: sel.hiddenStrokeIDs)
            pv.updateLasso(selection: sel, zoomScale: scrollView.zoomScale)
        }
        pushUndo(.strokes(pageKey: sel.pageKey, added: added, removed: []))
        scheduleSave()
        toolState.showToast("Duplicated selection")
    }

    func lassoDelete() {
        commitLassoTransformIfNeeded()
        guard let sel = lassoSelection, !sel.strokes.isEmpty else { return }
        let selIds = Set(sel.strokes.map { $0.id })
        let list = inkDoc.pages[sel.pageKey] ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var removed: [InkStroke] = []
        var kept: [InkStroke] = []
        for item in list {
            if selIds.contains(item.id) {
                removed.append(item)
                inkDoc.deleted[item.id] = nowMs
            } else {
                kept.append(item)
            }
        }
        if kept.isEmpty { inkDoc.pages.removeValue(forKey: sel.pageKey) }
        else { inkDoc.pages[sel.pageKey] = kept }

        lassoSelection = nil
        if let pv = pageView(forKey: sel.pageKey) {
            pv.setStrokes(kept, hiddenIDs: [])
            pv.clearLiveOverlay()
        }
        syncLassoUIState()
        pushUndo(.strokes(pageKey: sel.pageKey, added: [], removed: removed))
        scheduleSave()
        toolState.showToast("Deleted selection")
    }

    private func pasteLassoClipboard(on pv: PageCanvasView, at pt: CGPoint) {
        guard let clip = lassoClipboard, !clip.strokes.isEmpty else { return }
        let dx = pt.x - clip.center.x
        let dy = pt.y - clip.center.y
        let added = clip.strokes.map { LassoMath.translatedCopy($0, dx: dx, dy: dy) }
        var list = inkDoc.pages[pv.pageKey] ?? []
        list.append(contentsOf: added)
        inkDoc.pages[pv.pageKey] = list

        let newBox = LassoMath.combinedBox(of: added)
        var sel = LassoSelection(pageKey: pv.pageKey)
        sel.mode = .none
        sel.strokes = added
        sel.origBox = newBox
        sel.box = newBox
        sel.pivot = CGPoint(x: newBox.midX, y: newBox.midY)
        lassoSelection = sel

        pv.setStrokes(list, hiddenIDs: sel.hiddenStrokeIDs)
        pv.updateLasso(selection: sel, zoomScale: scrollView.zoomScale)
        syncLassoUIState()
        pushUndo(.strokes(pageKey: pv.pageKey, added: added, removed: []))
        scheduleSave()
        toolState.showToast("Pasted selection")
    }

    // MARK: - Hardware 240Hz Pencil Input

    private func pageView(at docPoint: CGPoint) -> PageCanvasView? {
        let idx = firstPageIndex(withMaxYAtLeast: docPoint.y)
        guard idx < pageFrames.count, pageFrames[idx].contains(docPoint) else { return nil }
        return mountPageView(at: idx)
    }

    private func pageView(forKey key: String) -> PageCanvasView? {
        mountedPageViews[key]
    }

    private func localPoint(
        of touch: UITouch,
        in pageView: PageCanvasView,
        prev: InkPoint?,
        mutateState: Bool = true
    ) -> InkPoint {
        let p = touch.preciseLocation(in: pageView)
        let x = max(0, min(pageView.pageSize.width, p.x))
        let y = max(0, min(pageView.pageSize.height, p.y))
        let t = touch.timestamp

        let pressure: CGFloat
        if touch.maximumPossibleForce > 0 && touch.force > 0.0001 {
            // Hardware Apple Pencil pressure with fast 12ms anti-stairstep smoothing
            let rawP = max(0.08, min(1.0, touch.force / touch.maximumPossibleForce))
            if let prev = prev {
                let dt = max(1.0 / 240.0, min(0.05, t - prev.t))
                let alpha = CGFloat(1.0 - exp(-dt / 0.012))
                let smoothed = activeVelPressure + (rawP - activeVelPressure) * alpha
                if mutateState { activeVelPressure = smoothed }
                pressure = smoothed
            } else {
                if mutateState { activeVelPressure = rawP }
                pressure = rawP
            }
        } else if toolState.tool == .pen && toolState.penStyle != .ball {
            // Zoom-invariant Noteful-style velocity dynamics for 3rd-party styluses (consistent at 50% or 400% zoom!)
            if let prev = prev {
                let dt = max(1.0 / 240.0, min(0.05, t - prev.t))
                let zoom = max(0.5, scrollView.zoomScale)
                let screenSpeed = (hypot(x - prev.x, y - prev.y) * zoom) / CGFloat(dt)
                // Smoothstep curve: slow deliberate strokes (~40 pt/s) -> full nib (0.86); brisk flicks (~1150 pt/s) -> crisp taper (0.22)
                let u = max(0.0, min(1.0, (screenSpeed - 40.0) / 1110.0))
                let eased = u * u * (3.0 - 2.0 * u)
                let targetP = 0.86 - eased * 0.64
                // Time-constant exponential filter (tau = 28ms -> identical feel at 60Hz, 120Hz, & 240Hz!)
                let alpha = CGFloat(1.0 - exp(-dt / 0.028))
                let nextP = activeVelPressure + (targetP - activeVelPressure) * alpha
                if mutateState { activeVelPressure = nextP }
                pressure = nextP
            } else {
                if mutateState { activeVelPressure = 0.62 }
                pressure = 0.62
            }
        } else {
            pressure = 0.5
        }
        return InkPoint(x: x, y: y, p: pressure, t: t)
    }

    private func cancelHoldTimer() {
        holdTimer?.cancel()
        holdTimer = nil
    }

    private func scheduleHoldToShape(for pv: PageCanvasView) {
        cancelHoldTimer()
        guard toolState.holdToShape, toolState.tool == .pen || (toolState.tool == .highlighter && !toolState.hlStraight) else { return }
        guard snappedShape == nil, activePoints.count >= 10 else { return }
        let zoom = scrollView.zoomScale
        let item = DispatchWorkItem { [weak self, weak pv] in
            guard let self, let pv, self.activePageView === pv, self.snappedShape == nil else { return }
            // Ignore accidental pauses on ultra-short quick letters (< 160ms)
            guard (CACurrentMediaTime() - self.activeStrokeStartTime) >= 0.16 else { return }
            if let detected = ShapeDetector.detect(from: self.activePoints, zoomScale: zoom) {
                self.rawPointsBeforeSnap = self.activePoints
                self.snappedShape = detected
                self.activePoints = detected.points
                if let last = self.rawPointsBeforeSnap?.last {
                    self.shapeSnapTipPoint = CGPoint(x: last.x, y: last.y)
                }
                self.paintLive(on: pv)
                Task { @MainActor in Haptics.light() }
                self.toolState.showToast("Snapped to \(detected.kind)")
            }
        }
        holdTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.52, execute: item)
    }

    private func handlePencilBegan(_ touch: UITouch, event: UIEvent?) {
        cancelHoldTimer()
        snappedShape = nil
        rawPointsBeforeSnap = nil
        shapeSnapTipPoint = nil

        // Immediately halt any residual scroll inertia or accidental palm-triggered pan on stylus touch-down!
        if touch.type == .pencil {
            if scrollView.isDecelerating {
                scrollView.setContentOffset(scrollView.contentOffset, animated: false)
            }
            let panState = scrollView.panGestureRecognizer.state
            if panState == .began || panState == .changed {
                scrollView.panGestureRecognizer.isEnabled = false
                scrollView.panGestureRecognizer.isEnabled = true
            }
        }

        let docPt = touch.preciseLocation(in: documentContainer)
        guard let pv = pageView(at: docPt) else { return }
        activePageView = pv
        activeStrokeStartTime = CACurrentMediaTime()
        activeLastRawPoint = nil
        // Pause pending Drive uploads/checks while stylus is actively on screen!
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        syncManager?.cancelScheduledSync(for: relativePath)
        if !toolState.isWriting {
            toolState.isWriting = true
        }

        if toolState.tool == .lasso {
            pv.flushPendingInkBake()
            handleLassoBegan(touch, on: pv)
            return
        }

        if toolState.tool == .tape {
            let ip = localPoint(of: touch, in: pv, prev: nil)
            let pt = CGPoint(x: ip.x, y: ip.y)
            activeTapeStartPt = pt
            activeTapeCurrentPt = pt
            activeTapePV = pv
            pv.updateLiveTapeRect(CGRect(origin: pt, size: .zero), colorHex: AppSettings.shared.activeTapeColorHex)
            return
        }

        if toolState.tool == .laser {
            if let oldPV = laserPageView, oldPV !== pv {
                oldPV.clearLiveOverlay()
                laserPoints.removeAll()
            }
            laserPageView = pv
            laserDown = true
            let pt = localPoint(of: touch, in: pv, prev: nil)
            laserPoints.append(LaserPoint(x: pt.x, y: pt.y, time: CACurrentMediaTime()))
            startLaserLoop()
            onLaserTick()
            return
        }

        if toolState.tool == .eraser {
            pv.flushPendingInkBake()
            activeErasePageKey = pv.pageKey
            activeEraseOriginals = []
            activeErasePieces = [:]
            let pt = localPoint(of: touch, in: pv, prev: nil)
            let cgPt = CGPoint(x: pt.x, y: pt.y)
            activeEraseLastPoint = cgPt
            eraseAt(cgPt, in: pv)
            pv.updateEraserRing(center: cgPt, radius: CGFloat(toolState.activeEraserRadius), zoomScale: scrollView.zoomScale)
            return
        }

        let smoother = OneEuroSmoother(scale: max(0.5, scrollView.zoomScale), level: toolState.penSmooth)
        activeSmoother = smoother
        activePoints = []
        activeVelPressure = 0.58
        pv.beginLiveStroke()

        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        for t in coalesced {
            let raw = localPoint(of: t, in: pv, prev: activeLastRawPoint)
            activeLastRawPoint = raw
            let filtered = smoother.filter(raw)
            if activeStartPoint == nil {
                activeStartPoint = CGPoint(x: filtered.x, y: filtered.y)
                holdAnchor = activeStartPoint
            }
            appendLivePoint(filtered, on: pv)
        }
        paintLive(on: pv)
    }

    private func handleLassoBegan(_ touch: UITouch, on pv: PageCanvasView) {
        let raw = localPoint(of: touch, in: pv, prev: nil)
        let pt = CGPoint(x: raw.x, y: raw.y)
        let zoom = max(0.5, scrollView.zoomScale)

        if let cur = lassoSelection, cur.pageKey != pv.pageKey {
            clearLassoSelection(commitFirst: true)
        }

        if var sel = lassoSelection, sel.pageKey == pv.pageKey, !sel.strokes.isEmpty {
            let h = sel.handles(zoomScale: zoom)
            let hitR = 16.0 / zoom

            // 1. Rotation handle
            if hypot(pt.x - h.cx, pt.y - h.rotY) <= hitR {
                commitLassoTransformIfNeeded()
                sel = lassoSelection ?? sel
                sel.mode = .rotating
                sel.pivot = CGPoint(x: h.cx, y: h.cy)
                sel.startAngle = atan2(pt.y - h.cy, pt.x - h.cx)
                sel.rotation = 0
                lassoSelection = sel
                return
            }

            // 2. Corner scaling handles
            for c in h.corners {
                if hypot(pt.x - c.x, pt.y - c.y) <= hitR {
                    commitLassoTransformIfNeeded()
                    sel = lassoSelection ?? sel
                    sel.mode = .scaling
                    sel.pivot = CGPoint(x: c.ax, y: c.ay)
                    sel.startDistX = max(8.0, abs(c.x - c.ax)) * (c.x >= c.ax ? 1.0 : -1.0)
                    sel.startDistY = max(8.0, abs(c.y - c.ay)) * (c.y >= c.ay ? 1.0 : -1.0)
                    sel.origBox = sel.box
                    sel.scale = 1.0
                    lassoSelection = sel
                    return
                }
            }

            // 3. Inside box -> drag
            if pt.x >= h.bx0 - hitR * 0.5 && pt.x <= h.bx1 + hitR * 0.5 &&
               pt.y >= h.by0 - hitR * 0.5 && pt.y <= h.by1 + hitR * 0.5 {
                commitLassoTransformIfNeeded()
                sel = lassoSelection ?? sel
                sel.mode = .dragging
                sel.startPoint = pt
                sel.origBox = sel.box
                sel.pivot = CGPoint(x: sel.box.midX, y: sel.box.midY)
                sel.tx = 0; sel.ty = 0
                lassoSelection = sel
                return
            }

            // Tapped outside selection -> commit & clear, then start new lasso
            clearLassoSelection(commitFirst: true)
        }

        var fresh = LassoSelection(pageKey: pv.pageKey)
        fresh.mode = .drawing
        fresh.poly = [pt]
        lassoSelection = fresh
        pv.updateLasso(selection: fresh, zoomScale: zoom)
    }

    private func handlePencilMoved(_ touch: UITouch, event: UIEvent?) {
        guard let pv = activePageView else { return }
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]

        if toolState.tool == .lasso {
            handleLassoMoved(touch, on: pv)
            return
        }

        if toolState.tool == .tape, let start = activeTapeStartPt {
            let ip = localPoint(of: touch, in: pv, prev: nil)
            let pt = CGPoint(x: ip.x, y: ip.y)
            activeTapeCurrentPt = pt
            let r = CGRect(x: min(start.x, pt.x), y: min(start.y, pt.y), width: abs(pt.x - start.x), height: abs(pt.y - start.y))
            pv.updateLiveTapeRect(r, colorHex: AppSettings.shared.activeTapeColorHex)
            return
        }

        if toolState.tool == .laser {
            let now = CACurrentMediaTime()
            for t in coalesced {
                let pt = localPoint(of: t, in: pv, prev: nil)
                laserPoints.append(LaserPoint(x: pt.x, y: pt.y, time: now))
            }
            startLaserLoop()
            return
        }

        if toolState.tool == .eraser {
            let radius = CGFloat(toolState.activeEraserRadius)
            var batchDirty = CGRect.null
            for t in coalesced {
                let pt = localPoint(of: t, in: pv, prev: nil)
                let cur = CGPoint(x: pt.x, y: pt.y)
                if let last = activeEraseLastPoint {
                    let dist = hypot(cur.x - last.x, cur.y - last.y)
                    let steps = max(1, Int(ceil(dist / max(1.5, radius * 0.45))))
                    for i in 1...steps {
                        let frac = CGFloat(i) / CGFloat(steps)
                        let interp = CGPoint(x: last.x + (cur.x - last.x) * frac, y: last.y + (cur.y - last.y) * frac)
                        let d = eraseAt(interp, in: pv, deferRedraw: true)
                        if !d.isNull { batchDirty = batchDirty.union(d) }
                    }
                } else {
                    let d = eraseAt(cur, in: pv, deferRedraw: true)
                    if !d.isNull { batchDirty = batchDirty.union(d) }
                }
                activeEraseLastPoint = cur
            }
            if !batchDirty.isNull {
                pv.setStrokes(inkDoc.pages[pv.pageKey] ?? [], dirtyRect: batchDirty)
            }
            if let last = activeEraseLastPoint {
                pv.updateEraserRing(center: last, radius: radius, zoomScale: scrollView.zoomScale)
            }
            return
        }

        guard let smoother = activeSmoother else { return }
        for t in coalesced {
            let raw = localPoint(of: t, in: pv, prev: activeLastRawPoint)
            activeLastRawPoint = raw
            let filtered = smoother.filter(raw)
            appendLivePoint(filtered, on: pv)
        }
        // Read-only, distance-clamped Touch Prediction (-16 to -24 ms visual latency, zero pressure state pollution!)
        var predictedPts: [InkPoint] = []
        if snappedShape == nil,
           !smoother.isTurningSharply,
           !(toolState.tool == .highlighter && toolState.hlStraight),
           let anchor = activePoints.last,
           let preds = event?.predictedTouches(for: touch), !preds.isEmpty {
            predictedPts.reserveCapacity(min(2, preds.count))
            let maxReach = 12.0 / max(0.5, scrollView.zoomScale)
            var lastPt = anchor
            for ptTouch in preds.prefix(2) {
                let p = localPoint(of: ptTouch, in: pv, prev: lastPt, mutateState: false)
                let dist = hypot(p.x - anchor.x, p.y - anchor.y)
                if dist <= maxReach {
                    predictedPts.append(p)
                    lastPt = p
                } else if dist > 0.01 {
                    let scale = maxReach / dist
                    let clamped = InkPoint(
                        x: anchor.x + (p.x - anchor.x) * scale,
                        y: anchor.y + (p.y - anchor.y) * scale,
                        p: p.p,
                        t: p.t
                    )
                    predictedPts.append(clamped)
                    break
                }
            }
        }
        paintLive(on: pv, predicted: predictedPts)
    }

    private func handleLassoMoved(_ touch: UITouch, on pv: PageCanvasView) {
        guard var sel = lassoSelection, sel.pageKey == pv.pageKey else { return }
        let raw = localPoint(of: touch, in: pv, prev: nil)
        let pt = CGPoint(x: raw.x, y: raw.y)
        let zoom = max(0.5, scrollView.zoomScale)

        switch sel.mode {
        case .drawing:
            if let last = sel.poly.last, hypot(pt.x - last.x, pt.y - last.y) < 1.5 { return }
            sel.poly.append(pt)
        case .dragging:
            sel.tx = pt.x - sel.startPoint.x
            sel.ty = pt.y - sel.startPoint.y
            sel.box = sel.origBox.offsetBy(dx: sel.tx, dy: sel.ty)
        case .scaling:
            let rawSx = (pt.x - sel.pivot.x) / sel.startDistX
            let rawSy = (pt.y - sel.pivot.y) / sel.startDistY
            let uni = max(0.15, min(6.0, (abs(rawSx) + abs(rawSy)) * 0.5))
            sel.scale = uni
            let nx0 = sel.pivot.x + (sel.origBox.minX - sel.pivot.x) * uni
            let ny0 = sel.pivot.y + (sel.origBox.minY - sel.pivot.y) * uni
            let nx1 = sel.pivot.x + (sel.origBox.maxX - sel.pivot.x) * uni
            let ny1 = sel.pivot.y + (sel.origBox.maxY - sel.pivot.y) * uni
            sel.box = CGRect(x: min(nx0, nx1), y: min(ny0, ny1), width: max(1, abs(nx1 - nx0)), height: max(1, abs(ny1 - ny0)))
        case .rotating:
            let ang = atan2(pt.y - sel.pivot.y, pt.x - sel.pivot.x)
            sel.rotation = ang - sel.startAngle
        case .none:
            return
        }
        lassoSelection = sel
        pv.updateLasso(selection: sel, zoomScale: zoom)
    }

    private func handleLassoEnded(on pv: PageCanvasView) {
        guard var sel = lassoSelection, sel.pageKey == pv.pageKey else { return }
        let mode = sel.mode
        sel.mode = .none
        lassoSelection = sel

        switch mode {
        case .drawing:
            var pathLen: CGFloat = 0
            if sel.poly.count >= 2 {
                for i in 1..<sel.poly.count {
                    pathLen += hypot(sel.poly[i].x - sel.poly[i - 1].x, sel.poly[i].y - sel.poly[i - 1].y)
                }
            }
            if sel.poly.count < 3 || pathLen < 8.0 {
                if let tapPt = sel.poly.first, lassoClipboard != nil {
                    pasteLassoClipboard(on: pv, at: tapPt)
                } else {
                    clearLassoSelection(commitFirst: false)
                }
                return
            }
            let pageStrokes = StudyToolsEngine.visibleStrokes(forPageKey: pv.pageKey, in: inkDoc)
            let res = LassoMath.selectStrokes(in: pageStrokes, polygon: sel.poly)
            if res.selected.isEmpty {
                clearLassoSelection(commitFirst: false)
                return
            }
            sel.strokes = res.selected
            sel.origBox = res.box
            sel.box = res.box
            sel.pivot = CGPoint(x: res.box.midX, y: res.box.midY)
            sel.tx = 0; sel.ty = 0; sel.scale = 1.0; sel.rotation = 0.0
            lassoSelection = sel
            pv.setHiddenStrokeIDs(sel.hiddenStrokeIDs)
            pv.updateLasso(selection: sel, zoomScale: scrollView.zoomScale)
            syncLassoUIState()
            toolState.showToast("\(res.selected.count) stroke\(res.selected.count == 1 ? "" : "s") selected")

        case .dragging, .scaling, .rotating:
            commitLassoTransformIfNeeded()

        case .none:
            break
        }
    }

    private func appendLivePoint(_ pt: InkPoint, on pv: PageCanvasView) {
        if toolState.tool == .highlighter && toolState.hlStraight && snappedShape == nil {
            let start = activeStartPoint ?? CGPoint(x: pt.x, y: pt.y)
            activeStartPoint = start
            var ex = pt.x
            var ey = pt.y
            let ang = atan2(abs(ey - start.y), abs(ex - start.x)) * 180.0 / CGFloat.pi
            if ang < 7.0 { ey = start.y }
            else if ang > 83.0 { ex = start.x }
            activePoints = [
                InkPoint(x: start.x, y: start.y, p: 0.5, t: pt.t - 0.008),
                InkPoint(x: ex, y: ey, p: 0.5, t: pt.t)
            ]
            return
        }

        if var shape = snappedShape {
            let tEnd = pt.t
            let tStart = max(0, tEnd - 0.04)
            switch shape.geom {
            case let .line(x0, y0, _, _):
                var ex = pt.x, ey = pt.y
                let dx = ex - x0, dy = ey - y0
                let ang = atan2(abs(dy), abs(dx)) * 180.0 / CGFloat.pi
                if ang < 5.0 { ey = y0 }
                else if ang > 85.0 { ex = x0 }
                else if abs(ang - 45.0) < 4.0 {
                    let avg = (abs(dx) + abs(dy)) * 0.5
                    ex = x0 + (dx >= 0 ? avg : -avg)
                    ey = y0 + (dy >= 0 ? avg : -avg)
                }
                let g = DetectedShapeGeom.line(x0: x0, y0: y0, x1: ex, y1: ey)
                shape.geom = g
                activePoints = ShapeDetector.buildShapePoints(geom: g, tStart: tStart, tEnd: tEnd)
                snappedShape = shape

            case let .ellipse(cx, cy, rx, ry, isCircle):
                if let snapTip = shapeSnapTipPoint {
                    let d0 = max(8.0, hypot(snapTip.x - cx, snapTip.y - cy))
                    let dNow = max(8.0, hypot(pt.x - cx, pt.y - cy))
                    let ratio = max(0.2, min(4.0, dNow / d0))
                    let g = DetectedShapeGeom.ellipse(cx: cx, cy: cy, rx: rx * ratio, ry: ry * ratio, isCircle: isCircle)
                    activePoints = ShapeDetector.buildShapePoints(geom: g, tStart: tStart, tEnd: tEnd)
                }

            case let .rect(x0, y0, x1, y1, isSquare):
                if let snapTip = shapeSnapTipPoint {
                    let cx = (x0 + x1) * 0.5, cy = (y0 + y1) * 0.5
                    let d0 = max(8.0, hypot(snapTip.x - cx, snapTip.y - cy))
                    let dNow = max(8.0, hypot(pt.x - cx, pt.y - cy))
                    let ratio = max(0.2, min(4.0, dNow / d0))
                    let hw = (x1 - x0) * 0.5 * ratio
                    let hh = (y1 - y0) * 0.5 * ratio
                    let g = DetectedShapeGeom.rect(x0: cx - hw, y0: cy - hh, x1: cx + hw, y1: cy + hh, isSquare: isSquare)
                    activePoints = ShapeDetector.buildShapePoints(geom: g, tStart: tStart, tEnd: tEnd)
                }

            case let .triangle(v0, v1, v2):
                if let snapTip = shapeSnapTipPoint {
                    let cx = (v0.x + v1.x + v2.x) / 3.0
                    let cy = (v0.y + v1.y + v2.y) / 3.0
                    let d0 = max(8.0, hypot(snapTip.x - cx, snapTip.y - cy))
                    let dNow = max(8.0, hypot(pt.x - cx, pt.y - cy))
                    let ratio = max(0.2, min(4.0, dNow / d0))
                    let nv0 = CGPoint(x: cx + (v0.x - cx) * ratio, y: cy + (v0.y - cy) * ratio)
                    let nv1 = CGPoint(x: cx + (v1.x - cx) * ratio, y: cy + (v1.y - cy) * ratio)
                    let nv2 = CGPoint(x: cx + (v2.x - cx) * ratio, y: cy + (v2.y - cy) * ratio)
                    let g = DetectedShapeGeom.triangle(v0: nv0, v1: nv1, v2: nv2)
                    activePoints = ShapeDetector.buildShapePoints(geom: g, tStart: tStart, tEnd: tEnd)
                }
            }
            return
        }

        // Dynamic zoom-scaled spacing (rich curve fidelity at every zoom while stripping sub-pixel digitizer chatter!)
        if let last = activePoints.last {
            let minStep = max(0.28, 0.56 / max(0.5, scrollView.zoomScale))
            if hypot(pt.x - last.x, pt.y - last.y) < minStep { return }
        }
        activePoints.append(pt)

        let holdRadius = 3.5 / max(0.5, scrollView.zoomScale)
        if let anchor = holdAnchor {
            if hypot(pt.x - anchor.x, pt.y - anchor.y) > holdRadius {
                holdAnchor = CGPoint(x: pt.x, y: pt.y)
                scheduleHoldToShape(for: pv)
            }
        } else {
            holdAnchor = CGPoint(x: pt.x, y: pt.y)
            scheduleHoldToShape(for: pv)
        }
    }

    private func handlePencilEnded(_ touch: UITouch, event: UIEvent?) {
        cancelHoldTimer()
        lastPencilUpTime = CACurrentMediaTime()

        defer {
            activePageView = nil
            if toolState.isWriting {
                toolState.isWriting = false
            }
            flushPendingRemoteDoc()
            activeSmoother = nil
            activeStartPoint = nil
            activeLastRawPoint = nil
            holdAnchor = nil
            snappedShape = nil
            rawPointsBeforeSnap = nil
            shapeSnapTipPoint = nil
            activePoints.removeAll(keepingCapacity: true)
            activeErasePageKey = nil
            activeEraseOriginals = []
            activeErasePieces = [:]
            activeEraseLastPoint = nil
        }

        guard let pv = activePageView else { return }

        if toolState.tool == .lasso {
            handleLassoEnded(on: pv)
            return
        }

        if toolState.tool == .tape {
            defer {
                pv.clearLiveOverlay()
                activeTapeStartPt = nil
                activeTapeCurrentPt = nil
                activeTapePV = nil
            }
            guard let start = activeTapeStartPt, let end = activeTapeCurrentPt else { return }
            let isTap = hypot(end.x - start.x, end.y - start.y) < 6.0
            let finalW = isTap ? 100.0 : max(24.0, abs(Double(end.x - start.x)))
            let finalH = isTap ? 22.0 : max(14.0, abs(Double(end.y - start.y)))
            let finalX = isTap ? max(6.0, Double(start.x) - 50.0) : Double(min(start.x, end.x))
            let finalY = isTap ? max(6.0, Double(start.y) - 11.0) : Double(min(start.y, end.y))
            let item = StudyTapeItem(x: finalX, y: finalY, w: finalW, h: finalH, color: AppSettings.shared.activeTapeColorHex)
            var list = inkDoc.tapes[pv.pageKey] ?? []
            list.append(item)
            inkDoc.tapes[pv.pageKey] = list
            inkDoc.updated = max(inkDoc.updated, item.t)
            pv.setTapes(list, dirtyRect: item.rect().insetBy(dx: -8, dy: -8))
            pushUndo(.tapes(pageKey: pv.pageKey, added: [item], removed: []))
            scheduleSave()
            Haptics.light()
            return
        }

        if toolState.tool == .laser {
            laserDown = false
            return
        }

        if toolState.tool == .eraser {
            pv.clearLiveOverlay()
            let pieces = Array(activeErasePieces.values)
            if !activeEraseOriginals.isEmpty || !pieces.isEmpty, let key = activeErasePageKey {
                pushUndo(.strokes(pageKey: key, added: pieces, removed: activeEraseOriginals))
                scheduleSave()
            }
            return
        }

        // Process final lift-off sample with 3rd-party stylus hook rejection & smooth tip catch-up!
        if snappedShape == nil, let smoother = activeSmoother {
            let finalTouches = event?.coalescedTouches(for: touch) ?? [touch]
            for ft in finalTouches {
                let rawEnd = localPoint(of: ft, in: pv, prev: activeLastRawPoint)
                if !isAnomalousLiftOffHook(rawEnd, against: activePoints) {
                    activeLastRawPoint = rawEnd
                    let converged = smoother.convergeFinalPoint(rawEnd)
                    if let last = activePoints.last {
                        if hypot(converged.x - last.x, converged.y - last.y) >= 0.25 {
                            appendLivePoint(converged, on: pv)
                        }
                    } else {
                        appendLivePoint(converged, on: pv)
                    }
                }
            }
        }

        guard !activePoints.isEmpty else {
            pv.clearLiveOverlay()
            return
        }

        let isHL = toolState.tool == .highlighter
        let isStraight = (isHL && toolState.hlStraight) || (snappedShape?.straight == true)
        let penStyleRaw = isHL ? "ball" : toolState.penStyle.rawValue
        let isVariable = (!isHL && !isStraight && snappedShape == nil && penStyleRaw != "ball")
        let polishedPoints = StrokeGeometry.smoothCommittedPoints(activePoints, isVariableWidth: isVariable)
        let stroke = makeCommittedStroke(
            points: polishedPoints,
            tool: isHL ? "highlighter" : "pen",
            style: penStyleRaw,
            color: isHL ? toolState.activeHlColorHex : toolState.activePenColorHex,
            size: isHL ? toolState.activeHlSize : toolState.activePenSize,
            straight: isStraight,
            smartShape: snappedShape?.kind
        )

        var list = inkDoc.pages[pv.pageKey] ?? []
        list.append(stroke)
        inkDoc.pages[pv.pageKey] = list
        pv.commitLiveStrokeAtomically(stroke, zoomScale: scrollView.zoomScale, clearLive: true)

        if let rawPts = rawPointsBeforeSnap, !rawPts.isEmpty, snappedShape != nil {
            let rawStroke = makeCommittedStroke(
                points: rawPts,
                tool: stroke.tool,
                style: stroke.style ?? "ball",
                color: stroke.color,
                size: stroke.size,
                straight: false,
                smartShape: nil
            )
            pushUndo(.strokes(pageKey: pv.pageKey, added: [rawStroke], removed: []))
            pushUndo(.strokes(pageKey: pv.pageKey, added: [stroke], removed: [rawStroke]))
        } else {
            pushUndo(.strokes(pageKey: pv.pageKey, added: [stroke], removed: []))
        }
        scheduleSave()
    }

    /// Rejects sudden backward direction-reversal or teleport spikes emitted by 3rd-party styluses during physical lift-off.
    private func isAnomalousLiftOffHook(_ candidate: InkPoint, against pts: [InkPoint]) -> Bool {
        let n = pts.count
        guard n >= 3 else { return false }
        let pPrev = pts[n - 2]
        let pLast = pts[n - 1]
        let v1x = pLast.x - pPrev.x
        let v1y = pLast.y - pPrev.y
        let v2x = candidate.x - pLast.x
        let v2y = candidate.y - pLast.y
        let len1 = hypot(v1x, v1y)
        let len2 = hypot(v2x, v2y)
        guard len1 > 0.3, len2 > 0.3 else { return false }
        // Reject sudden >4x teleport jump at lift-off
        if len2 > max(12.0, len1 * 4.5) { return true }
        // Reject sharp >115-degree backward hook flick right as tip leaves glass
        let cosAngle = (v1x * v2x + v1y * v2y) / (len1 * len2)
        if cosAngle < -0.42 && len2 < max(10.0, len1 * 2.5) { return true }
        return false
    }

    private func handlePencilCancelled(_ touch: UITouch, event: UIEvent?) {
        // If iPadOS cancelled an accidental palm/edge tap (< 6 points or < 10 pt travel), discard cleanly!
        if toolState.tool == .pen || toolState.tool == .highlighter {
            var travel: CGFloat = 0
            if activePoints.count >= 2 {
                for i in 1..<activePoints.count {
                    travel += hypot(activePoints[i].x - activePoints[i - 1].x, activePoints[i].y - activePoints[i - 1].y)
                }
            }
            if activePoints.count < 6 || travel < 10.0 {
                handlePencilResetFallback()
                flushPendingRemoteDoc()
                return
            }
        }
        handlePencilEnded(touch, event: event)
    }

    private func handlePencilResetFallback() {
        cancelHoldTimer()
        if let pv = activePageView, toolState.tool != .lasso {
            pv.clearLiveOverlay()
        }
        activePageView = nil
        if toolState.isWriting {
            toolState.isWriting = false
        }
        activeSmoother = nil
        activeStartPoint = nil
        activeLastRawPoint = nil
        holdAnchor = nil
        snappedShape = nil
        rawPointsBeforeSnap = nil
        shapeSnapTipPoint = nil
        activePoints.removeAll(keepingCapacity: true)
        activeErasePageKey = nil
        activeEraseOriginals = []
        activeErasePieces = [:]
        activeEraseLastPoint = nil
        laserDown = false
    }

    private func makeCommittedStroke(
        points: [InkPoint],
        tool: String,
        style: String,
        color: String,
        size: Double,
        straight: Bool,
        smartShape: String?
    ) -> InkStroke {
        var flat: [Double] = []
        flat.reserveCapacity(points.count * 3)
        for pt in points {
            flat.append((Double(pt.x) * 100).rounded() / 100)
            flat.append((Double(pt.y) * 100).rounded() / 100)
            flat.append(max(0.001, (Double(pt.p) * 1000).rounded() / 1000))
        }
        return InkStroke(
            id: InkStroke.newID(),
            t: Int64(Date().timeIntervalSince1970 * 1000),
            tool: tool,
            style: style,
            color: color,
            size: size,
            pts: flat,
            straight: straight,
            _bakedSmooth: !straight && smartShape == nil && toolState.penSmooth > 0,
            _smoothLevel: straight ? 0 : toolState.penSmooth,
            _sens: 1.0,
            _smartShape: smartShape,
            layerId: currentNewAnnotationLayerID()
        )
    }

    private func paintLive(on pv: PageCanvasView, predicted: [InkPoint] = []) {
        let isHL = toolState.tool == .highlighter
        let hex = isHL ? toolState.activeHlColorHex : toolState.activePenColorHex
        let sz = CGFloat(isHL ? toolState.activeHlSize : toolState.activePenSize)
        let isStraight = (isHL && toolState.hlStraight) || (snappedShape?.straight == true)
        pv.updateLiveStroke(
            points: activePoints,
            predictedPoints: predicted,
            colorHex: hex,
            size: sz,
            tool: isHL ? "highlighter" : "pen",
            style: isHL ? "ball" : toolState.penStyle.rawValue,
            straight: isStraight,
            isSmartShape: snappedShape != nil,
            zoomScale: scrollView.zoomScale
        )
    }

    // MARK: - Eraser Engine

    private func noteErased(_ s: InkStroke, nowMs: Int64) {
        if activeErasePieces[s.id] != nil {
            // Transient split piece created earlier in this same eraser drag -> drop silently without tombstone bloat!
            activeErasePieces.removeValue(forKey: s.id)
        } else {
            inkDoc.deleted[s.id] = nowMs
            activeEraseOriginals.append(s)
        }
    }

    @discardableResult
    private func eraseAt(_ pt: CGPoint, in pv: PageCanvasView, deferRedraw: Bool = false) -> CGRect {
        guard var list = inkDoc.pages[pv.pageKey], !list.isEmpty else { return .null }
        let radius = CGFloat(toolState.activeEraserRadius)
        let hlOnly = toolState.eraseHlOnly
        let pixelMode = toolState.eraserMode == .pixel
        let hiddenLayers = StudyToolsEngine.hiddenLayerIDs(in: inkDoc)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        var kept: [InkStroke] = []
        kept.reserveCapacity(list.count)
        var changed = false
        var dirtyRect = CGRect.null

        for stroke in list {
            if !hiddenLayers.isEmpty && hiddenLayers.contains(StudyToolsEngine.effectiveLayerID(stroke.layerId)) {
                kept.append(stroke)
                continue
            }
            if hlOnly && stroke.tool != "highlighter" {
                kept.append(stroke)
                continue
            }
            if !pixelMode {
                if StrokeGeometry.strokeHits(stroke, point: pt, radius: radius) {
                    let pad = CGFloat(stroke.size) * 2.0 + 8.0
                    dirtyRect = dirtyRect.union(stroke.boundingBox().insetBy(dx: -pad, dy: -pad))
                    noteErased(stroke, nowMs: nowMs)
                    changed = true
                } else {
                    kept.append(stroke)
                }
            } else {
                if let pieces = StrokeGeometry.cutStroke(stroke, at: pt, radius: radius) {
                    let pad = CGFloat(stroke.size) * 2.0 + radius + 8.0
                    dirtyRect = dirtyRect.union(stroke.boundingBox().insetBy(dx: -pad, dy: -pad))
                    noteErased(stroke, nowMs: nowMs)
                    for pc in pieces {
                        activeErasePieces[pc.id] = pc
                        kept.append(pc)
                    }
                    changed = true
                } else {
                    kept.append(stroke)
                }
            }
        }

        if changed {
            list = kept
            if list.isEmpty {
                inkDoc.pages.removeValue(forKey: pv.pageKey)
            } else {
                inkDoc.pages[pv.pageKey] = list
            }
            if !deferRedraw {
                pv.setStrokes(StudyToolsEngine.visibleStrokes(forPageKey: pv.pageKey, in: inkDoc), dirtyRect: dirtyRect)
            }
            return dirtyRect
        }
        return .null
    }

    // MARK: - Laser Pointer Loop (120Hz CADisplayLink)

    private func startLaserLoop() {
        guard laserDisplayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        laserDisplayLink = link
    }

    private func stopLaserLoop() {
        laserDisplayLink?.invalidate()
        laserDisplayLink = nil
    }

    func onLaserTick() {
        guard let pv = laserPageView else {
            stopLaserLoop()
            return
        }
        let now = CACurrentMediaTime()
        let life: CFTimeInterval = toolState.laserTrail ? 0.95 : 0.18
        laserPoints.removeAll { now - $0.time >= life }
        pv.updateLaser(
            points: laserPoints,
            color: UIColor.cached(hex: toolState.laserColorHex),
            showTrail: toolState.laserTrail,
            zoomScale: scrollView.zoomScale,
            now: now
        )
        if laserPoints.isEmpty && !laserDown {
            stopLaserLoop()
            laserPageView = nil
        }
    }

    // MARK: - Unified Undo / Redo & Auto-Save

    private func pushUndo(_ action: UndoAction) {
        undoStack.append(action)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        syncUndoFlags()
    }

    func performUndo() {
        commitActiveTextBox()
        clearLassoSelection(commitFirst: false)
        guard let action = undoStack.popLast() else { return }
        applyUndo(action, isRedo: false)
        redoStack.append(action)
        syncUndoFlags()
        scheduleSave()
    }

    func performRedo() {
        commitActiveTextBox()
        clearLassoSelection(commitFirst: false)
        guard let action = redoStack.popLast() else { return }
        applyUndo(action, isRedo: true)
        undoStack.append(action)
        syncUndoFlags()
        scheduleSave()
    }

    private func applyUndo(_ action: UndoAction, isRedo: Bool) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        switch action {
        case let .strokes(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = inkDoc.pages[pageKey] ?? []
            let remIds = Set(toRemove.map { $0.id })
            if !remIds.isEmpty {
                list.removeAll { remIds.contains($0.id) }
                for id in remIds { inkDoc.deleted[id] = nowMs }
            }
            for s in toAdd {
                inkDoc.deleted.removeValue(forKey: s.id)
                list.append(s)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { inkDoc.pages.removeValue(forKey: pageKey) }
            else { inkDoc.pages[pageKey] = list }
            pageView(forKey: pageKey)?.setStrokes(list)

        case let .texts(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = inkDoc.texts[pageKey] ?? []
            let remIds = Set(toRemove.map { $0.id })
            if !remIds.isEmpty {
                list.removeAll { remIds.contains($0.id) }
                for id in remIds { inkDoc.deleted[id] = nowMs }
            }
            for tb in toAdd {
                inkDoc.deleted.removeValue(forKey: tb.id)
                list.removeAll { $0.id == tb.id }
                list.append(tb)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { inkDoc.texts.removeValue(forKey: pageKey) }
            else { inkDoc.texts[pageKey] = list }
            pageView(forKey: pageKey)?.setTextBoxes(list)

        case let .addBlank(blank, strokes):
            if isRedo {
                inkDoc.deleted.removeValue(forKey: blank.id)
                inkDoc.blanks[blank.id] = blank
                if !strokes.isEmpty { inkDoc.pages[InkDocument.blankKey(blank.id)] = strokes }
                rebuildPageViews(focusKey: InkDocument.blankKey(blank.id))
            } else {
                inkDoc.blanks.removeValue(forKey: blank.id)
                inkDoc.pages.removeValue(forKey: InkDocument.blankKey(blank.id))
                inkDoc.deleted[blank.id] = nowMs
                rebuildPageViews(focusKey: nil)
            }

        case let .deleteBlank(blank, strokes):
            if isRedo {
                inkDoc.blanks.removeValue(forKey: blank.id)
                inkDoc.pages.removeValue(forKey: InkDocument.blankKey(blank.id))
                inkDoc.deleted[blank.id] = nowMs
                rebuildPageViews(focusKey: nil)
            } else {
                inkDoc.deleted.removeValue(forKey: blank.id)
                inkDoc.blanks[blank.id] = blank
                if !strokes.isEmpty { inkDoc.pages[InkDocument.blankKey(blank.id)] = strokes }
                rebuildPageViews(focusKey: InkDocument.blankKey(blank.id))
            }

        case let .setRemoved(pdfN, newRemoved):
            let targetRemoved = isRedo ? newRemoved : !newRemoved
            inkDoc.removed[String(pdfN)] = PageMark(on: targetRemoved, t: nowMs)
            rebuildPageViews(focusKey: targetRemoved ? nil : String(pdfN))

        case let .tapes(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = inkDoc.tapes[pageKey] ?? []
            let remIds = Set(toRemove.map { $0.id })
            if !remIds.isEmpty {
                list.removeAll { remIds.contains($0.id) }
                for id in remIds { inkDoc.deleted[id] = nowMs }
            }
            for tp in toAdd {
                inkDoc.deleted.removeValue(forKey: tp.id)
                list.removeAll { $0.id == tp.id }
                list.append(tp)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { inkDoc.tapes.removeValue(forKey: pageKey) }
            else { inkDoc.tapes[pageKey] = list }
            pageView(forKey: pageKey)?.setTapes(list)

        case let .images(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = inkDoc.images[pageKey] ?? []
            let remIds = Set(toRemove.map { $0.id })
            if !remIds.isEmpty {
                list.removeAll { remIds.contains($0.id) }
                for id in remIds { inkDoc.deleted[id] = nowMs }
            }
            for im in toAdd {
                inkDoc.deleted.removeValue(forKey: im.id)
                list.removeAll { $0.id == im.id }
                list.append(im)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { inkDoc.images.removeValue(forKey: pageKey) }
            else { inkDoc.images[pageKey] = list }
            let vis = StudyToolsEngine.visibleImages(forPageKey: pageKey, in: inkDoc)
            pageView(forKey: pageKey)?.setImages(vis, pdfURL: pdfURL, selectedID: (selectedImagePageKey == pageKey) ? selectedImageID : nil, isCropping: isCroppingImage)

        case let .links(pageKey, added, removed):
            let toRemove = isRedo ? removed : added
            let toAdd = isRedo ? added : removed
            var list = inkDoc.links[pageKey] ?? []
            let remIds = Set(toRemove.map { $0.id })
            if !remIds.isEmpty {
                list.removeAll { remIds.contains($0.id) }
                for id in remIds { inkDoc.deleted[id] = nowMs }
            }
            for ln in toAdd {
                inkDoc.deleted.removeValue(forKey: ln.id)
                list.removeAll { $0.id == ln.id }
                list.append(ln)
            }
            list.sort { $0.t < $1.t }
            if list.isEmpty { inkDoc.links.removeValue(forKey: pageKey) }
            else { inkDoc.links[pageKey] = list }
            pageView(forKey: pageKey)?.setLinks(list)
        }
    }

    // MARK: - Milestone 3B: Pasted Images, Crop, Deep Links, Jump-Back & Excerpt Card

    func pasteImageFromClipboard() {
        guard let uiImg = UIPasteboard.general.image, let cg = uiImg.cgImage else {
            toolState.showToast("No image on clipboard")
            return
        }
        let idx = max(0, min(pageSlots.count - 1, toolState.currentPage - 1))
        guard let slot = pageSlots[safe: idx] else { return }
        guard let saved = try? InkAssetStore.shared.saveImage(cg, for: pdfURL) else {
            toolState.showToast("Failed to save image")
            return
        }
        let maxW = Double(slot.size.width) * 0.60
        let aspect = Double(saved.pixelSize.height) / max(1.0, Double(saved.pixelSize.width))
        let w = max(80.0, min(maxW, Double(saved.pixelSize.width) * 0.5))
        let h = max(50.0, min(Double(slot.size.height) * 0.60, w * aspect))
        let x = max(12.0, (Double(slot.size.width) - w) * 0.5)
        let y = max(48.0, min(Double(slot.size.height) - h - 24.0, 120.0))
        let item = InkImageItem(
            id: saved.id, x: x, y: y, w: w, h: h, ext: saved.ext,
            layerId: currentNewAnnotationLayerID()
        )
        var list = inkDoc.images[slot.key] ?? []
        list.append(item)
        inkDoc.images[slot.key] = list
        inkDoc.updated = max(inkDoc.updated, item.t)
        pushUndo(.images(pageKey: slot.key, added: [item], removed: []))
        selectImage(item.id, pageKey: slot.key)
        scheduleSave()
        Haptics.light()
        toolState.showToast("Image pasted")
    }

    private func selectImage(_ id: String?, pageKey: String?) {
        let prevKey = selectedImagePageKey
        selectedImageID = id
        selectedImagePageKey = (id != nil) ? pageKey : nil
        if id == nil { isCroppingImage = false }
        if let pk = prevKey, pk != pageKey {
            pageView(forKey: pk)?.setImages(StudyToolsEngine.visibleImages(forPageKey: pk, in: inkDoc), pdfURL: pdfURL, selectedID: nil, isCropping: false)
        }
        if let pk = pageKey {
            pageView(forKey: pk)?.setImages(StudyToolsEngine.visibleImages(forPageKey: pk, in: inkDoc), pdfURL: pdfURL, selectedID: id, isCropping: isCroppingImage)
        }
        let hasCrop = (id != nil && pageKey != nil) ? (inkDoc.images[pageKey!]?.first(where: { $0.id == id! })?.hasCrop ?? false) : false
        DispatchQueue.main.async {
            self.toolState.hud.hasSelectedImage = (id != nil)
            self.toolState.hud.isCroppingSelectedImage = self.isCroppingImage
            self.toolState.hud.selectedImageHasCrop = hasCrop
        }
    }

    func toggleSelectedImageCrop() {
        guard let pk = selectedImagePageKey, let id = selectedImageID else { return }
        isCroppingImage.toggle()
        selectImage(id, pageKey: pk)
    }

    func resetSelectedImageCrop() {
        guard let pk = selectedImagePageKey, let id = selectedImageID,
              var list = inkDoc.images[pk], let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let old = list[idx]
        var next = old
        next.cropX = nil; next.cropY = nil; next.cropW = nil; next.cropH = nil
        next.t = Int64(Date().timeIntervalSince1970 * 1000)
        list[idx] = next
        inkDoc.images[pk] = list
        pushUndo(.images(pageKey: pk, added: [next], removed: [old]))
        selectImage(id, pageKey: pk)
        scheduleSave()
    }

    func deleteSelectedImage() {
        guard let pk = selectedImagePageKey, let id = selectedImageID,
              var list = inkDoc.images[pk], let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let old = list.remove(at: idx)
        if list.isEmpty { inkDoc.images.removeValue(forKey: pk) } else { inkDoc.images[pk] = list }
        inkDoc.deleted[old.id] = Int64(Date().timeIntervalSince1970 * 1000)
        pushUndo(.images(pageKey: pk, added: [], removed: [old]))
        selectImage(nil, pageKey: nil)
        pageView(forKey: pk)?.setImages(StudyToolsEngine.visibleImages(forPageKey: pk, in: inkDoc), pdfURL: pdfURL, selectedID: nil, isCropping: false)
        scheduleSave()
    }

    func clearSelectedImage() {
        selectImage(nil, pageKey: nil)
    }

    @objc private func handleImageDragPan(_ gr: UIPanGestureRecognizer) {
        guard let id = selectedImageID, let pk = selectedImagePageKey, let pv = pageView(forKey: pk) else { return }
        let pt = gr.location(in: pv)
        switch gr.state {
        case .began:
            guard let item = inkDoc.images[pk]?.first(where: { $0.id == id }) else { return }
            imageDragOriginal = item
            imageDragStartPt = pt
            imageDragMode = item.hitTestCornerHandle(at: pt, tolerance: 18.0) ?? "move"
        case .changed:
            guard let orig = imageDragOriginal, let mode = imageDragMode,
                  var list = inkDoc.images[pk], let idx = list.firstIndex(where: { $0.id == orig.id }) else { return }
            let dx = Double(pt.x - imageDragStartPt.x)
            let dy = Double(pt.y - imageDragStartPt.y)
            var next = orig
            if mode == "move" {
                next.x = max(0, orig.x + dx)
                next.y = max(0, orig.y + dy)
            } else if isCroppingImage {
                let cx0 = orig.cropX ?? 0.0, cy0 = orig.cropY ?? 0.0
                let cw0 = orig.cropW ?? 1.0, ch0 = orig.cropH ?? 1.0
                let nx = dx / max(24.0, orig.w) * cw0
                let ny = dy / max(24.0, orig.h) * ch0
                var cx = cx0, cy = cy0, cw = cw0, ch = ch0
                if mode.contains("w") { let d = max(-cx0, min(cw0 - 0.1, nx)); cx = cx0 + d; cw = cw0 - d }
                if mode.contains("e") { cw = max(0.1, min(1.0 - cx0, cw0 + nx)) }
                if mode.contains("n") { let d = max(-cy0, min(ch0 - 0.1, ny)); cy = cy0 + d; ch = ch0 - d }
                if mode.contains("s") { ch = max(0.1, min(1.0 - cy0, ch0 + ny)) }
                next.cropX = cx; next.cropY = cy; next.cropW = cw; next.cropH = ch
            } else {
                let aspect = orig.h / max(1.0, orig.w)
                let deltaW = mode.contains("w") ? -dx : dx
                let newW = max(36.0, orig.w + deltaW)
                let newH = max(24.0, newW * aspect)
                next.w = newW; next.h = newH
                if mode.contains("w") { next.x = orig.x + (orig.w - newW) }
                if mode.contains("n") { next.y = orig.y + (orig.h - newH) }
            }
            next.t = Int64(Date().timeIntervalSince1970 * 1000)
            list[idx] = next
            inkDoc.images[pk] = list
            pv.setImages(StudyToolsEngine.visibleImages(forPageKey: pk, in: inkDoc), pdfURL: pdfURL, selectedID: id, isCropping: isCroppingImage)
        case .ended, .cancelled, .failed:
            if let orig = imageDragOriginal, let cur = inkDoc.images[pk]?.first(where: { $0.id == orig.id }), cur != orig {
                pushUndo(.images(pageKey: pk, added: [cur], removed: [orig]))
                selectImage(id, pageKey: pk)
                scheduleSave()
            }
            imageDragMode = nil
            imageDragOriginal = nil
        default:
            break
        }
    }

    func promptAddDeepLink() {
        let idx = max(0, min(pageSlots.count - 1, toolState.currentPage - 1))
        guard let slot = pageSlots[safe: idx] else { return }
        let alert = UIAlertController(title: "Link to Page", message: "Adds a tappable link pill on P.\(idx + 1).", preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Label (e.g. Formula Sheet)"
        }
        alert.addTextField { tf in
            tf.placeholder = "Target page # (1–\(self.pageSlots.count))"
            tf.keyboardType = .numberPad
            tf.text = "\(min(self.pageSlots.count, idx + 2))"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Add Link", style: .default) { [weak self] _ in
            guard let self else { return }
            let rawLbl = alert.textFields?[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let targetNum = max(1, min(self.pageSlots.count, Int(alert.textFields?[1].text ?? "") ?? 1))
            let targetKey = self.pageSlots[targetNum - 1].key
            let link = PageDeepLink(
                x: 42.0,
                y: 52.0 + Double((self.inkDoc.links[slot.key]?.count ?? 0) % 6) * 24.0,
                label: rawLbl.isEmpty ? "P.\(targetNum)" : rawLbl,
                targetPageKey: targetKey
            )
            var list = self.inkDoc.links[slot.key] ?? []
            list.append(link)
            self.inkDoc.links[slot.key] = list
            self.inkDoc.updated = max(self.inkDoc.updated, link.t)
            self.pageView(forKey: slot.key)?.setLinks(list)
            self.pushUndo(.links(pageKey: slot.key, added: [link], removed: []))
            self.scheduleSave()
            Haptics.light()
        })
        present(alert, animated: true)
    }

    private func followDeepLink(_ link: PageDeepLink, fromSlot: PageSlot, fromPageNumber: Int) {
        jumpBackStack.push(JumpBackEntry(bookRelativePath: relativePath, pageKey: fromSlot.key, pageNumber: fromPageNumber))
        DispatchQueue.main.async {
            self.toolState.hud.jumpBackPageNumber = self.jumpBackStack.peek?.pageNumber
        }
        if let rel = link.targetBookPath, !rel.isEmpty, rel != relativePath {
            let pageNum = max(1, Int(link.targetPageKey) ?? 1)
            NotificationCenter.default.post(
                name: .pencilInkOpenLinkedBook,
                object: nil,
                userInfo: ["relativePath": rel, "pageNumber": pageNum]
            )
            return
        }
        if let idx = pageSlots.firstIndex(where: { $0.key == link.targetPageKey }) {
            jumpToPage(idx + 1, animated: true)
        } else if let n = Int(link.targetPageKey) {
            jumpToPage(max(1, min(pageSlots.count, n)), animated: true)
        }
    }

    func jumpBackIfPossible() -> Bool {
        guard let entry = jumpBackStack.pop() else { return false }
        DispatchQueue.main.async {
            self.toolState.hud.jumpBackPageNumber = self.jumpBackStack.peek?.pageNumber
        }
        if entry.bookRelativePath == relativePath {
            if let idx = pageSlots.firstIndex(where: { $0.key == entry.pageKey }) {
                jumpToPage(idx + 1, animated: true)
            } else {
                jumpToPage(entry.pageNumber, animated: true)
            }
            return true
        }
        NotificationCenter.default.post(
            name: .pencilInkOpenLinkedBook,
            object: nil,
            userInfo: ["relativePath": entry.bookRelativePath, "pageNumber": entry.pageNumber]
        )
        return true
    }

    func pinExcerptFromCurrentPage() {
        let idx = max(0, min(pageSlots.count - 1, toolState.currentPage - 1))
        guard let slot = pageSlots[safe: idx], let pv = pageView(forKey: slot.key) else { return }
        let visibleInContainer = scrollView.convert(scrollView.bounds, to: documentContainer)
        let intersect = visibleInContainer.intersection(pv.frame)
        let localRect: CGRect
        if !intersect.isNull && intersect.width > 40 && intersect.height > 40 {
            localRect = CGRect(
                x: intersect.minX - pv.frame.minX,
                y: intersect.minY - pv.frame.minY,
                width: intersect.width,
                height: intersect.height
            )
        } else {
            localRect = CGRect(x: 0, y: 0, width: slot.size.width, height: min(slot.size.height, slot.size.width * 0.72))
        }
        let targetW: CGFloat = 520
        let scale = targetW / max(1.0, localRect.width)
        let targetH = max(100, min(420, localRect.height * scale))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: targetW, height: targetH), format: fmt).image { rCtx in
            let ctx = rCtx.cgContext
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -localRect.minX, y: -localRect.minY)
            pv.layer.render(in: ctx)
        }
        DispatchQueue.main.async {
            self.toolState.hud.excerptImage = img
            self.toolState.hud.excerptPageIndex = idx
        }
        Haptics.light()
    }

    func dismissExcerptCard() {
        DispatchQueue.main.async {
            self.toolState.hud.excerptImage = nil
            self.toolState.hud.excerptPageIndex = nil
        }
    }

    private func syncUndoFlags() {
        DispatchQueue.main.async {
            self.toolState.canUndo = !self.undoStack.isEmpty
            self.toolState.canRedo = !self.redoStack.isEmpty
        }
    }

    private func scheduleSave() {
        isDirty = true
        saveWorkItem?.cancel()
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        syncManager?.cancelScheduledSync(for: relativePath)
        let item = DispatchWorkItem { [weak self] in
            self?.saveNow(flushDriveImmediately: false)
        }
        saveWorkItem = item
        // Save locally after 0.50s pause; Drive upload batches cleanly after 1.6s of idle!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.50, execute: item)
    }

    private func handleEnteredBackground() {
        lastBackgroundedAt = Date()
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        cancelScrollSettleTimer()
        zoomSettleWorkItem?.cancel()
        zoomSettleWorkItem = nil
        if let p = pagePersistWorkItem {
            p.cancel()
            pagePersistWorkItem = nil
            UserDefaults.standard.set(toolState.currentPage, forKey: lastPageStorageKey)
        }
        stopLaserLoop()
        cancelHoldTimer()
        if (isDirty || hasUncompactedWAL) && activeTextEditor == nil {
            saveNow(flushDriveImmediately: true)
        }
        if inFlightSaveCount > 0 {
            let lock = NSLock()
            var taskID: UIBackgroundTaskIdentifier = .invalid
            let endTask: () -> Void = {
                lock.lock()
                let idToEnd = taskID
                taskID = .invalid
                lock.unlock()
                if idToEnd != .invalid {
                    if Thread.isMainThread {
                        UIApplication.shared.endBackgroundTask(idToEnd)
                    } else {
                        DispatchQueue.main.async {
                            UIApplication.shared.endBackgroundTask(idToEnd)
                        }
                    }
                }
            }
            let acquired = UIApplication.shared.beginBackgroundTask(withName: "PencilInkSave") {
                endTask()
            }
            lock.lock()
            taskID = acquired
            lock.unlock()
            if acquired != .invalid {
                saveQueue.async {
                    endTask()
                }
            }
        }
        // Shed all offscreen bitmaps, RAM LZ4 cache, volatile IOSurface pool, & CGPDF handles for jetsam immunity!
        evictOffscreenBitmaps(keepOnlyVisible: true)
        PageRasterCache.shared.markIdleSurfacesVolatile()
    }

    private func handleReturnedToApp() {
        guard isTabActive,
              AppSettings.shared.syncMode == .smart,
              let sm = syncManager, sm.config.isConnected, sm.config.autoSync else { return }
        let now = Date()
        let awaySec = lastBackgroundedAt.map { now.timeIntervalSince($0) } ?? 0
        let staleCheck = lastDriveSyncCheckAt.map { now.timeIntervalSince($0) >= 20.0 } ?? true
        lastBackgroundedAt = nil
        if awaySec >= 6.0 || staleCheck {
            let rel = relativePath
            Task { @MainActor [weak self] in
                guard let self else { return }
                let res = await sm.checkDriveChangesLightly(forBookRelativePath: rel)
                if res == .bookChanged || awaySec >= 120.0 {
                    self.syncNowWithDrive(silent: true, forceFolderScan: awaySec >= 120.0)
                }
                self.scheduleNextIdleCheck(stage: 0)
            }
        } else if idleCheckTimer == nil {
            scheduleNextIdleCheck(stage: 0)
        }
    }

    /// Foreground-only Adaptive Changes-API Pulse (~300 B when idle, 0 folder scans when unchanged!):
    /// - Active collaboration (stages 0..3): every 6s -> sub-10s cross-device sync!
    /// - Calm (stages 4..6): every 15s
    /// - Idle (stages 7..9): every 45s
    /// - Standby cutoff (stage >= 10): cancels timer completely (0.00 wakeups/hr!) until a real event wakes sync.
    private func scheduleNextIdleCheck(stage: Int) {
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        guard isTabActive,
              AppSettings.shared.syncMode == .smart,
              let sm = syncManager, sm.config.isConnected, sm.config.autoSync else { return }

        guard let delaySec = SyncStandbyPolicy.nextDelaySeconds(
            stage: stage,
            multiplier: PowerGovernor.shared.budget.syncIntervalMultiplier
        ) else {
            return
        }
        let leewaySec = max(1, min(15, delaySec / 3))

        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .seconds(delaySec), leeway: .seconds(leewaySec))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.idleCheckTimer?.cancel()
            self.idleCheckTimer = nil
            Task { @MainActor in
                guard self.isTabActive,
                      AppSettings.shared.syncMode == .smart,
                      let sm = self.syncManager, sm.config.isConnected, sm.config.autoSync else {
                    return
                }
                // Never interrupt active stylus writing, laser, text typing, or unsaved edits!
                if self.activePageView != nil || self.activeTextEditor != nil || self.laserDown || self.isDirty {
                    self.scheduleNextIdleCheck(stage: 0)
                    return
                }
                guard sm.isOnline else {
                    self.scheduleNextIdleCheck(stage: stage + 1)
                    return
                }
                let check = await sm.checkDriveChangesLightly(forBookRelativePath: self.relativePath)
                switch check {
                case .bookChanged:
                    self.syncNowWithDrive(silent: true, forceFolderScan: false) { [weak self] _ in
                        self?.scheduleNextIdleCheck(stage: 0)
                    }
                case .noChanges, .vaultStructureChanged, .failed:
                    self.scheduleNextIdleCheck(stage: stage + 1)
                }
            }
        }
        idleCheckTimer = t
        t.resume()
    }

    func startLiveDriveSync() {
        idleCheckTimer?.cancel()
        idleCheckTimer = nil
        guard isTabActive,
              AppSettings.shared.syncMode == .smart,
              let sm = syncManager, sm.config.isConnected, sm.config.autoSync else { return }
        // Check once cleanly on open / tab focus (bypasses cooldown if Changes API flagged remote updates for this book!)
        let hasPending = sm.hasPendingRemoteOrOfflineUpdate(for: relativePath)
        let recentlyChecked = lastDriveSyncCheckAt.map { Date().timeIntervalSince($0) < 60.0 } ?? false
        if hasPending || !recentlyChecked {
            syncNowWithDrive(silent: true, forceFolderScan: false)
        }
        scheduleNextIdleCheck(stage: 0)
    }

    func syncNowWithDrive(
        silent: Bool = false,
        forceFolderScan: Bool = false,
        onComplete: ((Bool) -> Void)? = nil
    ) {
        guard isInitialInkLoaded, let sm = syncManager else {
            onComplete?(false)
            return
        }
        if isDirty || hasUncompactedWAL {
            saveNow(flushDriveImmediately: false, forceFullCompaction: true)
        }
        let snap = inkDoc
        let url = pdfURL
        let rel = relativePath
        lastDriveSyncCheckAt = Date()
        Task { @MainActor in
            guard sm.config.isConnected else {
                onComplete?(false)
                return
            }
            if let (merged, changed) = await sm.syncBook(
                pdfURL: url,
                relativePath: rel,
                localDoc: snap,
                forceFolderScan: forceFolderScan || !silent,
                pushOnly: false,
                silent: silent
            ) {
                if changed {
                    self.applyRemoteMergedDocument(merged)
                    if !silent { self.toolState.showToast("Synced remote updates") }
                } else if !silent {
                    self.toolState.showToast("Up to date with Google Drive")
                }
                if onComplete == nil && self.isTabActive {
                    self.scheduleNextIdleCheck(stage: 0)
                }
                onComplete?(changed)
            } else {
                onComplete?(false)
            }
        }
    }

    private func flushPendingRemoteDoc() {
        guard activePageView == nil, !laserDown, let pending = pendingRemoteDoc else { return }
        pendingRemoteDoc = nil
        applyRemoteMergedDocument(pending)
    }

    private func applyRemoteMergedDocument(_ remoteMerged: InkDocument) {
        if activePageView != nil || laserDown {
            pendingRemoteDoc = remoteMerged
            return
        }
        // Safely preserve any brand-new local strokes drawn mid-flight while sync was running!
        var combined = remoteMerged
        for (pageKey, localList) in inkDoc.pages {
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

        // Preserve any brand-new local text boxes created mid-flight
        for (pageKey, localBoxes) in inkDoc.texts {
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

        let structureChanged = (inkDoc.blanks != combined.blanks
            || inkDoc.removed != combined.removed
            || inkDoc.extendedMargins != combined.extendedMargins)
        let oldPages = inkDoc.pages
        let oldTexts = inkDoc.texts
        let oldTapes = inkDoc.tapes
        let oldImages = inkDoc.images
        let oldLinks = inkDoc.links
        let layersChanged = (inkDoc.layers != combined.layers)
        inkDoc = combined

        if structureChanged {
            commitActiveTextBox()
            clearLassoSelection(commitFirst: false)
            rebuildPageViews(focusKey: nil)
        } else {
            let hidden = lassoSelection?.hiddenStrokeIDs ?? []
            let activeTextID = activeTextEditor?.originalBox?.id
            for pv in mountedPageViews.values {
                let key = pv.pageKey
                let newStrokes = inkDoc.pages[key] ?? []
                let oldStrokes = oldPages[key] ?? []
                if layersChanged || newStrokes.count != oldStrokes.count || Set(newStrokes.map { $0.id }) != Set(oldStrokes.map { $0.id }) {
                    pv.setStrokes(
                        StudyToolsEngine.visibleStrokes(forPageKey: key, in: inkDoc),
                        hiddenIDs: (lassoSelection?.pageKey == key) ? hidden : []
                    )
                }
                let newTexts = inkDoc.texts[key] ?? []
                let oldT = oldTexts[key] ?? []
                if layersChanged || newTexts != oldT {
                    pv.setTextBoxes(
                        StudyToolsEngine.visibleTextBoxes(forPageKey: key, in: inkDoc),
                        hiddenID: (activeTextEditor?.pageKey == key) ? activeTextID : nil
                    )
                }
                let newTapes = inkDoc.tapes[key] ?? []
                if newTapes != (oldTapes[key] ?? []) {
                    pv.setTapes(newTapes)
                }
                let newImages = inkDoc.images[key] ?? []
                if layersChanged || newImages != (oldImages[key] ?? []) {
                    pv.setImages(
                        StudyToolsEngine.visibleImages(forPageKey: key, in: inkDoc),
                        pdfURL: pdfURL,
                        selectedID: (selectedImagePageKey == key) ? selectedImageID : nil,
                        isCropping: isCroppingImage
                    )
                }
                let newLinks = inkDoc.links[key] ?? []
                if newLinks != (oldLinks[key] ?? []) {
                    pv.setLinks(newLinks)
                }
            }
            syncDocumentMetadataToUI()
        }
        walBaselineDoc = inkDoc
        if !isDirty {
            hasUncompactedWAL = false
        }
    }

    private func scheduleWALCompaction() {
        compactWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.compactWorkItem = nil
            guard self.hasUncompactedWAL else { return }
            self.saveNow(flushDriveImmediately: false, forceFullCompaction: true)
        }
        compactWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 45.0, execute: item)
    }

    func saveNow(flushDriveImmediately: Bool = false, forceFullCompaction: Bool = false) {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        let needsWork = isDirty || ((forceFullCompaction || flushDriveImmediately) && hasUncompactedWAL)
        guard needsWork else { return }
        if !isInitialInkLoaded {
            pendingSaveAfterInitialLoad = true
            return
        }
        let wasDirty = isDirty
        isDirty = false
        var snapshot = inkDoc
        snapshot.name = relativePath
        let docToSave = snapshot
        let targetURL = pdfURL
        let rel = relativePath

        let shouldFullCompact = forceFullCompaction || flushDriveImmediately
        if !shouldFullCompact,
           let base = walBaselineDoc,
           let deltas = InkWALStore.computeDelta(from: base, to: docToSave) {
            if deltas.isEmpty {
                return
            }
            walBaselineDoc = docToSave
            hasUncompactedWAL = true
            inFlightSaveCount += 1
            saveQueue.async { [weak self] in
                var writeError: Error?
                do {
                    try InkWALStore.append(deltas, for: targetURL)
                } catch {
                    writeError = error
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.inFlightSaveCount = max(0, self.inFlightSaveCount - 1)
                    if writeError != nil {
                        self.isDirty = true
                        self.walBaselineDoc = base
                        self.toolState.showToast("Could not save changes")
                        return
                    }
                    self.toolState.saveStatus = "Saved"
                    self.scheduleWALCompaction()
                    guard let sm = self.syncManager,
                          sm.config.isConnected,
                          sm.config.autoSync,
                          AppSettings.shared.syncMode == .smart,
                          self.activePageView == nil && self.activeTextEditor == nil else { return }
                    sm.scheduleBookSync(
                        pdfURL: targetURL,
                        relativePath: rel,
                        delaySeconds: 1.6,
                        localDocProvider: { [weak self] in self?.inkDoc ?? docToSave },
                        onMerged: { [weak self] merged in self?.applyRemoteMergedDocument(merged) }
                    )
                    self.scheduleNextIdleCheck(stage: 0)
                }
            }
            return
        }

        compactWorkItem?.cancel()
        compactWorkItem = nil
        walBaselineDoc = docToSave
        hasUncompactedWAL = false
        inFlightSaveCount += 1
        saveQueue.async { [weak self] in
            var saveError: Error?
            do {
                try docToSave.save(for: targetURL)
            } catch {
                saveError = error
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inFlightSaveCount = max(0, self.inFlightSaveCount - 1)
                if saveError != nil {
                    if wasDirty { self.isDirty = true }
                    self.hasUncompactedWAL = true
                    self.toolState.showToast("Could not save changes")
                    return
                }
                self.toolState.saveStatus = "Saved"
                guard let sm = self.syncManager,
                      sm.config.isConnected,
                      sm.config.autoSync,
                      AppSettings.shared.syncMode == .smart else { return }
                if flushDriveImmediately {
                    sm.cancelScheduledSync(for: rel)
                    self.syncNowWithDrive(silent: true, forceFolderScan: false)
                } else if self.activePageView == nil && self.activeTextEditor == nil {
                    // Batch edits and push cleanly 1.6 seconds after pen-up (capped at 8s during nonstop writing)!
                    sm.scheduleBookSync(
                        pdfURL: targetURL,
                        relativePath: rel,
                        delaySeconds: 1.6,
                        localDocProvider: { [weak self] in self?.inkDoc ?? docToSave },
                        onMerged: { [weak self] merged in self?.applyRemoteMergedDocument(merged) }
                    )
                    self.scheduleNextIdleCheck(stage: 0)
                }
            }
        }
    }
}


extension PDFNotebookViewController: UIPencilInteractionDelegate {
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard isTabActive else { return }
        let action = AppSettings.shared.pencilDoubleTap
        switch action {
        case .off:
            return
        case .switchEraser:
            let next: DrawingTool = (toolState.tool == .eraser) ? .pen : .eraser
            toolState.previousTool = toolState.tool
            toolState.tool = next
            onToolChanged(to: next)
            Haptics.light()
            toolState.showToast(next == .eraser ? "Eraser" : "Pen")
        case .switchLastTool:
            let cur = toolState.tool
            let prev = (toolState.previousTool == cur) ? .eraser : toolState.previousTool
            toolState.previousTool = cur
            toolState.tool = prev
            onToolChanged(to: prev)
            Haptics.light()
            toolState.showToast(prev.rawValue.capitalized)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

struct PDFNotebookRepresentable: UIViewControllerRepresentable {
    let pdfURL: URL
    let relativePath: String
    let toolState: NotebookToolState
    let syncManager: DriveSyncManager
    let isActive: Bool
    let topChromeInset: CGFloat
    let onScrollChromeHiddenChanged: (Bool) -> Void
    let onRequestReturnToLibrary: () -> Void
    let controllerBox: ControllerBox

    final class ControllerBox {
        weak var vc: PDFNotebookViewController?
    }

    func makeUIViewController(context: Context) -> PDFNotebookViewController {
        let vc = PDFNotebookViewController(
            pdfURL: pdfURL,
            relativePath: relativePath,
            toolState: toolState,
            syncManager: syncManager,
            isActive: isActive
        )
        vc.onScrollChromeHiddenChanged = onScrollChromeHiddenChanged
        vc.onRequestReturnToLibrary = onRequestReturnToLibrary
        vc.updateTopChromeInset(topChromeInset)
        controllerBox.vc = vc
        return vc
    }

    func updateUIViewController(_ uiViewController: PDFNotebookViewController, context: Context) {
        controllerBox.vc = uiViewController
        uiViewController.onScrollChromeHiddenChanged = onScrollChromeHiddenChanged
        uiViewController.onRequestReturnToLibrary = onRequestReturnToLibrary
        uiViewController.updateTopChromeInset(topChromeInset)
        uiViewController.setTabActive(isActive)
    }
}
