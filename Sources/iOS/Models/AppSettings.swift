import Foundation
import SwiftUI
import UIKit

enum AppThemeOption: String, CaseIterable, Identifiable, Codable {
    case dark = "dark"
    case light = "light"
    case system = "system"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .system: return "System"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum PDFReadingMode: String, CaseIterable, Identifiable, Codable {
    case original = "original"
    case sepia = "sepia"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .sepia: return "Warm Sepia"
        }
    }

    var systemImage: String {
        switch self {
        case .original: return "sun.max"
        case .sepia: return "book.fill"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "original"
        self = PDFReadingMode(rawValue: raw) ?? .original
    }
}

enum PencilDoubleTapAction: String, CaseIterable, Identifiable, Codable {
    case switchEraser = "eraser"
    case switchLastTool = "last"
    case off = "off"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .switchEraser: return "Switch Pen / Eraser"
        case .switchLastTool: return "Switch to Previous Tool"
        case .off: return "Off"
        }
    }
}

enum ToolbarPosition: String, CaseIterable, Identifiable, Codable {
    case top = "top"
    case left = "left"
    case right = "right"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .top: return "Top (Goodnotes)"
        case .left: return "Left Side (Noteshelf)"
        case .right: return "Right Side"
        }
    }

    var isVertical: Bool {
        self == .left || self == .right
    }
}

enum SyncBehaviorMode: String, CaseIterable, Identifiable, Codable {
    case smart = "smart"
    case manual = "manual"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .smart: return "Smart (On Idle & Return)"
        case .manual: return "Manual Only"
        }
    }
}

enum PDFRenderQuality: String, CaseIterable, Identifiable, Codable {
    case eco = "eco"
    case balanced = "balanced"
    case retina = "retina"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .eco: return "Eco (Best Battery)"
        case .balanced: return "Balanced"
        case .retina: return "Retina (Sharpest)"
        }
    }

    static var platformDefault: PDFRenderQuality {
        // Balanced delivers crisp 1.95 MP base pages (~35% less pixel/RAM/LZ4 traffic than 3.2 MP)
        // while viewport-clipped zoom crops still sharpen to full 2.0x Retina whenever zooming > 1.32x!
        return .balanced
    }

    var baseMaxPixels: CGFloat {
        switch self {
        case .eco: return 1_150_000
        case .balanced: return 1_950_000
        case .retina: return 2_800_000
        }
    }

    var zoomedMaxPixels: CGFloat {
        switch self {
        case .eco: return 2_000_000
        case .balanced: return 2_600_000
        case .retina: return 3_600_000
        }
    }

    var displayScaleCap: CGFloat {
        switch self {
        case .eco: return 1.35
        case .balanced: return 1.70
        case .retina: return 2.0
        }
    }

    /// Eco uses `.none` and Balanced/Retina use `.low` to avoid heavy bicubic image resampling
    /// while keeping vector CoreText PDF glyphs 100% antialiased.
    var interpolationQuality: CGInterpolationQuality {
        switch self {
        case .eco: return .none
        case .balanced: return .low
        case .retina: return .low
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let defaultToolOrderRaw: [String] = [
        DrawingTool.pen.rawValue,
        DrawingTool.eraser.rawValue,
        DrawingTool.highlighter.rawValue,
        DrawingTool.hand.rawValue,
        DrawingTool.lasso.rawValue,
        DrawingTool.text.rawValue,
        DrawingTool.laser.rawValue
    ]

    @Published var appTheme: AppThemeOption = .dark { didSet { persist() } }
    @Published var pdfReadingMode: PDFReadingMode = .original { didSet { persist() } }
    @Published var showTabBar: Bool = true { didSet { persist() } }
    @Published var restoreTabsOnLaunch: Bool = true { didSet { persist() } }
    @Published var startInHandMode: Bool = false { didSet { persist() } }
    @Published var autoHideToolbarInScrollMode: Bool = true { didSet { persist() } }
    @Published var toolbarPosition: ToolbarPosition = .top { didSet { persist() } }
    @Published var toolOrder: [String] = AppSettings.defaultToolOrderRaw { didSet { persist() } }
    @Published var hiddenTools: Set<String> = [] { didSet { persist() } }
    @Published var drawWithFinger: Bool = false { didSet { persist() } }
    @Published var pencilDoubleTap: PencilDoubleTapAction = .switchEraser { didSet { persist() } }
    @Published var fingerTapUndoRedo: Bool = true { didSet { persist() } }
    @Published var hapticsEnabled: Bool = true { didSet { persist() } }
    @Published var keepScreenAwake: Bool = false {
        didSet {
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
            persist()
        }
    }
    @Published var syncMode: SyncBehaviorMode = .smart { didSet { persist() } }
    @Published var pdfRenderQuality: PDFRenderQuality = .platformDefault { didSet { persist() } }
    @Published var compactToolbar: Bool = false { didSet { persist() } }
    @Published var quickPresets: [QuickToolPreset] = QuickToolPreset.defaults { didSet { persist() } }
    @Published var tapeColors: [String] = ["#e8a838", "#4d90d9", "#d95f5f", "#4ca87a"]
    @Published var tapeColorIndex: Int = 0 { didSet { persist() } }

    var activeTapeColorHex: String {
        guard !tapeColors.isEmpty else { return "#e8a838" }
        return tapeColors[max(0, min(tapeColors.count - 1, tapeColorIndex))]
    }

    func applyPreset(_ preset: QuickToolPreset) -> DrawingTool {
        let p = ToolPaletteStore.shared
        if preset.tool == "highlighter" {
            if let idx = p.hlColors.firstIndex(where: { $0.caseInsensitiveCompare(preset.colorHex) == .orderedSame }) {
                p.hlColorIndex = idx
            } else {
                p.hlColors[0] = preset.colorHex
                p.hlColorIndex = 0
            }
            if let sIdx = p.hlSizes.enumerated().min(by: { abs($0.element - preset.size) < abs($1.element - preset.size) })?.offset {
                p.hlSizeIndex = sIdx
            }
            return .highlighter
        } else {
            if let idx = p.penColors.firstIndex(where: { $0.caseInsensitiveCompare(preset.colorHex) == .orderedSame }) {
                p.penColorIndex = idx
            } else {
                p.penColors[0] = preset.colorHex
                p.penColorIndex = 0
            }
            if let sIdx = p.penSizes.enumerated().min(by: { abs($0.element - preset.size) < abs($1.element - preset.size) })?.offset {
                p.penSizeIndex = sIdx
            }
            p.penStyle = (preset.style == "fountain") ? .fountain : (preset.style == "brush" ? .brush : .ball)
            return .pen
        }
    }

    func saveCurrentToolToPreset(at index: Int, activeTool: DrawingTool) {
        guard index >= 0, index < quickPresets.count else { return }
        let p = ToolPaletteStore.shared
        var copy = quickPresets[index]
        if activeTool == .highlighter {
            copy.tool = "highlighter"
            copy.colorHex = p.activeHlColorHex
            copy.size = p.activeHlSize
            copy.style = "ball"
            copy.name = "HL \(index + 1)"
        } else {
            copy.tool = "pen"
            copy.colorHex = p.activePenColorHex
            copy.size = p.activePenSize
            copy.style = p.penStyle.rawValue
            copy.name = "Pen \(index + 1)"
        }
        quickPresets[index] = copy
    }

    private let storageKey = "pencilink.native.appsettings.v1"
    private var loading = false

    var orderedTools: [DrawingTool] {
        var result: [DrawingTool] = []
        var seen = Set<DrawingTool>()
        for raw in toolOrder {
            if let t = DrawingTool(rawValue: raw), !seen.contains(t) {
                result.append(t)
                seen.insert(t)
            }
        }
        for t in DrawingTool.allCases where !seen.contains(t) {
            result.append(t)
            seen.insert(t)
        }
        return result
    }

    var orderedVisibleTools: [DrawingTool] {
        orderedTools.filter { isToolVisible($0) }
    }

    func isToolVisible(_ tool: DrawingTool) -> Bool {
        !hiddenTools.contains(tool.rawValue)
    }

    func setToolVisible(_ tool: DrawingTool, visible: Bool) {
        if visible {
            hiddenTools.remove(tool.rawValue)
        } else {
            let currentlyVisible = orderedTools.filter { !hiddenTools.contains($0.rawValue) }
            guard currentlyVisible.count > 1 else { return }
            hiddenTools.insert(tool.rawValue)
        }
    }

    func moveTools(from source: IndexSet, to destination: Int) {
        var current = orderedTools.map { $0.rawValue }
        current.move(fromOffsets: source, toOffset: destination)
        toolOrder = current
    }

    func moveTool(_ tool: DrawingTool, offset: Int) {
        var current = orderedTools.map { $0.rawValue }
        guard let idx = current.firstIndex(of: tool.rawValue) else { return }
        let target = idx + offset
        guard target >= 0 && target < current.count else { return }
        current.swapAt(idx, target)
        toolOrder = current
    }

    func resetToolbarDefaults() {
        toolbarPosition = .top
        toolOrder = Self.defaultToolOrderRaw
        hiddenTools = []
        compactToolbar = false
    }

    private struct Snapshot: Codable {
        var appTheme: AppThemeOption?
        var pdfReadingMode: PDFReadingMode?
        var showTabBar: Bool?
        var restoreTabsOnLaunch: Bool?
        var startInHandMode: Bool?
        var autoHideToolbarInScrollMode: Bool?
        var toolbarPosition: ToolbarPosition?
        var toolOrder: [String]?
        var hiddenTools: [String]?
        var drawWithFinger: Bool?
        var pencilDoubleTap: PencilDoubleTapAction?
        var fingerTapUndoRedo: Bool?
        var hapticsEnabled: Bool?
        var keepScreenAwake: Bool?
        var syncMode: SyncBehaviorMode?
        var syncPollSeconds: Double?
        var pdfRenderQuality: PDFRenderQuality?
        var compactToolbar: Bool?
        var quickPresets: [QuickToolPreset]?
        var tapeColorIndex: Int?
    }

    private init() {
        load()
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        loading = true
        defer { loading = false }
        if let v = s.appTheme { appTheme = v }
        if let v = s.pdfReadingMode { pdfReadingMode = v }
        if let v = s.showTabBar { showTabBar = v }
        if let v = s.restoreTabsOnLaunch { restoreTabsOnLaunch = v }
        if let v = s.startInHandMode { startInHandMode = v }
        if let v = s.autoHideToolbarInScrollMode { autoHideToolbarInScrollMode = v }
        if let v = s.toolbarPosition { toolbarPosition = v }
        if let v = s.toolOrder, !v.isEmpty { toolOrder = v }
        if let v = s.hiddenTools { hiddenTools = Set(v) }
        if let v = s.drawWithFinger { drawWithFinger = v }
        if let v = s.pencilDoubleTap { pencilDoubleTap = v }
        if let v = s.fingerTapUndoRedo { fingerTapUndoRedo = v }
        if let v = s.hapticsEnabled { hapticsEnabled = v }
        if let v = s.keepScreenAwake { keepScreenAwake = v }
        if let v = s.syncMode {
            syncMode = v
        } else if let legacyPoll = s.syncPollSeconds, legacyPoll == 0 {
            syncMode = .manual
        }
        if let v = s.pdfRenderQuality { pdfRenderQuality = v }
        if let v = s.compactToolbar { compactToolbar = v }
        if let v = s.quickPresets, !v.isEmpty { quickPresets = v }
        if let v = s.tapeColorIndex { tapeColorIndex = max(0, min(tapeColors.count - 1, v)) }
    }

    private var persistWorkItem: DispatchWorkItem?

    private func persist() {
        guard !loading else { return }
        persistWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.writeSnapshotNow()
        }
        persistWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func writeSnapshotNow() {
        let snap = Snapshot(
            appTheme: appTheme,
            pdfReadingMode: pdfReadingMode,
            showTabBar: showTabBar,
            restoreTabsOnLaunch: restoreTabsOnLaunch,
            startInHandMode: startInHandMode,
            autoHideToolbarInScrollMode: autoHideToolbarInScrollMode,
            toolbarPosition: toolbarPosition,
            toolOrder: toolOrder,
            hiddenTools: Array(hiddenTools),
            drawWithFinger: drawWithFinger,
            pencilDoubleTap: pencilDoubleTap,
            fingerTapUndoRedo: fingerTapUndoRedo,
            hapticsEnabled: hapticsEnabled,
            keepScreenAwake: keepScreenAwake,
            syncMode: syncMode,
            syncPollSeconds: nil,
            pdfRenderQuality: pdfRenderQuality,
            compactToolbar: compactToolbar,
            quickPresets: quickPresets,
            tapeColorIndex: tapeColorIndex
        )
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

enum Haptics {
    @MainActor
    static func light() {
        guard AppSettings.shared.hapticsEnabled else { return }
        let g = UIImpactFeedbackGenerator(style: .light)
        g.impactOccurred()
    }

    @MainActor
    static func selection() {
        guard AppSettings.shared.hapticsEnabled else { return }
        let g = UISelectionFeedbackGenerator()
        g.selectionChanged()
    }

    @MainActor
    static func success() {
        guard AppSettings.shared.hapticsEnabled else { return }
        let g = UINotificationFeedbackGenerator()
        g.notificationOccurred(.success)
    }
}
