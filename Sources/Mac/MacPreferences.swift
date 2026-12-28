import Foundation
import AppKit

enum MacSyncMode: String, CaseIterable {
    case smart = "smart"
    case manual = "manual"

    var title: String {
        switch self {
        case .smart: return "Smart (Idle & Window Return)"
        case .manual: return "Manual Only"
        }
    }
}

enum MacToolMode: Int, CaseIterable {
    case read = 0
    case pen = 1
    case highlighter = 2
    case eraser = 3
    case textBox = 4
    case studyTape = 5
    case lasso = 6

    var title: String {
        switch self {
        case .read: return "Read"
        case .pen: return "Pen"
        case .highlighter: return "Highlight"
        case .eraser: return "Eraser"
        case .textBox: return "Text Box"
        case .studyTape: return "Tape"
        case .lasso: return "Lasso"
        }
    }
}

enum MacPaperMode: String, CaseIterable {
    case original = "original"
    case sepia = "sepia"

    var title: String {
        switch self {
        case .original: return "Original Paper"
        case .sepia: return "Warm Sepia"
        }
    }

    var symbolName: String {
        switch self {
        case .original: return "sun.max"
        case .sepia: return "book.fill"
        }
    }

    var paperColor: NSColor {
        switch self {
        case .original: return .white
        case .sepia: return NSColor(red: 0.965, green: 0.935, blue: 0.870, alpha: 1.0)
        }
    }
}

enum MacLibraryDisplayMode: String {
    case grid = "grid"
    case list = "list"
}

enum MacLibrarySortMode: String, CaseIterable {
    case date = "date"
    case name = "name"
    case annotated = "annotated"

    var title: String {
        switch self {
        case .date: return "Date Modified"
        case .name: return "Name"
        case .annotated: return "Annotated First"
        }
    }
}

extension Notification.Name {
    static let macToolPrefsDidChange = Notification.Name("pencilink.mac.toolPrefsDidChange")
    static let macRenderQualityDidChange = Notification.Name("pencilink.mac.renderQualityDidChange")
    static let macPaperModeDidChange = Notification.Name("pencilink.mac.paperModeDidChange")
    static let macAutoHideChromeDidChange = Notification.Name("pencilink.mac.autoHideChromeDidChange")
}

/// Ultra-lean UserDefaults preferences for Intel macOS (zero SwiftUI / Combine overhead on scroll!).
@MainActor
final class MacPreferences {
    static let shared = MacPreferences()

    private let key = "pencilink.mac.prefs.v1"
    private var loading = false
    private var persistTimer: DispatchSourceTimer?

    var syncMode: MacSyncMode = .smart {
        didSet { if syncMode != oldValue { schedulePersist() } }
    }

    /// `false` = fast bilinear embedded image resampling (vector PDF text stays 100% crisp CoreText, much cooler CPU).
    var highQualityImages: Bool = false {
        didSet {
            if highQualityImages != oldValue {
                schedulePersist()
                NotificationCenter.default.post(name: .macRenderQualityDidChange, object: nil)
            }
        }
    }

    var paperMode: MacPaperMode = .original {
        didSet {
            if paperMode != oldValue {
                schedulePersist()
                NotificationCenter.default.post(name: .macPaperModeDidChange, object: nil)
            }
        }
    }

    var autoHideChromeInReadMode: Bool = true {
        didSet {
            if autoHideChromeInReadMode != oldValue {
                schedulePersist()
                NotificationCenter.default.post(name: .macAutoHideChromeDidChange, object: nil)
            }
        }
    }

    var libraryDisplayMode: MacLibraryDisplayMode = .grid {
        didSet { if libraryDisplayMode != oldValue { schedulePersist() } }
    }

    var librarySortMode: MacLibrarySortMode = .date {
        didSet { if librarySortMode != oldValue { schedulePersist() } }
    }

    // Pen defaults (matching iPadOS Studio Craft palette)
    var penColors: [String] = ["#1c1c1e", "#007aff", "#ff3b30", "#2f855a", "#af52de"] {
        didSet { schedulePersist(); notifyTools() }
    }
    var penColorIndex: Int = 0 {
        didSet { schedulePersist(); notifyTools() }
    }
    var penSizes: [Double] = [1.8, 3.0, 5.2] {
        didSet { schedulePersist(); notifyTools() }
    }
    var penSizeIndex: Int = 1 {
        didSet { schedulePersist(); notifyTools() }
    }
    var penStyle: String = "ball" { // "ball" | "fountain"
        didSet { schedulePersist(); notifyTools() }
    }

    // Eraser defaults
    var eraserMode: String = "stroke" { // "stroke" | "pixel"
        didSet { schedulePersist(); notifyTools() }
    }
    var eraserSizes: [Double] = [8.0, 15.0, 26.0] {
        didSet { schedulePersist(); notifyTools() }
    }
    var eraserSizeIndex: Int = 1 {
        didSet { schedulePersist(); notifyTools() }
    }
    var eraseHlOnly: Bool = false {
        didSet { schedulePersist(); notifyTools() }
    }

    // Highlighter defaults (exact same palette harmony as iPadOS)
    var hlColors: [String] = ["#ffde59", "#69e6a6", "#ff94af", "#74c7ff", "#d0a8ff"] {
        didSet { schedulePersist(); notifyTools() }
    }
    var hlColorIndex: Int = 0 {
        didSet { schedulePersist(); notifyTools() }
    }
    var hlSizes: [Double] = [12.0, 18.0, 26.0] {
        didSet { schedulePersist(); notifyTools() }
    }
    var hlSizeIndex: Int = 1 {
        didSet { schedulePersist(); notifyTools() }
    }
    var hlStraight: Bool = true {
        didSet { schedulePersist(); notifyTools() }
    }

    // Text Box defaults
    var textColors: [String] = ["#1c1c1e", "#007aff", "#ff3b30", "#2f855a", "#af52de"] {
        didSet { schedulePersist(); notifyTools() }
    }
    var textColorIndex: Int = 0 {
        didSet { schedulePersist(); notifyTools() }
    }
    var textSize: Double = 15.0 {
        didSet { schedulePersist(); notifyTools() }
    }
    var textFont: String = "sans" { // "sans" | "serif" | "mono"
        didSet { schedulePersist(); notifyTools() }
    }
    var textBold: Bool = false {
        didSet { schedulePersist(); notifyTools() }
    }
    var textBgHex: String = "" {
        didSet { schedulePersist(); notifyTools() }
    }

    var activePenColorHex: String {
        guard !penColors.isEmpty else { return "#1c1c1e" }
        return penColors[max(0, min(penColors.count - 1, penColorIndex))]
    }

    var activePenSize: Double {
        guard !penSizes.isEmpty else { return 3.0 }
        return penSizes[max(0, min(penSizes.count - 1, penSizeIndex))]
    }

    var activeEraserRadius: Double {
        guard !eraserSizes.isEmpty else { return 15.0 }
        return eraserSizes[max(0, min(eraserSizes.count - 1, eraserSizeIndex))]
    }

    var activeHlColorHex: String {
        guard !hlColors.isEmpty else { return "#ffde59" }
        return hlColors[max(0, min(hlColors.count - 1, hlColorIndex))]
    }

    var activeHlSize: Double {
        guard !hlSizes.isEmpty else { return 18.0 }
        return hlSizes[max(0, min(hlSizes.count - 1, hlSizeIndex))]
    }

    var activeTextColorHex: String {
        guard !textColors.isEmpty else { return "#1c1c1e" }
        return textColors[max(0, min(textColors.count - 1, textColorIndex))]
    }

    var tapeColors: [String] = ["#e8a838", "#4d90d9", "#d95f5f", "#4ca87a"]
    var tapeColorIndex: Int = 0 {
        didSet { schedulePersist(); notifyTools() }
    }
    var activeTapeColorHex: String {
        guard !tapeColors.isEmpty else { return "#e8a838" }
        return tapeColors[max(0, min(tapeColors.count - 1, tapeColorIndex))]
    }

    var quickPresets: [QuickToolPreset] = QuickToolPreset.defaults {
        didSet { schedulePersist(); notifyTools() }
    }

    func applyPreset(_ preset: QuickToolPreset) -> MacToolMode {
        if preset.tool == "highlighter" {
            if let idx = hlColors.firstIndex(where: { $0.caseInsensitiveCompare(preset.colorHex) == .orderedSame }) {
                hlColorIndex = idx
            } else {
                hlColors[0] = preset.colorHex
                hlColorIndex = 0
            }
            if let sIdx = hlSizes.enumerated().min(by: { abs($0.element - preset.size) < abs($1.element - preset.size) })?.offset {
                hlSizeIndex = sIdx
            }
            return .highlighter
        } else {
            if let idx = penColors.firstIndex(where: { $0.caseInsensitiveCompare(preset.colorHex) == .orderedSame }) {
                penColorIndex = idx
            } else {
                penColors[0] = preset.colorHex
                penColorIndex = 0
            }
            if let sIdx = penSizes.enumerated().min(by: { abs($0.element - preset.size) < abs($1.element - preset.size) })?.offset {
                penSizeIndex = sIdx
            }
            penStyle = (preset.style == "fountain") ? "fountain" : "ball"
            return .pen
        }
    }

    func saveCurrentToolToPreset(at index: Int, mode: MacToolMode) {
        guard index >= 0, index < quickPresets.count else { return }
        var copy = quickPresets[index]
        if mode == .highlighter {
            copy.tool = "highlighter"
            copy.colorHex = activeHlColorHex
            copy.size = activeHlSize
            copy.style = "ball"
            copy.name = "HL \(index + 1)"
        } else {
            copy.tool = "pen"
            copy.colorHex = activePenColorHex
            copy.size = activePenSize
            copy.style = penStyle
            copy.name = "Pen \(index + 1)"
        }
        quickPresets[index] = copy
    }

    private struct Snapshot: Codable {
        var syncMode: String?
        var highQualityImages: Bool?
        var paperMode: String?
        var autoHideChromeInReadMode: Bool?
        var libraryDisplayMode: String?
        var librarySortMode: String?
        var penColors: [String]?
        var penColorIndex: Int?
        var penSizes: [Double]?
        var penSizeIndex: Int?
        var penStyle: String?
        var eraserMode: String?
        var eraserSizes: [Double]?
        var eraserSizeIndex: Int?
        var eraseHlOnly: Bool?
        var hlColors: [String]?
        var hlColorIndex: Int?
        var hlSizes: [Double]?
        var hlSizeIndex: Int?
        var hlStraight: Bool?
        var textColors: [String]?
        var textColorIndex: Int?
        var textSize: Double?
        var textFont: String?
        var textBold: Bool?
        var textBgHex: String?
        var tapeColorIndex: Int?
        var quickPresets: [QuickToolPreset]?
    }

    private init() {
        load()
    }

    deinit {
        persistTimer?.cancel()
    }

    private func notifyTools() {
        guard !loading else { return }
        NotificationCenter.default.post(name: .macToolPrefsDidChange, object: nil)
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        loading = true
        defer { loading = false }
        if let v = s.syncMode, let m = MacSyncMode(rawValue: v) { syncMode = m }
        if let hq = s.highQualityImages { highQualityImages = hq }
        if let pm = s.paperMode, let parsed = MacPaperMode(rawValue: pm) { paperMode = parsed }
        if let ah = s.autoHideChromeInReadMode { autoHideChromeInReadMode = ah }
        if let dm = s.libraryDisplayMode, let parsed = MacLibraryDisplayMode(rawValue: dm) { libraryDisplayMode = parsed }
        if let sm = s.librarySortMode, let parsed = MacLibrarySortMode(rawValue: sm) { librarySortMode = parsed }
        if let c = s.penColors, !c.isEmpty { penColors = c }
        if let i = s.penColorIndex { penColorIndex = max(0, min(penColors.count - 1, i)) }
        if let sz = s.penSizes, sz.count == 3 { penSizes = sz }
        if let i = s.penSizeIndex { penSizeIndex = max(0, min(2, i)) }
        if let ps = s.penStyle, ["ball", "fountain"].contains(ps) { penStyle = ps }
        if let em = s.eraserMode, ["stroke", "pixel"].contains(em) { eraserMode = em }
        if let es = s.eraserSizes, es.count == 3 { eraserSizes = es }
        if let ei = s.eraserSizeIndex { eraserSizeIndex = max(0, min(2, ei)) }
        if let eh = s.eraseHlOnly { eraseHlOnly = eh }
        if let c = s.hlColors, !c.isEmpty { hlColors = c }
        if let i = s.hlColorIndex { hlColorIndex = max(0, min(hlColors.count - 1, i)) }
        if let sz = s.hlSizes, sz.count == 3 { hlSizes = sz }
        if let i = s.hlSizeIndex { hlSizeIndex = max(0, min(2, i)) }
        if let b = s.hlStraight { hlStraight = b }
        if let c = s.textColors, !c.isEmpty { textColors = c }
        if let i = s.textColorIndex { textColorIndex = max(0, min(textColors.count - 1, i)) }
        if let sz = s.textSize { textSize = max(8, min(72, sz)) }
        if let f = s.textFont, ["sans", "serif", "mono"].contains(f) { textFont = f }
        if let b = s.textBold { textBold = b }
        if let bg = s.textBgHex { textBgHex = bg }
        if let ti = s.tapeColorIndex { tapeColorIndex = max(0, min(tapeColors.count - 1, ti)) }
        if let qp = s.quickPresets, !qp.isEmpty { quickPresets = qp }
    }

    private func schedulePersist() {
        guard !loading else { return }
        persistTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(250), leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in
            self?.persistTimer?.cancel()
            self?.persistTimer = nil
            self?.writeNow()
        }
        persistTimer = t
        t.resume()
    }

    private func writeNow() {
        let snap = Snapshot(
            syncMode: syncMode.rawValue,
            highQualityImages: highQualityImages,
            paperMode: paperMode.rawValue,
            autoHideChromeInReadMode: autoHideChromeInReadMode,
            libraryDisplayMode: libraryDisplayMode.rawValue,
            librarySortMode: librarySortMode.rawValue,
            penColors: penColors,
            penColorIndex: penColorIndex,
            penSizes: penSizes,
            penSizeIndex: penSizeIndex,
            penStyle: penStyle,
            eraserMode: eraserMode,
            eraserSizes: eraserSizes,
            eraserSizeIndex: eraserSizeIndex,
            eraseHlOnly: eraseHlOnly,
            hlColors: hlColors,
            hlColorIndex: hlColorIndex,
            hlSizes: hlSizes,
            hlSizeIndex: hlSizeIndex,
            hlStraight: hlStraight,
            textColors: textColors,
            textColorIndex: textColorIndex,
            textSize: textSize,
            textFont: textFont,
            textBold: textBold,
            textBgHex: textBgHex,
            tapeColorIndex: tapeColorIndex,
            quickPresets: quickPresets
        )
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
