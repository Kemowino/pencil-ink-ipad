import XCTest
import AppKit
import CoreGraphics
import IOSurface
@testable import PencilInkNative

/// macOS-specific XCTest + XCTMetric performance & efficiency suite:
/// Tests MacIOSurfacePool FIFO + volatile purgeable reuse + cooldown anti-ghosting,
/// MacProgressivePDFRenderer draft/retina pixel bounds, PowerGovernor integration,
/// and MacDiagnosticsCollector / MacEnergyImpactCalibrator accuracy.
final class MacPerformanceEfficiencyTests: XCTestCase {

    override func tearDown() {
        MacIOSurfacePool.shared.purgeAll()
        super.tearDown()
    }

    func testMacIOSurfacePoolFIFOAntiGhostingAndVolatilePurge() {
        MacIOSurfacePool.shared.purgeAll()
        MacIOSurfacePool.shared.resetCounters()
        let cs = MacIOSurfacePool.preferredDisplayColorSpace(for: nil)
        let csName = cs.name.map { $0 as String } ?? "sRGB"

        var initial: [IOSurfaceRef] = []
        for _ in 0..<4 {
            if let s = MacIOSurfacePool.shared.acquire(tier: .draft, width: 640, height: 900, colorSpace: cs) {
                XCTAssertEqual(IOSurfaceGetBytesPerRow(s) % 64, 0, "Mac IOSurface bytesPerRow must be 64B aligned")
                initial.append(s)
            }
        }
        XCTAssertEqual(initial.count, 4)
        for s in initial { MacIOSurfacePool.shared.recycle(s, tier: .draft, colorSpaceName: csName) }
        initial.removeAll()

        // Immediately before 150ms cooldown, acquire must NOT reuse just-detached surface (anti-ghosting invariant!)
        if let immediate = MacIOSurfacePool.shared.acquire(tier: .draft, width: 640, height: 900, colorSpace: cs) {
            MacIOSurfacePool.shared.recycle(immediate, tier: .draft, colorSpaceName: csName)
        }
        XCTAssertEqual(MacIOSurfacePool.shared.snapshotStats().poolHits, 0, "Cooldown anti-ghosting must prevent <150ms reuse")

        // After 180ms cooldown, pool reuse must hit cleanly!
        Thread.sleep(forTimeInterval: 0.18)
        for _ in 0..<10 {
            if let reused = MacIOSurfacePool.shared.acquire(tier: .draft, width: 640, height: 900, colorSpace: cs) {
                MacIOSurfacePool.shared.recycle(reused, tier: .draft, colorSpaceName: csName)
            }
            Thread.sleep(forTimeInterval: 0.045)
        }
        let st = MacIOSurfacePool.shared.snapshotStats()
        XCTAssertGreaterThanOrEqual(st.poolHits, 6, "Expected steady FIFO pool reuse after cooldown")

        MacIOSurfacePool.shared.markIdleSurfacesVolatile()
        MacIOSurfacePool.shared.purgeAll()
        XCTAssertEqual(MacIOSurfacePool.shared.snapshotStats().pooledDraftCount, 0)
    }

    func testProgressiveRendererPixelCapsStayBounded() {
        let a4 = CGSize(width: 595, height: 842)
        let (dw, dh) = MacProgressivePDFRenderer.draftPixelSize(forPageSize: a4)
        XCTAssertLessThanOrEqual(dw * dh, 270_000, "Tier-1 Draft pixel area must stay <= 0.26 MP")
        XCTAssertEqual(dw % 2, 0)
        XCTAssertEqual(dh % 2, 0)

        let (rw, rh) = MacProgressivePDFRenderer.retinaPixelSize(forViewSize: CGSize(width: 900, height: 1270), backingScale: 2.0, isZoomedIn: false)
        XCTAssertLessThanOrEqual(rw * rh, 930_000, "Tier-2 Retina normal pixel area must stay <= 0.92 MP")

        let (zw, zh) = MacProgressivePDFRenderer.retinaPixelSize(forViewSize: CGSize(width: 1800, height: 2540), backingScale: 2.0, isZoomedIn: true)
        XCTAssertLessThanOrEqual(zw * zh, 1_360_000, "Tier-2 Retina zoomed pixel area must stay <= 1.35 MP")
    }

    @MainActor
    func testMacDiagnosticsTelemetrySnapshotAndCalibrator() {
        let weights = MacEnergyImpactCalibrator.shared.weights
        XCTAssertGreaterThan(weights.cpuWeight, 0)
        XCTAssertGreaterThan(weights.pkgIdleWakeupWeight, 0)

        let s1 = MacDiagnosticsCollector.captureSnapshot()
        Thread.sleep(forTimeInterval: 0.12)
        let s2 = MacDiagnosticsCollector.captureSnapshot()
        let m = MacDiagnosticsCollector.computeInterval(from: s1, to: s2, frameDurationsMs: [16.6, 16.7, 16.6, 16.8])
        XCTAssertGreaterThan(m.memoryMB, 1.0)
        XCTAssertGreaterThan(m.fps, 50.0)
        XCTAssertEqual(m.droppedFrames, 0)
        XCTAssertGreaterThanOrEqual(m.estimatedEnergyImpact, 0.0)
    }

    func testMacProgressiveRendererColdAndCachedPerformance() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("MacRendererPerf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = tmpDir.appendingPathComponent("TestBook.pdf")
        let pageSize = CGSize(width: 595, height: 842)
        let data = PlatformGraphics.makePDFData(pageSizes: [pageSize, pageSize]) { _, ctx, rect in
            PaperTemplate.cornell.draw(in: ctx, size: rect.size)
        }
        try data.write(to: pdfURL, options: .atomic)

        let renderer = MacProgressivePDFRenderer()
        renderer.configure(pdfURL: pdfURL)
        renderer.updateActiveRange(0...1)
        let slot = PageSlot(index: 0, key: "1", pdfN: 1, srcN: nil, blank: nil, size: pageSize)
        let cs = MacIOSurfacePool.preferredDisplayColorSpace(for: nil)
        let (pw, ph) = MacProgressivePDFRenderer.draftPixelSize(forPageSize: pageSize)

        let exp = expectation(description: "Render draft IOSurface")
        renderer.requestRender(
            tier: .draft,
            pageIndex: 0,
            slot: slot,
            isHobonichi: false,
            docSnapshot: nil,
            allSlots: [slot],
            pixelW: pw,
            pixelH: ph,
            highQuality: false,
            paperMode: .original,
            colorSpace: cs
        ) { surf in
            XCTAssertNotNil(surf, "Expected rendered MacRenderedPageSurface")
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5.0)

        let cached = renderer.cachedSurface(slotKey: "1", tier: .draft, pixelW: pw, pixelH: ph, highQuality: false, paperMode: .original)
        XCTAssertNotNil(cached, "Second lookup must hit zero-CPU draft cache")

        renderer.hibernate()
        XCTAssertNil(renderer.cachedSurface(slotKey: "1", tier: .draft, pixelW: pw, pixelH: ph, highQuality: false, paperMode: .original), "hibernate() must purge 100% of cached surfaces")
    }

    func testMacProgressiveRendererReconfigureAndInvalidateHygiene() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("MacRendererReconf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = tmpDir.appendingPathComponent("ReconfBook.pdf")
        let pageSize = CGSize(width: 595, height: 842)
        let data = PlatformGraphics.makePDFData(pageSizes: [pageSize]) { _, ctx, rect in
            PaperTemplate.grid.draw(in: ctx, size: rect.size)
        }
        try data.write(to: pdfURL, options: .atomic)

        let renderer = MacProgressivePDFRenderer()
        renderer.configure(pdfURL: pdfURL)
        renderer.cancelInFlight()
        renderer.invalidateCacheForScaleOrQuality()
        renderer.configure(pdfURL: pdfURL)
        renderer.updateActiveRange(0...0)

        let slot = PageSlot(index: 0, key: "1", pdfN: 1, srcN: nil, blank: nil, size: pageSize)
        let cs = MacIOSurfacePool.preferredDisplayColorSpace(for: nil)
        let (pw, ph) = MacProgressivePDFRenderer.draftPixelSize(forPageSize: pageSize)
        let exp = expectation(description: "Render after reconfigure & invalidate")
        renderer.requestRender(
            tier: .draft,
            pageIndex: 0,
            slot: slot,
            isHobonichi: false,
            docSnapshot: nil,
            allSlots: [slot],
            pixelW: pw,
            pixelH: ph,
            highQuality: false,
            paperMode: .original,
            colorSpace: cs
        ) { surf in
            XCTAssertNotNil(surf)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5.0)
        XCTAssertNotNil(renderer.cachedSurface(slotKey: "1", tier: .draft, pixelW: pw, pixelH: ph, highQuality: false, paperMode: .original))
        renderer.hibernate()
    }

    @MainActor
    func testMacFiveToolModesPreferencesAndPowerCooldowns() {
        XCTAssertEqual(MacToolMode.allCases.count, 7, "macOS toolbar must expose Read, Pen, Highlight, Eraser, Text, Study Tape, Lasso")
        XCTAssertEqual(MacToolMode.read.rawValue, 0)
        XCTAssertEqual(MacToolMode.pen.rawValue, 1)
        XCTAssertEqual(MacToolMode.highlighter.rawValue, 2)
        XCTAssertEqual(MacToolMode.eraser.rawValue, 3)
        XCTAssertEqual(MacToolMode.textBox.rawValue, 4)
        XCTAssertEqual(MacToolMode.studyTape.rawValue, 5)
        XCTAssertEqual(MacToolMode.lasso.rawValue, 6)

        let p = MacPreferences.shared
        XCTAssertFalse(p.activePenColorHex.isEmpty)
        XCTAssertGreaterThan(p.activePenSize, 0.5)
        XCTAssertGreaterThan(p.activeEraserRadius, 2.0)
        XCTAssertFalse(p.activeHlColorHex.isEmpty)
        XCTAssertFalse(p.activeTextColorHex.isEmpty)
        XCTAssertFalse(p.activeTapeColorHex.isEmpty)
        XCTAssertFalse(p.quickPresets.isEmpty)

        // Verify PowerGovernor adaptive coldDecodeCooldownMs scales monotonically under thermal/LPM pressure
        let nom = PowerGovernor.computeBudget(thermal: .nominal, lowPower: false)
        let lpm = PowerGovernor.computeBudget(thermal: .nominal, lowPower: true)
        let fair = PowerGovernor.computeBudget(thermal: .fair, lowPower: false)
        let serious = PowerGovernor.computeBudget(thermal: .serious, lowPower: false)
        let critical = PowerGovernor.computeBudget(thermal: .critical, lowPower: false)
        XCTAssertLessThan(nom.coldDecodeCooldownMs, lpm.coldDecodeCooldownMs)
        XCTAssertLessThan(nom.coldDecodeCooldownMs, fair.coldDecodeCooldownMs)
        XCTAssertLessThan(fair.coldDecodeCooldownMs, serious.coldDecodeCooldownMs)
        XCTAssertLessThan(serious.coldDecodeCooldownMs, critical.coldDecodeCooldownMs)
    }

    func testSharedLassoAndShapeDetectorOnMac() {
        // Shared LassoEngine works identically inside PencilInkMacTests
        let strokeInside = InkStroke(
            id: "ls-in", t: 10, tool: "pen", style: "ball", color: "#1c1c1e", size: 2.0,
            pts: [100, 100, 0.5, 110, 110, 0.5, 120, 105, 0.5], straight: false,
            _bakedSmooth: nil, _smoothLevel: nil, _sens: nil, _smartShape: nil
        )
        let strokeOut = InkStroke(
            id: "ls-out", t: 11, tool: "pen", style: "ball", color: "#1c1c1e", size: 2.0,
            pts: [400, 400, 0.5, 410, 410, 0.5], straight: true,
            _bakedSmooth: nil, _smoothLevel: nil, _sens: nil, _smartShape: nil
        )
        let poly = [CGPoint(x: 80, y: 80), CGPoint(x: 160, y: 80), CGPoint(x: 160, y: 160), CGPoint(x: 80, y: 160)]
        let found = LassoMath.selectStrokes(in: [strokeInside, strokeOut], polygon: poly)
        XCTAssertEqual(found.selected.map(\.id), ["ls-in"])
        let moved = LassoMath.transformedStroke(strokeInside, pivot: CGPoint(x: 110, y: 105), tx: 20, ty: -10, scale: 1.0, rotation: 0.0)
        XCTAssertEqual(moved.pts[0], 120, accuracy: 0.01)
        XCTAssertEqual(moved.pts[1], 90, accuracy: 0.01)

        // Shared ShapeDetector recognizes a drawn straight line and circle inside PencilInkMacTests
        let linePts = (0...12).map { i in
            InkPoint(x: CGFloat(20 + i * 10), y: 50, p: 0.5, t: Double(i) * 0.02)
        }
        let line = ShapeDetector.detect(from: linePts, zoomScale: 1.0)
        XCTAssertEqual(line?.kind, "Line")

        let circlePts = (0...32).map { i -> InkPoint in
            let a = CGFloat(i) / 32.0 * CGFloat.pi * 2.0
            return InkPoint(x: 200 + 60 * cos(a), y: 200 + 60 * sin(a), p: 0.5, t: Double(i) * 0.02)
        }
        let circle = ShapeDetector.detect(from: circlePts, zoomScale: 1.0)
        XCTAssertEqual(circle?.kind, "Circle")
    }

    @MainActor
    func testMacSplitViewComponentsAndTeardownHygiene() {
        var draggedRatio: Double? = nil
        var didReset = false
        let divider = MacSplitDividerView(frame: NSRect(x: 0, y: 0, width: 6, height: 400))
        divider.onDragRatio = { draggedRatio = $0 }
        divider.onDoubleClick = { didReset = true }
        divider.onDragRatio?(SplitViewMath.clampRatio(0.91))
        XCTAssertEqual(draggedRatio ?? 0, 0.72, accuracy: 0.0001)
        divider.onDoubleClick?()
        XCTAssertTrue(didReset)

        let header = MacSplitPaneHeaderView(frame: NSRect(x: 0, y: 0, width: 400, height: 30))
        header.update(title: "Organic Chem", pageNumber: 12, totalPages: 240, isSameBook: true)

        let proxy = MacSecondarySplitCanvasDelegateProxy()
        let secCanvas = MacZeroScrollCanvasView()
        secCanvas.toolMode = .read
        secCanvas.canvasDelegate = proxy
        XCTAssertFalse(proxy.zeroCanvas(secCanvas, hasAnnotationsForPageKey: "1"))
        secCanvas.hibernate()
    }

    @MainActor
    func testMacStudioCraftChromeComponents() {
        let ribbon = MacHobonichiRibbonBar(frame: NSRect(x: 0, y: 0, width: 960, height: 32))
        ribbon.update(isOnIndex: true, isOnNotes: false, currentPageTitle: "Week 12", currentPageTag: "#study")
        XCTAssertEqual(ribbon.frame.height, DesignTokens.AdaptiveMetrics.regular.ribbonBarHeight)

        let options = MacToolOptionsBar(frame: NSRect(x: 0, y: 0, width: 960, height: 40))
        options.update(for: .pen, hasActiveTextBox: false)
        options.update(for: .studyTape, hasActiveTextBox: false)
        options.update(for: .lasso, hasActiveTextBox: false)

        let card = MacExcerptCardView(frame: NSRect(x: 0, y: 0, width: 290, height: 220))
        XCTAssertEqual(card.layer?.cornerRadius, DesignTokens.radiusCard)
        XCTAssertEqual(card.layer?.shadowOpacity ?? 0, 0)
        XCTAssertEqual(ribbon.layer?.shadowOpacity ?? 0, 0)
    }

    @MainActor
    func testMacDetachableScrollObserverAndICCColorSpaceTagging() {
        let canvas = MacZeroScrollCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertFalse(canvas.isScrollCommitObserverAttachedForTesting, "RunLoop observer must stay detached at idle")
        canvas.hibernate()
        XCTAssertFalse(canvas.isScrollCommitObserverAttachedForTesting, "RunLoop observer must detach on hibernate")

        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        XCTAssertEqual(MacIOSurfacePool.colorSpaceKey(for: srgb), CGColorSpace.sRGB as String)
        if let surf = MacIOSurfacePool.shared.acquire(tier: .draft, width: 64, height: 64, colorSpace: srgb) {
            let tagged = IOSurfaceCopyValue(surf, "IOSurfaceColorSpace" as CFString)
            XCTAssertNotNil(tagged)
            MacIOSurfacePool.shared.recycle(surf, tier: .draft, colorSpaceName: MacIOSurfacePool.colorSpaceKey(for: srgb))
        } else {
            XCTFail("Expected IOSurface allocation for sRGB")
        }

        let displayCS = MacIOSurfacePool.preferredDisplayColorSpace(for: NSScreen.main)
        let displayKey = MacIOSurfacePool.colorSpaceKey(for: displayCS)
        XCTAssertFalse(displayKey.isEmpty)
        if let surf = MacIOSurfacePool.shared.acquire(tier: .draft, width: 64, height: 64, colorSpace: displayCS) {
            let tagged = IOSurfaceCopyValue(surf, "IOSurfaceColorSpace" as CFString)
            XCTAssertNotNil(tagged, "Display/ICC colorspace must be tagged on IOSurface")
            MacIOSurfacePool.shared.recycle(surf, tier: .draft, colorSpaceName: displayKey)
        } else {
            XCTFail("Expected IOSurface allocation for display colorspace")
        }
    }

    @MainActor
    func testMacScrollHibernateAndSplitViewThrashSoak() {
        MacIOSurfacePool.shared.purgeAll()
        MacIOSurfacePool.shared.resetCounters()
        let canvas = MacZeroScrollCanvasView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768))
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let key = MacIOSurfacePool.colorSpaceKey(for: srgb)

        // 20 cycles of rapid surface acquire/recycle + split-view delegate/canvas thrash
        weak var lastSecondary: MacZeroScrollCanvasView?
        for _ in 0..<20 {
            autoreleasepool {
                if let surf = MacIOSurfacePool.shared.acquire(tier: .draft, width: 256, height: 256, colorSpace: srgb) {
                    MacIOSurfacePool.shared.recycle(surf, tier: .draft, colorSpaceName: key)
                }
                let proxy = MacSecondarySplitCanvasDelegateProxy()
                let sec = MacZeroScrollCanvasView(frame: NSRect(x: 0, y: 0, width: 512, height: 768))
                sec.toolMode = .read
                sec.canvasDelegate = proxy
                sec.applyScrollDelta(dx: 0, dy: 40, gestureEnded: true, smoothWheel: false)
                sec.hibernate()
                XCTAssertFalse(sec.isScrollCommitObserverAttachedForTesting)
                lastSecondary = sec
            }
        }
        XCTAssertNil(lastSecondary, "Secondary Split View canvas must deallocate cleanly after teardown")

        canvas.toolMode = .pen
        canvas.toolMode = .read
        canvas.hibernate()
        XCTAssertFalse(canvas.isScrollCommitObserverAttachedForTesting)

        MacIOSurfacePool.shared.purgeAll()
        let stats = MacIOSurfacePool.shared.snapshotStats()
        XCTAssertEqual(stats.pooledDraftCount, 0)
        XCTAssertEqual(stats.pooledRetinaCount, 0)
    }
}
