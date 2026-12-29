import AppKit
import Combine
import QuartzCore
import UniformTypeIdentifiers

private enum MacLibrarySection: Int {
    case documents = 0
    case journals = 1
}

private enum MacLibraryQuickFilter: Int, CaseIterable {
    case all = 0
    case recent = 1
    case favorites = 2
    case annotated = 3

    var title: String {
        switch self {
        case .all: return "All"
        case .recent: return "Recent"
        case .favorites: return "Favorites"
        case .annotated: return "Annotated"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "tray.full"
        case .recent: return "clock"
        case .favorites: return "star.fill"
        case .annotated: return "highlighter"
        }
    }
}

private enum MacLibraryGridEntry {
    case newTile(isJournals: Bool)
    case folder(FolderItem)
    case document(PDFItem)
}

private enum MacLibraryListRow {
    case folder(FolderItem)
    case document(PDFItem)
}

/// Lightweight `NSScrollView` subclass supporting native macOS 2-finger & 3-finger horizontal trackpad swipes
/// for folder back/forward history and `Documents <-> Journals` switching (zero idle CPU!).
private final class MacSwipeableLibraryScrollView: NSScrollView {
    var canSwipeDelta: ((Int) -> Bool)?
    var onSwipeDelta: ((Int) -> Void)?
    private var isTrackingSwipe = false

    override func wantsScrollEventsForSwipeTracking(on axis: NSEvent.GestureAxis) -> Bool {
        axis == .horizontal
    }

    override func swipe(with event: NSEvent) {
        if event.deltaX > 0 {
            if canSwipeDelta?(-1) == true { onSwipeDelta?(-1) }
        } else if event.deltaX < 0 {
            if canSwipeDelta?(1) == true { onSwipeDelta?(1) }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas,
           !isTrackingSwipe,
           NSEvent.isSwipeTrackingFromScrollEventsEnabled,
           event.phase == .began,
           abs(event.scrollingDeltaX) > max(2.5, abs(event.scrollingDeltaY) * 1.8) {
            let canBack = canSwipeDelta?(-1) ?? false
            let canFwd = canSwipeDelta?(1) ?? false
            if canBack || canFwd {
                isTrackingSwipe = true
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                var committed = 0
                event.trackSwipeEvent(
                    options: [.lockDirection, .clampGestureAmount],
                    dampenAmountThresholdMin: canFwd ? -1.0 : 0.0,
                    max: canBack ? 1.0 : 0.0
                ) { [weak self] amount, phase, isComplete, _ in
                    guard let self else { return }
                    if !reduceMotion {
                        let shiftX = amount * min(72.0, self.bounds.width * 0.10)
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.contentView.layer?.sublayerTransform = abs(shiftX) > 0.5
                            ? CATransform3DMakeTranslation(shiftX, 0, 0)
                            : CATransform3DIdentity
                        CATransaction.commit()
                    }
                    if phase.contains(.ended) {
                        if amount > 0.45 && canBack { committed = -1 }
                        else if amount < -0.45 && canFwd { committed = 1 }
                    }
                    if isComplete {
                        self.isTrackingSwipe = false
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.contentView.layer?.sublayerTransform = CATransform3DIdentity
                        CATransaction.commit()
                        if committed != 0 {
                            self.onSwipeDelta?(committed)
                        }
                    }
                }
                return
            }
        }
        super.scrollWheel(with: event)
    }
}

/// Keyboard-navigable `NSCollectionView` for Library Grid mode.
private final class MacKeyboardCollectionView: NSCollectionView {
    var onOpenSelected: (() -> Void)?
    var onNavigateBack: (() -> Void)?
    var onFocusSearch: (() -> Void)?
    var onEscape: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        if mods.isEmpty {
            switch event.keyCode {
            case 36, 76: // Return / Enter
                onOpenSelected?()
                return
            case 51, 117: // Delete / Forward Delete
                onNavigateBack?()
                return
            case 53: // Esc
                onEscape?()
                return
            case 123, 124, 125, 126: // Arrow keys: seed selection at first item if none
                if selectionIndexPaths.isEmpty && numberOfSections > 0 && numberOfItems(inSection: 0) > 0 {
                    let ip = IndexPath(item: 0, section: 0)
                    selectItems(at: [ip], scrollPosition: .nearestHorizontalEdge)
                    return
                }
            default:
                break
            }
            if event.charactersIgnoringModifiers == "/" {
                onFocusSearch?()
                return
            }
        }
        super.keyDown(with: event)
    }
}

/// Keyboard-navigable `NSTableView` for Library List mode.
private final class MacKeyboardTableView: NSTableView {
    var onOpenSelected: (() -> Void)?
    var onNavigateBack: (() -> Void)?
    var onFocusSearch: (() -> Void)?
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        if mods.isEmpty {
            switch event.keyCode {
            case 36, 76: // Return / Enter
                onOpenSelected?()
                return
            case 51, 117: // Delete / Forward Delete
                onNavigateBack?()
                return
            case 53: // Esc
                onEscape?()
                return
            case 125, 126: // Down / Up arrows: seed selection at row 0 if none
                if selectedRow < 0 && numberOfRows > 0 {
                    selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    scrollRowToVisible(0)
                    return
                }
            default:
                break
            }
            if event.charactersIgnoringModifiers == "/" {
                onFocusSearch?()
                return
            }
        }
        super.keyDown(with: event)
    }
}

/// Custom Goodnotes-style Sky-Blue Folder artwork rendered crisply in CoreGraphics.
private final class MacFolderArtworkView: NSView {
    private static let tabFillColor = NSColor(red: 0.24, green: 0.56, blue: 0.90, alpha: 1.0).cgColor
    private static let topHighlightColor = NSColor.white.withAlphaComponent(0.32).cgColor
    private static let bodyGradient: CGGradient? = {
        let topCol = NSColor(
            red: DesignTokens.skyFolderTopRGB.r,
            green: DesignTokens.skyFolderTopRGB.g,
            blue: DesignTokens.skyFolderTopRGB.b,
            alpha: 1.0
        ).cgColor
        let botCol = NSColor(
            red: DesignTokens.skyFolderBottomRGB.r,
            green: DesignTokens.skyFolderBottomRGB.g,
            blue: DesignTokens.skyFolderBottomRGB.b,
            alpha: 1.0
        ).cgColor
        return CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [topCol, botCol] as CFArray,
            locations: [0.0, 1.0]
        )
    }()

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width
        let h = bounds.height
        guard w > 12, h > 12 else { return }

        // Back folder tab (top-left)
        let tabH = h * 0.18
        let tabW = w * 0.42
        let tabRect = CGRect(x: 2, y: h - tabH - 2, width: tabW, height: tabH)
        let tabPath = CGPath(roundedRect: tabRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState()
        ctx.setFillColor(Self.tabFillColor)
        ctx.addPath(tabPath)
        ctx.fillPath()
        ctx.restoreGState()

        // Main rounded folder body with studio sky gradient
        let bodyRect = CGRect(x: 2, y: 2, width: w - 4, height: h - tabH * 0.68 - 2)
        let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()

        if let grad = Self.bodyGradient {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
                end: CGPoint(x: bodyRect.midX, y: bodyRect.minY),
                options: []
            )
        }

        // Subtle crisp top inner highlight lip
        ctx.setStrokeColor(Self.topHighlightColor)
        ctx.setLineWidth(1.2)
        ctx.move(to: CGPoint(x: bodyRect.minX + 8, y: bodyRect.maxY - 1.5))
        ctx.addLine(to: CGPoint(x: bodyRect.maxX - 8, y: bodyRect.maxY - 1.5))
        ctx.strokePath()
        ctx.restoreGState()
    }
}

/// Dashed "+ New..." / "+ New Journal..." grid tile mirroring the iPadOS Home screen.
private final class MacNewTileGridItem: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("MacNewTileGridItem")

    private let cardRoot = NSView()
    private let dashedBox = NSView()
    private let dashedBorder = CAShapeLayer()
    private let plusIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "New…")
    private let subtitleLabel = NSTextField(labelWithString: "Notebook, Folder, PDF")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isJournalsMode = false
    var onTrigger: ((NSView) -> Void)?

    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 174, height: 222))
        setupUI()
    }

    private func setupUI() {
        cardRoot.translatesAutoresizingMaskIntoConstraints = false
        cardRoot.wantsLayer = true
        cardRoot.layer?.cornerRadius = DesignTokens.radiusCard
        view.addSubview(cardRoot)

        dashedBox.translatesAutoresizingMaskIntoConstraints = false
        dashedBox.wantsLayer = true
        dashedBox.layer?.cornerRadius = 10
        dashedBox.layer?.backgroundColor = DesignTokens.nsSubtleFill.cgColor
        dashedBorder.fillColor = NSColor.clear.cgColor
        dashedBorder.lineWidth = 1.6
        dashedBorder.lineDashPattern = [6, 4]
        dashedBox.layer?.addSublayer(dashedBorder)
        cardRoot.addSubview(dashedBox)

        plusIcon.translatesAutoresizingMaskIntoConstraints = false
        plusIcon.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New")
        plusIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .light)
        dashedBox.addSubview(plusIcon)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.alignment = .center
        cardRoot.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        cardRoot.addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            cardRoot.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            cardRoot.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            cardRoot.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            cardRoot.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),

            dashedBox.topAnchor.constraint(equalTo: cardRoot.topAnchor, constant: 12),
            dashedBox.centerXAnchor.constraint(equalTo: cardRoot.centerXAnchor),
            dashedBox.widthAnchor.constraint(equalToConstant: 112),
            dashedBox.heightAnchor.constraint(equalToConstant: 148),

            plusIcon.centerXAnchor.constraint(equalTo: dashedBox.centerXAnchor),
            plusIcon.centerYAnchor.constraint(equalTo: dashedBox.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: dashedBox.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: cardRoot.leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: cardRoot.trailingAnchor, constant: -8),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: cardRoot.leadingAnchor, constant: 8),
            subtitleLabel.trailingAnchor.constraint(equalTo: cardRoot.trailingAnchor, constant: -8)
        ])

        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        view.addTrackingArea(area)
        trackingArea = area
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dashedBorder.frame = dashedBox.bounds
        dashedBorder.path = CGPath(roundedRect: dashedBox.bounds.insetBy(dx: 1, dy: 1), cornerWidth: 10, cornerHeight: 10, transform: nil)
        CATransaction.commit()
    }

    func configure(isJournals: Bool) {
        self.isJournalsMode = isJournals
        titleLabel.stringValue = isJournals ? "New Journal…" : "New…"
        subtitleLabel.stringValue = isJournals ? "Hobonichi Weeks" : "Notebook, Folder, PDF"
        refreshVisuals()
    }

    override var isSelected: Bool {
        didSet { refreshVisuals() }
    }

    private func refreshVisuals() {
        let tint = isJournalsMode ? DesignTokens.nsWarmGold : DesignTokens.nsAccent
        let active = isHovered || isSelected
        plusIcon.contentTintColor = tint
        titleLabel.textColor = tint
        dashedBorder.strokeColor = tint.withAlphaComponent(active ? 0.92 : 0.45).cgColor
        dashedBorder.lineWidth = isSelected ? 2.2 : 1.6
        dashedBox.layer?.backgroundColor = (active ? tint.withAlphaComponent(isSelected ? 0.14 : 0.10) : DesignTokens.nsSubtleFill).cgColor
        cardRoot.layer?.backgroundColor = isSelected ? tint.withAlphaComponent(0.08).cgColor : NSColor.clear.cgColor
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshVisuals()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshVisuals()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onTrigger?(dashedBox)
    }
}

/// Inline Sky-Blue Folder card matching the iPadOS Home screen folder tiles.
private final class MacFolderGridItem: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("MacFolderGridItem")

    private let cardRoot = NSView()
    private let artwork = MacFolderArtworkView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var representedFolder: FolderItem?
    var onOpen: ((FolderItem) -> Void)?
    var contextMenuProvider: ((FolderItem) -> NSMenu)?

    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 174, height: 222))
        setupUI()
    }

    private func setupUI() {
        cardRoot.translatesAutoresizingMaskIntoConstraints = false
        cardRoot.wantsLayer = true
        cardRoot.layer?.cornerRadius = DesignTokens.radiusCard
        cardRoot.layer?.borderWidth = 1.0
        cardRoot.layer?.borderColor = NSColor.clear.cgColor
        view.addSubview(cardRoot)

        artwork.translatesAutoresizingMaskIntoConstraints = false
        cardRoot.addSubview(artwork)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.usesSingleLineMode = false
        titleLabel.cell?.wraps = true
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 2
        cardRoot.addSubview(titleLabel)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .center
        cardRoot.addSubview(countLabel)

        NSLayoutConstraint.activate([
            cardRoot.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            cardRoot.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            cardRoot.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            cardRoot.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),

            artwork.topAnchor.constraint(equalTo: cardRoot.topAnchor, constant: 34),
            artwork.centerXAnchor.constraint(equalTo: cardRoot.centerXAnchor),
            artwork.widthAnchor.constraint(equalToConstant: 128),
            artwork.heightAnchor.constraint(equalToConstant: 104),

            titleLabel.topAnchor.constraint(equalTo: artwork.bottomAnchor, constant: 24),
            titleLabel.leadingAnchor.constraint(equalTo: cardRoot.leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: cardRoot.trailingAnchor, constant: -8),

            countLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            countLabel.leadingAnchor.constraint(equalTo: cardRoot.leadingAnchor, constant: 8),
            countLabel.trailingAnchor.constraint(equalTo: cardRoot.trailingAnchor, constant: -8)
        ])

        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        view.addTrackingArea(area)
        trackingArea = area
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        representedFolder = nil
        updateHighlight(animated: false)
    }

    func configure(folder: FolderItem) {
        representedFolder = folder
        titleLabel.stringValue = folder.name
        countLabel.stringValue = "\(folder.pdfCount) \(folder.pdfCount == 1 ? "document" : "documents")"
        isHovered = false
        updateHighlight(animated: false)
    }

    override var isSelected: Bool {
        didSet { updateHighlight(animated: true) }
    }

    private func updateHighlight(animated: Bool) {
        let bg = isSelected
            ? DesignTokens.nsAccentSoft.cgColor
            : (isHovered ? DesignTokens.nsCardHover.cgColor : NSColor.clear.cgColor)
        let border = isSelected
            ? DesignTokens.nsFocusRing.cgColor
            : (isHovered ? DesignTokens.nsElevatedBorder.cgColor : NSColor.clear.cgColor)
        let borderW: CGFloat = isSelected ? 1.5 : 1.0
        let apply = {
            self.cardRoot.layer?.backgroundColor = bg
            self.cardRoot.layer?.borderColor = border
            self.cardRoot.layer?.borderWidth = borderW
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

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateHighlight(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateHighlight(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if let f = representedFolder {
            onOpen?(f)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        super.rightMouseDown(with: event)
        if let f = representedFolder, let menu = contextMenuProvider?(f) {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }
}

/// Interactive Studio Craft Grid Cover Card (`NSCollectionViewItem`) with hover lift,
/// aspect-fitted PDF page-1 previews, Hobonichi fabric spine covers, & Ink/Favorite badges.
private final class MacDocumentGridItem: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("MacDocumentGridItem")

    private let cardRoot = NSView()
    private let coverStage = NSView()
    private let coverFrameView = NSView()
    private let coverImageView = NSImageView()
    private let spineStripe = NSView()
    private let hoboCard = NSView()
    private let hoboTagLabel = NSTextField(labelWithString: "HOBONICHI")
    private let hoboTitleLabel = NSTextField(wrappingLabelWithString: "")
    private let inkDot = NSView()
    private let starIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    private var coverWConstraint: NSLayoutConstraint?
    private var coverHConstraint: NSLayoutConstraint?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var representedItem: PDFItem?
    var representedItemID: String = ""
    var onOpen: ((PDFItem) -> Void)?
    var contextMenuProvider: ((PDFItem) -> NSMenu)?

    private static let titleFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    private static let subFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)
    private static let starSymbol = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "Favorite")
    private static let docSymbol = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: "PDF")

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 174, height: 222))
        self.view = root
        setupUI()
    }

    private func setupUI() {
        cardRoot.translatesAutoresizingMaskIntoConstraints = false
        cardRoot.wantsLayer = true
        cardRoot.layer?.cornerRadius = DesignTokens.radiusCard
        cardRoot.layer?.backgroundColor = NSColor.clear.cgColor
        cardRoot.layer?.borderWidth = 1.0
        cardRoot.layer?.borderColor = NSColor.clear.cgColor
        view.addSubview(cardRoot)

        coverStage.translatesAutoresizingMaskIntoConstraints = false
        cardRoot.addSubview(coverStage)

        coverFrameView.translatesAutoresizingMaskIntoConstraints = false
        coverFrameView.wantsLayer = true
        coverFrameView.layer?.cornerRadius = 8
        coverFrameView.layer?.masksToBounds = true
        coverFrameView.layer?.borderWidth = 0.8
        coverFrameView.layer?.borderColor = DesignTokens.nsPageBorder.cgColor
        coverFrameView.layer?.backgroundColor = NSColor.white.cgColor
        coverStage.addSubview(coverFrameView)

        coverImageView.translatesAutoresizingMaskIntoConstraints = false
        coverImageView.imageScaling = .scaleProportionallyUpOrDown
        coverFrameView.addSubview(coverImageView)

        spineStripe.translatesAutoresizingMaskIntoConstraints = false
        spineStripe.wantsLayer = true
        spineStripe.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        spineStripe.isHidden = true
        coverFrameView.addSubview(spineStripe)

        hoboCard.translatesAutoresizingMaskIntoConstraints = false
        hoboCard.wantsLayer = true
        hoboCard.layer?.cornerRadius = 5
        hoboCard.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.94).cgColor
        hoboCard.isHidden = true
        coverFrameView.addSubview(hoboCard)

        hoboTagLabel.translatesAutoresizingMaskIntoConstraints = false
        hoboTagLabel.font = NSFont.systemFont(ofSize: 7.5, weight: .heavy)
        hoboTagLabel.textColor = NSColor(red: 0.61, green: 0.49, blue: 0.33, alpha: 1.0)
        hoboTagLabel.alignment = .center
        hoboCard.addSubview(hoboTagLabel)

        hoboTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        hoboTitleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        hoboTitleLabel.textColor = NSColor(white: 0.14, alpha: 1.0)
        hoboTitleLabel.alignment = .center
        hoboTitleLabel.maximumNumberOfLines = 3
        hoboTitleLabel.lineBreakMode = .byTruncatingTail
        hoboCard.addSubview(hoboTitleLabel)

        inkDot.translatesAutoresizingMaskIntoConstraints = false
        inkDot.wantsLayer = true
        inkDot.layer?.cornerRadius = 4.5
        inkDot.layer?.backgroundColor = DesignTokens.nsAccent.cgColor
        inkDot.layer?.borderWidth = 1.5
        inkDot.layer?.borderColor = NSColor.white.cgColor
        inkDot.isHidden = true
        coverFrameView.addSubview(inkDot)

        starIcon.translatesAutoresizingMaskIntoConstraints = false
        starIcon.image = Self.starSymbol
        starIcon.contentTintColor = DesignTokens.nsWarmGold
        starIcon.isHidden = true
        coverFrameView.addSubview(starIcon)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = Self.titleFont
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.usesSingleLineMode = false
        titleLabel.cell?.wraps = true
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 2
        cardRoot.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = Self.subFont
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingTail
        cardRoot.addSubview(subtitleLabel)

        let cw = coverFrameView.widthAnchor.constraint(equalToConstant: 112)
        let ch = coverFrameView.heightAnchor.constraint(equalToConstant: 150)
        coverWConstraint = cw
        coverHConstraint = ch

        NSLayoutConstraint.activate([
            cardRoot.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            cardRoot.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            cardRoot.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            cardRoot.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),

            coverStage.topAnchor.constraint(equalTo: cardRoot.topAnchor, constant: 8),
            coverStage.leadingAnchor.constraint(equalTo: cardRoot.leadingAnchor, constant: 10),
            coverStage.trailingAnchor.constraint(equalTo: cardRoot.trailingAnchor, constant: -10),
            coverStage.heightAnchor.constraint(equalToConstant: 154),

            coverFrameView.centerXAnchor.constraint(equalTo: coverStage.centerXAnchor),
            coverFrameView.bottomAnchor.constraint(equalTo: coverStage.bottomAnchor, constant: -2),
            cw, ch,

            coverImageView.topAnchor.constraint(equalTo: coverFrameView.topAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverFrameView.bottomAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverFrameView.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverFrameView.trailingAnchor),

            spineStripe.topAnchor.constraint(equalTo: coverFrameView.topAnchor),
            spineStripe.bottomAnchor.constraint(equalTo: coverFrameView.bottomAnchor),
            spineStripe.leadingAnchor.constraint(equalTo: coverFrameView.leadingAnchor),
            spineStripe.widthAnchor.constraint(equalToConstant: 11),

            hoboCard.topAnchor.constraint(equalTo: coverFrameView.topAnchor, constant: 18),
            hoboCard.leadingAnchor.constraint(equalTo: coverFrameView.leadingAnchor, constant: 18),
            hoboCard.trailingAnchor.constraint(equalTo: coverFrameView.trailingAnchor, constant: -10),

            hoboTagLabel.topAnchor.constraint(equalTo: hoboCard.topAnchor, constant: 6),
            hoboTagLabel.leadingAnchor.constraint(equalTo: hoboCard.leadingAnchor, constant: 5),
            hoboTagLabel.trailingAnchor.constraint(equalTo: hoboCard.trailingAnchor, constant: -5),

            hoboTitleLabel.topAnchor.constraint(equalTo: hoboTagLabel.bottomAnchor, constant: 3),
            hoboTitleLabel.leadingAnchor.constraint(equalTo: hoboCard.leadingAnchor, constant: 5),
            hoboTitleLabel.trailingAnchor.constraint(equalTo: hoboCard.trailingAnchor, constant: -5),
            hoboTitleLabel.bottomAnchor.constraint(equalTo: hoboCard.bottomAnchor, constant: -7),

            inkDot.topAnchor.constraint(equalTo: coverFrameView.topAnchor, constant: 6),
            inkDot.trailingAnchor.constraint(equalTo: coverFrameView.trailingAnchor, constant: -6),
            inkDot.widthAnchor.constraint(equalToConstant: 9),
            inkDot.heightAnchor.constraint(equalToConstant: 9),

            starIcon.topAnchor.constraint(equalTo: coverFrameView.topAnchor, constant: 5),
            starIcon.leadingAnchor.constraint(equalTo: coverFrameView.leadingAnchor, constant: 6),
            starIcon.widthAnchor.constraint(equalToConstant: 12),
            starIcon.heightAnchor.constraint(equalToConstant: 12),

            titleLabel.topAnchor.constraint(equalTo: coverStage.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: cardRoot.leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: cardRoot.trailingAnchor, constant: -8),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: cardRoot.leadingAnchor, constant: 8),
            subtitleLabel.trailingAnchor.constraint(equalTo: cardRoot.trailingAnchor, constant: -8)
        ])

        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        view.addTrackingArea(area)
        trackingArea = area
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        representedItem = nil
        representedItemID = ""
        coverImageView.image = nil
        inkDot.isHidden = true
        starIcon.isHidden = true
        updateCardHighlight(animated: false)
    }

    override var isSelected: Bool {
        didSet { updateCardHighlight(animated: true) }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateCardHighlight(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateCardHighlight(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, let item = representedItem {
            onOpen?(item)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        super.rightMouseDown(with: event)
        if let item = representedItem, let menu = contextMenuProvider?(item) {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }

    private func updateCardHighlight(animated: Bool) {
        let active = isSelected || isHovered
        let bg = isSelected
            ? DesignTokens.nsAccentSoft.cgColor
            : (isHovered ? DesignTokens.nsCardHover.cgColor : NSColor.clear.cgColor)
        let border = isSelected
            ? DesignTokens.nsFocusRing.cgColor
            : (isHovered ? DesignTokens.nsElevatedBorder.cgColor : NSColor.clear.cgColor)
        let borderW: CGFloat = isSelected ? 1.5 : 1.0
        let coverBorder = active
            ? DesignTokens.nsFocusRing.cgColor
            : DesignTokens.nsPageBorder.cgColor

        let apply = {
            self.cardRoot.layer?.backgroundColor = bg
            self.cardRoot.layer?.borderColor = border
            self.cardRoot.layer?.borderWidth = borderW
            self.coverFrameView.layer?.borderColor = coverBorder
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.13
                apply()
            }
        } else {
            apply()
        }
    }

    private func applyAspectFit(for size: NSSize) {
        let maxW: CGFloat = 148
        let maxH: CGFloat = 150
        let ratio = max(0.58, min(1.75, size.width / max(1, size.height)))
        var w = maxW
        var h = w / ratio
        if h > maxH {
            h = maxH
            w = h * ratio
        }
        coverWConstraint?.constant = max(72, w.rounded())
        coverHConstraint?.constant = max(72, h.rounded())
    }

    func configure(item: PDFItem, isFavorite: Bool, dateString: String, vault: VaultManager) {
        representedItem = item
        representedItemID = item.id
        titleLabel.stringValue = item.name
        subtitleLabel.stringValue = dateString
        inkDot.isHidden = !item.hasInk
        starIcon.isHidden = !isFavorite
        isHovered = false
        updateCardHighlight(animated: false)

        if item.isHobonichi {
            let pal = HobonichiEngine.palette(for: item.name, customID: vault.coverColors[item.relativePath])
            applyAspectFit(for: NSSize(width: 74, height: 100))
            coverFrameView.layer?.backgroundColor = pal.bgColor.cgColor
            coverImageView.image = nil
            spineStripe.isHidden = false
            hoboCard.isHidden = false
            hoboTagLabel.isHidden = false
            hoboTitleLabel.stringValue = item.name
            return
        }

        spineStripe.isHidden = true
        hoboCard.isHidden = true
        coverFrameView.layer?.backgroundColor = NSColor.white.cgColor
        if let cached = vault.cachedCoverThumb(for: item) {
            applyAspectFit(for: cached.size)
            coverImageView.imageScaling = .scaleProportionallyUpOrDown
            coverImageView.image = cached
        } else {
            applyAspectFit(for: NSSize(width: 595, height: 842))
            coverImageView.imageScaling = .scaleNone
            coverImageView.contentTintColor = .tertiaryLabelColor
            coverImageView.image = Self.docSymbol
            let expectedID = item.id
            vault.loadCoverThumb(for: item) { [weak self] img in
                guard let self, self.representedItemID == expectedID, let img else { return }
                self.applyAspectFit(for: img.size)
                self.coverImageView.imageScaling = .scaleProportionallyUpOrDown
                self.coverImageView.image = img
            }
        }
    }
}

/// Compact List row for inline Folders.
private final class MacFolderRowCell: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView()

    private static let folderIcon = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Folder")
    private static let chevronIcon = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
    private static let folderTint = NSColor(
        red: DesignTokens.skyFolderTopRGB.r,
        green: DesignTokens.skyFolderTopRGB.g,
        blue: DesignTokens.skyFolderTopRGB.b,
        alpha: 1.0
    )

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = Self.folderIcon
        iconView.contentTintColor = Self.folderTint
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        addSubview(iconView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = NSFont.systemFont(ofSize: 11.5)
        metaLabel.textColor = .secondaryLabelColor
        addSubview(metaLabel)

        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.image = Self.chevronIcon
        chevron.contentTintColor = .tertiaryLabelColor
        addSubview(chevron)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -10),

            metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            metaLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),

            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 12),
            chevron.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(folder: FolderItem) {
        nameLabel.stringValue = folder.name
        metaLabel.stringValue = "\(folder.pdfCount) \(folder.pdfCount == 1 ? "document" : "documents")"
    }
}

/// Compact List row with Studio Craft thumbnail, Ink pill badge, Favorite star, and folder subtitle.
private final class MacDocumentRowCell: NSTableCellView {
    private let thumbBox = NSView()
    private let thumbImageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let inkBadge = NSTextField(labelWithString: "Ink")
    private let starImageView = NSImageView()
    var representedItemID: String = ""

    private static let titleFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    private static let metaFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    private static let badgeFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
    private static let starIcon = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "Favorite")
    private static let docPlaceholder = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: "PDF")
    private static let calendarIcon = NSImage(systemSymbolName: "calendar", accessibilityDescription: "Journal")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        thumbBox.translatesAutoresizingMaskIntoConstraints = false
        thumbBox.wantsLayer = true
        thumbBox.layer?.cornerRadius = 5
        thumbBox.layer?.masksToBounds = true
        thumbBox.layer?.borderWidth = 0.7
        thumbBox.layer?.borderColor = DesignTokens.nsPageBorder.cgColor
        addSubview(thumbBox)

        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbImageView.imageScaling = .scaleProportionallyUpOrDown
        thumbBox.addSubview(thumbImageView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = Self.titleFont
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = Self.metaFont
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        addSubview(metaLabel)

        inkBadge.translatesAutoresizingMaskIntoConstraints = false
        inkBadge.font = Self.badgeFont
        inkBadge.textColor = DesignTokens.nsAccent
        inkBadge.alignment = .center
        inkBadge.wantsLayer = true
        inkBadge.layer?.cornerRadius = 7
        inkBadge.layer?.backgroundColor = DesignTokens.nsAccent.withAlphaComponent(0.14).cgColor
        addSubview(inkBadge)

        starImageView.translatesAutoresizingMaskIntoConstraints = false
        starImageView.image = Self.starIcon
        starImageView.contentTintColor = DesignTokens.nsWarmGold
        addSubview(starImageView)

        NSLayoutConstraint.activate([
            thumbBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            thumbBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbBox.widthAnchor.constraint(equalToConstant: 32),
            thumbBox.heightAnchor.constraint(equalToConstant: 42),

            thumbImageView.topAnchor.constraint(equalTo: thumbBox.topAnchor),
            thumbImageView.bottomAnchor.constraint(equalTo: thumbBox.bottomAnchor),
            thumbImageView.leadingAnchor.constraint(equalTo: thumbBox.leadingAnchor),
            thumbImageView.trailingAnchor.constraint(equalTo: thumbBox.trailingAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: thumbBox.trailingAnchor, constant: 12),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: inkBadge.leadingAnchor, constant: -10),

            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: inkBadge.leadingAnchor, constant: -10),

            starImageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            starImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            starImageView.widthAnchor.constraint(equalToConstant: 13),
            starImageView.heightAnchor.constraint(equalToConstant: 13),

            inkBadge.trailingAnchor.constraint(equalTo: starImageView.leadingAnchor, constant: -8),
            inkBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            inkBadge.widthAnchor.constraint(equalToConstant: 34),
            inkBadge.heightAnchor.constraint(equalToConstant: 17)
        ])
    }

    func configure(item: PDFItem, isFavorite: Bool, dateString: String, vault: VaultManager) {
        representedItemID = item.id
        titleLabel.stringValue = item.name
        let folderPart = item.relativeFolder.isEmpty ? "Vault Root" : item.relativeFolder
        metaLabel.stringValue = "\(folderPart)  ·  \(dateString)"
        inkBadge.isHidden = !item.hasInk
        starImageView.isHidden = !isFavorite

        if item.isHobonichi {
            let pal = HobonichiEngine.palette(for: item.name, customID: vault.coverColors[item.relativePath])
            thumbBox.layer?.backgroundColor = pal.bgColor.cgColor
            thumbImageView.image = Self.calendarIcon
            thumbImageView.contentTintColor = .white
            thumbImageView.imageScaling = .scaleNone
            return
        }

        thumbBox.layer?.backgroundColor = NSColor.white.cgColor
        thumbImageView.contentTintColor = .tertiaryLabelColor
        if let cached = vault.cachedCoverThumb(for: item) {
            thumbImageView.imageScaling = .scaleProportionallyUpOrDown
            thumbImageView.image = cached
        } else {
            thumbImageView.imageScaling = .scaleNone
            thumbImageView.image = Self.docPlaceholder
            let expectedID = item.id
            vault.loadCoverThumb(for: item) { [weak self] img in
                guard let self, self.representedItemID == expectedID, let img else { return }
                self.thumbImageView.imageScaling = .scaleProportionallyUpOrDown
                self.thumbImageView.image = img
            }
        }
    }
}

/// Appearance-aware root NSView so switching macOS Dark/Light mode re-tints opaque `DesignTokens` layers immediately.
private final class MacThemeObserverView: NSView {
    var onAppearanceChanged: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

/// Unified iPad-Style macOS Home Screen mounted inside Tab 0 of `MacWorkspaceWindowController`.
/// Mirrors iPadOS `LibraryView` cleanly in 100% pure AppKit (0% SwiftUI, 0% idle CPU):
/// - Full-width Studio Craft canvas with `Documents | Journals` segmented switcher, Vault Pill, Quick Filter pills,
///   clickable Breadcrumb bar, inline Sky-Blue Folder cards + dashed `+ New…` tile, and Grid/List toggle.
/// - Native 2-finger & 3-finger horizontal trackpad swipe Back/Forward through folder history & `Documents <-> Journals`!
@MainActor
final class MacLibraryViewController: NSViewController,
    NSTableViewDataSource, NSTableViewDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegate,
    NSSearchFieldDelegate {

    let vault: VaultManager
    let syncManager: DriveSyncManager
    var onOpenPDF: ((PDFItem) -> Void)?
    var onOpenInSplitView: ((PDFItem) -> Void)?
    var onOpenSyncSettings: (() -> Void)?
    var onWillDeletePaths: (([String]) -> Void)?
    var onWillRelocatePath: ((String) -> Void)?
    var onDidRelocateDocument: ((String, URL, String, String) -> Void)?

    // Unified Full-Width Chrome
    private let headerBar = NSView()
    private let sectionTitleLabel = NSTextField(labelWithString: "Documents")
    private let countPillLabel = NSTextField(labelWithString: " 0 ")
    private let vaultPillBtn = NSButton()
    private let sectionSegment = NSSegmentedControl()
    private let syncDotView = NSView()
    private let syncNowBtn = NSButton(title: "Sync", target: nil, action: nil)
    private let sortPopup = NSPopUpButton()
    private let viewModeSegment = NSSegmentedControl()
    private let searchField = NSSearchField()

    private let subBar = NSView()
    private let filterStack = NSStackView()
    private var filterButtons: [NSButton] = []
    private let breadcrumbRow = NSStackView()
    private let navBackBtn = NSButton()
    private let navFwdBtn = NSButton()
    private let breadcrumbItemsStack = NSStackView()

    private let gridScroll = MacSwipeableLibraryScrollView()
    private let gridView = MacKeyboardCollectionView()
    private let docScroll = MacSwipeableLibraryScrollView()
    private let docTable = MacKeyboardTableView()

    private let emptyCard = NSView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "Connect Your Obsidian Vault")
    private let emptySub = NSTextField(labelWithString: "Choose your vault folder to browse PDFs, view iPad notes, and sync with Google Drive.")
    private let emptyChooseBtn = NSButton(title: "Choose Vault Folder…", target: nil, action: nil)
    private let statusFooter = NSTextField(labelWithString: "")
    private let footerProgressBar = NSProgressIndicator()
    private let footerCancelSyncBtn = NSButton()

    // Unified Home Navigation State
    private var activeSection: MacLibrarySection = .documents
    private var quickFilter: MacLibraryQuickFilter = .all
    private var currentFolder: String = ""
    private var folderBackStack: [String] = []
    private var folderForwardStack: [String] = []

    private var gridEntries: [MacLibraryGridEntry] = []
    private var listRows: [MacLibraryListRow] = []
    private var visibleDocumentCount: Int = 0
    private var isActiveTab = true
    private var needsReloadWhenShown = false
    private var searchDebounce: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    private var activeContextItem: PDFItem?
    private var activeContextFolder: FolderItem?

    private let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

    private let listDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    init(vault: VaultManager, syncManager: DriveSyncManager) {
        self.vault = vault
        self.syncManager = syncManager
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = MacThemeObserverView(frame: NSRect(x: 0, y: 0, width: 1080, height: 680))
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in
            self?.applyThemeColors()
        }
        self.view = root
        setupUI(in: root)
        applyThemeColors()
        bindPublishers()
        rebuildVisibleEntries()
        applyDisplayMode(animated: false)
    }

    private func applyThemeColors() {
        view.layer?.backgroundColor = DesignTokens.nsCanvasBackdrop.cgColor
        headerBar.layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor
        subBar.layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor
        gridScroll.backgroundColor = DesignTokens.nsCanvasBackdrop
        docScroll.backgroundColor = DesignTokens.nsChromePrimary
        docTable.gridColor = DesignTokens.nsHairline
        countPillLabel.layer?.backgroundColor = DesignTokens.nsAccent.withAlphaComponent(0.13).cgColor
        emptyCard.layer?.backgroundColor = DesignTokens.nsCardSurface.cgColor
        emptyCard.layer?.borderColor = DesignTokens.nsElevatedBorder.cgColor
        refreshFilterPillStyles()
    }

    private func setupUI(in root: NSView) {
        // MARK: Row 1 — Unified Studio Craft Header Bar
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.wantsLayer = true
        root.addSubview(headerBar)

        sectionTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        sectionTitleLabel.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        sectionTitleLabel.textColor = .labelColor
        sectionTitleLabel.lineBreakMode = .byTruncatingTail

        countPillLabel.translatesAutoresizingMaskIntoConstraints = false
        countPillLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        countPillLabel.textColor = DesignTokens.nsAccent
        countPillLabel.alignment = .center
        countPillLabel.wantsLayer = true
        countPillLabel.layer?.cornerRadius = 9

        vaultPillBtn.translatesAutoresizingMaskIntoConstraints = false
        vaultPillBtn.title = vault.vaultURL?.lastPathComponent ?? "Choose Vault…"
        vaultPillBtn.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Vault")
        vaultPillBtn.imagePosition = .imageLeading
        vaultPillBtn.bezelStyle = .rounded
        vaultPillBtn.controlSize = .small
        vaultPillBtn.toolTip = "Click to change Obsidian Vault folder (⇧⌘O)"
        vaultPillBtn.target = self
        vaultPillBtn.action = #selector(chooseVaultFolder)

        sectionSegment.translatesAutoresizingMaskIntoConstraints = false
        sectionSegment.segmentCount = 2
        sectionSegment.trackingMode = .selectOne
        sectionSegment.controlSize = .regular
        sectionSegment.setLabel("Documents", forSegment: 0)
        sectionSegment.setLabel("Journals", forSegment: 1)
        sectionSegment.setWidth(96, forSegment: 0)
        sectionSegment.setWidth(84, forSegment: 1)
        sectionSegment.selectedSegment = 0
        sectionSegment.target = self
        sectionSegment.action = #selector(sectionSegmentChanged)

        syncDotView.translatesAutoresizingMaskIntoConstraints = false
        syncDotView.wantsLayer = true
        syncDotView.layer?.cornerRadius = 4
        syncDotView.layer?.backgroundColor = NSColor.systemGray.cgColor

        syncNowBtn.translatesAutoresizingMaskIntoConstraints = false
        syncNowBtn.bezelStyle = .rounded
        syncNowBtn.controlSize = .small
        syncNowBtn.target = self
        syncNowBtn.action = #selector(handleSyncButton)

        sortPopup.translatesAutoresizingMaskIntoConstraints = false
        sortPopup.controlSize = .small
        sortPopup.bezelStyle = .rounded
        for m in MacLibrarySortMode.allCases { sortPopup.addItem(withTitle: m.title) }
        if let idx = MacLibrarySortMode.allCases.firstIndex(of: MacPreferences.shared.librarySortMode) {
            sortPopup.selectItem(at: idx)
        }
        sortPopup.target = self
        sortPopup.action = #selector(sortModeChanged)

        viewModeSegment.translatesAutoresizingMaskIntoConstraints = false
        viewModeSegment.segmentCount = 2
        viewModeSegment.trackingMode = .selectOne
        viewModeSegment.controlSize = .small
        viewModeSegment.setImage(NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Grid"), forSegment: 0)
        viewModeSegment.setImage(NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "List"), forSegment: 1)
        viewModeSegment.setWidth(28, forSegment: 0)
        viewModeSegment.setWidth(28, forSegment: 1)
        viewModeSegment.selectedSegment = (MacPreferences.shared.libraryDisplayMode == .grid) ? 0 : 1
        viewModeSegment.target = self
        viewModeSegment.action = #selector(viewModeSegmentChanged)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Search documents & folders…"
        searchField.controlSize = .regular
        searchField.delegate = self

        let headerSep = NSBox()
        headerSep.boxType = .separator
        headerSep.translatesAutoresizingMaskIntoConstraints = false

        sectionTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        vaultPillBtn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerBar.addSubview(sectionTitleLabel)
        headerBar.addSubview(countPillLabel)
        headerBar.addSubview(vaultPillBtn)
        headerBar.addSubview(syncDotView)
        headerBar.addSubview(syncNowBtn)
        headerBar.addSubview(searchField)
        headerBar.addSubview(headerSep)

        // MARK: Row 2 — Documents | Journals Switcher + Filter Pills / Breadcrumbs + Sort & Grid/List
        subBar.translatesAutoresizingMaskIntoConstraints = false
        subBar.wantsLayer = true
        root.addSubview(subBar)

        sectionSegment.controlSize = .small
        sectionSegment.setWidth(88, forSegment: 0)
        sectionSegment.setWidth(76, forSegment: 1)
        subBar.addSubview(sectionSegment)

        let subVDiv = NSBox()
        subVDiv.boxType = .separator
        subVDiv.translatesAutoresizingMaskIntoConstraints = false
        subBar.addSubview(subVDiv)
        subBar.addSubview(sortPopup)
        subBar.addSubview(viewModeSegment)

        filterStack.orientation = .horizontal
        filterStack.alignment = .centerY
        filterStack.spacing = 6
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        for f in MacLibraryQuickFilter.allCases {
            let btn = NSButton(title: " \(f.title) ", target: self, action: #selector(filterPillClicked(_:)))
            btn.tag = f.rawValue
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 12
            btn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            btn.image = NSImage(systemSymbolName: f.symbolName, accessibilityDescription: f.title)
            btn.imagePosition = .imageLeading
            btn.contentTintColor = .secondaryLabelColor
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
            filterButtons.append(btn)
            filterStack.addArrangedSubview(btn)
        }
        subBar.addSubview(filterStack)

        breadcrumbRow.orientation = .horizontal
        breadcrumbRow.alignment = .centerY
        breadcrumbRow.spacing = 6
        breadcrumbRow.translatesAutoresizingMaskIntoConstraints = false
        breadcrumbRow.isHidden = true

        navBackBtn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")
        navBackBtn.bezelStyle = .rounded
        navBackBtn.controlSize = .small
        navBackBtn.toolTip = "Back Folder (⌘[ or Swipe Right)"
        navBackBtn.target = self
        navBackBtn.action = #selector(backFolderClicked)

        navFwdBtn.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward")
        navFwdBtn.bezelStyle = .rounded
        navFwdBtn.controlSize = .small
        navFwdBtn.toolTip = "Forward Folder (⌘] or Swipe Left)"
        navFwdBtn.target = self
        navFwdBtn.action = #selector(forwardFolderClicked)

        breadcrumbItemsStack.orientation = .horizontal
        breadcrumbItemsStack.alignment = .centerY
        breadcrumbItemsStack.spacing = 4
        breadcrumbItemsStack.translatesAutoresizingMaskIntoConstraints = false

        breadcrumbRow.addArrangedSubview(navBackBtn)
        breadcrumbRow.addArrangedSubview(navFwdBtn)
        breadcrumbRow.addArrangedSubview(breadcrumbItemsStack)
        subBar.addSubview(breadcrumbRow)

        let subSep = NSBox()
        subSep.boxType = .separator
        subSep.translatesAutoresizingMaskIntoConstraints = false
        subBar.addSubview(subSep)

        // MARK: Unified Grid Cover Shelf (`NSCollectionView`)
        let flow = NSCollectionViewFlowLayout()
        flow.itemSize = NSSize(width: 174, height: 222)
        flow.minimumInteritemSpacing = 16
        flow.minimumLineSpacing = 20
        flow.sectionInset = NSEdgeInsets(top: 20, left: 26, bottom: 28, right: 26)
        gridView.collectionViewLayout = flow
        gridView.isSelectable = true
        gridView.allowsMultipleSelection = false
        gridView.backgroundColors = [.clear]
        gridView.register(MacNewTileGridItem.self, forItemWithIdentifier: MacNewTileGridItem.reuseID)
        gridView.register(MacFolderGridItem.self, forItemWithIdentifier: MacFolderGridItem.reuseID)
        gridView.register(MacDocumentGridItem.self, forItemWithIdentifier: MacDocumentGridItem.reuseID)
        gridView.dataSource = self
        gridView.delegate = self
        gridView.onOpenSelected = { [weak self] in self?.openSelectedGridEntry() }
        gridView.onNavigateBack = { [weak self] in self?.navigateBackFolder() }
        gridView.onFocusSearch = { [weak self] in self?.focusSearchField() }
        gridView.onEscape = { [weak self] in self?.clearSearchAndFocusItems() }

        gridScroll.translatesAutoresizingMaskIntoConstraints = false
        gridScroll.documentView = gridView
        gridScroll.hasVerticalScroller = true
        gridScroll.wantsLayer = true
        gridScroll.contentView.wantsLayer = true
        gridScroll.drawsBackground = true
        gridScroll.borderType = .noBorder
        gridScroll.canSwipeDelta = { [weak self] delta in self?.canSwipeHorizontal(delta: delta) ?? false }
        gridScroll.onSwipeDelta = { [weak self] delta in self?.handleHorizontalSwipe(delta: delta) }
        root.addSubview(gridScroll)

        // MARK: Compact List View (`NSTableView`)
        let dCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("doc"))
        dCol.resizingMask = .autoresizingMask
        docTable.addTableColumn(dCol)
        docTable.headerView = nil
        docTable.style = .inset
        docTable.rowHeight = 58
        docTable.usesAlternatingRowBackgroundColors = false
        docTable.gridStyleMask = .solidHorizontalGridLineMask
        docTable.gridColor = DesignTokens.nsHairline
        docTable.dataSource = self
        docTable.delegate = self
        docTable.target = self
        docTable.doubleAction = #selector(tableDoubleClicked)
        docTable.menu = makeTableContextMenu()
        docTable.onOpenSelected = { [weak self] in self?.openSelectedTableRow() }
        docTable.onNavigateBack = { [weak self] in self?.navigateBackFolder() }
        docTable.onFocusSearch = { [weak self] in self?.focusSearchField() }
        docTable.onEscape = { [weak self] in self?.clearSearchAndFocusItems() }

        docScroll.translatesAutoresizingMaskIntoConstraints = false
        docScroll.documentView = docTable
        docScroll.hasVerticalScroller = true
        docScroll.wantsLayer = true
        docScroll.contentView.wantsLayer = true
        docScroll.drawsBackground = true
        docScroll.borderType = .noBorder
        docScroll.canSwipeDelta = { [weak self] delta in self?.canSwipeHorizontal(delta: delta) ?? false }
        docScroll.onSwipeDelta = { [weak self] delta in self?.handleHorizontalSwipe(delta: delta) }
        root.addSubview(docScroll)

        // MARK: Footer Strip + Empty Card
        let footerSep = NSBox()
        footerSep.boxType = .separator
        footerSep.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerSep)

        statusFooter.translatesAutoresizingMaskIntoConstraints = false
        statusFooter.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        statusFooter.textColor = .secondaryLabelColor
        statusFooter.lineBreakMode = .byTruncatingTail
        root.addSubview(statusFooter)

        footerProgressBar.translatesAutoresizingMaskIntoConstraints = false
        footerProgressBar.style = .bar
        footerProgressBar.controlSize = .small
        footerProgressBar.minValue = 0
        footerProgressBar.maxValue = 1
        footerProgressBar.isIndeterminate = false
        footerProgressBar.isHidden = true
        root.addSubview(footerProgressBar)

        footerCancelSyncBtn.translatesAutoresizingMaskIntoConstraints = false
        footerCancelSyncBtn.image = NSImage(systemSymbolName: "pause.circle.fill", accessibilityDescription: "Pause Sync")
        footerCancelSyncBtn.isBordered = false
        footerCancelSyncBtn.contentTintColor = .secondaryLabelColor
        footerCancelSyncBtn.toolTip = "Pause transfer (resumes from last 8 MB chunk)"
        footerCancelSyncBtn.target = self
        footerCancelSyncBtn.action = #selector(cancelFooterSyncAction)
        footerCancelSyncBtn.isHidden = true
        root.addSubview(footerCancelSyncBtn)

        emptyCard.translatesAutoresizingMaskIntoConstraints = false
        emptyCard.wantsLayer = true
        emptyCard.layer?.cornerRadius = DesignTokens.radiusLarge
        emptyCard.layer?.borderWidth = 0.8
        root.addSubview(emptyCard)

        emptyIcon.translatesAutoresizingMaskIntoConstraints = false
        emptyIcon.image = NSImage(systemSymbolName: "books.vertical.fill", accessibilityDescription: nil)
        emptyIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 34, weight: .light)
        emptyIcon.contentTintColor = DesignTokens.nsAccent
        emptyCard.addSubview(emptyIcon)

        emptyTitle.translatesAutoresizingMaskIntoConstraints = false
        emptyTitle.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        emptyTitle.alignment = .center
        emptyCard.addSubview(emptyTitle)

        emptySub.translatesAutoresizingMaskIntoConstraints = false
        emptySub.font = NSFont.systemFont(ofSize: 12.5)
        emptySub.textColor = .secondaryLabelColor
        emptySub.alignment = .center
        emptySub.maximumNumberOfLines = 2
        emptySub.preferredMaxLayoutWidth = 340
        emptyCard.addSubview(emptySub)

        emptyChooseBtn.translatesAutoresizingMaskIntoConstraints = false
        emptyChooseBtn.bezelStyle = .rounded
        emptyChooseBtn.bezelColor = DesignTokens.nsAccent
        emptyChooseBtn.controlSize = .large
        emptyChooseBtn.target = self
        emptyChooseBtn.action = #selector(chooseVaultFolder)
        emptyCard.addSubview(emptyChooseBtn)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: root.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 50),

            sectionTitleLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 22),
            sectionTitleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            countPillLabel.leadingAnchor.constraint(equalTo: sectionTitleLabel.trailingAnchor, constant: 8),
            countPillLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            countPillLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 26),
            countPillLabel.heightAnchor.constraint(equalToConstant: 18),

            vaultPillBtn.leadingAnchor.constraint(equalTo: countPillLabel.trailingAnchor, constant: 12),
            vaultPillBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            vaultPillBtn.trailingAnchor.constraint(lessThanOrEqualTo: syncDotView.leadingAnchor, constant: -14),

            searchField.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -20),
            searchField.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            searchField.widthAnchor.constraint(equalToConstant: 210),

            syncNowBtn.trailingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: -10),
            syncNowBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            syncDotView.trailingAnchor.constraint(equalTo: syncNowBtn.leadingAnchor, constant: -6),
            syncDotView.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            syncDotView.widthAnchor.constraint(equalToConstant: 8),
            syncDotView.heightAnchor.constraint(equalToConstant: 8),

            headerSep.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            headerSep.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            headerSep.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),

            subBar.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            subBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            subBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            subBar.heightAnchor.constraint(equalToConstant: 40),

            sectionSegment.leadingAnchor.constraint(equalTo: subBar.leadingAnchor, constant: 20),
            sectionSegment.centerYAnchor.constraint(equalTo: subBar.centerYAnchor),

            subVDiv.leadingAnchor.constraint(equalTo: sectionSegment.trailingAnchor, constant: 12),
            subVDiv.centerYAnchor.constraint(equalTo: subBar.centerYAnchor),
            subVDiv.widthAnchor.constraint(equalToConstant: 1),
            subVDiv.heightAnchor.constraint(equalToConstant: 18),

            filterStack.leadingAnchor.constraint(equalTo: subVDiv.trailingAnchor, constant: 12),
            filterStack.centerYAnchor.constraint(equalTo: subBar.centerYAnchor),
            filterStack.trailingAnchor.constraint(lessThanOrEqualTo: sortPopup.leadingAnchor, constant: -10),

            breadcrumbRow.leadingAnchor.constraint(equalTo: subVDiv.trailingAnchor, constant: 12),
            breadcrumbRow.centerYAnchor.constraint(equalTo: subBar.centerYAnchor),
            breadcrumbRow.trailingAnchor.constraint(lessThanOrEqualTo: sortPopup.leadingAnchor, constant: -10),

            viewModeSegment.trailingAnchor.constraint(equalTo: subBar.trailingAnchor, constant: -20),
            viewModeSegment.centerYAnchor.constraint(equalTo: subBar.centerYAnchor),

            sortPopup.trailingAnchor.constraint(equalTo: viewModeSegment.leadingAnchor, constant: -8),
            sortPopup.centerYAnchor.constraint(equalTo: subBar.centerYAnchor),

            subSep.leadingAnchor.constraint(equalTo: subBar.leadingAnchor),
            subSep.trailingAnchor.constraint(equalTo: subBar.trailingAnchor),
            subSep.bottomAnchor.constraint(equalTo: subBar.bottomAnchor),

            gridScroll.topAnchor.constraint(equalTo: subBar.bottomAnchor),
            gridScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            gridScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            gridScroll.bottomAnchor.constraint(equalTo: footerSep.topAnchor),

            docScroll.topAnchor.constraint(equalTo: subBar.bottomAnchor),
            docScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            docScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            docScroll.bottomAnchor.constraint(equalTo: footerSep.topAnchor),

            footerSep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footerSep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footerSep.bottomAnchor.constraint(equalTo: statusFooter.topAnchor, constant: -4),

            statusFooter.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            statusFooter.trailingAnchor.constraint(lessThanOrEqualTo: footerProgressBar.leadingAnchor, constant: -10),
            statusFooter.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -5),

            footerCancelSyncBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            footerCancelSyncBtn.centerYAnchor.constraint(equalTo: statusFooter.centerYAnchor),
            footerCancelSyncBtn.widthAnchor.constraint(equalToConstant: 18),
            footerCancelSyncBtn.heightAnchor.constraint(equalToConstant: 18),

            footerProgressBar.trailingAnchor.constraint(equalTo: footerCancelSyncBtn.leadingAnchor, constant: -6),
            footerProgressBar.centerYAnchor.constraint(equalTo: statusFooter.centerYAnchor),
            footerProgressBar.widthAnchor.constraint(equalToConstant: 120),

            emptyCard.centerXAnchor.constraint(equalTo: gridScroll.centerXAnchor),
            emptyCard.centerYAnchor.constraint(equalTo: gridScroll.centerYAnchor),
            emptyCard.widthAnchor.constraint(equalToConstant: 400),

            emptyIcon.topAnchor.constraint(equalTo: emptyCard.topAnchor, constant: 26),
            emptyIcon.centerXAnchor.constraint(equalTo: emptyCard.centerXAnchor),

            emptyTitle.topAnchor.constraint(equalTo: emptyIcon.bottomAnchor, constant: 12),
            emptyTitle.leadingAnchor.constraint(equalTo: emptyCard.leadingAnchor, constant: 20),
            emptyTitle.trailingAnchor.constraint(equalTo: emptyCard.trailingAnchor, constant: -20),

            emptySub.topAnchor.constraint(equalTo: emptyTitle.bottomAnchor, constant: 6),
            emptySub.leadingAnchor.constraint(equalTo: emptyCard.leadingAnchor, constant: 24),
            emptySub.trailingAnchor.constraint(equalTo: emptyCard.trailingAnchor, constant: -24),

            emptyChooseBtn.topAnchor.constraint(equalTo: emptySub.bottomAnchor, constant: 16),
            emptyChooseBtn.centerXAnchor.constraint(equalTo: emptyCard.centerXAnchor),
            emptyChooseBtn.bottomAnchor.constraint(equalTo: emptyCard.bottomAnchor, constant: -24)
        ])
    }

    // MARK: - Public Workspace Hooks & Natural Trackpad Folder Navigation

    func setTabActive(_ active: Bool) {
        isActiveTab = active
        if active && needsReloadWhenShown {
            needsReloadWhenShown = false
            rebuildVisibleEntries()
        }
    }

    func focusSearchField() {
        view.window?.makeFirstResponder(searchField)
    }

    func focusContentListOrGrid() {
        if MacPreferences.shared.libraryDisplayMode == .grid {
            view.window?.makeFirstResponder(gridView)
            if gridView.selectionIndexPaths.isEmpty && !gridEntries.isEmpty {
                let firstIdx = (gridEntries.count > 1) ? 1 : 0
                let ip = IndexPath(item: firstIdx, section: 0)
                gridView.selectItems(at: [ip], scrollPosition: .nearestHorizontalEdge)
            }
        } else {
            view.window?.makeFirstResponder(docTable)
            if docTable.selectedRow < 0 && !listRows.isEmpty {
                docTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                docTable.scrollRowToVisible(0)
            }
        }
    }

    private func clearSearchAndFocusItems() {
        if !searchField.stringValue.isEmpty {
            searchDebounce?.cancel()
            searchField.stringValue = ""
            rebuildVisibleEntries()
        }
        focusContentListOrGrid()
    }

    private func openSelectedGridEntry() {
        guard let ip = gridView.selectionIndexPaths.first,
              ip.item >= 0, ip.item < gridEntries.count else {
            return
        }
        switch gridEntries[ip.item] {
        case .newTile(let isJournals):
            if isJournals {
                createJournalAction()
            } else {
                showNewCreationMenu(anchoredTo: gridView)
            }
        case .folder(let folder):
            openFolder(folder.relativePath)
        case .document(let item):
            openPDFItem(item)
        }
    }

    private func openSelectedTableRow() {
        tableDoubleClicked()
    }

    func createNotebookFromShortcut() {
        createNotebookAction()
    }

    func createJournalFromShortcut() {
        createJournalAction()
    }

    func createFolderFromShortcut() {
        createFolderAction()
    }

    func setDisplayMode(_ mode: MacLibraryDisplayMode) {
        MacPreferences.shared.libraryDisplayMode = mode
        viewModeSegment.selectedSegment = (mode == .grid) ? 0 : 1
        applyDisplayMode(animated: true)
    }

    func navigateBackFolder() {
        if activeSection == .journals {
            setActiveSection(.documents)
            return
        }
        if let prev = folderBackStack.popLast() {
            folderForwardStack.append(currentFolder)
            currentFolder = prev
            rebuildVisibleEntries()
        } else if !currentFolder.isEmpty {
            folderForwardStack.append(currentFolder)
            let parent = (currentFolder as NSString).deletingLastPathComponent
            currentFolder = (parent == "." || parent == "/") ? "" : parent
            rebuildVisibleEntries()
        }
    }

    func navigateForwardFolder() {
        if activeSection == .documents {
            if let next = folderForwardStack.popLast() {
                folderBackStack.append(currentFolder)
                currentFolder = next
                rebuildVisibleEntries()
                return
            }
            if currentFolder.isEmpty {
                setActiveSection(.journals)
            }
        }
    }

    private func openFolder(_ relativePath: String) {
        let norm = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard norm != currentFolder else { return }
        folderBackStack.append(currentFolder)
        folderForwardStack.removeAll()
        quickFilter = .all
        currentFolder = norm
        rebuildVisibleEntries()
    }

    private func canSwipeHorizontal(delta: Int) -> Bool {
        if delta < 0 {
            if activeSection == .journals { return true }
            return !currentFolder.isEmpty || !folderBackStack.isEmpty
        } else {
            if activeSection == .documents {
                return !folderForwardStack.isEmpty || currentFolder.isEmpty
            }
            return false
        }
    }

    private func handleHorizontalSwipe(delta: Int) {
        if delta < 0 {
            navigateBackFolder()
        } else if delta > 0 {
            navigateForwardFolder()
        }
    }

    private func setActiveSection(_ section: MacLibrarySection) {
        guard activeSection != section else { return }
        activeSection = section
        sectionSegment.selectedSegment = section.rawValue
        searchField.placeholderString = (section == .journals) ? "Search journals…" : "Search documents & folders…"
        rebuildVisibleEntries()
    }

    private func applyDisplayMode(animated: Bool) {
        let isGrid = (MacPreferences.shared.libraryDisplayMode == .grid)
        if animated {
            gridScroll.isHidden = !isGrid
            docScroll.isHidden = isGrid
            let target = isGrid ? gridScroll : docScroll
            target.alphaValue = 0.0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                target.animator().alphaValue = 1.0
            }
        } else {
            gridScroll.isHidden = !isGrid
            docScroll.isHidden = isGrid
            gridScroll.alphaValue = 1.0
            docScroll.alphaValue = 1.0
        }
        if isGrid { gridView.reloadData() } else { docTable.reloadData() }
    }

    private func bindPublishers() {
        vault.$pdfs
            .combineLatest(vault.$allFolders)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                if self.isActiveTab {
                    self.rebuildVisibleEntries()
                } else {
                    self.needsReloadWhenShown = true
                }
            }
            .store(in: &cancellables)

        vault.$vaultURL
            .receive(on: DispatchQueue.main)
            .sink { [weak self] url in
                self?.vaultPillBtn.title = url?.lastPathComponent ?? "Choose Vault…"
            }
            .store(in: &cancellables)

        syncManager.$statusText
            .combineLatest(
                syncManager.$syncPhaseLabel,
                syncManager.$syncProgressFraction,
                syncManager.$isTransferActive
            )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status, phase, _, _ in
                self?.updateFooterAndSyncUI(status: status, progress: phase)
            }
            .store(in: &cancellables)
    }

    private func refreshFilterPillStyles() {
        for btn in filterButtons {
            let selected = (btn.tag == quickFilter.rawValue)
            btn.layer?.backgroundColor = selected ? DesignTokens.nsAccent.cgColor : DesignTokens.nsControlFill.cgColor
            btn.contentTintColor = selected ? .white : .secondaryLabelColor
            btn.font = NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .medium)
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: selected ? NSColor.white : NSColor.secondaryLabelColor,
                .font: NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .medium)
            ]
            if let f = MacLibraryQuickFilter(rawValue: btn.tag) {
                btn.attributedTitle = NSAttributedString(string: " \(f.title)  ", attributes: attrs)
            }
        }
    }

    private func rebuildBreadcrumbs() {
        for v in breadcrumbItemsStack.arrangedSubviews {
            breadcrumbItemsStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        navBackBtn.isEnabled = !currentFolder.isEmpty || !folderBackStack.isEmpty
        navFwdBtn.isEnabled = !folderForwardStack.isEmpty

        let rootBtn = NSButton(title: "Documents", target: self, action: #selector(breadcrumbRootClicked))
        rootBtn.isBordered = false
        rootBtn.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        rootBtn.contentTintColor = DesignTokens.nsAccent
        breadcrumbItemsStack.addArrangedSubview(rootBtn)

        let parts = currentFolder.split(separator: "/").map(String.init)
        var acc = ""
        for (idx, part) in parts.enumerated() {
            acc = acc.isEmpty ? part : "\(acc)/\(part)"
            let sep = NSTextField(labelWithString: "›")
            sep.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            sep.textColor = .tertiaryLabelColor
            breadcrumbItemsStack.addArrangedSubview(sep)

            let isLast = (idx == parts.count - 1)
            let segBtn = NSButton(title: part, target: self, action: #selector(breadcrumbSegmentClicked(_:)))
            segBtn.isBordered = false
            segBtn.identifier = NSUserInterfaceItemIdentifier(acc)
            segBtn.font = NSFont.systemFont(ofSize: 12.5, weight: isLast ? .bold : .medium)
            segBtn.contentTintColor = isLast ? .labelColor : DesignTokens.nsAccent
            breadcrumbItemsStack.addArrangedSubview(segBtn)
        }
    }

    private func rebuildVisibleEntries() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isSearching = !q.isEmpty

        // Validate currentFolder still exists if vault changed
        if !currentFolder.isEmpty && !vault.allFolders.contains(where: { $0.relativePath == currentFolder }) {
            currentFolder = ""
            folderBackStack.removeAll()
            folderForwardStack.removeAll()
        }

        // Sub-bar visibility: Quick Filter pills at Documents root; Breadcrumb bar inside subfolders
        let showBreadcrumbs = (activeSection == .documents && !currentFolder.isEmpty)
        let showFilters = (activeSection == .documents && currentFolder.isEmpty && !isSearching)
        filterStack.isHidden = !showFilters
        breadcrumbRow.isHidden = !showBreadcrumbs
        if showBreadcrumbs { rebuildBreadcrumbs() }
        if showFilters { refreshFilterPillStyles() }

        // Section Title (identical to iPadOS navigationHeaderTitle)
        if activeSection == .journals {
            sectionTitleLabel.stringValue = "Journals"
        } else if !currentFolder.isEmpty {
            sectionTitleLabel.stringValue = (currentFolder as NSString).lastPathComponent
        } else {
            sectionTitleLabel.stringValue = "Documents"
        }

        // 1. Folders visible at current depth (exact match to iPadOS LibraryView!)
        var visibleFolders: [FolderItem] = []
        if activeSection == .documents && quickFilter == .all {
            if isSearching {
                visibleFolders = vault.allFolders.filter { $0.name.lowercased().contains(q) }
            } else {
                visibleFolders = vault.allFolders.filter { folder in
                    let parent = (folder.relativePath as NSString).deletingLastPathComponent
                    let normParent = (parent == "." || parent == "/") ? "" : parent
                    if currentFolder.isEmpty && folder.relativePath == "Journals" { return false }
                    return normParent == currentFolder
                }
            }
        }

        // 2. Documents visible in current scope
        let filteredPDFs: [PDFItem]
        if activeSection == .journals {
            let journals = vault.pdfs.filter { $0.isHobonichi }
            filteredPDFs = isSearching ? journals.filter { $0.name.lowercased().contains(q) } : journals
        } else if isSearching {
            filteredPDFs = vault.pdfs.filter {
                $0.name.lowercased().contains(q) || $0.relativeFolder.lowercased().contains(q)
            }
        } else if quickFilter == .recent {
            let byRel = Dictionary(uniqueKeysWithValues: vault.pdfs.map { ($0.relativePath, $0) })
            filteredPDFs = vault.recentPaths.compactMap { byRel[$0] }
        } else if quickFilter == .favorites {
            filteredPDFs = vault.pdfs.filter { vault.favoritePaths.contains($0.relativePath) }
        } else if quickFilter == .annotated {
            filteredPDFs = vault.pdfs.filter { $0.hasInk }
        } else {
            filteredPDFs = vault.pdfs.filter { item in
                let folder = (item.relativeFolder == "." || item.relativeFolder == "/") ? "" : item.relativeFolder
                if currentFolder.isEmpty && item.isHobonichi { return false }
                return folder == currentFolder
            }
        }

        let sortedPDFs: [PDFItem]
        if quickFilter == .recent && !isSearching && activeSection == .documents {
            sortedPDFs = filteredPDFs
        } else {
            switch MacPreferences.shared.librarySortMode {
            case .date:
                sortedPDFs = filteredPDFs.sorted { $0.modifiedAt > $1.modifiedAt }
            case .name:
                sortedPDFs = filteredPDFs.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            case .annotated:
                sortedPDFs = filteredPDFs.sorted {
                    if $0.hasInk != $1.hasInk { return $0.hasInk && !$1.hasInk }
                    return $0.modifiedAt > $1.modifiedAt
                }
            }
        }

        visibleDocumentCount = sortedPDFs.count
        countPillLabel.stringValue = " \(sortedPDFs.count) "

        var nextGrid: [MacLibraryGridEntry] = []
        if vault.vaultURL != nil && !isSearching {
            nextGrid.append(.newTile(isJournals: activeSection == .journals))
        }
        for f in visibleFolders { nextGrid.append(.folder(f)) }
        for p in sortedPDFs { nextGrid.append(.document(p)) }
        gridEntries = nextGrid

        var nextList: [MacLibraryListRow] = []
        for f in visibleFolders { nextList.append(.folder(f)) }
        for p in sortedPDFs { nextList.append(.document(p)) }
        listRows = nextList

        if MacPreferences.shared.libraryDisplayMode == .grid {
            gridView.reloadData()
        } else {
            docTable.reloadData()
        }

        let showEmptyCard = (vault.vaultURL == nil) || (isSearching && visibleFolders.isEmpty && sortedPDFs.isEmpty)
        emptyCard.isHidden = !showEmptyCard
        emptyChooseBtn.isHidden = (vault.vaultURL != nil)
        if vault.vaultURL == nil {
            emptyTitle.stringValue = "Connect Your Obsidian Vault"
            emptySub.stringValue = "Choose your vault folder to browse PDFs, view iPad notes, and sync with Google Drive."
        } else if isSearching {
            emptyTitle.stringValue = "No Matches Found"
            emptySub.stringValue = "No PDFs or folders matching \"\(searchField.stringValue)\"."
        }

        updateFooterAndSyncUI(status: syncManager.statusText, progress: syncManager.syncProgressText)
    }

    private func updateFooterAndSyncUI(status: String, progress: String) {
        let countLabel = "\(visibleDocumentCount) document\(visibleDocumentCount == 1 ? "" : "s")"
        let active = syncManager.isTransferActive
        let frac = syncManager.syncProgressFraction
        let speed = syncManager.syncSpeedText
        let syncPart: String
        if active && !progress.isEmpty {
            let pctSuffix = frac >= 0 ? " (\(Int((frac * 100.0).rounded()))%)" : ""
            let spdSuffix = speed.isEmpty ? "" : " · \(speed)"
            syncPart = "\(progress)\(pctSuffix)\(spdSuffix)"
        } else {
            syncPart = progress.isEmpty ? "Google Drive: \(status)" : progress
        }
        statusFooter.stringValue = "\(countLabel)  ·  \(syncPart)"
        syncNowBtn.title = syncManager.config.isConnected ? (active ? "Syncing…" : "Sync") : "Connect…"
        syncNowBtn.isEnabled = !active

        footerProgressBar.isHidden = !active
        footerCancelSyncBtn.isHidden = !active
        if active {
            if frac < 0 {
                if !footerProgressBar.isIndeterminate {
                    footerProgressBar.isIndeterminate = true
                    footerProgressBar.startAnimation(nil)
                }
            } else {
                if footerProgressBar.isIndeterminate {
                    footerProgressBar.stopAnimation(nil)
                    footerProgressBar.isIndeterminate = false
                }
                footerProgressBar.doubleValue = max(0, min(1, frac))
            }
        } else if footerProgressBar.isIndeterminate {
            footerProgressBar.stopAnimation(nil)
            footerProgressBar.isIndeterminate = false
        }

        switch syncManager.visualState {
        case .ok: syncDotView.layer?.backgroundColor = DesignTokens.nsEmerald.cgColor
        case .syncing: syncDotView.layer?.backgroundColor = DesignTokens.nsAccent.cgColor
        case .error: syncDotView.layer?.backgroundColor = DesignTokens.nsCoralRed.cgColor
        case .disconnected: syncDotView.layer?.backgroundColor = NSColor.systemGray.cgColor
        }
    }

    // MARK: - Actions

    @objc private func sectionSegmentChanged() {
        setActiveSection(MacLibrarySection(rawValue: sectionSegment.selectedSegment) ?? .documents)
    }

    @objc private func filterPillClicked(_ sender: NSButton) {
        quickFilter = MacLibraryQuickFilter(rawValue: sender.tag) ?? .all
        rebuildVisibleEntries()
    }

    @objc private func backFolderClicked() {
        navigateBackFolder()
    }

    @objc private func forwardFolderClicked() {
        navigateForwardFolder()
    }

    @objc private func breadcrumbRootClicked() {
        openFolder("")
    }

    @objc private func breadcrumbSegmentClicked(_ sender: NSButton) {
        if let path = sender.identifier?.rawValue {
            openFolder(path)
        }
    }

    @objc private func cancelFooterSyncAction() {
        syncManager.cancelActiveTransfer()
    }

    private func showNewCreationMenu(anchoredTo view: NSView) {
        let m = NSMenu()
        m.addItem(withTitle: "New Ruled Notebook…", action: #selector(createNotebookAction), keyEquivalent: "")
        m.addItem(withTitle: "New Hobonichi Journal…", action: #selector(createJournalAction), keyEquivalent: "")
        m.addItem(withTitle: "New Folder…", action: #selector(createFolderAction), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Import PDF into Vault…", action: #selector(importPDFAction), keyEquivalent: "")
        for item in m.items { item.target = self }
        m.popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
    }

    @objc private func createNotebookAction() {
        guard vault.vaultURL != nil else { chooseVaultFolder(); return }
        let alert = NSAlert()
        alert.messageText = "New Notebook"
        alert.informativeText = "Creates a fresh ruled PDF notebook in your vault."
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        tf.stringValue = "Untitled Notebook"
        alert.accessoryView = tf
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let title = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let res = try? vault.createNotebook(title: title.isEmpty ? "Untitled Notebook" : title, template: .lined, coverID: 0, inFolder: currentFolder) {
                syncManager.uploadNewBookToDrive(pdfURL: res.url, relativePath: res.relPath)
                let item = PDFItem(id: res.url.standardizedFileURL.path, url: res.url, name: res.url.deletingPathExtension().lastPathComponent, relativeFolder: currentFolder, relativePath: res.relPath, modifiedAt: Date(), hasInk: false, isHobonichi: false)
                onOpenPDF?(item)
            }
        }
    }

    @objc private func createJournalAction() {
        guard vault.vaultURL != nil else { chooseVaultFolder(); return }
        let year = Calendar.current.component(.year, from: Date())
        let alert = NSAlert()
        alert.messageText = "New Hobonichi Techo Weeks"
        alert.informativeText = "Creates a 12-week Hobonichi journal compatible with iPad & Obsidian."
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        tf.stringValue = "\(year) Hobonichi Weeks"
        alert.accessoryView = tf
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let title = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let res = try? vault.createHobonichiJournal(title: title.isEmpty ? "\(year) Hobonichi Weeks" : title, coverID: 100, startMode: "month", initialWeeks: 12, inFolder: "Journals") {
                syncManager.uploadNewBookToDrive(pdfURL: res.url, relativePath: res.relPath)
                let item = PDFItem(id: res.url.standardizedFileURL.path, url: res.url, name: res.url.deletingPathExtension().lastPathComponent, relativeFolder: "Journals", relativePath: res.relPath, modifiedAt: Date(), hasInk: true, isHobonichi: true)
                onOpenPDF?(item)
            }
        }
    }

    @objc private func createFolderAction() {
        guard vault.vaultURL != nil else { chooseVaultFolder(); return }
        let alert = NSAlert()
        alert.messageText = "New Folder"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.placeholderString = "Folder name"
        alert.accessoryView = tf
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            try? vault.createFolder(name: tf.stringValue, inFolder: currentFolder)
            if syncManager.config.isConnected && syncManager.config.autoSync {
                Task { _ = await syncManager.syncVault(vault: vault, force: true) }
            }
        }
    }

    @objc private func importPDFAction() {
        guard vault.vaultURL != nil else { chooseVaultFolder(); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            for url in panel.urls {
                if let res = try? vault.importPDFCopy(from: url, intoFolder: currentFolder) {
                    syncManager.uploadNewBookToDrive(pdfURL: res.url, relativePath: res.relPath)
                }
            }
        }
    }

    @objc private func sortModeChanged() {
        let idx = max(0, min(MacLibrarySortMode.allCases.count - 1, sortPopup.indexOfSelectedItem))
        MacPreferences.shared.librarySortMode = MacLibrarySortMode.allCases[idx]
        rebuildVisibleEntries()
    }

    @objc private func viewModeSegmentChanged() {
        let mode: MacLibraryDisplayMode = (viewModeSegment.selectedSegment == 0) ? .grid : .list
        setDisplayMode(mode)
    }

    @objc func chooseVaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Vault"
        panel.message = "Select your Obsidian Vault folder (or folder containing your PDFs)."
        if panel.runModal() == .OK, let url = panel.url {
            currentFolder = ""
            folderBackStack.removeAll()
            folderForwardStack.removeAll()
            vault.setVaultFolder(url)
            if syncManager.config.isConnected {
                Task { _ = await syncManager.syncVault(vault: vault, force: true) }
            }
        }
    }

    @objc private func handleSyncButton() {
        if !syncManager.config.isConnected {
            onOpenSyncSettings?()
            return
        }
        Task {
            _ = await syncManager.syncVault(vault: vault, force: true)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        searchDebounce?.cancel()
        if vault.pdfs.count < 80 {
            rebuildVisibleEntries()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.rebuildVisibleEntries()
        }
        searchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            clearSearchAndFocusItems()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) ||
           commandSelector == #selector(NSResponder.insertNewline(_:)) {
            focusContentListOrGrid()
            return true
        }
        return false
    }

    @objc private func tableDoubleClicked() {
        let row = docTable.selectedRow
        guard row >= 0, row < listRows.count else { return }
        switch listRows[row] {
        case .folder(let f): openFolder(f.relativePath)
        case .document(let item): openPDFItem(item)
        }
    }

    private func openPDFItem(_ item: PDFItem) {
        vault.recordRecentlyOpened(item.relativePath)
        onOpenPDF?(item)
    }

    // MARK: - Context Menus (Documents & Folders)

    private func makeMenu(for item: PDFItem) -> NSMenu {
        activeContextItem = item
        let m = NSMenu()
        m.addItem(withTitle: "Open in Tab", action: #selector(ctxOpenPDF), keyEquivalent: "")
        m.addItem(withTitle: "Open in Split View", action: #selector(ctxOpenInSplitView), keyEquivalent: "")
        m.addItem(withTitle: vault.isFavorite(item.relativePath) ? "Remove Favorite" : "Add to Favorites", action: #selector(ctxToggleFavorite), keyEquivalent: "")
        m.addItem(withTitle: "Cycle Cover Color", action: #selector(ctxCycleColor), keyEquivalent: "")
        m.addItem(withTitle: "Show in Finder", action: #selector(ctxRevealInFinder), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Duplicate", action: #selector(ctxDuplicatePDF), keyEquivalent: "")
        m.addItem(withTitle: "Rename…", action: #selector(ctxRenamePDF), keyEquivalent: "")
        m.addItem(withTitle: "Move to Folder…", action: #selector(ctxMovePDF), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Move to Trash", action: #selector(ctxDeletePDF), keyEquivalent: "")
        for mi in m.items { mi.target = self }
        return m
    }

    private func makeFolderMenu(for folder: FolderItem) -> NSMenu {
        activeContextFolder = folder
        let m = NSMenu()
        m.addItem(withTitle: "Open Folder", action: #selector(ctxOpenFolder), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Move Folder to Trash…", action: #selector(ctxDeleteFolder), keyEquivalent: "")
        for mi in m.items { mi.target = self }
        return m
    }

    private func makeTableContextMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Open in Tab", action: #selector(ctxOpenPDF), keyEquivalent: "")
        m.addItem(withTitle: "Open in Split View", action: #selector(ctxOpenInSplitView), keyEquivalent: "")
        m.addItem(withTitle: "Toggle Favorite", action: #selector(ctxToggleFavorite), keyEquivalent: "")
        m.addItem(withTitle: "Cycle Cover Color", action: #selector(ctxCycleColor), keyEquivalent: "")
        m.addItem(withTitle: "Show in Finder", action: #selector(ctxRevealInFinder), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Duplicate", action: #selector(ctxDuplicatePDF), keyEquivalent: "")
        m.addItem(withTitle: "Rename…", action: #selector(ctxRenamePDF), keyEquivalent: "")
        m.addItem(withTitle: "Move to Folder…", action: #selector(ctxMovePDF), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Move to Trash", action: #selector(ctxDeletePDF), keyEquivalent: "")
        for mi in m.items { mi.target = self }
        return m
    }

    private func resolveContextItem() -> PDFItem? {
        if MacPreferences.shared.libraryDisplayMode == .grid, let item = activeContextItem {
            return item
        }
        let row = docTable.clickedRow >= 0 ? docTable.clickedRow : docTable.selectedRow
        if row >= 0, row < listRows.count, case .document(let item) = listRows[row] {
            return item
        }
        return activeContextItem
    }

    @objc private func ctxOpenFolder() {
        guard let f = activeContextFolder else { return }
        openFolder(f.relativePath)
    }

    @objc private func ctxDeleteFolder() {
        guard let folder = activeContextFolder else { return }
        let alert = NSAlert()
        alert.messageText = "Move Folder \"\(folder.name)\" to Trash?"
        let countDesc = folder.pdfCount > 0 ? " (including \(folder.pdfCount) document\(folder.pdfCount == 1 ? "" : "s"))" : ""
        alert.informativeText = syncManager.config.isConnected
            ? "Removes this folder\(countDesc) locally and moves it to .PencilInk-Trash on Google Drive (auto-deleted after 120 days)."
            : "Removes this folder\(countDesc) from your vault."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let relFolder = folder.relativePath
            let prefix = relFolder + "/"
            let contained = vault.pdfs.filter { $0.relativeFolder == relFolder || $0.relativePath.hasPrefix(prefix) }.map { $0.relativePath }
            onWillDeletePaths?(contained)
            let deletedPaths = (try? vault.deleteFolder(folder)) ?? contained
            rebuildVisibleEntries()
            Task { _ = await syncManager.deleteFolderOnDrive(relativeFolderPath: relFolder, containedPDFRelativePaths: deletedPaths) }
        }
    }

    @objc private func ctxOpenPDF() {
        guard let item = resolveContextItem() else { return }
        openPDFItem(item)
    }

    @objc private func ctxOpenInSplitView() {
        guard let item = resolveContextItem() else { return }
        vault.recordRecentlyOpened(item.relativePath)
        onOpenInSplitView?(item)
    }

    @objc private func ctxToggleFavorite() {
        guard let item = resolveContextItem() else { return }
        vault.toggleFavorite(item.relativePath)
        rebuildVisibleEntries()
    }

    @objc private func ctxCycleColor() {
        guard let item = resolveContextItem() else { return }
        vault.cycleCoverColor(for: item)
        rebuildVisibleEntries()
    }

    @objc private func ctxDuplicatePDF() {
        guard let item = resolveContextItem() else { return }
        try? vault.duplicatePDF(item)
    }

    @objc private func ctxRevealInFinder() {
        guard let item = resolveContextItem() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    @objc private func ctxRenamePDF() {
        guard let item = resolveContextItem() else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Document"
        alert.informativeText = "Renames the PDF locally and updates its name on Google Drive."
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        tf.stringValue = item.name
        alert.accessoryView = tf
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let newName = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty, newName != item.name else { return }
            let oldRel = item.relativePath
            onWillRelocatePath?(oldRel)
            do {
                if let renamed = try vault.renamePDF(item, newTitle: newName) {
                    onDidRelocateDocument?(oldRel, renamed.url, renamed.relPath, renamed.title)
                    let newRel = renamed.relPath
                    Task { _ = await syncManager.renameBookOnDrive(oldRelativePath: oldRel, newRelativePath: newRel) }
                }
            } catch {
                let errAlert = NSAlert()
                errAlert.messageText = "Could Not Rename Document"
                errAlert.informativeText = error.localizedDescription
                errAlert.alertStyle = .warning
                errAlert.runModal()
            }
        }
    }

    @objc private func ctxMovePDF() {
        guard let item = resolveContextItem() else { return }
        let curFolder = (item.relativeFolder == "." || item.relativeFolder == "/") ? "" : item.relativeFolder
        let alert = NSAlert()
        alert.messageText = "Move \"\(item.name)\" to Folder"
        alert.informativeText = syncManager.config.isConnected
            ? "Moves the PDF and its annotations locally and on Google Drive (0 bytes re-uploaded)."
            : "Moves the PDF and its local annotation sidecar to the selected vault folder."

        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        var paths: [String] = [""]
        let rootName = vault.vaultURL?.lastPathComponent ?? "Vault Root"
        popup.addItem(withTitle: "\(rootName) (Vault Root)")
        for f in vault.allFolders {
            paths.append(f.relativePath)
            let depth = min(4, max(0, f.relativePath.split(separator: "/").count - 1))
            let indent = String(repeating: "    ", count: depth)
            popup.addItem(withTitle: "\(indent)\(f.name)  (\(f.relativePath))")
        }
        if let curIdx = paths.firstIndex(where: { $0.lowercased() == curFolder.lowercased() }) {
            popup.selectItem(at: curIdx)
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: "Move")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            let idx = popup.indexOfSelectedItem
            guard idx >= 0 && idx < paths.count else { return }
            let targetFolder = paths[idx]
            guard targetFolder.lowercased() != curFolder.lowercased() else { return }
            let oldRel = item.relativePath
            onWillRelocatePath?(oldRel)
            do {
                if let moved = try vault.movePDF(item, toFolder: targetFolder) {
                    onDidRelocateDocument?(oldRel, moved.url, moved.relPath, moved.title)
                    let newRel = moved.relPath
                    Task { _ = await syncManager.moveBookOnDrive(oldRelativePath: oldRel, newRelativePath: newRel) }
                }
            } catch {
                let errAlert = NSAlert()
                errAlert.messageText = "Could Not Move Document"
                errAlert.informativeText = error.localizedDescription
                errAlert.alertStyle = .warning
                errAlert.runModal()
            }
        }
    }

    @objc private func ctxDeletePDF() {
        guard let item = resolveContextItem() else { return }
        let alert = NSAlert()
        alert.messageText = "Move \"\(item.name)\" to Trash?"
        alert.informativeText = syncManager.config.isConnected
            ? "Removes the file locally and moves it to .PencilInk-Trash on Google Drive (auto-deleted after 120 days)."
            : "Removes the file and its local annotation sidecar from your vault folder."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let relPath = item.relativePath
            onWillDeletePaths?([relPath])
            try? vault.deletePDF(item)
            Task { _ = await syncManager.deleteFileOnDrive(relativePath: relPath) }
        }
    }

    // MARK: - NSCollectionViewDataSource & Delegate (Unified Mixed Grid)

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        gridEntries.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard indexPath.item < gridEntries.count else {
            return collectionView.makeItem(withIdentifier: MacDocumentGridItem.reuseID, for: indexPath)
        }
        switch gridEntries[indexPath.item] {
        case .newTile(let isJournals):
            let itemView = collectionView.makeItem(withIdentifier: MacNewTileGridItem.reuseID, for: indexPath)
            if let tile = itemView as? MacNewTileGridItem {
                tile.configure(isJournals: isJournals)
                tile.onTrigger = { [weak self] anchorView in
                    guard let self else { return }
                    if isJournals {
                        self.createJournalAction()
                    } else {
                        self.showNewCreationMenu(anchoredTo: anchorView)
                    }
                }
            }
            return itemView

        case .folder(let folder):
            let itemView = collectionView.makeItem(withIdentifier: MacFolderGridItem.reuseID, for: indexPath)
            if let card = itemView as? MacFolderGridItem {
                card.configure(folder: folder)
                card.onOpen = { [weak self] f in self?.openFolder(f.relativePath) }
                card.contextMenuProvider = { [weak self] f in self?.makeFolderMenu(for: f) ?? NSMenu() }
            }
            return itemView

        case .document(let pdf):
            let itemView = collectionView.makeItem(withIdentifier: MacDocumentGridItem.reuseID, for: indexPath)
            if let card = itemView as? MacDocumentGridItem {
                card.configure(
                    item: pdf,
                    isFavorite: vault.isFavorite(pdf.relativePath),
                    dateString: dateFormatter.string(from: pdf.modifiedAt),
                    vault: vault
                )
                card.onOpen = { [weak self] item in self?.openPDFItem(item) }
                card.contextMenuProvider = { [weak self] item in self?.makeMenu(for: item) ?? NSMenu() }
            }
            return itemView
        }
    }

    // MARK: - NSTableViewDataSource & Delegate (Unified List View)

    func numberOfRows(in tableView: NSTableView) -> Int {
        listRows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < listRows.count else { return nil }
        switch listRows[row] {
        case .folder(let folder):
            let id = NSUserInterfaceItemIdentifier("FolderRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? MacFolderRowCell) ?? {
                let c = MacFolderRowCell()
                c.identifier = id
                return c
            }()
            cell.configure(folder: folder)
            return cell

        case .document(let item):
            let id = NSUserInterfaceItemIdentifier("DocRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? MacDocumentRowCell) ?? {
                let c = MacDocumentRowCell()
                c.identifier = id
                return c
            }()
            cell.configure(
                item: item,
                isFavorite: vault.isFavorite(item.relativePath),
                dateString: listDateFormatter.string(from: item.modifiedAt),
                vault: vault
            )
            return cell
        }
    }
}
