import AppKit
import PDFKit

enum MacPageOverviewAction {
    case jump(pageIndex: Int)
    case insertAfter(pageIndex: Int, template: PaperTemplate)
    case duplicate(pageIndex: Int)
    case hideOrDelete(pageIndex: Int)
    case restoreAllHidden
    case toggleBookmark(pageIndex: Int)
    case togglePin(pageIndex: Int)
    case toggleExtendedMargin(pageIndex: Int)
}

private final class MacPageOverviewCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("MacPageOverviewCell")

    private let card = NSView()
    private let thumbView = NSImageView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private let menuBtn = NSButton()
    var onMenuAction: ((NSView) -> Void)?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 152, height: 212))
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor
        card.layer?.cornerRadius = DesignTokens.radiusCard
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = DesignTokens.nsElevatedBorder.cgColor
        view.addSubview(card)

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.wantsLayer = true
        thumbView.layer?.backgroundColor = NSColor.white.cgColor
        thumbView.layer?.borderWidth = 0.5
        thumbView.layer?.borderColor = DesignTokens.nsHairline.cgColor
        card.addSubview(thumbView)

        pageLabel.translatesAutoresizingMaskIntoConstraints = false
        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        pageLabel.textColor = .labelColor
        pageLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(pageLabel)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        badgeLabel.textColor = .secondaryLabelColor
        badgeLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(badgeLabel)

        menuBtn.translatesAutoresizingMaskIntoConstraints = false
        menuBtn.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Page Actions")
        menuBtn.isBordered = false
        menuBtn.contentTintColor = .secondaryLabelColor
        menuBtn.target = self
        menuBtn.action = #selector(menuClicked)
        card.addSubview(menuBtn)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            card.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),

            thumbView.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            thumbView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            thumbView.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            thumbView.heightAnchor.constraint(equalToConstant: 150),

            pageLabel.topAnchor.constraint(equalTo: thumbView.bottomAnchor, constant: 6),
            pageLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            pageLabel.trailingAnchor.constraint(lessThanOrEqualTo: menuBtn.leadingAnchor, constant: -4),

            badgeLabel.topAnchor.constraint(equalTo: pageLabel.bottomAnchor, constant: 1),
            badgeLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            badgeLabel.trailingAnchor.constraint(lessThanOrEqualTo: menuBtn.leadingAnchor, constant: -4),

            menuBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            menuBtn.centerYAnchor.constraint(equalTo: pageLabel.bottomAnchor),
            menuBtn.widthAnchor.constraint(equalToConstant: 20),
            menuBtn.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    func configure(title: String, badge: String, isCurrent: Bool, image: NSImage?) {
        pageLabel.stringValue = title
        badgeLabel.stringValue = badge
        thumbView.image = image
        card.layer?.borderColor = isCurrent ? DesignTokens.nsFocusRing.cgColor : DesignTokens.nsElevatedBorder.cgColor
        card.layer?.borderWidth = isCurrent ? 2.0 : 1.0
    }

    func setThumbnail(_ image: NSImage?) {
        thumbView.image = image
    }

    @objc private func menuClicked() {
        onMenuAction?(menuBtn)
    }
}

/// Pure opaque AppKit Page Overview & Management modal window (`Cmd+Shift+G`).
/// Renders lazy page thumbnails on one serial `.utility` queue cancelled on close (zero idle wakeups).
final class MacPageOverviewSheet: NSWindowController, NSCollectionViewDataSource, NSCollectionViewDelegate, NSWindowDelegate {
    private var slots: [PageSlot]
    private var inkDoc: InkDocument
    private let pdfURL: URL
    private let currentPageIndex: Int
    private var filterMode: Int = 0 // 0 = All, 1 = Bookmarked, 2 = Annotated
    private var visibleIndices: [Int] = []
    private var thumbCache: [String: NSImage] = [:]
    private let thumbQueue = DispatchQueue(label: "com.pencilink.mac.overview", qos: .utility)
    private var cancelled = false

    private let filterSeg = NSSegmentedControl(labels: ["All", "Bookmarks", "Annotated"], trackingMode: .selectOne, target: nil, action: nil)
    private let restoreBtn = NSButton()
    private let collectionView = NSCollectionView()
    private let scrollView = NSScrollView()

    var onAction: ((MacPageOverviewAction) -> Void)?
    var onClose: (() -> Void)?

    init(slots: [PageSlot], inkDoc: InkDocument, pdfURL: URL, currentPageIndex: Int) {
        self.slots = slots
        self.inkDoc = inkDoc
        self.pdfURL = pdfURL
        self.currentPageIndex = currentPageIndex

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Page Overview & Management"
        win.backgroundColor = DesignTokens.nsChromePrimary
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self

        rebuildUI()
        rebuildFilter()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateData(slots: [PageSlot], inkDoc: InkDocument) {
        self.slots = slots
        self.inkDoc = inkDoc
        restoreBtn.isHidden = (inkDoc.removedCount == 0)
        restoreBtn.title = "Restore \(inkDoc.removedCount) Hidden"
        rebuildFilter()
    }

    private func rebuildUI() {
        guard let root = window?.contentView else { return }
        root.wantsLayer = true
        root.layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor

        let topBar = NSView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.wantsLayer = true
        topBar.layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor
        root.addSubview(topBar)

        filterSeg.translatesAutoresizingMaskIntoConstraints = false
        filterSeg.selectedSegment = 0
        filterSeg.target = self
        filterSeg.action = #selector(filterChanged)
        topBar.addSubview(filterSeg)

        restoreBtn.translatesAutoresizingMaskIntoConstraints = false
        restoreBtn.bezelStyle = .rounded
        restoreBtn.controlSize = .small
        restoreBtn.target = self
        restoreBtn.action = #selector(restoreAllClicked)
        restoreBtn.isHidden = (inkDoc.removedCount == 0)
        restoreBtn.title = "Restore \(inkDoc.removedCount) Hidden"
        topBar.addSubview(restoreBtn)

        let closeBtn = NSButton(title: "Done", target: self, action: #selector(closeClicked))
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.bezelStyle = .rounded
        closeBtn.keyEquivalent = "\u{1b}"
        topBar.addSubview(closeBtn)

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 156, height: 214)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)

        collectionView.collectionViewLayout = layout
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.backgroundColors = [DesignTokens.nsChromePrimary]
        collectionView.register(MacPageOverviewCell.self, forItemWithIdentifier: MacPageOverviewCell.identifier)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = DesignTokens.nsChromePrimary
        root.addSubview(scrollView)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            filterSeg.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 12),
            filterSeg.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            closeBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -12),
            closeBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            restoreBtn.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -8),
            restoreBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    @objc private func filterChanged() {
        filterMode = filterSeg.selectedSegment
        rebuildFilter()
    }

    @objc private func restoreAllClicked() {
        onAction?(.restoreAllHidden)
    }

    @objc private func closeClicked() {
        close()
    }

    func windowWillClose(_ notification: Notification) {
        cancelled = true
        thumbCache.removeAll(keepingCapacity: false)
        onClose?()
    }

    private func rebuildFilter() {
        let annKeys: Set<String> = (filterMode == 2) ? inkDoc.annotatedPageKeys(slots: slots) : []
        visibleIndices.removeAll(keepingCapacity: true)
        for (idx, slot) in slots.enumerated() {
            if filterMode == 1 && !inkDoc.isBookmarked(slot.key) { continue }
            if filterMode == 2 && !annKeys.contains(slot.key) { continue }
            visibleIndices.append(idx)
        }
        collectionView.reloadData()
    }

    // MARK: - Collection View Data Source

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        visibleIndices.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard let item = collectionView.makeItem(withIdentifier: MacPageOverviewCell.identifier, for: indexPath) as? MacPageOverviewCell else {
            return NSCollectionViewItem()
        }
        let pageIdx = visibleIndices[indexPath.item]
        let slot = slots[pageIdx]
        let meta = DocumentNoteSearch.getPageTitleAndTag(for: slot, in: inkDoc)
        let title = meta.title.isEmpty ? "Page \(pageIdx + 1)" : "P.\(pageIdx + 1) \(meta.title)"
        var badges: [String] = []
        if inkDoc.isBookmarked(slot.key) { badges.append("★") }
        if inkDoc.isPinned(slot.key) { badges.append("Pin") }
        if slot.hasExtendedMargin { badges.append("+Margin") }
        if !meta.tag.isEmpty { badges.append(meta.tag) }
        if let n = inkDoc.pages[slot.key]?.count, n > 0 { badges.append("\(n) ink") }
        let cached = thumbCache[slot.key]
        item.configure(title: title, badge: badges.joined(separator: " · "), isCurrent: pageIdx == currentPageIndex, image: cached)
        item.onMenuAction = { [weak self] anchor in
            self?.presentMenu(for: pageIdx, relativeTo: anchor)
        }
        if cached == nil {
            requestThumbnail(for: slot, indexPath: indexPath)
        }
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let ip = indexPaths.first, ip.item < visibleIndices.count else { return }
        let pageIdx = visibleIndices[ip.item]
        onAction?(.jump(pageIndex: pageIdx))
        close()
    }

    private func requestThumbnail(for slot: PageSlot, indexPath: IndexPath) {
        let key = slot.key
        let url = pdfURL
        thumbQueue.async { [weak self] in
            guard let self, !self.cancelled else { return }
            let tw = 140
            let aspect = slot.size.height / max(1.0, slot.size.width)
            let th = max(80, min(200, Int((CGFloat(tw) * aspect).rounded())))
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0,
                space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return }
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: tw, height: th))
            if let pdfN = slot.pdfN,
               let cgDoc = CGPDFDocument(url as CFURL),
               let pg = cgDoc.page(at: pdfN) {
                let box = pg.getBoxRect(.cropBox)
                let origW = slot.hasExtendedMargin ? (CGFloat(tw) * slot.originalWidth / max(1.0, slot.size.width)) : CGFloat(tw)
                ctx.saveGState()
                ctx.translateBy(x: 0, y: 0)
                ctx.scaleBy(x: origW / max(1.0, box.width), y: CGFloat(th) / max(1.0, box.height))
                ctx.translateBy(x: -box.minX, y: -box.minY)
                ctx.drawPDFPage(pg)
                ctx.restoreGState()
            } else {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: CGFloat(th))
                ctx.scaleBy(x: CGFloat(tw) / max(1.0, slot.size.width), y: -CGFloat(th) / max(1.0, slot.size.height))
                slot.template.draw(in: ctx, size: CGSize(width: slot.originalWidth, height: slot.size.height))
                ctx.restoreGState()
            }
            guard let cg = ctx.makeImage() else { return }
            let img = NSImage(cgImage: cg, size: NSSize(width: tw, height: th))
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.cancelled else { return }
                self.thumbCache[key] = img
                if let cell = self.collectionView.item(at: indexPath) as? MacPageOverviewCell {
                    cell.setThumbnail(img)
                }
            }
        }
    }

    private func presentMenu(for pageIdx: Int, relativeTo anchor: NSView) {
        guard pageIdx >= 0, pageIdx < slots.count else { return }
        let slot = slots[pageIdx]
        let menu = NSMenu()
        let insertSub = NSMenu(title: "Insert Page After")
        let templates: [(String, PaperTemplate)] = [
            ("Blank Page", .blank),
            ("Ruled / Lined", .lined),
            ("Grid", .grid),
            ("Dot Grid", .dot),
            ("Cornell Notes", .cornell)
        ]
        for (title, tpl) in templates {
            let mi = NSMenuItem(title: title, action: #selector(insertTemplateClicked(_:)), keyEquivalent: "")
            mi.tag = pageIdx
            mi.representedObject = tpl.rawValue
            mi.target = self
            insertSub.addItem(mi)
        }
        let insRoot = NSMenuItem(title: "Insert Page After", action: nil, keyEquivalent: "")
        insRoot.submenu = insertSub
        menu.addItem(insRoot)

        let dup = NSMenuItem(title: "Duplicate Page", action: #selector(duplicatePageClicked(_:)), keyEquivalent: "")
        dup.tag = pageIdx
        dup.target = self
        menu.addItem(dup)

        let bm = NSMenuItem(title: inkDoc.isBookmarked(slot.key) ? "Remove Bookmark" : "Add Bookmark", action: #selector(bookmarkPageClicked(_:)), keyEquivalent: "")
        bm.tag = pageIdx
        bm.target = self
        menu.addItem(bm)

        let pin = NSMenuItem(title: inkDoc.isPinned(slot.key) ? "Unpin Reference Page" : "Pin Reference Page", action: #selector(pinPageClicked(_:)), keyEquivalent: "")
        pin.tag = pageIdx
        pin.target = self
        menu.addItem(pin)

        let margin = NSMenuItem(title: slot.hasExtendedMargin ? "Remove Extended Margin" : "Extend Right Margin (+40%)", action: #selector(marginPageClicked(_:)), keyEquivalent: "")
        margin.tag = pageIdx
        margin.target = self
        menu.addItem(margin)

        menu.addItem(.separator())
        let delTitle = (slot.blank != nil) ? "Delete Added Page" : "Hide PDF Page"
        let del = NSMenuItem(title: delTitle, action: #selector(hideOrDeleteClicked(_:)), keyEquivalent: "")
        del.tag = pageIdx
        del.target = self
        menu.addItem(del)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height), in: anchor)
    }

    @objc private func insertTemplateClicked(_ sender: NSMenuItem) {
        let raw = (sender.representedObject as? String) ?? PaperTemplate.lined.rawValue
        let tpl = PaperTemplate(rawValue: raw) ?? .lined
        onAction?(.insertAfter(pageIndex: sender.tag, template: tpl))
    }

    @objc private func duplicatePageClicked(_ sender: NSMenuItem) {
        onAction?(.duplicate(pageIndex: sender.tag))
    }

    @objc private func bookmarkPageClicked(_ sender: NSMenuItem) {
        onAction?(.toggleBookmark(pageIndex: sender.tag))
    }

    @objc private func pinPageClicked(_ sender: NSMenuItem) {
        onAction?(.togglePin(pageIndex: sender.tag))
    }

    @objc private func marginPageClicked(_ sender: NSMenuItem) {
        onAction?(.toggleExtendedMargin(pageIndex: sender.tag))
    }

    @objc private func hideOrDeleteClicked(_ sender: NSMenuItem) {
        onAction?(.hideOrDelete(pageIndex: sender.tag))
    }
}
