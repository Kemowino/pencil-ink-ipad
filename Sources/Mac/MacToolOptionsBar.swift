import AppKit

/// Pure AppKit circular color swatch button with crisp macOS selection ring.
private final class MacColorSwatchButton: NSButton {
    let hexColor: String
    private var isHovered = false
    private var hoverArea: NSTrackingArea?
    var isSwatchSelected: Bool = false {
        didSet {
            if isSwatchSelected != oldValue { needsDisplay = true }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = hoverArea { removeTrackingArea(a) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    init(hex: String, target: AnyObject?, action: Selector?) {
        self.hexColor = hex
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        self.isBordered = false
        self.title = ""
        self.target = target
        self.action = action
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24),
            heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let inner = bounds.insetBy(dx: 4, dy: 4)
        ctx.setFillColor(NSColor.cached(hex: hexColor).cgColor)
        ctx.fillEllipse(in: inner)
        ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.22).cgColor)
        ctx.setLineWidth(0.8)
        ctx.strokeEllipse(in: inner)

        if isSwatchSelected {
            let ring = bounds.insetBy(dx: 1.5, dy: 1.5)
            ctx.setStrokeColor(DesignTokens.nsAccent.cgColor)
            ctx.setLineWidth(2.0)
            ctx.strokeEllipse(in: ring)
        } else if isHovered {
            let ring = bounds.insetBy(dx: 2.0, dy: 2.0)
            ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.28).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: ring)
        }
    }
}

/// Proportional dot thickness button (Goodnotes/Preview aesthetic).
private final class MacThicknessDotButton: NSButton {
    let dotDiameter: CGFloat
    var isDotSelected: Bool = false {
        didSet { if isDotSelected != oldValue { needsDisplay = true } }
    }

    init(diameter: CGFloat, target: AnyObject?, action: Selector?) {
        self.dotDiameter = diameter
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        self.isBordered = false
        self.title = ""
        self.target = target
        self.action = action
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if isDotSelected {
            let bg = bounds.insetBy(dx: 1.5, dy: 1.5)
            ctx.setFillColor(DesignTokens.nsAccent.withAlphaComponent(0.16).cgColor)
            ctx.fillEllipse(in: bg)
            ctx.setStrokeColor(DesignTokens.nsAccent.withAlphaComponent(0.8).cgColor)
            ctx.setLineWidth(1.3)
            ctx.strokeEllipse(in: bg)
        }
        let r = dotDiameter * 0.5
        let dotRect = CGRect(x: bounds.midX - r, y: bounds.midY - r, width: dotDiameter, height: dotDiameter)
        let col = isDotSelected ? DesignTokens.nsAccent : NSColor.labelColor.withAlphaComponent(0.75)
        ctx.setFillColor(col.cgColor)
        ctx.fillEllipse(in: dotRect)
    }
}

/// Slim contextual AppKit accessory bar shown ONLY when Highlighter or Text Box mode is active.
/// Completely hidden (0 px height, 0 CPU) in Read mode!
@MainActor
final class MacToolOptionsBar: NSView {
    var onStyleChanged: (() -> Void)?
    var onDuplicateTextBox: (() -> Void)?
    var onDeleteTextBox: (() -> Void)?
    var onCommitTextBox: (() -> Void)?

    private let bottomDivider = NSBox()
    private let penStack = NSStackView()
    private let hlStack = NSStackView()
    private let eraserStack = NSStackView()
    private let textStack = NSStackView()

    // Pen controls
    private var penSwatchButtons: [MacColorSwatchButton] = []
    private var penDotButtons: [MacThicknessDotButton] = []
    private let penStyleSegment = NSSegmentedControl()
    private let penHintLabel = NSTextField(labelWithString: "Drag to draw  ·  Shift = straight line")

    // Eraser controls
    private let eraserModeSegment = NSSegmentedControl()
    private var eraserDotButtons: [MacThicknessDotButton] = []
    private let eraseHlOnlyBtn = NSButton()
    private let eraserHintLabel = NSTextField(labelWithString: "Drag across ink or highlights to erase")

    // Highlighter controls
    private var hlSwatchButtons: [MacColorSwatchButton] = []
    private var hlDotButtons: [MacThicknessDotButton] = []
    private let hlStraightBtn = NSButton()
    private let hlHintLabel = NSTextField(labelWithString: "Drag to highlight  ·  Shift = straight  ·  Option-Click = erase")

    // Text Box controls
    private var textSwatchButtons: [MacColorSwatchButton] = []
    private let fontPopup = NSPopUpButton()
    private let sizeMinusBtn = NSButton(title: "−", target: nil, action: nil)
    private let sizeLabel = NSTextField(labelWithString: "15 pt")
    private let sizePlusBtn = NSButton(title: "+", target: nil, action: nil)
    private let boldBtn = NSButton(title: "B", target: nil, action: nil)
    private let bgPopup = NSPopUpButton()
    private let activeBoxDivider = NSBox()
    private let dupBoxBtn = NSButton(title: "Duplicate", target: nil, action: nil)
    private let delBoxBtn = NSButton(title: "Delete", target: nil, action: nil)
    private let doneBoxBtn = NSButton(title: "Done", target: nil, action: nil)

    private let bgPresets: [(title: String, hex: String)] = [
        ("No Fill", ""),
        ("Cream", "#fff6d6"),
        ("Sky", "#e6f2ff"),
        ("Rose", "#fdeaf0")
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor
        setupUI()
        syncFromPreferences()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = DesignTokens.nsChromeSecondary.cgColor
    }

    private func makeVDivider() -> NSBox {
        let b = NSBox()
        b.boxType = .separator
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return b
    }

    private func setupUI() {
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomDivider)

        // Pen Stack
        penStack.orientation = .horizontal
        penStack.alignment = .centerY
        penStack.spacing = 8
        penStack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, hex) in MacPreferences.shared.penColors.enumerated() {
            let sw = MacColorSwatchButton(hex: hex, target: self, action: #selector(penSwatchClicked(_:)))
            sw.tag = idx
            penSwatchButtons.append(sw)
            penStack.addArrangedSubview(sw)
        }
        penStack.addArrangedSubview(makeVDivider())

        let penDiameters: [CGFloat] = [4.5, 7.5, 11.5]
        for (idx, d) in penDiameters.enumerated() {
            let btn = MacThicknessDotButton(diameter: d, target: self, action: #selector(penDotClicked(_:)))
            btn.tag = idx
            penDotButtons.append(btn)
            penStack.addArrangedSubview(btn)
        }
        penStack.addArrangedSubview(makeVDivider())

        penStyleSegment.segmentCount = 2
        penStyleSegment.trackingMode = .selectOne
        penStyleSegment.controlSize = .small
        penStyleSegment.setLabel("Ballpoint", forSegment: 0)
        penStyleSegment.setLabel("Fountain", forSegment: 1)
        penStyleSegment.target = self
        penStyleSegment.action = #selector(penStyleChanged)
        penStack.addArrangedSubview(penStyleSegment)

        let penSpacer = NSView()
        penSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        penStack.addArrangedSubview(penSpacer)

        penHintLabel.font = NSFont.systemFont(ofSize: 11)
        penHintLabel.textColor = .tertiaryLabelColor
        penStack.addArrangedSubview(penHintLabel)
        addSubview(penStack)

        // Eraser Stack
        eraserStack.orientation = .horizontal
        eraserStack.alignment = .centerY
        eraserStack.spacing = 8
        eraserStack.translatesAutoresizingMaskIntoConstraints = false

        eraserModeSegment.segmentCount = 2
        eraserModeSegment.trackingMode = .selectOne
        eraserModeSegment.controlSize = .small
        eraserModeSegment.setLabel("Stroke", forSegment: 0)
        eraserModeSegment.setLabel("Pixel", forSegment: 1)
        eraserModeSegment.target = self
        eraserModeSegment.action = #selector(eraserModeChanged)
        eraserStack.addArrangedSubview(eraserModeSegment)

        eraserStack.addArrangedSubview(makeVDivider())

        let eraserDiameters: [CGFloat] = [6.5, 10.5, 15.0]
        for (idx, d) in eraserDiameters.enumerated() {
            let btn = MacThicknessDotButton(diameter: d, target: self, action: #selector(eraserDotClicked(_:)))
            btn.tag = idx
            eraserDotButtons.append(btn)
            eraserStack.addArrangedSubview(btn)
        }
        eraserStack.addArrangedSubview(makeVDivider())

        eraseHlOnlyBtn.title = "Highlighter Only"
        eraseHlOnlyBtn.image = NSImage(systemSymbolName: "highlighter", accessibilityDescription: "Highlighter Only")
        eraseHlOnlyBtn.imagePosition = .imageLeading
        eraseHlOnlyBtn.bezelStyle = .rounded
        eraseHlOnlyBtn.setButtonType(.pushOnPushOff)
        eraseHlOnlyBtn.controlSize = .small
        eraseHlOnlyBtn.target = self
        eraseHlOnlyBtn.action = #selector(eraseHlOnlyChanged)
        eraserStack.addArrangedSubview(eraseHlOnlyBtn)

        let erSpacer = NSView()
        erSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        eraserStack.addArrangedSubview(erSpacer)

        eraserHintLabel.font = NSFont.systemFont(ofSize: 11)
        eraserHintLabel.textColor = .tertiaryLabelColor
        eraserStack.addArrangedSubview(eraserHintLabel)
        addSubview(eraserStack)

        // Highlighter Stack
        hlStack.orientation = .horizontal
        hlStack.alignment = .centerY
        hlStack.spacing = 8
        hlStack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, hex) in MacPreferences.shared.hlColors.enumerated() {
            let sw = MacColorSwatchButton(hex: hex, target: self, action: #selector(hlSwatchClicked(_:)))
            sw.tag = idx
            hlSwatchButtons.append(sw)
            hlStack.addArrangedSubview(sw)
        }

        hlStack.addArrangedSubview(makeVDivider())

        let diameters: [CGFloat] = [6.5, 10.5, 14.5]
        for (idx, d) in diameters.enumerated() {
            let btn = MacThicknessDotButton(diameter: d, target: self, action: #selector(hlDotClicked(_:)))
            btn.tag = idx
            hlDotButtons.append(btn)
            hlStack.addArrangedSubview(btn)
        }

        hlStack.addArrangedSubview(makeVDivider())

        hlStraightBtn.title = "Straight"
        hlStraightBtn.image = NSImage(systemSymbolName: "ruler", accessibilityDescription: "Straight")
        hlStraightBtn.imagePosition = .imageLeading
        hlStraightBtn.bezelStyle = .rounded
        hlStraightBtn.setButtonType(.pushOnPushOff)
        hlStraightBtn.controlSize = .small
        hlStraightBtn.target = self
        hlStraightBtn.action = #selector(hlStraightChanged)
        hlStack.addArrangedSubview(hlStraightBtn)

        let hlSpacer = NSView()
        hlSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hlStack.addArrangedSubview(hlSpacer)

        hlHintLabel.font = NSFont.systemFont(ofSize: 11)
        hlHintLabel.textColor = .tertiaryLabelColor
        hlStack.addArrangedSubview(hlHintLabel)
        addSubview(hlStack)

        // Text Box Stack
        textStack.orientation = .horizontal
        textStack.alignment = .centerY
        textStack.spacing = 7
        textStack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, hex) in MacPreferences.shared.textColors.enumerated() {
            let sw = MacColorSwatchButton(hex: hex, target: self, action: #selector(textSwatchClicked(_:)))
            sw.tag = idx
            textSwatchButtons.append(sw)
            textStack.addArrangedSubview(sw)
        }

        textStack.addArrangedSubview(makeVDivider())

        fontPopup.controlSize = .small
        fontPopup.addItems(withTitles: ["Sans", "Serif", "Mono"])
        fontPopup.target = self
        fontPopup.action = #selector(fontChanged)
        textStack.addArrangedSubview(fontPopup)

        sizeMinusBtn.bezelStyle = .rounded
        sizeMinusBtn.controlSize = .small
        sizeMinusBtn.target = self
        sizeMinusBtn.action = #selector(sizeMinus)
        textStack.addArrangedSubview(sizeMinusBtn)

        sizeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        sizeLabel.alignment = .center
        sizeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        textStack.addArrangedSubview(sizeLabel)

        sizePlusBtn.bezelStyle = .rounded
        sizePlusBtn.controlSize = .small
        sizePlusBtn.target = self
        sizePlusBtn.action = #selector(sizePlus)
        textStack.addArrangedSubview(sizePlusBtn)

        boldBtn.bezelStyle = .rounded
        boldBtn.setButtonType(.pushOnPushOff)
        boldBtn.controlSize = .small
        boldBtn.font = NSFont.boldSystemFont(ofSize: 11.5)
        boldBtn.target = self
        boldBtn.action = #selector(boldToggled)
        textStack.addArrangedSubview(boldBtn)

        bgPopup.controlSize = .small
        for p in bgPresets { bgPopup.addItem(withTitle: p.title) }
        bgPopup.target = self
        bgPopup.action = #selector(bgChanged)
        textStack.addArrangedSubview(bgPopup)

        let txtSpacer = NSView()
        txtSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(txtSpacer)

        activeBoxDivider.boxType = .separator
        activeBoxDivider.heightAnchor.constraint(equalToConstant: 18).isActive = true
        textStack.addArrangedSubview(activeBoxDivider)

        dupBoxBtn.bezelStyle = .rounded
        dupBoxBtn.controlSize = .small
        dupBoxBtn.target = self
        dupBoxBtn.action = #selector(dupClicked)
        textStack.addArrangedSubview(dupBoxBtn)

        delBoxBtn.bezelStyle = .rounded
        delBoxBtn.controlSize = .small
        delBoxBtn.contentTintColor = .systemRed
        delBoxBtn.target = self
        delBoxBtn.action = #selector(delClicked)
        textStack.addArrangedSubview(delBoxBtn)

        doneBoxBtn.bezelStyle = .rounded
        doneBoxBtn.bezelColor = DesignTokens.nsAccent
        doneBoxBtn.controlSize = .small
        doneBoxBtn.target = self
        doneBoxBtn.action = #selector(doneClicked)
        textStack.addArrangedSubview(doneBoxBtn)

        addSubview(textStack)

        NSLayoutConstraint.activate([
            bottomDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomDivider.bottomAnchor.constraint(equalTo: bottomAnchor),

            penStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            penStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            penStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            eraserStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            eraserStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            eraserStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            hlStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            hlStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            hlStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setActiveTextBoxControlsVisible(false)
    }

    func update(for mode: MacToolMode, hasActiveTextBox: Bool) {
        let showText = (mode == .textBox || hasActiveTextBox)
        penStack.isHidden = showText || (mode != .pen)
        hlStack.isHidden = showText || (mode != .highlighter)
        eraserStack.isHidden = showText || (mode != .eraser)
        textStack.isHidden = !showText
        setActiveTextBoxControlsVisible(hasActiveTextBox)
        syncFromPreferences()
    }

    func setActiveTextBoxControlsVisible(_ visible: Bool) {
        activeBoxDivider.isHidden = !visible
        dupBoxBtn.isHidden = !visible
        delBoxBtn.isHidden = !visible
        doneBoxBtn.isHidden = !visible
    }

    func syncFromPreferences() {
        let p = MacPreferences.shared
        for (i, btn) in penSwatchButtons.enumerated() {
            btn.isSwatchSelected = (i == p.penColorIndex)
        }
        for (i, btn) in penDotButtons.enumerated() {
            btn.isDotSelected = (i == p.penSizeIndex)
        }
        penStyleSegment.selectedSegment = (p.penStyle == "fountain") ? 1 : 0

        eraserModeSegment.selectedSegment = (p.eraserMode == "pixel") ? 1 : 0
        for (i, btn) in eraserDotButtons.enumerated() {
            btn.isDotSelected = (i == p.eraserSizeIndex)
        }
        eraseHlOnlyBtn.state = p.eraseHlOnly ? .on : .off
        for (i, btn) in hlSwatchButtons.enumerated() {
            btn.isSwatchSelected = (i == p.hlColorIndex)
        }
        for (i, btn) in hlDotButtons.enumerated() {
            btn.isDotSelected = (i == p.hlSizeIndex)
        }
        hlStraightBtn.state = p.hlStraight ? .on : .off

        for (i, btn) in textSwatchButtons.enumerated() {
            btn.isSwatchSelected = (i == p.textColorIndex)
        }
        let fontIdx: Int
        switch p.textFont {
        case "serif": fontIdx = 1
        case "mono": fontIdx = 2
        default: fontIdx = 0
        }
        fontPopup.selectItem(at: fontIdx)
        sizeLabel.stringValue = "\(Int(p.textSize)) pt"
        boldBtn.state = p.textBold ? .on : .off
        let bgIdx = bgPresets.firstIndex(where: { $0.hex.caseInsensitiveCompare(p.textBgHex) == .orderedSame }) ?? 0
        bgPopup.selectItem(at: bgIdx)
    }

    @objc private func penSwatchClicked(_ sender: MacColorSwatchButton) {
        MacPreferences.shared.penColorIndex = sender.tag
        syncFromPreferences()
    }

    @objc private func penDotClicked(_ sender: MacThicknessDotButton) {
        MacPreferences.shared.penSizeIndex = sender.tag
        syncFromPreferences()
    }

    @objc private func penStyleChanged() {
        MacPreferences.shared.penStyle = (penStyleSegment.selectedSegment == 1) ? "fountain" : "ball"
    }

    @objc private func eraserModeChanged() {
        MacPreferences.shared.eraserMode = (eraserModeSegment.selectedSegment == 1) ? "pixel" : "stroke"
    }

    @objc private func eraserDotClicked(_ sender: MacThicknessDotButton) {
        MacPreferences.shared.eraserSizeIndex = sender.tag
        syncFromPreferences()
    }

    @objc private func eraseHlOnlyChanged() {
        MacPreferences.shared.eraseHlOnly = (eraseHlOnlyBtn.state == .on)
    }

    @objc private func hlSwatchClicked(_ sender: MacColorSwatchButton) {
        MacPreferences.shared.hlColorIndex = sender.tag
        syncFromPreferences()
    }

    @objc private func hlDotClicked(_ sender: MacThicknessDotButton) {
        MacPreferences.shared.hlSizeIndex = sender.tag
        syncFromPreferences()
    }

    @objc private func hlStraightChanged() {
        MacPreferences.shared.hlStraight = (hlStraightBtn.state == .on)
    }

    @objc private func textSwatchClicked(_ sender: MacColorSwatchButton) {
        MacPreferences.shared.textColorIndex = sender.tag
        syncFromPreferences()
        onStyleChanged?()
    }

    @objc private func fontChanged() {
        let fonts = ["sans", "serif", "mono"]
        let idx = max(0, min(fonts.count - 1, fontPopup.indexOfSelectedItem))
        MacPreferences.shared.textFont = fonts[idx]
        onStyleChanged?()
    }

    @objc private func sizeMinus() {
        MacPreferences.shared.textSize = max(8, MacPreferences.shared.textSize - 1)
        syncFromPreferences()
        onStyleChanged?()
    }

    @objc private func sizePlus() {
        MacPreferences.shared.textSize = min(72, MacPreferences.shared.textSize + 1)
        syncFromPreferences()
        onStyleChanged?()
    }

    @objc private func boldToggled() {
        MacPreferences.shared.textBold = (boldBtn.state == .on)
        onStyleChanged?()
    }

    @objc private func bgChanged() {
        let idx = max(0, min(bgPresets.count - 1, bgPopup.indexOfSelectedItem))
        MacPreferences.shared.textBgHex = bgPresets[idx].hex
        onStyleChanged?()
    }

    @objc private func dupClicked() { onDuplicateTextBox?() }
    @objc private func delClicked() { onDeleteTextBox?() }
    @objc private func doneClicked() { onCommitTextBox?() }
}
