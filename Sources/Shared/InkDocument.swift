import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum PaperTemplate: String, CaseIterable, Identifiable, Codable {
    case blank = "blank"
    case lined = "lined"
    case grid = "grid"
    case dot = "dot"
    case cornell = "cornell"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .blank: return "Blank"
        case .lined: return "Ruled"
        case .grid: return "Grid"
        case .dot: return "Dot Grid"
        case .cornell: return "Cornell"
        }
    }

    func draw(in ctx: CGContext, size: CGSize) {
        let w = size.width
        let h = size.height
        ctx.saveGState()
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        ctx.fill(CGRect(origin: .zero, size: size))

        switch self {
        case .blank:
            break

        case .lined:
            ctx.setStrokeColor(red: 0.65, green: 0.78, blue: 0.92, alpha: 1.0)
            ctx.setLineWidth(0.8)
            var y: CGFloat = 68
            while y <= h - 42 {
                ctx.move(to: CGPoint(x: 36, y: y))
                ctx.addLine(to: CGPoint(x: w - 36, y: y))
                y += 28
            }
            ctx.strokePath()
            // Subtle vertical margin rule
            ctx.setStrokeColor(red: 0.94, green: 0.66, blue: 0.66, alpha: 0.75)
            ctx.setLineWidth(0.9)
            ctx.move(to: CGPoint(x: 78, y: 36))
            ctx.addLine(to: CGPoint(x: 78, y: h - 36))
            ctx.strokePath()

        case .grid:
            ctx.setStrokeColor(red: 0.78, green: 0.82, blue: 0.88, alpha: 1.0)
            ctx.setLineWidth(0.65)
            let step: CGFloat = 18.0
            var x: CGFloat = 36
            while x <= w - 36 {
                ctx.move(to: CGPoint(x: x, y: 36))
                ctx.addLine(to: CGPoint(x: x, y: h - 36))
                x += step
            }
            var y: CGFloat = 36
            while y <= h - 36 {
                ctx.move(to: CGPoint(x: 36, y: y))
                ctx.addLine(to: CGPoint(x: w - 36, y: y))
                y += step
            }
            ctx.strokePath()

        case .dot:
            ctx.setFillColor(red: 0.54, green: 0.58, blue: 0.65, alpha: 1.0)
            let step: CGFloat = 18.0
            let r: CGFloat = 1.25
            var x: CGFloat = 36
            while x <= w - 36 {
                var y: CGFloat = 36
                while y <= h - 36 {
                    ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    y += step
                }
                x += step
            }

        case .cornell:
            ctx.setStrokeColor(red: 0.65, green: 0.78, blue: 0.92, alpha: 1.0)
            ctx.setLineWidth(0.75)
            var y: CGFloat = 112
            while y <= h - 155 {
                ctx.move(to: CGPoint(x: 175, y: y))
                ctx.addLine(to: CGPoint(x: w - 36, y: y))
                y += 26
            }
            ctx.strokePath()

            ctx.setStrokeColor(red: 0.89, green: 0.48, blue: 0.48, alpha: 1.0)
            ctx.setLineWidth(1.1)
            ctx.move(to: CGPoint(x: 36, y: 84))
            ctx.addLine(to: CGPoint(x: w - 36, y: 84))
            ctx.move(to: CGPoint(x: 175, y: 84))
            ctx.addLine(to: CGPoint(x: 175, y: h - 140))
            ctx.move(to: CGPoint(x: 36, y: h - 140))
            ctx.addLine(to: CGPoint(x: w - 36, y: h - 140))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

struct BlankPage: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var anchor: Int
    var parent: String?
    var ord: Int
    var w: Double
    var h: Double
    var t: Int64
    var src: Int?
    var pattern: String?
    var kind: String?
    var monday: String?
    var ym: String?
    var title: String?
    var tag: String?
    var noteNum: Int?
    var glossPage: Int?

    init(
        id: String,
        anchor: Int,
        parent: String? = nil,
        ord: Int = 0,
        w: Double = 595,
        h: Double = 842,
        t: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        src: Int? = nil,
        pattern: String? = nil
    ) {
        self.id = id
        self.anchor = anchor
        self.parent = parent
        self.ord = ord
        self.w = w
        self.h = h
        self.t = t
        self.src = src
        self.pattern = pattern
    }

    enum CodingKeys: String, CodingKey {
        case id, anchor, parent, ord, w, h, t, src, pattern, kind, monday, ym, title, tag, noteNum, glossPage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        anchor = (try? c.decode(Int.self, forKey: .anchor)) ?? 0
        parent = try? c.decode(String.self, forKey: .parent)
        ord = (try? c.decode(Int.self, forKey: .ord)) ?? 0
        let rw = (try? c.decode(Double.self, forKey: .w)) ?? 595
        let rh = (try? c.decode(Double.self, forKey: .h)) ?? 842
        w = rw > 0 ? rw : 595
        h = rh > 0 ? rh : 842
        if let ti = try? c.decode(Int64.self, forKey: .t) { t = ti } else if let td = try? c.decode(Double.self, forKey: .t) { t = Int64(td.rounded()) } else { t = 0 }
        src = try? c.decode(Int.self, forKey: .src)
        pattern = try? c.decode(String.self, forKey: .pattern)
        kind = try? c.decode(String.self, forKey: .kind)
        monday = try? c.decode(String.self, forKey: .monday)
        ym = try? c.decode(String.self, forKey: .ym)
        title = try? c.decode(String.self, forKey: .title)
        tag = try? c.decode(String.self, forKey: .tag)
        noteNum = try? c.decode(Int.self, forKey: .noteNum)
        glossPage = try? c.decode(Int.self, forKey: .glossPage)
    }
}

struct PageMark: Codable, Equatable, Sendable {
    var on: Bool
    var t: Int64
    var title: String?
    var tag: String?

    init(on: Bool, t: Int64 = Int64(Date().timeIntervalSince1970 * 1000), title: String? = nil, tag: String? = nil) {
        self.on = on
        self.t = t
        self.title = title
        self.tag = tag
    }

    enum CodingKeys: String, CodingKey {
        case on, t, title, tag
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let b = try? c.decode(Bool.self, forKey: .on) {
            on = b
        } else if let n = try? c.decode(Int.self, forKey: .on) {
            on = n != 0
        } else {
            on = false
        }
        if let ti = try? c.decode(Int64.self, forKey: .t) {
            t = ti
        } else if let td = try? c.decode(Double.self, forKey: .t) {
            t = Int64(td.rounded())
        } else {
            t = 0
        }
        title = try? c.decode(String.self, forKey: .title)
        tag = try? c.decode(String.self, forKey: .tag)
    }
}

struct PageSlot: Identifiable, Equatable {
    let index: Int
    let key: String       // "1" for PDF page 1, or "b:<blankId>" for inserted/duplicated page
    let pdfN: Int?        // 1-based original PDF page
    let srcN: Int?        // 1-based duplicated PDF page source
    let blank: BlankPage?
    let size: CGSize
    let originalWidth: CGFloat
    let extendedMargin: ExtendedMarginSpec?

    init(
        index: Int,
        key: String,
        pdfN: Int?,
        srcN: Int?,
        blank: BlankPage?,
        size: CGSize,
        originalWidth: CGFloat? = nil,
        extendedMargin: ExtendedMarginSpec? = nil
    ) {
        self.index = index
        self.key = key
        self.pdfN = pdfN
        self.srcN = srcN
        self.blank = blank
        self.size = size
        self.originalWidth = originalWidth ?? size.width
        self.extendedMargin = extendedMargin
    }

    var id: String { key }
    var isAddedPage: Bool { blank != nil }
    var effectivePDFPageNumber: Int? { pdfN ?? srcN }
    var hasExtendedMargin: Bool { (extendedMargin?.enabled == true) && size.width > originalWidth + 0.5 }
    var template: PaperTemplate {
        PaperTemplate(rawValue: blank?.pattern ?? "blank") ?? .blank
    }
}

struct InkPoint: Equatable {
    var x: CGFloat
    var y: CGFloat
    var p: CGFloat
    var t: Double
}

struct InkStroke: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var t: Int64
    var tool: String          // "pen" | "highlighter"
    var style: String?        // "ball" | "fountain" | "brush"
    var color: String         // "#rrggbb"
    var size: Double
    var pts: [Double] {       // Flat [x0, y0, p0, x1, y1, p1, ...] in PDF points (top-left origin)
        didSet { _cachedBBox = Self.computeBBox(pts) }
    }
    var straight: Bool?
    var _bakedSmooth: Bool?
    var _smoothLevel: Int?
    var _sens: Double?
    var _smartShape: String?
    var layerId: String?

    /// Non-serialized O(1) cached bounding box (eliminates scanning all stroke points on every draw & erase pass!).
    private var _cachedBBox: CGRect

    enum CodingKeys: String, CodingKey {
        case id, t, tool, style, color, size, pts, straight, _bakedSmooth, _smoothLevel, _sens, _smartShape, layerId
    }

    init(
        id: String,
        t: Int64,
        tool: String,
        style: String?,
        color: String,
        size: Double,
        pts: [Double],
        straight: Bool?,
        _bakedSmooth: Bool?,
        _smoothLevel: Int?,
        _sens: Double?,
        _smartShape: String?,
        layerId: String? = nil
    ) {
        self.id = id
        self.t = t
        self.tool = tool
        self.style = style
        self.color = color
        self.size = size
        self.pts = pts
        self.straight = straight
        self._bakedSmooth = _bakedSmooth
        self._smoothLevel = _smoothLevel
        self._sens = _sens
        self._smartShape = _smartShape
        self.layerId = (layerId == nil || layerId == "" || layerId == "default") ? nil : layerId
        self._cachedBBox = Self.computeBBox(pts)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        t = try c.decode(Int64.self, forKey: .t)
        tool = try c.decode(String.self, forKey: .tool)
        style = try c.decodeIfPresent(String.self, forKey: .style)
        color = try c.decode(String.self, forKey: .color)
        size = try c.decode(Double.self, forKey: .size)
        pts = try c.decode([Double].self, forKey: .pts)
        straight = try c.decodeIfPresent(Bool.self, forKey: .straight)
        _bakedSmooth = try c.decodeIfPresent(Bool.self, forKey: ._bakedSmooth)
        _smoothLevel = try c.decodeIfPresent(Int.self, forKey: ._smoothLevel)
        _sens = try c.decodeIfPresent(Double.self, forKey: ._sens)
        _smartShape = try c.decodeIfPresent(String.self, forKey: ._smartShape)
        let rawLayer = try c.decodeIfPresent(String.self, forKey: .layerId)
        layerId = (rawLayer == nil || rawLayer == "" || rawLayer == "default") ? nil : rawLayer
        _cachedBBox = Self.computeBBox(pts)
    }

    /// Compact encoder omitting redundant default values (100% compatible with Obsidian Pencil Ink & older builds).
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(t, forKey: .t)
        try c.encode(tool, forKey: .tool)
        if let style, !(tool == "highlighter" && style == "ball") {
            try c.encode(style, forKey: .style)
        }
        try c.encode(color, forKey: .color)
        try c.encode(size, forKey: .size)
        try c.encode(pts, forKey: .pts)
        if straight == true { try c.encode(true, forKey: .straight) }
        if _bakedSmooth == true { try c.encode(true, forKey: ._bakedSmooth) }
        if let lvl = _smoothLevel, lvl > 0 { try c.encode(lvl, forKey: ._smoothLevel) }
        if let sens = _sens, abs(sens - 1.0) > 0.001 { try c.encode(sens, forKey: ._sens) }
        if let shape = _smartShape, !shape.isEmpty { try c.encode(shape, forKey: ._smartShape) }
        if let lid = layerId, !lid.isEmpty, lid != "default" { try c.encode(lid, forKey: .layerId) }
    }

    static func == (lhs: InkStroke, rhs: InkStroke) -> Bool {
        lhs.id == rhs.id &&
        lhs.t == rhs.t &&
        lhs.tool == rhs.tool &&
        lhs.style == rhs.style &&
        lhs.color == rhs.color &&
        lhs.size == rhs.size &&
        lhs.pts == rhs.pts &&
        lhs.straight == rhs.straight &&
        lhs._bakedSmooth == rhs._bakedSmooth &&
        lhs._smoothLevel == rhs._smoothLevel &&
        lhs._sens == rhs._sens &&
        lhs._smartShape == rhs._smartShape &&
        lhs.layerId == rhs.layerId
    }

    var pointCount: Int { pts.count / 3 }

    func boundingBox() -> CGRect {
        _cachedBBox
    }

    private static func computeBBox(_ pts: [Double]) -> CGRect {
        let n = pts.count / 3
        guard n > 0 else { return .zero }
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for i in 0..<n {
            let x = CGFloat(pts[i * 3])
            let y = CGFloat(pts[i * 3 + 1])
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    static func newID() -> String {
        let ts = String(Int64(Date().timeIntervalSince1970 * 1000), radix: 36)
        let rand = String(UInt32.random(in: 0..<UInt32.max), radix: 36).prefix(6)
        return "\(ts)-\(rand)"
    }
}


struct InkTextBox: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var t: Int64
    var x: Double
    var y: Double
    var w: Double
    var text: String
    var fontSize: Double
    var color: String
    var fontName: String?   // "sans" | "serif" | "mono"
    var bold: Bool?
    var bgColor: String?    // nil = clear, or hex tint
    var lineHeight: Double? // exact PDF-point line pitch when snapped to a template/journal grid
    var layerId: String?

    init(
        id: String = InkStroke.newID(),
        t: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        x: Double,
        y: Double,
        w: Double = 220,
        text: String = "",
        fontSize: Double = 16,
        color: String = "#1c1c1e",
        fontName: String? = "sans",
        bold: Bool? = false,
        bgColor: String? = nil,
        lineHeight: Double? = nil,
        layerId: String? = nil
    ) {
        self.id = id
        self.t = t
        self.x = x
        self.y = y
        self.w = max(60, w)
        self.text = text
        self.fontSize = max(8, min(96, fontSize))
        self.color = color
        self.fontName = fontName
        self.bold = bold
        self.bgColor = bgColor
        self.lineHeight = (lineHeight.flatMap { $0 > 0 ? $0 : nil })
        self.layerId = (layerId == nil || layerId == "" || layerId == "default") ? nil : layerId
    }

    enum CodingKeys: String, CodingKey {
        case id, t, x, y, w, text, fontSize, color, fontName, bold, bgColor, lineHeight, layerId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        if let ti = try? c.decode(Int64.self, forKey: .t) { t = ti }
        else if let td = try? c.decode(Double.self, forKey: .t) { t = Int64(td.rounded()) }
        else { t = 0 }
        x = (try? c.decode(Double.self, forKey: .x)) ?? 40
        y = (try? c.decode(Double.self, forKey: .y)) ?? 40
        w = max(60, (try? c.decode(Double.self, forKey: .w)) ?? 220)
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        fontSize = max(8, min(96, (try? c.decode(Double.self, forKey: .fontSize)) ?? 16))
        color = (try? c.decode(String.self, forKey: .color)) ?? "#1c1c1e"
        fontName = try? c.decode(String.self, forKey: .fontName)
        bold = try? c.decode(Bool.self, forKey: .bold)
        bgColor = try? c.decode(String.self, forKey: .bgColor)
        if let lh = try? c.decode(Double.self, forKey: .lineHeight), lh > 0 {
            lineHeight = lh
        } else {
            lineHeight = nil
        }
        let rawLayer = try? c.decode(String.self, forKey: .layerId)
        layerId = (rawLayer == nil || rawLayer == "" || rawLayer == "default") ? nil : rawLayer
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(t, forKey: .t)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(text, forKey: .text)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(color, forKey: .color)
        if let f = fontName, !f.isEmpty, f != "sans" { try c.encode(f, forKey: .fontName) }
        if bold == true { try c.encode(true, forKey: .bold) }
        if let bg = bgColor, !bg.isEmpty { try c.encode(bg, forKey: .bgColor) }
        if let lh = lineHeight, lh > 0 { try c.encode(lh, forKey: .lineHeight) }
        if let lid = layerId, !lid.isEmpty, lid != "default" { try c.encode(lid, forKey: .layerId) }
    }

    func resolvedFont() -> PlatformFont {
        TextBoxRenderCache.shared.font(name: fontName ?? "sans", size: fontSize, bold: bold == true)
    }

    func resolvedParagraphStyle(scale: CGFloat = 1.0) -> NSParagraphStyle {
        TextBoxRenderCache.shared.paragraphStyle(lineHeight: lineHeight, scale: scale)
    }

    #if canImport(UIKit)
    func resolvedUIFont() -> UIFont { resolvedFont() }
    #endif

    func measuredRect() -> CGRect {
        let h = TextBoxRenderCache.shared.measuredHeight(
            text: text,
            width: w,
            fontName: fontName ?? "sans",
            fontSize: fontSize,
            bold: bold == true,
            lineHeight: lineHeight
        )
        return CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: h)
    }
}

struct InkDocument: Codable, Sendable {
    var version: Int
    var name: String
    var pages: [String: [InkStroke]]
    var deleted: [String: Int64]
    var updated: Int64
    var blanks: [String: BlankPage]
    var bookmarks: [String: PageMark]
    var removed: [String: PageMark]
    var texts: [String: [InkTextBox]]
    var tapes: [String: [StudyTapeItem]]
    var layers: [AnnotationLayer]
    var extendedMargins: [String: ExtendedMarginSpec]
    var pinnedPages: [String: PageMark]
    var images: [String: [InkImageItem]]
    var links: [String: [PageDeepLink]]

    enum CodingKeys: String, CodingKey {
        case version, name, pages, deleted, updated, blanks, bookmarks, removed, texts
        case tapes, layers, extendedMargins, pinnedPages, images, links
    }

    init(
        version: Int = 1,
        name: String = "",
        pages: [String: [InkStroke]] = [:],
        deleted: [String: Int64] = [:],
        updated: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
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
        self.version = version
        self.name = name
        self.pages = pages
        self.deleted = deleted
        self.updated = updated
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
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        pages = (try? c.decode([String: [InkStroke]].self, forKey: .pages)) ?? [:]
        deleted = (try? c.decode([String: Int64].self, forKey: .deleted)) ?? [:]
        updated = (try? c.decode(Int64.self, forKey: .updated)) ?? 0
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

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(name, forKey: .name)
        try c.encode(pages, forKey: .pages)
        try c.encode(deleted, forKey: .deleted)
        try c.encode(updated, forKey: .updated)
        try c.encode(blanks, forKey: .blanks)
        try c.encode(bookmarks, forKey: .bookmarks)
        try c.encode(removed, forKey: .removed)
        try c.encode(texts, forKey: .texts)
        if !tapes.isEmpty { try c.encode(tapes, forKey: .tapes) }
        if !layers.isEmpty { try c.encode(layers, forKey: .layers) }
        if !extendedMargins.isEmpty { try c.encode(extendedMargins, forKey: .extendedMargins) }
        if !pinnedPages.isEmpty { try c.encode(pinnedPages, forKey: .pinnedPages) }
        if !images.isEmpty { try c.encode(images, forKey: .images) }
        if !links.isEmpty { try c.encode(links, forKey: .links) }
    }

    static func blankKey(_ id: String) -> String { "b:" + id }

    static func empty(name: String) -> InkDocument {
        InkDocument(name: name)
    }

    func isBookmarked(_ key: String) -> Bool {
        bookmarks[key]?.on == true
    }

    func isRemoved(pdfN: Int) -> Bool {
        removed[String(pdfN)]?.on == true
    }

    var removedCount: Int {
        removed.values.filter { $0.on }.count
    }

    func isPinned(_ key: String) -> Bool {
        pinnedPages[key]?.on == true
    }

    var hasStudyExtras: Bool {
        tapes.values.contains(where: { !$0.isEmpty }) ||
        !layers.isEmpty ||
        !extendedMargins.isEmpty ||
        !pinnedPages.isEmpty ||
        images.values.contains(where: { !$0.isEmpty }) ||
        links.values.contains(where: { !$0.isEmpty })
    }

    /// Pure O(N) helper returning all page keys with strokes, typed notes, active bookmarks, pinned status, Study Tape, images, or deep links.
    func annotatedPageKeys(slots: [PageSlot]) -> Set<String> {
        var out = Set<String>()
        out.reserveCapacity(min(slots.count, 128))
        for slot in slots {
            let k = slot.key
            if let s = pages[k], !s.isEmpty { out.insert(k); continue }
            if let t = texts[k], !t.isEmpty { out.insert(k); continue }
            if isBookmarked(k) || isPinned(k) { out.insert(k); continue }
            if let tp = tapes[k], !tp.isEmpty { out.insert(k); continue }
            if let im = images[k], !im.isEmpty { out.insert(k); continue }
            if let ln = links[k], !ln.isEmpty { out.insert(k); continue }
            if let em = extendedMargins[k], em.enabled { out.insert(k); continue }
        }
        return out
    }

    var hasAnyContent: Bool {
        if pages.values.contains(where: { !$0.isEmpty }) { return true }
        if !blanks.isEmpty { return true }
        if bookmarks.values.contains(where: { $0.on }) || bookmarks["__hobo__"] != nil { return true }
        if removed.values.contains(where: { $0.on }) { return true }
        if texts.values.contains(where: { !$0.isEmpty }) { return true }
        if tapes.values.contains(where: { !$0.isEmpty }) { return true }
        if images.values.contains(where: { !$0.isEmpty }) { return true }
        if links.values.contains(where: { !$0.isEmpty }) { return true }
        if !layers.isEmpty || !extendedMargins.isEmpty || pinnedPages.values.contains(where: { $0.on }) { return true }
        return false
    }

    /// Exact port of Obsidian Pencil Ink's `layoutBlanks` tree-ordering algorithm.
    mutating func layoutBlanks() {
        guard !blanks.isEmpty else { return }

        // Ensure legacy blanks without parent get chained under their anchor
        var legacyGroups: [Int: [BlankPage]] = [:]
        for b in blanks.values where b.parent == nil {
            let a = max(0, b.anchor)
            legacyGroups[a, default: []].append(b)
        }
        for (anchor, var grp) in legacyGroups {
            grp.sort {
                if $0.ord != $1.ord { return $0.ord < $1.ord }
                if $0.t != $1.t { return $0.t < $1.t }
                return $0.id < $1.id
            }
            var prev = anchor == 0 ? "0" : String(anchor)
            for var b in grp {
                b.anchor = anchor
                b.parent = prev
                blanks[b.id] = b
                prev = InkDocument.blankKey(b.id)
            }
        }

        let ids = Set(blanks.keys)
        let rootOf: (Int) -> String = { $0 <= 0 ? "0" : String($0) }
        var kids: [String: [BlankPage]] = [:]
        for b in blanks.values {
            let par = b.parent ?? rootOf(b.anchor)
            let orphan = par.hasPrefix("b:") && !ids.contains(String(par.dropFirst(2)))
            let key = orphan ? rootOf(b.anchor) : par
            kids[key, default: []].append(b)
        }

        for key in kids.keys {
            kids[key]?.sort { x, y in
                let xHobo = (x.kind ?? "").hasPrefix("hobo-")
                let yHobo = (y.kind ?? "").hasPrefix("hobo-")
                if xHobo && yHobo {
                    return x.t != y.t ? x.t < y.t : x.id < y.id
                }
                return x.t != y.t ? x.t > y.t : x.id > y.id
            }
        }

        var visited = Set<String>()
        var roots = Set<String>(["0"])
        for b in blanks.values { roots.insert(rootOf(b.anchor)) }

        for r in roots {
            let anchor = (r == "0") ? 0 : (Int(r) ?? 0)
            var seq = 0
            var stack: [(list: [BlankPage], idx: Int)] = [(kids[r] ?? [], 0)]
            while !stack.isEmpty {
                let topIdx = stack.count - 1
                if stack[topIdx].idx >= stack[topIdx].list.count {
                    stack.removeLast()
                    continue
                }
                let b = stack[topIdx].list[stack[topIdx].idx]
                stack[topIdx].idx += 1
                if visited.contains(b.id) { continue }
                visited.insert(b.id)
                if var stored = blanks[b.id] {
                    stored.anchor = anchor
                    stored.ord = seq
                    blanks[b.id] = stored
                    seq += 1
                }
                if let childList = kids[InkDocument.blankKey(b.id)], !childList.isEmpty {
                    stack.append((childList, 0))
                }
            }
        }
    }

    static func placeBlankTree(after slot: PageSlot?) -> (parent: String, anchor: Int, t: Int64) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        guard let slot = slot else { return ("0", 0, now) }
        if let blank = slot.blank {
            return (blankKey(blank.id), blank.anchor, now)
        }
        let n = slot.pdfN ?? 0
        return (n <= 0 ? "0" : String(n), max(0, n), now)
    }

    /// Builds the ordered list of visible page slots (original non-removed PDF pages + interleaved blank/duplicated pages).
    mutating func buildPageSlots(pdfPageSizes: [CGSize], defaultSize: CGSize = CGSize(width: 595, height: 842)) -> [PageSlot] {
        layoutBlanks()
        let numPages = pdfPageSizes.count
        var groups: [Int: [BlankPage]] = [:]
        for b in blanks.values {
            let a = max(0, min(numPages, b.anchor))
            groups[a, default: []].append(b)
        }
        for k in groups.keys {
            groups[k]?.sort { $0.ord != $1.ord ? $0.ord < $1.ord : $0.id < $1.id }
        }

        var out: [PageSlot] = []
        func makeSlot(index: Int, key: String, pdfN: Int?, srcN: Int?, blank: BlankPage?, baseSize: CGSize) -> PageSlot {
            let em = extendedMargins[key]
            if let em = em, em.enabled {
                let expandedW = (Double(baseSize.width) * (1.0 + em.extraWidthFraction)).rounded()
                return PageSlot(
                    index: index,
                    key: key,
                    pdfN: pdfN,
                    srcN: srcN,
                    blank: blank,
                    size: CGSize(width: CGFloat(expandedW), height: baseSize.height),
                    originalWidth: baseSize.width,
                    extendedMargin: em
                )
            }
            return PageSlot(index: index, key: key, pdfN: pdfN, srcN: srcN, blank: blank, size: baseSize)
        }

        func appendBlanks(for anchor: Int) {
            for b in groups[anchor] ?? [] {
                let sz = CGSize(width: b.w > 0 ? b.w : Double(defaultSize.width), height: b.h > 0 ? b.h : Double(defaultSize.height))
                out.append(makeSlot(index: out.count, key: InkDocument.blankKey(b.id), pdfN: nil, srcN: b.src, blank: b, baseSize: sz))
            }
        }

        appendBlanks(for: 0)
        if numPages > 0 {
            for n in 1...numPages {
                if !isRemoved(pdfN: n) {
                    let sz = pdfPageSizes[n - 1]
                    out.append(makeSlot(index: out.count, key: String(n), pdfN: n, srcN: nil, blank: nil, baseSize: sz))
                }
                appendBlanks(for: n)
            }
        }
        return out
    }

    static func sidecarURL(for pdfURL: URL) -> URL {
        URL(fileURLWithPath: pdfURL.path + ".ink.json")
    }

    static func load(for pdfURL: URL) -> InkDocument {
        let url = sidecarURL(for: pdfURL)
        let walExists = FileManager.default.fileExists(atPath: InkWALStore.walURL(for: pdfURL).path)
        // Fast-path: avoid NSFileCoordinator XPC wakeup on fresh textbooks without `.ink.json` or `.ink.wal`!
        if !FileManager.default.fileExists(atPath: url.path) {
            var doc = InkDocument.empty(name: pdfURL.lastPathComponent)
            if walExists {
                InkWALStore.replay(into: &doc, for: pdfURL)
            }
            return doc
        }
        var loadedData: Data?
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { coordURL in
            if FileManager.default.fileExists(atPath: coordURL.path) {
                loadedData = try? Data(contentsOf: coordURL)
            }
        }
        if loadedData == nil, FileManager.default.fileExists(atPath: url.path) {
            loadedData = try? Data(contentsOf: url)
        }
        var doc: InkDocument
        if let data = loadedData,
           let decoded = try? JSONDecoder().decode(InkDocument.self, from: data) {
            doc = decoded
        } else {
            doc = .empty(name: pdfURL.lastPathComponent)
        }
        if walExists {
            InkWALStore.replay(into: &doc, for: pdfURL)
        }
        return doc
    }

    func save(for pdfURL: URL) throws {
        var copy = self
        copy.pages = copy.pages.filter { !$0.value.isEmpty }
        copy.texts = copy.texts.filter { !$0.value.isEmpty }
        copy.tapes = copy.tapes.filter { !$0.value.isEmpty }
        copy.images = copy.images.filter { !$0.value.isEmpty }
        copy.links = copy.links.filter { !$0.value.isEmpty }
        copy.updated = Int64(Date().timeIntervalSince1970 * 1000)
        let encoder = JSONEncoder()
        let data = try encoder.encode(copy)
        let url = InkDocument.sidecarURL(for: pdfURL)
        let parentDir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var coordError: NSError?
        var writeError: Error?
        var didWrite = false
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { coordURL in
            do {
                try data.write(to: coordURL, options: .atomic)
                didWrite = true
            } catch {
                writeError = error
            }
        }
        if !didWrite || writeError != nil || coordError != nil {
            // LiveContainer & external file-provider fallback: direct atomic write if NSFileCoordinator balks
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                throw writeError ?? coordError ?? error
            }
        }
        InkWALStore.deleteWAL(for: pdfURL)
    }
}

/// Thread-safe O(1) cache for `InkTextBox` fonts, paragraph styles & measured heights (eliminates per-draw NSLayoutManager churn!).
final class TextBoxRenderCache {
    static let shared = TextBoxRenderCache()
    private let lock = NSLock()
    private var fonts: [String: PlatformFont] = [:]
    private var paragraphStyles: [Int: NSParagraphStyle] = [:]
    private var heights: [String: CGFloat] = [:]

    func paragraphStyle(lineHeight: Double?, scale: CGFloat = 1.0) -> NSParagraphStyle {
        let scaledLH: CGFloat = (lineHeight.flatMap { $0 > 0 ? CGFloat($0) * max(0.1, scale) : nil }) ?? 0
        let bucket = Int((scaledLH * 10).rounded())
        lock.lock()
        if let hit = paragraphStyles[bucket] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byWordWrapping
        if scaledLH > 0 {
            let lh = CGFloat(bucket) / 10.0
            p.minimumLineHeight = lh
            p.maximumLineHeight = lh
        }
        let immutable = p.copy() as! NSParagraphStyle
        lock.lock()
        if paragraphStyles.count > 128 { paragraphStyles.removeAll(keepingCapacity: true) }
        paragraphStyles[bucket] = immutable
        lock.unlock()
        return immutable
    }

    func font(name: String, size: Double, bold: Bool) -> PlatformFont {
        let key = "\(name)|\(Int((size * 10).rounded()))|\(bold ? 1 : 0)"
        lock.lock()
        if let hit = fonts[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let sz = CGFloat(size)
        let resolved: PlatformFont
        switch name {
        case "serif":
            resolved = PlatformFont(name: bold ? "Georgia-Bold" : "Georgia", size: sz)
                ?? PlatformFont.systemFont(ofSize: sz, weight: bold ? .bold : .regular)
        case "mono":
            resolved = PlatformFont.monospacedSystemFont(ofSize: sz, weight: bold ? .bold : .regular)
        default:
            resolved = PlatformFont.systemFont(ofSize: sz, weight: bold ? .bold : .regular)
        }

        lock.lock()
        if fonts.count > 128 { fonts.removeAll(keepingCapacity: true) }
        fonts[key] = resolved
        lock.unlock()
        return resolved
    }

    func measuredHeight(
        text: String,
        width: Double,
        fontName: String,
        fontSize: Double,
        bold: Bool,
        lineHeight: Double? = nil
    ) -> CGFloat {
        let wBucket = Int((width * 10).rounded())
        let sBucket = Int((fontSize * 10).rounded())
        let lhBucket = Int(((lineHeight ?? 0) * 10).rounded())
        let cacheKey = "\(fontName)|\(sBucket)|\(bold ? 1 : 0)|\(lhBucket)|\(wBucket)|\(text)"
        lock.lock()
        if let hit = heights[cacheKey] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let padX: CGFloat = TemplateLineGrid.padX
        let padY: CGFloat = TemplateLineGrid.padY
        let f = font(name: fontName, size: fontSize, bold: bold)
        let para = paragraphStyle(lineHeight: lineHeight)
        let str = (text.isEmpty ? " " : text) as NSString
        let constraint = CGSize(width: max(48, CGFloat(width) - padX * 2), height: 4000)
        let bounds = str.boundingRect(
            with: constraint,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: f, .paragraphStyle: para],
            context: nil
        )
        let minLineH = max(f.lineHeight, (lineHeight.flatMap { $0 > 0 ? CGFloat($0) : nil }) ?? 0)
        let h = max(minLineH + padY * 2 + 2, ceil(bounds.height) + padY * 2 + 4)

        lock.lock()
        if heights.count > 512 { heights.removeAll(keepingCapacity: true) }
        heights[cacheKey] = h
        lock.unlock()
        return h
    }
}

private final class HexColorCache {
    static let shared = HexColorCache()
    private let lock = NSLock()
    private var normal: [String: PlatformColor] = [:]
    func color(for hex: String) -> PlatformColor {
        lock.lock()
        if let hit = normal[hex] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        let parsed = PlatformColor(hex: hex)
        lock.lock()
        if normal.count > 256 { normal.removeAll(keepingCapacity: true) }
        normal[hex] = parsed
        lock.unlock()
        return parsed
    }
}

extension PlatformColor {
    static func cached(hex: String) -> PlatformColor {
        HexColorCache.shared.color(for: hex)
    }

    /// Safe sRGB component extraction (avoids NSColor Objective-C exceptions on grayscale/catalog colors on macOS!).
    func safeRGBAComponents() -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
        #if canImport(UIKit)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return (r, g, b, a)
        #elseif canImport(AppKit)
        guard let srgb = usingColorSpace(.sRGB) else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
        #endif
    }

    convenience init(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        if cleaned.count == 6 {
            self.init(
                red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
                green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
                blue: CGFloat(rgb & 0xFF) / 255.0,
                alpha: 1.0
            )
        } else {
            self.init(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
        }
    }

    func toHexString() -> String {
        if let rgba = safeRGBAComponents() {
            return String(
                format: "#%02x%02x%02x",
                Int(round(max(0, min(1, rgba.r)) * 255)),
                Int(round(max(0, min(1, rgba.g)) * 255)),
                Int(round(max(0, min(1, rgba.b)) * 255))
            )
        }
        return "#1c1c1e"
    }
}
