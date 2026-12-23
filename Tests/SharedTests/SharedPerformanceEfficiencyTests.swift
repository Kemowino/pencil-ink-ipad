import XCTest
import CoreGraphics
import Compression
import IOSurface

#if os(iOS)
@testable import PencilInkNative
#elseif os(macOS)
@testable import PencilInkNative
#endif

/// Cross-platform XCTest + XCTMetric performance & efficiency suite testing EVERY shared hot path:
/// 2,500-page layout, 240Hz One-Euro ink, eraser hit/cut, WireCodec delta+gzip, CRDT convergence,
/// PowerGovernor thermal/LPM matrix, bounded caches, zero-copy IOSurface PDF rendering, & LZ4 inflate.
final class SharedPerformanceEfficiencyTests: XCTestCase {

    func testAllEngineEfficiencyGatesPass() {
        let results = PerformanceBenchmarkSuite.runAll()
        XCTAssertEqual(results.count, 9, "Expected all 9 engine efficiency benchmarks to execute")
        for r in results {
            XCTAssertTrue(r.passed, "Efficiency gate failed for \(r.name): \(r.details) [\(r.elapsedMs) ms, gate: \(r.gateDescription)]")
        }
    }

    func test2500PageLayoutAndBinarySearchPerformance() {
        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            let res = PerformanceBenchmarkSuite.benchmark2500PageLayoutAndBinarySearch()
            XCTAssertTrue(res.passed, res.details)
        }
    }

    func test240HzInkAndOneEuroPerformance() {
        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            let res = PerformanceBenchmarkSuite.benchmark240HzInkPipeline()
            XCTAssertTrue(res.passed, res.details)
        }
    }

    func testEraserHitAndPixelCutPerformance() {
        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            let res = PerformanceBenchmarkSuite.benchmarkEraserHitAndPixelCut()
            XCTAssertTrue(res.passed, res.details)
        }
    }

    func testWireCodecLosslessAndCompressionRatio() throws {
        let strokes = PerformanceBenchmarkSuite.makeSyntheticStrokes(count: 400, pointsPerStroke: 50)
        let rawSize = try JSONEncoder().encode(strokes).count
        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            guard let shard = try? WireCodec.encodePageShard(key: "7", strokes: strokes),
                  let decoded = WireCodec.decodePageShard(shard) else {
                XCTFail("WireCodec round-trip failed")
                return
            }
            XCTAssertEqual(decoded.key, "7")
            XCTAssertEqual(decoded.strokes.count, strokes.count)
            XCTAssertLessThan(Double(shard.count) / Double(max(1, rawSize)), 0.40, "Expected >60% gzip+delta compression")
        }
    }

    func testCRDTIdempotenceAndTombstoneSafety() throws {
        let res = PerformanceBenchmarkSuite.benchmarkCRDTMergeAndTextCache()
        XCTAssertTrue(res.passed, res.details)
    }

    func testPowerGovernorMonotonicShedding() {
        let res = PerformanceBenchmarkSuite.benchmarkPowerGovernorMatrix()
        XCTAssertTrue(res.passed, res.details)
    }

    func testSyntheticPDFToZeroCopyIOSurfaceAndLZ4Performance() {
        let metrics: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            let pdfRes = PerformanceBenchmarkSuite.benchmarkSyntheticPDFToIOSurface()
            XCTAssertTrue(pdfRes.passed, pdfRes.details)
            let lz4Res = PerformanceBenchmarkSuite.benchmarkLZ4SurfaceRoundTrip()
            XCTAssertTrue(lz4Res.passed, lz4Res.details)
        }
    }

    func testInkDocumentAtomicSaveStorageMetric() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("PencilInkPerfTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = tmpDir.appendingPathComponent("Sample.pdf")
        var doc = InkDocument.empty(name: "Sample.pdf")
        doc.pages["1"] = PerformanceBenchmarkSuite.makeSyntheticStrokes(count: 250, pointsPerStroke: 30)

        let metrics: [XCTMetric] = [XCTClockMetric(), XCTStorageMetric()]
        let opts = XCTMeasureOptions()
        opts.iterationCount = 5
        measure(metrics: metrics, options: opts) {
            try? doc.save(for: pdfURL)
            let reloaded = InkDocument.load(for: pdfURL)
            XCTAssertEqual(reloaded.pages["1"]?.count, 250)
        }
    }

    func testPersistedVaultIndexAndTargetedDeltaRouting() throws {
        let index = PersistedVaultIndex(
            v: 1,
            driveFolder: "Obsidian Vault",
            rootFolderID: "root-1",
            trashFolderID: "trash-1",
            knownRemotePDFPathsLower: ["anatomy/ch1.pdf", "cardiology/ecg.pdf"],
            inkFolderIDToPDFPath: [
                "ink-ch1": "Anatomy/Ch1.pdf",
                "ink-ecg": "Cardiology/ECG.pdf"
            ],
            vaultFolderIDToPath: [
                "root-1": "",
                "dir-anat": "Anatomy",
                "dir-card": "Cardiology"
            ],
            pendingRemoteInkPathsLower: [],
            pendingOfflineInkPathsLower: [],
            needsStructureScan: false,
            remoteStripPrefix: "",
            localExtraPrefix: "",
            lastFullScanAtMs: 1_730_000_000_000
        )

        // 1. Codable round-trip
        let data = try JSONEncoder().encode(index)
        let decoded = try JSONDecoder().decode(PersistedVaultIndex.self, from: data)
        XCTAssertEqual(decoded, index)

        let localSet: Set<String> = ["anatomy/ch1.pdf", "cardiology/ecg.pdf"]

        // 2. Zero changes -> 0 full scans, 0 targeted books
        let emptyDelta = DriveChangeDelta(
            hasRelevantChanges: false,
            hasVaultStructureChanges: false,
            changedFileIDs: [],
            changedParentIDs: [],
            changedInkParentIDs: [],
            changedStructureFiles: [],
            removedFileIDs: [],
            hitPageCap: false,
            newStartPageToken: "tok-2"
        )
        let pEmpty = DriveSyncManager.planTargetedVaultSync(index: decoded, delta: emptyDelta, localPDFPathsLower: localSet, syncPDFs: true)
        XCTAssertFalse(pEmpty.needsFullVaultScan)
        XCTAssertTrue(pEmpty.targetedBookPathsLower.isEmpty)

        // 3. Unrelated Google Drive file outside vault -> ignored completely!
        let unrelatedFile = DriveFileMeta(
            id: "random-pdf-99",
            name: "TaxReturn.pdf",
            mimeType: "application/pdf",
            md5Checksum: nil,
            modifiedTime: nil,
            size: "1234",
            parents: ["outside-folder-999"],
            trashed: false,
            appProperties: nil
        )
        let outsideDelta = DriveChangeDelta(
            hasRelevantChanges: true,
            hasVaultStructureChanges: true,
            changedFileIDs: ["random-pdf-99"],
            changedParentIDs: ["outside-folder-999"],
            changedInkParentIDs: [],
            changedStructureFiles: [unrelatedFile],
            removedFileIDs: [],
            hitPageCap: false,
            newStartPageToken: "tok-3"
        )
        let pOutside = DriveSyncManager.planTargetedVaultSync(index: decoded, delta: outsideDelta, localPDFPathsLower: localSet, syncPDFs: true)
        XCTAssertFalse(pOutside.needsFullVaultScan, "Unrelated Drive PDF outside vault must NOT trigger a vault scan")
        XCTAssertTrue(pOutside.targetedBookPathsLower.isEmpty)

        // 4. Single book shard edited on another device -> targets ONLY that 1 book, 0 tree scans!
        let singleBookDelta = DriveChangeDelta(
            hasRelevantChanges: true,
            hasVaultStructureChanges: false,
            changedFileIDs: ["shard-123"],
            changedParentIDs: ["ink-ecg"],
            changedInkParentIDs: ["ink-ecg"],
            changedStructureFiles: [],
            removedFileIDs: [],
            hitPageCap: false,
            newStartPageToken: "tok-4"
        )
        let pSingle = DriveSyncManager.planTargetedVaultSync(index: decoded, delta: singleBookDelta, localPDFPathsLower: localSet, syncPDFs: true)
        XCTAssertFalse(pSingle.needsFullVaultScan)
        XCTAssertEqual(pSingle.targetedBookPathsLower, ["cardiology/ecg.pdf"])

        // 5. Brand-new `.ink.d` folder created inside known vault subfolder -> auto-mapped without full scan!
        let newInkFolder = DriveFileMeta(
            id: "ink-new-9",
            name: "Ch2.pdf.ink.d",
            mimeType: GoogleDriveClient.folderMime,
            md5Checksum: nil,
            modifiedTime: nil,
            size: nil,
            parents: ["dir-anat"],
            trashed: false,
            appProperties: nil
        )
        let newInkDelta = DriveChangeDelta(
            hasRelevantChanges: true,
            hasVaultStructureChanges: true,
            changedFileIDs: ["ink-new-9"],
            changedParentIDs: ["dir-anat"],
            changedInkParentIDs: [],
            changedStructureFiles: [newInkFolder],
            removedFileIDs: [],
            hitPageCap: false,
            newStartPageToken: "tok-5"
        )
        let pNewInk = DriveSyncManager.planTargetedVaultSync(index: decoded, delta: newInkDelta, localPDFPathsLower: localSet, syncPDFs: true)
        XCTAssertFalse(pNewInk.needsFullVaultScan)
        XCTAssertEqual(pNewInk.newlyDiscoveredInkFolders["ink-new-9"], "Anatomy/Ch2.pdf")
        XCTAssertTrue(pNewInk.targetedBookPathsLower.contains("anatomy/ch2.pdf"))

        // 6. New PDF added inside vault -> triggers full vault structure reconcile!
        let newVaultPDF = DriveFileMeta(
            id: "pdf-new-7",
            name: "Pharm.pdf",
            mimeType: "application/pdf",
            md5Checksum: nil,
            modifiedTime: nil,
            size: "9000",
            parents: ["dir-card"],
            trashed: false,
            appProperties: nil
        )
        let structDelta = DriveChangeDelta(
            hasRelevantChanges: true,
            hasVaultStructureChanges: true,
            changedFileIDs: ["pdf-new-7"],
            changedParentIDs: ["dir-card"],
            changedInkParentIDs: [],
            changedStructureFiles: [newVaultPDF],
            removedFileIDs: [],
            hitPageCap: false,
            newStartPageToken: "tok-6"
        )
        let pStruct = DriveSyncManager.planTargetedVaultSync(index: decoded, delta: structDelta, localPDFPathsLower: localSet, syncPDFs: true)
        XCTAssertTrue(pStruct.needsFullVaultScan)
    }

    func testScrollChromeHysteresisBehavior() {
        var h = ScrollChromeHysteresis(hideThreshold: 44, showThreshold: 26, topRevealZone: 28, bottomBounceGuard: 12)
        let minY: CGFloat = -90
        let maxY: CGFloat = 2400

        // Anchor at top of page 1 -> never hides
        XCTAssertFalse(h.update(offsetY: minY, minY: minY, maxY: maxY, enabled: true))
        XCTAssertFalse(h.isHidden)

        // Small downward scroll inside & just past topRevealZone (-62) but below hideThreshold (44) -> stays visible
        XCTAssertFalse(h.update(offsetY: -62, minY: minY, maxY: maxY, enabled: true))
        XCTAssertFalse(h.update(offsetY: -42, minY: minY, maxY: maxY, enabled: true)) // +20pt < 44
        XCTAssertFalse(h.update(offsetY: -28, minY: minY, maxY: maxY, enabled: true)) // +34pt < 44
        XCTAssertFalse(h.isHidden)

        // Scroll forward past hideThreshold (+44pt total) -> transitions to hidden ONCE
        XCTAssertTrue(h.update(offsetY: 0, minY: minY, maxY: maxY, enabled: true)) // +62pt >= 44
        XCTAssertTrue(h.isHidden)
        // Continued downward scroll emits ZERO extra state transitions!
        XCTAssertFalse(h.update(offsetY: 200, minY: minY, maxY: maxY, enabled: true))
        XCTAssertFalse(h.update(offsetY: 600, minY: minY, maxY: maxY, enabled: true))

        // Tiny upward jitter (< 26pt) -> stays hidden (no flicker)
        XCTAssertFalse(h.update(offsetY: 585, minY: minY, maxY: maxY, enabled: true))
        XCTAssertTrue(h.isHidden)

        // Intentional swipe up (> 26pt) -> reveals immediately!
        XCTAssertTrue(h.update(offsetY: 550, minY: minY, maxY: maxY, enabled: true))
        XCTAssertFalse(h.isHidden)

        // Hide again, then verify bottom rubber-band bounce does NOT accidentally reveal chrome
        XCTAssertTrue(h.update(offsetY: 610, minY: minY, maxY: maxY, enabled: true))
        XCTAssertTrue(h.isHidden)
        XCTAssertFalse(h.update(offsetY: 2395, minY: minY, maxY: maxY, enabled: true))
        XCTAssertFalse(h.update(offsetY: 2390, minY: minY, maxY: maxY, enabled: true))
        XCTAssertTrue(h.isHidden, "Bottom overscroll bounce must not flicker chrome open")

        // Reaching Page 1 top reveal zone ALWAYS restores chrome
        XCTAssertTrue(h.update(offsetY: minY + 10, minY: minY, maxY: maxY, enabled: true))
        XCTAssertFalse(h.isHidden)

        // Re-anchor mid-document, hide past threshold, then verify disabling (e.g. Hand -> Pen) immediately restores chrome
        _ = h.reset(currentY: 400, hidden: false)
        XCTAssertFalse(h.update(offsetY: 420, minY: minY, maxY: maxY, enabled: true)) // +20pt < 44
        XCTAssertTrue(h.update(offsetY: 460, minY: minY, maxY: maxY, enabled: true))  // +60pt >= 44
        XCTAssertTrue(h.isHidden)
        XCTAssertTrue(h.update(offsetY: 460, minY: minY, maxY: maxY, enabled: false))
        XCTAssertFalse(h.isHidden)
    }

    func testCornerPreservingOneEuroAndIncrementalChunkContinuity() {
        // 1. Sharp 90-degree "V" corner (e.g. letter M / W / V) with 240 Hz sampling
        let smoother = OneEuroSmoother(scale: 2.0, level: 3)
        var rawV: [InkPoint] = []
        let apex = CGPoint(x: 100, y: 160)
        for i in 0...20 {
            let frac = CGFloat(i) / 20.0
            rawV.append(InkPoint(x: 60 + 40 * frac, y: 80 + 80 * frac, p: 0.65, t: Double(i) / 240.0))
        }
        for i in 1...20 {
            let frac = CGFloat(i) / 20.0
            rawV.append(InkPoint(x: 100 + 40 * frac, y: 160 - 80 * frac, p: 0.65, t: Double(20 + i) / 240.0))
        }

        var filtered: [InkPoint] = []
        var sawSharpTurn = false
        for pt in rawV {
            filtered.append(smoother.filter(pt))
            if smoother.isTurningSharply { sawSharpTurn = true }
        }
        XCTAssertTrue(sawSharpTurn, "OneEuroSmoother must detect acute >70deg corner turns")

        // Filtered stroke must stay close to physical apex (no sluggish corner rounding!)
        let minApexDist = filtered.map { hypot($0.x - apex.x, $0.y - apex.y) }.min() ?? 999
        XCTAssertLessThan(minApexDist, 4.0, "Corner-aware One-Euro must track sharp apex closely")

        // Post-stroke RDP simplification must pin & keep the sharp corner vertex!
        let polished = StrokeGeometry.smoothCommittedPoints(filtered, isVariableWidth: true)
        let polishedApexDist = polished.map { hypot($0.x - apex.x, $0.y - apex.y) }.min() ?? 999
        XCTAssertLessThan(polishedApexDist, 4.5, "Corner-pinning RDP must never simplify away a sharp vertex")

        // 2. O(1) Incremental 16-pt chunked uniform & variable-width ribbons over a 500-point stroke
        var longPts: [InkPoint] = []
        longPts.reserveCapacity(500)
        for i in 0..<500 {
            let di = Double(i)
            let t = di / 240.0
            let x = CGFloat(20.0 + di * 1.1)
            let y = CGFloat(140.0 + sin(di * 0.14) * 28.0)
            let p = CGFloat(0.30 + 0.55 * abs(sin(di * 0.08)))
            longPts.append(InkPoint(x: x, y: y, p: p, t: t))
        }

        let t0 = CFAbsoluteTimeGetCurrent()
        var chunkCount = 0
        var start = 0
        while start < longPts.count {
            let end = min(longPts.count, start + 16)
            let uChunk = StrokeGeometry.buildUniformChunk(points: longPts, startIndex: start, endIndex: end, strokeWidth: 2.4, straight: false)
            XCTAssertNotNil(uChunk)
            XCTAssertFalse(uChunk!.path.isEmpty)
            XCTAssertLessThan(uChunk!.frame.width, 60.0, "Each frozen uniform chunk must have tight local bounds")

            let rChunk = StrokeGeometry.buildVariableRibbonChunk(
                points: longPts,
                startIndex: start,
                endIndex: end,
                baseSize: 2.6,
                style: "fountain",
                applyEntryTaper: start == 0,
                applyExitTaper: end == longPts.count
            )
            XCTAssertNotNil(rChunk)
            XCTAssertFalse(rChunk!.path.isEmpty)
            XCTAssertLessThan(rChunk!.frame.width, 65.0, "Each frozen fountain ribbon chunk must have tight local bounds")

            chunkCount += 1
            start = end
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        XCTAssertEqual(chunkCount, 32)
        XCTAssertLessThan(elapsedMs, 100.0, "All 32 uniform + fountain chunks should build in just a few ms")
    }

    func testSerialSaveQueueAndDriveClientActorHygiene() async throws {
        // 1. Verify serial save queue persists sequential InkDocument snapshots in order with zero corruption.
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("PencilInkSerialSaveTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = tmpDir.appendingPathComponent("SerialBook.pdf")
        let saveQueue = DispatchQueue(label: "com.pencilink.test.serialsave", qos: .utility)
        let sampleStrokes = PerformanceBenchmarkSuite.makeSyntheticStrokes(count: 10, pointsPerStroke: 8)
        var writeErrors: [Error] = []
        let errLock = NSLock()

        for i in 1...10 {
            var doc = InkDocument.empty(name: "SerialBook.pdf")
            doc.pages["1"] = Array(sampleStrokes.prefix(i))
            let snapshot = doc
            saveQueue.async {
                do {
                    try snapshot.save(for: pdfURL)
                } catch {
                    errLock.lock()
                    writeErrors.append(error)
                    errLock.unlock()
                }
            }
        }
        saveQueue.sync {}
        XCTAssertTrue(writeErrors.isEmpty, "Serial InkDocument saves should succeed without errors: \(writeErrors)")

        let reloaded = InkDocument.load(for: pdfURL)
        XCTAssertEqual(reloaded.pages["1"]?.count, 10, "Serial save queue must preserve the final revision")

        // 2. Verify GoogleDriveClient actor initializes and preserves newer unexpired tokens with zero network calls.
        var initial = DriveConfig()
        initial.refreshToken = "refresh-1"
        initial.accessToken = "fresh-token"
        initial.expiresAt = Date().timeIntervalSince1970 * 1000.0 + 3_600_000
        let client = GoogleDriveClient(config: initial) { _ in }
        let totals = await client.getTransferTotals()
        XCTAssertEqual(totals.up, 0)
        XCTAssertEqual(totals.down, 0)

        var stale = initial
        stale.accessToken = "stale-token"
        stale.expiresAt = Date().timeIntervalSince1970 * 1000.0 - 60_000
        await client.updateConfig(stale)
        let merged = await client.config
        XCTAssertEqual(merged.accessToken, "fresh-token")
    }

    func testGoogleDriveClientMetaCacheCap() async {
        let client = GoogleDriveClient(config: DriveConfig()) { _ in }
        for i in 0..<2105 {
            let meta = DriveFileMeta(
                id: "id-\(i)",
                name: "File\(i).pdf",
                mimeType: "application/pdf",
                md5Checksum: nil,
                modifiedTime: nil,
                size: "123",
                parents: ["root"],
                trashed: false,
                appProperties: nil
            )
            await client.cacheMeta(meta)
        }
        let cache = await client.metaCache
        XCTAssertLessThanOrEqual(cache.count, 2000, "metaCache must stay bounded at <= 2000 entries")
        XCTAssertNotNil(cache["id-2104"], "Most recently cached metadata entry should remain warm")
    }
}
