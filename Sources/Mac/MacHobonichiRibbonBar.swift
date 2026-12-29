import AppKit

/// Pure AppKit opaque Hobonichi Ribbon Bar mounted above the canvas when a Hobonichi journal is active.
/// Uses opaque `DesignTokens` colors and crisp 1px borders — ZERO blurs, ZERO shadows, ZERO idle timers.
final class MacHobonichiRibbonBar: NSView {
    var onJumpIndex: (() -> Void)?
    var onJumpThisWeek: (() -> Void)?
    var onToggleNotes: (() -> Void)?
    var onNamePage: (() -> Void)?
    var onExpandWeeks: ((Int) -> Void)?
    var onAddBackNotes: (() -> Void)?

    private let stack = NSStackView()
    private let indexBtn = NSButton()
    private let weekBtn = NSButton()
    private let notesBtn = NSButton()
    private let nameBtn = NSButton()
    private let expandBtn = NSButton()
    private let bottomLine = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor
        layer?.masksToBounds = true

        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        configureChip(indexBtn, title: "Index", symbol: DesignIcons.journals, action: #selector(indexTapped))
        configureChip(weekBtn, title: "This Week", symbol: DesignIcons.recents, action: #selector(weekTapped))
        configureChip(notesBtn, title: "Notes", symbol: DesignIcons.swapPanes, action: #selector(notesTapped))
        configureChip(nameBtn, title: "Name Page", symbol: "tag", action: #selector(nameTapped))
        nameBtn.lineBreakMode = .byTruncatingTail
        nameBtn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configureChip(expandBtn, title: "Expand", symbol: "plus.circle", action: #selector(expandTapped))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        stack.addArrangedSubview(indexBtn)
        stack.addArrangedSubview(weekBtn)
        stack.addArrangedSubview(notesBtn)
        stack.addArrangedSubview(makeVDivider())
        stack.addArrangedSubview(nameBtn)
        stack.addArrangedSubview(spacer)
        stack.addArrangedSubview(expandBtn)

        bottomLine.wantsLayer = true
        bottomLine.layer?.backgroundColor = DesignTokens.nsHairline.cgColor
        bottomLine.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomLine)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),

            nameBtn.widthAnchor.constraint(lessThanOrEqualToConstant: 240),

            bottomLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomLine.heightAnchor.constraint(equalToConstant: 1.0)
        ])
    }

    private func makeVDivider() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = DesignTokens.nsHairline.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: 1),
            v.heightAnchor.constraint(equalToConstant: 16)
        ])
        return v
    }

    private func configureChip(_ btn: NSButton, title: String, symbol: String, action: Selector) {
        btn.title = title
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        btn.imagePosition = .imageLeading
        btn.bezelStyle = .rounded
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 11
        btn.layer?.backgroundColor = DesignTokens.nsControlFill.cgColor
        btn.layer?.borderWidth = 0.6
        btn.layer?.borderColor = DesignTokens.nsHairline.cgColor
        btn.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        btn.contentTintColor = .labelColor
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor
        bottomLine.layer?.backgroundColor = DesignTokens.nsHairline.cgColor
        for btn in [indexBtn, weekBtn, notesBtn, nameBtn, expandBtn] {
            btn.layer?.backgroundColor = DesignTokens.nsControlFill.cgColor
            btn.layer?.borderColor = DesignTokens.nsHairline.cgColor
        }
    }

    func update(isOnIndex: Bool, isOnNotes: Bool, currentPageTitle: String, currentPageTag: String) {
        indexBtn.contentTintColor = isOnIndex ? .white : .labelColor
        indexBtn.layer?.backgroundColor = isOnIndex ? DesignTokens.nsAccent.cgColor : DesignTokens.nsControlFill.cgColor
        indexBtn.layer?.borderColor = isOnIndex ? NSColor.clear.cgColor : DesignTokens.nsHairline.cgColor
        notesBtn.title = isOnNotes ? "Back" : "Notes"
        notesBtn.contentTintColor = isOnNotes ? DesignTokens.nsWarmGold : .labelColor
        notesBtn.layer?.backgroundColor = isOnNotes ? DesignTokens.nsWarmGold.withAlphaComponent(0.14).cgColor : DesignTokens.nsControlFill.cgColor
        let trimmedTitle = currentPageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTag = currentPageTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            let display = trimmedTag.isEmpty ? trimmedTitle : "\(trimmedTitle) · \(trimmedTag)"
            nameBtn.title = " \(display) "
            nameBtn.contentTintColor = DesignTokens.nsAccent
            nameBtn.layer?.backgroundColor = DesignTokens.nsAccentSoft.cgColor
            nameBtn.layer?.borderColor = NSColor.clear.cgColor
        } else if !trimmedTag.isEmpty {
            nameBtn.title = " \(trimmedTag) "
            nameBtn.contentTintColor = DesignTokens.nsAccent
            nameBtn.layer?.backgroundColor = DesignTokens.nsAccentSoft.cgColor
            nameBtn.layer?.borderColor = NSColor.clear.cgColor
        } else {
            nameBtn.title = " Name Page "
            nameBtn.contentTintColor = .secondaryLabelColor
            nameBtn.layer?.backgroundColor = DesignTokens.nsControlFill.cgColor
            nameBtn.layer?.borderColor = DesignTokens.nsHairline.cgColor
        }
    }

    @objc private func indexTapped() { onJumpIndex?() }
    @objc private func weekTapped() { onJumpThisWeek?() }
    @objc private func notesTapped() { onToggleNotes?() }
    @objc private func nameTapped() { onNamePage?() }

    @objc private func expandTapped() {
        let menu = NSMenu()
        let w4 = NSMenuItem(title: "+4 Weeks", action: #selector(add4Weeks), keyEquivalent: "")
        w4.target = self
        menu.addItem(w4)
        let w12 = NSMenuItem(title: "+12 Weeks", action: #selector(add12Weeks), keyEquivalent: "")
        w12.target = self
        menu.addItem(w12)
        menu.addItem(.separator())
        let notes = NSMenuItem(title: "+ Back Notes Spread", action: #selector(addBackNotes), keyEquivalent: "")
        notes.target = self
        menu.addItem(notes)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: expandBtn.bounds.height + 2), in: expandBtn)
    }

    @objc private func add4Weeks() { onExpandWeeks?(4) }
    @objc private func add12Weeks() { onExpandWeeks?(12) }
    @objc private func addBackNotes() { onAddBackNotes?() }
}
