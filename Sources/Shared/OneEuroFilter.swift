import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Corner-aware, velocity-adaptive One-Euro stabilizer (levels 0..5):
/// - Eliminates 3rd-party stylus & hand tremor on flowing curves and straight strokes.
/// - Detects acute direction changes (`M`, `W`, `V`, `4`, `7`, `z`) and momentarily lifts cutoff frequency
///   + releases filter lag so sharp vertices stay crisp instead of rounding into sluggish blobs.
/// - Normalizes coalesced 240 Hz burst timestamps so duplicate touch timestamps never stall velocity.
final class OneEuroSmoother {
    private let level: Int
    private let minCut: Double
    private let beta: Double
    private let scale: Double
    private var sx: Double = 0
    private var sy: Double = 0
    private var dx: Double = 0
    private var dy: Double = 0
    private var lastT: Double = 0
    private var rawPrevX: Double = 0
    private var rawPrevY: Double = 0
    private var prevStepX: Double = 0
    private var prevStepY: Double = 0
    private var hasPrevStep = false
    private var initialized = false

    /// True when the stylus is currently executing a sharp corner (> ~70° turn) — used to dampen touch prediction overshoot.
    private(set) var isTurningSharply: Bool = false

    static func params(for level: Int) -> (minCut: Double, beta: Double)? {
        switch level {
        case 1: return (10.5, 0.14)  // Ultra-responsive light polish
        case 2: return (7.4, 0.082)  // Crisp everyday notes
        case 3: return (5.2, 0.052)  // Sweet spot: silky curves + razor-sharp corners
        case 4: return (3.6, 0.032)  // Smooth calligraphy / neat print
        case 5: return (2.5, 0.019)  // Maximum architectural steadiness
        default: return nil
        }
    }

    init(scale: CGFloat, level: Int = 3) {
        self.level = max(0, min(5, level))
        self.scale = max(0.5, Double(scale))
        if let p = OneEuroSmoother.params(for: self.level) {
            self.minCut = p.minCut
            self.beta = p.beta
        } else {
            self.minCut = 5.2
            self.beta = 0.052
        }
    }

    private func alpha(cutHz: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * cutHz)
        return 1.0 / (1.0 + tau / dt)
    }

    func filter(_ pt: InkPoint) -> InkPoint {
        if level == 0 {
            isTurningSharply = false
            return pt
        }
        let x = Double(pt.x) * scale
        let y = Double(pt.y) * scale
        let t = pt.t
        if !initialized {
            initialized = true
            sx = x
            sy = y
            rawPrevX = x
            rawPrevY = y
            dx = 0
            dy = 0
            lastT = t
            hasPrevStep = false
            isTurningSharply = false
            return pt
        }

        // Normalize coalesced 240 Hz timestamps: identical burst timestamps advance cleanly by 1/240 s
        let rawDT = t - lastT
        let dt: Double
        if rawDT < (1.0 / 300.0) {
            dt = 1.0 / 240.0
            lastT += dt
        } else {
            dt = min(0.05, rawDT)
            lastT = t
        }

        // Corner detection on raw stylus displacement (ignores sub-pixel sensor noise < 0.65 pt scaled)
        let stepX = x - rawPrevX
        let stepY = y - rawPrevY
        let stepLen = hypot(stepX, stepY)
        var cornerFactor = 0.0
        if stepLen >= 0.65 {
            if hasPrevStep {
                let prevLen = hypot(prevStepX, prevStepY)
                if prevLen >= 0.65 {
                    let cosTurn = (prevStepX * stepX + prevStepY * stepY) / (prevLen * stepLen)
                    if cosTurn < 0.35 {
                        // Smoothly ramp corner response from ~70° (0.0) to hairpin 180° (1.0)
                        cornerFactor = min(1.0, (0.35 - cosTurn) / 1.15)
                    }
                }
            }
            prevStepX = stepX
            prevStepY = stepY
            hasPrevStep = true
            rawPrevX = x
            rawPrevY = y
        }
        isTurningSharply = (cornerFactor > 0.25)

        // Faster derivative cutoff (1.8 Hz) prevents sluggish velocity decay entering/exiting corners
        let ad = alpha(cutHz: 1.8, dt: dt)
        let instVX = (x - sx) / dt
        let instVY = (y - sy) / dt
        dx = ad * instVX + (1.0 - ad) * dx
        dy = ad * instVY + (1.0 - ad) * dy
        let speed = hypot(dx, dy)

        // Boost cutoff frequency & gently release lag right at sharp corners so acute vertices stay crisp!
        let baseCut = minCut + beta * speed
        let effectiveCut = baseCut * (1.0 + cornerFactor * 3.8)
        let a = alpha(cutHz: effectiveCut, dt: dt)
        sx = a * x + (1.0 - a) * sx
        sy = a * y + (1.0 - a) * sy
        if cornerFactor > 0.05 {
            let release = cornerFactor * 0.32
            sx += (x - sx) * release
            sy += (y - sy) * release
        }

        return InkPoint(x: CGFloat(sx / scale), y: CGFloat(sy / scale), p: pt.p, t: pt.t)
    }

    /// Smoothly converges the final pen-up sample toward the physical stylus tip so strokes never end clipped short.
    func convergeFinalPoint(_ raw: InkPoint) -> InkPoint {
        if level == 0 || !initialized { return raw }
        let fx = CGFloat(sx / scale)
        let fy = CGFloat(sy / scale)
        // Blend 65% toward actual tip position to eliminate stabilization lag tail without snapping raw jitter
        let blend: CGFloat = 0.65
        let outX = fx + (raw.x - fx) * blend
        let outY = fy + (raw.y - fy) * blend
        return InkPoint(x: outX, y: outY, p: raw.p, t: raw.t)
    }
}

/// Thread-safe, memory-pressure-purgeable cache of precomputed committed stroke `CGPath` geometry
/// (uniform splines and variable-width fountain/brush ribbons).
final class StrokePathCache {
    static let shared = StrokePathCache()

    private final class Entry {
        let path: CGPath
        init(_ path: CGPath) { self.path = path }
    }

    private let cache = NSCache<NSString, Entry>()
    private let statsLock = NSLock()
    private var hitCount: UInt64 = 0
    private var missCount: UInt64 = 0
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private init() {
        cache.countLimit = 2500
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            self?.purge()
        }
        source.resume()
        self.memoryPressureSource = source
    }

    deinit {
        memoryPressureSource?.cancel()
    }

    func path(
        for stroke: InkStroke,
        isLinear: Bool,
        style: String,
        baseSize: CGFloat,
        sensitivity: Double,
        builder: () -> CGPath
    ) -> CGPath {
        let key = "\(stroke.id)|\(stroke.t)|\(stroke.pointCount)|\(isLinear ? 1 : 0)|\(style)|\(Int((baseSize * 100).rounded()))|\(Int((sensitivity * 100).rounded()))" as NSString
        if let hit = cache.object(forKey: key) {
            statsLock.lock()
            hitCount &+= 1
            statsLock.unlock()
            return hit.path
        }
        let built = builder()
        cache.setObject(Entry(built), forKey: key)
        statsLock.lock()
        missCount &+= 1
        statsLock.unlock()
        return built
    }

    func purge() {
        cache.removeAllObjects()
    }

    func snapshotCounts() -> (hits: UInt64, misses: UInt64) {
        statsLock.lock()
        defer { statsLock.unlock() }
        return (hitCount, missCount)
    }

    func resetCounters() {
        statsLock.lock()
        hitCount = 0
        missCount = 0
        statsLock.unlock()
    }
}

enum StrokeGeometry {
    /// Returns true if the turn at `b` between `a -> b` and `b -> c` is a genuine sharp corner (> ~83°)
    /// that must be preserved crisply rather than rounded off by midpoint curve averaging.
    @inline(__always)
    static func isSharpCorner(ax: CGFloat, ay: CGFloat, bx: CGFloat, by: CGFloat, cx: CGFloat, cy: CGFloat, thresholdCos: CGFloat = 0.12) -> Bool {
        let ux = bx - ax, uy = by - ay
        let vx = cx - bx, vy = cy - by
        let luSq = ux * ux + uy * uy
        let lvSq = vx * vx + vy * vy
        guard luSq >= 0.36 && lvSq >= 0.36 else { return false }
        let cosTurn = (ux * vx + uy * vy) / sqrt(luSq * lvSq)
        return cosTurn < thresholdCos
    }

    static func pointWidth(pressure rawP: CGFloat, baseSize: CGFloat, style: String, sensitivity: Double = 1.0) -> CGFloat {
        if style == "ball" { return baseSize }
        let clamped = max(0.05, min(1.0, rawP))
        let sens = max(0.25, sensitivity)
        let p = CGFloat(pow(Double(clamped), 1.0 / sens))
        if style == "brush" {
            return baseSize * (0.30 + 1.38 * p)
        }
        // "fountain": organic nib thickness modulation
        return baseSize * (0.50 + 0.96 * p)
    }

    /// Post-stroke polish + corner-pinning, pressure-aware Ramer-Douglas-Peucker simplification (`epsilon = 0.09 pt`):
    /// - Smooths fountain/brush pressure (`[0.25, 0.50, 0.25]`) with subtle exit nib taper.
    /// - Gently polishes non-corner flowing segments (`[0.15, 0.70, 0.15]`) while keeping every sharp corner pinned!
    /// - Strips redundant collinear 240 Hz points with zero visual pop on pen-up!
    static func smoothCommittedPoints(_ points: [InkPoint], isVariableWidth: Bool) -> [InkPoint] {
        let n = points.count
        guard n >= 3 else { return points }
        var working = points

        // Pre-detect sharp corners so neither micro-polish nor RDP ever dulls a letter's vertex
        var cornerPins = [Bool](repeating: false, count: n)
        cornerPins[0] = true
        cornerPins[n - 1] = true
        for i in 1..<(n - 1) {
            let a = points[i - 1], b = points[i], c = points[i + 1]
            if isSharpCorner(ax: a.x, ay: a.y, bx: b.x, by: b.y, cx: c.x, cy: c.y, thresholdCos: 0.25) {
                cornerPins[i] = true
            }
        }

        // Ultra-light spatial micro-polish strictly on smooth flowing runs (cosTurn > 0.55) to erase 3rd-party stylus quantization
        if n >= 5 {
            for i in 1..<(n - 1) where !cornerPins[i] {
                let a = points[i - 1], b = points[i], c = points[i + 1]
                let ux = b.x - a.x, uy = b.y - a.y
                let vx = c.x - b.x, vy = c.y - b.y
                let luSq = ux * ux + uy * uy
                let lvSq = vx * vx + vy * vy
                if luSq >= 0.16 && lvSq >= 0.16 {
                    let cosTurn = (ux * vx + uy * vy) / sqrt(luSq * lvSq)
                    if cosTurn > 0.55 {
                        working[i].x = a.x * 0.14 + b.x * 0.72 + c.x * 0.14
                        working[i].y = a.y * 0.14 + b.y * 0.72 + c.y * 0.14
                    }
                }
            }
        }

        if isVariableWidth && n >= 4 {
            for i in 1..<(n - 1) {
                working[i].p = points[i - 1].p * 0.25 + points[i].p * 0.50 + points[i + 1].p * 0.25
            }
            if n >= 6 {
                working[n - 2].p = max(0.10, working[n - 2].p * 0.90)
                working[n - 1].p = max(0.08, working[n - 1].p * 0.72)
            }
        }
        guard working.count >= 5 else { return working }
        return simplifyRDP(working, epsilon: 0.09, preservePressure: isVariableWidth, pinnedCorners: cornerPins)
    }

    private static func simplifyRDP(_ pts: [InkPoint], epsilon: CGFloat, preservePressure: Bool, pinnedCorners: [Bool]? = nil) -> [InkPoint] {
        let n = pts.count
        guard n > 2 else { return pts }
        var keep = [Bool](repeating: false, count: n)
        keep[0] = true
        keep[n - 1] = true

        // Build initial sub-ranges split at every pinned sharp corner so corners are 100% preserved
        var stack: [(Int, Int)] = []
        if let pins = pinnedCorners, pins.count == n {
            var segStart = 0
            for i in 1..<(n - 1) where pins[i] {
                keep[i] = true
                if i - segStart > 1 { stack.append((segStart, i)) }
                segStart = i
            }
            if (n - 1) - segStart > 1 { stack.append((segStart, n - 1)) }
        } else {
            stack.append((0, n - 1))
        }

        let epsSq = epsilon * epsilon
        let pTol: CGFloat = 0.05

        while let (first, last) = stack.popLast() {
            guard last - first > 1 else { continue }
            let a = pts[first]
            let b = pts[last]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let lenSq = dx * dx + dy * dy

            var maxMetricSq: CGFloat = -1
            var splitIdx = -1
            for i in (first + 1)..<last {
                let p = pts[i]
                let t: CGFloat = lenSq > 1e-6 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq)) : 0
                let ex = p.x - (a.x + t * dx)
                let ey = p.y - (a.y + t * dy)
                var distSq = ex * ex + ey * ey
                if preservePressure {
                    let interpP = a.p + (b.p - a.p) * t
                    let dp = abs(p.p - interpP)
                    if dp > pTol {
                        let pEquiv = (dp / pTol) * epsilon
                        distSq = max(distSq, pEquiv * pEquiv)
                    }
                }
                if distSq > maxMetricSq {
                    maxMetricSq = distSq
                    splitIdx = i
                }
            }
            if maxMetricSq > epsSq, splitIdx > first {
                keep[splitIdx] = true
                stack.append((first, splitIdx))
                stack.append((splitIdx, last))
            }
        }

        var result: [InkPoint] = []
        result.reserveCapacity(n / 2 + 2)
        for i in 0..<n where keep[i] {
            result.append(pts[i])
        }
        return result
    }

    static func buildLinearPath(from pts: [InkPoint]) -> CGPath {
        let path = CGMutablePath()
        guard !pts.isEmpty else { return path }
        path.move(to: CGPoint(x: pts[0].x, y: pts[0].y))
        if pts.count == 1 {
            path.addLine(to: CGPoint(x: pts[0].x + 0.05, y: pts[0].y))
            return path
        }
        for i in 1..<pts.count {
            path.addLine(to: CGPoint(x: pts[i].x, y: pts[i].y))
        }
        return path
    }

    static func buildLinearPath(from flatPts: [Double]) -> CGPath {
        let path = CGMutablePath()
        let n = flatPts.count / 3
        guard n > 0 else { return path }
        path.move(to: CGPoint(x: CGFloat(flatPts[0]), y: CGFloat(flatPts[1])))
        if n == 1 {
            path.addLine(to: CGPoint(x: CGFloat(flatPts[0]) + 0.05, y: CGFloat(flatPts[1])))
            return path
        }
        for i in 1..<n {
            path.addLine(to: CGPoint(x: CGFloat(flatPts[i * 3]), y: CGFloat(flatPts[i * 3 + 1])))
        }
        return path
    }

    /// Corner-preserving $C^1$ quadratic midpoint spline: silky on flowing curves, crisp & exact on sharp corners!
    static func buildSmoothPath(from flatPts: [Double]) -> CGPath {
        let n = flatPts.count / 3
        guard n > 0 else { return CGMutablePath() }
        return buildCornerPreservingSmoothPath(count: n) { i in
            CGPoint(x: CGFloat(flatPts[i * 3]), y: CGFloat(flatPts[i * 3 + 1]))
        }
    }

    static func buildSmoothPath(from pts: [InkPoint]) -> CGPath {
        guard !pts.isEmpty else { return CGMutablePath() }
        return buildCornerPreservingSmoothPath(count: pts.count) { i in
            CGPoint(x: pts[i].x, y: pts[i].y)
        }
    }

    private static func buildCornerPreservingSmoothPath(count n: Int, pointAt: (Int) -> CGPoint) -> CGPath {
        let path = CGMutablePath()
        guard n > 0 else { return path }
        let p0 = pointAt(0)
        path.move(to: p0)
        if n == 1 {
            path.addLine(to: CGPoint(x: p0.x + 0.05, y: p0.y))
            return path
        }
        if n == 2 {
            path.addLine(to: pointAt(1))
            return path
        }

        let p1 = pointAt(1)
        path.addLine(to: CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5))

        for i in 1..<(n - 1) {
            let prev = pointAt(i - 1)
            let cur = pointAt(i)
            let nxt = pointAt(i + 1)
            let midNext = CGPoint(x: (cur.x + nxt.x) * 0.5, y: (cur.y + nxt.y) * 0.5)

            if isSharpCorner(ax: prev.x, ay: prev.y, bx: cur.x, by: cur.y, cx: nxt.x, cy: nxt.y) {
                // Terminate cleanly at the sharp vertex, then leave cleanly toward the next midpoint!
                path.addLine(to: cur)
                path.addLine(to: midNext)
            } else {
                path.addQuadCurve(to: midNext, control: cur)
            }
        }
        path.addLine(to: pointAt(n - 1))
        return path
    }

    // MARK: - O(1) Incremental Chunked Vector Geometry (Tight-Bounds, Zero Re-Tessellation!)

    struct TightVectorPath {
        let path: CGPath
        let frame: CGRect
    }

    /// Builds a $C^1$-continuous uniform-width stroke chunk strictly for `startIndex..<endIndex` inside `points`,
    /// translated to local `(0, 0)` origin with an exact tight `frame` so `CAShapeLayer` rasterizes ONLY that tiny tile!
    static func buildUniformChunk(
        points: [InkPoint],
        startIndex: Int,
        endIndex: Int,
        strokeWidth: CGFloat,
        straight: Bool
    ) -> TightVectorPath? {
        let n = points.count
        let lo = max(0, startIndex)
        let hi = min(n, endIndex)
        guard hi > lo else { return nil }

        let rawPath = CGMutablePath()
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        @inline(__always)
        func includePt(_ p: CGPoint) {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }

        if straight || n <= 2 {
            let pFirst = CGPoint(x: points[lo].x, y: points[lo].y)
            rawPath.move(to: pFirst)
            includePt(pFirst)
            if hi - lo == 1 {
                let pDot = CGPoint(x: pFirst.x + 0.05, y: pFirst.y)
                rawPath.addLine(to: pDot)
                includePt(pDot)
            } else {
                for i in (lo + 1)..<hi {
                    let p = CGPoint(x: points[i].x, y: points[i].y)
                    rawPath.addLine(to: p)
                    includePt(p)
                }
            }
        } else {
            // Exact midpoint splice at chunk boundaries so frozen chunks & active tail join with 100% C1 continuity!
            if lo == 0 {
                let p0 = CGPoint(x: points[0].x, y: points[0].y)
                let p1 = CGPoint(x: points[1].x, y: points[1].y)
                let m0 = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
                rawPath.move(to: p0)
                rawPath.addLine(to: m0)
                includePt(p0); includePt(m0)
            } else {
                let pPrev = points[lo - 1]
                let pCur = points[lo]
                let startMid = CGPoint(x: (pPrev.x + pCur.x) * 0.5, y: (pPrev.y + pCur.y) * 0.5)
                rawPath.move(to: startMid)
                includePt(startMid)
            }

            let curveStart = max(1, lo)
            let curveEnd = min(n - 1, hi)
            if curveStart < curveEnd {
                for i in curveStart..<curveEnd {
                    let prev = CGPoint(x: points[i - 1].x, y: points[i - 1].y)
                    let cur = CGPoint(x: points[i].x, y: points[i].y)
                    let nxt = CGPoint(x: points[i + 1].x, y: points[i + 1].y)
                    let midNext = CGPoint(x: (cur.x + nxt.x) * 0.5, y: (cur.y + nxt.y) * 0.5)
                    includePt(cur); includePt(midNext)
                    if isSharpCorner(ax: prev.x, ay: prev.y, bx: cur.x, by: cur.y, cx: nxt.x, cy: nxt.y) {
                        rawPath.addLine(to: cur)
                        rawPath.addLine(to: midNext)
                    } else {
                        rawPath.addQuadCurve(to: midNext, control: cur)
                    }
                }
            }

            if hi == n {
                let last = CGPoint(x: points[n - 1].x, y: points[n - 1].y)
                rawPath.addLine(to: last)
                includePt(last)
            }
        }

        return localizePath(rawPath, minX: minX, minY: minY, maxX: maxX, maxY: maxY, pad: strokeWidth * 0.85 + 3.0)
    }

    /// Builds a tight-bounds ephemeral predicted-tip extension starting cleanly at `anchor` (+ optional previous point for tangent).
    static func buildPredictedTipUniform(
        anchorPrev: InkPoint?,
        anchor: InkPoint,
        predicted: [InkPoint],
        strokeWidth: CGFloat
    ) -> TightVectorPath? {
        guard !predicted.isEmpty else { return nil }
        var pts: [InkPoint] = []
        pts.reserveCapacity(predicted.count + 2)
        if let prev = anchorPrev { pts.append(prev) }
        pts.append(anchor)
        pts.append(contentsOf: predicted)
        let startIdx = (anchorPrev != nil) ? 1 : 0
        return buildUniformChunk(points: pts, startIndex: startIdx, endIndex: pts.count, strokeWidth: strokeWidth, straight: false)
    }

    /// Builds a tight-bounds variable-width filled ribbon strictly for slice `startIndex..<endIndex` of `points`
    /// with 1-point neighbor context on both sides so adjacent chunks splice cleanly with zero visible seams!
    static func buildVariableRibbonChunk(
        points: [InkPoint],
        startIndex: Int,
        endIndex: Int,
        baseSize: CGFloat,
        style: String,
        sensitivity: Double = 1.0,
        applyEntryTaper: Bool,
        applyExitTaper: Bool
    ) -> TightVectorPath? {
        let n = points.count
        let lo = max(0, startIndex)
        let hi = min(n, endIndex)
        guard hi > lo else { return nil }

        // Overlap 1 sample behind chunk boundary so semicircular cap welds seamlessly inside the opaque ribbon!
        let sliceLo = max(0, lo - 1)
        let sliceHi = min(n, hi)
        let count = sliceHi - sliceLo
        guard count > 0 else { return nil }

        let ribbon = buildVariableRibbonPath(
            count: count,
            baseSize: baseSize,
            style: style,
            sensitivity: sensitivity,
            applyEntryTaper: applyEntryTaper && (sliceLo == 0) && (n >= 6),
            applyExitTaper: applyExitTaper && (sliceHi == n) && (n >= 6),
            pointAt: { localIdx in
                let pt = points[sliceLo + localIdx]
                return (pt.x, pt.y, pt.p)
            }
        )
        let box = ribbon.boundingBoxOfPath
        guard !box.isNull, !box.isEmpty else { return nil }
        return localizePath(ribbon, minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY, pad: 2.0)
    }

    /// Builds the exact tight-bounds committed `CGPath` for an `InkStroke` (used by zero-stutter coalesced pen-up layers!).
    static func buildCommittedTightPath(for stroke: InkStroke) -> (path: CGPath, frame: CGRect, isFilled: Bool)? {
        let n = stroke.pointCount
        guard n > 0 else { return nil }
        let isLinear = (stroke.straight == true)
        let style = stroke.tool == "highlighter" ? "ball" : (stroke.style ?? "ball")
        let baseSize = CGFloat(stroke.size)

        if style == "ball" || isLinear || stroke._smartShape != nil {
            if n == 1 {
                let r = baseSize * 0.5 * 1.15
                let x = CGFloat(stroke.pts[0])
                let y = CGFloat(stroke.pts[1])
                let frame = CGRect(x: floor(x - r - 2), y: floor(y - r - 2), width: ceil(r * 2 + 4), height: ceil(r * 2 + 4))
                let localDot = CGPath(ellipseIn: CGRect(x: x - r - frame.minX, y: y - r - frame.minY, width: r * 2, height: r * 2), transform: nil)
                return (localDot, frame, true)
            }
            let raw = isLinear ? buildLinearPath(from: stroke.pts) : buildSmoothPath(from: stroke.pts)
            let box = stroke.boundingBox()
            guard let tight = localizePath(raw, minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY, pad: baseSize * 0.85 + 3.0) else {
                return nil
            }
            return (tight.path, tight.frame, false)
        }

        let sens = stroke._sens ?? 1.0
        let ribbon = buildCommittedVariableRibbonPath(flatPts: stroke.pts, baseSize: baseSize, style: style, sensitivity: sens)
        let box = ribbon.boundingBoxOfPath
        guard !box.isNull, !box.isEmpty,
              let tight = localizePath(ribbon, minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY, pad: 2.0) else {
            return nil
        }
        return (tight.path, tight.frame, true)
    }

    private static func localizePath(_ path: CGPath, minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat, pad: CGFloat) -> TightVectorPath? {
        guard minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite else { return nil }
        let fx = floor(minX - pad)
        let fy = floor(minY - pad)
        let fw = max(2.0, ceil(maxX + pad) - fx)
        let fh = max(2.0, ceil(maxY + pad) - fy)
        let frame = CGRect(x: fx, y: fy, width: fw, height: fh)
        var tx = CGAffineTransform(translationX: -fx, y: -fy)
        guard let local = path.copy(using: &tx) else { return nil }
        return TightVectorPath(path: local, frame: frame)
    }

    // MARK: - Continuous Filled Variable-Width Ribbon Engine (Vector Silk + Sharp Corners!)

    private struct SpineSample {
        let x: CGFloat
        let y: CGFloat
        let r: CGFloat
    }

    /// Builds a single closed, non-zero-winding `CGPath` ribbon for variable-width (`fountain` / `brush`) strokes
    /// directly across `committed` + ephemeral `predicted` points.
    static func buildLiveVariableRibbonPath(
        committed: [InkPoint],
        predicted: [InkPoint],
        baseSize: CGFloat,
        style: String,
        sensitivity: Double = 1.0
    ) -> CGPath {
        let cCount = committed.count
        let pCount = predicted.count
        let total = cCount + pCount
        guard total > 0 else { return CGMutablePath() }

        return buildVariableRibbonPath(
            count: total,
            baseSize: baseSize,
            style: style,
            sensitivity: sensitivity,
            applyEntryTaper: total >= 6,
            applyExitTaper: false,
            pointAt: { idx in
                let pt = idx < cCount ? committed[idx] : predicted[idx - cCount]
                return (pt.x, pt.y, pt.p)
            }
        )
    }

    /// Zero-allocation committed ribbon builder reading directly from flat `[Double]` (`[x, y, p, ...]`).
    static func buildCommittedVariableRibbonPath(
        flatPts: [Double],
        baseSize: CGFloat,
        style: String,
        sensitivity: Double = 1.0
    ) -> CGPath {
        let total = flatPts.count / 3
        guard total > 0 else { return CGMutablePath() }

        return buildVariableRibbonPath(
            count: total,
            baseSize: baseSize,
            style: style,
            sensitivity: sensitivity,
            applyEntryTaper: total >= 6,
            applyExitTaper: total >= 6,
            pointAt: { idx in
                let base = idx * 3
                return (CGFloat(flatPts[base]), CGFloat(flatPts[base + 1]), CGFloat(flatPts[base + 2]))
            }
        )
    }

    private static func buildVariableRibbonPath(
        count n: Int,
        baseSize: CGFloat,
        style: String,
        sensitivity: Double,
        applyEntryTaper: Bool,
        applyExitTaper: Bool,
        pointAt: (Int) -> (x: CGFloat, y: CGFloat, p: CGFloat)
    ) -> CGPath {
        let path = CGMutablePath()
        guard n > 0 else { return path }

        @inline(__always)
        func radiusFor(index i: Int, pressure p: CGFloat) -> CGFloat {
            var w = pointWidth(pressure: p, baseSize: baseSize, style: style, sensitivity: sensitivity)
            if applyEntryTaper && i < 2 {
                let frac = CGFloat(i) / 2.0
                w *= (0.78 + 0.22 * frac)
            }
            if applyExitTaper && i >= n - 2 {
                let distEnd = CGFloat(n - 1 - i)
                w *= (0.72 + 0.28 * (distEnd / 2.0))
            }
            return max(0.22, w * 0.5)
        }

        let p0 = pointAt(0)
        let r0 = radiusFor(index: 0, pressure: p0.p)
        if n == 1 {
            let dotR = r0 * 1.15
            path.addEllipse(in: CGRect(x: p0.x - dotR, y: p0.y - dotR, width: dotR * 2, height: dotR * 2))
            return path
        }

        // 1. Subdivide the corner-preserving quadratic spline adaptively into dense (x, y, r) spine samples
        var spine: [SpineSample] = []
        spine.reserveCapacity(min(2048, n * 3))
        spine.append(SpineSample(x: p0.x, y: p0.y, r: r0))

        let targetStep = max(0.85, baseSize * 0.52)

        @inline(__always)
        func appendSpine(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            if let last = spine.last {
                let dx = x - last.x
                let dy = y - last.y
                if dx * dx + dy * dy < 0.015 { return }
            }
            spine.append(SpineSample(x: x, y: y, r: r))
        }

        if n == 2 {
            let p1 = pointAt(1)
            let r1 = radiusFor(index: 1, pressure: p1.p)
            let dist = hypot(p1.x - p0.x, p1.y - p0.y)
            let steps = max(1, min(6, Int(ceil(dist / targetStep))))
            for s in 1...steps {
                let u = CGFloat(s) / CGFloat(steps)
                appendSpine(p0.x + (p1.x - p0.x) * u, p0.y + (p1.y - p0.y) * u, r0 + (r1 - r0) * u)
            }
        } else {
            let p1 = pointAt(1)
            let r1 = radiusFor(index: 1, pressure: p1.p)
            var prevX = (p0.x + p1.x) * 0.5
            var prevY = (p0.y + p1.y) * 0.5
            var prevR = (r0 + r1) * 0.5
            appendSpine(prevX, prevY, prevR)

            for i in 1..<(n - 1) {
                let prv = pointAt(i - 1)
                let cur = pointAt(i)
                let nxt = pointAt(i + 1)
                let curR = radiusFor(index: i, pressure: cur.p)
                let nxtR = radiusFor(index: i + 1, pressure: nxt.p)
                let midX = (cur.x + nxt.x) * 0.5
                let midY = (cur.y + nxt.y) * 0.5
                let midR = (curR + nxtR) * 0.5

                if isSharpCorner(ax: prv.x, ay: prv.y, bx: cur.x, by: cur.y, cx: nxt.x, cy: nxt.y) {
                    // Crisp vertex preservation: pass directly through the corner apex!
                    appendSpine(cur.x, cur.y, curR)
                    appendSpine(midX, midY, midR)
                } else {
                    let segLen = hypot(cur.x - prevX, cur.y - prevY) + hypot(midX - cur.x, midY - cur.y)
                    let steps = max(1, min(6, Int(ceil(segLen / targetStep))))
                    for s in 1...steps {
                        let u = CGFloat(s) / CGFloat(steps)
                        let omt = 1.0 - u
                        let qx = omt * omt * prevX + 2.0 * omt * u * cur.x + u * u * midX
                        let qy = omt * omt * prevY + 2.0 * omt * u * cur.y + u * u * midY
                        let qr = omt * omt * prevR + 2.0 * omt * u * curR + u * u * midR
                        appendSpine(qx, qy, qr)
                    }
                }
                prevX = midX
                prevY = midY
                prevR = midR
            }

            let lastP = pointAt(n - 1)
            let lastR = radiusFor(index: n - 1, pressure: lastP.p)
            appendSpine(lastP.x, lastP.y, lastR)
        }

        let m = spine.count
        if m < 2 {
            let dotR = r0 * 1.15
            path.addEllipse(in: CGRect(x: p0.x - dotR, y: p0.y - dotR, width: dotR * 2, height: dotR * 2))
            return path
        }

        // 2. Compute central-difference unit normals & left/right ribbon edges
        var leftPts: [CGPoint] = []
        var rightPts: [CGPoint] = []
        leftPts.reserveCapacity(m)
        rightPts.reserveCapacity(m)

        var lastTX: CGFloat = 1.0
        var lastTY: CGFloat = 0.0

        for i in 0..<m {
            let s = spine[i]
            let prev = spine[max(0, i - 1)]
            let next = spine[min(m - 1, i + 1)]
            var tx = next.x - prev.x
            var ty = next.y - prev.y
            let len = hypot(tx, ty)
            if len > 1e-4 {
                tx /= len
                ty /= len
                lastTX = tx
                lastTY = ty
            } else {
                tx = lastTX
                ty = lastTY
            }
            let nx = -ty
            let ny = tx
            leftPts.append(CGPoint(x: s.x + nx * s.r, y: s.y + ny * s.r))
            rightPts.append(CGPoint(x: s.x - nx * s.r, y: s.y - ny * s.r))
        }

        // 3. Assemble ONE closed smooth outline with exact outward semicircular caps
        let s0 = spine[0]
        let sEnd = spine[m - 1]
        let startRightAngle = atan2(rightPts[0].y - s0.y, rightPts[0].x - s0.x)
        let endLeftAngle = atan2(leftPts[m - 1].y - sEnd.y, leftPts[m - 1].x - sEnd.x)
        let capSteps = 6

        path.move(to: rightPts[0])
        for k in 1..<capSteps {
            let a = startRightAngle - (.pi * CGFloat(k) / CGFloat(capSteps))
            path.addLine(to: CGPoint(x: s0.x + cos(a) * s0.r, y: s0.y + sin(a) * s0.r))
        }
        path.addLine(to: leftPts[0])

        for i in 1..<m {
            path.addLine(to: leftPts[i])
        }

        for k in 1..<capSteps {
            let a = endLeftAngle - (.pi * CGFloat(k) / CGFloat(capSteps))
            path.addLine(to: CGPoint(x: sEnd.x + cos(a) * sEnd.r, y: sEnd.y + sin(a) * sEnd.r))
        }
        path.addLine(to: rightPts[m - 1])

        for i in stride(from: m - 2, through: 0, by: -1) {
            path.addLine(to: rightPts[i])
        }
        path.closeSubpath()

        // Add subtle round nib joint fills at sharp reversals (> 105°) so "M"/"W"/"v" corners stay 100% solid!
        if m >= 3 {
            for i in 1..<(m - 1) {
                let a = spine[i - 1], b = spine[i], c = spine[i + 1]
                let ux = b.x - a.x, uy = b.y - a.y
                let vx = c.x - b.x, vy = c.y - b.y
                let lu = hypot(ux, uy), lv = hypot(vx, vy)
                if lu > 0.15 && lv > 0.15 {
                    let cosTurn = (ux * vx + uy * vy) / (lu * lv)
                    if cosTurn < -0.25 {
                        let r = b.r
                        path.addEllipse(in: CGRect(x: b.x - r, y: b.y - r, width: r * 2, height: r * 2))
                    }
                }
            }
        }

        return path
    }

    /// Renders either uniform ("ball" / highlighter / straight shapes) or filled variable-width ribbon ("fountain" / "brush") in CoreGraphics.
    static func drawStroke(
        in ctx: CGContext,
        points pts: [InkPoint],
        color: PlatformColor,
        baseSize: CGFloat,
        tool: String,
        style: String,
        straight: Bool,
        isSmartShape: Bool,
        sensitivity: Double = 1.0
    ) {
        let n = pts.count
        guard n > 0 else { return }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)

        let effectiveStyle = (tool == "highlighter" || straight || isSmartShape) ? "ball" : style
        if n == 1 {
            let w0 = pointWidth(pressure: pts[0].p, baseSize: baseSize, style: effectiveStyle, sensitivity: sensitivity)
            let r = w0 * 0.5 * 1.15
            ctx.fillEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: r * 2, height: r * 2))
            return
        }

        if effectiveStyle == "ball" {
            ctx.setLineWidth(baseSize)
            let path = straight ? buildLinearPath(from: pts) : buildSmoothPath(from: pts)
            ctx.addPath(path)
            ctx.strokePath()
            return
        }

        let ribbon = buildLiveVariableRibbonPath(
            committed: pts,
            predicted: [],
            baseSize: baseSize,
            style: effectiveStyle,
            sensitivity: sensitivity
        )
        ctx.addPath(ribbon)
        ctx.fillPath(using: .winding)
    }

    /// Builds a GPU-ready `CGPath` for uniform-width strokes (ballpoint, highlighter, straight shapes)
    /// directly across `committed` + ephemeral `predicted` touches with corner preservation!
    static func buildLiveUniformPath(committed: [InkPoint], predicted: [InkPoint], straight: Bool) -> CGPath {
        let cCount = committed.count
        let pCount = predicted.count
        let total = cCount + pCount
        guard total > 0 else { return CGMutablePath() }
        if pCount == 0 {
            return straight ? buildLinearPath(from: committed) : buildSmoothPath(from: committed)
        }
        if straight {
            let path = CGMutablePath()
            let p0 = committed[0]
            path.move(to: CGPoint(x: p0.x, y: p0.y))
            for i in 1..<total {
                let p = i < cCount ? committed[i] : predicted[i - cCount]
                path.addLine(to: CGPoint(x: p.x, y: p.y))
            }
            return path
        }
        return buildCornerPreservingSmoothPath(count: total) { idx in
            let pt = idx < cCount ? committed[idx] : predicted[idx - cCount]
            return CGPoint(x: pt.x, y: pt.y)
        }
    }

    static func dirtyRect(for points: [InkPoint], baseSize: CGFloat, extraPad: CGFloat = 6.0) -> CGRect {
        guard !points.isEmpty else { return .null }
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for pt in points {
            if pt.x < minX { minX = pt.x }
            if pt.x > maxX { maxX = pt.x }
            if pt.y < minY { minY = pt.y }
            if pt.y > maxY { maxY = pt.y }
        }
        let pad = baseSize * 1.8 + extraPad
        return CGRect(x: minX - pad, y: minY - pad, width: max(1, maxX - minX) + pad * 2, height: max(1, maxY - minY) + pad * 2)
    }

    /// Zero-allocation committed stroke renderer: reads flat `[Double]` directly (no `[InkPoint]` temp array!)
    /// and renders variable-width `fountain`/`brush` strokes as ONE filled continuous ribbon matching live GPU ink 1:1!
    static func drawCommittedStroke(_ s: InkStroke, in ctx: CGContext, overrideColor: PlatformColor? = nil) {
        let n = s.pointCount
        guard n > 0 else { return }
        let isLinear = (s.straight == true)
        let style = s.tool == "highlighter" ? "ball" : (s.style ?? "ball")
        let color = overrideColor ?? PlatformColor.cached(hex: s.color)
        let baseSize = CGFloat(s.size)

        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)

        if style == "ball" || isLinear || s._smartShape != nil {
            ctx.setLineWidth(baseSize)
            if n == 1 {
                let r = baseSize * 0.5 * 1.15
                ctx.fillEllipse(in: CGRect(x: CGFloat(s.pts[0]) - r, y: CGFloat(s.pts[1]) - r, width: r * 2, height: r * 2))
            } else {
                let path = StrokePathCache.shared.path(
                    for: s,
                    isLinear: isLinear,
                    style: style,
                    baseSize: baseSize,
                    sensitivity: 1.0
                ) {
                    isLinear ? buildLinearPath(from: s.pts) : buildSmoothPath(from: s.pts)
                }
                ctx.addPath(path)
                ctx.strokePath()
            }
            return
        }

        let sensitivity = s._sens ?? 1.0
        if n == 1 {
            let w0 = pointWidth(pressure: CGFloat(s.pts[2]), baseSize: baseSize, style: style, sensitivity: sensitivity)
            let r = w0 * 0.5 * 1.15
            ctx.fillEllipse(in: CGRect(x: CGFloat(s.pts[0]) - r, y: CGFloat(s.pts[1]) - r, width: r * 2, height: r * 2))
            return
        }

        var pMin: CGFloat = 1.0
        var pMax: CGFloat = 0.0
        for i in 0..<n {
            let p = CGFloat(s.pts[i * 3 + 2])
            if p < pMin { pMin = p }
            if p > pMax { pMax = p }
        }
        if pMax - pMin < 0.018 && n < 6 {
            let w = pointWidth(pressure: (pMin + pMax) * 0.5, baseSize: baseSize, style: style, sensitivity: sensitivity)
            ctx.setLineWidth(w)
            let path = StrokePathCache.shared.path(
                for: s,
                isLinear: false,
                style: "ball",
                baseSize: w,
                sensitivity: 1.0
            ) {
                buildSmoothPath(from: s.pts)
            }
            ctx.addPath(path)
            ctx.strokePath()
            return
        }

        let ribbon = StrokePathCache.shared.path(
            for: s,
            isLinear: false,
            style: style,
            baseSize: baseSize,
            sensitivity: sensitivity
        ) {
            buildCommittedVariableRibbonPath(
                flatPts: s.pts,
                baseSize: baseSize,
                style: style,
                sensitivity: sensitivity
            )
        }
        ctx.addPath(ribbon)
        ctx.fillPath(using: .winding)
    }

    static func strokeHits(_ stroke: InkStroke, point: CGPoint, radius: CGFloat) -> Bool {
        let r = radius + CGFloat(stroke.size) * 0.5
        let box = stroke.boundingBox().insetBy(dx: -r, dy: -r)
        guard box.contains(point) else { return false }
        let n = stroke.pointCount
        let r2 = r * r
        if n == 1 {
            let dx = point.x - CGFloat(stroke.pts[0])
            let dy = point.y - CGFloat(stroke.pts[1])
            return dx * dx + dy * dy <= r2
        }
        guard n >= 2 else { return false }
        for i in 1..<n {
            let ax = CGFloat(stroke.pts[(i - 1) * 3])
            let ay = CGFloat(stroke.pts[(i - 1) * 3 + 1])
            let bx = CGFloat(stroke.pts[i * 3])
            let by = CGFloat(stroke.pts[i * 3 + 1])
            if segDistSq(px: point.x, py: point.y, ax: ax, ay: ay, bx: bx, by: by) <= r2 {
                return true
            }
        }
        return false
    }

    /// Exact Pixel Eraser segment-circle splitter (ported from Pencil Ink's `cutStroke`).
    /// Returns `nil` if the stroke was untouched, `[]` if erased completely, or 1+ split stroke pieces.
    static func cutStroke(_ s: InkStroke, at center: CGPoint, radius: CGFloat) -> [InkStroke]? {
        let n = s.pointCount
        guard n > 0 else { return nil }
        let R = radius + CGFloat(s.size) * 0.5
        let box = s.boundingBox().insetBy(dx: -R, dy: -R)
        guard box.contains(center) else { return nil }

        let x = Double(center.x)
        let y = Double(center.y)
        let rD = Double(R)
        let r2 = rD * rD
        let rRound: (Double) -> Double = { ($0 * 1000.0).rounded() / 1000.0 }

        if n == 1 {
            let dx0 = s.pts[0] - x
            let dy0 = s.pts[1] - y
            return (dx0 * dx0 + dy0 * dy0 <= r2) ? [] : nil
        }

        let xmin = x - rD, xmax = x + rD, ymin = y - rD, ymax = y + rD
        var pieces: [[Double]] = []
        var cur: [Double] = []
        var removed = 0

        var ax = s.pts[0]
        var ay = s.pts[1]
        var pa = s.pts[2]
        var aIn = (ax - x) * (ax - x) + (ay - y) * (ay - y) <= r2
        if aIn {
            removed += 1
        } else {
            cur.append(ax); cur.append(ay); cur.append(pa)
        }

        for i in 1..<n {
            let bx = s.pts[i * 3]
            let by = s.pts[i * 3 + 1]
            let pb = s.pts[i * 3 + 2]
            let bIn = (bx - x) * (bx - x) + (by - y) * (by - y) <= r2

            if !aIn && !bIn {
                if (ax < xmin && bx < xmin) || (ax > xmax && bx > xmax) || (ay < ymin && by < ymin) || (ay > ymax && by > ymax) {
                    cur.append(bx); cur.append(by); cur.append(pb)
                    ax = bx; ay = by; pa = pb; aIn = false
                    continue
                }
                let dx = bx - ax, dy = by - ay
                let a = dx * dx + dy * dy
                let fx = ax - x, fy = ay - y
                let bHalf = fx * dx + fy * dy
                let c = fx * fx + fy * fy - r2
                let disc = bHalf * bHalf - a * c
                if a > 1e-9 && disc > 0 {
                    let sq = sqrt(disc)
                    let t1 = (-bHalf - sq) / a
                    let t2 = (-bHalf + sq) / a
                    if t1 < 1.0 && t2 > 0.0 {
                        removed += 1
                        if t1 > 1e-3 {
                            cur.append(rRound(ax + dx * t1))
                            cur.append(rRound(ay + dy * t1))
                            cur.append(rRound(pa + (pb - pa) * t1))
                        }
                        if !cur.isEmpty {
                            pieces.append(cur)
                            cur = []
                        }
                        if t2 < 1.0 - 1e-3 {
                            cur.append(rRound(ax + dx * t2))
                            cur.append(rRound(ay + dy * t2))
                            cur.append(rRound(pa + (pb - pa) * t2))
                        }
                        cur.append(bx); cur.append(by); cur.append(pb)
                        ax = bx; ay = by; pa = pb; aIn = false
                        continue
                    }
                }
                cur.append(bx); cur.append(by); cur.append(pb)
            } else if !aIn && bIn {
                removed += 1
                let dx = bx - ax, dy = by - ay
                let a = dx * dx + dy * dy
                let fx = ax - x, fy = ay - y
                let bHalf = fx * dx + fy * dy
                let c = fx * fx + fy * fy - r2
                let disc = max(0.0, bHalf * bHalf - a * c)
                let t1 = a > 1e-9 ? max(0.0, min(1.0, (-bHalf - sqrt(disc)) / a)) : 0.0
                if t1 > 1e-3 {
                    cur.append(rRound(ax + dx * t1))
                    cur.append(rRound(ay + dy * t1))
                    cur.append(rRound(pa + (pb - pa) * t1))
                }
                if !cur.isEmpty {
                    pieces.append(cur)
                    cur = []
                }
            } else if aIn && !bIn {
                removed += 1
                let dx = bx - ax, dy = by - ay
                let a = dx * dx + dy * dy
                let fx = ax - x, fy = ay - y
                let bHalf = fx * dx + fy * dy
                let c = fx * fx + fy * fy - r2
                let disc = max(0.0, bHalf * bHalf - a * c)
                let t2 = a > 1e-9 ? max(0.0, min(1.0, (-bHalf + sqrt(disc)) / a)) : 1.0
                if t2 < 1.0 - 1e-3 {
                    cur.append(rRound(ax + dx * t2))
                    cur.append(rRound(ay + dy * t2))
                    cur.append(rRound(pa + (pb - pa) * t2))
                }
                cur.append(bx); cur.append(by); cur.append(pb)
            } else {
                removed += 1
            }
            ax = bx; ay = by; pa = pb; aIn = bIn
        }

        if !cur.isEmpty { pieces.append(cur) }
        guard removed > 0 else { return nil }

        return pieces.filter { $0.count >= 6 }.map { segPts in
            var copy = s
            copy.id = InkStroke.newID()
            copy.pts = segPts
            copy.straight = false
            copy._smartShape = nil
            return copy
        }
    }

    static func distPointSeg(px: CGFloat, py: CGFloat, ax: CGFloat, ay: CGFloat, bx: CGFloat, by: CGFloat) -> CGFloat {
        sqrt(segDistSq(px: px, py: py, ax: ax, ay: ay, bx: bx, by: by))
    }

    private static func segDistSq(px: CGFloat, py: CGFloat, ax: CGFloat, ay: CGFloat, bx: CGFloat, by: CGFloat) -> CGFloat {
        let dx = bx - ax
        let dy = by - ay
        let l2 = dx * dx + dy * dy
        let t = l2 > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2)) : 0
        let ex = px - (ax + t * dx)
        let ey = py - (ay + t * dy)
        return ex * ex + ey * ey
    }
}
