import SwiftUI
import UniformTypeIdentifiers

private enum ActivePickerMode {
    case folder
    case openSinglePDF
    case importPDFCopy
}

private enum LibrarySection: String, CaseIterable {
    case documents = "Documents"
    case journals = "Journals"
}

private enum LibrarySort: String, CaseIterable, Identifiable {
    case modified = "Date"
    case name = "Name"
    case annotated = "Annotated"

    var id: String { rawValue }
}

private enum LibraryDisplayMode: String {
    case grid
    case list
}

private enum LibraryQuickFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case favorites = "Favorites"
    case annotated = "Annotated"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .all: return "tray.full"
        case .favorites: return "star.fill"
        case .annotated: return "highlighter"
        }
    }
}

private struct BreadcrumbItem: Identifiable {
    let name: String
    let path: String
    var id: String { path }
}

private struct DriveRefreshTokenObserver: View {
    @ObservedObject var syncManager: DriveSyncManager
    let vault: VaultManager

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: syncManager.config.refreshToken) { newToken in
                if !newToken.isEmpty {
                    Task { _ = await syncManager.syncVault(vault: vault, force: true) }
                }
            }
    }
}

private struct DeleteFolderAlertMessage: View {
    @ObservedObject var syncManager: DriveSyncManager
    let folderName: String
    let countDesc: String

    var body: some View {
        Text(syncManager.config.isConnected
             ? "Removes \"\(folderName)\"\(countDesc) locally and moves it to .PencilInk-Trash on Google Drive (auto-deleted after 120 days)."
             : "Removes \"\(folderName)\"\(countDesc) from your vault.")
    }
}

struct LibraryView: View {
    let syncManager: DriveSyncManager
    var onQuickCapture: (() -> Void)? = nil
    @EnvironmentObject var vault: VaultManager
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var activeSection: LibrarySection = .documents
    @State private var sortOption: LibrarySort = .modified
    @State private var displayMode: LibraryDisplayMode = .grid
    @State private var quickFilter: LibraryQuickFilter = .all
    @State private var currentFolder: String = ""
    @State private var folderBackStack: [String] = []
    @State private var folderForwardStack: [String] = []
    @State private var searchText: String = ""

    @State private var showImporter = false
    @State private var pickerMode: ActivePickerMode = .folder
    @State private var showSyncSettings = false
    @State private var showAppSettings = false
    @State private var showNewNotebook = false
    @State private var showNewHobonichi = false
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var renamingItem: PDFItem? = nil
    @State private var renameText = ""
    @State private var deletingFolder: FolderItem? = nil
    @State private var movingItem: PDFItem? = nil

    private var allowedTypes: [UTType] {
        pickerMode == .folder ? [.folder] : [.pdf]
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var visibleFolders: [FolderItem] {
        guard activeSection == .documents else { return [] }
        if quickFilter != .all { return [] }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            return vault.allFolders.filter { $0.name.lowercased().contains(q) }
        }
        return vault.allFolders.filter { folder in
            let parent = (folder.relativePath as NSString).deletingLastPathComponent
            let normParent = (parent == "." || parent == "/") ? "" : parent
            if currentFolder.isEmpty && folder.relativePath == "Journals" { return false }
            return normParent == currentFolder
        }
    }

    private var visiblePDFs: [PDFItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [PDFItem]
        if activeSection == .journals {
            let journals = vault.pdfs.filter { $0.isHobonichi }
            if q.isEmpty {
                filtered = journals
            } else {
                filtered = journals.filter { $0.name.lowercased().contains(q) }
            }
        } else if !q.isEmpty {
            filtered = vault.pdfs.filter {
                $0.name.lowercased().contains(q) || $0.relativeFolder.lowercased().contains(q)
            }
        } else if quickFilter == .favorites {
            filtered = vault.pdfs.filter { vault.isFavorite($0.relativePath) }
        } else if quickFilter == .annotated {
            filtered = vault.pdfs.filter { $0.hasInk }
        } else {
            filtered = vault.pdfs.filter { item in
                let folder = (item.relativeFolder == "." || item.relativeFolder == "/") ? "" : item.relativeFolder
                if currentFolder.isEmpty && item.isHobonichi { return false }
                return folder == currentFolder
            }
        }

        switch sortOption {
        case .modified:
            return filtered.sorted { $0.modifiedAt > $1.modifiedAt }
        case .name:
            return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .annotated:
            return filtered.sorted {
                if $0.hasInk != $1.hasInk { return $0.hasInk && !$1.hasInk }
                return $0.modifiedAt > $1.modifiedAt
            }
        }
    }

    private var breadcrumbParts: [BreadcrumbItem] {
        if currentFolder.isEmpty { return [] }
        let parts = currentFolder.split(separator: "/").map(String.init)
        var acc = ""
        return parts.map { seg in
            acc = acc.isEmpty ? seg : "\(acc)/\(seg)"
            return BreadcrumbItem(name: seg, path: acc)
        }
    }

    private var pageBackground: Color { DesignTokens.canvasBackdrop(colorScheme) }

    private var isCompactLayout: Bool { horizontalSizeClass == .compact }

    private var libraryMetrics: DesignTokens.AdaptiveMetrics {
        isCompactLayout ? .compact : .regular
    }

    private var gridColumns: [GridItem] {
        let m = libraryMetrics
        return [GridItem(.adaptive(minimum: m.gridMinWidth, maximum: m.gridMaxWidth), spacing: m.gridSpacing, alignment: .top)]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                pageBackground.ignoresSafeArea()

                VStack(spacing: 0) {
                    if !vault.statusMessage.isEmpty {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "info.circle.fill").foregroundColor(.orange)
                            Text(vault.statusMessage).font(.caption)
                            Spacer()
                            Button { vault.statusMessage = "" } label: {
                                Image(systemName: "xmark").font(.caption.bold()).foregroundColor(.secondary)
                            }
                        }
                        .padding(12)
                        .background(Color.orange.opacity(0.14))
                    }

                    InlineSyncProgressStrip(syncManager: syncManager, compact: false)

                    if vault.vaultURL == nil {
                        emptyVaultView
                    } else {
                        // Clean Goodnotes Sub-Header: Documents | Journals switcher + Sort & View Toggle
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Picker("Section", selection: Binding(
                                    get: { activeSection },
                                    set: { next in
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                            activeSection = next
                                        }
                                        Haptics.selection()
                                    }
                                )) {
                                    ForEach(LibrarySection.allCases, id: \.self) { sec in
                                        Text(sec.rawValue).tag(sec)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 240)

                                Spacer()

                                Menu {
                                    ForEach(LibrarySort.allCases) { opt in
                                        Button {
                                            sortOption = opt
                                            Haptics.selection()
                                        } label: {
                                            if sortOption == opt {
                                                Label("Sort by \(opt.rawValue)", systemImage: "checkmark")
                                            } else {
                                                Text("Sort by \(opt.rawValue)")
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(sortOption.rawValue)
                                            .font(.system(size: 13, weight: .medium))
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(DesignTokens.controlFill(colorScheme))
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(DesignTokens.hairline(colorScheme), lineWidth: 0.75)
                                    )
                                }

                                Button {
                                    withAnimation(.easeOut(duration: DesignTokens.motionQuick)) {
                                        displayMode = (displayMode == .grid) ? .list : .grid
                                    }
                                    Haptics.selection()
                                } label: {
                                    Image(systemName: displayMode == .grid ? DesignIcons.listView : DesignIcons.gridView)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundColor(.secondary)
                                        .frame(width: libraryMetrics.minHitTarget, height: libraryMetrics.minHitTarget)
                                        .background(DesignTokens.controlFill(colorScheme))
                                        .clipShape(Circle())
                                        .overlay(
                                            Circle().stroke(DesignTokens.hairline(colorScheme), lineWidth: 0.75)
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            if activeSection == .documents && currentFolder.isEmpty && !isSearching {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 7) {
                                        ForEach(LibraryQuickFilter.allCases) { f in
                                            let isSel = (quickFilter == f)
                                            Button {
                                                withAnimation(.easeOut(duration: DesignTokens.motionQuick)) {
                                                    quickFilter = f
                                                }
                                                Haptics.selection()
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: f.icon)
                                                        .font(.system(size: 10.5, weight: .semibold))
                                                    Text(f.rawValue)
                                                        .font(.system(size: libraryMetrics.pillLabelSize, weight: isSel ? .semibold : .medium))
                                                }
                                                .foregroundColor(isSel ? .white : .secondary)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(
                                                    Capsule().fill(
                                                        isSel
                                                            ? DesignTokens.accent(colorScheme)
                                                            : DesignTokens.controlFill(colorScheme)
                                                    )
                                                )
                                                .overlay(
                                                    Capsule().stroke(
                                                        isSel ? Color.clear : DesignTokens.hairline(colorScheme),
                                                        lineWidth: 0.75
                                                    )
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.vertical, 1)
                                }
                            }

                            if activeSection == .documents && !currentFolder.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        Button {
                                            navigateToFolder("")
                                            Haptics.selection()
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "chevron.left")
                                                    .font(.system(size: 12, weight: .semibold))
                                                Text("Documents")
                                            }
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.accentColor)
                                        }
                                        .buttonStyle(.plain)

                                        ForEach(breadcrumbParts) { crumb in
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundColor(.secondary.opacity(0.7))
                                            Button(crumb.name) {
                                                navigateToFolder(crumb.path)
                                                Haptics.selection()
                                            }
                                            .buttonStyle(.plain)
                                            .font(.system(size: 14, weight: crumb.path == currentFolder ? .semibold : .regular))
                                            .foregroundColor(crumb.path == currentFolder ? .primary : .accentColor)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, libraryMetrics.horizontalPadding)
                        .padding(.top, 4)
                        .padding(.bottom, 10)

                        // Smooth animated transition between Documents and Journals
                        ZStack {
                            if activeSection == .documents {
                                Group {
                                    if displayMode == .grid {
                                        goodnotesGridView
                                    } else {
                                        goodnotesListView
                                    }
                                }
                                .transition(.asymmetric(
                                    insertion: .move(edge: .leading).combined(with: .opacity),
                                    removal: .opacity
                                ))
                            } else {
                                Group {
                                    if displayMode == .grid {
                                        goodnotesGridView
                                    } else {
                                        goodnotesListView
                                    }
                                }
                                .transition(.asymmetric(
                                    insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .opacity
                                ))
                            }
                        }
                        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: activeSection)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 28, coordinateSpace: .local)
                                .onEnded { value in
                                    let dx = value.translation.width
                                    let dy = value.translation.height
                                    // Strict horizontal dominance guard so vertical scrolling is never affected
                                    guard abs(dx) > 64, abs(dx) > abs(dy) * 1.65 else { return }
                                    if dx > 0 {
                                        handleLibrarySwipeBack()
                                    } else {
                                        handleLibrarySwipeForward()
                                    }
                                }
                        )
                    }
                }
            }
            .navigationTitle(navigationHeaderTitle)
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: activeSection == .journals ? "Search journals" : "Search documents & folders")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let onQuickCapture = onQuickCapture {
                        Button(action: onQuickCapture) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 16.5, weight: .regular))
                                .foregroundColor(.primary.opacity(0.82))
                        }
                        .accessibilityLabel("Quick Daily Capture")
                    }

                    SyncStatusDotButton(syncManager: syncManager) {
                        showSyncSettings = true
                    }

                    Button {
                        showAppSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundColor(.primary.opacity(0.82))
                    }
                }
            }
        }
        .background(
            Group {
                Button("") { handleLibrarySwipeBack() }
                    .keyboardShortcut("[", modifiers: .command)
                Button("") { handleLibrarySwipeForward() }
                    .keyboardShortcut("]", modifiers: .command)
            }
            .opacity(0)
            .allowsHitTesting(false)
        )
        .sheet(isPresented: $showSyncSettings) {
            DriveSyncSettingsSheet(syncManager: syncManager, vault: vault)
                .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .sheet(isPresented: $showAppSettings) {
            SettingsSheet(onChooseVaultFolder: {
                pickerMode = .folder
                showImporter = true
            })
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .onAppear {
            triggerSmartVaultSyncIfReady()
        }
        .onChange(of: vault.vaultURL) { _ in
            triggerSmartVaultSyncIfReady()
        }
        .background(
            DriveRefreshTokenObserver(syncManager: syncManager, vault: vault)
                .allowsHitTesting(false)
        )
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            triggerSmartVaultSyncIfReady()
        }
        .sheet(isPresented: $showNewNotebook) {
            NewNotebookSheet(vault: vault, targetFolder: currentFolder) { url, rel in
                syncManager.uploadNewBookToDrive(pdfURL: url, relativePath: rel)
                tabManager.openDocument(url: url, relativePath: rel, isHobonichi: false, vault: vault)
            }
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .sheet(isPresented: $showNewHobonichi) {
            NewHobonichiSheet(vault: vault, targetFolder: activeSection == .journals ? "Journals" : currentFolder) { url, rel in
                syncManager.uploadNewBookToDrive(pdfURL: url, relativePath: rel)
                tabManager.openDocument(url: url, relativePath: rel, isHobonichi: true, vault: vault)
            }
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .sheet(item: $movingItem) { item in
            MoveDocumentSheet(item: item) { targetFolder in
                movePDFAndSync(item, toFolder: targetFolder)
            }
            .preferredColorScheme(settings.appTheme.preferredColorScheme)
        }
        .alert("New Folder", isPresented: $showNewFolderAlert) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                try? vault.createFolder(name: newFolderName, inFolder: currentFolder)
                newFolderName = ""
                if syncManager.config.isConnected && syncManager.config.autoSync {
                    Task { _ = await syncManager.syncVault(vault: vault, force: true) }
                }
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        }
        .alert("Rename Document", isPresented: Binding(
            get: { renamingItem != nil },
            set: { if !$0 { renamingItem = nil } }
        )) {
            TextField("New title", text: $renameText)
            Button("Rename") {
                if let item = renamingItem {
                    tabManager.prepareForRename(relativePath: item.relativePath)
                    do {
                        if let renamed = try vault.renamePDF(item, newTitle: renameText) {
                            tabManager.handleRenamedDocument(
                                oldRelativePath: item.relativePath,
                                newURL: renamed.url,
                                newRelativePath: renamed.relPath,
                                newTitle: renamed.title
                            )
                            let oldRel = item.relativePath
                            let newRel = renamed.relPath
                            Task {
                                await syncManager.renameBookOnDrive(oldRelativePath: oldRel, newRelativePath: newRel)
                            }
                        }
                    } catch {
                        vault.statusMessage = error.localizedDescription
                    }
                }
                renamingItem = nil
            }
            Button("Cancel", role: .cancel) { renamingItem = nil }
        }
        .alert("Move Folder to Trash?", isPresented: Binding(
            get: { deletingFolder != nil },
            set: { if !$0 { deletingFolder = nil } }
        )) {
            Button("Move to Trash", role: .destructive) {
                if let folder = deletingFolder {
                    deleteFolderAndSyncTrash(folder)
                }
                deletingFolder = nil
            }
            Button("Cancel", role: .cancel) { deletingFolder = nil }
        } message: {
            if let folder = deletingFolder {
                let countDesc = folder.pdfCount > 0 ? " (including \(folder.pdfCount) document\(folder.pdfCount == 1 ? "" : "s"))" : ""
                DeleteFolderAlertMessage(syncManager: syncManager, folderName: folder.name, countDesc: countDesc)
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: allowedTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                DispatchQueue.main.async {
                    switch pickerMode {
                    case .folder:
                        currentFolder = ""
                        folderBackStack.removeAll()
                        folderForwardStack.removeAll()
                        vault.setVaultFolder(url)
                    case .openSinglePDF:
                        let scoped = url.startAccessingSecurityScopedResource()
                        let rel = vault.relativePath(for: url)
                        tabManager.openDocument(
                            url: url,
                            relativePath: rel,
                            isHobonichi: false,
                            isStandaloneScoped: scoped,
                            vault: vault
                        )
                    case .importPDFCopy:
                        if let imported = try? vault.importPDFCopy(from: url, intoFolder: currentFolder) {
                            syncManager.uploadNewBookToDrive(pdfURL: imported.url, relativePath: imported.relPath)
                            tabManager.openDocument(
                                url: imported.url,
                                relativePath: imported.relPath,
                                isHobonichi: false,
                                vault: vault
                            )
                        }
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    vault.statusMessage = "File picker error: \(error.localizedDescription)"
                }
            }
        }
    }

    private func navigateToFolder(_ path: String) {
        let norm = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard norm != currentFolder else { return }
        folderBackStack.append(currentFolder)
        folderForwardStack.removeAll()
        withAnimation(.easeOut(duration: 0.18)) {
            currentFolder = norm
        }
    }

    private func handleLibrarySwipeBack() {
        if activeSection == .journals {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                activeSection = .documents
            }
            Haptics.selection()
            return
        }
        if let prev = folderBackStack.popLast() {
            folderForwardStack.append(currentFolder)
            withAnimation(.easeOut(duration: 0.18)) {
                currentFolder = prev
            }
            Haptics.selection()
        } else if !currentFolder.isEmpty {
            folderForwardStack.append(currentFolder)
            let parent = (currentFolder as NSString).deletingLastPathComponent
            let normParent = (parent == "." || parent == "/") ? "" : parent
            withAnimation(.easeOut(duration: 0.18)) {
                currentFolder = normParent
            }
            Haptics.selection()
        }
    }

    private func handleLibrarySwipeForward() {
        if activeSection == .documents {
            if let next = folderForwardStack.popLast() {
                folderBackStack.append(currentFolder)
                withAnimation(.easeOut(duration: 0.18)) {
                    currentFolder = next
                }
                Haptics.selection()
                return
            }
            if currentFolder.isEmpty && !isSearching {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    activeSection = .journals
                }
                Haptics.selection()
            }
        }
    }

    private var navigationHeaderTitle: String {
        if activeSection == .journals {
            return "Journals"
        }
        return currentFolder.isEmpty ? "Documents" : (currentFolder as NSString).lastPathComponent
    }

    // MARK: - Goodnotes Unified Grid View

    private var goodnotesGridView: some View {
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: 28) {
                if !isSearching {
                    if activeSection == .journals {
                        goodnotesNewJournalTile
                    } else {
                        goodnotesNewTile
                    }
                }

                ForEach(visibleFolders) { folder in
                    GoodnotesFolderTile(
                        folder: folder,
                        onOpen: {
                            navigateToFolder(folder.relativePath)
                            Haptics.selection()
                        },
                        onDelete: {
                            deletingFolder = folder
                            Haptics.light()
                        }
                    )
                }

                ForEach(visiblePDFs) { item in
                    GoodnotesDocumentTile(
                        item: item,
                        coverColorID: vault.coverColors[item.relativePath],
                        cachedThumb: vault.cachedCoverThumb(for: item),
                        onLoadThumb: { done in vault.loadCoverThumb(for: item, completion: done) },
                        isFavorite: vault.isFavorite(item.relativePath),
                        onOpen: { openItem(item) },
                        onOpenInSplitView: {
                            tabManager.openDocumentInSplitView(
                                url: item.url,
                                relativePath: item.relativePath,
                                title: item.name,
                                isHobonichi: item.isHobonichi,
                                vault: vault
                            )
                        },
                        onToggleFavorite: {
                            vault.toggleFavorite(item.relativePath)
                            Haptics.selection()
                        },
                        onRename: {
                            renameText = item.name
                            renamingItem = item
                        },
                        onMove: {
                            movingItem = item
                        },
                        onCycleColor: {
                            vault.cycleCoverColor(for: item)
                            Haptics.selection()
                        },
                        onDuplicate: {
                            try? vault.duplicatePDF(item)
                            Haptics.light()
                        },
                        onDelete: {
                            deletePDFAndSyncTrash(item)
                        }
                    )
                }
            }
            .padding(.horizontal, libraryMetrics.horizontalPadding)
            .padding(.top, 10)
            .padding(.bottom, 48)
        }
        .refreshable {
            vault.refreshPDFList()
            if syncManager.config.isConnected {
                await syncManager.syncAllAnnotatedBooks(vault: vault)
            }
        }
    }

    // MARK: - Goodnotes Clean List View

    private var goodnotesListView: some View {
        List {
            if !isSearching {
                Section {
                    if activeSection == .journals {
                        Button {
                            showNewHobonichi = true
                        } label: {
                            Label("New Hobonichi Journal…", systemImage: "plus.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.orange)
                        }
                    } else {
                        Menu {
                            newCreationMenuItems
                        } label: {
                            Label("New Notebook, Folder, or Import…", systemImage: "plus.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.accentColor)
                        }
                    }
                }
            }

            if !visibleFolders.isEmpty {
                Section("Folders") {
                    ForEach(visibleFolders) { folder in
                        HStack(spacing: 12) {
                            Button {
                                navigateToFolder(folder.relativePath)
                                Haptics.selection()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 22))
                                        .foregroundColor(Color(red: 0.27, green: 0.65, blue: 0.96))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(folder.name)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundColor(.primary)
                                        Text("\(folder.pdfCount) \(folder.pdfCount == 1 ? "document" : "documents")")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)

                            Menu {
                                Button {
                                    navigateToFolder(folder.relativePath)
                                } label: { Label("Open Folder", systemImage: "folder") }
                                Divider()
                                Button(role: .destructive) {
                                    deletingFolder = folder
                                } label: { Label("Move Folder to Trash", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: 18))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            Section(activeSection == .journals ? "Hobonichi Journals" : "Documents") {
                ForEach(visiblePDFs) { item in
                    HStack(spacing: 12) {
                        Button {
                            openItem(item)
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color(HobonichiEngine.palette(for: item.name, customID: vault.coverColors[item.relativePath]).bgColor))
                                    .frame(width: 32, height: 42)
                                    .overlay(
                                        Image(systemName: item.isHobonichi ? "calendar" : "doc.text")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(.white.opacity(0.9))
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(item.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        if item.hasInk {
                                            Text("· Annotated")
                                                .font(.caption.weight(.medium))
                                                .foregroundColor(.accentColor)
                                        }
                                    }
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)

                        Menu {
                            Button { openItem(item) } label: { Label("Open", systemImage: "book.open") }
                            Button {
                                tabManager.openDocumentInSplitView(
                                    url: item.url,
                                    relativePath: item.relativePath,
                                    title: item.name,
                                    isHobonichi: item.isHobonichi,
                                    vault: vault
                                )
                            } label: {
                                Label("Open in Split View", systemImage: "rectangle.split.2x1")
                            }
                            Button { vault.toggleFavorite(item.relativePath); Haptics.selection() } label: {
                                Label(vault.isFavorite(item.relativePath) ? "Remove Favorite" : "Add to Favorites",
                                      systemImage: vault.isFavorite(item.relativePath) ? "star.slash" : "star")
                            }
                            Button { vault.cycleCoverColor(for: item) } label: { Label("Change Cover Color", systemImage: "paintpalette") }
                            Button { renameText = item.name; renamingItem = item } label: { Label("Rename…", systemImage: "pencil") }
                            Button { movingItem = item } label: { Label("Move to Folder…", systemImage: "folder") }
                            Button { try? vault.duplicatePDF(item) } label: { Label("Duplicate", systemImage: "doc.on.doc") }
                            Divider()
                            Button(role: .destructive) {
                                deletePDFAndSyncTrash(item)
                            } label: { Label("Move to Trash", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 18))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            vault.refreshPDFList()
            if syncManager.config.isConnected {
                await syncManager.syncAllAnnotatedBooks(vault: vault)
            }
        }
    }

    // MARK: - Iconic Goodnotes Dashed "+ New..." & "+ New Journal..." Tiles

    private var goodnotesNewTile: some View {
        Menu {
            newCreationMenuItems
        } label: {
            VStack(spacing: 10) {
                Color.clear
                    .frame(height: 176)
                    .overlay(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                Color.accentColor.opacity(0.65),
                                style: StrokeStyle(lineWidth: 1.6, dash: [6, 5])
                            )
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.06 : 0.035))
                            )
                            .overlay(
                                VStack(spacing: 8) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 30, weight: .light))
                                        .foregroundColor(.accentColor)
                                    Text("New...")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(.accentColor)
                                }
                            )
                            .aspectRatio(0.74, contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 176)
                    }

                Text(" ")
                    .font(.system(size: 13.5, weight: .medium))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var goodnotesNewJournalTile: some View {
        Button {
            showNewHobonichi = true
        } label: {
            VStack(spacing: 10) {
                Color.clear
                    .frame(height: 176)
                    .overlay(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                Color.orange.opacity(0.72),
                                style: StrokeStyle(lineWidth: 1.6, dash: [6, 5])
                            )
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.orange.opacity(colorScheme == .dark ? 0.07 : 0.04))
                            )
                            .overlay(
                                VStack(spacing: 8) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 30, weight: .light))
                                        .foregroundColor(.orange)
                                    Text("New Journal...")
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundColor(.orange)
                                }
                            )
                            .aspectRatio(0.74, contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 176)
                    }

                Text(" ")
                    .font(.system(size: 13.5, weight: .medium))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var newCreationMenuItems: some View {
        Button {
            showNewNotebook = true
        } label: {
            Label("Notebook", systemImage: "book.closed")
        }
        Button {
            showNewHobonichi = true
        } label: {
            Label("Hobonichi Journal", systemImage: "calendar")
        }
        Button {
            newFolderName = ""
            showNewFolderAlert = true
        } label: {
            Label("Folder", systemImage: "folder.badge.plus")
        }
        Divider()
        Button {
            pickerMode = .importPDFCopy
            showImporter = true
        } label: {
            Label("Import PDF…", systemImage: "square.and.arrow.down")
        }
        Button {
            pickerMode = .openSinglePDF
            showImporter = true
        } label: {
            Label("Open PDF In-Place…", systemImage: "doc")
        }
    }

    private func openItem(_ item: PDFItem) {
        tabManager.openDocument(
            url: item.url,
            relativePath: item.relativePath,
            title: item.name,
            isHobonichi: item.isHobonichi,
            vault: vault
        )
    }

    private func movePDFAndSync(_ item: PDFItem, toFolder targetFolder: String) {
        let oldRel = item.relativePath
        tabManager.prepareForRename(relativePath: oldRel)
        do {
            if let moved = try vault.movePDF(item, toFolder: targetFolder) {
                tabManager.handleRenamedDocument(
                    oldRelativePath: oldRel,
                    newURL: moved.url,
                    newRelativePath: moved.relPath,
                    newTitle: moved.title
                )
                Haptics.success()
                let newRel = moved.relPath
                Task { _ = await syncManager.moveBookOnDrive(oldRelativePath: oldRel, newRelativePath: newRel) }
            }
        } catch {
            vault.statusMessage = error.localizedDescription
        }
    }

    private func deletePDFAndSyncTrash(_ item: PDFItem) {
        let rel = item.relativePath
        tabManager.handleDeletedDocument(relativePath: rel)
        try? vault.deletePDF(item)
        Haptics.light()
        Task { _ = await syncManager.deleteFileOnDrive(relativePath: rel) }
    }

    private func deleteFolderAndSyncTrash(_ folder: FolderItem) {
        let relFolder = folder.relativePath
        tabManager.handleDeletedFolder(relativeFolder: relFolder)
        let deletedPDFs = (try? vault.deleteFolder(folder)) ?? []
        if currentFolder == relFolder || currentFolder.hasPrefix(relFolder + "/") {
            currentFolder = ""
        }
        Haptics.light()
        Task {
            _ = await syncManager.deleteFolderOnDrive(
                relativeFolderPath: relFolder,
                containedPDFRelativePaths: deletedPDFs
            )
        }
    }

    private func triggerSmartVaultSyncIfReady() {
        guard vault.vaultURL != nil, syncManager.config.isConnected else { return }
        Task {
            _ = await syncManager.syncVault(vault: vault, force: false)
        }
    }

    private var emptyVaultView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Spacer(minLength: 28)
                VStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(DesignTokens.accent(colorScheme).opacity(0.12))
                            .frame(width: 68, height: 68)
                        Image(systemName: "books.vertical.fill")
                            .font(.system(size: 32, weight: .medium))
                            .foregroundColor(DesignTokens.accent(colorScheme))
                    }
                    Text("Connect Your Vault")
                        .font(.title2.bold())
                    Text("Pick your Obsidian vault folder to edit PDFs in-place, or use the local app folder and sync all PDFs & annotations directly from Google Drive.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.vertical, 22)
                .padding(.horizontal, libraryMetrics.horizontalPadding)
                .frame(maxWidth: 440)
                .background(DesignTokens.cardSurface(colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: libraryMetrics.cardCornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: libraryMetrics.cardCornerRadius, style: .continuous)
                        .stroke(DesignTokens.elevatedBorder(colorScheme), lineWidth: 1.0)
                )

                if VaultManager.isRunningInLiveContainer {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("LiveContainer Detected", systemImage: "shippingbox.fill")
                            .font(.caption.bold())
                            .foregroundColor(DesignTokens.accent(colorScheme))
                        Text("• To pick an external Obsidian folder: long-press Pencil Ink in LiveContainer → Settings → enable \"Fix File Picker\" first.\n• Or tap Use LiveContainer App Folder below and paste your Device Key — all PDFs & annotations will sync automatically from Google Drive.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: 420, alignment: .leading)
                    .background(DesignTokens.accentSoft(colorScheme))
                    .clipShape(RoundedRectangle(cornerRadius: libraryMetrics.cardCornerRadius, style: .continuous))
                    .padding(.horizontal, libraryMetrics.horizontalPadding)
                }

                Button {
                    pickerMode = .folder
                    showImporter = true
                } label: {
                    Text(vault.lastSavedVaultName.isEmpty ? "Choose Vault Folder" : "Reconnect \"\(vault.lastSavedVaultName)\"")
                        .font(.headline)
                        .padding(.horizontal, libraryMetrics.horizontalPadding)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)

                Button("Use \(VaultManager.localFolderDisplayName)") {
                    vault.useLocalDocumentsFolder()
                }
                .buttonStyle(.bordered)
                .font(.subheadline.weight(.medium))

                Button("Or Open a Single PDF") {
                    pickerMode = .openSinglePDF
                    showImporter = true
                }
                .font(.subheadline)
                .foregroundColor(.secondary)
                .padding(.top, 2)
                Spacer(minLength: 32)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Authentic Goodnotes Sky-Blue Folder Tile

private struct GoodnotesFolderTile: View {
    let folder: FolderItem
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button(action: onOpen) {
                Color.clear
                    .frame(height: 176)
                    .overlay(alignment: .bottom) {
                        GoodnotesFolderArtwork(count: folder.pdfCount)
                            .frame(maxWidth: 148, maxHeight: 122)
                            .padding(.bottom, 6)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { onOpen() } label: { Label("Open Folder", systemImage: "folder") }
                Divider()
                Button(role: .destructive) { onDelete() } label: { Label("Move Folder to Trash", systemImage: "trash") }
            }

            VStack(spacing: 2) {
                Menu {
                    Button { onOpen() } label: { Label("Open Folder", systemImage: "folder") }
                    Divider()
                    Button(role: .destructive) { onDelete() } label: { Label("Move Folder to Trash", systemImage: "trash") }
                } label: {
                    HStack(spacing: 3) {
                        Text(folder.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Text("\(folder.pdfCount) \(folder.pdfCount == 1 ? "item" : "items")")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
        }
    }
}

private struct GoodnotesFolderArtwork: View {
    let count: Int

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                Path { p in
                    let r: CGFloat = 10
                    let tabW = w * 0.42
                    let tabH = h * 0.16
                    p.move(to: CGPoint(x: 0, y: r))
                    p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: tabW - r, y: 0))
                    p.addQuadCurve(to: CGPoint(x: tabW + 8, y: tabH), control: CGPoint(x: tabW + 2, y: 0))
                    p.addLine(to: CGPoint(x: w - r, y: tabH))
                    p.addQuadCurve(to: CGPoint(x: w, y: tabH + r), control: CGPoint(x: w, y: tabH))
                    p.addLine(to: CGPoint(x: w, y: h - r))
                    p.addQuadCurve(to: CGPoint(x: w - r, y: h), control: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: r, y: h))
                    p.addQuadCurve(to: CGPoint(x: 0, y: h - r), control: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.25, green: 0.62, blue: 0.94),
                            Color(red: 0.19, green: 0.53, blue: 0.87)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                if count > 0 {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.88))
                        .frame(width: w * 0.86, height: h * 0.72)
                        .offset(y: -h * 0.13)
                }

                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.36, green: 0.73, blue: 0.99),
                                Color(red: 0.22, green: 0.59, blue: 0.93)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w, height: h * 0.78)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.white.opacity(0.24), lineWidth: 0.8)
                    )
            }

        }
    }
}

// MARK: - Goodnotes Document Tile (Landscape & Portrait — Strictly Bounded, Zero Overlap!)

private struct GoodnotesDocumentTile: View {
    let item: PDFItem
    let coverColorID: Int?
    let cachedThumb: UIImage?
    let onLoadThumb: (@escaping (UIImage?) -> Void) -> Void
    let isFavorite: Bool
    let onOpen: () -> Void
    let onOpenInSplitView: () -> Void
    let onToggleFavorite: () -> Void
    let onRename: () -> Void
    let onMove: () -> Void
    let onCycleColor: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var thumb: UIImage? = nil

    private var palette: CoverPalette {
        HobonichiEngine.palette(for: item.name, customID: coverColorID)
    }

    var body: some View {
        VStack(spacing: 10) {
            Button(action: onOpen) {
                GeometryReader { geo in
                    let maxW = max(40, geo.size.width)
                    let maxH = max(40, geo.size.height)

                    ZStack(alignment: .bottom) {
                        Color.clear
                        if let img = thumb {
                            let ratio = max(0.55, min(1.85, img.size.width / max(1, img.size.height)))
                            let size = fittedSize(aspect: ratio, maxW: maxW, maxH: maxH)
                            let isLandscape = ratio > 1.08

                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: img)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: size.width, height: size.height)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: isLandscape ? 7 : 9, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: isLandscape ? 7 : 9, style: .continuous)
                                            .stroke(Color.black.opacity(0.10), lineWidth: 0.7)
                                    )


                                HStack(spacing: 4) {
                                    if isFavorite {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundColor(DesignTokens.warmGold)
                                            .padding(3.5)
                                            .background(Circle().fill(Color.black.opacity(0.45)))
                                    }
                                    if item.hasInk {
                                        Circle()
                                            .fill(DesignTokens.accent(colorScheme))
                                            .frame(width: 9, height: 9)
                                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                    }
                                }
                                .padding(6)
                            }
                        } else {
                            let ratio: CGFloat = 0.74
                            let size = fittedSize(aspect: ratio, maxW: maxW, maxH: maxH)

                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color(palette.bgColor))

                                VStack {
                                    VStack(spacing: 4) {
                                        if item.isHobonichi {
                                            Text("HOBONICHI")
                                                .font(.system(size: 7.5, weight: .heavy))
                                                .tracking(1.1)
                                                .foregroundColor(Color(red: 0.61, green: 0.49, blue: 0.33))
                                        }
                                        Text(item.name)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundColor(Color(white: 0.14))
                                            .multilineTextAlignment(.center)
                                            .lineLimit(3)
                                    }
                                    .padding(.vertical, 9)
                                    .padding(.horizontal, 8)
                                    .frame(maxWidth: .infinity)
                                    .background(Color.white.opacity(0.94))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    Spacer()
                                }
                                .padding(.top, 20)
                                .padding(.leading, 20)
                                .padding(.trailing, 12)

                                LinearGradient(
                                    colors: [
                                        Color.black.opacity(0.26),
                                        Color.white.opacity(0.14),
                                        Color.black.opacity(0.22),
                                        Color.clear
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 13)
                            }
                            .frame(width: size.width, height: size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 0.7)
                            )

                        }
                    }
                    .frame(width: maxW, height: maxH, alignment: .bottom)
                }
                .frame(height: 176)
                .clipped()
            }
            .buttonStyle(.plain)

            VStack(spacing: 2) {
                Menu {
                    Button { onOpen() } label: { Label("Open", systemImage: "book.open") }
                    Button { onOpenInSplitView() } label: { Label("Open in Split View", systemImage: DesignIcons.splitView) }
                    Button { onToggleFavorite() } label: {
                        Label(isFavorite ? "Remove Favorite" : "Add to Favorites", systemImage: isFavorite ? "star.slash" : "star")
                    }
                    Button { onCycleColor() } label: { Label("Change Cover Color", systemImage: "paintpalette") }
                    Button { onRename() } label: { Label("Rename…", systemImage: "pencil") }
                    Button { onMove() } label: { Label("Move to Folder…", systemImage: "folder") }
                    Button { onDuplicate() } label: { Label("Duplicate", systemImage: "doc.on.doc") }
                    Divider()
                    Button(role: .destructive) { onDelete() } label: { Label("Move to Trash", systemImage: "trash") }
                } label: {
                    HStack(spacing: 3) {
                        Text(item.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Text(item.modifiedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                if item.hasInk || item.isHobonichi {
                    HStack(spacing: 4) {
                        if item.isHobonichi {
                            Text("Journal")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(DesignTokens.warmGold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(DesignTokens.warmGold.opacity(0.14)))
                        }
                        if item.hasInk {
                            Text("Annotated")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(DesignTokens.accent(colorScheme))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(DesignTokens.accentSoft(colorScheme)))
                        }
                    }
                    .padding(.top, 1)
                }
            }
        }
        .onAppear {
            if thumb == nil {
                if let cached = cachedThumb {
                    thumb = cached
                } else {
                    onLoadThumb { img in
                        thumb = img
                    }
                }
            }
        }
    }

    private func fittedSize(aspect: CGFloat, maxW: CGFloat, maxH: CGFloat) -> CGSize {
        var w = maxW
        var h = w / aspect
        if h > maxH {
            h = maxH
            w = h * aspect
        }
        return CGSize(width: max(20, w), height: max(20, h))
    }
}


// MARK: - In-App "Move to Folder…" Sheet (0-Byte Server-Side Drive Move)

private struct MoveDocumentSheet: View {
    let item: PDFItem
    let onMove: (String) -> Void

    @EnvironmentObject var vault: VaultManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedFolder: String = ""
    @State private var folderFilter: String = ""
    @State private var showNewFolderAlert: Bool = false
    @State private var newFolderName: String = ""

    private var currentItemFolder: String {
        (item.relativeFolder == "." || item.relativeFolder == "/") ? "" : item.relativeFolder
    }

    private var filteredFolders: [FolderItem] {
        let q = folderFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sorted = vault.allFolders.sorted {
            $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending
        }
        if q.isEmpty { return sorted }
        return sorted.filter {
            $0.name.lowercased().contains(q) || $0.relativePath.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Document") {
                    HStack(spacing: 10) {
                        Image(systemName: item.isHobonichi ? "calendar" : "doc.text.fill")
                            .foregroundColor(item.isHobonichi ? .orange : DesignTokens.accent(colorScheme))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text("Current: \(currentItemFolder.isEmpty ? "Vault Root" : currentItemFolder)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Section {
                    folderRow(
                        title: vault.vaultURL?.lastPathComponent ?? "Documents",
                        subtitle: "Vault Root",
                        path: "",
                        depth: 0,
                        iconName: "books.vertical.fill",
                        iconColor: DesignTokens.accent(colorScheme)
                    )

                    if vault.allFolders.count > 6 {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            TextField("Filter folders…", text: $folderFilter)
                                .font(.subheadline)
                        }
                    }

                    ForEach(filteredFolders) { folder in
                        let depth = folder.relativePath.split(separator: "/").count - 1
                        folderRow(
                            title: folder.name,
                            subtitle: "\(folder.pdfCount) \(folder.pdfCount == 1 ? "doc" : "docs")",
                            path: folder.relativePath,
                            depth: folderFilter.isEmpty ? min(depth, 3) : 0,
                            iconName: "folder.fill",
                            iconColor: DesignTokens.skyFolderTop
                        )
                    }
                } header: {
                    HStack {
                        Text("Destination Folder")
                        Spacer()
                        Button {
                            newFolderName = ""
                            showNewFolderAlert = true
                        } label: {
                            Label("New Folder", systemImage: "folder.badge.plus")
                                .font(.caption.weight(.semibold))
                                .textCase(nil)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Move to Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Move Here") {
                        onMove(selectedFolder)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(selectedFolder.lowercased() == currentItemFolder.lowercased())
                }
            }
            .alert("New Folder", isPresented: $showNewFolderAlert) {
                TextField("Folder name", text: $newFolderName)
                Button("Create") {
                    let clean = newFolderName
                        .replacingOccurrences(of: "/", with: "-")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        try? vault.createFolder(name: clean, inFolder: selectedFolder)
                        selectedFolder = selectedFolder.isEmpty ? clean : "\(selectedFolder)/\(clean)"
                    }
                    newFolderName = ""
                }
                Button("Cancel", role: .cancel) { newFolderName = "" }
            }
            .onAppear {
                selectedFolder = currentItemFolder
            }
        }
    }

    private func folderRow(
        title: String,
        subtitle: String,
        path: String,
        depth: Int,
        iconName: String,
        iconColor: Color
    ) -> some View {
        let isSelected = (selectedFolder.lowercased() == path.lowercased())
        return Button {
            selectedFolder = path
            Haptics.selection()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: iconName)
                    .font(.system(size: 18))
                    .foregroundColor(iconColor)
                    .frame(width: 24)
                    .padding(.leading, CGFloat(depth) * 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 19))
                        .foregroundColor(DesignTokens.accent(colorScheme))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
