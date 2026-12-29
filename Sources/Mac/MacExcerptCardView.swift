import AppKit
import QuartzCore

/// Lightweight, opaque, zero-blur, zero-shadow corner card showing a static cropped snapshot
/// of another page (e.g. a formula sheet, diagram, or table) while reading elsewhere.
/// Releases its `CGImage` immediately on Close and runs zero timers.
final class MacExcerptCardView: NSView {
    private(set) var sourcePageIndex: Int = 0
    private(set) var sourcePageKey: String = ""
    private var snapshotImage: CGImage?
    private var isCollapsed: Bool = false

    var onJumpToSource: ((Int) -> Void)?
    var onClose: (() -> Void)?

    private let headerBar = NSView()
    private let titleLabel = NSTextField(labelWithString: "Excerpt")
    private let jumpButton = NSButton()
    private let collapseButton = NSButton()
    private let closeButton = NSButton()
    private let imageView = NSImageView()
    private var expandedHeightConstraint: NSLayoutConstraint?
    private var widthConstraint: NSLayoutConstraint?
    private var dragOffset: CGPoint = .zero
    private var isDragging = false

    var trailingConstraint: NSLayoutConstraint?
    var bottomConstraint: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor
        layer?.cornerRadius = DesignTokens.radiusCard
        layer?.borderWidth = 1.0
        layer?.borderColor = DesignTokens.nsElevatedBorder.cgColor
        isHidden = true

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.wantsLayer = true
        headerBar.layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor
        addSubview(headerBar)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        headerBar.addSubview(titleLabel)

        jumpButton.translatesAutoresizingMaskIntoConstraints = false
        jumpButton.title = "Jump"
        jumpButton.bezelStyle = .rounded
        jumpButton.controlSize = .mini
        jumpButton.target = self
        jumpButton.action = #selector(jumpClicked)
        headerBar.addSubview(jumpButton)

        collapseButton.translatesAutoresizingMaskIntoConstraints = false
        collapseButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Collapse")
        collapseButton.isBordered = false
        collapseButton.contentTintColor = .secondaryLabelColor
        collapseButton.target = self
        collapseButton.action = #selector(collapseClicked)
        headerBar.addSubview(collapseButton)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.image = NSImage(systemSymbolName: DesignIcons.close, accessibilityDescription: "Close")
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        headerBar.addSubview(closeButton)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.backgroundColor = NSColor.white.cgColor
        addSubview(imageView)

        let wC = widthAnchor.constraint(equalToConstant: 290)
        let hC = imageView.heightAnchor.constraint(equalToConstant: 196)
        widthConstraint = wC
        expandedHeightConstraint = hC

        NSLayoutConstraint.activate([
            wC,
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 28),

            titleLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: jumpButton.leadingAnchor, constant: -6),

            closeButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -7),
            closeButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),

            collapseButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -3),
            collapseButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            collapseButton.widthAnchor.constraint(equalToConstant: 18),
            collapseButton.heightAnchor.constraint(equalToConstant: 18),

            jumpButton.trailingAnchor.constraint(equalTo: collapseButton.leadingAnchor, constant: -6),
            jumpButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            imageView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            hC
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(image: CGImage, pageIndex: Int, pageKey: String) {
        sourcePageIndex = pageIndex
        sourcePageKey = pageKey
        snapshotImage = image
        isCollapsed = false
        titleLabel.stringValue = "Excerpt · P.\(pageIndex + 1)"
        let aspect = max(0.4, min(2.2, CGFloat(image.height) / max(1.0, CGFloat(image.width))))
        let cardW: CGFloat = 290
        let imgH = max(110, min(260, (cardW * aspect).rounded()))
        widthConstraint?.constant = cardW
        expandedHeightConstraint?.constant = imgH
        imageView.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        imageView.isHidden = false
        collapseButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Collapse")
        isHidden = false
    }

    func dismissAndRelease() {
        isHidden = true
        imageView.image = nil
        snapshotImage = nil
    }

    @objc private func jumpClicked() {
        onJumpToSource?(sourcePageIndex)
    }

    @objc private func collapseClicked() {
        isCollapsed.toggle()
        imageView.isHidden = isCollapsed
        expandedHeightConstraint?.constant = isCollapsed ? 0 : max(110, min(260, expandedHeightConstraint?.constant ?? 196))
        if !isCollapsed, let img = snapshotImage {
            let aspect = max(0.4, min(2.2, CGFloat(img.height) / max(1.0, CGFloat(img.width))))
            expandedHeightConstraint?.constant = max(110, min(260, (290 * aspect).rounded()))
        }
        collapseButton.image = NSImage(
            systemSymbolName: isCollapsed ? "chevron.up" : "chevron.down",
            accessibilityDescription: isCollapsed ? "Expand" : "Collapse"
        )
    }

    @objc private func closeClicked() {
        dismissAndRelease()
        onClose?()
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard local.y >= bounds.height - 28 else {
            super.mouseDown(with: event)
            return
        }
        isDragging = true
        dragOffset = local
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, let parent = superview else { return }
        let ptInParent = parent.convert(event.locationInWindow, from: nil)
        let newOriginX = ptInParent.x - dragOffset.x
        let newOriginY = ptInParent.y - dragOffset.y
        let maxX = max(12, parent.bounds.width - bounds.width - 12)
        let maxY = max(12, parent.bounds.height - bounds.height - 48)
        let clampedX = max(12, min(maxX, newOriginX))
        let clampedY = max(12, min(maxY, newOriginY))
        trailingConstraint?.constant = -(parent.bounds.width - (clampedX + bounds.width))
        bottomConstraint?.constant = -clampedY
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
    }
}
