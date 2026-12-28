import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct ChecklistLineInfo: Equatable {
    /// UTF-16 range of the full line (excluding trailing newline).
    let lineRange: NSRange
    /// UTF-16 range of the checklist prefix token including trailing space (e.g. `"- [ ] "` or `"[x] "`).
    let prefixRange: NSRange
    /// UTF-16 range of the visible marker chars drawn as a vector checkbox (e.g. `"- [ ]"` or `"[x]"`).
    let markerRange: NSRange
    /// UTF-16 range of just the 3-char bracket token (`"[ ]"`, `"[x]"`, or `"[X]"`).
    let bracketRange: NSRange
    /// UTF-16 range of leading spaces/tabs before the marker.
    let indentCount: Int
    let isChecked: Bool

    init(
        lineRange: NSRange,
        prefixRange: NSRange,
        markerRange: NSRange,
        bracketRange: NSRange,
        indentCount: Int,
        isChecked: Bool
    ) {
        self.lineRange = lineRange
        self.prefixRange = prefixRange
        self.markerRange = markerRange
        self.bracketRange = bracketRange
        self.indentCount = indentCount
        self.isChecked = isChecked
    }
}

/// Pure cross-platform native checklist engine for plain-text `InkTextBox` notes.
/// Keeps `.ink.json` 100% plain-text compatible (`- [ ] `, `- [x] `, `[ ] `, `[x] `)
/// while rendering crisp vector checkboxes and supporting exact click/tap toggling.
enum ChecklistNoteHelper {

    /// Fast O(N) guard so regular text boxes skip layout-manager setup completely.
    static func containsChecklist(_ text: String) -> Bool {
        text.contains("[ ]") || text.contains("[x]") || text.contains("[X]")
    }

    static func parseLines(in text: String) -> [ChecklistLineInfo] {
        guard containsChecklist(text) else { return [] }
        let ns = text as NSString
        var out: [ChecklistLineInfo] = []
        var loc = 0
        let totalLen = ns.length
        while loc < totalLen {
            let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
            let nextLoc = NSMaxRange(lineRange)
            var trimLen = lineRange.length
            while trimLen > 0 {
                let ch = ns.character(at: lineRange.location + trimLen - 1)
                if ch == 10 || ch == 13 { trimLen -= 1 } else { break }
            }
            let contentRange = NSRange(location: lineRange.location, length: trimLen)
            if let info = parseLine(ns: ns, contentRange: contentRange) {
                out.append(info)
            }
            if nextLoc <= loc { break }
            loc = nextLoc
        }
        return out
    }

    private static func parseLine(ns: NSString, contentRange: NSRange) -> ChecklistLineInfo? {
        let start = contentRange.location
        let len = contentRange.length
        guard len >= 3 else { return nil }

        var idx = 0
        while idx < len {
            let c = ns.character(at: start + idx)
            if c == 32 || c == 9 { idx += 1 } else { break }
        }
        let indentCount = idx
        var cursor = start + idx
        let rem = len - idx
        guard rem >= 3 else { return nil }

        var hasDash = false
        if rem >= 5 && ns.character(at: cursor) == 45 && ns.character(at: cursor + 1) == 32 { // "- "
            hasDash = true
            cursor += 2
        }
        guard cursor + 3 <= start + len else { return nil }
        let b0 = ns.character(at: cursor)     // '['
        let b1 = ns.character(at: cursor + 1) // ' ' | 'x' | 'X'
        let b2 = ns.character(at: cursor + 2) // ']'
        guard b0 == 91 && b2 == 93 && (b1 == 32 || b1 == 120 || b1 == 88) else {
            return nil
        }

        let afterBracket = cursor + 3
        let hasTrailingSpace = (afterBracket < start + len) && ns.character(at: afterBracket) == 32
        guard hasTrailingSpace || afterBracket == start + len else {
            // Require space after bracket (or end-of-line) so `[x]foo` isn't mistaken for a checkbox
            return nil
        }

        let markerStart = start + indentCount
        let markerLen = (hasDash ? 2 : 0) + 3
        let prefixLen = markerLen + (hasTrailingSpace ? 1 : 0)
        return ChecklistLineInfo(
            lineRange: contentRange,
            prefixRange: NSRange(location: markerStart, length: prefixLen),
            markerRange: NSRange(location: markerStart, length: markerLen),
            bracketRange: NSRange(location: cursor, length: 3),
            indentCount: indentCount,
            isChecked: b1 == 120 || b1 == 88
        )
    }

    static func checkboxDrawRect(
        markerRect: CGRect,
        lineFragmentRect: CGRect,
        font: PlatformFont
    ) -> CGRect {
        let side = max(9.5, min(13.5, font.pointSize * 0.84))
        // Place the square centered over the `[ ]` width (right-aligned inside markerRect so `- ` spacing reads cleanly)
        let x = markerRect.minX + max(0, (markerRect.width - side) * 0.5)
        let baselineY = lineFragmentRect.maxY + font.descender
        let visualCenterY = baselineY - font.capHeight * 0.46
        let y = visualCenterY - side * 0.5
        return CGRect(x: x, y: y, width: side, height: side)
    }

    /// Computes exact hit-rects and toggles the clicked/tapped checkbox inside `box`.
    /// Returns a new `InkTextBox` with updated timestamp `t`, or `nil` if `pagePt` missed.
    static func toggleCheckbox(at pagePt: CGPoint, in box: InkTextBox) -> InkTextBox? {
        guard containsChecklist(box.text) else { return nil }
        let boxRect = box.measuredRect()
        guard boxRect.insetBy(dx: -8, dy: -4).contains(pagePt) else { return nil }

        let infos = parseLines(in: box.text)
        guard !infos.isEmpty else { return nil }

        let font = box.resolvedFont()
        let para = box.resolvedParagraphStyle()
        let drawRect = boxRect.insetBy(dx: TemplateLineGrid.padX, dy: TemplateLineGrid.padY)

        let attrStr = NSAttributedString(string: box.text, attributes: [
            .font: font,
            .paragraphStyle: para
        ])
        let storage = NSTextStorage(attributedString: attrStr)
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: CGSize(width: max(40, drawRect.width), height: 10_000))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        lm.ensureLayout(for: tc)

        for info in infos {
            let glyphRange = lm.glyphRange(forCharacterRange: info.markerRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound else { continue }
            var lineRect = lm.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            lineRect.origin.x += drawRect.minX
            lineRect.origin.y += drawRect.minY

            var markerRect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
            markerRect.origin.x += drawRect.minX
            markerRect.origin.y += drawRect.minY

            let cbRect = checkboxDrawRect(markerRect: markerRect, lineFragmentRect: lineRect, font: font)
            // Generous touch/click target (never overlaps next line because dy padding is <= 4 pt)
            let hitRect = cbRect.insetBy(dx: -6, dy: -4)
            if hitRect.contains(pagePt) {
                let mutable = NSMutableString(string: box.text)
                mutable.replaceCharacters(in: info.bracketRange, with: info.isChecked ? "[ ]" : "[x]")
                var updated = box
                updated.text = mutable as String
                updated.t = Int64(Date().timeIntervalSince1970 * 1000)
                return updated
            }
        }
        return nil
    }

    /// Renders `box` inside an already-flipped (top-down page-point) CoreGraphics context.
    /// Non-checklist text boxes take a zero-overhead direct draw fast path identical to pre-Milestone 2.
    static func drawTextBox(
        _ box: InkTextBox,
        in ctx: CGContext,
        font: PlatformFont,
        textColor: PlatformColor,
        para: NSParagraphStyle,
        drawRect: CGRect
    ) {
        guard containsChecklist(box.text) else {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: para
            ]
            #if canImport(UIKit)
            (box.text as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
            #else
            (box.text as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
            #endif
            return
        }

        let infos = parseLines(in: box.text)
        guard !infos.isEmpty else {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: para
            ]
            #if canImport(UIKit)
            (box.text as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
            #else
            (box.text as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
            #endif
            return
        }

        let attrStr = NSMutableAttributedString(string: box.text, attributes: [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: para
        ])

        for info in infos {
            // Hide raw `- [ ]` / `[x]` characters while keeping exact advance widths so wrapping & baseline never shift
            attrStr.addAttribute(.foregroundColor, value: PlatformColor.clear, range: info.markerRange)
            if info.isChecked {
                let bodyStart = NSMaxRange(info.prefixRange)
                let bodyEnd = NSMaxRange(info.lineRange)
                if bodyEnd > bodyStart {
                    let bodyRange = NSRange(location: bodyStart, length: bodyEnd - bodyStart)
                    attrStr.addAttribute(.foregroundColor, value: textColor.withAlphaComponent(0.48), range: bodyRange)
                    attrStr.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: bodyRange)
                }
            }
        }

        let storage = NSTextStorage(attributedString: attrStr)
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: CGSize(width: max(40, drawRect.width), height: 10_000))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        lm.ensureLayout(for: tc)

        let allGlyphs = lm.glyphRange(for: tc)
        lm.drawGlyphs(forGlyphRange: allGlyphs, at: drawRect.origin)

        // Draw crisp vector checkboxes
        let accentFill = PlatformColor(red: 0.16, green: 0.50, blue: 0.85, alpha: 1.0)
        let uncheckedStroke = textColor.withAlphaComponent(0.55)
        ctx.saveGState()
        for info in infos {
            let gRange = lm.glyphRange(forCharacterRange: info.markerRange, actualCharacterRange: nil)
            guard gRange.location != NSNotFound else { continue }
            var lineRect = lm.lineFragmentRect(forGlyphAt: gRange.location, effectiveRange: nil)
            lineRect.origin.x += drawRect.minX
            lineRect.origin.y += drawRect.minY

            var markerRect = lm.boundingRect(forGlyphRange: gRange, in: tc)
            markerRect.origin.x += drawRect.minX
            markerRect.origin.y += drawRect.minY

            let cbRect = checkboxDrawRect(markerRect: markerRect, lineFragmentRect: lineRect, font: font)
            let radius = max(2.0, cbRect.width * 0.22)
            let boxPath = CGPath(roundedRect: cbRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if info.isChecked {
                ctx.setFillColor(accentFill.cgColor)
                ctx.addPath(boxPath)
                ctx.fillPath()

                ctx.setStrokeColor(PlatformColor.white.cgColor)
                ctx.setLineWidth(max(1.25, cbRect.width * 0.14))
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.move(to: CGPoint(x: cbRect.minX + cbRect.width * 0.23, y: cbRect.minY + cbRect.height * 0.52))
                ctx.addLine(to: CGPoint(x: cbRect.minX + cbRect.width * 0.43, y: cbRect.minY + cbRect.height * 0.72))
                ctx.addLine(to: CGPoint(x: cbRect.minX + cbRect.width * 0.78, y: cbRect.minY + cbRect.height * 0.28))
                ctx.strokePath()
            } else {
                ctx.setStrokeColor(uncheckedStroke.cgColor)
                ctx.setLineWidth(1.15)
                ctx.addPath(boxPath)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    /// Toggles `- [ ] ` prefix on the current line for `Cmd+Shift+L` while typing.
    static func toggleChecklistPrefix(text: String, selectedRange: NSRange) -> (newText: String, newSelectedRange: NSRange) {
        let ns = text as NSString
        let safeLoc = max(0, min(ns.length, selectedRange.location))
        let safeLen = max(0, min(ns.length - safeLoc, selectedRange.length))
        let lineRange = ns.lineRange(for: NSRange(location: safeLoc, length: safeLen))
        var trimLen = lineRange.length
        while trimLen > 0 {
            let ch = ns.character(at: lineRange.location + trimLen - 1)
            if ch == 10 || ch == 13 { trimLen -= 1 } else { break }
        }
        let contentRange = NSRange(location: lineRange.location, length: trimLen)

        let mutable = NSMutableString(string: text)
        if let info = parseLine(ns: ns, contentRange: contentRange) {
            mutable.replaceCharacters(in: info.prefixRange, with: "")
            let delta = -info.prefixRange.length
            let newLoc = max(lineRange.location, min(mutable.length, safeLoc + delta))
            let newLen = max(0, min(safeLen, mutable.length - newLoc))
            return (mutable as String, NSRange(location: newLoc, length: newLen))
        } else {
            var indent = 0
            while indent < trimLen {
                let c = ns.character(at: lineRange.location + indent)
                if c == 32 || c == 9 { indent += 1 } else { break }
            }
            let insertAt = lineRange.location + indent
            let insertion = "- [ ] "
            mutable.insert(insertion, at: insertAt)
            let newLoc = safeLoc >= insertAt ? min(mutable.length, safeLoc + 6) : safeLoc
            let newLen = max(0, min(safeLen, mutable.length - newLoc))
            return (mutable as String, NSRange(location: newLoc, length: newLen))
        }
    }
}
