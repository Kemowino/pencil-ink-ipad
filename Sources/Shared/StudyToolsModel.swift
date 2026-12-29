import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Study Tape (Interactive Occlusion Strip)

struct StudyTapeItem: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var t: Int64
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var color: String
    var revealed: Bool?

    init(
        id: String = InkStroke.newID(),
        t: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        x: Double,
        y: Double,
        w: Double,
        h: Double,
        color: String = "#e8a838",
        revealed: Bool? = nil
    ) {
        self.id = id
        self.t = t
        self.x = x
        self.y = y
        self.w = max(12.0, w)
        self.h = max(10.0, h)
        self.color = color
        self.revealed = (revealed == true) ? true : nil
    }

    enum CodingKeys: String, CodingKey {
        case id, t, x, y, w, h, color, revealed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        if let ti = try? c.decode(Int64.self, forKey: .t) { t = ti }
        else if let td = try? c.decode(Double.self, forKey: .t) { t = Int64(td.rounded()) }
        else { t = 0 }
        x = (try? c.decode(Double.self, forKey: .x)) ?? 40
        y = (try? c.decode(Double.self, forKey: .y)) ?? 40
        w = max(12.0, (try? c.decode(Double.self, forKey: .w)) ?? 80)
        h = max(10.0, (try? c.decode(Double.self, forKey: .h)) ?? 20)
        color = (try? c.decode(String.self, forKey: .color)) ?? "#e8a838"
        let rev = try? c.decode(Bool.self, forKey: .revealed)
        revealed = (rev == true) ? true : nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(t, forKey: .t)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        try c.encode(color, forKey: .color)
        if revealed == true { try c.encode(true, forKey: .revealed) }
    }

    func rect() -> CGRect {
        CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h))
    }

    var isRevealed: Bool { revealed == true }

    static func hitTest(at pagePt: CGPoint, in items: [StudyTapeItem]) -> Int? {
        guard !items.isEmpty else { return nil }
        for idx in stride(from: items.count - 1, through: 0, by: -1) {
            if items[idx].rect().insetBy(dx: -4, dy: -4).contains(pagePt) {
                return idx
            }
        }
        return nil
    }
}

// MARK: - Non-Destructive Annotation Layers

struct AnnotationLayer: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var visible: Bool
    var order: Int
    var t: Int64

    init(
        id: String = InkStroke.newID(),
        name: String,
        visible: Bool = true,
        order: Int = 0,
        t: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.name = name
        self.visible = visible
        self.order = order
        self.t = t
    }

    enum CodingKeys: String, CodingKey { case id, name, visible, order, t }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Layer"
        visible = (try? c.decode(Bool.self, forKey: .visible)) ?? true
        order = (try? c.decode(Int.self, forKey: .order)) ?? 0
        if let ti = try? c.decode(Int64.self, forKey: .t) { t = ti }
        else if let td = try? c.decode(Double.self, forKey: .t) { t = Int64(td.rounded()) }
        else { t = 0 }
    }
}

// MARK: - Extended Right Margin Spec

struct ExtendedMarginSpec: Codable, Equatable, Sendable {
    var enabled: Bool
    var extraWidthFraction: Double
    var template: String // "lined" | "grid"
    var t: Int64

    init(
        enabled: Bool = true,
        extraWidthFraction: Double = 0.40,
        template: String = "lined",
        t: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.enabled = enabled
        self.extraWidthFraction = max(0.15, min(1.0, extraWidthFraction))
        self.template = (template == "grid") ? "grid" : "lined"
        self.t = t
    }

    enum CodingKeys: String, CodingKey { case enabled, extraWidthFraction, template, t }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        let frac = (try? c.decode(Double.self, forKey: .extraWidthFraction)) ?? 0.40
        extraWidthFraction = max(0.15, min(1.0, frac))
        let tpl = (try? c.decode(String.self, forKey: .template)) ?? "lined"
        template = (tpl == "grid") ? "grid" : "lined"
        if let ti = try? c.decode(Int64.self, forKey: .t) { t = ti }
        else if let td = try? c.decode(Double.self, forKey: .t) { t = Int64(td.rounded()) }
        else { t = 0 }
    }
}

// MARK: - Quick Tool Presets

struct QuickToolPreset: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var tool: String    // "pen" | "highlighter"
    var colorHex: String
    var size: Double
    var style: String   // "ball" | "fountain" | "brush"

    init(id: String, name: String, tool: String, colorHex: String, size: Double, style: String = "ball") {
        self.id = id
        self.name = name
        self.tool = tool
        self.colorHex = colorHex
        self.size = size
        self.style = style
    }

    static let defaults: [QuickToolPreset] = [
        QuickToolPreset(id: "p1", name: "Fine Black", tool: "pen", colorHex: "#1c1c1e", size: 1.8, style: "ball"),
        QuickToolPreset(id: "p2", name: "Red Header", tool: "pen", colorHex: "#c93838", size: 3.2, style: "fountain"),
        QuickToolPreset(id: "p3", name: "Blue Notes", tool: "pen", colorHex: "#1d5fa7", size: 2.2, style: "ball"),
        QuickToolPreset(id: "p4", name: "Yellow HL", tool: "highlighter", colorHex: "#ffde59", size: 18.0, style: "ball")
    ]
}

// MARK: - Shared Pure Study-Tools Helpers & Vector Drawing

enum StudyToolsEngine {
    static let defaultLayerID = "default"

    // MARK: Layers

    static func effectiveLayerID(_ raw: String?) -> String {
        guard let raw = raw, !raw.isEmpty else { return defaultLayerID }
        return raw
    }

    static func hiddenLayerIDs(in doc: InkDocument) -> Set<String> {
        guard !doc.layers.isEmpty else { return [] }
        var hidden = Set<String>()
        for layer in doc.layers where !layer.visible {
            hidden.insert(layer.id)
        }
        return hidden
    }

    static func visibleStrokes(forPageKey key: String, in doc: InkDocument) -> [InkStroke] {
        let all = doc.pages[key] ?? []
        guard !doc.layers.isEmpty, !all.isEmpty else { return all }
        let hidden = hiddenLayerIDs(in: doc)
        guard !hidden.isEmpty else { return all }
        return all.filter { !hidden.contains(effectiveLayerID($0.layerId)) }
    }

    static func visibleTextBoxes(forPageKey key: String, in doc: InkDocument) -> [InkTextBox] {
        let all = doc.texts[key] ?? []
        guard !doc.layers.isEmpty, !all.isEmpty else { return all }
        let hidden = hiddenLayerIDs(in: doc)
        guard !hidden.isEmpty else { return all }
        return all.filter { !hidden.contains(effectiveLayerID($0.layerId)) }
    }

    @discardableResult
    static func ensureDefaultLayerIfEmpty(in doc: inout InkDocument) -> AnnotationLayer {
        if let existing = doc.layers.first { return existing }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let def = AnnotationLayer(id: defaultLayerID, name: "Default", visible: true, order: 0, t: nowMs)
        doc.layers = [def]
        return def
    }

    @discardableResult
    static func addLayer(name: String, to doc: inout InkDocument) -> AnnotationLayer {
        _ = ensureDefaultLayerIfEmpty(in: &doc)
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextOrder = (doc.layers.map(\.order).max() ?? -1) + 1
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let layer = AnnotationLayer(
            id: "ly-\(InkStroke.newID())",
            name: clean.isEmpty ? "Layer \(doc.layers.count + 1)" : clean,
            visible: true,
            order: nextOrder,
            t: nowMs
        )
        doc.layers.append(layer)
        doc.updated = max(doc.updated, nowMs)
        return layer
    }

    static func toggleLayerVisibility(id: String, in doc: inout InkDocument) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard let idx = doc.layers.firstIndex(where: { $0.id == id }) else { return }
        doc.layers[idx].visible.toggle()
        doc.layers[idx].t = nowMs
        doc.updated = max(doc.updated, nowMs)
    }

    static func renameLayer(id: String, to newName: String, in doc: inout InkDocument) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = doc.layers.firstIndex(where: { $0.id == id }) else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        doc.layers[idx].name = clean
        doc.layers[idx].t = nowMs
        doc.updated = max(doc.updated, nowMs)
    }

    static func deleteLayer(id: String, moveContentsToFallback: Bool, in doc: inout InkDocument) {
        guard doc.layers.count > 1, let idx = doc.layers.firstIndex(where: { $0.id == id }) else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        doc.layers.remove(at: idx)
        doc.deleted[id] = nowMs
        let fallbackID = doc.layers.sorted(by: { $0.order < $1.order }).first?.id ?? defaultLayerID
        let normalizedFallback: String? = (fallbackID == defaultLayerID) ? nil : fallbackID

        for key in Array(doc.pages.keys) {
            guard var list = doc.pages[key] else { continue }
            var changed = false
            if moveContentsToFallback {
                for i in 0..<list.count where effectiveLayerID(list[i].layerId) == id {
                    list[i].layerId = normalizedFallback
                    changed = true
                }
            } else {
                let before = list.count
                for s in list where effectiveLayerID(s.layerId) == id { doc.deleted[s.id] = nowMs }
                list.removeAll { effectiveLayerID($0.layerId) == id }
                changed = (list.count != before)
            }
            if changed {
                if list.isEmpty { doc.pages.removeValue(forKey: key) } else { doc.pages[key] = list }
            }
        }
        for key in Array(doc.texts.keys) {
            guard var list = doc.texts[key] else { continue }
            var changed = false
            if moveContentsToFallback {
                for i in 0..<list.count where effectiveLayerID(list[i].layerId) == id {
                    list[i].layerId = normalizedFallback
                    list[i].t = nowMs
                    changed = true
                }
            } else {
                let before = list.count
                for tb in list where effectiveLayerID(tb.layerId) == id { doc.deleted[tb.id] = nowMs }
                list.removeAll { effectiveLayerID($0.layerId) == id }
                changed = (list.count != before)
            }
            if changed {
                if list.isEmpty { doc.texts.removeValue(forKey: key) } else { doc.texts[key] = list }
            }
        }
        doc.updated = max(doc.updated, nowMs)
    }

    // MARK: Study Tape Actions & Vector Rendering

    @discardableResult
    static func toggleTapeReveal(id: String, onPageKey key: String, in doc: inout InkDocument) -> StudyTapeItem? {
        guard var list = doc.tapes[key], let idx = list.firstIndex(where: { $0.id == id }) else { return nil }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        list[idx].revealed = list[idx].isRevealed ? nil : true
        list[idx].t = nowMs
        doc.tapes[key] = list
        doc.updated = max(doc.updated, nowMs)
        return list[idx]
    }

    @discardableResult
    static func setAllTapeRevealed(_ revealed: Bool, onPageKey key: String, in doc: inout InkDocument) -> Int {
        guard var list = doc.tapes[key], !list.isEmpty else { return 0 }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var changed = 0
        for i in 0..<list.count {
            if list[i].isRevealed != revealed {
                list[i].revealed = revealed ? true : nil
                list[i].t = nowMs
                changed += 1
            }
        }
        if changed > 0 {
            doc.tapes[key] = list
            doc.updated = max(doc.updated, nowMs)
        }
        return changed
    }

    /// Crisp CoreGraphics vector rendering for Study Tape strips in a top-down page-point context.
    /// Zero blurs, zero shadows!
    static func drawTapes(_ tapes: [StudyTapeItem], in ctx: CGContext, clipRect: CGRect? = nil) {
        guard !tapes.isEmpty else { return }
        ctx.saveGState()
        for tape in tapes {
            let r = tape.rect()
            if let clip = clipRect, !r.insetBy(dx: -3, dy: -3).intersects(clip) {
                continue
            }
            let baseCol = PlatformColor(hex: tape.color)
            let path = CGPath(roundedRect: r, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
            if tape.isRevealed {
                // Ultra-light peek outline so obscured text underneath is completely legible
                ctx.setFillColor(baseCol.withAlphaComponent(0.08).cgColor)
                ctx.addPath(path)
                ctx.fillPath()

                ctx.setStrokeColor(baseCol.withAlphaComponent(0.60).cgColor)
                ctx.setLineWidth(1.0)
                ctx.setLineDash(phase: 0, lengths: [4.0, 3.0])
                ctx.addPath(path)
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            } else {
                // Opaque masking tape strip with subtle dashed edge & tiny peel indicator dot
                ctx.setFillColor(baseCol.withAlphaComponent(0.96).cgColor)
                ctx.addPath(path)
                ctx.fillPath()

                ctx.setStrokeColor(PlatformColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 0.28).cgColor)
                ctx.setLineWidth(0.9)
                ctx.setLineDash(phase: 0, lengths: [4.0, 2.5])
                ctx.addPath(path)
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])

                if r.width >= 30 && r.height >= 12 {
                    let dotSz = min(4.0, r.height * 0.28)
                    ctx.setFillColor(PlatformColor.white.withAlphaComponent(0.65).cgColor)
                    ctx.fillEllipse(in: CGRect(x: r.maxX - dotSz - 4.5, y: r.midY - dotSz * 0.5, width: dotSz, height: dotSz))
                }
            }
        }
        ctx.restoreGState()
    }

    // MARK: Extended Right Margin Drawing & Toggles

    /// Renders crisp lined or grid note paper on the right extension region (`originalWidth ..< size.width`)
    /// inside an already-flipped top-down page-point context.
    static func drawExtendedMargin(slot: PageSlot, in ctx: CGContext) {
        guard slot.hasExtendedMargin, let spec = slot.extendedMargin else { return }
        let x0 = slot.originalWidth
        let w = slot.size.width - x0
        let h = slot.size.height
        guard w > 4, h > 4 else { return }

        ctx.saveGState()
        // Subtle warm note paper tint
        ctx.setFillColor(PlatformColor(red: 0.988, green: 0.984, blue: 0.968, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: x0, y: 0, width: w, height: h))

        // Vertical seam divider between original PDF page and note margin
        ctx.setStrokeColor(PlatformColor(red: 0.58, green: 0.55, blue: 0.50, alpha: 0.45).cgColor)
        ctx.setLineWidth(0.9)
        ctx.move(to: CGPoint(x: x0, y: 0))
        ctx.addLine(to: CGPoint(x: x0, y: h))
        ctx.strokePath()

        let pad: CGFloat = 14.0
        let left = x0 + pad
        let right = slot.size.width - pad
        let top: CGFloat = 36.0
        let bottom = h - 30.0
        guard right > left + 8, bottom > top + 8 else {
            ctx.restoreGState()
            return
        }

        ctx.setStrokeColor(PlatformColor(red: 0.48, green: 0.58, blue: 0.72, alpha: 0.28).cgColor)
        ctx.setLineWidth(0.6)
        if spec.template == "grid" {
            let step: CGFloat = 18.0
            var x = left
            while x <= right + 0.1 {
                ctx.move(to: CGPoint(x: x, y: top))
                ctx.addLine(to: CGPoint(x: x, y: bottom))
                x += step
            }
            var y = top
            while y <= bottom + 0.1 {
                ctx.move(to: CGPoint(x: left, y: y))
                ctx.addLine(to: CGPoint(x: right, y: y))
                y += step
            }
        } else {
            let step: CGFloat = 24.0
            var y = top + step
            while y <= bottom + 0.1 {
                ctx.move(to: CGPoint(x: left, y: y))
                ctx.addLine(to: CGPoint(x: right, y: y))
                y += step
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    @discardableResult
    static func toggleExtendedMargin(
        forPageKey key: String,
        template: String = "lined",
        fraction: Double = 0.40,
        in doc: inout InkDocument
    ) -> Bool {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if let cur = doc.extendedMargins[key], cur.enabled {
            doc.extendedMargins[key] = ExtendedMarginSpec(enabled: false, extraWidthFraction: cur.extraWidthFraction, template: cur.template, t: nowMs)
            doc.updated = max(doc.updated, nowMs)
            return false
        } else {
            doc.extendedMargins[key] = ExtendedMarginSpec(enabled: true, extraWidthFraction: fraction, template: template, t: nowMs)
            doc.updated = max(doc.updated, nowMs)
            return true
        }
    }

    @discardableResult
    static func togglePinnedPage(forPageKey key: String, in doc: inout InkDocument) -> Bool {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let nowOn = !(doc.pinnedPages[key]?.on == true)
        let prev = doc.pinnedPages[key]
        doc.pinnedPages[key] = PageMark(on: nowOn, t: nowMs, title: prev?.title, tag: prev?.tag)
        doc.updated = max(doc.updated, nowMs)
        return nowOn
    }

    static func visibleImages(forPageKey key: String, in doc: InkDocument) -> [InkImageItem] {
        let all = doc.images[key] ?? []
        guard !doc.layers.isEmpty, !all.isEmpty else { return all }
        let hidden = hiddenLayerIDs(in: doc)
        guard !hidden.isEmpty else { return all }
        return all.filter { !hidden.contains(effectiveLayerID($0.layerId)) }
    }

    static func hitTestDeepLink(at pagePt: CGPoint, in links: [PageDeepLink]) -> Int? {
        PageDeepLink.hitTest(at: pagePt, in: links)
    }

    /// Draws compact, high-contrast opaque page-link pills inside a flipped top-down page-point CGContext.
    /// Zero blurs, zero shadows.
    static func drawDeepLinks(_ links: [PageDeepLink], in ctx: CGContext, clipRect: CGRect? = nil) {
        guard !links.isEmpty else { return }
        ctx.saveGState()
        let font = TextBoxRenderCache.shared.font(name: "sans", size: 9.5, bold: true)
        for link in links {
            let r = link.pillRect()
            if let clip = clipRect, !r.insetBy(dx: -4, dy: -4).intersects(clip) {
                continue
            }
            let path = CGPath(roundedRect: r, cornerWidth: r.height * 0.5, cornerHeight: r.height * 0.5, transform: nil)
            let isCrossBook = (link.targetBookPath != nil && !(link.targetBookPath?.isEmpty ?? true))
            let bgCol = isCrossBook
                ? PlatformColor(red: 0.19, green: 0.34, blue: 0.62, alpha: 0.96)
                : PlatformColor(red: 0.13, green: 0.45, blue: 0.40, alpha: 0.96)
            ctx.setFillColor(bgCol.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(PlatformColor.white.withAlphaComponent(0.32).cgColor)
            ctx.setLineWidth(0.8)
            ctx.addPath(path)
            ctx.strokePath()

            let label = link.displayText() as NSString
            #if canImport(UIKit)
            UIGraphicsPushContext(ctx)
            label.draw(
                in: CGRect(x: r.minX + 9, y: r.minY + 3.2, width: r.width - 18, height: r.height - 4),
                withAttributes: [
                    .font: font,
                    .foregroundColor: PlatformColor.white
                ]
            )
            UIGraphicsPopContext()
            #elseif canImport(AppKit)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            label.draw(
                in: CGRect(x: r.minX + 9, y: r.minY + 3.2, width: r.width - 18, height: r.height - 4),
                withAttributes: [
                    .font: font,
                    .foregroundColor: PlatformColor.white
                ]
            )
            NSGraphicsContext.restoreGraphicsState()
            #endif
        }
        ctx.restoreGState()
    }
}

// MARK: - Pasted & Cropped Images

struct InkImageItem: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var t: Int64
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var ext: String?
    var cropX: Double?
    var cropY: Double?
    var cropW: Double?
    var cropH: Double?
    var layerId: String?

    init(
        id: String = "img-\(InkStroke.newID())",
        t: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        x: Double,
        y: Double,
        w: Double,
        h: Double,
        ext: String? = nil,
        cropX: Double? = nil,
        cropY: Double? = nil,
        cropW: Double? = nil,
        cropH: Double? = nil,
        layerId: String? = nil
    ) {
        self.id = id
        self.t = t
        self.x = x
        self.y = y
        self.w = max(24.0, w)
        self.h = max(24.0, h)
        self.ext = (ext?.lowercased() == "png") ? "png" : nil
        self.cropX = cropX
        self.cropY = cropY
        self.cropW = cropW
        self.cropH = cropH
        if let lid = layerId, !lid.isEmpty, lid != StudyToolsEngine.defaultLayerID {
            self.layerId = lid
        } else {
            self.layerId = nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, t, x, y, w, h, ext, cropX, cropY, cropW, cropH, layerId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        if let ti = try? c.decode(Int64.self, forKey: .t) { t = ti }
        else if let td = try? c.decode(Double.self, forKey: .t) { t = Int64(td.rounded()) }
        else { t = 0 }
        x = (try? c.decode(Double.self, forKey: .x)) ?? 40
        y = (try? c.decode(Double.self, forKey: .y)) ?? 40
        w = max(24.0, (try? c.decode(Double.self, forKey: .w)) ?? 180)
        h = max(24.0, (try? c.decode(Double.self, forKey: .h)) ?? 120)
        let e = try? c.decode(String.self, forKey: .ext)
        ext = (e?.lowercased() == "png") ? "png" : nil
        cropX = try? c.decode(Double.self, forKey: .cropX)
        cropY = try? c.decode(Double.self, forKey: .cropY)
        cropW = try? c.decode(Double.self, forKey: .cropW)
        cropH = try? c.decode(Double.self, forKey: .cropH)
        let lid = try? c.decode(String.self, forKey: .layerId)
        layerId = (lid != nil && !lid!.isEmpty && lid != StudyToolsEngine.defaultLayerID) ? lid : nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(t, forKey: .t)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(w, forKey: .w)
        try c.encode(h, forKey: .h)
        if ext == "png" { try c.encode("png", forKey: .ext) }
        if hasCrop {
            try c.encode(cropX, forKey: .cropX)
            try c.encode(cropY, forKey: .cropY)
            try c.encode(cropW, forKey: .cropW)
            try c.encode(cropH, forKey: .cropH)
        }
        if let lid = layerId, !lid.isEmpty, lid != StudyToolsEngine.defaultLayerID {
            try c.encode(lid, forKey: .layerId)
        }
    }

    var formatExtension: String { (ext?.lowercased() == "png") ? "png" : "jpg" }
    var assetFilename: String { InkAssetStore.assetFilename(id: id, ext: formatExtension) }

    var hasCrop: Bool {
        guard let cx = cropX, let cy = cropY, let cw = cropW, let ch = cropH else { return false }
        return cw > 0.02 && ch > 0.02 && (cx > 0.002 || cy > 0.002 || cw < 0.998 || ch < 0.998)
    }

    func normalizedCropRect() -> CGRect? {
        guard hasCrop, let cx = cropX, let cy = cropY, let cw = cropW, let ch = cropH else { return nil }
        let x0 = max(0.0, min(0.95, cx))
        let y0 = max(0.0, min(0.95, cy))
        let rw = max(0.05, min(1.0 - x0, cw))
        let rh = max(0.05, min(1.0 - y0, ch))
        return CGRect(x: x0, y: y0, width: rw, height: rh)
    }

    func rect() -> CGRect {
        CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h))
    }

    static func hitTest(at pagePt: CGPoint, in items: [InkImageItem]) -> Int? {
        guard !items.isEmpty else { return nil }
        for idx in stride(from: items.count - 1, through: 0, by: -1) {
            if items[idx].rect().insetBy(dx: -6, dy: -6).contains(pagePt) {
                return idx
            }
        }
        return nil
    }

    /// Returns "nw", "ne", "se", "sw" if `pagePt` is near a resize/crop corner handle, or nil.
    func hitTestCornerHandle(at pagePt: CGPoint, tolerance: CGFloat = 12.0) -> String? {
        let r = rect()
        let handles: [(String, CGPoint)] = [
            ("nw", CGPoint(x: r.minX, y: r.minY)),
            ("ne", CGPoint(x: r.maxX, y: r.minY)),
            ("se", CGPoint(x: r.maxX, y: r.maxY)),
            ("sw", CGPoint(x: r.minX, y: r.maxY))
        ]
        for (name, pt) in handles {
            if hypot(pagePt.x - pt.x, pagePt.y - pt.y) <= tolerance {
                return name
            }
        }
        return nil
    }
}

// MARK: - Page-to-Page Deep Links

struct PageDeepLink: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var t: Int64
    var x: Double
    var y: Double
    var label: String
    var targetPageKey: String
    var targetBookPath: String?

    init(
        id: String = "lnk-\(InkStroke.newID())",
        t: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        x: Double,
        y: Double,
        label: String,
        targetPageKey: String,
        targetBookPath: String? = nil
    ) {
        self.id = id
        self.t = t
        self.x = x
        self.y = y
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = trimmed.isEmpty ? "P.\(targetPageKey)" : String(trimmed.prefix(36))
        self.targetPageKey = targetPageKey
        if let path = targetBookPath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            self.targetBookPath = path
        } else {
            self.targetBookPath = nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, t, x, y, label, targetPageKey, targetBookPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        if let ti = try? c.decode(Int64.self, forKey: .t) { t = ti }
        else if let td = try? c.decode(Double.self, forKey: .t) { t = Int64(td.rounded()) }
        else { t = 0 }
        x = (try? c.decode(Double.self, forKey: .x)) ?? 40
        y = (try? c.decode(Double.self, forKey: .y)) ?? 40
        label = (try? c.decode(String.self, forKey: .label)) ?? "Link"
        targetPageKey = (try? c.decode(String.self, forKey: .targetPageKey)) ?? "1"
        let p = try? c.decode(String.self, forKey: .targetBookPath)
        targetBookPath = (p != nil && !p!.isEmpty) ? p : nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(t, forKey: .t)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(label, forKey: .label)
        try c.encode(targetPageKey, forKey: .targetPageKey)
        if let p = targetBookPath, !p.isEmpty {
            try c.encode(p, forKey: .targetBookPath)
        }
    }

    func displayText() -> String {
        let prefix = (targetBookPath != nil && !(targetBookPath?.isEmpty ?? true)) ? "↗ " : "↪ "
        return prefix + label
    }

    func pillRect() -> CGRect {
        let text = displayText()
        let approxW = max(56.0, min(200.0, CGFloat(text.count) * 6.0 + 22.0))
        return CGRect(x: CGFloat(x), y: CGFloat(y), width: approxW, height: 19.0)
    }

    static func hitTest(at pagePt: CGPoint, in items: [PageDeepLink]) -> Int? {
        guard !items.isEmpty else { return nil }
        for idx in stride(from: items.count - 1, through: 0, by: -1) {
            if items[idx].pillRect().insetBy(dx: -4, dy: -4).contains(pagePt) {
                return idx
            }
        }
        return nil
    }
}

// MARK: - Jump-Back Navigation Stack (Bounded)

struct JumpBackEntry: Equatable, Sendable {
    let bookRelativePath: String
    let pageKey: String
    let pageNumber: Int

    init(bookRelativePath: String, pageKey: String, pageNumber: Int) {
        self.bookRelativePath = bookRelativePath
        self.pageKey = pageKey
        self.pageNumber = max(1, pageNumber)
    }
}

struct JumpBackStack: Equatable, Sendable {
    private var entries: [JumpBackEntry]
    let maxEntries: Int

    init(maxEntries: Int = 20, entries: [JumpBackEntry] = []) {
        self.maxEntries = max(1, maxEntries)
        self.entries = Array(entries.suffix(max(1, maxEntries)))
    }

    var isEmpty: Bool { entries.isEmpty }
    var count: Int { entries.count }
    var peek: JumpBackEntry? { entries.last }

    mutating func push(_ entry: JumpBackEntry) {
        if entries.last == entry { return }
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    mutating func pop() -> JumpBackEntry? {
        entries.popLast()
    }

    mutating func removeEntries(bookRelativePath: String, pageKey: String) {
        entries.removeAll { $0.bookRelativePath == bookRelativePath && $0.pageKey == pageKey }
    }

    mutating func clear() {
        entries.removeAll(keepingCapacity: false)
    }
}
