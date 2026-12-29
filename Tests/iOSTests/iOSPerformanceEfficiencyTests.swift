import XCTest
import UIKit
import CoreGraphics
import IOSurface
@testable import PencilInkNative

/// iPadOS / iOS-specific XCTest + XCTMetric performance & efficiency suite:
/// Tests PageRasterCache kernel-purgeable FIFO IOSurface pool, Tier-1 RAM & Tier-2 SSD zero-copy slice inflate,
/// PageCanvasView.renderSlotSurface & viewport-clipped renderCropSurface, ShapeDetector, and LassoEngine.
final class iOSPerformanceEfficiencyTests: XCTestCase {

    override func tearDown() {
        PageRasterCache.shared.removeAllRAM()
        super.tearDown()
    }

    func testIOSurfaceFIFOPoolReuseAndVolatilePurge() {
        PageRasterCache.shared.removeAllRAM()
        PageRasterCache.shared.resetTelemetryCounters()

        var batch: [IOSurfaceRef] = []
        for _ in 0..<4 {
            if let s = PageRasterCache.shared.acquireSurface(width: 640, height: 896) {
                XCTAssertEqual(IOSurfaceGetBytesPerRow(s) % 64, 0, "IOSurface row stride must be 64-byte aligned")
                batch.append(s)
            }
        }
        XCTAssertEqual(batch.count, 4)
        for s in batch { PageRasterCache.shared.recycleSurface(s) }
        batch.removeAll()

        // Wait past 150ms WindowServer anti-ghosting cool-down
        Thread.sleep(forTimeInterval: 0.18)

        for _ in 0..<12 {
            guard let s = PageRasterCache.shared.acquireSurface(width: 640, height: 896) else {
                XCTFail("Pool acquire failed")
                return
            }
            PageRasterCache.shared.recycleSurface(s)
            Thread.sleep(forTimeInterval: 0.045)
        }

        let stats = PageRasterCache.shared.snapshotTelemetry()
        XCTAssertGreaterThanOrEqual(stats.poolHitRatePercent, 70.0, "Expected high FIFO IOSurface reuse rate")
        PageRasterCache.shared.markIdleSurfacesVolatile()
        PageRasterCache.shared.purgeSurfacePool()
        XCTAssertEqual(PageRasterCache.shared.snapshotTelemetry().pooledSurfaceCount, 0)
    }

    func testTwoTierLZ4RAMAndSSDCacheInflatePerformance() {
        let key = "xctest-lz4-\(UUID().uuidString)"
        guard let surf = PageRasterCache.shared.acquireSurface(width: 768, height: 1024) else {
            XCTFail("Could not allocate IOSurface")
            return
        }
        if IOSurfaceLock(surf, [], nil) == KERN_SUCCESS {
            let bpr = IOSurfaceGetBytesPerRow(surf)
            memset(IOSurfaceGetBaseAddress(surf), 0xF0, bpr * 1024)
            IOSurfaceUnlock(surf, [], nil)
        }
        PageRasterCache.shared.store(surface: surf, zoomScale: 1.0, key: key)
        PageRasterCache.shared.recycleSurface(surf)
        PageRasterCache.shared.waitForPendingDiskWritesForTesting()
        XCTAssertGreaterThan(
            PageRasterCache.shared.diskCacheBytesSync(),
            0,
            "Expected PageRasterCache Tier-2 SSD cache directory to contain written .plz4 file"
        )

        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            if let hit = PageRasterCache.shared.inflateFromRAM(key: key) {
                PageRasterCache.shared.recycleSurface(hit.surface)
            } else {
                XCTFail("Expected Tier-1 RAM LZ4 hit")
            }
        }

        // Verify Tier-2 SSD zero-copy slice hit after RAM eviction
        PageRasterCache.shared.removeAllRAM()
        PageRasterCache.shared.waitForPendingDiskWritesForTesting()
        let diskHit = PageRasterCache.shared.lookupAndInflate(key: key)
        XCTAssertNotNil(diskHit, "Expected Tier-2 SSD LZ4 cache hit")
        if let s = diskHit?.surface { PageRasterCache.shared.recycleSurface(s) }
    }

    func testPageCanvasRenderSlotAndZoomCropPerformance() {
        let pageSize = CGSize(width: 595, height: 842)
        let pdfData = PlatformGraphics.makePDFData(pageSizes: [pageSize]) { _, ctx, rect in
            PaperTemplate.grid.draw(in: ctx, size: rect.size)
            ctx.setFillColor(red: 0.1, green: 0.3, blue: 0.7, alpha: 1.0)
            ctx.fill(CGRect(x: 80, y: 120, width: 420, height: 22))
        }
        guard let provider = CGDataProvider(data: pdfData as CFData),
              let cgDoc = CGPDFDocument(provider) else {
            XCTFail("Synthetic CGPDFDocument failed")
            return
        }
        let slot = PageSlot(index: 0, key: "1", pdfN: 1, srcN: nil, blank: nil, size: pageSize)

        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            if let baseSurf = PageCanvasView.renderSlotSurface(
                slot: slot,
                cgPDFDoc: cgDoc,
                zoomScale: 1.0,
                maxPixels: 1_200_000,
                readingMode: .original,
                displayScale: 1.5,
                interpolation: .none
            ) {
                PageRasterCache.shared.recycleSurface(baseSurf)
            } else {
                XCTFail("renderSlotSurface failed")
            }

            if let cropSurf = PageCanvasView.renderCropSurface(
                slot: slot,
                cropRect: CGRect(x: 60, y: 80, width: 260, height: 320),
                cgPDFDoc: cgDoc,
                zoomScale: 2.5,
                maxPixels: 1_400_000,
                readingMode: .original,
                displayScale: 2.0
            ) {
                PageRasterCache.shared.recycleSurface(cropSurf)
            } else {
                XCTFail("renderCropSurface failed")
            }
        }
    }

    func testShapeDetectorAndLassoSelectionPerformance() {
        // Circle gesture points
        var circlePts: [InkPoint] = []
        for i in 0...72 {
            let ang = Double(i) * (2.0 * .pi / 72.0)
            circlePts.append(InkPoint(x: CGFloat(200 + cos(ang) * 60), y: CGFloat(200 + sin(ang) * 60), p: 0.5, t: Double(i) / 120.0))
        }
        let detected = ShapeDetector.detect(from: circlePts, zoomScale: 1.0)
        XCTAssertNotNil(detected, "ShapeDetector should snap clean circle")

        let strokes = PerformanceBenchmarkSuite.makeSyntheticStrokes(count: 350, pointsPerStroke: 28)
        let poly = [CGPoint(x: 20, y: 20), CGPoint(x: 340, y: 20), CGPoint(x: 340, y: 420), CGPoint(x: 20, y: 420)]
        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            let res = LassoMath.selectStrokes(in: strokes, polygon: poly)
            XCTAssertGreaterThan(res.selected.count, 0)
        }
    }

    func testDarwinDiagnosticsCollectorSnapshot() {
        let s1 = IOSDiagnosticsCollector.captureSnapshot()
        XCTAssertGreaterThan(s1.footprintMB, 1.0)
        XCTAssertGreaterThan(s1.threadCount, 0)
        Thread.sleep(forTimeInterval: 0.1)
        let s2 = IOSDiagnosticsCollector.captureSnapshot()
        let m = IOSDiagnosticsCollector.computeInterval(from: s1, to: s2, frameDurationsMs: [8.3, 8.4, 8.3, 8.5])
        XCTAssertGreaterThan(m.fps, 60.0)
        XCTAssertEqual(m.hitches, 0)
    }

    @MainActor
    func testTabManagerSplitViewLifecycle() {
        let mgr = TabManager()
        let tmp = FileManager.default.temporaryDirectory
        let urlA = tmp.appendingPathComponent("split-test-a-\(UUID().uuidString).pdf")
        let urlB = tmp.appendingPathComponent("split-test-b-\(UUID().uuidString).pdf")
        let urlC = tmp.appendingPathComponent("split-test-c-\(UUID().uuidString).pdf")

        mgr.openDocument(url: urlA, relativePath: "A.pdf", title: "A")
        let idA = mgr.activeTabID!
        XCTAssertFalse(mgr.isSplitViewOpen)

        // Never allow splitSecondaryTabID == activeTabID
        mgr.openInSplitView(tabID: idA)
        XCTAssertNil(mgr.splitSecondaryTabID)

        // Open B in Split View alongside A
        mgr.openDocumentInSplitView(url: urlB, relativePath: "B.pdf", title: "B")
        let idB = mgr.splitSecondaryTabID!
        XCTAssertNotEqual(idA, idB)
        XCTAssertTrue(mgr.isSplitViewOpen)

        // Ratio clamp + reset
        mgr.setSplitRatio(0.90)
        XCTAssertEqual(mgr.splitRatio, 0.72, accuracy: 0.001)
        mgr.resetSplitRatio()
        XCTAssertEqual(mgr.splitRatio, 0.50, accuracy: 0.001)

        // Swap panes
        mgr.swapSplitPanes()
        XCTAssertEqual(mgr.activeTabID, idB)
        XCTAssertEqual(mgr.splitSecondaryTabID, idA)

        // Going to Library keeps both tabs intact while hiding activeTabID
        mgr.showLibrary()
        XCTAssertNil(mgr.activeTabID)
        XCTAssertEqual(mgr.tabs.count, 2)

        // Returning to primary restores split cleanly
        mgr.selectTab(idB)
        XCTAssertTrue(mgr.isSplitViewOpen)

        // Selecting the secondary tab swaps cleanly
        mgr.selectTab(idA)
        XCTAssertEqual(mgr.activeTabID, idA)
        XCTAssertEqual(mgr.splitSecondaryTabID, idB)

        // Closing secondary keeps primary active and exits split cleanly
        mgr.closeTab(idB)
        XCTAssertFalse(mgr.isSplitViewOpen)
        XCTAssertEqual(mgr.activeTabID, idA)

        // Re-open C in split, then closing primary promotes C cleanly
        mgr.openDocumentInSplitView(url: urlC, relativePath: "C.pdf", title: "C")
        let idC = mgr.splitSecondaryTabID!
        mgr.closeTab(idA)
        XCTAssertFalse(mgr.isSplitViewOpen)
        XCTAssertEqual(mgr.activeTabID, idC)

        mgr.closeAllTabs()
        XCTAssertNil(mgr.activeTabID)
        XCTAssertNil(mgr.splitSecondaryTabID)
    }

    func testNativeDisplayColorSpaceAndZeroDecodeSSDWarm() {
        let cs = PageRasterCache.nativeDisplayColorSpace
        XCTAssertEqual(cs.model, .rgb)
        if let surf = PageRasterCache.shared.acquireSurface(width: 64, height: 64) {
            let tagged = IOSurfaceCopyValue(surf, "IOSurfaceColorSpace" as CFString)
            XCTAssertNotNil(tagged, "iOS IOSurface must be tagged with native display colorspace")
            PageRasterCache.shared.recycleSurface(surf)
        } else {
            XCTFail("Expected iOS IOSurface allocation")
        }
        // Zero-decode warm on missing SSD key must safely no-op
        PageRasterCache.shared.warmFromSSDIntoRAMIfPresent(key: "nonexistent-ssd-warm-key-\(UUID().uuidString)")
    }

    @MainActor
    func testIOSTabSplitThrashAndLeakSoak() {
        let mgr = TabManager()
        let tmp = FileManager.default.temporaryDirectory
        for i in 0..<20 {
            let a = tmp.appendingPathComponent("soak-a-\(i)-\(UUID().uuidString).pdf")
            let b = tmp.appendingPathComponent("soak-b-\(i)-\(UUID().uuidString).pdf")
            mgr.openDocument(url: a, relativePath: "A\(i).pdf", title: "A\(i)")
            mgr.openDocumentInSplitView(url: b, relativePath: "B\(i).pdf", title: "B\(i)")
            XCTAssertTrue(mgr.isSplitViewOpen)
            mgr.swapSplitPanes()
            mgr.setSplitRatio(i % 2 == 0 ? 0.25 : 0.85)
            XCTAssertGreaterThanOrEqual(mgr.splitRatio, 0.28)
            XCTAssertLessThanOrEqual(mgr.splitRatio, 0.72)
            mgr.closeSplitView()
            XCTAssertFalse(mgr.isSplitViewOpen)
            mgr.closeAllTabs()
        }
        XCTAssertEqual(mgr.tabs.count, 0)
        XCTAssertNil(mgr.activeTabID)
        XCTAssertNil(mgr.splitSecondaryTabID)

        // Surface pool acquire/store/evict/purge cycle leaves 0 pooled surfaces after purge
        PageRasterCache.shared.purgeSurfacePool()
        for i in 0..<12 {
            if let surf = PageRasterCache.shared.acquireSurface(width: 128, height: 128) {
                PageRasterCache.shared.store(surface: surf, zoomScale: 1.0, key: "soak-iOS-\(i)")
                PageRasterCache.shared.recycleSurface(surf)
            }
        }
        PageRasterCache.shared.removeAllRAM()
        XCTAssertEqual(PageRasterCache.shared.snapshotTelemetry().pooledSurfaceCount, 0)

        // Weak-reference deallocation check for VaultManager helper & TabManager
        weak var weakMgr: TabManager?
        autoreleasepool {
            let tempMgr = TabManager()
            weakMgr = tempMgr
            tempMgr.closeAllTabs()
        }
        XCTAssertNil(weakMgr, "TabManager must not retain itself after closeAllTabs")
    }
}
