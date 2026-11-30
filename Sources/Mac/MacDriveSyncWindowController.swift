import AppKit
import Combine

private final class MacStudioCardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = DesignTokens.radiusMedium
        layer?.borderWidth = 0.8
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = DesignTokens.nsCardSurface.cgColor
        layer?.borderColor = DesignTokens.nsElevatedBorder.cgColor
    }
}

/// Pure AppKit Studio Craft Google Drive Sync & Device Key Window (100% compatible with iPad & Obsidian `PENCIL-INK-DEVICE:` keys!).
@MainActor
final class MacDriveSyncWindowController: NSWindowController, NSWindowDelegate {
    let syncManager: DriveSyncManager
    let vault: VaultManager
    var onWindowClosed: (() -> Void)?

    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let detailsLabel = NSTextField(labelWithString: "")
    private let feedbackLabel = NSTextField(labelWithString: "")

    private let deviceKeyField = NSTextField()
    private let driveFolderField = NSTextField()
    private let clientIdField = NSTextField()
    private let clientSecretField = NSSecureTextField()
    private let syncModePopup = NSPopUpButton()
    private let autoSyncCheck = NSButton(checkboxWithTitle: "Auto-sync annotations & vault", target: nil, action: nil)
    private let syncPDFsCheck = NSButton(checkboxWithTitle: "Download & upload PDF files", target: nil, action: nil)

    private let redirectField = NSTextField()
    private let finishOAuthBtn = NSButton(title: "Finish Sign-In", target: nil, action: nil)
    private let testBtn = NSButton(title: "Test", target: nil, action: nil)
    private let syncVaultBtn = NSButton(title: "Sync Vault Now", target: nil, action: nil)
    private let disconnectBtn = NSButton(title: "Disconnect", target: nil, action: nil)
    private let purgeTrashBtn = NSButton(title: "Purge >120d", target: nil, action: nil)
    private let emptyTrashBtn = NSButton(title: "Empty Trash", target: nil, action: nil)

    private var authVerifier: String = ""
    private var cancellables = Set<AnyCancellable>()

    init(syncManager: DriveSyncManager, vault: VaultManager) {
        self.syncManager = syncManager
        self.vault = vault
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 576, height: 650),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Google Drive Sync & Device Key"
        win.backgroundColor = DesignTokens.nsCanvasBackdrop
        win.center()
        super.init(window: win)
        win.delegate = self
        setupUI()
        loadFieldsFromConfig()
        bindStatus()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeCard(title: String, iconName: String, tint: NSColor) -> (card: MacStudioCardView, body: NSStackView) {
        let card = MacStudioCardView()
        card.translatesAutoresizingMaskIntoConstraints = false

        let body = NSStackView()
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 8
        body.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(body)

        let hdrRow = NSStackView()
        hdrRow.orientation = .horizontal
        hdrRow.alignment = .centerY
        hdrRow.spacing = 6
        let iv = NSImageView()
        iv.image = NSImage(systemSymbolName: iconName, accessibilityDescription: nil)
        iv.contentTintColor = tint
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.widthAnchor.constraint(equalToConstant: 15).isActive = true
        iv.heightAnchor.constraint(equalToConstant: 15).isActive = true
        let tf = NSTextField(labelWithString: title)
        tf.font = NSFont.systemFont(ofSize: 12.5, weight: .bold)
        tf.textColor = .labelColor
        hdrRow.addArrangedSubview(iv)
        hdrRow.addArrangedSubview(tf)
        body.addArrangedSubview(hdrRow)

        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            body.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            body.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            body.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14)
        ])
        return (card, body)
    }

    private func setupUI() {
        guard let root = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -16)
        ])

        // 1. Status Card
        let (statusCard, statusBody) = makeCard(title: "Connection & Sync Status", iconName: "icloud.fill", tint: DesignTokens.nsAccent)
        let statusRow = NSStackView()
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 7

        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 4.5
        statusDot.layer?.backgroundColor = NSColor.systemGray.cgColor
        statusDot.widthAnchor.constraint(equalToConstant: 9).isActive = true
        statusDot.heightAnchor.constraint(equalToConstant: 9).isActive = true

        statusLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        statusRow.addArrangedSubview(statusDot)
        statusRow.addArrangedSubview(statusLabel)
        statusBody.addArrangedSubview(statusRow)

        detailsLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        detailsLabel.textColor = .secondaryLabelColor
        detailsLabel.maximumNumberOfLines = 3
        detailsLabel.preferredMaxLayoutWidth = 508
        statusBody.addArrangedSubview(detailsLabel)

        let actionRow = NSStackView()
        actionRow.orientation = .horizontal
        actionRow.spacing = 7
        syncVaultBtn.bezelStyle = .rounded
        syncVaultBtn.bezelColor = DesignTokens.nsAccent
        syncVaultBtn.target = self
        syncVaultBtn.action = #selector(syncVaultNow)
        testBtn.bezelStyle = .rounded
        testBtn.target = self
        testBtn.action = #selector(testConnection)
        purgeTrashBtn.bezelStyle = .rounded
        purgeTrashBtn.target = self
        purgeTrashBtn.action = #selector(purgeExpiredTrashAction)
        emptyTrashBtn.bezelStyle = .rounded
        emptyTrashBtn.contentTintColor = .systemOrange
        emptyTrashBtn.target = self
        emptyTrashBtn.action = #selector(emptyTrashAction)
        disconnectBtn.bezelStyle = .rounded
        disconnectBtn.contentTintColor = DesignTokens.nsCoralRed
        disconnectBtn.target = self
        disconnectBtn.action = #selector(disconnectDrive)

        actionRow.addArrangedSubview(syncVaultBtn)
        actionRow.addArrangedSubview(testBtn)
        actionRow.addArrangedSubview(purgeTrashBtn)
        actionRow.addArrangedSubview(emptyTrashBtn)
        actionRow.addArrangedSubview(disconnectBtn)
        statusBody.addArrangedSubview(actionRow)
        stack.addArrangedSubview(statusCard)

        // 2. 1-Click Device Key Card
        let (keyCard, keyBody) = makeCard(title: "Link Device (Obsidian / iPad Device Key)", iconName: "key.fill", tint: DesignTokens.nsWarmGold)
        let dkHint = NSTextField(labelWithString: "Copy your PENCIL-INK-DEVICE: key from Obsidian or your iPad and click Paste & Connect.")
        dkHint.font = NSFont.systemFont(ofSize: 11.5)
        dkHint.textColor = .secondaryLabelColor
        keyBody.addArrangedSubview(dkHint)

        deviceKeyField.placeholderString = "PENCIL-INK-DEVICE:..."
        deviceKeyField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        deviceKeyField.translatesAutoresizingMaskIntoConstraints = false
        deviceKeyField.widthAnchor.constraint(equalToConstant: 510).isActive = true
        keyBody.addArrangedSubview(deviceKeyField)

        let dkButtons = NSStackView()
        dkButtons.orientation = .horizontal
        dkButtons.spacing = 8
        let pasteBtn = NSButton(title: "Paste & Connect", target: self, action: #selector(pasteAndConnectKey))
        pasteBtn.bezelStyle = .rounded
        pasteBtn.bezelColor = DesignTokens.nsAccent
        let applyBtn = NSButton(title: "Apply Key", target: self, action: #selector(applyManualKey))
        applyBtn.bezelStyle = .rounded
        let copyBtn = NSButton(title: "Copy Device Key", target: self, action: #selector(copyDeviceKey))
        copyBtn.bezelStyle = .rounded
        dkButtons.addArrangedSubview(pasteBtn)
        dkButtons.addArrangedSubview(applyBtn)
        dkButtons.addArrangedSubview(copyBtn)
        keyBody.addArrangedSubview(dkButtons)

        feedbackLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        feedbackLabel.maximumNumberOfLines = 2
        feedbackLabel.preferredMaxLayoutWidth = 508
        keyBody.addArrangedSubview(feedbackLabel)
        stack.addArrangedSubview(keyCard)

        func labeledRow(_ label: String, control: NSView) -> NSStackView {
            let r = NSStackView()
            r.orientation = .horizontal
            r.spacing = 8
            let lbl = NSTextField(labelWithString: label)
            lbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            lbl.alignment = .right
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.widthAnchor.constraint(equalToConstant: 112).isActive = true
            control.translatesAutoresizingMaskIntoConstraints = false
            control.widthAnchor.constraint(equalToConstant: 388).isActive = true
            r.addArrangedSubview(lbl)
            r.addArrangedSubview(control)
            return r
        }

        // 3. Behavior & Vault Folder Card
        let (cfgCard, cfgBody) = makeCard(title: "Sync Behavior & Drive Folder", iconName: "folder.badge.gearshape", tint: DesignTokens.nsEmerald)
        for m in MacSyncMode.allCases { syncModePopup.addItem(withTitle: m.title) }
        syncModePopup.target = self
        syncModePopup.action = #selector(syncModeChanged)
        cfgBody.addArrangedSubview(labeledRow("Sync Mode:", control: syncModePopup))

        driveFolderField.placeholderString = "Obsidian Vault"
        cfgBody.addArrangedSubview(labeledRow("Drive Folder:", control: driveFolderField))

        let checksRow = NSStackView()
        checksRow.orientation = .horizontal
        checksRow.spacing = 18
        checksRow.addArrangedSubview(autoSyncCheck)
        checksRow.addArrangedSubview(syncPDFsCheck)
        cfgBody.addArrangedSubview(checksRow)
        stack.addArrangedSubview(cfgCard)

        // 4. Manual OAuth2 Card
        let (oauthCard, oauthBody) = makeCard(title: "Manual Google OAuth (Optional)", iconName: "lock.shield", tint: .secondaryLabelColor)
        clientIdField.placeholderString = "Google OAuth Client ID"
        clientSecretField.placeholderString = "Google OAuth Client Secret"
        oauthBody.addArrangedSubview(labeledRow("Client ID:", control: clientIdField))
        oauthBody.addArrangedSubview(labeledRow("Client Secret:", control: clientSecretField))

        let oauthRow = NSStackView()
        oauthRow.orientation = .horizontal
        oauthRow.spacing = 8
        let openSignInBtn = NSButton(title: "Open Sign-In", target: self, action: #selector(openGoogleSignIn))
        openSignInBtn.bezelStyle = .rounded
        redirectField.placeholderString = "Paste http://127.0.0.1:8765/?code=... here"
        redirectField.translatesAutoresizingMaskIntoConstraints = false
        redirectField.widthAnchor.constraint(equalToConstant: 274).isActive = true
        finishOAuthBtn.bezelStyle = .rounded
        finishOAuthBtn.target = self
        finishOAuthBtn.action = #selector(finishGoogleSignIn)
        oauthRow.addArrangedSubview(openSignInBtn)
        oauthRow.addArrangedSubview(redirectField)
        oauthRow.addArrangedSubview(finishOAuthBtn)
        oauthBody.addArrangedSubview(oauthRow)
        stack.addArrangedSubview(oauthCard)

        // Bottom Save & Close Row
        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        let sp = NSView()
        sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let saveCloseBtn = NSButton(title: "Save & Close", target: self, action: #selector(saveAndClose))
        saveCloseBtn.bezelStyle = .rounded
        saveCloseBtn.bezelColor = DesignTokens.nsAccent
        saveCloseBtn.keyEquivalent = "\r"
        bottomRow.addArrangedSubview(sp)
        bottomRow.addArrangedSubview(saveCloseBtn)
        stack.addArrangedSubview(bottomRow)
    }

    private func loadFieldsFromConfig() {
        driveFolderField.stringValue = syncManager.config.driveFolder
        clientIdField.stringValue = syncManager.config.clientId
        clientSecretField.stringValue = syncManager.config.clientSecret
        autoSyncCheck.state = syncManager.config.autoSync ? .on : .off
        syncPDFsCheck.state = syncManager.config.syncPDFs ? .on : .off
        if let idx = MacSyncMode.allCases.firstIndex(of: MacPreferences.shared.syncMode) {
            syncModePopup.selectItem(at: idx)
        }
        refreshStatusUI()
    }

    private func bindStatus() {
        syncManager.$statusText
            .combineLatest(syncManager.$syncProgressText, syncManager.$lastDiagnostic, syncManager.$lastError)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in
                self?.refreshStatusUI()
            }
            .store(in: &cancellables)
    }

    private func refreshStatusUI() {
        let connected = syncManager.config.isConnected
        statusLabel.stringValue = connected
            ? "Connected · \(syncManager.statusText) (Device: \(syncManager.config.deviceLabel))"
            : "Not Connected"
        statusLabel.textColor = connected ? .labelColor : .secondaryLabelColor
        switch syncManager.visualState {
        case .ok: statusDot.layer?.backgroundColor = DesignTokens.nsEmerald.cgColor
        case .syncing: statusDot.layer?.backgroundColor = DesignTokens.nsAccent.cgColor
        case .error: statusDot.layer?.backgroundColor = DesignTokens.nsCoralRed.cgColor
        case .disconnected: statusDot.layer?.backgroundColor = NSColor.systemGray.cgColor
        }

        var parts: [String] = []
        if let vName = vault.vaultURL?.lastPathComponent { parts.append("Vault: \(vName)") }
        parts.append("↑\(syncManager.formatBytes(syncManager.sessionBytesUp))  ↓\(syncManager.formatBytes(syncManager.sessionBytesDown))")
        if !syncManager.syncProgressText.isEmpty { parts.append(syncManager.syncProgressText) }
        else if !syncManager.lastDiagnostic.isEmpty { parts.append(syncManager.lastDiagnostic) }
        if !syncManager.lastError.isEmpty { parts.append("Error: \(syncManager.lastError)") }
        detailsLabel.stringValue = parts.joined(separator: "\n")

        testBtn.isEnabled = connected && syncManager.visualState != .syncing
        syncVaultBtn.isEnabled = connected && vault.vaultURL != nil && syncManager.visualState != .syncing
        purgeTrashBtn.isEnabled = connected && !syncManager.isTransferActive
        emptyTrashBtn.isEnabled = connected && !syncManager.isTransferActive
        disconnectBtn.isEnabled = connected
    }

    private func commitFieldsToConfig() {
        syncManager.config.driveFolder = driveFolderField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        syncManager.config.clientId = clientIdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        syncManager.config.clientSecret = clientSecretField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        syncManager.config.autoSync = (autoSyncCheck.state == .on)
        syncManager.config.syncPDFs = (syncPDFsCheck.state == .on)
        syncManager.saveConfig()
    }

    private func setFeedback(_ msg: String, isError: Bool) {
        feedbackLabel.stringValue = msg
        feedbackLabel.textColor = isError ? .systemRed : .systemGreen
    }

    @objc private func syncModeChanged() {
        let idx = max(0, min(MacSyncMode.allCases.count - 1, syncModePopup.indexOfSelectedItem))
        MacPreferences.shared.syncMode = MacSyncMode.allCases[idx]
    }

    @objc private func pasteAndConnectKey() {
        guard let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !clip.isEmpty else {
            setFeedback("Clipboard is empty. Copy a PENCIL-INK-DEVICE: key first.", isError: true)
            return
        }
        deviceKeyField.stringValue = clip
        applyKeyString(clip)
    }

    @objc private func applyManualKey() {
        let raw = deviceKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            setFeedback("Paste a PENCIL-INK-DEVICE: key first.", isError: true)
            return
        }
        applyKeyString(raw)
    }

    private func applyKeyString(_ raw: String) {
        let res = syncManager.applyDeviceKey(raw)
        setFeedback(res.message, isError: !res.ok)
        loadFieldsFromConfig()
        if res.ok {
            deviceKeyField.stringValue = ""
            if syncManager.config.isConnected {
                Task {
                    let check = await syncManager.verifyDriveConnection()
                    setFeedback(check.message, isError: !check.ok)
                    if check.ok && vault.vaultURL != nil {
                        let r = await syncManager.syncVault(vault: vault, force: true)
                        setFeedback("Connected! ↓\(r.downloadedPDFs) PDFs, ↑\(r.uploadedPDFs) uploaded, \(r.syncedBooks) notes synced.", isError: false)
                    }
                }
            }
        }
    }

    @objc private func copyDeviceKey() {
        commitFieldsToConfig()
        if let key = syncManager.encodeDeviceKey() {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(key, forType: .string)
            setFeedback("Device Key copied to clipboard!", isError: false)
        } else {
            setFeedback("Connect Google Drive or enter Client ID & Secret first.", isError: true)
        }
    }

    @objc private func testConnection() {
        commitFieldsToConfig()
        Task {
            let res = await syncManager.verifyDriveConnection()
            setFeedback(res.message, isError: !res.ok)
        }
    }

    @objc private func syncVaultNow() {
        commitFieldsToConfig()
        Task {
            let r = await syncManager.syncVault(vault: vault, force: true)
            if syncManager.lastError.isEmpty {
                setFeedback("Vault synced! ↓\(r.downloadedPDFs) PDFs, ↑\(r.uploadedPDFs) uploaded, \(r.syncedBooks) notes synced.", isError: false)
            } else {
                setFeedback(syncManager.lastError, isError: true)
            }
        }
    }

    @objc private func disconnectDrive() {
        syncManager.disconnect()
        loadFieldsFromConfig()
        setFeedback("Disconnected from Google Drive.", isError: false)
    }

    @objc private func purgeExpiredTrashAction() {
        Task {
            let res = await syncManager.purgeExpiredDriveTrash(force: true)
            setFeedback("Drive Trash checked: purged \(res.purged) expired (>120d), \(res.remaining) remaining in .PencilInk-Trash.", isError: false)
        }
    }

    @objc private func emptyTrashAction() {
        let alert = NSAlert()
        alert.messageText = "Empty .PencilInk-Trash on Google Drive?"
        alert.informativeText = "Permanently deletes all trashed PDFs, journals, and folders in .PencilInk-Trash immediately instead of waiting 120 days."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            Task {
                let n = await syncManager.emptyDriveTrashNow()
                setFeedback("Permanently deleted \(n) item\(n == 1 ? "" : "s") from .PencilInk-Trash.", isError: false)
            }
        }
    }

    @objc private func openGoogleSignIn() {
        commitFieldsToConfig()
        guard let auth = syncManager.beginOAuth() else {
            setFeedback("Enter your OAuth Client ID (or paste a Device Key) first.", isError: true)
            return
        }
        authVerifier = auth.verifier
        NSWorkspace.shared.open(auth.url)
        setFeedback("Browser opened. Approve access, then paste the 127.0.0.1 redirect URL and click Finish Sign-In.", isError: false)
    }

    @objc private func finishGoogleSignIn() {
        guard !authVerifier.isEmpty else {
            setFeedback("Click Open Google Sign-In first.", isError: true)
            return
        }
        let pasted = redirectField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty else {
            setFeedback("Paste the http://127.0.0.1:8765/?code=... URL first.", isError: true)
            return
        }
        finishOAuthBtn.isEnabled = false
        Task {
            do {
                try await syncManager.finishOAuth(pasted: pasted, verifier: authVerifier)
                authVerifier = ""
                redirectField.stringValue = ""
                loadFieldsFromConfig()
                setFeedback("Connected to Google Drive!", isError: false)
            } catch {
                setFeedback(error.localizedDescription, isError: true)
            }
            finishOAuthBtn.isEnabled = true
        }
    }

    @objc private func saveAndClose() {
        commitFieldsToConfig()
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        cancellables.removeAll()
        onWindowClosed?()
    }
}
