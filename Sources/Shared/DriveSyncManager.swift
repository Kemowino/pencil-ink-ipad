import Foundation
import Combine
import Network

enum SyncVisualState: String {
    case disconnected
    case ok
    case syncing
    case error
}

struct BookSyncSnapshot: Codable, Sendable {
    var strokes: [String: String] = [:]     // strokeId -> pageKey
    var blanks: [String: BlankPage] = [:]
    var bookmarks: [String: PageMark] = [:]
    var removed: [String: PageMark] = [:]
    var texts: [String: [InkTextBox]] = [:]
    var tapes: [String: [StudyTapeItem]] = [:]
    var layers: [AnnotationLayer] = []
    var extendedMargins: [String: ExtendedMarginSpec] = [:]
    var pinnedPages: [String: PageMark] = [:]
    var images: [String: [InkImageItem]] = [:]
    var links: [String: [PageDeepLink]] = [:]

    enum CodingKeys: String, CodingKey {
        case strokes, blanks, bookmarks, removed, texts, tapes, layers, extendedMargins, pinnedPages, images, links
    }
    init(
        strokes: [String: String] = [:],
        blanks: [String: BlankPage] = [:],
        bookmarks: [String: PageMark] = [:],
        removed: [String: PageMark] = [:],
        texts: [String: [InkTextBox]] = [:],
        tapes: [String: [StudyTapeItem]] = [:],
        layers: [AnnotationLayer] = [],
        extendedMargins: [String: ExtendedMarginSpec] = [:],
        pinnedPages: [String: PageMark] = [:],
        images: [String: [InkImageItem]] = [:],
        links: [String: [PageDeepLink]] = [:]
    ) {
        self.strokes = strokes
        self.blanks = blanks
        self.bookmarks = bookmarks
        self.removed = removed
        self.texts = texts
        self.tapes = tapes
        self.layers = layers
        self.extendedMargins = extendedMargins
        self.pinnedPages = pinnedPages
        self.images = images
        self.links = links
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        strokes = (try? c.decode([String: String].self, forKey: .strokes)) ?? [:]
        blanks = (try? c.decode([String: BlankPage].self, forKey: .blanks)) ?? [:]
        bookmarks = (try? c.decode([String: PageMark].self, forKey: .bookmarks)) ?? [:]
        removed = (try? c.decode([String: PageMark].self, forKey: .removed)) ?? [:]
        texts = (try? c.decode([String: [InkTextBox]].self, forKey: .texts)) ?? [:]
        tapes = (try? c.decode([String: [StudyTapeItem]].self, forKey: .tapes)) ?? [:]
        layers = (try? c.decode([AnnotationLayer].self, forKey: .layers)) ?? []
        extendedMargins = (try? c.decode([String: ExtendedMarginSpec].self, forKey: .extendedMargins)) ?? [:]
        pinnedPages = (try? c.decode([String: PageMark].self, forKey: .pinnedPages)) ?? [:]
        images = (try? c.decode([String: [InkImageItem]].self, forKey: .images)) ?? [:]
        links = (try? c.decode([String: [PageDeepLink]].self, forKey: .links)) ?? [:]
    }
}

struct RemoteLogEntry: Codable, Sendable {
    var key: String?
    var strokes: [InkStroke]?
    var blanks: [BlankPage]?
    var erased: [String: Int64]?
    var bookmarks: [String: PageMark]?
    var removed: [String: PageMark]?
    var texts: [String: [InkTextBox]]?
    var tapes: [String: [StudyTapeItem]]?
    var layers: [AnnotationLayer]?
    var extendedMargins: [String: ExtendedMarginSpec]?
    var pinnedPages: [String: PageMark]?
    var images: [String: [InkImageItem]]?
    var links: [String: [PageDeepLink]]?
}

struct BookLogState: Codable, Sendable {
    var label: String
    var folderId: String = ""
    var own: [String: [InkStroke]] = [:]
    var ownBlanks: [String: BlankPage] = [:]
    var ownBookmarks: [String: PageMark] = [:]
    var ownRemoved: [String: PageMark] = [:]
    var ownTexts: [String: [InkTextBox]] = [:]
    var ownTapes: [String: [StudyTapeItem]] = [:]
    var ownLayers: [AnnotationLayer] = []
    var ownExtendedMargins: [String: ExtendedMarginSpec] = [:]
    var ownPinnedPages: [String: PageMark] = [:]
    var ownImages: [String: [InkImageItem]] = [:]
    var ownLinks: [String: [PageDeepLink]] = [:]
    var erased: [String: Int64] = [:]
    var dirty: [String] = []
    var ids: [String: String] = [:]
    var seenMd5: [String: String] = [:]
    var lastUploadedMd5: [String: String] = [:]
    var base: BookSyncSnapshot? = nil

    enum CodingKeys: String, CodingKey {
        case label, folderId, own, ownBlanks, ownBookmarks, ownRemoved, ownTexts
        case ownTapes, ownLayers, ownExtendedMargins, ownPinnedPages, ownImages, ownLinks
        case erased, dirty, ids, seenMd5, lastUploadedMd5, base
    }

    init(label: String) {
        self.label = label
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decode(String.self, forKey: .label)) ?? "ios"
        folderId = (try? c.decode(String.self, forKey: .folderId)) ?? ""
        own = (try? c.decode([String: [InkStroke]].self, forKey: .own)) ?? [:]
        ownBlanks = (try? c.decode([String: BlankPage].self, forKey: .ownBlanks)) ?? [:]
        ownBookmarks = (try? c.decode([String: PageMark].self, forKey: .ownBookmarks)) ?? [:]
        ownRemoved = (try? c.decode([String: PageMark].self, forKey: .ownRemoved)) ?? [:]
        ownTexts = (try? c.decode([String: [InkTextBox]].self, forKey: .ownTexts)) ?? [:]
        ownTapes = (try? c.decode([String: [StudyTapeItem]].self, forKey: .ownTapes)) ?? [:]
        ownLayers = (try? c.decode([AnnotationLayer].self, forKey: .ownLayers)) ?? []
        ownExtendedMargins = (try? c.decode([String: ExtendedMarginSpec].self, forKey: .ownExtendedMargins)) ?? [:]
        ownPinnedPages = (try? c.decode([String: PageMark].self, forKey: .ownPinnedPages)) ?? [:]
        ownImages = (try? c.decode([String: [InkImageItem]].self, forKey: .ownImages)) ?? [:]
        ownLinks = (try? c.decode([String: [PageDeepLink]].self, forKey: .ownLinks)) ?? [:]
        erased = (try? c.decode([String: Int64].self, forKey: .erased)) ?? [:]
        dirty = (try? c.decode([String].self, forKey: .dirty)) ?? []
        ids = (try? c.decode([String: String].self, forKey: .ids)) ?? [:]
        seenMd5 = (try? c.decode([String: String].self, forKey: .seenMd5)) ?? [:]
        lastUploadedMd5 = (try? c.decode([String: String].self, forKey: .lastUploadedMd5)) ?? [:]
        base = try? c.decode(BookSyncSnapshot.self, forKey: .base)
    }

    static func pageFile(label: String, key: String) -> String {
        "log_\(label)_p\(key.replacingOccurrences(of: ":", with: "~")).json"
    }
    static func blanksFile(label: String) -> String { "log_\(label)_blanks.json" }
    static func marksFile(label: String) -> String { "log_\(label)_marks.json" }
    static func eraseFile(label: String) -> String { "log_\(label)_erase.json" }
    static func textsFile(label: String) -> String { "txt_\(label).json" }
    static func studyFile(label: String) -> String { "study.\(label).json.gz" }
    static func keyOfFile(_ name: String) -> String {
        guard let r = name.range(of: "_p") else { return "1" }
        var tail = String(name[r.upperBound...])
        if tail.hasSuffix(".json") { tail.removeLast(5) }
        return tail.replacingOccurrences(of: "~", with: ":")
    }

    mutating func markDirty(_ name: String) {
        if !dirty.contains(name) { dirty.append(name) }
    }

    mutating func addOwnStroke(pageKey: String, stroke: InkStroke) {
        var list = own[pageKey] ?? []
        if list.contains(where: { $0.id == stroke.id }) { return }
        list.append(stroke)
        own[pageKey] = list
        markDirty(Self.pageFile(label: label, key: pageKey))
    }

    mutating func pruneOwnStroke(id: String) {
        for key in Array(own.keys) {
            guard var list = own[key], list.contains(where: { $0.id == id }) else { continue }
            list.removeAll { $0.id == id }
            own[key] = list
            markDirty(Self.pageFile(label: label, key: key))
        }
    }

    mutating func eraseOwn(id: String, nowMs: Int64) {
        if erased[id] == nil {
            erased[id] = nowMs
        }
        markDirty(Self.eraseFile(label: label))
        if ownBlanks[id] != nil {
            ownBlanks.removeValue(forKey: id)
            markDirty(Self.blanksFile(label: label))
        }
        let bKey = "b:" + id
        if let bStrokes = own[bKey], !bStrokes.isEmpty {
            own[bKey] = []
            markDirty(Self.pageFile(label: label, key: bKey))
        }
        pruneOwnStroke(id: id)
    }
}

/// Manages fast, bidirectional Google Drive CRDT delta sync for Pencil Ink Native.
/// Fully compatible with Obsidian Pencil Ink's `.ink.d` folder & `log_<device>_*.json` format.
struct PersistedBookCache: Codable, Sendable {
    var v: Int = 1
    var state: BookLogState
    var seen: [String: RemoteLogEntry]
}

struct TrashManifestEntry: Codable, Sendable, Equatable {
    var relativePath: String
    var kind: String // "file" | "folder"
    var deletedAtMs: Int64
    var device: String
}

struct TrashManifest: Codable, Sendable {
    var v: Int = 1
    var entries: [String: TrashManifestEntry] = [:]
}

enum LightChangeCheckResult {
    case noChanges
    case bookChanged
    case vaultStructureChanged
    case failed
}

/// Compact persisted vault index (~2–15 KB on disk) eliminating full Drive folder scans on cold app launch!
struct PersistedVaultIndex: Codable, Sendable, Equatable {
    var v: Int = 1
    var driveFolder: String = ""
    var rootFolderID: String = ""
    var trashFolderID: String = ""
    /// Lowercased local-aligned PDF relative paths known to exist on Google Drive.
    var knownRemotePDFPathsLower: [String] = []
    /// Drive `.ink.d` folder ID -> local-aligned PDF relative path (e.g. "Cardiology/Slides.pdf").
    var inkFolderIDToPDFPath: [String: String] = [:]
    /// Drive vault directory ID -> local-aligned folder relative path ("" for vault root).
    var vaultFolderIDToPath: [String: String] = [:]
    /// Books whose remote shards changed while another book was active (pulled immediately on open or next sync).
    var pendingRemoteInkPathsLower: [String] = []
    /// Books whose local ink edits failed/skipped while offline (pushed automatically on reconnect / launch).
    var pendingOfflineInkPathsLower: [String] = []
    /// True when a foreground Changes check observed a vault structure mutation before full reconcile ran.
    var needsStructureScan: Bool = false
    var remoteStripPrefix: String = ""
    var localExtraPrefix: String = ""
    var lastFullScanAtMs: Int64 = 0

    var isValid: Bool {
        !rootFolderID.isEmpty && !driveFolder.isEmpty
    }
}

/// Pure, deterministic routing output mapping a Google Drive `changes.list` delta against `PersistedVaultIndex`.
struct VaultDeltaPlan: Equatable, Sendable {
    var needsFullVaultScan: Bool
    var targetedBookPathsLower: Set<String>
    var unresolvedInkParentIDs: Set<String>
    var newlyDiscoveredInkFolders: [String: String] // folderID -> local-aligned PDF relative path
    var untrackedLocalPDFPathsLower: Set<String>
}

@MainActor
final class DriveSyncManager: ObservableObject {
    @Published var config: DriveConfig
    @Published var visualState: SyncVisualState = .disconnected
    @Published var statusText: String = "Not Connected"
    @Published var lastError: String = ""
    @Published var lastDiagnostic: String = ""
    @Published var lastSyncedAt: Date? = nil
    @Published var sessionBytesUp: Int64 = 0
    @Published var sessionBytesDown: Int64 = 0
    @Published var sessionBooksSynced: Int = 0
    @Published var activeBookName: String = ""
    @Published var syncProgressText: String = ""
    /// Byte-accurate transfer fraction `0.0...1.0`, or `-1.0` for indeterminate scanning.
    @Published var syncProgressFraction: Double = 0.0
    /// Compact inline label displayed directly in iPadOS & macOS chrome (no extra window needed!).
    @Published var syncPhaseLabel: String = ""
    /// Live smoothed transfer rate (e.g. "6.2 MB/s") when chunked transfer is active.
    @Published var syncSpeedText: String = ""
    /// True whenever any Drive upload, download, or vault sync is actively running.
    @Published var isTransferActive: Bool = false
    /// Number of items currently resting in `.PencilInk-Trash` (120-day auto-purge).
    @Published var trashedItemsCount: Int = 0
    @Published var isSyncingVault: Bool = false

    /// Optional callback invoked when a remote deletion from `.PencilInk-Trash` removes a local file/folder.
    var onRemoteDeletedPath: ((_ relativePath: String, _ isFolder: Bool) -> Void)?
    /// Invoked when network transitions from offline -> online so open books can immediately catch up.
    var onNetworkRestored: (() -> Void)?

    @Published var isOnline: Bool = true
    @Published var isExpensiveNetwork: Bool = false
    @Published var isConstrainedNetwork: Bool = false

    private let pathMonitor = NWPathMonitor()
    private let pathMonitorQueue = DispatchQueue(label: "com.pencilink.netmonitor", qos: .background)

    private let changesTokenKey = "pencilink.native.drive.changesToken.v1"
    private let lastTrashPurgeKey = "pencilink.native.drive.lastTrashPurge.v1"
    private var knownRemotePDFPathsLower: Set<String> = []
    private var vaultIndex: PersistedVaultIndex = PersistedVaultIndex()
    private var cachedTrashManifestFileID: String? = nil
    private var cachedTrashManifestMD5: String = ""
    private var cachedTrashManifest: TrashManifest = TrashManifest()
    private var activeSingleUploadTask: Task<Void, Never>? = nil
    private var pendingSingleUploads: [(pdfURL: URL, relativePath: String)] = []
    private var firstDirtyAt: [String: Date] = [:]
    private var isLightChangeCheckRunning: Bool = false
    private var lastProgressPublishAt: TimeInterval = 0
    private var speedWindowStartAt: TimeInterval = 0
    private var speedWindowStartBytes: Int64 = 0

    private static let sharedISOFull: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let sharedISOBasic = ISO8601DateFormatter()

    /// Platform hook controlling whether smart auto-sync is enabled (defaults to iOS AppSettings on iOS, true on macOS).
    var isSmartSyncEnabled: () -> Bool = {
        #if os(iOS)
        return AppSettings.shared.syncMode == .smart
        #else
        return true
        #endif
    }

    private let configKey = "pencilink.native.drive.config.v1"
    private var lastVaultSyncAt: Date? = nil
    private var activeVaultSyncTask: Task<(downloadedPDFs: Int, uploadedPDFs: Int, syncedBooks: Int), Never>? = nil
    private let client: GoogleDriveClient
    private var logStates: [String: BookLogState] = [:]
    private var logSeen: [String: [String: RemoteLogEntry]] = [:]
    private var logCacheLRU: [String] = []
    private let maxInMemoryBookLogs = 12
    private struct PendingFollowup {
        let pdfURL: URL
        let relativePath: String
        let localDocProvider: () -> InkDocument
        let onMerged: (InkDocument) -> Void
    }

    private var folderCheckAt: [String: Date] = [:]
    private var extraFolderCache: [String: [String]] = [:]
    private var resolvedPathCache: [String: String] = [:]
    private var activeSyncTasks: [String: Task<(InkDocument, Bool, Bool), Error>] = [:]
    private var pendingFollowups: [String: PendingFollowup] = [:]
    private var debounceTimers: [String: DispatchWorkItem] = [:]

    init() {
        var loaded: DriveConfig
        if let data = UserDefaults.standard.data(forKey: "pencilink.native.drive.config.v1"),
           let decoded = try? JSONDecoder().decode(DriveConfig.self, from: data) {
            loaded = decoded
        } else {
            loaded = DriveConfig()
        }
        if loaded.deviceLabel.isEmpty {
            loaded.deviceLabel = DriveSyncManager.generateDeviceLabel()
        }
        self.config = loaded
        self.client = GoogleDriveClient(config: loaded) { updated in
            if let encoded = try? JSONEncoder().encode(updated) {
                UserDefaults.standard.set(encoded, forKey: "pencilink.native.drive.config.v1")
            }
        }
        self.visualState = loaded.isConnected ? .ok : .disconnected
        self.statusText = loaded.isConnected ? "Synced" : "Not Connected"
        Task { [weak self] in
            guard let self else { return }
            await self.client.setOnConfigUpdated { [weak self] updated in
                if let encoded = try? JSONEncoder().encode(updated) {
                    UserDefaults.standard.set(encoded, forKey: "pencilink.native.drive.config.v1")
                }
                Task { @MainActor [weak self] in
                    guard let self, self.config.refreshToken == updated.refreshToken else { return }
                    self.config.accessToken = updated.accessToken
                    self.config.expiresAt = updated.expiresAt
                }
            }
        }
        loadVaultIndexSync()
        startNetworkMonitor()
    }

    deinit {
        pathMonitor.cancel()
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = online
                self.isExpensiveNetwork = expensive
                self.isConstrainedNetwork = constrained
                if !online && self.config.isConnected && !self.isTransferActive {
                    self.statusText = "Offline"
                } else if online && wasOffline && self.config.isConnected {
                    if self.statusText == "Offline" || self.visualState == .error {
                        self.visualState = .ok
                        self.statusText = "Synced"
                    }
                    self.onNetworkRestored?()
                }
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    private static func generateDeviceLabel() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        #if os(macOS)
        let prefix = "mac"
        #else
        let prefix = "ios"
        #endif
        return prefix + String((0..<6).map { _ in chars.randomElement()! })
    }

    func saveConfig() {
        if config.deviceLabel.isEmpty {
            config.deviceLabel = Self.generateDeviceLabel()
        }
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: configKey)
        }
        let trimmedFolder = config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vaultIndex.driveFolder.isEmpty && vaultIndex.driveFolder != trimmedFolder {
            loadVaultIndexSync()
        }
        let cfg = config
        Task {
            await client.updateConfig(cfg)
        }
        if !config.isConnected {
            visualState = .disconnected
            statusText = "Not Connected"
        } else if visualState == .disconnected {
            visualState = .ok
            statusText = "Synced"
        }
    }

    func disconnect() {
        cancelActiveTransfer()
        config.accessToken = ""
        config.refreshToken = ""
        config.expiresAt = 0
        lastError = ""
        lastDiagnostic = ""
        clearChangesToken()
        clearVaultIndex()
        cachedTrashManifestFileID = nil
        cachedTrashManifestMD5 = ""
        cachedTrashManifest = TrashManifest()
        trashedItemsCount = 0
        firstDirtyAt.removeAll()
        saveConfig()
        visualState = .disconnected
        statusText = "Not Connected"
    }

    func cancelActiveTransfer() {
        pendingSingleUploads.removeAll()
        activeVaultSyncTask?.cancel()
        activeSingleUploadTask?.cancel()
        activeSingleUploadTask = nil
    }

    private func changesTokenStorageKey() -> String {
        let folder = config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(changesTokenKey).\(WireCodec.md5Hex(Data(folder.utf8)))"
    }

    private func savedChangesToken() -> String? {
        let s = UserDefaults.standard.string(forKey: changesTokenStorageKey())
        return (s?.isEmpty == false) ? s : nil
    }

    private func saveChangesToken(_ token: String) {
        guard !token.isEmpty else { return }
        UserDefaults.standard.set(token, forKey: changesTokenStorageKey())
    }

    private func clearChangesToken() {
        UserDefaults.standard.removeObject(forKey: changesTokenStorageKey())
    }

    // MARK: - Persisted Vault Index & Deterministic Targeted Delta Routing (Zero-Scan Cold Launch!)

    private func vaultIndexURL() -> URL {
        let folder = config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let hash = WireCodec.md5Hex(Data(folder.utf8))
        return syncLogsDir().appendingPathComponent("vault-index-\(hash).json")
    }

    private func loadVaultIndexSync() {
        let url = vaultIndexURL()
        let folderSpec = config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(PersistedVaultIndex.self, from: data),
           decoded.driveFolder == folderSpec,
           decoded.isValid {
            vaultIndex = decoded
            knownRemotePDFPathsLower = Set(decoded.knownRemotePDFPathsLower)
        } else {
            vaultIndex = PersistedVaultIndex(driveFolder: folderSpec)
            knownRemotePDFPathsLower = []
        }
    }

    private func saveVaultIndex() {
        vaultIndex.driveFolder = config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        vaultIndex.knownRemotePDFPathsLower = Array(knownRemotePDFPathsLower).sorted()
        let snapshot = vaultIndex
        let url = vaultIndexURL()
        logIOQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func clearVaultIndex() {
        let url = vaultIndexURL()
        vaultIndex = PersistedVaultIndex(driveFolder: config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines))
        knownRemotePDFPathsLower.removeAll()
        logIOQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func hasPendingRemoteOrOfflineUpdate(for relativePath: String) -> Bool {
        let low = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return vaultIndex.pendingRemoteInkPathsLower.contains(low)
            || vaultIndex.pendingOfflineInkPathsLower.contains(low)
    }

    private func registerBookFolderInIndex(folderID: String, pdfRelativePath: String) {
        let cleanPDF = pdfRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !folderID.isEmpty, !cleanPDF.isEmpty else { return }
        if vaultIndex.inkFolderIDToPDFPath[folderID] != cleanPDF {
            vaultIndex.inkFolderIDToPDFPath[folderID] = cleanPDF
            saveVaultIndex()
        }
    }

    private func markBookPendingOffline(_ relativePath: String) {
        let low = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard !low.isEmpty else { return }
        if !vaultIndex.pendingOfflineInkPathsLower.contains(low) {
            vaultIndex.pendingOfflineInkPathsLower.append(low)
            saveVaultIndex()
        }
    }

    private func clearBookPendingFlags(_ relativePath: String) {
        let low = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let hadRemote = vaultIndex.pendingRemoteInkPathsLower.contains(low)
        let hadOffline = vaultIndex.pendingOfflineInkPathsLower.contains(low)
        if hadRemote || hadOffline {
            vaultIndex.pendingRemoteInkPathsLower.removeAll { $0 == low }
            vaultIndex.pendingOfflineInkPathsLower.removeAll { $0 == low }
            saveVaultIndex()
        }
    }

    /// Maps a Google Drive `DriveChangeDelta` strictly against the persisted `PersistedVaultIndex`:
    /// - Ignores unrelated Google Drive activity outside our vault completely!
    /// - Routes changed `.ink.d` shard parents directly to the exact affected book(s) (0 tree scans!).
    /// - Auto-registers brand-new `.ink.d` folders inside known vault directories without triggering a full scan.
    nonisolated static func planTargetedVaultSync(
        index: PersistedVaultIndex,
        delta: DriveChangeDelta,
        localPDFPathsLower: Set<String>,
        syncPDFs: Bool
    ) -> VaultDeltaPlan {
        var needsFullScan = index.needsStructureScan || delta.hitPageCap || !index.isValid
        var targetedBooks = Set(index.pendingRemoteInkPathsLower).union(index.pendingOfflineInkPathsLower)
        var unresolvedInkParents = Set<String>()
        var newlyDiscoveredInkFolders: [String: String] = [:]

        let knownRemoteSet = Set(index.knownRemotePDFPathsLower)
        let untrackedLocal: Set<String> = syncPDFs ? localPDFPathsLower.subtracting(knownRemoteSet) : []

        // 1. Route changed shard parent `.ink.d` folder IDs directly to their books
        for pid in delta.changedInkParentIDs {
            if let mappedPDF = index.inkFolderIDToPDFPath[pid] {
                targetedBooks.insert(mappedPDF.lowercased())
            } else {
                unresolvedInkParents.insert(pid)
            }
        }

        // 2. Inspect structural changes — ignore anything completely outside our vault!
        for f in delta.changedStructureFiles {
            let nm = f.name
            let lowName = nm.lowercased()
            let parents = f.parents ?? []
            let parentInVault = parents.first(where: { index.vaultFolderIDToPath[$0] != nil })
            let isKnownVaultFolder = (index.vaultFolderIDToPath[f.id] != nil)
            let isKnownInkFolder = (index.inkFolderIDToPDFPath[f.id] != nil)
            let isTrashFolderOrManifest = (!index.trashFolderID.isEmpty && (f.id == index.trashFolderID || parents.contains(index.trashFolderID)))
                || lowName == ".trash-manifest.json"

            // Brand-new or updated `.ink.d` folder inside a known vault folder -> map directly, NO full scan needed!
            if f.mimeType == GoogleDriveClient.folderMime && lowName.hasSuffix(".ink.d") && f.trashed != true {
                if let knownPDF = index.inkFolderIDToPDFPath[f.id] {
                    targetedBooks.insert(knownPDF.lowercased())
                    continue
                }
                if let pid = parentInVault, let dirRel = index.vaultFolderIDToPath[pid] {
                    let pdfName = String(nm.dropLast(6))
                    let pdfRel = dirRel.isEmpty ? pdfName : "\(dirRel)/\(pdfName)"
                    newlyDiscoveredInkFolders[f.id] = pdfRel
                    targetedBooks.insert(pdfRel.lowercased())
                    continue
                }
                // `.ink.d` folder outside our known vault folders -> ignore unless parent is unknown
                continue
            }

            if isTrashFolderOrManifest || parentInVault != nil || isKnownVaultFolder || isKnownInkFolder {
                needsFullScan = true
                continue
            }

            // If a PDF or folder outside our known vault IDs changed (e.g. user saved a random file in My Drive),
            // IGNORE it so unrelated Google Drive activity never triggers a vault rescan!
        }

        // 3. Permanent removals only trigger full scan if the removed ID belongs to our vault!
        for remID in delta.removedFileIDs {
            if remID == index.rootFolderID
                || remID == index.trashFolderID
                || index.vaultFolderIDToPath[remID] != nil
                || index.inkFolderIDToPDFPath[remID] != nil {
                needsFullScan = true
                break
            }
        }

        return VaultDeltaPlan(
            needsFullVaultScan: needsFullScan,
            targetedBookPathsLower: targetedBooks,
            unresolvedInkParentIDs: unresolvedInkParents,
            newlyDiscoveredInkFolders: newlyDiscoveredInkFolders,
            untrackedLocalPDFPathsLower: untrackedLocal
        )
    }

    /// Ultra-lightweight (~300 bytes on reused HTTP/2 socket) Drive Changes check for sub-10s cross-device sync!
    /// Never loses updates to OTHER books when advancing `savedChangesToken`: records them in `vaultIndex` immediately.
    func checkDriveChangesLightly(forBookRelativePath relativePath: String?) async -> LightChangeCheckResult {
        guard isOnline, config.isConnected, !isLightChangeCheckRunning, !isSyncingVault, activeSyncTasks.isEmpty else {
            return .noChanges
        }
        isLightChangeCheckRunning = true
        defer { isLightChangeCheckRunning = false }

        await client.updateConfig(config)
        do {
            guard let token = savedChangesToken() else {
                let startTok = try await client.getStartPageToken()
                saveChangesToken(startTok)
                return .noChanges
            }

            let delta = try await client.listChangesSince(pageToken: token, ownDeviceLabel: config.deviceLabel)
            saveChangesToken(delta.newStartPageToken)

            guard delta.hasRelevantChanges else {
                return .noChanges
            }

            var indexDirty = false
            let plan = Self.planTargetedVaultSync(
                index: vaultIndex,
                delta: delta,
                localPDFPathsLower: knownRemotePDFPathsLower,
                syncPDFs: false
            )

            // Persist newly discovered `.ink.d` folders immediately
            for (fid, pdfRel) in plan.newlyDiscoveredInkFolders {
                vaultIndex.inkFolderIDToPDFPath[fid] = pdfRel
                indexDirty = true
            }

            // Record remote updates for ALL changed books so switching tabs or relaunching never misses them!
            let activeLow = relativePath?.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            var activeBookHit = false

            for bookLow in plan.targetedBookPathsLower {
                if let a = activeLow, bookLow == a {
                    activeBookHit = true
                } else if !vaultIndex.pendingRemoteInkPathsLower.contains(bookLow) {
                    vaultIndex.pendingRemoteInkPathsLower.append(bookLow)
                    indexDirty = true
                }
            }

            // Also check active book's direct folder IDs (handles first-time books not yet in vaultIndex)
            if let rel = relativePath, !activeBookHit {
                let inkRel = rel.hasSuffix(".ink.json") ? rel : (rel + ".ink.json")
                var bookFolderIDs = Set<String>()
                if let fid = logStates[inkRel]?.folderId, !fid.isEmpty {
                    bookFolderIDs.insert(fid)
                }
                if let extras = extraFolderCache[inkRel] {
                    for e in extras { bookFolderIDs.insert(e) }
                }
                if !delta.changedParentIDs.isDisjoint(with: bookFolderIDs)
                    || !delta.changedFileIDs.isDisjoint(with: bookFolderIDs)
                    || (bookFolderIDs.isEmpty && !plan.unresolvedInkParentIDs.isEmpty) {
                    activeBookHit = true
                }
            }

            if plan.needsFullVaultScan && !vaultIndex.needsStructureScan {
                vaultIndex.needsStructureScan = true
                indexDirty = true
            }
            if indexDirty {
                saveVaultIndex()
            }

            if activeBookHit {
                return .bookChanged
            }
            return plan.needsFullVaultScan ? .vaultStructureChanged : .noChanges
        } catch {
            return .failed
        }
    }

    private func beginTransferProgress(phase: String, fraction: Double = -1.0) {
        isTransferActive = true
        syncPhaseLabel = phase
        syncProgressText = phase
        syncProgressFraction = fraction
        syncSpeedText = ""
        speedWindowStartAt = Date().timeIntervalSinceReferenceDate
        speedWindowStartBytes = 0
        lastProgressPublishAt = 0
    }

    private func updateTransferProgress(
        phase: String,
        completedBytes: Int64,
        totalBytes: Int64,
        forcePublish: Bool = false
    ) {
        let now = Date().timeIntervalSinceReferenceDate
        if !forcePublish && (now - lastProgressPublishAt) < 0.22 {
            return
        }
        lastProgressPublishAt = now

        let frac: Double = totalBytes > 0
            ? max(0.0, min(1.0, Double(completedBytes) / Double(totalBytes)))
            : -1.0
        syncProgressFraction = frac
        syncPhaseLabel = phase
        syncProgressText = phase

        let dt = now - speedWindowStartAt
        if dt >= 0.4 && completedBytes > speedWindowStartBytes {
            let bps = Double(completedBytes - speedWindowStartBytes) / dt
            if bps >= 1_048_576 {
                syncSpeedText = String(format: "%.1f MB/s", bps / 1_048_576.0)
            } else if bps >= 1024 {
                syncSpeedText = String(format: "%.0f KB/s", bps / 1024.0)
            }
            if dt >= 3.0 {
                speedWindowStartAt = now
                speedWindowStartBytes = completedBytes
            }
        }
    }

    private func endTransferProgress() {
        isTransferActive = false
        syncProgressFraction = 0.0
        syncPhaseLabel = ""
        syncProgressText = ""
        syncSpeedText = ""
    }

    // MARK: - Device Key Codec (100% Compatible with Obsidian Pencil Ink `PENCIL-INK-DEVICE:...`)

    static let deviceKeyPrefix = "PENCIL-INK-DEVICE:"

    private struct DeviceKeyPayload: Codable {
        var v: Int?
        var clientId: String
        var clientSecret: String
        var refreshToken: String?
        var accessToken: String?
        var expiresAt: Double?
        var driveFolder: String?
    }

    func encodeDeviceKey() -> String? {
        let cid = config.clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let csec = config.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cid.isEmpty, !csec.isEmpty else { return nil }
        let payload = DeviceKeyPayload(
            v: 1,
            clientId: cid,
            clientSecret: csec,
            refreshToken: config.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines),
            accessToken: config.accessToken.trimmingCharacters(in: .whitespacesAndNewlines),
            expiresAt: config.expiresAt,
            driveFolder: config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Obsidian Vault"
                : config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard let jsonData = try? JSONEncoder().encode(payload) else { return nil }
        return Self.deviceKeyPrefix + jsonData.base64EncodedString()
    }

    func applyDeviceKey(_ raw: String) -> (ok: Bool, message: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.deviceKeyPrefix) else {
            return (false, "Invalid Device Key. Make sure it starts with PENCIL-INK-DEVICE:")
        }
        let b64 = String(trimmed.dropFirst(Self.deviceKeyPrefix.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
              let parsed = try? JSONDecoder().decode(DeviceKeyPayload.self, from: data) else {
            return (false, "Could not decode Device Key. Copy the entire key again from Obsidian.")
        }
        let cid = parsed.clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let csec = parsed.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cid.isEmpty, !csec.isEmpty else {
            return (false, "Device Key is missing Client ID or Client Secret.")
        }

        config.clientId = cid
        config.clientSecret = csec
        if let rt = parsed.refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines), !rt.isEmpty {
            config.refreshToken = rt
            config.accessToken = (parsed.accessToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.expiresAt = parsed.expiresAt ?? 0
        }
        if let df = parsed.driveFolder?.trimmingCharacters(in: .whitespacesAndNewlines), !df.isEmpty {
            config.driveFolder = df
        }
        lastError = ""
        folderCheckAt.removeAll()
        extraFolderCache.removeAll()
        resolvedPathCache.removeAll()
        clearChangesToken()
        clearVaultIndex()
        saveConfig()
        if config.isConnected {
            visualState = .ok
            statusText = "Connected"
            return (true, "Device linked & Google Drive connected! Folder: \(config.driveFolder)")
        } else {
            return (true, "Google app credentials imported! Tap Open Google Sign-In below to finish connecting.")
        }
    }

    func verifyDriveConnection() async -> (ok: Bool, message: String) {
        guard config.isConnected else {
            return (false, "Not signed in to Google Drive yet.")
        }
        await client.updateConfig(config)
        visualState = .syncing
        statusText = "Checking Drive…"
        do {
            _ = try await client.resolveRootFolderID()
            lastError = ""
            visualState = .ok
            statusText = "Synced"
            return (true, "Connected to Google Drive folder \"\(config.driveFolder)\"!")
        } catch {
            lastError = error.localizedDescription
            if let de = error as? DriveClientError, de.isFatalAuth {
                visualState = .disconnected
                statusText = "Sign-In Expired"
            } else {
                visualState = .error
                statusText = "Sync Error"
            }
            return (false, "Connection check failed: \(error.localizedDescription)")
        }
    }

    func beginOAuth() -> (url: URL, verifier: String)? {
        saveConfig()
        guard !config.clientId.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return GoogleDriveClient.beginAuth(clientId: config.clientId)
    }

    func finishOAuth(pasted: String, verifier: String) async throws {
        saveConfig()
        let updated = try await client.finishAuth(pasted: pasted, verifier: verifier)
        config = updated
        lastError = ""
        saveConfig()
        visualState = .ok
        statusText = "Synced"
    }

    func formatBytes(_ bytes: Int64) -> String {
        let b = max(0, Double(bytes))
        if b < 1024 { return "\(Int(b)) B" }
        if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024.0) }
        return String(format: "%.2f MB", b / 1_048_576.0)
    }

    // MARK: - Fast Debounced Auto-Push & Live Book Sync

    func cancelScheduledSync(for relativePath: String) {
        let inkRelPath = relativePath.hasSuffix(".ink.json") ? relativePath : (relativePath + ".ink.json")
        debounceTimers[inkRelPath]?.cancel()
        debounceTimers.removeValue(forKey: inkRelPath)
    }

    func scheduleBookSync(
        pdfURL: URL,
        relativePath: String,
        delaySeconds: TimeInterval = 1.6,
        localDocProvider: @escaping () -> InkDocument,
        onMerged: @escaping (InkDocument) -> Void
    ) {
        guard config.isConnected, config.autoSync, isSmartSyncEnabled() else { return }
        let inkRelPath = relativePath.hasSuffix(".ink.json") ? relativePath : (relativePath + ".ink.json")
        debounceTimers[inkRelPath]?.cancel()

        let now = Date()
        let firstDirty = firstDirtyAt[inkRelPath] ?? now
        if firstDirtyAt[inkRelPath] == nil { firstDirtyAt[inkRelPath] = now }
        let elapsedSinceFirst = now.timeIntervalSince(firstDirty)
        let effectiveDelay: TimeInterval = (elapsedSinceFirst >= 8.0) ? 0.35 : max(0.2, delaySeconds)

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.debounceTimers.removeValue(forKey: inkRelPath)
            self.firstDirtyAt.removeValue(forKey: inkRelPath)
            if self.activeSyncTasks[inkRelPath] != nil {
                self.pendingFollowups[inkRelPath] = PendingFollowup(
                    pdfURL: pdfURL,
                    relativePath: relativePath,
                    localDocProvider: localDocProvider,
                    onMerged: onMerged
                )
                return
            }
            let localDoc = localDocProvider()
            Task { @MainActor in
                if let (merged, changed) = await self.syncBook(
                    pdfURL: pdfURL,
                    relativePath: relativePath,
                    localDoc: localDoc,
                    forceFolderScan: false,
                    pushOnly: true,
                    silent: true
                ), changed {
                    onMerged(merged)
                }
            }
        }
        debounceTimers[inkRelPath] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + effectiveDelay, execute: item)
    }

    /// Translates a local PDF rename to Google Drive (renaming `<Book.pdf.ink.d>`, `<Book.pdf>`, and `<Book.pdf.ink.json>` if present)
    /// and migrates the local CRDT log state so other devices & Obsidian seamlessly follow the rename without duplicating strokes.
    @discardableResult
    func renameBookOnDrive(oldRelativePath: String, newRelativePath: String) async -> Bool {
        let oldInk = oldRelativePath.hasSuffix(".ink.json") ? oldRelativePath : (oldRelativePath + ".ink.json")
        let newInk = newRelativePath.hasSuffix(".ink.json") ? newRelativePath : (newRelativePath + ".ink.json")
        if oldInk == newInk { return true }

        // 1. Cancel any pending timers for the old path & migrate local CRDT log state file
        debounceTimers[oldInk]?.cancel()
        debounceTimers.removeValue(forKey: oldInk)
        pendingFollowups.removeValue(forKey: oldInk)

        let oldStateURL = logStateURL(for: oldInk)
        let oldGzURL = bookCacheURL(for: oldInk)
        var migratedState = logStates.removeValue(forKey: oldInk)
        var migratedSeen = logSeen.removeValue(forKey: oldInk)
        if migratedState == nil,
           let loaded = await readPersistedBookCacheOffMain(gzURL: oldGzURL, legacyURL: oldStateURL) {
            migratedState = loaded.0
            migratedSeen = loaded.1
        }
        if let st = migratedState {
            logStates[newInk] = st
            if let seenVal = migratedSeen { logSeen[newInk] = seenVal }
            saveBookCache(st: st, seen: migratedSeen ?? [:], for: newInk)
        }
        logIOQueue.async {
            try? FileManager.default.removeItem(at: oldStateURL)
            try? FileManager.default.removeItem(at: oldGzURL)
        }

        if let extra = extraFolderCache.removeValue(forKey: oldInk) {
            extraFolderCache[newInk] = extra
        }
        folderCheckAt.removeValue(forKey: oldInk)
        resolvedPathCache.removeValue(forKey: oldInk)

        guard config.isConnected else { return false }

        let oldPDFName = (oldRelativePath as NSString).lastPathComponent
        let newPDFName = (newRelativePath as NSString).lastPathComponent
        let oldInkName = (oldInk as NSString).lastPathComponent
        let newInkName = (newInk as NSString).lastPathComponent
        let oldFolderName = oldInkName.hasSuffix(".json") ? String(oldInkName.dropLast(5)) + ".d" : oldInkName + ".d"
        let newFolderName = newInkName.hasSuffix(".json") ? String(newInkName.dropLast(5)) + ".d" : newInkName + ".d"
        let dir = (oldRelativePath as NSString).deletingLastPathComponent
        let cleanDir = (dir == "." || dir == "/") ? "" : dir

        await client.updateConfig(config)
        visualState = .syncing
        statusText = "Renaming on Drive…"

        do {
            let rootID = try await client.resolveRootFolderID()
            var parentIDs = Set<String>()
            var renamedAny = false

            // Rename all matching `<OldBook.pdf.ink.d>` folders under sync root
            var folderIDsToRename = Set<String>()
            if let cachedID = migratedState?.folderId, !cachedID.isEmpty {
                folderIDsToRename.insert(cachedID)
            }
            let foundFolders = try await client.findFoldersNamed(oldFolderName)
            for f in foundFolders {
                if let _ = try await client.resolvePathUnderRoot(folder: f, rootID: rootID) {
                    folderIDsToRename.insert(f.id)
                    if let pid = f.parents?.first { parentIDs.insert(pid) }
                }
            }
            for fid in folderIDsToRename {
                if let meta = try? await client.getFile(id: fid), let pid = meta.parents?.first {
                    parentIDs.insert(pid)
                }
                _ = try await client.renameFile(fileID: fid, newName: newFolderName)
                renamedAny = true
            }

            // Also resolve parent directory by path in case the PDF exists on Drive even without an `.ink.d` folder yet
            if parentIDs.isEmpty {
                if cleanDir.isEmpty {
                    parentIDs.insert(rootID)
                } else {
                    let segments = cleanDir.split(separator: "/").map(String.init)
                    var cur = rootID
                    var ok = true
                    for seg in segments {
                        let matches = try await client.findChildren(parentID: cur, name: seg, mimeType: GoogleDriveClient.folderMime)
                        if let first = matches.sorted(by: { $0.id < $1.id }).first {
                            cur = first.id
                        } else {
                            ok = false
                            break
                        }
                    }
                    if ok { parentIDs.insert(cur) }
                }
            }

            // Rename `<OldBook.pdf>` and legacy `<OldBook.pdf.ink.json>` inside the Drive parent directory
            for pid in parentIDs {
                let pdfMatches = try await client.findChildren(parentID: pid, name: oldPDFName)
                for f in pdfMatches {
                    _ = try await client.renameFile(fileID: f.id, newName: newPDFName)
                    renamedAny = true
                }
                let legacyInkMatches = try await client.findChildren(parentID: pid, name: oldInkName)
                for f in legacyInkMatches {
                    _ = try await client.renameFile(fileID: f.id, newName: newInkName)
                    renamedAny = true
                }
            }

            lastError = ""
            visualState = .ok
            statusText = "Synced"
            if renamedAny {
                knownRemotePDFPathsLower.remove(oldRelativePath.lowercased())
                knownRemotePDFPathsLower.insert(newRelativePath.lowercased())
                for (fid, path) in vaultIndex.inkFolderIDToPDFPath where path.lowercased() == oldRelativePath.lowercased() {
                    vaultIndex.inkFolderIDToPDFPath[fid] = newRelativePath
                }
                saveVaultIndex()
                lastSyncedAt = Date()
            }
            return renamedAny
        } catch {
            lastError = error.localizedDescription
            visualState = .error
            statusText = "Sync Error"
            return false
        }
    }

    /// Server-side 0-byte move of a PDF, its `.ink.d` folder, and any legacy `.ink.json` into a new Drive folder,
    /// while migrating the local `.sync.gz` CRDT cache so neither device ever re-uploads or duplicates strokes!
    @discardableResult
    func moveBookOnDrive(oldRelativePath: String, newRelativePath: String) async -> Bool {
        let cleanOld = oldRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanNew = newRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanOld.lowercased() == cleanNew.lowercased() { return true }

        let oldInk = cleanOld.hasSuffix(".ink.json") ? cleanOld : (cleanOld + ".ink.json")
        let newInk = cleanNew.hasSuffix(".ink.json") ? cleanNew : (cleanNew + ".ink.json")
        debounceTimers[oldInk]?.cancel()
        debounceTimers.removeValue(forKey: oldInk)
        pendingFollowups.removeValue(forKey: oldInk)
        await migrateLocalLogState(from: cleanOld, to: cleanNew)

        guard config.isConnected, isOnline else { return false }

        let oldRawDir = (cleanOld as NSString).deletingLastPathComponent
        let oldDir = (oldRawDir == "." || oldRawDir == "/") ? "" : oldRawDir
        let newRawDir = (cleanNew as NSString).deletingLastPathComponent
        let newDir = (newRawDir == "." || newRawDir == "/") ? "" : newRawDir
        let pdfName = (cleanOld as NSString).lastPathComponent
        let inkFolderName = pdfName + ".ink.d"
        let legacyInkName = pdfName + ".ink.json"

        await client.updateConfig(config)
        visualState = .syncing
        statusText = "Moving on Drive…"

        do {
            let rootID = try await client.resolveRootFolderID()
            let destParentID = try await client.ensureRemoteDir(relativeDir: newDir)
            var movedAny = false

            // 1. Move `<Book.pdf>` and legacy `<Book.pdf.ink.json>` if present in old Drive directory
            if let oldParentID = try await client.lookupRemoteDir(relativeDir: oldDir), oldParentID != destParentID {
                let pdfMatches = try await client.findChildren(parentID: oldParentID, name: pdfName)
                for f in pdfMatches {
                    _ = try await client.moveFile(fileID: f.id, toParentID: destParentID, currentParents: f.parents)
                    movedAny = true
                }
                let legacyMatches = try await client.findChildren(parentID: oldParentID, name: legacyInkName)
                for f in legacyMatches {
                    _ = try await client.moveFile(fileID: f.id, toParentID: destParentID, currentParents: f.parents)
                    movedAny = true
                }
            }

            // 2. Move matching `<Book.pdf.ink.d>` folder(s)
            var inkFolderIDs = Set<String>()
            if let cachedID = logStates[newInk]?.folderId, !cachedID.isEmpty {
                inkFolderIDs.insert(cachedID)
            }
            let foundInk = try await client.findFoldersNamed(inkFolderName)
            let expectedOldSuffix = (cleanOld + ".ink.d").lowercased()
            for f in foundInk {
                if let resolved = try await client.resolvePathUnderRoot(folder: f, rootID: rootID) {
                    let lowRes = resolved.lowercased()
                    if lowRes == expectedOldSuffix || lowRes.hasSuffix("/" + expectedOldSuffix) {
                        inkFolderIDs.insert(f.id)
                    }
                }
            }
            for fid in inkFolderIDs {
                _ = try await client.moveFile(fileID: fid, toParentID: destParentID)
                movedAny = true
            }

            knownRemotePDFPathsLower.remove(cleanOld.lowercased())
            knownRemotePDFPathsLower.insert(cleanNew.lowercased())
            for (fid, path) in vaultIndex.inkFolderIDToPDFPath where path.lowercased() == cleanOld.lowercased() {
                vaultIndex.inkFolderIDToPDFPath[fid] = cleanNew
            }
            saveVaultIndex()
            lastError = ""
            visualState = .ok
            statusText = "Synced"
            if movedAny { lastSyncedAt = Date() }
            return movedAny
        } catch {
            lastError = error.localizedDescription
            visualState = .error
            statusText = "Sync Error"
            return false
        }
    }

    func syncBook(
        pdfURL: URL,
        relativePath: String,
        localDoc: InkDocument,
        forceFolderScan: Bool = false,
        pushOnly: Bool = false,
        silent: Bool = false
    ) async -> (InkDocument, Bool)? {
        guard config.isConnected else { return nil }
        if !isOnline {
            if localDoc.hasAnyContent { markBookPendingOffline(relativePath) }
            return nil
        }
        let inkRelPath = relativePath.hasSuffix(".ink.json") ? relativePath : (relativePath + ".ink.json")
        if let running = activeSyncTasks[inkRelPath] {
            if let res = try? await running.value {
                return (res.0, res.1)
            }
            return nil
        }

        if !silent {
            visualState = .syncing
            activeBookName = pdfURL.deletingPathExtension().lastPathComponent
            statusText = "Syncing \(activeBookName)…"
        }

        let currentCfg = config
        let task = Task<(InkDocument, Bool, Bool), Error> { [weak self] in
            guard let self else { throw DriveClientError.notConnected }
            await self.client.updateConfig(currentCfg)
            return try await self.performBookSync(
                pdfURL: pdfURL,
                inkRelPath: inkRelPath,
                localDoc: localDoc,
                forceFolderScan: forceFolderScan,
                pushOnly: pushOnly,
                silent: silent
            )
        }
        activeSyncTasks[inkRelPath] = task

        do {
            let result = try await task.value
            activeSyncTasks.removeValue(forKey: inkRelPath)
            clearBookPendingFlags(relativePath)
            let didTransfer = result.2
            if didTransfer || !silent {
                let totals = await client.getTransferTotals()
                sessionBytesUp = totals.up
                sessionBytesDown = totals.down
                if didTransfer {
                    sessionBooksSynced += 1
                    lastSyncedAt = Date()
                }
                lastError = ""
                if activeSyncTasks.isEmpty {
                    activeBookName = ""
                    if visualState != .ok { visualState = .ok }
                    if statusText != "Synced" { statusText = "Synced" }
                }
            } else if visualState == .error {
                lastError = ""
                visualState = .ok
                statusText = "Synced"
            }
            // If new strokes arrived while this sync was in flight, push them immediately via 1-request fast path!
            if let next = pendingFollowups.removeValue(forKey: inkRelPath) {
                Task { @MainActor in
                    let latestDoc = next.localDocProvider()
                    if let (merged, changed) = await self.syncBook(
                        pdfURL: next.pdfURL,
                        relativePath: next.relativePath,
                        localDoc: latestDoc,
                        forceFolderScan: false,
                        pushOnly: true,
                        silent: true
                    ), changed {
                        next.onMerged(merged)
                    }
                }
            }
            return (result.0, result.1)
        } catch {
            activeSyncTasks.removeValue(forKey: inkRelPath)
            pendingFollowups.removeValue(forKey: inkRelPath)
            if localDoc.hasAnyContent { markBookPendingOffline(relativePath) }
            if !isOnline {
                if activeSyncTasks.isEmpty {
                    activeBookName = ""
                    statusText = "Offline"
                }
                return nil
            }
            lastError = error.localizedDescription
            activeBookName = ""
            if let de = error as? DriveClientError, de.isFatalAuth {
                visualState = .disconnected
                statusText = "Sign-In Expired"
            } else {
                visualState = .error
                statusText = "Sync Error"
            }
            return nil
        }
    }

    func syncAllAnnotatedBooks(vault: VaultManager) async {
        _ = await syncVault(vault: vault, force: true)
    }

    /// Uploads newly created or imported local PDFs sequentially in **8 MB resumable chunks**.
    func uploadNewBookToDrive(pdfURL: URL, relativePath: String) {
        guard config.isConnected, config.autoSync, config.syncPDFs else { return }
        let cleanRel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !pendingSingleUploads.contains(where: { $0.relativePath.lowercased() == cleanRel.lowercased() }) {
            pendingSingleUploads.append((pdfURL, cleanRel))
        }
        guard activeSingleUploadTask == nil else { return }

        activeSingleUploadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.activeSingleUploadTask = nil }
            while !self.pendingSingleUploads.isEmpty {
                if Task.isCancelled { break }
                let next = self.pendingSingleUploads.removeFirst()
                let currentCfg = self.config
                await self.client.updateConfig(currentCfg)
                let rawDir = (next.relativePath as NSString).deletingLastPathComponent
                let dir = (rawDir == "." || rawDir == "/") ? "" : rawDir
                let fileName = (next.relativePath as NSString).lastPathComponent
                do {
                    self.visualState = .syncing
                    self.statusText = "Uploading…"
                    self.beginTransferProgress(phase: "↑ Uploading \(fileName)…", fraction: 0.0)
                    let parentID = try await self.client.ensureRemoteDir(relativeDir: dir)
                    let existing = try await self.client.findChildren(parentID: parentID, name: fileName)
                    if existing.isEmpty {
                        _ = try await self.client.uploadPDFFileChunked(
                            fileURL: next.pdfURL,
                            name: fileName,
                            parentID: parentID,
                            resumeKey: next.relativePath
                        ) { [weak self] upBytes, totBytes in
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                let label = "↑ \(fileName) · \(self.formatBytes(upBytes)) / \(self.formatBytes(totBytes))"
                                self.updateTransferProgress(phase: label, completedBytes: upBytes, totalBytes: totBytes)
                            }
                        }
                    }
                    self.knownRemotePDFPathsLower.insert(next.relativePath.lowercased())
                    self.saveVaultIndex()
                    let sidecar = InkDocument.sidecarURL(for: next.pdfURL)
                    if FileManager.default.fileExists(atPath: sidecar.path) {
                        let local = await Task.detached(priority: .utility) { InkDocument.load(for: next.pdfURL) }.value
                        _ = await self.syncBook(pdfURL: next.pdfURL, relativePath: next.relativePath, localDoc: local, forceFolderScan: true)
                    }
                    let totals = await self.client.getTransferTotals()
                    self.sessionBytesUp = totals.up
                    self.sessionBytesDown = totals.down
                    self.lastSyncedAt = Date()
                    self.lastError = ""
                    self.endTransferProgress()
                    self.visualState = .ok
                    self.statusText = "Synced"
                } catch DriveClientError.cancelled {
                    self.pendingSingleUploads.removeAll()
                    self.endTransferProgress()
                    self.visualState = .ok
                    self.statusText = "Paused (Resumable)"
                    break
                } catch is CancellationError {
                    self.pendingSingleUploads.removeAll()
                    self.endTransferProgress()
                    self.visualState = .ok
                    self.statusText = "Paused (Resumable)"
                    break
                } catch {
                    self.endTransferProgress()
                    self.lastError = error.localizedDescription
                    self.visualState = .error
                    self.statusText = "Sync Error"
                }
            }
        }
    }

    // MARK: - `.PencilInk-Trash` 120-Day Deletion Sync (Files, Journals, & Folders)

    private func loadTrashManifest(trashFolderID: String) async throws -> TrashManifest {
        let matches = try await client.findChildren(parentID: trashFolderID, name: ".trash-manifest.json")
        guard let meta = matches.first else {
            cachedTrashManifestFileID = nil
            cachedTrashManifestMD5 = ""
            cachedTrashManifest = TrashManifest()
            return cachedTrashManifest
        }
        cachedTrashManifestFileID = meta.id
        let rev = "\(meta.md5Checksum ?? "")|\(meta.modifiedTime ?? "")"
        if !rev.isEmpty && rev == cachedTrashManifestMD5 {
            return cachedTrashManifest
        }
        let raw = try await client.download(fileID: meta.id)
        let decoded = (try? JSONDecoder().decode(TrashManifest.self, from: raw)) ?? TrashManifest()
        cachedTrashManifest = decoded
        cachedTrashManifestMD5 = rev
        return decoded
    }

    private func saveTrashManifest(_ manifest: TrashManifest, trashFolderID: String) async throws {
        let cutoffMs = Int64(Date().timeIntervalSince1970 * 1000) - Int64(GoogleDriveClient.trashRetentionDays) * 86_400_000
        var pruned = manifest
        pruned.entries = pruned.entries.filter { $0.value.deletedAtMs > cutoffMs }

        let payload = try JSONEncoder().encode(pruned)
        let uploaded = try await client.uploadMultipart(
            fileID: cachedTrashManifestFileID,
            name: ".trash-manifest.json",
            parentID: trashFolderID,
            payload: payload
        )
        cachedTrashManifestFileID = uploaded.id
        cachedTrashManifestMD5 = "\(uploaded.md5Checksum ?? "")|\(uploaded.modifiedTime ?? "")"
        cachedTrashManifest = pruned
    }

    private func cleanupLocalLogState(forPDFRelativePath relPath: String) {
        let inkRel = relPath.hasSuffix(".ink.json") ? relPath : (relPath + ".ink.json")
        debounceTimers[inkRel]?.cancel()
        debounceTimers.removeValue(forKey: inkRel)
        firstDirtyAt.removeValue(forKey: inkRel)
        pendingFollowups.removeValue(forKey: inkRel)
        logStates.removeValue(forKey: inkRel)
        logSeen.removeValue(forKey: inkRel)
        logCacheLRU.removeAll { $0 == inkRel }
        folderCheckAt.removeValue(forKey: inkRel)
        extraFolderCache.removeValue(forKey: inkRel)
        resolvedPathCache.removeValue(forKey: inkRel)
        let legacyURL = logStateURL(for: inkRel)
        let gzURL = bookCacheURL(for: inkRel)
        logIOQueue.async {
            try? FileManager.default.removeItem(at: legacyURL)
            try? FileManager.default.removeItem(at: gzURL)
        }
    }

    private func readPersistedBookCacheOffMain(gzURL: URL, legacyURL: URL) async -> (BookLogState, [String: RemoteLogEntry]?)? {
        await withCheckedContinuation { cont in
            logIOQueue.async {
                if let gzData = try? Data(contentsOf: gzURL) {
                    let raw = WireCodec.isGzip(gzData) ? ((try? WireCodec.gzipDecompress(gzData)) ?? gzData) : gzData
                    if let bundle = try? JSONDecoder().decode(PersistedBookCache.self, from: raw) {
                        cont.resume(returning: (bundle.state, bundle.seen))
                        return
                    }
                }
                if let data = try? Data(contentsOf: legacyURL),
                   let decoded = try? JSONDecoder().decode(BookLogState.self, from: data) {
                    cont.resume(returning: (decoded, nil))
                    return
                }
                cont.resume(returning: nil)
            }
        }
    }

    private func migrateLocalLogState(from oldRelPath: String, to newRelPath: String) async {
        let oldInk = oldRelPath.hasSuffix(".ink.json") ? oldRelPath : (oldRelPath + ".ink.json")
        let newInk = newRelPath.hasSuffix(".ink.json") ? newRelPath : (newRelPath + ".ink.json")
        guard oldInk != newInk else { return }
        let oldURL = logStateURL(for: oldInk)
        let oldGz = bookCacheURL(for: oldInk)
        var state = logStates.removeValue(forKey: oldInk)
        var seenVal = logSeen.removeValue(forKey: oldInk)
        if state == nil,
           let loaded = await readPersistedBookCacheOffMain(gzURL: oldGz, legacyURL: oldURL) {
            state = loaded.0
            seenVal = loaded.1
        }
        if let st = state {
            logStates[newInk] = st
            if let sv = seenVal { logSeen[newInk] = sv }
            saveBookCache(st: st, seen: seenVal ?? [:], for: newInk)
        }
        logIOQueue.async {
            try? FileManager.default.removeItem(at: oldURL)
            try? FileManager.default.removeItem(at: oldGz)
        }
        folderCheckAt.removeValue(forKey: oldInk)
        extraFolderCache.removeValue(forKey: oldInk)
        resolvedPathCache.removeValue(forKey: oldInk)
    }

    @discardableResult
    func deleteFileOnDrive(relativePath: String) async -> Bool {
        let cleanRel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        cleanupLocalLogState(forPDFRelativePath: cleanRel)
        knownRemotePDFPathsLower.remove(cleanRel.lowercased())
        vaultIndex.inkFolderIDToPDFPath = vaultIndex.inkFolderIDToPDFPath.filter { $0.value.lowercased() != cleanRel.lowercased() }
        clearBookPendingFlags(cleanRel)
        saveVaultIndex()

        guard config.isConnected else { return false }
        await client.updateConfig(config)
        visualState = .syncing
        statusText = "Moving to Drive Trash…"
        beginTransferProgress(phase: "Moving \((cleanRel as NSString).lastPathComponent) to Trash…", fraction: -1.0)

        let rawDir = (cleanRel as NSString).deletingLastPathComponent
        let dir = (rawDir == "." || rawDir == "/") ? "" : rawDir
        let pdfName = (cleanRel as NSString).lastPathComponent
        let inkFolderName = pdfName + ".ink.d"
        let legacyInkName = pdfName + ".ink.json"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        do {
            let rootID = try await client.resolveRootFolderID()
            let trashID = try await client.ensureTrashFolderID()
            var movedAny = false

            if let parentID = try await client.lookupRemoteDir(relativeDir: dir) {
                let pdfs = try await client.findChildren(parentID: parentID, name: pdfName)
                for f in pdfs {
                    _ = try await client.moveItemToTrashFolder(
                        fileID: f.id,
                        currentParents: f.parents,
                        trashFolderID: trashID,
                        originalPath: cleanRel,
                        kind: "file",
                        deletedAtMs: nowMs
                    )
                    movedAny = true
                }
                let legacyInks = try await client.findChildren(parentID: parentID, name: legacyInkName)
                for f in legacyInks {
                    _ = try await client.moveItemToTrashFolder(
                        fileID: f.id,
                        currentParents: f.parents,
                        trashFolderID: trashID,
                        originalPath: cleanRel + ".ink.json",
                        kind: "file",
                        deletedAtMs: nowMs
                    )
                    movedAny = true
                }
            }

            let inkFolders = try await client.findFoldersNamed(inkFolderName)
            for f in inkFolders {
                if let resolved = try await client.resolvePathUnderRoot(folder: f, rootID: rootID) {
                    let expectedSuffix = cleanRel + ".ink.d"
                    if resolved.lowercased() == expectedSuffix.lowercased() || resolved.lowercased().hasSuffix("/" + expectedSuffix.lowercased()) || dir.isEmpty {
                        _ = try await client.moveItemToTrashFolder(
                            fileID: f.id,
                            currentParents: f.parents,
                            trashFolderID: trashID,
                            originalPath: resolved,
                            kind: "inkFolder",
                            deletedAtMs: nowMs
                        )
                        movedAny = true
                    }
                }
            }

            var manifest = try await loadTrashManifest(trashFolderID: trashID)
            manifest.entries[cleanRel.lowercased()] = TrashManifestEntry(
                relativePath: cleanRel,
                kind: "file",
                deletedAtMs: nowMs,
                device: config.deviceLabel
            )
            try await saveTrashManifest(manifest, trashFolderID: trashID)
            trashedItemsCount = max(trashedItemsCount + (movedAny ? 1 : 0), manifest.entries.count)

            lastError = ""
            lastSyncedAt = Date()
            endTransferProgress()
            visualState = .ok
            statusText = "Synced"
            return true
        } catch {
            endTransferProgress()
            lastError = error.localizedDescription
            visualState = .error
            statusText = "Sync Error"
            return false
        }
    }

    @discardableResult
    func deleteFolderOnDrive(relativeFolderPath: String, containedPDFRelativePaths: [String]) async -> Bool {
        let cleanDir = relativeFolderPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanDir.isEmpty else { return false }

        for pdfRel in containedPDFRelativePaths {
            cleanupLocalLogState(forPDFRelativePath: pdfRel)
            knownRemotePDFPathsLower.remove(pdfRel.lowercased())
        }

        guard config.isConnected else { return false }
        await client.updateConfig(config)
        visualState = .syncing
        statusText = "Moving folder to Trash…"
        beginTransferProgress(phase: "Moving folder \((cleanDir as NSString).lastPathComponent) to Trash…", fraction: -1.0)

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        do {
            let trashID = try await client.ensureTrashFolderID()
            if let folderID = try await client.lookupRemoteDir(relativeDir: cleanDir) {
                _ = try await client.moveItemToTrashFolder(
                    fileID: folderID,
                    currentParents: nil,
                    trashFolderID: trashID,
                    originalPath: cleanDir,
                    kind: "folder",
                    deletedAtMs: nowMs
                )
                await client.invalidateFolderCaches()
            }

            var manifest = try await loadTrashManifest(trashFolderID: trashID)
            manifest.entries["folder:\(cleanDir.lowercased())"] = TrashManifestEntry(
                relativePath: cleanDir,
                kind: "folder",
                deletedAtMs: nowMs,
                device: config.deviceLabel
            )
            for pdfRel in containedPDFRelativePaths {
                let c = pdfRel.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                manifest.entries[c.lowercased()] = TrashManifestEntry(
                    relativePath: c,
                    kind: "file",
                    deletedAtMs: nowMs,
                    device: config.deviceLabel
                )
            }
            try await saveTrashManifest(manifest, trashFolderID: trashID)
            trashedItemsCount = max(trashedItemsCount + 1, manifest.entries.count)

            lastError = ""
            lastSyncedAt = Date()
            endTransferProgress()
            visualState = .ok
            statusText = "Synced"
            return true
        } catch {
            endTransferProgress()
            lastError = error.localizedDescription
            visualState = .error
            statusText = "Sync Error"
            return false
        }
    }

    @discardableResult
    func purgeExpiredDriveTrash(force: Bool = false) async -> (purged: Int, remaining: Int) {
        guard config.isConnected else { return (0, 0) }
        let lastRun = UserDefaults.standard.double(forKey: lastTrashPurgeKey)
        let nowSec = Date().timeIntervalSince1970
        if !force && lastRun > 0 && (nowSec - lastRun) < 86_400 {
            return (0, trashedItemsCount)
        }
        await client.updateConfig(config)
        do {
            let res = try await client.purgeExpiredTrash(retentionDays: GoogleDriveClient.trashRetentionDays)
            UserDefaults.standard.set(nowSec, forKey: lastTrashPurgeKey)
            trashedItemsCount = res.remaining
            return res
        } catch {
            return (0, trashedItemsCount)
        }
    }

    @discardableResult
    func emptyDriveTrashNow() async -> Int {
        guard config.isConnected else { return 0 }
        await client.updateConfig(config)
        visualState = .syncing
        statusText = "Emptying Drive Trash…"
        beginTransferProgress(phase: "Emptying Drive Trash…", fraction: -1.0)
        do {
            let removed = try await client.emptyTrashFolder()
            trashedItemsCount = 0
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastTrashPurgeKey)
            endTransferProgress()
            visualState = .ok
            statusText = "Synced"
            return removed
        } catch {
            endTransferProgress()
            lastError = error.localizedDescription
            visualState = .error
            statusText = "Sync Error"
            return 0
        }
    }

    @discardableResult
    func syncVault(
        vault: VaultManager,
        force: Bool = false
    ) async -> (downloadedPDFs: Int, uploadedPDFs: Int, syncedBooks: Int) {
        guard config.isConnected, vault.vaultURL != nil, isOnline else {
            return (0, 0, 0)
        }
        if !force {
            guard config.autoSync, isSmartSyncEnabled() else {
                return (0, 0, 0)
            }
            let minInterval: TimeInterval = 45.0 * PowerGovernor.shared.budget.syncIntervalMultiplier
            if let last = lastVaultSyncAt, Date().timeIntervalSince(last) < minInterval {
                return (0, 0, 0)
            }
        }
        if let existingTask = activeVaultSyncTask {
            return await existingTask.value
        }

        let task = Task<(downloadedPDFs: Int, uploadedPDFs: Int, syncedBooks: Int), Never> { @MainActor [weak self] in
            guard let self else { return (0, 0, 0) }
            self.isSyncingVault = true
            self.visualState = .syncing
            self.statusText = "Checking Drive…"
            self.beginTransferProgress(phase: "Checking Google Drive…", fraction: -1.0)
            self.lastError = ""
            defer {
                self.isSyncingVault = false
                self.endTransferProgress()
                self.lastVaultSyncAt = Date()
            }

            var downloadedCount = 0
            var uploadedCount = 0
            var syncedAnnotationsCount = 0

            do {
                try Task.checkCancellation()
                await self.client.updateConfig(self.config)

                // FAST LAUNCH / INCREMENTAL PATH: 1-call `changes.list` routed via persisted `vaultIndex` (0 tree scans!)
                if !force, let savedToken = self.savedChangesToken(), self.vaultIndex.isValid {
                    await vault.refreshPDFListAsync()
                    let localByLower: [String: PDFItem] = Dictionary(
                        vault.pdfs.map { ($0.relativePath.lowercased(), $0) },
                        uniquingKeysWith: { a, _ in a }
                    )
                    let localPathsLower = Set(localByLower.keys)

                    var deltaOpt: DriveChangeDelta? = nil
                    do {
                        deltaOpt = try await self.client.listChangesSince(pageToken: savedToken, ownDeviceLabel: self.config.deviceLabel)
                    } catch DriveClientError.apiError(let status, _) where status == 400 || status == 410 {
                        // Invalid/reset token -> clear token and fall through to clean full reconcile
                        self.clearChangesToken()
                    } catch {
                        throw error
                    }

                    if let delta = deltaOpt {
                        var plan = Self.planTargetedVaultSync(
                            index: self.vaultIndex,
                            delta: delta,
                            localPDFPathsLower: localPathsLower,
                            syncPDFs: self.config.syncPDFs
                        )

                        // Register any newly discovered `.ink.d` folders inside known vault dirs
                        for (fid, pdfRel) in plan.newlyDiscoveredInkFolders {
                            self.vaultIndex.inkFolderIDToPDFPath[fid] = pdfRel
                        }

                        // Resolve any unmapped shard parent IDs (1 tiny `files.get` each) so we still skip full tree scan!
                        if !plan.needsFullVaultScan && !plan.unresolvedInkParentIDs.isEmpty {
                            let rootID = self.vaultIndex.rootFolderID
                            for pid in plan.unresolvedInkParentIDs {
                                if let meta = try? await self.client.getFile(id: pid),
                                   meta.mimeType == GoogleDriveClient.folderMime,
                                   meta.name.hasSuffix(".ink.d"),
                                   let rel = try? await self.client.resolvePathUnderRoot(folder: meta, rootID: rootID) {
                                    let remotePDFRel = String(rel.dropLast(6))
                                    let stripP = self.vaultIndex.remoteStripPrefix
                                    let extraP = self.vaultIndex.localExtraPrefix
                                    let alignedLocal: String
                                    if !stripP.isEmpty && remotePDFRel.lowercased().hasPrefix(stripP.lowercased()) {
                                        alignedLocal = String(remotePDFRel.dropFirst(stripP.count))
                                    } else if !extraP.isEmpty {
                                        alignedLocal = extraP + remotePDFRel
                                    } else {
                                        alignedLocal = remotePDFRel
                                    }
                                    self.vaultIndex.inkFolderIDToPDFPath[pid] = alignedLocal
                                    plan.targetedBookPathsLower.insert(alignedLocal.lowercased())
                                }
                            }
                        }

                        if !plan.needsFullVaultScan {
                            // 1. Upload any brand-new local PDFs directly without scanning the whole Drive tree!
                            if self.config.syncPDFs && !plan.untrackedLocalPDFPathsLower.isEmpty {
                                let newLocalItems = plan.untrackedLocalPDFPathsLower.compactMap { localByLower[$0] }
                                let stripP = self.vaultIndex.remoteStripPrefix
                                let extraP = self.vaultIndex.localExtraPrefix
                                for (idx, item) in newLocalItems.enumerated() {
                                    try Task.checkCancellation()
                                    let trimmed = item.relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                                    let remRel: String
                                    if !extraP.isEmpty && trimmed.lowercased().hasPrefix(extraP.lowercased()) {
                                        remRel = String(trimmed.dropFirst(extraP.count))
                                    } else if !stripP.isEmpty {
                                        remRel = stripP + trimmed
                                    } else {
                                        remRel = trimmed
                                    }
                                    let rawDir = (remRel as NSString).deletingLastPathComponent
                                    let dir = (rawDir == "." || rawDir == "/") ? "" : rawDir
                                    let fileName = (remRel as NSString).lastPathComponent
                                    self.statusText = "Uploading \(idx + 1)/\(newLocalItems.count)…"
                                    self.beginTransferProgress(phase: "↑ \(fileName)", fraction: 0.0)
                                    vault.ensureSecurityScopeActive()
                                    let parentID = try await self.client.ensureRemoteDir(relativeDir: dir)
                                    let existing = try await self.client.findChildren(parentID: parentID, name: fileName)
                                    if existing.isEmpty {
                                        _ = try await self.client.uploadPDFFileChunked(
                                            fileURL: item.url,
                                            name: fileName,
                                            parentID: parentID,
                                            resumeKey: remRel
                                        ) { [weak self] upBytes, totBytes in
                                            Task { @MainActor [weak self] in
                                                guard let self else { return }
                                                let lbl = "↑ \(fileName) · \(self.formatBytes(upBytes)) / \(self.formatBytes(totBytes))"
                                                self.updateTransferProgress(phase: lbl, completedBytes: upBytes, totalBytes: totBytes)
                                            }
                                        }
                                        uploadedCount += 1
                                    }
                                    self.knownRemotePDFPathsLower.insert(item.relativePath.lowercased())
                                    if item.hasInk {
                                        plan.targetedBookPathsLower.insert(item.relativePath.lowercased())
                                    }
                                }
                            }

                            // 2. Sync ONLY the exact books whose annotations changed (0 untouched books touched!)
                            let targetedItems = plan.targetedBookPathsLower.compactMap { localByLower[$0] }
                            var anyBookChangedLocally = false
                            var allTargetedSucceeded = true

                            for (idx, item) in targetedItems.enumerated() {
                                try Task.checkCancellation()
                                let frac = Double(idx) / Double(max(1, targetedItems.count))
                                self.syncProgressFraction = frac
                                self.syncPhaseLabel = "Syncing updated note \(idx + 1)/\(targetedItems.count): \(item.name)"
                                self.syncProgressText = self.syncPhaseLabel
                                let bookURL = item.url
                                let local = await Task.detached(priority: .utility) { InkDocument.load(for: bookURL) }.value
                                if let (merged, changed) = await self.syncBook(
                                    pdfURL: bookURL,
                                    relativePath: item.relativePath,
                                    localDoc: local,
                                    forceFolderScan: false,
                                    pushOnly: false,
                                    silent: true
                                ) {
                                    if changed {
                                        await Task.detached(priority: .utility) { try? merged.save(for: bookURL) }.value
                                        anyBookChangedLocally = true
                                    }
                                    syncedAnnotationsCount += 1
                                } else {
                                    allTargetedSucceeded = false
                                }
                            }

                            if anyBookChangedLocally {
                                await vault.refreshPDFListAsync()
                            }

                            // Advance token ONLY after targeted syncs succeed (eventual-consistency & retry safety!)
                            if allTargetedSucceeded {
                                self.saveChangesToken(delta.newStartPageToken)
                                self.vaultIndex.needsStructureScan = false
                            }
                            self.saveVaultIndex()
                            _ = await self.purgeExpiredDriveTrash(force: false)

                            let totals = await self.client.getTransferTotals()
                            self.sessionBytesUp = totals.up
                            self.sessionBytesDown = totals.down
                            self.lastSyncedAt = Date()
                            self.visualState = .ok
                            self.statusText = "Synced"
                            if syncedAnnotationsCount == 0 && uploadedCount == 0 {
                                self.lastDiagnostic = "Fast check: up to date (1 API call, 0 tree scans)"
                            } else {
                                self.lastDiagnostic = "Fast sync: \(syncedAnnotationsCount) changed book\(syncedAnnotationsCount == 1 ? "" : "s") · ↑\(uploadedCount) PDFs (0 tree scans)"
                            }
                            return (0, uploadedCount, syncedAnnotationsCount)
                        }
                    }
                }

                try Task.checkCancellation()
                self.statusText = "Scanning Drive…"
                self.beginTransferProgress(phase: "Scanning vault on Google Drive…", fraction: -1.0)

                let freshStartToken = try? await self.client.getStartPageToken()
                let rootID = try await self.client.resolveRootFolderID()
                let tree = try await self.client.listVaultTree(rootID: rootID)
                await vault.refreshPDFListAsync()

                let alignment = self.detectRootPrefixAlignment(localPDFs: vault.pdfs, remotePDFs: tree.pdfs)

                func remoteToLocalRel(_ remoteRel: String) -> String {
                    let trimmed = remoteRel.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if !alignment.remoteStripPrefix.isEmpty && trimmed.lowercased().hasPrefix(alignment.remoteStripPrefix.lowercased()) {
                        return String(trimmed.dropFirst(alignment.remoteStripPrefix.count))
                    }
                    if !alignment.localExtraPrefix.isEmpty {
                        return alignment.localExtraPrefix + trimmed
                    }
                    return trimmed
                }

                func localToRemoteRel(_ localRel: String) -> String {
                    let trimmed = localRel.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if !alignment.localExtraPrefix.isEmpty && trimmed.lowercased().hasPrefix(alignment.localExtraPrefix.lowercased()) {
                        return String(trimmed.dropFirst(alignment.localExtraPrefix.count))
                    }
                    if !alignment.remoteStripPrefix.isEmpty {
                        return alignment.remoteStripPrefix + trimmed
                    }
                    return trimmed
                }

                // 0a. Apply remote `.PencilInk-Trash` tombstones using aligned paths
                let discoveredTrashID = try await self.client.findExistingTrashFolderID()
                if let trashID = discoveredTrashID {
                    let manifest = try await self.loadTrashManifest(trashFolderID: trashID)
                    var removedLocally = false
                    for entry in manifest.entries.values {
                        if entry.device == self.config.deviceLabel { continue }
                        let alignedLocalRel = remoteToLocalRel(entry.relativePath)
                        let candidates = Set([entry.relativePath, alignedLocalRel])
                        if entry.kind == "folder" {
                            for dirCand in candidates where !dirCand.isEmpty {
                                let prefix = dirCand.lowercased() + "/"
                                let matchingLocal = vault.pdfs.filter {
                                    $0.relativeFolder.lowercased() == dirCand.lowercased()
                                        || $0.relativePath.lowercased().hasPrefix(prefix)
                                }
                                let newestLocalMs = matchingLocal.map { Int64($0.modifiedAt.timeIntervalSince1970 * 1000) }.max() ?? 0
                                if newestLocalMs <= entry.deletedAtMs {
                                    self.onRemoteDeletedPath?(dirCand, true)
                                    if vault.removeLocalFolderSilently(relativeFolder: dirCand) {
                                        removedLocally = true
                                    }
                                }
                            }
                        } else if entry.kind == "file" {
                            let candLower = Set(candidates.map { $0.lowercased() })
                            if let localItem = vault.pdfs.first(where: { candLower.contains($0.relativePath.lowercased()) }) {
                                let localMs = Int64(localItem.modifiedAt.timeIntervalSince1970 * 1000)
                                if localMs <= entry.deletedAtMs {
                                    self.onRemoteDeletedPath?(localItem.relativePath, false)
                                    if vault.removeLocalFileSilently(relativePath: localItem.relativePath) {
                                        self.cleanupLocalLogState(forPDFRelativePath: localItem.relativePath)
                                        removedLocally = true
                                    }
                                }
                            }
                        }
                    }
                    if removedLocally {
                        await vault.refreshPDFListAsync()
                    }
                }

                let purgeRes = await self.purgeExpiredDriveTrash(force: false)
                if purgeRes.remaining > 0 {
                    self.trashedItemsCount = purgeRes.remaining
                }

                // 0b. Mirror exact folder hierarchy from Drive <-> Local (including empty & nested subfolders!)
                var createdLocalFolders = 0
                for remoteDir in tree.folderIDByPath.keys.sorted() where !remoteDir.isEmpty {
                    let localDir = remoteToLocalRel(remoteDir)
                    if !localDir.isEmpty && vault.ensureLocalFolderExists(relativePath: localDir) {
                        createdLocalFolders += 1
                    }
                }
                for localFolder in vault.allFolders {
                    let remDir = localToRemoteRel(localFolder.relativePath)
                    if !remDir.isEmpty && tree.folderIDByPath[remDir] == nil {
                        _ = try? await self.client.ensureRemoteDir(relativeDir: remDir)
                    }
                }

                // 0c. Zero-Bandwidth Move Detection: mirror folder reorganizations locally without re-downloading!
                var movedLocallyCount = 0
                if self.config.syncPDFs {
                    let localLowerSet0 = Set(vault.pdfs.map { $0.relativePath.lowercased() })
                    let remoteLowerSet0 = Set(tree.pdfs.map { remoteToLocalRel($0.relativePath).lowercased() })

                    let localOnly = vault.pdfs.filter { !remoteLowerSet0.contains($0.relativePath.lowercased()) }
                    let remoteOnly = tree.pdfs.filter { !localLowerSet0.contains(remoteToLocalRel($0.relativePath).lowercased()) }

                    if !localOnly.isEmpty && !remoteOnly.isEmpty {
                        var localBySig: [String: [PDFItem]] = [:]
                        for loc in localOnly {
                            let sz = ((try? FileManager.default.attributesOfItem(atPath: loc.url.path))?[.size] as? NSNumber)?.int64Value ?? -1
                            guard sz > 0 else { continue }
                            let sig = "\(loc.url.lastPathComponent.lowercased())|\(sz)"
                            localBySig[sig, default: []].append(loc)
                        }
                        var remoteBySig: [String: [RemotePDFFile]] = [:]
                        for rem in remoteOnly where rem.sizeBytes > 0 {
                            let sig = "\(rem.meta.name.lowercased())|\(rem.sizeBytes)"
                            remoteBySig[sig, default: []].append(rem)
                        }
                        for (sig, locGroup) in localBySig where locGroup.count == 1 {
                            if let remGroup = remoteBySig[sig], remGroup.count == 1 {
                                let locItem = locGroup[0]
                                let targetLocalRel = remoteToLocalRel(remGroup[0].relativePath)
                                if vault.moveLocalPDFSilently(from: locItem.relativePath, to: targetLocalRel) {
                                    await self.migrateLocalLogState(from: locItem.relativePath, to: targetLocalRel)
                                    movedLocallyCount += 1
                                }
                            }
                        }
                    }
                }
                if createdLocalFolders > 0 || movedLocallyCount > 0 {
                    await vault.refreshPDFListAsync()
                }

                var updatedKnownRemote = Set(tree.pdfs.map { remoteToLocalRel($0.relativePath).lowercased() })

                // 1. Download missing PDFs in 8 MB resumable chunks (smallest first)
                if self.config.syncPDFs {
                    var localLowerSet = Set(vault.pdfs.map { $0.relativePath.lowercased() })
                    let constrainedLimit: Int64 = (!force && self.isConstrainedNetwork) ? (4 * 1024 * 1024) : Int64.max
                    let missingRemote = tree.pdfs
                        .filter {
                            !localLowerSet.contains(remoteToLocalRel($0.relativePath).lowercased())
                                && $0.sizeBytes <= constrainedLimit
                        }
                        .sorted { $0.sizeBytes < $1.sizeBytes }

                    let totalDownloadBytes = missingRemote.reduce(Int64(0)) { $0 + max(0, $1.sizeBytes) }
                    var finishedDownloadBytes: Int64 = 0
                    let isoFull = Self.sharedISOFull
                    let isoBasic = Self.sharedISOBasic

                    for (idx, remote) in missingRemote.enumerated() {
                        try Task.checkCancellation()
                        let localRel = remoteToLocalRel(remote.relativePath)
                        let shortName = remote.meta.name
                        let baseDone = finishedDownloadBytes
                        self.statusText = "Downloading \(idx + 1)/\(missingRemote.count)…"
                        self.updateTransferProgress(
                            phase: "↓ \(idx + 1)/\(missingRemote.count) \(shortName)",
                            completedBytes: baseDone,
                            totalBytes: max(totalDownloadBytes, remote.sizeBytes),
                            forcePublish: true
                        )
                        do {
                            let tempFile = try await self.client.downloadFileChunked(
                                meta: remote.meta,
                                expectedSize: remote.sizeBytes
                            ) { [weak self] fileDone, fileTotal in
                                Task { @MainActor [weak self] in
                                    guard let self else { return }
                                    let aggDone = baseDone + fileDone
                                    let aggTot = max(totalDownloadBytes, baseDone + fileTotal)
                                    let lbl = "↓ \(idx + 1)/\(missingRemote.count) \(shortName) · \(self.formatBytes(fileDone)) / \(self.formatBytes(fileTotal))"
                                    self.updateTransferProgress(phase: lbl, completedBytes: aggDone, totalBytes: aggTot)
                                }
                            }
                            let modDate: Date? = remote.meta.modifiedTime.flatMap {
                                isoFull.date(from: $0) ?? isoBasic.date(from: $0)
                            }
                            _ = try vault.installDownloadedPDF(from: tempFile, relativePath: localRel, modifiedAt: modDate)
                            localLowerSet.insert(localRel.lowercased())
                            finishedDownloadBytes += max(0, remote.sizeBytes)
                            downloadedCount += 1
                            if downloadedCount % 4 == 0 {
                                await vault.refreshPDFListAsync()
                            }
                        } catch DriveClientError.cancelled {
                            throw DriveClientError.cancelled
                        } catch {
                            self.lastError = "Failed downloading \(shortName): \(error.localizedDescription)"
                        }
                    }

                    if downloadedCount > 0 && downloadedCount % 4 != 0 {
                        await vault.refreshPDFListAsync()
                    }

                    // 2. Upload local PDFs missing on Drive in 8 MB resumable chunks
                    let remoteLowerSet = Set(tree.pdfs.map { $0.relativePath.lowercased() })
                    let constrainedUpLimit: Int64 = (!force && self.isConstrainedNetwork) ? (4 * 1024 * 1024) : Int64.max
                    let missingOnDrive = vault.pdfs.filter { item in
                        let remRel = localToRemoteRel(item.relativePath)
                        if remoteLowerSet.contains(remRel.lowercased()) { return false }
                        if constrainedUpLimit < Int64.max {
                            let sz = ((try? FileManager.default.attributesOfItem(atPath: item.url.path))?[.size] as? NSNumber)?.int64Value ?? 0
                            if sz > constrainedUpLimit { return false }
                        }
                        return true
                    }

                    let uploadSizes: [Int64] = missingOnDrive.map { item in
                        ((try? FileManager.default.attributesOfItem(atPath: item.url.path))?[.size] as? NSNumber)?.int64Value ?? 0
                    }
                    let totalUploadBytes = uploadSizes.reduce(Int64(0), +)
                    var finishedUploadBytes: Int64 = 0

                    for (idx, item) in missingOnDrive.enumerated() {
                        try Task.checkCancellation()
                        let remRel = localToRemoteRel(item.relativePath)
                        let rawDir = (remRel as NSString).deletingLastPathComponent
                        let dir = (rawDir == "." || rawDir == "/") ? "" : rawDir
                        let fileName = (remRel as NSString).lastPathComponent
                        let fileSz = uploadSizes[idx]
                        let baseUp = finishedUploadBytes
                        self.statusText = "Uploading \(idx + 1)/\(missingOnDrive.count)…"
                        self.updateTransferProgress(
                            phase: "↑ \(idx + 1)/\(missingOnDrive.count) \(fileName)",
                            completedBytes: baseUp,
                            totalBytes: max(totalUploadBytes, fileSz),
                            forcePublish: true
                        )
                        do {
                            vault.ensureSecurityScopeActive()
                            let parentID = try await self.client.ensureRemoteDir(relativeDir: dir)
                            let doubleCheck = try await self.client.findChildren(parentID: parentID, name: fileName)
                            if doubleCheck.isEmpty {
                                _ = try await self.client.uploadPDFFileChunked(
                                    fileURL: item.url,
                                    name: fileName,
                                    parentID: parentID,
                                    resumeKey: remRel
                                ) { [weak self] upBytes, totBytes in
                                    Task { @MainActor [weak self] in
                                        guard let self else { return }
                                        let aggUp = baseUp + upBytes
                                        let aggTot = max(totalUploadBytes, baseUp + totBytes)
                                        let lbl = "↑ \(idx + 1)/\(missingOnDrive.count) \(fileName) · \(self.formatBytes(upBytes)) / \(self.formatBytes(totBytes))"
                                        self.updateTransferProgress(phase: lbl, completedBytes: aggUp, totalBytes: aggTot)
                                    }
                                }
                                uploadedCount += 1
                            }
                            updatedKnownRemote.insert(item.relativePath.lowercased())
                            finishedUploadBytes += fileSz
                        } catch DriveClientError.cancelled {
                            throw DriveClientError.cancelled
                        } catch {
                            self.lastError = "Failed uploading \(fileName): \(error.localizedDescription)"
                        }
                    }
                }

                // 3. Sync annotations for EVERY local book that EITHER has local ink OR has a remote `.ink.d` folder
                let remoteAnnotatedLower = Set(tree.annotatedPDFPaths.map { remoteToLocalRel($0).lowercased() })
                let remoteAnnotatedNames = Set(tree.annotatedPDFPaths.map { ($0 as NSString).lastPathComponent.lowercased() })
                let booksToSync = vault.pdfs.filter { item in
                    item.hasInk
                        || remoteAnnotatedLower.contains(item.relativePath.lowercased())
                        || remoteAnnotatedNames.contains(item.url.lastPathComponent.lowercased())
                }

                for (idx, item) in booksToSync.enumerated() {
                    try Task.checkCancellation()
                    let frac = Double(idx) / Double(max(1, booksToSync.count))
                    self.syncProgressFraction = frac
                    self.syncPhaseLabel = "Syncing notes \(idx + 1)/\(booksToSync.count): \(item.name)"
                    self.syncProgressText = self.syncPhaseLabel
                    let bookURL = item.url
                    let local = await Task.detached(priority: .utility) { InkDocument.load(for: bookURL) }.value
                    if let (merged, changed) = await self.syncBook(
                        pdfURL: bookURL,
                        relativePath: item.relativePath,
                        localDoc: local,
                        forceFolderScan: force || downloadedCount > 0
                    ) {
                        if changed {
                            await Task.detached(priority: .utility) { try? merged.save(for: bookURL) }.value
                        }
                        syncedAnnotationsCount += 1
                    }
                }

                if downloadedCount > 0 || syncedAnnotationsCount > 0 {
                    await vault.refreshPDFListAsync()
                }

                self.knownRemotePDFPathsLower = updatedKnownRemote

                // Rebuild & persist compact vault index so the next cold launch skips full tree scans!
                var alignedInkMap: [String: String] = [:]
                for (fid, remPDF) in tree.inkFolderIDToPDFPath {
                    alignedInkMap[fid] = remoteToLocalRel(remPDF)
                }
                // Preserve any local folder IDs registered during book syncs
                for (fid, locPDF) in self.vaultIndex.inkFolderIDToPDFPath where alignedInkMap[fid] == nil {
                    alignedInkMap[fid] = locPDF
                }
                var alignedFolderIDToPath: [String: String] = [rootID: ""]
                for (remDir, fid) in tree.folderIDByPath {
                    alignedFolderIDToPath[fid] = remoteToLocalRel(remDir)
                }

                self.vaultIndex.driveFolder = self.config.driveFolder.trimmingCharacters(in: .whitespacesAndNewlines)
                self.vaultIndex.rootFolderID = rootID
                if let tid = discoveredTrashID { self.vaultIndex.trashFolderID = tid }
                self.vaultIndex.knownRemotePDFPathsLower = Array(updatedKnownRemote).sorted()
                self.vaultIndex.inkFolderIDToPDFPath = alignedInkMap
                self.vaultIndex.vaultFolderIDToPath = alignedFolderIDToPath
                self.vaultIndex.pendingRemoteInkPathsLower = []
                self.vaultIndex.needsStructureScan = false
                self.vaultIndex.remoteStripPrefix = alignment.remoteStripPrefix
                self.vaultIndex.localExtraPrefix = alignment.localExtraPrefix
                self.vaultIndex.lastFullScanAtMs = Int64(Date().timeIntervalSince1970 * 1000)
                self.saveVaultIndex()

                if let tok = freshStartToken {
                    self.saveChangesToken(tok)
                }

                let totals = await self.client.getTransferTotals()
                self.sessionBytesUp = totals.up
                self.sessionBytesDown = totals.down
                self.lastSyncedAt = Date()
                if self.lastError.isEmpty {
                    self.visualState = .ok
                    self.statusText = "Synced"
                } else {
                    self.visualState = .error
                    self.statusText = "Sync Error"
                }
                self.lastDiagnostic = "Vault: \(tree.pdfs.count) on Drive · ↓\(downloadedCount) PDFs · ↑\(uploadedCount) uploaded · \(syncedAnnotationsCount) notes"
            } catch DriveClientError.cancelled {
                self.visualState = .ok
                self.statusText = "Paused (Resumable)"
            } catch is CancellationError {
                self.visualState = .ok
                self.statusText = "Paused (Resumable)"
            } catch {
                self.lastError = error.localizedDescription
                if let de = error as? DriveClientError, de.isFatalAuth {
                    self.visualState = .disconnected
                    self.statusText = "Sign-In Expired"
                } else {
                    self.visualState = .error
                    self.statusText = "Sync Error"
                }
            }
            return (downloadedCount, uploadedCount, syncedAnnotationsCount)
        }

        activeVaultSyncTask = task
        let res = await task.value
        activeVaultSyncTask = nil
        return res
    }

    /// Detects if the Drive folder has one extra wrapper directory (or local does) by comparing existing local PDFs with Drive PDFs.
    private func detectRootPrefixAlignment(
        localPDFs: [PDFItem],
        remotePDFs: [RemotePDFFile]
    ) -> (remoteStripPrefix: String, localExtraPrefix: String) {
        guard !localPDFs.isEmpty, !remotePDFs.isEmpty else { return ("", "") }
        let localSet = Set(localPDFs.map { $0.relativePath.lowercased() })
        let remoteSet = Set(remotePDFs.map { $0.relativePath.lowercased() })

        if !localSet.isDisjoint(with: remoteSet) {
            return ("", "")
        }

        var remotePrefixVotes: [String: Int] = [:]
        for rem in remotePDFs {
            let rLow = rem.relativePath.lowercased()
            for loc in localPDFs {
                let lLow = loc.relativePath.lowercased()
                if rLow.hasSuffix("/" + lLow) {
                    let prefLen = rem.relativePath.count - loc.relativePath.count
                    let pref = String(rem.relativePath.prefix(prefLen))
                    remotePrefixVotes[pref, default: 0] += 1
                }
            }
        }
        if let best = remotePrefixVotes.max(by: { $0.value < $1.value }), best.value > 0 {
            return (best.key, "")
        }

        var localPrefixVotes: [String: Int] = [:]
        for loc in localPDFs {
            let lLow = loc.relativePath.lowercased()
            for rem in remotePDFs {
                let rLow = rem.relativePath.lowercased()
                if lLow.hasSuffix("/" + rLow) {
                    let prefLen = loc.relativePath.count - rem.relativePath.count
                    let pref = String(loc.relativePath.prefix(prefLen))
                    localPrefixVotes[pref, default: 0] += 1
                }
            }
        }
        if let best = localPrefixVotes.max(by: { $0.value < $1.value }), best.value > 0 {
            return ("", best.key)
        }

        return ("", "")
    }

    // MARK: - Core Bidirectional CRDT Sync (Off-Main-Thread Compute + 1-Request Push Fast-Path + 90-Day Tombstone GC!)

    private struct PreparedShardUpload: Sendable {
        let name: String
        let existingID: String?
        let payload: Data
        let md5: String
    }

    private struct OffThreadCRDTOutput: Sendable {
        let state: BookLogState
        let merged: InkDocument
        let preparedUploads: [PreparedShardUpload]
        let changedLocally: Bool
        let didPruneTombstones: Bool
    }

    private func performBookSync(
        pdfURL: URL,
        inkRelPath: String,
        localDoc: InkDocument,
        forceFolderScan: Bool,
        pushOnly: Bool,
        silent: Bool
    ) async throws -> (InkDocument, Bool, Bool) {
        let rawDir = (inkRelPath as NSString).deletingLastPathComponent
        let dir = (rawDir == "." || rawDir == "/") ? "" : rawDir
        let fileName = (inkRelPath as NSString).lastPathComponent
        let folderName = fileName.hasSuffix(".json")
            ? String(fileName.dropLast(5)) + ".d"
            : fileName + ".d"
        let expectedDrivePath = dir.isEmpty ? folderName : "\(dir)/\(folderName)"

        var (st, seen) = await loadBookCacheAsync(for: inkRelPath)

        // FAST PATH A: 1-Request Push-Only Upload!
        // When pushing fresh local handwriting on an already-synced book, skip `findFoldersNamed` AND `listShardChildren`!
        let canPushOnly = pushOnly
            && !forceFolderScan
            && !st.folderId.isEmpty
            && st.base != nil

        if canPushOnly {
            let stSnap = st
            let seenSnap = seen
            let computed = try await Task.detached(priority: .utility) { () throws -> OffThreadCRDTOutput in
                try Self.computeCRDTSyncOffMainThread(
                    state: stSnap,
                    seen: seenSnap,
                    localDoc: localDoc,
                    isJoining: false,
                    allowTombstoneGC: false
                )
            }.value

            st = computed.state
            if computed.preparedUploads.isEmpty {
                // Zero dirty shards & zero remote pulls -> 0 network requests, 0 disk writes!
                return (localDoc, false, false)
            }

            do {
                let uploadedTriples = try await uploadPreparedShardsBounded(
                    computed.preparedUploads,
                    folderID: st.folderId
                )
                for (name, newID, md5) in uploadedTriples {
                    st.ids[name] = newID
                    st.lastUploadedMd5[name] = md5
                    st.dirty.removeAll { $0 == name }
                }

                let mergedFinal = computed.merged
                let updatedBase = await Task.detached(priority: .utility) {
                    Self.snapshotStatic(of: mergedFinal)
                }.value
                st.base = updatedBase

                logStates[inkRelPath] = st
                logSeen[inkRelPath] = seen
                touchBookLogLRU(inkRelPath)
                saveBookCache(st: st, seen: seen, for: inkRelPath)

                let resolvedPath = resolvedPathCache[inkRelPath] ?? expectedDrivePath
                lastDiagnostic = "\(resolvedPath) · fast-push ↑\(uploadedTriples.count) shard\(uploadedTriples.count == 1 ? "" : "s")"
                return (mergedFinal, false, !uploadedTriples.isEmpty)
            } catch DriveClientError.apiError(let status, _) where status == 404 {
                // Parent `.ink.d` folder was moved/deleted remotely -> self-heal via full folder discovery below!
                st.folderId = ""
                st.ids.removeAll()
                st.lastUploadedMd5.removeAll()
                folderCheckAt.removeValue(forKey: inkRelPath)
            }
        }

        // 1. Smart Folder Discovery under Drive sync root (300s cache TTL -> zero 25s scan churn!)
        let needFolderScan = forceFolderScan
            || st.folderId.isEmpty
            || (folderCheckAt[inkRelPath].map { Date().timeIntervalSince($0) > 300 } ?? true)

        var folderID = st.folderId
        var extraFolderIDs = extraFolderCache[inkRelPath] ?? []
        var resolvedPath = resolvedPathCache[inkRelPath] ?? expectedDrivePath
        var preloadedListing: [DriveFileMeta]? = nil

        if needFolderScan {
            let rootID = try await client.resolveRootFolderID()
            let allNamed = try await client.findFoldersNamed(folderName)
            var byPath: [String: [DriveFileMeta]] = [:]
            for f in allNamed {
                if let rel = try await client.resolvePathUnderRoot(folder: f, rootID: rootID) {
                    byPath[rel, default: []].append(f)
                }
            }
            for k in byPath.keys {
                byPath[k]?.sort { $0.id < $1.id }
            }

            var chosenPath: String? = nil
            var chosenFolders: [DriveFileMeta] = []

            if byPath.count == 1, let only = byPath.first {
                chosenPath = only.key
                chosenFolders = only.value
            } else if byPath.count > 1 {
                var bestPath = ""
                var bestScore = -1
                var bestListing: [DriveFileMeta]? = nil
                for (path, group) in byPath {
                    let ids = group.map { $0.id }
                    let kids = try await client.listShardChildren(parentIDs: ids)
                    let remoteShards = kids.filter { $0.name.hasPrefix("log_") && !$0.name.hasPrefix("log_\(st.label)_") }.count
                    let exactBonus = (path == expectedDrivePath) ? 2 : 0
                    let shorterBonus = (path.count < expectedDrivePath.count && expectedDrivePath.hasSuffix("/" + path)) ? 1 : 0
                    let score = remoteShards * 100 + exactBonus + shorterBonus
                    if score > bestScore {
                        bestScore = score
                        bestPath = path
                        chosenFolders = group
                        bestListing = kids
                    }
                }
                chosenPath = bestPath
                preloadedListing = bestListing
            }

            if let first = chosenFolders.first {
                if !folderID.isEmpty && folderID != first.id {
                    // Canonical folder actually changed -> reset IDs & seenMd5 cleanly!
                    st.ids.removeAll()
                    st.lastUploadedMd5.removeAll()
                    seen.removeAll()
                    st.seenMd5.removeAll()
                    for key in st.own.keys { st.markDirty(BookLogState.pageFile(label: st.label, key: key)) }
                    if !st.erased.isEmpty { st.markDirty(BookLogState.eraseFile(label: st.label)) }
                    if !st.ownBlanks.isEmpty { st.markDirty(BookLogState.blanksFile(label: st.label)) }
                    if !st.ownBookmarks.isEmpty || !st.ownRemoved.isEmpty { st.markDirty(BookLogState.marksFile(label: st.label)) }
                    if !st.ownTexts.isEmpty { st.markDirty(BookLogState.textsFile(label: st.label)) }
                    if !st.ownTapes.isEmpty || !st.ownLayers.isEmpty || !st.ownExtendedMargins.isEmpty || !st.ownPinnedPages.isEmpty || !st.ownImages.isEmpty || !st.ownLinks.isEmpty {
                        st.markDirty(BookLogState.studyFile(label: st.label))
                    }
                }
                folderID = first.id
                extraFolderIDs = chosenFolders.dropFirst().map { $0.id }
                resolvedPath = chosenPath ?? expectedDrivePath
            } else {
                // LAZY `.ink.d` CREATION: Never create an empty `.ink.d` folder on Drive for a read-only unannotated PDF!
                if !localDoc.hasAnyContent {
                    folderCheckAt[inkRelPath] = Date()
                    return (localDoc, false, false)
                }
                let parentID = try await client.ensureRemoteDir(relativeDir: dir)
                let made = try await client.createFolder(name: folderName, parentID: parentID)
                folderID = made.id
                extraFolderIDs = []
                resolvedPath = expectedDrivePath
            }

            st.folderId = folderID
            extraFolderCache[inkRelPath] = extraFolderIDs
            resolvedPathCache[inkRelPath] = resolvedPath
            folderCheckAt[inkRelPath] = Date()
            let pdfRel = inkRelPath.hasSuffix(".ink.json") ? String(inkRelPath.dropLast(9)) : inkRelPath
            registerBookFolderInIndex(folderID: folderID, pdfRelativePath: pdfRel)
        }

        let allFolderIDs = [folderID] + extraFolderIDs
        let listing: [DriveFileMeta]
        if let pre = preloadedListing {
            listing = pre
        } else {
            listing = try await client.listShardChildren(parentIDs: allFolderIDs)
        }
        let hadFormat = listing.contains { $0.name == "format.json" }

        var duplicateIDs: [String] = []
        let ownTextsFileName = BookLogState.textsFile(label: st.label)
        let ownStudyFileName = BookLogState.studyFile(label: st.label)
        var remoteAssetMetas: [String: DriveFileMeta] = [:]
        for f in listing {
            if f.name.hasPrefix("img.") {
                remoteAssetMetas[f.name] = f
                continue
            }
            if f.name.hasPrefix("log_\(st.label)_") || f.name == ownTextsFileName || f.name == ownStudyFileName {
                let inPrimary = (f.parents?.contains(folderID) ?? true)
                if inPrimary {
                    if st.ids[f.name] == nil {
                        st.ids[f.name] = f.id
                    } else if st.ids[f.name] != f.id {
                        duplicateIDs.append(f.id)
                    }
                }
            }
        }

        // 2. Pull ONLY changed remote shards (NEVER wipe `st.seenMd5` on forceFolderScan — Google Drive updates md5/modifiedTime!)
        var remoteGroups: [String: [DriveFileMeta]] = [:]
        for f in listing {
            let isRemoteLog = f.name.hasPrefix("log_") && !f.name.hasPrefix("log_\(st.label)_")
            let isRemoteTxt = f.name.hasPrefix("txt_") && f.name.hasSuffix(".json") && f.name != ownTextsFileName
            let isRemoteStudy = f.name.hasPrefix("study.") && f.name.hasSuffix(".json.gz") && f.name != ownStudyFileName
            if !isRemoteLog && !isRemoteTxt && !isRemoteStudy { continue }
            remoteGroups[f.name, default: []].append(f)
        }

        var toDownload: [(name: String, group: [DriveFileMeta])] = []
        for (name, group) in remoteGroups {
            if group.count == 1, seen[name] != nil {
                let rev = "\(group[0].md5Checksum ?? "")|\(group[0].modifiedTime ?? "")"
                if !rev.isEmpty && st.seenMd5[name] == rev {
                    continue
                }
            }
            toDownload.append((name, group))
        }

        var parseFailures = 0
        var downloadedCount = 0

        if !toDownload.isEmpty {
            if silent && visualState != .syncing {
                visualState = .syncing
            }
            let results = try await downloadRemoteShardsBounded(toDownload)
            for (name, entry, rev, unreadable) in results {
                downloadedCount += 1
                if unreadable { parseFailures += 1 }
                if let e = entry {
                    seen[name] = e
                    if let r = rev, !r.isEmpty {
                        st.seenMd5[name] = r
                    } else {
                        st.seenMd5.removeValue(forKey: name)
                    }
                }
            }
        }

        var removedAnyRemote = false
        for name in Array(seen.keys) where remoteGroups[name] == nil {
            seen.removeValue(forKey: name)
            st.seenMd5.removeValue(forKey: name)
            removedAnyRemote = true
        }

        // 3. ZERO-STUTTER OFF-MAIN-THREAD CRDT DIFF, MERGE, 90-DAY TOMBSTONE GC, & GZIP ENCODING!
        let isJoining = (st.base == nil)
        let stSnapshot = st
        let seenSnapshot = seen
        let computed = try await Task.detached(priority: .utility) { () throws -> OffThreadCRDTOutput in
            try Self.computeCRDTSyncOffMainThread(
                state: stSnapshot,
                seen: seenSnapshot,
                localDoc: localDoc,
                isJoining: isJoining,
                allowTombstoneGC: true
            )
        }.value

        st = computed.state

        // FAST PATH B: True No-Op Check — 0 remote changes, 0 uploads, 0 duplicates -> check lazy image assets only if non-empty
        if downloadedCount == 0
            && !removedAnyRemote
            && computed.preparedUploads.isEmpty
            && !computed.changedLocally
            && !computed.didPruneTombstones
            && !isJoining
            && duplicateIDs.isEmpty {
            var missingAssetWork = false
            if localDoc.images.values.contains(where: { !$0.isEmpty }) {
                for list in localDoc.images.values {
                    for img in list {
                        let dName = InkAssetStore.driveAssetName(for: img)
                        let localExists = FileManager.default.fileExists(
                            atPath: InkAssetStore.shared.assetFileURL(id: img.id, ext: img.formatExtension, for: pdfURL).path
                        )
                        if (localExists && remoteAssetMetas[dName] == nil) || (!localExists && remoteAssetMetas[dName] != nil) {
                            missingAssetWork = true
                            break
                        }
                    }
                    if missingAssetWork { break }
                }
            }
            if !missingAssetWork {
                logStates[inkRelPath] = st
                logSeen[inkRelPath] = seen
                touchBookLogLRU(inkRelPath)
                return (localDoc, false, false)
            }
        }

        // 4. Upload ONLY genuinely changed dirty shards (capped at 4 concurrent HTTP/2 streams)
        var actualUploadedCount = 0
        if !computed.preparedUploads.isEmpty {
            if silent && visualState != .syncing {
                visualState = .syncing
            }
            let uploadedTriples = try await uploadPreparedShardsBounded(
                computed.preparedUploads,
                folderID: folderID
            )
            for (name, newID, md5) in uploadedTriples {
                st.ids[name] = newID
                st.lastUploadedMd5[name] = md5
                st.dirty.removeAll { $0 == name }
            }
            actualUploadedCount = uploadedTriples.count
        }

        if isJoining && !hadFormat {
            _ = try? await client.uploadMultipart(
                fileID: nil,
                name: "format.json",
                parentID: folderID,
                payload: Data("{\"format\":2}".utf8)
            )
        }

        for dupID in duplicateIDs {
            try? await client.trash(fileID: dupID)
        }

        let mergedDoc = computed.merged

        // 5. Lazy `img.<id>.(jpg|png)` asset sync (ZERO extra network calls when doc has no images!)
        var assetUploadedCount = 0
        var assetDownloadedCount = 0
        if mergedDoc.images.values.contains(where: { !$0.isEmpty }) {
            var seenAssetKeys = Set<String>()
            for list in mergedDoc.images.values {
                for img in list {
                    let dName = InkAssetStore.driveAssetName(for: img)
                    guard seenAssetKeys.insert(dName).inserted else { continue }
                    let localURL = InkAssetStore.shared.assetFileURL(id: img.id, ext: img.formatExtension, for: pdfURL)
                    let localExists = FileManager.default.fileExists(atPath: localURL.path)
                    if localExists && remoteAssetMetas[dName] == nil {
                        if let raw = InkAssetStore.shared.loadRawData(id: img.id, ext: img.formatExtension, for: pdfURL) {
                            if let meta = try? await client.uploadMultipart(fileID: nil, name: dName, parentID: folderID, payload: raw) {
                                remoteAssetMetas[dName] = meta
                                assetUploadedCount += 1
                            }
                        }
                    } else if !localExists, let remoteMeta = remoteAssetMetas[dName] {
                        if let data = try? await client.download(fileID: remoteMeta.id) {
                            try? InkAssetStore.shared.saveRawData(data, id: img.id, ext: img.formatExtension, for: pdfURL)
                            assetDownloadedCount += 1
                        }
                    }
                }
            }
        }

        st.base = await Task.detached(priority: .utility) {
            Self.snapshotStatic(of: mergedDoc)
        }.value

        logStates[inkRelPath] = st
        logSeen[inkRelPath] = seen
        touchBookLogLRU(inkRelPath)
        saveBookCache(st: st, seen: seen, for: inkRelPath)

        let ownCount = st.ids.count
        let remoteCount = remoteGroups.count
        let didTransfer = (downloadedCount > 0 || actualUploadedCount > 0 || assetUploadedCount > 0 || assetDownloadedCount > 0)
        lastDiagnostic = "\(resolvedPath) · \(remoteCount) remote · \(ownCount) own"
            + (downloadedCount > 0 ? " (↓\(downloadedCount))" : "")
            + (actualUploadedCount > 0 ? " (↑\(actualUploadedCount))" : "")
            + (assetDownloadedCount > 0 ? " (img↓\(assetDownloadedCount))" : "")
            + (assetUploadedCount > 0 ? " (img↑\(assetUploadedCount))" : "")
            + (parseFailures > 0 ? " · ⚠️ \(parseFailures) decode err" : "")

        if computed.changedLocally {
            await Task.detached(priority: .utility) { try? mergedDoc.save(for: pdfURL) }.value
        }
        return (mergedDoc, computed.changedLocally || assetDownloadedCount > 0, didTransfer)
    }

    // MARK: - Bounded 4-Way HTTP/2 Shard Transfer Helpers

    private func downloadRemoteShardsBounded(
        _ items: [(name: String, group: [DriveFileMeta])]
    ) async throws -> [(String, RemoteLogEntry?, String?, Bool)] {
        let clientRef = self.client
        let maxConcurrent = 4
        return try await withThrowingTaskGroup(of: (String, RemoteLogEntry?, String?, Bool).self) { groupTask in
            var collected: [(String, RemoteLogEntry?, String?, Bool)] = []
            collected.reserveCapacity(items.count)
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < items.count else { return }
                let item = items[nextIndex]
                nextIndex += 1
                groupTask.addTask {
                    var combined: RemoteLogEntry? = nil
                    var unreadable = false
                    for f in item.group {
                        let bytes = try await clientRef.download(fileID: f.id)
                        if let parsed = DriveSyncManager.parseRemoteEntryStatic(name: item.name, bytes: bytes) {
                            combined = DriveSyncManager.combineRemoteEntriesStatic(combined, parsed)
                        } else {
                            unreadable = true
                        }
                    }
                    let rev: String? = (item.group.count == 1 && !unreadable)
                        ? "\(item.group[0].md5Checksum ?? "")|\(item.group[0].modifiedTime ?? "")"
                        : nil
                    return (item.name, combined, rev, unreadable)
                }
            }

            for _ in 0..<min(maxConcurrent, items.count) { enqueueNext() }
            while let result = try await groupTask.next() {
                collected.append(result)
                enqueueNext()
            }
            return collected
        }
    }

    private func uploadPreparedShardsBounded(
        _ items: [PreparedShardUpload],
        folderID: String
    ) async throws -> [(String, String, String)] {
        let clientRef = self.client
        let maxConcurrent = 4
        return try await withThrowingTaskGroup(of: (String, String, String).self) { groupTask in
            var collected: [(String, String, String)] = []
            collected.reserveCapacity(items.count)
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < items.count else { return }
                let item = items[nextIndex]
                nextIndex += 1
                groupTask.addTask {
                    let meta = try await clientRef.uploadMultipart(
                        fileID: item.existingID,
                        name: item.name,
                        parentID: folderID,
                        payload: item.payload
                    )
                    return (item.name, meta.id, item.md5)
                }
            }

            for _ in 0..<min(maxConcurrent, items.count) { enqueueNext() }
            while let triple = try await groupTask.next() {
                collected.append(triple)
                enqueueNext()
            }
            return collected
        }
    }

    // MARK: - 100% Off-Main-Thread CRDT Engine (0.0 ms UI Impact!)

    private nonisolated static func computeCRDTSyncOffMainThread(
        state initialState: BookLogState,
        seen: [String: RemoteLogEntry],
        localDoc: InkDocument,
        isJoining: Bool,
        allowTombstoneGC: Bool
    ) throws -> OffThreadCRDTOutput {
        var st = initialState
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let remoteView = seen.isEmpty ? nil : deriveDocStatic(st: BookLogState(label: st.label), seen: seen, name: localDoc.name)

        if isJoining {
            let currentView = deriveDocStatic(st: st, seen: seen, name: localDoc.name)
            joinLocalStatic(st: &st, local: localDoc, view: currentView, nowMs: nowMs)
            st.base = snapshotStatic(of: localDoc)
        } else {
            recordLocalChangesStatic(st: &st, local: localDoc, nowMs: nowMs, remoteView: remoteView)
        }

        // Prune any of our own strokes & text boxes that a remote device erased
        if let rv = remoteView {
            for key in Array(st.own.keys) {
                if let ss = st.own[key], ss.contains(where: { rv.deleted[$0.id] != nil }) {
                    st.own[key] = ss.filter { rv.deleted[$0.id] == nil }
                    st.markDirty(BookLogState.pageFile(label: st.label, key: key))
                }
            }
            for key in Array(st.ownTexts.keys) {
                if let tbs = st.ownTexts[key], tbs.contains(where: { rv.deleted[$0.id] != nil }) {
                    st.ownTexts[key] = tbs.filter { rv.deleted[$0.id] == nil }
                    st.markDirty(BookLogState.textsFile(label: st.label))
                }
            }
            for key in Array(st.ownTapes.keys) {
                if let ts = st.ownTapes[key], ts.contains(where: { rv.deleted[$0.id] != nil }) {
                    st.ownTapes[key] = ts.filter { rv.deleted[$0.id] == nil }
                    st.markDirty(BookLogState.studyFile(label: st.label))
                }
            }
            if st.ownLayers.contains(where: { rv.deleted[$0.id] != nil }) {
                st.ownLayers.removeAll { rv.deleted[$0.id] != nil }
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
            for key in Array(st.ownImages.keys) {
                if let ims = st.ownImages[key], ims.contains(where: { rv.deleted[$0.id] != nil }) {
                    st.ownImages[key] = ims.filter { rv.deleted[$0.id] == nil }
                    st.markDirty(BookLogState.studyFile(label: st.label))
                }
            }
            for key in Array(st.ownLinks.keys) {
                if let lns = st.ownLinks[key], lns.contains(where: { rv.deleted[$0.id] != nil }) {
                    st.ownLinks[key] = lns.filter { rv.deleted[$0.id] == nil }
                    st.markDirty(BookLogState.studyFile(label: st.label))
                }
            }
        }

        // 90-Day Tombstone Garbage Collection: prevents `_erase.json` & `.ink.json` from ever ballooning!
        // Safely drops tombstones > 90 days old whose IDs no longer exist in ANY live local or remote shard.
        var didPruneTombstones = false
        if allowTombstoneGC && st.erased.count > 64 {
            let cutoffMs = nowMs - Int64(90) * 86_400_000
            var activeRemoteOrOwnIDs = Set<String>()
            for list in st.own.values { for s in list { activeRemoteOrOwnIDs.insert(s.id) } }
            for bid in st.ownBlanks.keys { activeRemoteOrOwnIDs.insert(bid) }
            for list in st.ownTexts.values { for tb in list { activeRemoteOrOwnIDs.insert(tb.id) } }
            for list in st.ownTapes.values { for tp in list { activeRemoteOrOwnIDs.insert(tp.id) } }
            for ly in st.ownLayers { activeRemoteOrOwnIDs.insert(ly.id) }
            for list in st.ownImages.values { for im in list { activeRemoteOrOwnIDs.insert(im.id) } }
            for list in st.ownLinks.values { for ln in list { activeRemoteOrOwnIDs.insert(ln.id) } }
            for entry in seen.values {
                if let ss = entry.strokes { for s in ss { activeRemoteOrOwnIDs.insert(s.id) } }
                if let bs = entry.blanks { for b in bs { activeRemoteOrOwnIDs.insert(b.id) } }
                if let tMap = entry.texts {
                    for list in tMap.values { for tb in list { activeRemoteOrOwnIDs.insert(tb.id) } }
                }
                if let tpMap = entry.tapes {
                    for list in tpMap.values { for tp in list { activeRemoteOrOwnIDs.insert(tp.id) } }
                }
                if let lys = entry.layers { for ly in lys { activeRemoteOrOwnIDs.insert(ly.id) } }
                if let imMap = entry.images {
                    for list in imMap.values { for im in list { activeRemoteOrOwnIDs.insert(im.id) } }
                }
                if let lnMap = entry.links {
                    for list in lnMap.values { for ln in list { activeRemoteOrOwnIDs.insert(ln.id) } }
                }
            }
            let beforeCount = st.erased.count
            st.erased = st.erased.filter { id, ts in
                ts > cutoffMs || activeRemoteOrOwnIDs.contains(id)
            }
            if st.erased.count < beforeCount {
                didPruneTombstones = true
                st.markDirty(BookLogState.eraseFile(label: st.label))
            }
        }

        let merged = deriveDocStatic(st: st, seen: seen, name: localDoc.name)

        var prepared: [PreparedShardUpload] = []
        let dirtyFiles = st.dirty
        if !dirtyFiles.isEmpty {
            let encoder = JSONEncoder()
            for name in dirtyFiles {
                let payload: Data
                if name.hasSuffix("_erase.json") {
                    payload = try encoder.encode(WireCodec.EraseLogPayload(v: 1, erased: st.erased))
                } else if name.hasSuffix("_blanks.json") {
                    payload = try encoder.encode(WireCodec.BlanksLogPayload(v: 1, blanks: Array(st.ownBlanks.values)))
                } else if name.hasSuffix("_marks.json") {
                    payload = try encoder.encode(WireCodec.MarksLogPayload(v: 1, bookmarks: st.ownBookmarks, removed: st.ownRemoved))
                } else if name.hasPrefix("txt_") && name.hasSuffix(".json") {
                    payload = try encoder.encode(WireCodec.TextBoxesLogPayload(v: 1, texts: st.ownTexts))
                } else if name.hasPrefix("study.") && name.hasSuffix(".json.gz") {
                    let raw = try encoder.encode(WireCodec.StudyExtrasLogPayload(
                        v: 1,
                        tapes: st.ownTapes,
                        layers: st.ownLayers,
                        extendedMargins: st.ownExtendedMargins,
                        pinnedPages: st.ownPinnedPages,
                        images: st.ownImages,
                        links: st.ownLinks
                    ))
                    payload = try WireCodec.gzipCompress(raw)
                } else {
                    let pageKey = BookLogState.keyOfFile(name)
                    payload = try WireCodec.encodePageShard(key: pageKey, strokes: st.own[pageKey] ?? [])
                }
                let md5 = WireCodec.md5Hex(payload)
                if st.ids[name] != nil && st.lastUploadedMd5[name] == md5 {
                    st.dirty.removeAll { $0 == name }
                    continue
                }
                prepared.append(PreparedShardUpload(name: name, existingID: st.ids[name], payload: payload, md5: md5))
            }
        }

        let changedLocally = !sameContentStatic(merged, localDoc)
        return OffThreadCRDTOutput(
            state: st,
            merged: merged,
            preparedUploads: prepared,
            changedLocally: changedLocally,
            didPruneTombstones: didPruneTombstones
        )
    }

    private nonisolated static func snapshotStatic(of doc: InkDocument) -> BookSyncSnapshot {
        var strokesMap: [String: String] = [:]
        for (key, list) in doc.pages {
            for s in list { strokesMap[s.id] = key }
        }
        return BookSyncSnapshot(
            strokes: strokesMap,
            blanks: doc.blanks,
            bookmarks: doc.bookmarks,
            removed: doc.removed,
            texts: doc.texts,
            tapes: doc.tapes,
            layers: doc.layers,
            extendedMargins: doc.extendedMargins,
            pinnedPages: doc.pinnedPages,
            images: doc.images,
            links: doc.links
        )
    }

    private nonisolated static func strokeIDSetStatic(in pages: [String: [InkStroke]]) -> Set<String> {
        var set = Set<String>()
        for list in pages.values {
            for s in list { set.insert(s.id) }
        }
        return set
    }

    private nonisolated static func joinLocalStatic(st: inout BookLogState, local: InkDocument, view: InkDocument, nowMs: Int64) {
        let viewIDs = strokeIDSetStatic(in: view.pages)
        var ownIDs = strokeIDSetStatic(in: st.own)

        for (key, list) in local.pages {
            for s in list {
                if view.deleted[s.id] != nil || st.erased[s.id] != nil { continue }
                if viewIDs.contains(s.id) || ownIDs.contains(s.id) { continue }
                st.addOwnStroke(pageKey: key, stroke: s)
                ownIDs.insert(s.id)
            }
        }
        for (id, b) in local.blanks {
            if view.deleted[id] != nil || st.erased[id] != nil || view.blanks[id] != nil || st.ownBlanks[id] != nil {
                continue
            }
            st.ownBlanks[id] = b
            st.markDirty(BookLogState.blanksFile(label: st.label))
        }
        for (id, t) in local.deleted {
            if view.deleted[id] == nil {
                st.eraseOwn(id: id, nowMs: min(nowMs, t))
            }
        }
        for (k, m) in local.bookmarks {
            if let have = view.bookmarks[k], m.t <= have.t { continue }
            st.ownBookmarks[k] = m
            st.markDirty(BookLogState.marksFile(label: st.label))
        }
        for (k, m) in local.removed {
            if let have = view.removed[k], m.t <= have.t { continue }
            st.ownRemoved[k] = m
            st.markDirty(BookLogState.marksFile(label: st.label))
        }
        for (pageKey, list) in local.texts {
            let remoteById = Dictionary(uniqueKeysWithValues: (view.texts[pageKey] ?? []).map { ($0.id, $0) })
            for tb in list {
                if view.deleted[tb.id] != nil || st.erased[tb.id] != nil { continue }
                if let rtb = remoteById[tb.id], rtb.t >= tb.t { continue }
                var cur = st.ownTexts[pageKey] ?? []
                cur.removeAll { $0.id == tb.id }
                cur.append(tb)
                st.ownTexts[pageKey] = cur
                st.markDirty(BookLogState.textsFile(label: st.label))
            }
        }
        // Study extras (emits ZERO shard uploads on books that don't use these features)
        for (pageKey, list) in local.tapes {
            let remoteById = Dictionary(uniqueKeysWithValues: (view.tapes[pageKey] ?? []).map { ($0.id, $0) })
            for tp in list {
                if view.deleted[tp.id] != nil || st.erased[tp.id] != nil { continue }
                if let rtp = remoteById[tp.id], rtp.t >= tp.t { continue }
                var cur = st.ownTapes[pageKey] ?? []
                cur.removeAll { $0.id == tp.id }
                cur.append(tp)
                st.ownTapes[pageKey] = cur
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
        for ly in local.layers {
            if view.deleted[ly.id] != nil || st.erased[ly.id] != nil { continue }
            if let rly = view.layers.first(where: { $0.id == ly.id }), rly.t >= ly.t { continue }
            st.ownLayers.removeAll { $0.id == ly.id }
            st.ownLayers.append(ly)
            st.markDirty(BookLogState.studyFile(label: st.label))
        }
        for (k, spec) in local.extendedMargins {
            if let have = view.extendedMargins[k], spec.t <= have.t { continue }
            st.ownExtendedMargins[k] = spec
            st.markDirty(BookLogState.studyFile(label: st.label))
        }
        for (k, m) in local.pinnedPages {
            if let have = view.pinnedPages[k], m.t <= have.t { continue }
            st.ownPinnedPages[k] = m
            st.markDirty(BookLogState.studyFile(label: st.label))
        }
        for (pageKey, list) in local.images {
            let remoteById = Dictionary(uniqueKeysWithValues: (view.images[pageKey] ?? []).map { ($0.id, $0) })
            for im in list {
                if view.deleted[im.id] != nil || st.erased[im.id] != nil { continue }
                if let rim = remoteById[im.id], rim.t >= im.t { continue }
                var cur = st.ownImages[pageKey] ?? []
                cur.removeAll { $0.id == im.id }
                cur.append(im)
                st.ownImages[pageKey] = cur
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
        for (pageKey, list) in local.links {
            let remoteById = Dictionary(uniqueKeysWithValues: (view.links[pageKey] ?? []).map { ($0.id, $0) })
            for ln in list {
                if view.deleted[ln.id] != nil || st.erased[ln.id] != nil { continue }
                if let rln = remoteById[ln.id], rln.t >= ln.t { continue }
                var cur = st.ownLinks[pageKey] ?? []
                cur.removeAll { $0.id == ln.id }
                cur.append(ln)
                st.ownLinks[pageKey] = cur
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
    }

    private nonisolated static func recordLocalChangesStatic(st: inout BookLogState, local: InkDocument, nowMs: Int64, remoteView: InkDocument?) {
        guard var base = st.base else { return }
        var localStrokes: [String: (key: String, stroke: InkStroke)] = [:]
        for (key, list) in local.pages {
            for s in list { localStrokes[s.id] = (key, s) }
        }
        let remoteIDs = remoteView.map { strokeIDSetStatic(in: $0.pages) }

        for (id, item) in localStrokes {
            if base.strokes[id] == nil && st.erased[id] == nil {
                if item.key.hasPrefix("b:") {
                    let bid = String(item.key.dropFirst(2))
                    if st.erased[bid] != nil || remoteView?.deleted[bid] != nil { continue }
                }
                if let rv = remoteView, rv.deleted[id] != nil || (remoteIDs?.contains(id) == true) {
                    if rv.deleted[id] == nil { base.strokes[id] = item.key }
                    continue
                }
                st.addOwnStroke(pageKey: item.key, stroke: item.stroke)
                base.strokes[id] = item.key
            }
        }
        for id in Array(base.strokes.keys) {
            if localStrokes[id] == nil {
                st.eraseOwn(id: id, nowMs: nowMs)
                base.strokes.removeValue(forKey: id)
            }
        }
        for (id, b) in local.blanks {
            if base.blanks[id] == nil && st.erased[id] == nil {
                if let rv = remoteView, rv.deleted[id] != nil || rv.blanks[id] != nil {
                    if rv.deleted[id] == nil { base.blanks[id] = b }
                    continue
                }
                st.ownBlanks[id] = b
                base.blanks[id] = b
                st.markDirty(BookLogState.blanksFile(label: st.label))
            }
        }
        for id in Array(base.blanks.keys) {
            if local.blanks[id] == nil {
                st.eraseOwn(id: id, nowMs: nowMs)
                base.blanks.removeValue(forKey: id)
            }
        }
        for (k, m) in local.bookmarks {
            let was = base.bookmarks[k]
            if was == nil || was!.on != m.on || was!.t != m.t || (was!.title ?? "") != (m.title ?? "") || (was!.tag ?? "") != (m.tag ?? "") {
                if let rm = remoteView?.bookmarks[k], rm.t >= m.t && rm.on == m.on {
                    base.bookmarks[k] = m
                    continue
                }
                st.ownBookmarks[k] = m
                base.bookmarks[k] = m
                st.markDirty(BookLogState.marksFile(label: st.label))
            }
        }
        for (k, m) in local.removed {
            let was = base.removed[k]
            if was == nil || was!.on != m.on || was!.t != m.t {
                if let rm = remoteView?.removed[k], rm.t >= m.t && rm.on == m.on {
                    base.removed[k] = m
                    continue
                }
                st.ownRemoved[k] = m
                base.removed[k] = m
                st.markDirty(BookLogState.marksFile(label: st.label))
            }
        }
        var localTextById: [String: (pageKey: String, box: InkTextBox)] = [:]
        for (pk, list) in local.texts {
            for tb in list { localTextById[tb.id] = (pk, tb) }
        }
        var baseTextById: [String: (pageKey: String, box: InkTextBox)] = [:]
        for (pk, list) in base.texts {
            for tb in list { baseTextById[tb.id] = (pk, tb) }
        }
        var remoteTextById: [String: InkTextBox] = [:]
        if let rv = remoteView {
            for list in rv.texts.values {
                for tb in list { remoteTextById[tb.id] = tb }
            }
        }
        for (id, item) in localTextById {
            let was = baseTextById[id]?.box
            if was == nil || was != item.box {
                if let rtb = remoteTextById[id], rtb.t >= item.box.t && rtb == item.box {
                    continue
                }
                if remoteView?.deleted[id] != nil { continue }
                var cur = st.ownTexts[item.pageKey] ?? []
                cur.removeAll { $0.id == id }
                cur.append(item.box)
                st.ownTexts[item.pageKey] = cur
                st.markDirty(BookLogState.textsFile(label: st.label))
            }
        }
        for (id, _) in baseTextById where localTextById[id] == nil {
            st.eraseOwn(id: id, nowMs: nowMs)
            for pk in Array(st.ownTexts.keys) {
                if var list = st.ownTexts[pk], list.contains(where: { $0.id == id }) {
                    list.removeAll { $0.id == id }
                    st.ownTexts[pk] = list
                    st.markDirty(BookLogState.textsFile(label: st.label))
                }
            }
        }
        base.texts = local.texts

        // Study extras LWW + tombstone diff
        var localTapeById: [String: (pageKey: String, tape: StudyTapeItem)] = [:]
        for (pk, list) in local.tapes {
            for tp in list { localTapeById[tp.id] = (pk, tp) }
        }
        var baseTapeById: [String: (pageKey: String, tape: StudyTapeItem)] = [:]
        for (pk, list) in base.tapes {
            for tp in list { baseTapeById[tp.id] = (pk, tp) }
        }
        var remoteTapeById: [String: StudyTapeItem] = [:]
        if let rv = remoteView {
            for list in rv.tapes.values { for tp in list { remoteTapeById[tp.id] = tp } }
        }
        for (id, item) in localTapeById {
            let was = baseTapeById[id]?.tape
            if was == nil || was != item.tape {
                if let rtp = remoteTapeById[id], rtp.t >= item.tape.t && rtp == item.tape { continue }
                if remoteView?.deleted[id] != nil { continue }
                var cur = st.ownTapes[item.pageKey] ?? []
                cur.removeAll { $0.id == id }
                cur.append(item.tape)
                st.ownTapes[item.pageKey] = cur
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
        for (id, _) in baseTapeById where localTapeById[id] == nil {
            st.eraseOwn(id: id, nowMs: nowMs)
            for pk in Array(st.ownTapes.keys) {
                if var list = st.ownTapes[pk], list.contains(where: { $0.id == id }) {
                    list.removeAll { $0.id == id }
                    st.ownTapes[pk] = list
                    st.markDirty(BookLogState.studyFile(label: st.label))
                }
            }
        }
        base.tapes = local.tapes

        let baseLayerById = Dictionary(uniqueKeysWithValues: base.layers.map { ($0.id, $0) })
        let localLayerById = Dictionary(uniqueKeysWithValues: local.layers.map { ($0.id, $0) })
        let remoteLayerById = Dictionary(uniqueKeysWithValues: (remoteView?.layers ?? []).map { ($0.id, $0) })
        for ly in local.layers {
            if let was = baseLayerById[ly.id], was == ly { continue }
            if let rly = remoteLayerById[ly.id], rly.t >= ly.t && rly == ly { continue }
            if remoteView?.deleted[ly.id] != nil { continue }
            st.ownLayers.removeAll { $0.id == ly.id }
            st.ownLayers.append(ly)
            st.markDirty(BookLogState.studyFile(label: st.label))
        }
        for (id, _) in baseLayerById where localLayerById[id] == nil {
            st.eraseOwn(id: id, nowMs: nowMs)
            st.ownLayers.removeAll { $0.id == id }
            st.markDirty(BookLogState.studyFile(label: st.label))
        }
        base.layers = local.layers

        for (k, spec) in local.extendedMargins {
            let was = base.extendedMargins[k]
            if was == nil || was != spec {
                if let rSpec = remoteView?.extendedMargins[k], rSpec.t >= spec.t && rSpec == spec {
                    base.extendedMargins[k] = spec
                    continue
                }
                st.ownExtendedMargins[k] = spec
                base.extendedMargins[k] = spec
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
        for (k, m) in local.pinnedPages {
            let was = base.pinnedPages[k]
            if was == nil || was!.on != m.on || was!.t != m.t || (was!.title ?? "") != (m.title ?? "") || (was!.tag ?? "") != (m.tag ?? "") {
                if let rm = remoteView?.pinnedPages[k], rm.t >= m.t && rm.on == m.on {
                    base.pinnedPages[k] = m
                    continue
                }
                st.ownPinnedPages[k] = m
                base.pinnedPages[k] = m
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
        var localImageById: [String: (pageKey: String, image: InkImageItem)] = [:]
        for (pk, list) in local.images {
            for im in list { localImageById[im.id] = (pk, im) }
        }
        var baseImageById: [String: (pageKey: String, image: InkImageItem)] = [:]
        for (pk, list) in base.images {
            for im in list { baseImageById[im.id] = (pk, im) }
        }
        var remoteImageById: [String: InkImageItem] = [:]
        if let rv = remoteView {
            for list in rv.images.values { for im in list { remoteImageById[im.id] = im } }
        }
        for (id, item) in localImageById {
            let was = baseImageById[id]?.image
            if was == nil || was != item.image {
                if let rim = remoteImageById[id], rim.t >= item.image.t && rim == item.image { continue }
                if remoteView?.deleted[id] != nil { continue }
                var cur = st.ownImages[item.pageKey] ?? []
                cur.removeAll { $0.id == id }
                cur.append(item.image)
                st.ownImages[item.pageKey] = cur
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
        for (id, _) in baseImageById where localImageById[id] == nil {
            st.eraseOwn(id: id, nowMs: nowMs)
            for pk in Array(st.ownImages.keys) {
                if var list = st.ownImages[pk], list.contains(where: { $0.id == id }) {
                    list.removeAll { $0.id == id }
                    st.ownImages[pk] = list
                    st.markDirty(BookLogState.studyFile(label: st.label))
                }
            }
        }
        base.images = local.images

        var localLinkById: [String: (pageKey: String, link: PageDeepLink)] = [:]
        for (pk, list) in local.links {
            for ln in list { localLinkById[ln.id] = (pk, ln) }
        }
        var baseLinkById: [String: (pageKey: String, link: PageDeepLink)] = [:]
        for (pk, list) in base.links {
            for ln in list { baseLinkById[ln.id] = (pk, ln) }
        }
        var remoteLinkById: [String: PageDeepLink] = [:]
        if let rv = remoteView {
            for list in rv.links.values { for ln in list { remoteLinkById[ln.id] = ln } }
        }
        for (id, item) in localLinkById {
            let was = baseLinkById[id]?.link
            if was == nil || was != item.link {
                if let rln = remoteLinkById[id], rln.t >= item.link.t && rln == item.link { continue }
                if remoteView?.deleted[id] != nil { continue }
                var cur = st.ownLinks[item.pageKey] ?? []
                cur.removeAll { $0.id == id }
                cur.append(item.link)
                st.ownLinks[item.pageKey] = cur
                st.markDirty(BookLogState.studyFile(label: st.label))
            }
        }
        for (id, _) in baseLinkById where localLinkById[id] == nil {
            st.eraseOwn(id: id, nowMs: nowMs)
            for pk in Array(st.ownLinks.keys) {
                if var list = st.ownLinks[pk], list.contains(where: { $0.id == id }) {
                    list.removeAll { $0.id == id }
                    st.ownLinks[pk] = list
                    st.markDirty(BookLogState.studyFile(label: st.label))
                }
            }
        }
        base.links = local.links
        st.base = base
    }

    private nonisolated static func deriveDocStatic(st: BookLogState, seen: [String: RemoteLogEntry], name: String) -> InkDocument {
        var erased = st.erased
        var blanks: [String: BlankPage] = [:]
        var pages: [String: [InkStroke]] = [:]
        var bookmarks: [String: PageMark] = [:]
        var removed: [String: PageMark] = [:]
        var seenStrokeIDs = Set<String>()

        func mergeMark(_ into: inout [String: PageMark], _ k: String, _ m: PageMark) {
            if let cur = into[k], cur.t >= m.t { return }
            into[k] = m
        }
        func addBlank(_ b: BlankPage) {
            if blanks[b.id] == nil { blanks[b.id] = b }
        }
        func addStroke(_ key: String, _ s: InkStroke) {
            guard !seenStrokeIDs.contains(s.id) else { return }
            seenStrokeIDs.insert(s.id)
            pages[key, default: []].append(s)
        }

        for b in st.ownBlanks.values { addBlank(b) }
        for (k, m) in st.ownBookmarks { mergeMark(&bookmarks, k, m) }
        for (k, m) in st.ownRemoved { mergeMark(&removed, k, m) }
        for (key, ss) in st.own {
            for s in ss { addStroke(key, s) }
        }

        for entry in seen.values {
            if let er = entry.erased {
                for (id, t) in er where erased[id] == nil { erased[id] = t }
            }
            if let bs = entry.blanks {
                for b in bs { addBlank(b) }
            }
            if let bms = entry.bookmarks {
                for (k, m) in bms { mergeMark(&bookmarks, k, m) }
            }
            if let rms = entry.removed {
                for (k, m) in rms { mergeMark(&removed, k, m) }
            }
            if let key = entry.key, let ss = entry.strokes {
                for s in ss { addStroke(key, s) }
            }
        }

        for id in erased.keys { blanks.removeValue(forKey: id) }
        for key in Array(pages.keys) {
            if key.hasPrefix("b:") && blanks[String(key.dropFirst(2))] == nil {
                pages.removeValue(forKey: key)
                continue
            }
            let filtered = (pages[key] ?? [])
                .filter { erased[$0.id] == nil }
                .sorted { $0.t != $1.t ? $0.t < $1.t : $0.id < $1.id }
            if filtered.isEmpty { pages.removeValue(forKey: key) }
            else { pages[key] = filtered }
        }

        var textsById: [String: (pageKey: String, box: InkTextBox)] = [:]
        func mergeText(_ pageKey: String, _ tb: InkTextBox) {
            guard erased[tb.id] == nil else { return }
            if let cur = textsById[tb.id], cur.box.t >= tb.t { return }
            textsById[tb.id] = (pageKey, tb)
        }
        for (pk, list) in st.ownTexts {
            for tb in list { mergeText(pk, tb) }
        }
        for entry in seen.values {
            if let tMap = entry.texts {
                for (pk, list) in tMap {
                    for tb in list { mergeText(pk, tb) }
                }
            }
        }
        var mergedTexts: [String: [InkTextBox]] = [:]
        for (_, item) in textsById {
            if item.pageKey.hasPrefix("b:") && blanks[String(item.pageKey.dropFirst(2))] == nil { continue }
            mergedTexts[item.pageKey, default: []].append(item.box)
        }
        for pk in mergedTexts.keys {
            mergedTexts[pk]?.sort { $0.t != $1.t ? $0.t < $1.t : $0.id < $1.id }
        }

        var tapesById: [String: (pageKey: String, tape: StudyTapeItem)] = [:]
        func mergeTape(_ pageKey: String, _ tp: StudyTapeItem) {
            guard erased[tp.id] == nil else { return }
            if let cur = tapesById[tp.id], cur.tape.t >= tp.t { return }
            tapesById[tp.id] = (pageKey, tp)
        }
        var layersById: [String: AnnotationLayer] = [:]
        func mergeLayer(_ ly: AnnotationLayer) {
            guard erased[ly.id] == nil else { return }
            if let cur = layersById[ly.id], cur.t >= ly.t { return }
            layersById[ly.id] = ly
        }
        var extendedMargins: [String: ExtendedMarginSpec] = [:]
        func mergeMargin(_ k: String, _ spec: ExtendedMarginSpec) {
            if let cur = extendedMargins[k], cur.t >= spec.t { return }
            extendedMargins[k] = spec
        }
        var pinnedPages: [String: PageMark] = [:]
        var imagesById: [String: (pageKey: String, image: InkImageItem)] = [:]
        func mergeImage(_ pageKey: String, _ im: InkImageItem) {
            guard erased[im.id] == nil else { return }
            if let cur = imagesById[im.id], cur.image.t >= im.t { return }
            imagesById[im.id] = (pageKey, im)
        }
        var linksById: [String: (pageKey: String, link: PageDeepLink)] = [:]
        func mergeLink(_ pageKey: String, _ ln: PageDeepLink) {
            guard erased[ln.id] == nil else { return }
            if let cur = linksById[ln.id], cur.link.t >= ln.t { return }
            linksById[ln.id] = (pageKey, ln)
        }

        for (pk, list) in st.ownTapes { for tp in list { mergeTape(pk, tp) } }
        for ly in st.ownLayers { mergeLayer(ly) }
        for (k, spec) in st.ownExtendedMargins { mergeMargin(k, spec) }
        for (k, m) in st.ownPinnedPages { mergeMark(&pinnedPages, k, m) }
        for (pk, list) in st.ownImages { for im in list { mergeImage(pk, im) } }
        for (pk, list) in st.ownLinks { for ln in list { mergeLink(pk, ln) } }

        for entry in seen.values {
            if let tpMap = entry.tapes {
                for (pk, list) in tpMap { for tp in list { mergeTape(pk, tp) } }
            }
            if let lys = entry.layers { for ly in lys { mergeLayer(ly) } }
            if let ems = entry.extendedMargins { for (k, spec) in ems { mergeMargin(k, spec) } }
            if let pps = entry.pinnedPages { for (k, m) in pps { mergeMark(&pinnedPages, k, m) } }
            if let imMap = entry.images {
                for (pk, list) in imMap { for im in list { mergeImage(pk, im) } }
            }
            if let lnMap = entry.links {
                for (pk, list) in lnMap { for ln in list { mergeLink(pk, ln) } }
            }
        }
        var mergedTapes: [String: [StudyTapeItem]] = [:]
        for (_, item) in tapesById {
            if item.pageKey.hasPrefix("b:") && blanks[String(item.pageKey.dropFirst(2))] == nil { continue }
            mergedTapes[item.pageKey, default: []].append(item.tape)
        }
        for pk in mergedTapes.keys {
            mergedTapes[pk]?.sort { $0.t != $1.t ? $0.t < $1.t : $0.id < $1.id }
        }
        var mergedImages: [String: [InkImageItem]] = [:]
        for (_, item) in imagesById {
            if item.pageKey.hasPrefix("b:") && blanks[String(item.pageKey.dropFirst(2))] == nil { continue }
            mergedImages[item.pageKey, default: []].append(item.image)
        }
        for pk in mergedImages.keys {
            mergedImages[pk]?.sort { $0.t != $1.t ? $0.t < $1.t : $0.id < $1.id }
        }
        var mergedLinks: [String: [PageDeepLink]] = [:]
        for (_, item) in linksById {
            if item.pageKey.hasPrefix("b:") && blanks[String(item.pageKey.dropFirst(2))] == nil { continue }
            mergedLinks[item.pageKey, default: []].append(item.link)
        }
        for pk in mergedLinks.keys {
            mergedLinks[pk]?.sort { $0.t != $1.t ? $0.t < $1.t : $0.id < $1.id }
        }
        let mergedLayers = layersById.values.sorted { $0.order != $1.order ? $0.order < $1.order : $0.id < $1.id }

        var doc = InkDocument.empty(name: name)
        doc.pages = pages
        doc.blanks = blanks
        doc.bookmarks = bookmarks
        doc.removed = removed
        doc.deleted = erased
        doc.texts = mergedTexts
        doc.tapes = mergedTapes
        doc.layers = mergedLayers
        doc.extendedMargins = extendedMargins
        doc.pinnedPages = pinnedPages
        doc.images = mergedImages
        doc.links = mergedLinks
        doc.layoutBlanks()
        return doc
    }

    nonisolated static func parseRemoteEntryStatic(name: String, bytes: Data) -> RemoteLogEntry? {
        if name.hasSuffix("_erase.json") {
            let raw = WireCodec.isGzip(bytes) ? ((try? WireCodec.gzipDecompress(bytes)) ?? bytes) : bytes
            guard let p = try? JSONDecoder().decode(WireCodec.EraseLogPayload.self, from: raw) else { return nil }
            return RemoteLogEntry(erased: p.erased)
        }
        if name.hasSuffix("_blanks.json") {
            let raw = WireCodec.isGzip(bytes) ? ((try? WireCodec.gzipDecompress(bytes)) ?? bytes) : bytes
            guard let p = try? JSONDecoder().decode(WireCodec.BlanksLogPayload.self, from: raw) else { return nil }
            return RemoteLogEntry(blanks: p.blanks)
        }
        if name.hasSuffix("_marks.json") {
            let raw = WireCodec.isGzip(bytes) ? ((try? WireCodec.gzipDecompress(bytes)) ?? bytes) : bytes
            guard let p = try? JSONDecoder().decode(WireCodec.MarksLogPayload.self, from: raw) else { return nil }
            return RemoteLogEntry(bookmarks: p.bookmarks, removed: p.removed)
        }
        if name.hasPrefix("txt_") && name.hasSuffix(".json") {
            let raw = WireCodec.isGzip(bytes) ? ((try? WireCodec.gzipDecompress(bytes)) ?? bytes) : bytes
            guard let p = try? JSONDecoder().decode(WireCodec.TextBoxesLogPayload.self, from: raw) else { return nil }
            return RemoteLogEntry(texts: p.texts)
        }
        if name.hasPrefix("study.") && name.hasSuffix(".json.gz") {
            let raw = WireCodec.isGzip(bytes) ? ((try? WireCodec.gzipDecompress(bytes)) ?? bytes) : bytes
            guard let p = try? JSONDecoder().decode(WireCodec.StudyExtrasLogPayload.self, from: raw) else { return nil }
            return RemoteLogEntry(
                tapes: p.tapes,
                layers: p.layers,
                extendedMargins: p.extendedMargins,
                pinnedPages: p.pinnedPages,
                images: p.images,
                links: p.links
            )
        }
        guard let shard = WireCodec.decodePageShard(bytes) else { return nil }
        return RemoteLogEntry(key: shard.key, strokes: shard.strokes)
    }

    nonisolated static func combineRemoteEntriesStatic(_ a: RemoteLogEntry?, _ b: RemoteLogEntry) -> RemoteLogEntry {
        guard var out = a else { return b }
        if let k = b.key { out.key = k }
        if let bs = b.strokes {
            let have = Set((out.strokes ?? []).map { $0.id })
            out.strokes = (out.strokes ?? []) + bs.filter { !have.contains($0.id) }
        }
        if let bb = b.blanks {
            let have = Set((out.blanks ?? []).map { $0.id })
            out.blanks = (out.blanks ?? []) + bb.filter { !have.contains($0.id) }
        }
        if let ber = b.erased {
            var er = out.erased ?? [:]
            for (k, v) in ber { er[k] = v }
            out.erased = er
        }
        if let bbm = b.bookmarks {
            var bm = out.bookmarks ?? [:]
            for (k, m) in bbm where bm[k] == nil || m.t > bm[k]!.t { bm[k] = m }
            out.bookmarks = bm
        }
        if let brm = b.removed {
            var rm = out.removed ?? [:]
            for (k, m) in brm where rm[k] == nil || m.t > rm[k]!.t { rm[k] = m }
            out.removed = rm
        }
        if let bt = b.texts {
            var merged = out.texts ?? [:]
            for (pk, list) in bt {
                var cur = merged[pk] ?? []
                for tb in list {
                    if let idx = cur.firstIndex(where: { $0.id == tb.id }) {
                        if tb.t > cur[idx].t { cur[idx] = tb }
                    } else {
                        cur.append(tb)
                    }
                }
                merged[pk] = cur
            }
            out.texts = merged
        }
        if let btp = b.tapes {
            var merged = out.tapes ?? [:]
            for (pk, list) in btp {
                var cur = merged[pk] ?? []
                for tp in list {
                    if let idx = cur.firstIndex(where: { $0.id == tp.id }) {
                        if tp.t > cur[idx].t { cur[idx] = tp }
                    } else {
                        cur.append(tp)
                    }
                }
                merged[pk] = cur
            }
            out.tapes = merged
        }
        if let bly = b.layers {
            var cur = out.layers ?? []
            for ly in bly {
                if let idx = cur.firstIndex(where: { $0.id == ly.id }) {
                    if ly.t > cur[idx].t { cur[idx] = ly }
                } else {
                    cur.append(ly)
                }
            }
            out.layers = cur
        }
        if let bem = b.extendedMargins {
            var em = out.extendedMargins ?? [:]
            for (k, spec) in bem where em[k] == nil || spec.t > em[k]!.t { em[k] = spec }
            out.extendedMargins = em
        }
        if let bpp = b.pinnedPages {
            var pp = out.pinnedPages ?? [:]
            for (k, m) in bpp where pp[k] == nil || m.t > pp[k]!.t { pp[k] = m }
            out.pinnedPages = pp
        }
        if let bim = b.images {
            var merged = out.images ?? [:]
            for (pk, list) in bim {
                var cur = merged[pk] ?? []
                for im in list {
                    if let idx = cur.firstIndex(where: { $0.id == im.id }) {
                        if im.t > cur[idx].t { cur[idx] = im }
                    } else {
                        cur.append(im)
                    }
                }
                merged[pk] = cur
            }
            out.images = merged
        }
        if let bln = b.links {
            var merged = out.links ?? [:]
            for (pk, list) in bln {
                var cur = merged[pk] ?? []
                for ln in list {
                    if let idx = cur.firstIndex(where: { $0.id == ln.id }) {
                        if ln.t > cur[idx].t { cur[idx] = ln }
                    } else {
                        cur.append(ln)
                    }
                }
                merged[pk] = cur
            }
            out.links = merged
        }
        return out
    }

    private nonisolated static func sameContentStatic(_ a: InkDocument, _ b: InkDocument) -> Bool {
        if a.blanks != b.blanks || a.bookmarks != b.bookmarks || a.removed != b.removed || a.texts != b.texts { return false }
        if a.tapes != b.tapes || a.layers != b.layers || a.extendedMargins != b.extendedMargins || a.pinnedPages != b.pinnedPages { return false }
        if a.images != b.images || a.links != b.links { return false }
        if a.pages.count != b.pages.count { return false }
        for (k, listA) in a.pages {
            guard let listB = b.pages[k], listA.count == listB.count else { return false }
            var orderMatch = true
            for i in 0..<listA.count {
                if listA[i].id != listB[i].id {
                    orderMatch = false
                    break
                }
            }
            if !orderMatch {
                if Set(listA.map { $0.id }) != Set(listB.map { $0.id }) { return false }
            }
        }
        return true
    }

    // MARK: - Persistent Gzipped Book Sync Cache (`sync-logs/<hash>.sync.gz` — 90% Smaller & Zero Cold Re-Downloads!)

    private func syncLogsDir() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("PencilInkNative/sync-logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func logStateURL(for inkRelPath: String) -> URL {
        let hash = WireCodec.md5Hex(Data(inkRelPath.utf8))
        return syncLogsDir().appendingPathComponent("\(hash).json")
    }

    private func bookCacheURL(for inkRelPath: String) -> URL {
        let hash = WireCodec.md5Hex(Data(inkRelPath.utf8))
        return syncLogsDir().appendingPathComponent("\(hash).sync.gz")
    }

    private func loadBookCacheAsync(for inkRelPath: String) async -> (BookLogState, [String: RemoteLogEntry]) {
        if let cachedSt = logStates[inkRelPath] {
            touchBookLogLRU(inkRelPath)
            return (cachedSt, logSeen[inkRelPath] ?? [:])
        }
        let gzURL = bookCacheURL(for: inkRelPath)
        let legacyURL = logStateURL(for: inkRelPath)
        let loaded: (BookLogState, [String: RemoteLogEntry])? = await withCheckedContinuation { cont in
            logIOQueue.async {
                if let rawGz = try? Data(contentsOf: gzURL) {
                    let raw = WireCodec.isGzip(rawGz) ? ((try? WireCodec.gzipDecompress(rawGz)) ?? rawGz) : rawGz
                    if let decoded = try? JSONDecoder().decode(PersistedBookCache.self, from: raw) {
                        cont.resume(returning: (decoded.state, decoded.seen))
                        return
                    }
                }
                if let legacyData = try? Data(contentsOf: legacyURL),
                   let st = try? JSONDecoder().decode(BookLogState.self, from: legacyData) {
                    cont.resume(returning: (st, [:]))
                    return
                }
                cont.resume(returning: nil)
            }
        }
        if let (st, seen) = loaded {
            logStates[inkRelPath] = st
            logSeen[inkRelPath] = seen
            touchBookLogLRU(inkRelPath)
            return (st, seen)
        }
        let fresh = BookLogState(label: config.deviceLabel)
        logStates[inkRelPath] = fresh
        logSeen[inkRelPath] = [:]
        touchBookLogLRU(inkRelPath)
        return (fresh, [:])
    }

    private func touchBookLogLRU(_ inkRelPath: String) {
        if let idx = logCacheLRU.firstIndex(of: inkRelPath) {
            logCacheLRU.remove(at: idx)
        }
        logCacheLRU.append(inkRelPath)
        while logCacheLRU.count > maxInMemoryBookLogs {
            let victim = logCacheLRU.removeFirst()
            if activeSyncTasks[victim] == nil {
                logStates.removeValue(forKey: victim)
                logSeen.removeValue(forKey: victim)
            }
        }
    }

    /// Releases cached in-memory CRDT log tables for inactive books (all persisted gzipped on disk in `sync-logs/`).
    func trimInMemoryCaches(keeping activeRelativePath: String? = nil) {
        let keepInk: String? = activeRelativePath.map {
            $0.hasSuffix(".ink.json") ? $0 : ($0 + ".ink.json")
        }
        for key in Array(logStates.keys) where key != keepInk && activeSyncTasks[key] == nil {
            logStates.removeValue(forKey: key)
            logSeen.removeValue(forKey: key)
        }
        logCacheLRU.removeAll { logStates[$0] == nil }
    }

    private let logIOQueue = DispatchQueue(label: "com.pencilink.synclog.io", qos: .background, autoreleaseFrequency: .workItem)

    private func saveLogState(_ st: BookLogState, for inkRelPath: String) {
        saveBookCache(st: st, seen: logSeen[inkRelPath] ?? [:], for: inkRelPath)
    }

    private func saveBookCache(st: BookLogState, seen: [String: RemoteLogEntry], for inkRelPath: String) {
        let gzURL = bookCacheURL(for: inkRelPath)
        let legacyURL = logStateURL(for: inkRelPath)
        let bundle = PersistedBookCache(v: 1, state: st, seen: seen)
        logIOQueue.async {
            guard let raw = try? JSONEncoder().encode(bundle) else { return }
            let toWrite = (try? WireCodec.gzipCompress(raw)) ?? raw
            try? toWrite.write(to: gzURL, options: .atomic)
            if FileManager.default.fileExists(atPath: legacyURL.path) {
                try? FileManager.default.removeItem(at: legacyURL)
            }
        }
    }
}
