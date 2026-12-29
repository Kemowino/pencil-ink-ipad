import AppKit

/// Pure AppKit opaque Command Palette overlay (`Cmd+K`).
/// Strictly uses opaque `DesignTokens` colors with crisp 1px borders — ZERO blurs, ZERO shadows, ZERO idle timers.
final class MacCommandPaletteView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onSelectTarget: ((CommandPaletteTarget) -> Void)?
    var onDismiss: (() -> Void)?

    private let scrimButton = NSButton()
    private let cardView = NSView()
    private let searchIcon = NSImageView()
    private let queryField = NSTextField()
    private let divider = NSBox()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let hintLabel = NSTextField(labelWithString: "↑↓ Navigate   ↩ Execute   Esc Close   :42 Jump to page")

    private var candidates: [CommandPaletteCandidate] = []
    private var maxPageCount: Int? = nil
    private var results: [CommandPaletteResult] = []
    private var selectedIndex: Int = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        scrimButton.translatesAutoresizingMaskIntoConstraints = false
        scrimButton.title = ""
        scrimButton.isBordered = false
        scrimButton.wantsLayer = true
        scrimButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.30).cgColor
        scrimButton.target = self
        scrimButton.action = #selector(dismissAction)
        addSubview(scrimButton)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.wantsLayer = true
        cardView.layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor
        cardView.layer?.cornerRadius = DesignTokens.radiusCard
        cardView.layer?.borderWidth = 1.0
        cardView.layer?.borderColor = DesignTokens.nsElevatedBorder.cgColor
        cardView.layer?.masksToBounds = true
        addSubview(cardView)

        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.image = NSImage(systemSymbolName: DesignIcons.search, accessibilityDescription: "Search")
        searchIcon.contentTintColor = .secondaryLabelColor
        cardView.addSubview(searchIcon)

        queryField.translatesAutoresizingMaskIntoConstraints = false
        queryField.isBordered = false
        queryField.drawsBackground = false
        queryField.focusRingType = .none
        queryField.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        queryField.placeholderString = "Jump to page (:12), open tab, book, or run command…"
        queryField.delegate = self
        cardView.addSubview(queryField)

        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(divider)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("palette"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 46
        tableView.backgroundColor = DesignTokens.nsChromePrimary
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableRowClicked)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = DesignTokens.nsChromePrimary
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.documentView = tableView
        cardView.addSubview(scrollView)

        let bottomDiv = NSBox()
        bottomDiv.boxType = .separator
        bottomDiv.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(bottomDiv)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.alignment = .center
        cardView.addSubview(hintLabel)

        NSLayoutConstraint.activate([
            scrimButton.topAnchor.constraint(equalTo: topAnchor),
            scrimButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrimButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrimButton.trailingAnchor.constraint(equalTo: trailingAnchor),

            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.topAnchor.constraint(equalTo: topAnchor, constant: 86),
            cardView.widthAnchor.constraint(equalToConstant: 560),
            cardView.heightAnchor.constraint(lessThanOrEqualToConstant: 420),

            searchIcon.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
            searchIcon.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 15),
            searchIcon.widthAnchor.constraint(equalToConstant: 18),
            searchIcon.heightAnchor.constraint(equalToConstant: 18),

            queryField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 10),
            queryField.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
            queryField.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),

            divider.topAnchor.constraint(equalTo: searchIcon.bottomAnchor, constant: 13),
            divider.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 320),

            bottomDiv.topAnchor.constraint(equalTo: scrollView.bottomAnchor),
            bottomDiv.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            bottomDiv.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),

            hintLabel.topAnchor.constraint(equalTo: bottomDiv.bottomAnchor, constant: 6),
            hintLabel.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -7),
            hintLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            hintLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cardView.layer?.backgroundColor = DesignTokens.nsChromePrimary.cgColor
        cardView.layer?.borderColor = DesignTokens.nsElevatedBorder.cgColor
        tableView.backgroundColor = DesignTokens.nsChromePrimary
        scrollView.backgroundColor = DesignTokens.nsChromePrimary
    }

    func present(candidates: [CommandPaletteCandidate], maxPageCount: Int?) {
        self.candidates = candidates
        self.maxPageCount = maxPageCount
        queryField.stringValue = ""
        isHidden = false
        updateResults()
        window?.makeFirstResponder(queryField)
    }

    func dismiss() {
        guard !isHidden else { return }
        isHidden = true
        onDismiss?()
    }

    @objc private func dismissAction() {
        dismiss()
    }

    private func updateResults() {
        results = CommandPaletteEngine.search(
            query: queryField.stringValue,
            candidates: candidates,
            maxPageCount: maxPageCount,
            limit: 30
        )
        selectedIndex = 0
        tableView.reloadData()
        if !results.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
        }
    }

    private func executeSelected() {
        guard selectedIndex >= 0, selectedIndex < results.count else { return }
        let target = results[selectedIndex].target
        isHidden = true
        onSelectTarget?(target)
    }

    @objc private func tableRowClicked() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0, row < results.count else { return }
        selectedIndex = row
        executeSelected()
    }

    // MARK: - NSTextFieldDelegate (Keyboard navigation inside search input)

    func controlTextDidChange(_ obj: Notification) {
        updateResults()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            if !results.isEmpty {
                selectedIndex = min(results.count - 1, selectedIndex + 1)
                tableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
                tableView.scrollRowToVisible(selectedIndex)
            }
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            if !results.isEmpty {
                selectedIndex = max(0, selectedIndex - 1)
                tableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
                tableView.scrollRowToVisible(selectedIndex)
            }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            executeSelected()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismiss()
            return true
        }
        return false
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < results.count else { return nil }
        let res = results[row]
        let id = NSUserInterfaceItemIdentifier("MacCommandPaletteRow")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? MacCommandPaletteRowView) ?? {
            let v = MacCommandPaletteRowView()
            v.identifier = id
            return v
        }()
        cell.configure(res)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        if row >= 0 && row < results.count {
            selectedIndex = row
        }
    }
}

private final class MacCommandPaletteRowView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = DesignTokens.nsAccent
        addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subLabel.textColor = .secondaryLabelColor
        subLabel.lineBreakMode = .byTruncatingTail
        addSubview(subLabel)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.alignment = .right
        hintLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(hintLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: hintLabel.leadingAnchor, constant: -10),

            subLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            subLabel.trailingAnchor.constraint(lessThanOrEqualTo: hintLabel.leadingAnchor, constant: -10),

            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            hintLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ result: CommandPaletteResult) {
        iconView.image = NSImage(systemSymbolName: result.iconName, accessibilityDescription: nil)
        titleLabel.stringValue = result.title
        subLabel.stringValue = result.subtitle
        hintLabel.stringValue = result.shortcutHint
        hintLabel.isHidden = result.shortcutHint.isEmpty
    }
}
