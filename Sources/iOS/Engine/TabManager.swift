import Foundation
import SwiftUI

struct OpenDocumentTab: Identifiable, Equatable {
    let id: String
    let url: URL
    let relativePath: String
    var title: String
    let isHobonichi: Bool
    let isStandaloneScoped: Bool
    let controllerBox: PDFNotebookRepresentable.ControllerBox
    let toolState: NotebookToolState

    static func == (lhs: OpenDocumentTab, rhs: OpenDocumentTab) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.relativePath == rhs.relativePath
    }
}

/// Isolated observable chrome visibility state for the top Tab Bar (prevents WorkspaceRootView rebuilds during scroll!).
@MainActor
final class TabBarChromeState: ObservableObject {
    @Published var isReaderChromeHidden: Bool = false
}

/// Manages multiple simultaneously open PDF & Journal tabs with instant zero-reload switching.
@MainActor
final class TabManager: ObservableObject {
    let chromeState = TabBarChromeState()
    @Published var tabs: [OpenDocumentTab] = []
    /// `nil` means the Library bookshelf is currently visible; otherwise the active tab's ID.
    @Published var activeTabID: String? = nil
    /// Secondary tab ID shown side-by-side in Split View on regular-width iPad layouts.
    @Published var splitSecondaryTabID: String? = nil
    /// Split ratio for the primary (left) pane, clamped to `0.28...0.72`.
    @Published var splitRatio: CGFloat = CGFloat(SplitViewMath.defaultRatio)

    private let maxTabs = 8
    private let savedTabsKey = "pencilink.native.opentabs.v1"
    private let savedActiveKey = "pencilink.native.activetab.v1"
    private var didRestoreSession = false

    var activeTab: OpenDocumentTab? {
        guard let aid = activeTabID else { return nil }
        return tabs.first(where: { $0.id == aid })
    }

    var splitSecondaryTab: OpenDocumentTab? {
        guard let sid = splitSecondaryTabID, sid != activeTabID else { return nil }
        return tabs.first(where: { $0.id == sid })
    }

    var isSplitViewOpen: Bool {
        activeTabID != nil && splitSecondaryTab != nil
    }

    func openInSplitView(tabID: String) {
        guard let target = tabs.first(where: { $0.id == tabID }) else { return }
        if activeTabID == nil {
            selectTab(target.id)
            return
        }
        guard target.id != activeTabID else { return }
        if let prevSec = splitSecondaryTabID, prevSec != target.id,
           let oldTab = tabs.first(where: { $0.id == prevSec }) {
            oldTab.controllerBox.vc?.setTabActive(false)
        }
        splitSecondaryTabID = target.id
        target.controllerBox.vc?.setTabActive(true)
        Haptics.selection()
    }

    func openDocumentInSplitView(
        url: URL,
        relativePath: String,
        title: String? = nil,
        isHobonichi: Bool = false,
        isStandaloneScoped: Bool = false,
        vault: VaultManager? = nil
    ) {
        let stdID = url.standardizedFileURL.resolvingSymlinksInPath().path
        if activeTabID == nil {
            openDocument(
                url: url,
                relativePath: relativePath,
                title: title,
                isHobonichi: isHobonichi,
                isStandaloneScoped: isStandaloneScoped,
                vault: vault
            )
            return
        }
        if stdID == activeTabID { return }
        vault?.recordRecentlyOpened(relativePath)
        if let existing = tabs.first(where: { $0.id == stdID }) {
            openInSplitView(tabID: existing.id)
            return
        }
        if tabs.count >= maxTabs,
           let victim = tabs.first(where: { $0.id != activeTabID && $0.id != splitSecondaryTabID }) {
            closeTab(victim.id, switchAfter: false)
        }
        let displayTitle = (title?.isEmpty == false)
            ? title!
            : url.deletingPathExtension().lastPathComponent
        let initialToolState = NotebookToolState()
        initialToolState.tool = AppSettings.shared.startInHandMode ? .hand : .pen
        let tab = OpenDocumentTab(
            id: stdID,
            url: url,
            relativePath: relativePath,
            title: displayTitle,
            isHobonichi: isHobonichi,
            isStandaloneScoped: isStandaloneScoped,
            controllerBox: PDFNotebookRepresentable.ControllerBox(),
            toolState: initialToolState
        )
        tabs.append(tab)
        openInSplitView(tabID: tab.id)
        persistOpenTabs()
    }

    func swapSplitPanes() {
        guard let aid = activeTabID, let sid = splitSecondaryTabID, aid != sid else { return }
        activeTabID = sid
        splitSecondaryTabID = aid
        Haptics.selection()
        persistOpenTabs()
    }

    func setSplitRatio(_ raw: CGFloat) {
        splitRatio = SplitViewMath.clampCGFloatRatio(raw)
    }

    func resetSplitRatio() {
        splitRatio = CGFloat(SplitViewMath.defaultRatio)
    }

    func closeSplitView() {
        guard let sid = splitSecondaryTabID else { return }
        if sid != activeTabID, let sec = tabs.first(where: { $0.id == sid }) {
            sec.controllerBox.vc?.setTabActive(false)
        }
        splitSecondaryTabID = nil
        Haptics.light()
    }

    func openDocument(
        url: URL,
        relativePath: String,
        title: String? = nil,
        isHobonichi: Bool = false,
        isStandaloneScoped: Bool = false,
        vault: VaultManager? = nil
    ) {
        let stdID = url.standardizedFileURL.resolvingSymlinksInPath().path
        vault?.recordRecentlyOpened(relativePath)

        // If already open in a tab, switch instantly!
        if let existing = tabs.first(where: { $0.id == stdID }) {
            selectTab(existing.id)
            return
        }

        // Enforce tab cap cleanly by saving and closing the oldest inactive tab
        if tabs.count >= maxTabs,
           let victim = tabs.first(where: { $0.id != activeTabID && $0.id != splitSecondaryTabID }) {
            closeTab(victim.id, switchAfter: false)
        }

        let displayTitle = (title?.isEmpty == false)
            ? title!
            : url.deletingPathExtension().lastPathComponent

        let initialToolState = NotebookToolState()
        initialToolState.tool = AppSettings.shared.startInHandMode ? .hand : .pen
        let tab = OpenDocumentTab(
            id: stdID,
            url: url,
            relativePath: relativePath,
            title: displayTitle,
            isHobonichi: isHobonichi,
            isStandaloneScoped: isStandaloneScoped,
            controllerBox: PDFNotebookRepresentable.ControllerBox(),
            toolState: initialToolState
        )

        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            tabs.append(tab)
        }
        selectTab(tab.id)
        persistOpenTabs()
    }

    func selectTab(_ id: String?) {
        let prevID = activeTabID
        if prevID == id { return }

        // Selecting the currently open secondary split pane swaps panes cleanly!
        if let id, id == splitSecondaryTabID, let prevID {
            activeTabID = id
            splitSecondaryTabID = prevID
            Haptics.selection()
            persistOpenTabs()
            return
        }

        if let prevID, prevID != splitSecondaryTabID, let prevTab = tabs.first(where: { $0.id == prevID }) {
            prevTab.controllerBox.vc?.setTabActive(false)
        }
        if id == nil {
            // Going to Library: hibernate BOTH primary and secondary split tabs to free 100% RAM!
            if let prevID, let prevTab = tabs.first(where: { $0.id == prevID }) {
                prevTab.controllerBox.vc?.setTabActive(false)
            }
            if let secID = splitSecondaryTabID, let secTab = tabs.first(where: { $0.id == secID }) {
                secTab.controllerBox.vc?.setTabActive(false)
            }
        }

        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            activeTabID = id
        }

        if let id, let nextTab = tabs.first(where: { $0.id == id }) {
            nextTab.controllerBox.vc?.setTabActive(true)
            if let secID = splitSecondaryTabID, secID != id, let secTab = tabs.first(where: { $0.id == secID }) {
                secTab.controllerBox.vc?.setTabActive(true)
            }
            let hide = nextTab.toolState.hud.isScrollChromeHidden
            if chromeState.isReaderChromeHidden != hide {
                chromeState.isReaderChromeHidden = hide
            }
        } else {
            if chromeState.isReaderChromeHidden {
                chromeState.isReaderChromeHidden = false
            }
        }
        Haptics.selection()
        persistOpenTabs()
    }

    func showLibrary() {
        selectTab(nil)
    }

    func closeTab(_ id: String, switchAfter: Bool = true, discardChanges: Bool = false) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closing = tabs[idx]
        if discardChanges {
            closing.controllerBox.vc?.cancelAllPendingIO()
            closing.controllerBox.vc?.setTabActive(false)
        } else {
            closing.controllerBox.vc?.commitActiveTextBox()
            closing.controllerBox.vc?.saveNow(flushDriveImmediately: true)
            closing.controllerBox.vc?.setTabActive(false)
        }
        if closing.isStandaloneScoped {
            closing.url.stopAccessingSecurityScopedResource()
        }

        let wasActive = (activeTabID == id)
        let wasSecondary = (splitSecondaryTabID == id)
        var nextID: String? = activeTabID
        if wasSecondary {
            splitSecondaryTabID = nil
        } else if wasActive {
            if let secID = splitSecondaryTabID, secID != id {
                // Closing primary while Split View is open promotes the remaining secondary pane cleanly!
                nextID = secID
                splitSecondaryTabID = nil
            } else if switchAfter {
                if tabs.count == 1 {
                    nextID = nil
                } else if idx > 0 {
                    nextID = tabs[idx - 1].id
                } else {
                    nextID = tabs[1].id
                }
            }
        }

        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            tabs.remove(at: idx)
            if switchAfter || wasActive {
                activeTabID = nextID
            }
        }

        if let nextID, let nextTab = tabs.first(where: { $0.id == nextID }) {
            nextTab.controllerBox.vc?.setTabActive(true)
        }
        Haptics.light()
        persistOpenTabs()
    }

    func closeAllTabs() {
        for tab in tabs {
            tab.controllerBox.vc?.commitActiveTextBox()
            tab.controllerBox.vc?.saveNow(flushDriveImmediately: true)
            tab.controllerBox.vc?.setTabActive(false)
            if tab.isStandaloneScoped {
                tab.url.stopAccessingSecurityScopedResource()
            }
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            tabs.removeAll()
            activeTabID = nil
            splitSecondaryTabID = nil
        }
        persistOpenTabs()
    }

    func handleDeletedDocument(relativePath: String) {
        if let tab = tabs.first(where: { $0.relativePath.lowercased() == relativePath.lowercased() }) {
            closeTab(tab.id, switchAfter: true, discardChanges: true)
        }
    }

    func handleDeletedFolder(relativeFolder: String) {
        let low = relativeFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let prefix = low + "/"
        let matching = tabs.filter {
            let rp = $0.relativePath.lowercased()
            return rp == low || rp.hasPrefix(prefix)
        }
        for tab in matching {
            closeTab(tab.id, switchAfter: true, discardChanges: true)
        }
    }

    /// Flushes any dirty strokes/text boxes on an open tab synchronously before renaming or moving its file on disk.
    func prepareForRename(relativePath: String) {
        let low = relativePath.lowercased()
        if let tab = tabs.first(where: { $0.relativePath.lowercased() == low }) {
            tab.controllerBox.vc?.saveSynchronouslyBeforeRename()
        }
    }

    func handleRenamedDocument(oldRelativePath: String, newURL: URL, newRelativePath: String, newTitle: String) {
        let low = oldRelativePath.lowercased()
        guard let idx = tabs.firstIndex(where: { $0.relativePath.lowercased() == low }) else { return }
        let oldTab = tabs[idx]
        let wasActive = (activeTabID == oldTab.id)
        let wasSecondary = (splitSecondaryTabID == oldTab.id)
        let isHobo = oldTab.isHobonichi
        let keepTool = oldTab.toolState.tool
        let keepPage = oldTab.toolState.currentPage

        // Detach old tab cleanly WITHOUT re-saving to the old moved URL!
        oldTab.controllerBox.vc?.cancelAllPendingIO()
        oldTab.controllerBox.vc?.setTabActive(false)
        if oldTab.isStandaloneScoped {
            oldTab.url.stopAccessingSecurityScopedResource()
        }
        tabs.remove(at: idx)

        let newPageKey = "pencilink.lastpage." + newURL.lastPathComponent
        if keepPage > 1 {
            UserDefaults.standard.set(keepPage, forKey: newPageKey)
        }

        let newState = NotebookToolState()
        newState.tool = keepTool
        let newTab = OpenDocumentTab(
            id: newURL.standardizedFileURL.resolvingSymlinksInPath().path,
            url: newURL,
            relativePath: newRelativePath,
            title: newTitle,
            isHobonichi: isHobo,
            isStandaloneScoped: false,
            controllerBox: PDFNotebookRepresentable.ControllerBox(),
            toolState: newState
        )
        tabs.insert(newTab, at: min(idx, tabs.count))
        if wasActive {
            selectTab(newTab.id)
        } else if wasSecondary {
            splitSecondaryTabID = newTab.id
        }
        persistOpenTabs()
    }

    func restoreSessionIfNeeded(from vault: VaultManager) {
        guard !didRestoreSession, AppSettings.shared.restoreTabsOnLaunch, !vault.pdfs.isEmpty else { return }
        didRestoreSession = true
        let savedPaths = UserDefaults.standard.stringArray(forKey: savedTabsKey) ?? []
        let savedActive = UserDefaults.standard.string(forKey: savedActiveKey)
        guard !savedPaths.isEmpty else { return }

        var restoredActiveID: String? = nil
        for rel in savedPaths.prefix(maxTabs) {
            guard let item = vault.pdfs.first(where: { $0.relativePath == rel }) else { continue }
            let stdID = item.url.standardizedFileURL.resolvingSymlinksInPath().path
            if tabs.contains(where: { $0.id == stdID }) { continue }
            let restoredState = NotebookToolState()
            restoredState.tool = AppSettings.shared.startInHandMode ? .hand : .pen
            let tab = OpenDocumentTab(
                id: stdID,
                url: item.url,
                relativePath: item.relativePath,
                title: item.name,
                isHobonichi: item.isHobonichi,
                isStandaloneScoped: false,
                controllerBox: PDFNotebookRepresentable.ControllerBox(),
                toolState: restoredState
            )
            tabs.append(tab)
            if savedActive == rel {
                restoredActiveID = stdID
            }
        }
        if let aid = restoredActiveID {
            activeTabID = aid
        }
    }

    private func isPersistableVaultTab(_ tab: OpenDocumentTab) -> Bool {
        if tab.isStandaloneScoped { return false }
        let tmpPath = FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        let tabPath = tab.url.standardizedFileURL.resolvingSymlinksInPath().path
        return !tabPath.hasPrefix(tmpPath)
    }

    private func persistOpenTabs() {
        let vaultPaths = tabs.filter { isPersistableVaultTab($0) }.map { $0.relativePath }
        UserDefaults.standard.set(vaultPaths, forKey: savedTabsKey)
        if let active = activeTab, isPersistableVaultTab(active) {
            UserDefaults.standard.set(active.relativePath, forKey: savedActiveKey)
        } else {
            UserDefaults.standard.removeObject(forKey: savedActiveKey)
        }
    }
}
