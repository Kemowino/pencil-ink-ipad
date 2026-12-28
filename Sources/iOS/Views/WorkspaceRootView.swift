import SwiftUI

struct WorkspaceRootView: View {
    let syncManagerRef: DriveSyncManager
    @EnvironmentObject var vault: VaultManager
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var incomingFiles: IncomingFileManager
    @EnvironmentObject var settings: AppSettings
    @State private var showCommandPalette = false
    @State private var showQuickCapture = false
    @State private var pendingPaletteTarget: CommandPaletteTarget? = nil
    @State private var pendingNewHoboAfterCapture = false
    @State private var showPaletteNewNotebook = false
    @State private var showPaletteNewHobonichi = false

    private var shouldShowTabBar: Bool {
        settings.showTabBar && !tabManager.tabs.isEmpty
    }

    private let tabBarHeight: CGFloat = 36

    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                if tabManager.activeTabID == nil {
                    LibraryView(syncManager: syncManagerRef, onQuickCapture: { showQuickCapture = true })
                        .padding(.top, shouldShowTabBar ? tabBarHeight : 0)
                        .zIndex(5)
                }

                ForEach(tabManager.tabs) { tab in
                    let isActive = (tabManager.activeTabID == tab.id)
                    NotebookScreen(
                        tab: tab,
                        isActive: isActive,
                        showHomeButtonInBar: !shouldShowTabBar,
                        topTabBarInset: shouldShowTabBar ? tabBarHeight : 0,
                        vault: vault,
                        syncManager: syncManagerRef,
                        tabManager: tabManager
                    )
                    .opacity(isActive ? 1 : 0)
                    .allowsHitTesting(isActive)
                    .zIndex(isActive ? 10 : 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if shouldShowTabBar {
                AutoHidingTopTabBarHost(
                    chromeState: tabManager.chromeState,
                    isShowingLibrary: tabManager.activeTabID == nil,
                    barHeight: tabBarHeight
                )
                .zIndex(50)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(
            Group {
                Button("") {
                    if let aid = tabManager.activeTabID {
                        tabManager.closeTab(aid)
                    }
                }
                .keyboardShortcut("w", modifiers: .command)

                Button("") {
                    showCommandPalette = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("") {
                    showQuickCapture = true
                }
                .keyboardShortcut("j", modifiers: [.command, .shift])

                Button("") {
                    jumpToTodayHobonichi()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            }
            .opacity(0)
            .allowsHitTesting(false)
        )
        .animation(.easeOut(duration: 0.18), value: shouldShowTabBar)
        .onChange(of: vault.pdfs) { _ in
            tabManager.restoreSessionIfNeeded(from: vault)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pencilInkOpenLinkedBook)) { note in
            guard let rel = note.userInfo?["relativePath"] as? String,
                  let pageNum = note.userInfo?["pageNumber"] as? Int,
                  let item = vault.pdfs.first(where: { $0.relativePath == rel }) else { return }
            UserDefaults.standard.set(pageNum, forKey: "pencilink.lastpage." + item.url.lastPathComponent)
            tabManager.openDocument(
                url: item.url,
                relativePath: item.relativePath,
                title: item.name,
                isHobonichi: item.isHobonichi,
                vault: vault
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                tabManager.activeTab?.controllerBox.vc?.jumpToPage(pageNum, animated: false)
            }
        }
        .onAppear {
            tabManager.restoreSessionIfNeeded(from: vault)
            syncManagerRef.onRemoteDeletedPath = { relPath, isFolder in
                if isFolder {
                    tabManager.handleDeletedFolder(relativeFolder: relPath)
                } else {
                    tabManager.handleDeletedDocument(relativePath: relPath)
                }
            }
            syncManagerRef.onNetworkRestored = {
                guard settings.syncMode == .smart else { return }
                if let active = tabManager.activeTab {
                    active.controllerBox.vc?.syncNowWithDrive(silent: true, forceFolderScan: false)
                } else if vault.vaultURL != nil {
                    Task { _ = await syncManagerRef.syncVault(vault: vault, force: false) }
                }
            }
        }
        .sheet(isPresented: $showCommandPalette, onDismiss: {
            guard let target = pendingPaletteTarget else { return }
            pendingPaletteTarget = nil
            handleCommandPaletteTarget(target)
        }) {
            CommandPaletteSheet(
                candidates: buildCommandPaletteCandidates(),
                maxPageCount: tabManager.activeTab?.toolState.totalPages
            ) { target in
                pendingPaletteTarget = target
            }
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .sheet(isPresented: $showQuickCapture, onDismiss: {
            if pendingNewHoboAfterCapture {
                pendingNewHoboAfterCapture = false
                showPaletteNewHobonichi = true
            }
        }) {
            QuickCaptureSheet(
                journals: vault.pdfs.filter { $0.isHobonichi },
                preferredRelativePath: tabManager.activeTab?.isHobonichi == true ? tabManager.activeTab?.relativePath : nil,
                onCapture: { text, target in
                    handleQuickCapture(text: text, target: target)
                },
                onCreateJournal: {
                    pendingNewHoboAfterCapture = true
                }
            )
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .sheet(isPresented: $showPaletteNewNotebook) {
            NewNotebookSheet(vault: vault, targetFolder: "") { url, rel in
                syncManagerRef.uploadNewBookToDrive(pdfURL: url, relativePath: rel)
                tabManager.openDocument(url: url, relativePath: rel, isHobonichi: false, vault: vault)
            }
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .sheet(isPresented: $showPaletteNewHobonichi) {
            NewHobonichiSheet(vault: vault, targetFolder: "Journals") { url, rel in
                syncManagerRef.uploadNewBookToDrive(pdfURL: url, relativePath: rel)
                tabManager.openDocument(url: url, relativePath: rel, isHobonichi: true, vault: vault)
            }
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .sheet(item: $incomingFiles.pendingFile, onDismiss: {
            incomingFiles.handleSheetDismissed()
        }) { incoming in
            IncomingImportSheet(incoming: incoming)
                .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .alert("Could Not Open File", isPresented: Binding(
            get: { incomingFiles.stagingError != nil },
            set: { if !$0 { incomingFiles.stagingError = nil } }
        )) {
            Button("OK", role: .cancel) { incomingFiles.stagingError = nil }
        } message: {
            Text(incomingFiles.stagingError ?? "")
        }
    }

    private func buildCommandPaletteCandidates() -> [CommandPaletteCandidate] {
        var candidates: [CommandPaletteCandidate] = []
        candidates.reserveCapacity(tabManager.tabs.count + vault.pdfs.count + 16)

        for tab in tabManager.tabs {
            candidates.append(CommandPaletteCandidate(
                id: "tab:\(tab.id)",
                title: tab.title,
                subtitle: tab.id == tabManager.activeTabID ? "Active Tab" : (tab.relativePath.isEmpty ? "Open Tab" : tab.relativePath),
                iconName: tab.isHobonichi ? "calendar" : "doc.text",
                target: .openTab(tab.id),
                category: .tab,
                keywords: tab.relativePath,
                baseBoost: tab.id == tabManager.activeTabID ? 20 : 10
            ))
        }

        candidates.append(contentsOf: CommandPaletteEngine.defaultActions(
            hasOpenDocument: tabManager.activeTab != nil,
            isPadPlatform: true
        ))

        if let activeVC = tabManager.activeTab?.controllerBox.vc {
            candidates.append(contentsOf: CommandPaletteEngine.noteCandidates(from: activeVC.namedNoteEntriesForPalette()))
        }

        for pdf in vault.pdfs {
            candidates.append(CommandPaletteCandidate(
                id: "book:\(pdf.relativePath)",
                title: pdf.name,
                subtitle: pdf.relativeFolder.isEmpty ? "Vault Root" : pdf.relativeFolder,
                iconName: pdf.isHobonichi ? "book.closed.fill" : "doc.richtext",
                target: .openBook(relativePath: pdf.relativePath),
                category: .book,
                keywords: pdf.relativePath
            ))
        }

        return candidates
    }

    private func handleCommandPaletteTarget(_ target: CommandPaletteTarget) {
        switch target {
        case .goToPage(let page):
            tabManager.activeTab?.controllerBox.vc?.jumpToPage(page, animated: true)
        case .openTab(let tabID):
            tabManager.selectTab(tabID)
        case .openBook(let relPath):
            if let item = vault.pdfs.first(where: { $0.relativePath == relPath }) {
                tabManager.openDocument(
                    url: item.url,
                    relativePath: item.relativePath,
                    title: item.name,
                    isHobonichi: item.isHobonichi,
                    vault: vault
                )
            }
        case .newRuledNotebook:
            showPaletteNewNotebook = true
        case .newHobonichiJournal:
            showPaletteNewHobonichi = true
        case .toggleBookmark:
            tabManager.activeTab?.controllerBox.vc?.toggleBookmarkForCurrentPage()
        case .fitToWidth:
            tabManager.activeTab?.controllerBox.vc?.resetZoom()
        case .switchTool(let toolKey):
            guard let vc = tabManager.activeTab?.controllerBox.vc else { return }
            switch toolKey {
            case "read": vc.selectToolFromShortcut(.hand)
            case "pen": vc.selectToolFromShortcut(.pen)
            case "highlight": vc.selectToolFromShortcut(.highlighter)
            case "eraser": vc.selectToolFromShortcut(.eraser)
            case "text": vc.selectToolFromShortcut(.text)
            case "laser": vc.selectToolFromShortcut(.laser)
            case "tape": vc.selectToolFromShortcut(.tape)
            default: break
            }
        case .syncNow:
            if let active = tabManager.activeTab {
                active.controllerBox.vc?.syncNowWithDrive(silent: false, forceFolderScan: true)
            } else if vault.vaultURL != nil {
                Task { _ = await syncManagerRef.syncVault(vault: vault, force: true) }
            }
        case .quickCapture:
            showQuickCapture = true
        case .toggleExtendedMargin:
            tabManager.activeTab?.controllerBox.vc?.toggleExtendedMarginOnCurrentPage()
        case .revealAllTape:
            tabManager.activeTab?.controllerBox.vc?.revealAllTapeOnCurrentPage()
        case .coverAllTape:
            tabManager.activeTab?.controllerBox.vc?.coverAllTapeOnCurrentPage()
        case .togglePinPage:
            tabManager.activeTab?.controllerBox.vc?.togglePinForCurrentPage()
        case .manageLayers:
            tabManager.activeTab?.controllerBox.vc?.presentQuickLayersAlert()
        case .pasteImage:
            tabManager.activeTab?.controllerBox.vc?.pasteImageFromClipboard()
        case .addPageLink:
            tabManager.activeTab?.controllerBox.vc?.promptAddDeepLink()
        case .pinExcerptCard:
            tabManager.activeTab?.controllerBox.vc?.pinExcerptFromCurrentPage()
        case .jumpBack:
            _ = tabManager.activeTab?.controllerBox.vc?.jumpBackIfPossible()
        case .openPageOverview:
            break
        }
    }

    private func jumpToTodayHobonichi() {
        if let active = tabManager.activeTab, active.isHobonichi {
            active.controllerBox.vc?.jumpToHoboCurrentWeek()
            return
        }
        if let openHobo = tabManager.tabs.first(where: { $0.isHobonichi }) {
            tabManager.selectTab(openHobo.id)
            openHobo.controllerBox.vc?.jumpToHoboCurrentWeek()
            return
        }
        if let firstHobo = vault.pdfs.first(where: { $0.isHobonichi }) {
            tabManager.openDocument(
                url: firstHobo.url,
                relativePath: firstHobo.relativePath,
                title: firstHobo.name,
                isHobonichi: true,
                vault: vault
            )
        }
    }

    private func handleQuickCapture(text: String, target: PDFItem) {
        if let openTab = tabManager.tabs.first(where: { $0.relativePath == target.relativePath }),
           let vc = openTab.controllerBox.vc {
            vc.appendQuickCaptureInMemory(text)
            return
        }
        let targetURL = target.url
        let rel = target.relativePath
        let syncRef = syncManagerRef
        DispatchQueue.global(qos: .utility).async {
            var doc = InkDocument.load(for: targetURL)
            if doc.name.isEmpty { doc.name = rel }
            _ = HobonichiEngine.appendQuickCapture(text, into: &doc)
            try? doc.save(for: targetURL)
            let savedSnapshot = doc
            Task { @MainActor in
                syncRef.scheduleBookSync(
                    pdfURL: targetURL,
                    relativePath: rel,
                    delaySeconds: 0.4,
                    localDocProvider: { savedSnapshot },
                    onMerged: { merged in
                        DispatchQueue.global(qos: .utility).async {
                            var m = merged
                            m.name = rel
                            try? m.save(for: targetURL)
                        }
                    }
                )
            }
        }
    }
}

/// Authentic Goodnotes 6 curved folder-tab shape:
/// Rounded top corners + concave outward bottom flares merging seamlessly into Row 1.
private struct GoodnotesFolderTabShape: Shape {
    var topRadius: CGFloat = 10
    var flare: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(topRadius, (w - flare * 2) * 0.5, h * 0.5)
        let f = min(flare, w * 0.25, h * 0.5)

        var p = Path()
        p.move(to: CGPoint(x: 0, y: h))
        p.addQuadCurve(to: CGPoint(x: f, y: h - f), control: CGPoint(x: f, y: h))
        p.addLine(to: CGPoint(x: f, y: r))
        p.addQuadCurve(to: CGPoint(x: f + r, y: 0), control: CGPoint(x: f, y: 0))
        p.addLine(to: CGPoint(x: w - f - r, y: 0))
        p.addQuadCurve(to: CGPoint(x: w - f, y: r), control: CGPoint(x: w - f, y: 0))
        p.addLine(to: CGPoint(x: w - f, y: h - f))
        p.addQuadCurve(to: CGPoint(x: w, y: h), control: CGPoint(x: w - f, y: h))
        p.closeSubpath()
        return p
    }
}


/// Isolated observer for top tab bar auto-hide so sliding the tab bar offscreen triggers ZERO `WorkspaceRootView` rebuilds!
private struct AutoHidingTopTabBarHost: View {
    @ObservedObject var chromeState: TabBarChromeState
    let isShowingLibrary: Bool
    let barHeight: CGFloat

    var body: some View {
        let hidden = !isShowingLibrary && chromeState.isReaderChromeHidden
        GoodnotesTabBar()
            .offset(y: hidden ? -(barHeight + 4) : 0)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .animation(.easeOut(duration: 0.22), value: hidden)
    }
}

private struct GoodnotesTabBar: View {
    @EnvironmentObject var tabManager: TabManager
    @Environment(\.colorScheme) private var colorScheme

    private let barHeight: CGFloat = 36
    private let houseIconSize: CGFloat = 15
    private let houseFrameW: CGFloat = 34
    private let houseFrameH: CGFloat = 28
    private let plusIconSize: CGFloat = 13.5
    private let plusFrameW: CGFloat = 32
    private let plusFrameH: CGFloat = 28

    private var trackBg: Color { DesignTokens.tabTrack(colorScheme) }
    private var activeTabFill: Color { DesignTokens.chromePrimary(colorScheme) }
    private var bottomHairline: Color { DesignTokens.hairline(colorScheme) }

    private var inactiveDivider: Color {
        colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.13)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            trackBg

            Rectangle()
                .fill(bottomHairline)
                .frame(height: 0.5)

            HStack(alignment: .bottom, spacing: 0) {
                Button {
                    tabManager.showLibrary()
                } label: {
                    Image(systemName: tabManager.activeTabID == nil ? "house.fill" : "house")
                        .font(.system(size: houseIconSize, weight: .medium))
                        .foregroundColor(
                            tabManager.activeTabID == nil
                                ? Color.accentColor
                                : (colorScheme == .dark ? Color.white.opacity(0.78) : Color.black.opacity(0.68))
                        )
                        .frame(width: houseFrameW, height: houseFrameH)
                        .background(
                            Circle()
                                .fill(tabManager.activeTabID == nil ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .padding(.bottom, 5)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .bottom, spacing: -6) {
                            ForEach(Array(tabManager.tabs.enumerated()), id: \.element.id) { idx, tab in
                                let isActive = (tabManager.activeTabID == tab.id)
                                let nextIsActive = (idx + 1 < tabManager.tabs.count) && (tabManager.activeTabID == tabManager.tabs[idx + 1].id)
                                let showTrailingDivider = !isActive && !nextIsActive && (idx < tabManager.tabs.count - 1)

                                GoodnotesCurvedTab(
                                    tab: tab,
                                    isActive: isActive,
                                    activeFill: activeTabFill,
                                    showTrailingDivider: showTrailingDivider,
                                    dividerColor: inactiveDivider,
                                    onSelect: { tabManager.selectTab(tab.id) },
                                    onClose: { tabManager.closeTab(tab.id) }
                                )
                                .zIndex(isActive ? 20 : Double(idx))
                                .id(tab.id)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .onChange(of: tabManager.activeTabID) { newID in
                        if let id = newID {
                            withAnimation(.easeOut(duration: 0.18)) {
                                proxy.scrollTo(id, anchor: .center)
                            }
                        }
                    }
                }

                Button {
                    tabManager.showLibrary()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: plusIconSize, weight: .medium))
                        .foregroundColor(colorScheme == .dark ? Color.white.opacity(0.72) : Color.black.opacity(0.62))
                        .frame(width: plusFrameW, height: plusFrameH)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 10)
                .padding(.bottom, 5)
            }
        }
        .frame(height: barHeight)
    }
}

private struct GoodnotesCurvedTab: View {
    let tab: OpenDocumentTab
    let isActive: Bool
    let activeFill: Color
    let showTrailingDivider: Bool
    let dividerColor: Color
    let onSelect: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private let tabHeight: CGFloat = 32
    private let titleFontSize: CGFloat = 12.5
    private let calIconSize: CGFloat = 10.5
    private let minTitleW: CGFloat = 74
    private let maxTitleW: CGFloat = 168
    private let closeIconSize: CGFloat = 9
    private let closeFrame: CGFloat = 18
    private let topRadius: CGFloat = 10
    private let flare: CGFloat = 8
    private let padLead: CGFloat = 18
    private let padTrail: CGFloat = 14
    private let divHeight: CGFloat = 14

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 8) {
                Button(action: onSelect) {
                    HStack(spacing: 6) {
                        if tab.isHobonichi {
                            Image(systemName: "calendar")
                                .font(.system(size: calIconSize, weight: .semibold))
                                .foregroundColor(isActive ? .orange : .secondary.opacity(0.8))
                        }
                        Text(tab.title)
                            .font(.system(size: titleFontSize, weight: isActive ? .semibold : .regular))
                            .foregroundColor(isActive ? .primary : .secondary)
                            .lineLimit(1)
                            .frame(minWidth: minTitleW, maxWidth: maxTitleW, alignment: .center)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: closeIconSize, weight: .bold))
                        .foregroundColor(isActive ? .secondary : .secondary.opacity(0.6))
                        .frame(width: closeFrame, height: closeFrame)
                        .background(
                            Circle()
                                .fill(isActive ? Color.primary.opacity(0.09) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, padLead)
            .padding(.trailing, padTrail)
            .frame(height: tabHeight)
            .background {
                if isActive {
                    ZStack(alignment: .top) {
                        GoodnotesFolderTabShape(topRadius: topRadius, flare: flare)
                            .fill(activeFill)
                        Capsule()
                            .fill(DesignTokens.accent(colorScheme))
                            .frame(width: 34, height: 2.2)
                            .padding(.top, 2)
                    }
                }
            }

            if showTrailingDivider {
                Rectangle()
                    .fill(dividerColor)
                    .frame(width: 1, height: divHeight)
                    .padding(.trailing, 3)
            }
        }
    }
}
