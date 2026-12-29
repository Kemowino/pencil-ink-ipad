import Foundation
import CoreGraphics

struct TemplateLinePlacement: Equatable {
    let origin: CGPoint
    let width: Double
    let lineHeight: Double?
    let recommendedFontSize: Double?

    init(origin: CGPoint, width: Double, lineHeight: Double?, recommendedFontSize: Double?) {
        self.origin = origin
        self.width = width
        self.lineHeight = lineHeight
        self.recommendedFontSize = recommendedFontSize
    }
}

struct TemplateLineBand: Equatable {
    let x: CGFloat
    let width: CGFloat
    let firstRuleY: CGFloat
    let lastRuleY: CGFloat
    let pitch: CGFloat
    let recommendedFontSize: Double

    init(
        x: CGFloat,
        width: CGFloat,
        firstRuleY: CGFloat,
        lastRuleY: CGFloat,
        pitch: CGFloat,
        recommendedFontSize: Double
    ) {
        self.x = x
        self.width = width
        self.firstRuleY = firstRuleY
        self.lastRuleY = lastRuleY
        self.pitch = pitch
        self.recommendedFontSize = recommendedFontSize
    }
}

/// Pure cross-platform line-grid solver matching the exact printed rule geometry in
/// `PaperTemplate.draw` and `HobonichiEngine.drawSpread` so typed text rests cleanly
/// on printed rules with 0.00 pt drift across 20+ lines.
enum TemplateLineGrid {
    static let padX: CGFloat = 6.0
    static let padY: CGFloat = 4.0
    /// Places the bottom of each line box 1.5 pt below the printed rule so alphabetic
    /// baselines (`lineBoxBottom + font.descender`) rest cleanly above the rule without cutting it.
    static let baselineGap: CGFloat = 1.5

    static func band(for point: CGPoint, slot: PageSlot, isHobonichi: Bool) -> TemplateLineBand? {
        // Handle Extended Right Margin (+40% lined/grid note paper) cleanly before base page rules
        if slot.hasExtendedMargin, let spec = slot.extendedMargin, point.x >= slot.originalWidth {
            let x0 = slot.originalWidth
            let pad: CGFloat = 14.0
            let left = x0 + pad
            let right = slot.size.width - pad
            guard right > left + 24.0 else { return nil }
            let isGrid = (spec.template == "grid")
            let pitch: CGFloat = isGrid ? 18.0 : 24.0
            return TemplateLineBand(
                x: left,
                width: right - left,
                firstRuleY: 36.0 + pitch,
                lastRuleY: slot.size.height - 30.0,
                pitch: pitch,
                recommendedFontSize: isGrid ? 12.0 : 13.5
            )
        }

        let w = slot.hasExtendedMargin ? slot.originalWidth : slot.size.width
        let h = slot.size.height

        if let kind = HobonichiEngine.slotKind(for: slot, isHobo: isHobonichi) {
            let mid = w * 0.5
            let padL: CGFloat = 34.0
            let padR: CGFloat = 26.0
            let botY: CGFloat = h - 30.0
            let pitch: CGFloat = 21.0 // 2 x 10.5 pt Hobonichi grid rows
            let fontSize: Double = 12.5

            switch kind {
            case "hobo-week":
                let topY: CGFloat = 56.0
                if point.x < mid {
                    let x = padL + 62.0 // clear of vertical day column divider at padL + 58
                    let bandW = max(120.0, (mid - padR) - x)
                    return TemplateLineBand(
                        x: x,
                        width: bandW,
                        firstRuleY: topY + pitch,
                        lastRuleY: botY,
                        pitch: pitch,
                        recommendedFontSize: fontSize
                    )
                } else {
                    let rLeft = mid + 26.0
                    let rRight = w - 34.0
                    let bandW = max(120.0, rRight - rLeft)
                    return TemplateLineBand(
                        x: rLeft,
                        width: bandW,
                        firstRuleY: topY + pitch,
                        lastRuleY: botY,
                        pitch: pitch,
                        recommendedFontSize: fontSize
                    )
                }
            case "hobo-notes", "hobo-memo":
                let topY: CGFloat = 50.0
                if point.x < mid {
                    let bandW = max(120.0, (mid - padR) - padL)
                    return TemplateLineBand(
                        x: padL,
                        width: bandW,
                        firstRuleY: topY + pitch,
                        lastRuleY: botY,
                        pitch: pitch,
                        recommendedFontSize: fontSize
                    )
                } else {
                    let rLeft = mid + 26.0
                    let rRight = w - 34.0
                    let bandW = max(120.0, rRight - rLeft)
                    return TemplateLineBand(
                        x: rLeft,
                        width: bandW,
                        firstRuleY: topY + pitch,
                        lastRuleY: botY,
                        pitch: pitch,
                        recommendedFontSize: fontSize
                    )
                }
            default:
                return nil
            }
        }

        // Only template-backed blank pages carry PaperTemplate geometry (regular PDFs stay free-flow).
        guard slot.effectivePDFPageNumber == nil else { return nil }

        switch slot.template {
        case .lined:
            let x: CGFloat = 84.0 // clear of pink vertical margin at x = 78
            let bandW = max(80.0, w - 36.0 - x)
            return TemplateLineBand(
                x: x,
                width: bandW,
                firstRuleY: 68.0,
                lastRuleY: h - 42.0,
                pitch: 28.0,
                recommendedFontSize: 15.0
            )
        case .cornell:
            let summaryTop = h - 140.0
            let pitch: CGFloat = 26.0
            if point.y > summaryTop {
                let x: CGFloat = 42.0
                let bandW = max(120.0, w - 36.0 - x)
                return TemplateLineBand(
                    x: x,
                    width: bandW,
                    firstRuleY: summaryTop + pitch,
                    lastRuleY: h - 36.0,
                    pitch: pitch,
                    recommendedFontSize: 14.0
                )
            } else if point.x < 175.0 {
                let x: CGFloat = 42.0
                let bandW = max(80.0, 175.0 - x - 8.0)
                return TemplateLineBand(
                    x: x,
                    width: bandW,
                    firstRuleY: 112.0,
                    lastRuleY: h - 155.0,
                    pitch: pitch,
                    recommendedFontSize: 14.0
                )
            } else {
                let x: CGFloat = 183.0 // clear of red cue divider at x = 175
                let bandW = max(120.0, w - 36.0 - x)
                return TemplateLineBand(
                    x: x,
                    width: bandW,
                    firstRuleY: 112.0,
                    lastRuleY: h - 155.0,
                    pitch: pitch,
                    recommendedFontSize: 14.0
                )
            }
        case .grid, .dot:
            let pitch: CGFloat = 18.0
            let x: CGFloat = 36.0
            let bandW = max(120.0, w - 36.0 - x)
            return TemplateLineBand(
                x: x,
                width: bandW,
                firstRuleY: 36.0 + pitch,
                lastRuleY: h - 36.0,
                pitch: pitch,
                recommendedFontSize: 12.0
            )
        case .blank:
            return nil
        }
    }

    static func boxOriginY(forRuleY ruleY: CGFloat, pitch: CGFloat) -> CGFloat {
        ruleY - padY - pitch + baselineGap
    }

    static func ruleY(in band: TemplateLineBand, rowIndex: Int) -> CGFloat {
        let maxIdx = max(0, Int(floor((band.lastRuleY - band.firstRuleY + 0.001) / band.pitch)))
        let clamped = max(0, min(maxIdx, rowIndex))
        return band.firstRuleY + CGFloat(clamped) * band.pitch
    }

    static func placement(for point: CGPoint, slot: PageSlot, isHobonichi: Bool) -> TemplateLinePlacement {
        let pageW = Double(slot.size.width)
        let pageH = Double(slot.size.height)

        guard let b = band(for: point, slot: slot, isHobonichi: isHobonichi) else {
            let boxW = min(240.0, max(120.0, pageW - 24.0))
            let clampedX = max(10.0, min(pageW - boxW - 10.0, Double(point.x) - 10.0))
            let clampedY = max(10.0, min(pageH - 36.0, Double(point.y) - 10.0))
            return TemplateLinePlacement(
                origin: CGPoint(x: (clampedX * 100).rounded() / 100, y: (clampedY * 100).rounded() / 100),
                width: (boxW * 100).rounded() / 100,
                lineHeight: nil,
                recommendedFontSize: nil
            )
        }

        let rawRow = Int(ceil((point.y - b.firstRuleY) / b.pitch))
        let snappedRule = ruleY(in: b, rowIndex: rawRow)
        let originY = boxOriginY(forRuleY: snappedRule, pitch: b.pitch)
        return TemplateLinePlacement(
            origin: CGPoint(
                x: (Double(b.x) * 100).rounded() / 100,
                y: (Double(max(2.0, originY)) * 100).rounded() / 100
            ),
            width: (Double(b.width) * 100).rounded() / 100,
            lineHeight: Double(b.pitch),
            recommendedFontSize: b.recommendedFontSize
        )
    }

    static func snappedDragY(
        rawY: CGFloat,
        referenceX: CGFloat,
        slot: PageSlot,
        isHobonichi: Bool,
        lineHeight: Double?
    ) -> CGFloat {
        guard let lh = lineHeight, lh > 0 else { return rawY }
        let pitch = CGFloat(lh)
        let probeRuleY = rawY + padY + pitch - baselineGap
        guard let b = band(for: CGPoint(x: referenceX, y: probeRuleY), slot: slot, isHobonichi: isHobonichi) else {
            return rawY
        }
        let maxIdx = max(0, Int(floor((b.lastRuleY - b.firstRuleY + 0.001) / b.pitch)))
        let nearestIdx = max(0, min(maxIdx, Int(((probeRuleY - b.firstRuleY) / b.pitch).rounded())))
        let snappedRule = b.firstRuleY + CGFloat(nearestIdx) * b.pitch
        let y = max(2.0, boxOriginY(forRuleY: snappedRule, pitch: b.pitch))
        return (y * 100).rounded() / 100
    }
}
