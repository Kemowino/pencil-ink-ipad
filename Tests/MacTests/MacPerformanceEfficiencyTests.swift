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
        XCTAssertEqual(MacToolMode.allCases.count, 6, "macOS toolbar must expose Read, Pen, Highlight, Eraser, Text, Study Tape")
        XCTAssertEqual(MacToolMode.read.rawValue, 0)
        XCTAssertEqual(MacToolMode.pen.rawValue, 1)
        XCTAssertEqual(MacToolMode.highlighter.rawValue, 2)
        XCTAssertEqual(MacToolMode.eraser.rawValue, 3)
        XCTAssertEqual(MacToolMode.textBox.rawValue, 4)
        XCTAssertEqual(MacToolMode.studyTape.rawValue, 5)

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
}
