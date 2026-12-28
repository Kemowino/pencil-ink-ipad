import Foundation
import CoreGraphics

/// Pure cross-platform split-ratio math shared between macOS and iPadOS.
/// Zero timers, zero allocations.
enum SplitViewMath {
    static let minRatio: Double = 0.28
    static let maxRatio: Double = 0.72
    static let defaultRatio: Double = 0.50

    static func clampRatio(_ raw: Double) -> Double {
        guard raw.isFinite else { return defaultRatio }
        return max(minRatio, min(maxRatio, raw))
    }

    static func clampCGFloatRatio(_ raw: CGFloat) -> CGFloat {
        CGFloat(clampRatio(Double(raw)))
    }

    static func ratioForDividerX(_ x: Double, totalWidth: Double) -> Double {
        guard totalWidth > 1.0, x.isFinite else { return defaultRatio }
        return clampRatio(x / totalWidth)
    }

    static func resetRatio() -> Double {
        defaultRatio
    }
}

/// Lightweight value model describing an in-app horizontal split configuration.
struct SplitViewState: Equatable, Sendable {
    var secondaryID: String?
    var ratio: Double
    var isSameBook: Bool

    init(secondaryID: String? = nil, ratio: Double = SplitViewMath.defaultRatio, isSameBook: Bool = false) {
        self.secondaryID = secondaryID
        self.ratio = SplitViewMath.clampRatio(ratio)
        self.isSameBook = (secondaryID != nil) && isSameBook
    }

    var isOpen: Bool { secondaryID != nil }

    mutating func open(secondaryID: String, isSameBook: Bool) {
        self.secondaryID = secondaryID
        self.isSameBook = isSameBook
        self.ratio = SplitViewMath.clampRatio(self.ratio)
    }

    mutating func setRatio(_ raw: Double) {
        self.ratio = SplitViewMath.clampRatio(raw)
    }

    mutating func resetRatio() {
        self.ratio = SplitViewMath.defaultRatio
    }

    mutating func close() {
        self.secondaryID = nil
        self.isSameBook = false
    }
}
