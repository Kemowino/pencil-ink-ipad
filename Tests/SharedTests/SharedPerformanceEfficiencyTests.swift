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
        #if targetEnvironment(simulator)
        XCTAssertLessThan(elapsedMs, 500.0, "All 32 uniform + fountain chunks should build quickly on Simulator")
        #else
        XCTAssertLessThan(elapsedMs, 100.0, "All 32 uniform + fountain chunks should build in just a few ms")
        #endif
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

    func testTemplateLineGridAndLineSnappedTextBox() throws {
        let a4 = CGSize(width: 595, height: 842)

        // 1. Ruled template: pitch 28, x=84, fills to pageW-36, zero drift over 20 lines
        let linedSlot = PageSlot(
            index: 0,
            key: "b:lined-1",
            pdfN: nil,
            srcN: nil,
            blank: BlankPage(id: "lined-1", anchor: 0, w: 595, h: 842, pattern: "lined"),
            size: a4
        )
        let linedBand = TemplateLineGrid.band(for: CGPoint(x: 120, y: 100), slot: linedSlot, isHobonichi: false)
        XCTAssertNotNil(linedBand)
        XCTAssertEqual(linedBand!.pitch, 28.0)
        XCTAssertEqual(linedBand!.x, 84.0)
        XCTAssertEqual(linedBand!.width, 595.0 - 36.0 - 84.0)
        XCTAssertEqual(TemplateLineGrid.ruleY(in: linedBand!, rowIndex: 19) - TemplateLineGrid.ruleY(in: linedBand!, rowIndex: 0), 19.0 * 28.0, accuracy: 0.001)
        let linedPlace = TemplateLineGrid.placement(for: CGPoint(x: 120, y: 68), slot: linedSlot, isHobonichi: false)
        XCTAssertEqual(linedPlace.lineHeight, 28.0)
        XCTAssertEqual(linedPlace.origin.x, 84.0)
        let draggedY = TemplateLineGrid.snappedDragY(rawY: linedPlace.origin.y + 58.0, referenceX: 120, slot: linedSlot, isHobonichi: false, lineHeight: 28.0)
        XCTAssertEqual(draggedY - linedPlace.origin.y, 56.0, accuracy: 0.01, "Drag snap must lock cleanly to 2x 28pt pitch")

        // 2. Cornell: cue column (<175), main notes (>=175), bottom summary (>pageH-140)
        let cornellSlot = PageSlot(
            index: 0,
            key: "b:cornell-1",
            pdfN: nil,
            srcN: nil,
            blank: BlankPage(id: "cornell-1", anchor: 0, w: 595, h: 842, pattern: "cornell"),
            size: a4
        )
        let cue = TemplateLineGrid.placement(for: CGPoint(x: 80, y: 150), slot: cornellSlot, isHobonichi: false)
        let main = TemplateLineGrid.placement(for: CGPoint(x: 240, y: 150), slot: cornellSlot, isHobonichi: false)
        let summary = TemplateLineGrid.placement(for: CGPoint(x: 240, y: 740), slot: cornellSlot, isHobonichi: false)
        XCTAssertEqual(cue.lineHeight, 26.0)
        XCTAssertEqual(main.lineHeight, 26.0)
        XCTAssertEqual(summary.lineHeight, 26.0)
        XCTAssertLessThan(cue.origin.x + CGFloat(cue.width), 175.0)
        XCTAssertGreaterThan(main.origin.x, 175.0)
        XCTAssertGreaterThan(summary.width, main.width)

        // 3. Grid & Dot: pitch 18, x=36, zero drift over 20 lines
        for pat in ["grid", "dot"] {
            let slot = PageSlot(
                index: 0,
                key: "b:\(pat)",
                pdfN: nil,
                srcN: nil,
                blank: BlankPage(id: pat, anchor: 0, w: 595, h: 842, pattern: pat),
                size: a4
            )
            let b = TemplateLineGrid.band(for: CGPoint(x: 100, y: 100), slot: slot, isHobonichi: false)
            XCTAssertNotNil(b)
            XCTAssertEqual(b!.pitch, 18.0)
            XCTAssertEqual(b!.x, 36.0)
            XCTAssertEqual(b!.width, 595.0 - 72.0)
            XCTAssertEqual(TemplateLineGrid.ruleY(in: b!, rowIndex: 19) - TemplateLineGrid.ruleY(in: b!, rowIndex: 0), 19.0 * 18.0, accuracy: 0.001)
        }

        // 4. Hobonichi week & notes spreads: pitch 21 (2x10.5), clears day column on left week page
        var weekBlank = BlankPage(id: "hw-1", anchor: 1, w: 1190, h: 842)
        weekBlank.kind = "hobo-week"
        let weekSlot = PageSlot(index: 0, key: "b:hw-1", pdfN: nil, srcN: nil, blank: weekBlank, size: HobonichiEngine.pageSize)
        let weekLeft = TemplateLineGrid.band(for: CGPoint(x: 200, y: 120), slot: weekSlot, isHobonichi: true)
        let weekRight = TemplateLineGrid.band(for: CGPoint(x: 800, y: 120), slot: weekSlot, isHobonichi: true)
        XCTAssertEqual(weekLeft?.pitch, 21.0)
        XCTAssertEqual(weekLeft?.x, 34.0 + 62.0)
        XCTAssertEqual(weekRight?.pitch, 21.0)
        XCTAssertEqual(weekRight?.x, 595.0 + 26.0)
        XCTAssertEqual(TemplateLineGrid.ruleY(in: weekLeft!, rowIndex: 19) - TemplateLineGrid.ruleY(in: weekLeft!, rowIndex: 0), 19.0 * 21.0, accuracy: 0.001)

        var notesBlank = BlankPage(id: "hn-1", anchor: 2, w: 1190, h: 842)
        notesBlank.kind = "hobo-notes"
        let notesSlot = PageSlot(index: 1, key: "b:hn-1", pdfN: nil, srcN: nil, blank: notesBlank, size: HobonichiEngine.pageSize)
        let notesLeft = TemplateLineGrid.band(for: CGPoint(x: 200, y: 120), slot: notesSlot, isHobonichi: true)
        XCTAssertEqual(notesLeft?.pitch, 21.0)
        XCTAssertEqual(notesLeft?.x, 34.0)

        // 5. Regular PDF & Blank pages remain free-flow (lineHeight == nil)
        let pdfSlot = PageSlot(index: 0, key: "1", pdfN: 1, srcN: nil, blank: nil, size: a4)
        let blankSlot = PageSlot(index: 0, key: "b:blank", pdfN: nil, srcN: nil, blank: BlankPage(id: "blank", anchor: 0, pattern: "blank"), size: a4)
        XCTAssertNil(TemplateLineGrid.placement(for: CGPoint(x: 100, y: 100), slot: pdfSlot, isHobonichi: false).lineHeight)
        XCTAssertNil(TemplateLineGrid.placement(for: CGPoint(x: 100, y: 100), slot: blankSlot, isHobonichi: false).lineHeight)

        // 6. InkTextBox JSON round-trip preserves lineHeight when set and omits when nil/<=0
        let enc = JSONEncoder()
        let dec = JSONDecoder()
        let snapped = InkTextBox(id: "tb1", t: 100, x: 84, y: 37.5, w: 475, text: "Line 1", fontSize: 15, fontName: "serif", bold: true, lineHeight: 28.0)
        let snappedData = try enc.encode(snapped)
        let snappedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: snappedData) as? [String: Any])
        XCTAssertEqual(snappedJSON["lineHeight"] as? Double, 28.0)
        let snappedBack = try dec.decode(InkTextBox.self, from: snappedData)
        XCTAssertEqual(snappedBack, snapped)

        let free = InkTextBox(id: "tb2", t: 101, x: 40, y: 40, w: 220, text: "Free", fontSize: 15, lineHeight: nil)
        let freeData = try enc.encode(free)
        let freeJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: freeData) as? [String: Any])
        XCTAssertNil(freeJSON["lineHeight"], "lineHeight must be omitted from JSON when nil for backwards compatibility")
        let zero = InkTextBox(id: "tb3", t: 102, x: 40, y: 40, w: 220, text: "Zero", fontSize: 15, lineHeight: 0)
        let zeroData = try enc.encode(zero)
        let zeroJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: zeroData) as? [String: Any])
        XCTAssertNil(zeroJSON["lineHeight"], "lineHeight must be omitted from JSON when <= 0")

        // 7. measuredRect() height growth matches lineHeight across multi-line strings
        let b1 = InkTextBox(x: 84, y: 37.5, w: 475, text: "Row 1", fontSize: 15, lineHeight: 28.0).measuredRect()
        let b5 = InkTextBox(x: 84, y: 37.5, w: 475, text: (1...5).map { "Row \($0)" }.joined(separator: "\n"), fontSize: 15, lineHeight: 28.0).measuredRect()
        let b10 = InkTextBox(x: 84, y: 37.5, w: 475, text: (1...10).map { "Row \($0)" }.joined(separator: "\n"), fontSize: 15, lineHeight: 28.0).measuredRect()
        XCTAssertEqual(b5.height - b1.height, 4.0 * 28.0, accuracy: 2.0)
        XCTAssertEqual(b10.height - b5.height, 5.0 * 28.0, accuracy: 2.0)
    }

    func testCommandPaletteEngineSearchAndRanking() {
        // 1. Page jump parsing (accept valid syntaxes, reject words / zero / negative)
        XCTAssertEqual(CommandPaletteEngine.parsePageJump(":42"), 42)
        XCTAssertEqual(CommandPaletteEngine.parsePageJump(": 7"), 7)
        XCTAssertEqual(CommandPaletteEngine.parsePageJump("p 12"), 12)
        XCTAssertEqual(CommandPaletteEngine.parsePageJump("p. 3"), 3)
        XCTAssertEqual(CommandPaletteEngine.parsePageJump("p5"), 5)
        XCTAssertEqual(CommandPaletteEngine.parsePageJump("page 9"), 9)
        XCTAssertNil(CommandPaletteEngine.parsePageJump("pharm"))
        XCTAssertNil(CommandPaletteEngine.parsePageJump("paper"))
        XCTAssertNil(CommandPaletteEngine.parsePageJump(":0"))
        XCTAssertNil(CommandPaletteEngine.parsePageJump(":-5"))
        XCTAssertNil(CommandPaletteEngine.parsePageJump(""))

        // 2. Build realistic candidate list: tab + actions + books
        var candidates: [CommandPaletteCandidate] = [
            CommandPaletteCandidate(
                id: "tab:physics",
                title: "Physics Notes",
                subtitle: "Active Tab",
                iconName: "doc.text",
                target: .openTab("physics"),
                category: .tab,
                keywords: "Science/Physics Notes.pdf",
                baseBoost: 20
            )
        ]
        candidates.append(contentsOf: CommandPaletteEngine.defaultActions(hasOpenDocument: true, isPadPlatform: false))
        candidates.append(contentsOf: [
            CommandPaletteCandidate(
                id: "book:alpha",
                title: "Alpha Handbook",
                subtitle: "Reference",
                iconName: "doc.richtext",
                target: .openBook(relativePath: "Reference/Alpha Handbook.pdf"),
                category: .book,
                keywords: "Reference/Alpha Handbook.pdf"
            ),
            CommandPaletteCandidate(
                id: "book:math",
                title: "Linear Algebra",
                subtitle: "School",
                iconName: "doc.richtext",
                target: .openBook(relativePath: "School/Linear Algebra.pdf"),
                category: .book,
                keywords: "School/Linear Algebra.pdf"
            ),
            CommandPaletteCandidate(
                id: "book:mid-alpha",
                title: "Guide to Alpha",
                subtitle: "Reference",
                iconName: "doc.richtext",
                target: .openBook(relativePath: "Reference/Guide to Alpha.pdf"),
                category: .book,
                keywords: "Reference/Guide to Alpha.pdf"
            )
        ])

        // 3. `:5` with maxPageCount 20 ranks Go to Page 5 strictly #1; `:999` clamps cleanly to 20
        let pageRes = CommandPaletteEngine.search(query: ":5", candidates: candidates, maxPageCount: 20)
        XCTAssertEqual(pageRes.first?.target, .goToPage(5))
        let clampedRes = CommandPaletteEngine.search(query: ":999", candidates: candidates, maxPageCount: 20)
        XCTAssertEqual(clampedRes.first?.target, .goToPage(20))
        // Without an open document, `:5` does not inject a Go to Page item
        let noDocRes = CommandPaletteEngine.search(query: ":5", candidates: candidates, maxPageCount: nil)
        XCTAssertFalse(noDocRes.contains(where: { if case .goToPage = $0.target { return true }; return false }))

        // 4. Empty query ordering: tabs -> actions -> books
        let emptyRes = CommandPaletteEngine.search(query: "", candidates: candidates, maxPageCount: 20, limit: 30)
        XCTAssertEqual(emptyRes.first?.category, .tab)
        let firstActionIdx = emptyRes.firstIndex(where: { $0.category == .action })!
        let firstBookIdx = emptyRes.firstIndex(where: { $0.category == .book })!
        XCTAssertLessThan(0, firstActionIdx)
        XCTAssertLessThan(firstActionIdx, firstBookIdx)

        // 5. Prefix beats substring / fuzzy match
        let alphaRes = CommandPaletteEngine.search(query: "alpha", candidates: candidates, maxPageCount: 20)
        XCTAssertEqual(alphaRes.first?.id, "book:alpha")

        // 6. Fuzzy subsequence matching finds "New Ruled Notebook" via "nrn" and "New Hobonichi Journal" via "nhj"
        let nrnRes = CommandPaletteEngine.search(query: "nrn", candidates: candidates, maxPageCount: 20)
        XCTAssertEqual(nrnRes.first?.target, .newRuledNotebook)
        let nhjRes = CommandPaletteEngine.search(query: "nhj", candidates: candidates, maxPageCount: 20)
        XCTAssertEqual(nhjRes.first?.target, .newHobonichiJournal)
    }

    func testHobonichiHitTestAndQuickCapture() {
        var doc = InkDocument.empty(name: "2026 Hobonichi Weeks.pdf")
        let cal = HobonichiEngine.calendar
        var dc = DateComponents(); dc.year = 2026; dc.month = 10; dc.day = 14
        let refDate = cal.date(from: dc)!

        let entries = HobonichiEngine.buildPlannerEntries(startDate: refDate, numWeeks: 2, existingBlanks: [:], startNotePages: 3)
        for b in entries { doc.blanks[b.id] = b }
        doc.layoutBlanks()
        let slots = doc.buildPageSlots(pdfPageSizes: [HobonichiEngine.pageSize, HobonichiEngine.pageSize])
        let indexSlot = slots[0]

        // 1. All 12 mini-month cards on Index hit-test cleanly to "2026-01" .. "2026-12"
        let padL: CGFloat = 36, padR: CGFloat = 28, topY: CGFloat = 58, botY: CGFloat = HobonichiEngine.pageHeight - 30
        let mid = HobonichiEngine.pageWidth * 0.5
        let cardW = (mid - padL - padR - 24) / 3.0
        let cardH = (botY - topY - 36) / 4.0
        for m in 0..<12 {
            let r = m / 3, c = m % 3
            let cx = padL + CGFloat(c) * (cardW + 12) + cardW * 0.5
            let cy = topY + CGFloat(r) * (cardH + 12) + cardH * 0.5
            let hit = HobonichiEngine.hitTestSpread(at: CGPoint(x: cx, y: cy), slot: indexSlot, doc: doc, allSlots: slots, isHobo: true)
            XCTAssertEqual(hit, .month(ym: String(format: "2026-%02d", m + 1)))
        }

        // 2. Populated Master Index row hit-tests to the exact bookmarked slot key
        let weekSlot = slots.first(where: { $0.blank?.kind == "hobo-week" })!
        DocumentNoteSearch.setPageTitleAndTag(title: "Midterm Week", tag: "#school", for: weekSlot, in: &doc, timestampMs: 1_700_000_000_001)
        doc.bookmarks[weekSlot.key] = PageMark(on: true, t: 1_700_000_000_002, title: "Midterm Week", tag: "#school")
        let rowHit = HobonichiEngine.hitTestSpread(at: CGPoint(x: mid + 80, y: topY + 21 + 10), slot: indexSlot, doc: doc, allSlots: slots, isHobo: true)
        XCTAssertEqual(rowHit, .slotKey(weekSlot.key))

        // 3. Week spread bottom-right mini-calendar: header -> .index, body -> .month(ym:)
        let calMinX = HobonichiEngine.pageWidth - 34 - 154
        let calMinY = (HobonichiEngine.pageHeight - 30) - 118
        XCTAssertEqual(
            HobonichiEngine.hitTestSpread(at: CGPoint(x: calMinX + 40, y: calMinY + 8), slot: weekSlot, doc: doc, allSlots: slots, isHobo: true),
            .index
        )
        XCTAssertEqual(
            HobonichiEngine.hitTestSpread(at: CGPoint(x: calMinX + 40, y: calMinY + 60), slot: weekSlot, doc: doc, allSlots: slots, isHobo: true),
            .month(ym: "2026-10")
        )

        // 4. appendQuickCapture auto-creates today's week and stacks non-overlapping line-snapped boxes
        var freshDoc = InkDocument.empty(name: "Fresh Journal.pdf")
        let firstCap = HobonichiEngine.appendQuickCapture("Morning standup", into: &freshDoc, referenceDate: refDate)
        XCTAssertTrue(firstCap.addedSpreads)
        XCTAssertEqual(freshDoc.texts[firstCap.targetKey]?.count, 1)

        let secondCap = HobonichiEngine.appendQuickCapture("Review PR #8", into: &freshDoc, referenceDate: refDate)
        XCTAssertFalse(secondCap.addedSpreads)
        let boxes = freshDoc.texts[secondCap.targetKey] ?? []
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(boxes[0].lineHeight, 21.0)
        XCTAssertEqual(boxes[1].lineHeight, 21.0)
        XCTAssertGreaterThan(boxes[1].y, boxes[0].measuredRect().maxY - 2.0, "Stacked quick captures must not overlap")
    }

    func testDocumentNoteSearchAndMetadataCRDT() {
        var doc = InkDocument.empty(name: "Study.pdf")
        var b1 = BlankPage(id: "hw-2026-10-12", anchor: 1, w: Double(HobonichiEngine.pageWidth), h: Double(HobonichiEngine.pageHeight), t: 100)
        b1.kind = "hobo-week"
        b1.monday = "2026-10-12"
        doc.blanks[b1.id] = b1
        let slots = doc.buildPageSlots(pdfPageSizes: [HobonichiEngine.pageSize, HobonichiEngine.pageSize])
        let weekSlot = slots.first(where: { $0.blank?.id == b1.id })!
        let pdfSlot = slots[0]

        // 1. Blank page metadata updates doc.blanks[id] with CRDT timestamp
        DocumentNoteSearch.setPageTitleAndTag(title: "Cardiology Block", tag: "#med #exam", for: weekSlot, in: &doc, timestampMs: 1_750_000_000_123)
        XCTAssertEqual(doc.blanks[b1.id]?.t, 1_750_000_000_123)
        XCTAssertEqual(DocumentNoteSearch.getPageTitleAndTag(for: weekSlot, in: doc).title, "Cardiology Block")
        XCTAssertEqual(DocumentNoteSearch.getPageTitleAndTag(for: weekSlot, in: doc).tag, "#med #exam")

        // 2. PDF page metadata updates doc.bookmarks[key] with on=true and CRDT timestamp
        DocumentNoteSearch.setPageTitleAndTag(title: "Year Overview", tag: "#index", for: pdfSlot, in: &doc, timestampMs: 1_750_000_000_456)
        XCTAssertEqual(doc.bookmarks[pdfSlot.key]?.on, true)
        XCTAssertEqual(doc.bookmarks[pdfSlot.key]?.t, 1_750_000_000_456)

        // 3. Typed text box search returns concise snippet
        doc.texts[weekSlot.key] = [
            InkTextBox(id: "t1", t: 500, x: 620, y: 80, w: 300, text: "Check Frank-Starling preload curve before lecture", fontSize: 12.5, lineHeight: 21.0)
        ]

        let titleHits = DocumentNoteSearch.search(query: "Cardiology", doc: doc, slots: slots, isHobonichi: true)
        XCTAssertEqual(titleHits.first?.kind, .title)
        XCTAssertEqual(titleHits.first?.pageKey, weekSlot.key)

        let tagHits = DocumentNoteSearch.search(query: "#med", doc: doc, slots: slots, isHobonichi: true)
        XCTAssertEqual(tagHits.first?.kind, .tag)
        XCTAssertEqual(tagHits.first?.pageKey, weekSlot.key)

        let textHits = DocumentNoteSearch.search(query: "preload", doc: doc, slots: slots, isHobonichi: true)
        XCTAssertEqual(textHits.first?.kind, .textBox)
        XCTAssertTrue(textHits.first?.snippet.contains("preload") == true)
    }

    func testChecklistNoteHelperParseToggleAndPrefix() {
        let sample = "- [ ] Buy groceries\n  - [x] Send email\n[ ] Bare item\n[X] Uppercase\nPlain line"
        let lines = ChecklistNoteHelper.parseLines(in: sample)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines.map(\.isChecked), [false, true, false, true])

        // Hit-point toggle flips first line `[ ]` <-> `[x]` while keeping plain-text format
        let box = InkTextBox(id: "cb1", t: 100, x: 84, y: 40, w: 360, text: sample, fontSize: 15, lineHeight: 28.0)
        let firstLineHitPt = CGPoint(x: 84 + TemplateLineGrid.padX + 12, y: 40 + TemplateLineGrid.padY + 14)
        let toggled = ChecklistNoteHelper.toggleCheckbox(at: firstLineHitPt, in: box)
        XCTAssertNotNil(toggled)
        XCTAssertTrue(toggled!.text.hasPrefix("- [x] Buy groceries\n"))
        let untoggled = ChecklistNoteHelper.toggleCheckbox(at: firstLineHitPt, in: toggled!)
        XCTAssertNotNil(untoggled)
        XCTAssertTrue(untoggled!.text.hasPrefix("- [ ] Buy groceries\n"))

        // Clicking far right of the line (not on checkbox) returns nil
        XCTAssertNil(ChecklistNoteHelper.toggleCheckbox(at: CGPoint(x: 350, y: 58), in: box))

        // Cmd+Shift+L prefix toggle adds and removes `- [ ] ` cleanly
        let added = ChecklistNoteHelper.toggleChecklistPrefix(text: "Write tests", selectedRange: NSRange(location: 5, length: 0))
        XCTAssertEqual(added.newText, "- [ ] Write tests")
        XCTAssertEqual(added.newSelectedRange.location, 11)
        let removed = ChecklistNoteHelper.toggleChecklistPrefix(text: added.newText, selectedRange: added.newSelectedRange)
        XCTAssertEqual(removed.newText, "Write tests")
        XCTAssertEqual(removed.newSelectedRange.location, 5)
    }

    func testStudyTapeLayersExtendedMarginAndCRDT() throws {
        // 1. Study Tape hit-test, toggle reveal, Reveal/Cover All, and JSON omission when empty
        let enc = JSONEncoder()
        let dec = JSONDecoder()
        let emptyDoc = InkDocument.empty(name: "Clean.pdf")
        let emptyData = try enc.encode(emptyDoc)
        let emptyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: emptyData) as? [String: Any])
        XCTAssertNil(emptyJSON["tapes"])
        XCTAssertNil(emptyJSON["layers"])
        XCTAssertNil(emptyJSON["extendedMargins"])
        XCTAssertNil(emptyJSON["pinnedPages"])

        var doc = InkDocument.empty(name: "Bio.pdf")
        let t1 = StudyTapeItem(id: "tp1", t: 100, x: 50, y: 100, w: 120, h: 24, color: "#e8a838")
        let t2 = StudyTapeItem(id: "tp2", t: 101, x: 50, y: 200, w: 120, h: 24, color: "#4d90d9")
        doc.tapes["1"] = [t1, t2]
        XCTAssertEqual(StudyTapeItem.hitTest(at: CGPoint(x: 90, y: 112), in: doc.tapes["1"]!), 0)
        XCTAssertNil(StudyTapeItem.hitTest(at: CGPoint(x: 400, y: 400), in: doc.tapes["1"]!))
        let rev = StudyToolsEngine.toggleTapeReveal(id: "tp1", onPageKey: "1", in: &doc)
        XCTAssertEqual(rev?.isRevealed, true)
        XCTAssertEqual(StudyToolsEngine.setAllTapeRevealed(true, onPageKey: "1", in: &doc), 1)
        XCTAssertEqual(StudyToolsEngine.setAllTapeRevealed(false, onPageKey: "1", in: &doc), 2)

        // 2. Annotation layers filtering + WireCodec CompactStroke.layerId round-trip + legacy nil compatibility
        let examLayer = StudyToolsEngine.addLayer(name: "Exam Notes", to: &doc)
        let sDefault = InkStroke(id: "s-def", t: 10, tool: "pen", style: "ball", color: "#1c1c1e", size: 2.0, pts: [10, 10, 0.5, 20, 20, 0.5], straight: false, _bakedSmooth: nil, _smoothLevel: nil, _sens: nil, _smartShape: nil)
        let sExam = InkStroke(id: "s-ex", t: 11, tool: "pen", style: "ball", color: "#ff3b30", size: 2.0, pts: [30, 30, 0.5, 40, 40, 0.5], straight: false, _bakedSmooth: nil, _smoothLevel: nil, _sens: nil, _smartShape: nil, layerId: examLayer.id)
        doc.pages["1"] = [sDefault, sExam]
        let shard = try WireCodec.encodePageShard(key: "1", strokes: [sDefault, sExam])
        let decodedShard = try XCTUnwrap(WireCodec.decodePageShard(shard))
        XCTAssertNil(decodedShard.strokes[0].layerId)
        XCTAssertEqual(decodedShard.strokes[1].layerId, examLayer.id)

        XCTAssertEqual(StudyToolsEngine.visibleStrokes(forPageKey: "1", in: doc).count, 2)
        StudyToolsEngine.toggleLayerVisibility(id: examLayer.id, in: &doc)
        let visAfterHide = StudyToolsEngine.visibleStrokes(forPageKey: "1", in: doc)
        XCTAssertEqual(visAfterHide.count, 1)
        XCTAssertEqual(visAfterHide[0].id, "s-def")

        // 3. Extended Right Margin expands PageSlot width while preserving originalWidth & annotatedPageKeys O(N) filter
        _ = StudyToolsEngine.toggleExtendedMargin(forPageKey: "5", template: "grid", fraction: 0.40, in: &doc)
        _ = StudyToolsEngine.togglePinnedPage(forPageKey: "10", in: &doc)
        let sizes = Array(repeating: CGSize(width: 500, height: 700), count: 1000)
        let slots = doc.buildPageSlots(pdfPageSizes: sizes)
        XCTAssertEqual(slots[4].originalWidth, 500)
        XCTAssertEqual(slots[4].size.width, 700)
        XCTAssertTrue(slots[4].hasExtendedMargin)
        let annKeys = doc.annotatedPageKeys(slots: slots)
        XCTAssertEqual(annKeys, Set(["1", "5", "10"]))

        // 4. StudyExtrasLogPayload round-trip + DriveSyncManager CRDT merge
        let payloadA = WireCodec.StudyExtrasLogPayload(
            v: 1,
            tapes: ["1": [t1]],
            layers: [examLayer],
            extendedMargins: doc.extendedMargins,
            pinnedPages: doc.pinnedPages
        )
        let gzA = try WireCodec.gzipCompress(enc.encode(payloadA))
        let entryA = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "study.ipad.json.gz", bytes: gzA))
        var t1Revealed = t1
        t1Revealed.revealed = true
        t1Revealed.t = 999_999
        let payloadB = WireCodec.StudyExtrasLogPayload(v: 1, tapes: ["1": [t1Revealed]])
        let gzB = try WireCodec.gzipCompress(enc.encode(payloadB))
        let entryB = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "study.mac.json.gz", bytes: gzB))
        let combined = DriveSyncManager.combineRemoteEntriesStatic(entryA, entryB)
        XCTAssertEqual(combined.tapes?["1"]?.first?.isRevealed, true)
        XCTAssertEqual(combined.layers?.first?.id, examLayer.id)
        XCTAssertEqual(combined.extendedMargins?["5"]?.template, "grid")
        XCTAssertEqual(combined.pinnedPages?["10"]?.on, true)

        // 5. CommandPaletteEngine includes all Milestone 3A study actions
        let actions = CommandPaletteEngine.defaultActions(hasOpenDocument: true, isPadPlatform: true)
        XCTAssertTrue(actions.contains(where: { $0.target == .toggleExtendedMargin }))
        XCTAssertTrue(actions.contains(where: { $0.target == .revealAllTape }))
        XCTAssertTrue(actions.contains(where: { $0.target == .coverAllTape }))
        XCTAssertTrue(actions.contains(where: { $0.target == .togglePinPage }))
        XCTAssertTrue(actions.contains(where: { $0.target == .manageLayers }))
        XCTAssertTrue(actions.contains(where: { $0.target == .switchTool("tape") }))
    }

    func testImagesDeepLinksJumpBackAndCRDT() throws {
        let enc = JSONEncoder()
        let emptyDoc = InkDocument.empty(name: "Empty.pdf")
        let emptyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: enc.encode(emptyDoc)) as? [String: Any])
        XCTAssertNil(emptyJSON["images"])
        XCTAssertNil(emptyJSON["links"])

        // 1. InkAssetStore save / load / delete round-trip on temp PDF path
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pink-assets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fakePDF = tmpDir.appendingPathComponent("Sample.pdf")

        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.85, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let cg = try XCTUnwrap(ctx.makeImage())
        let saved = try InkAssetStore.shared.saveImage(cg, for: fakePDF, id: "unit-img-1")
        XCTAssertEqual(saved.ext, "jpg")
        let reloaded = try XCTUnwrap(InkAssetStore.shared.loadImage(id: "unit-img-1", ext: saved.ext, for: fakePDF))
        XCTAssertEqual(reloaded.width, 64)
        XCTAssertEqual(reloaded.height, 48)
        InkAssetStore.shared.removeAsset(id: "unit-img-1", ext: saved.ext, for: fakePDF)
        XCTAssertNil(InkAssetStore.shared.loadImage(id: "unit-img-1", ext: saved.ext, for: fakePDF))

        // 2. InkImageItem crop & JSON round-trip (omits crop when uncropped)
        let uncropped = InkImageItem(id: "im0", t: 10, x: 20, y: 30, w: 120, h: 90)
        let uncroppedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: enc.encode(uncropped)) as? [String: Any])
        XCTAssertNil(uncroppedJSON["cropX"])
        XCTAssertNil(uncroppedJSON["ext"])
        let cropped = InkImageItem(id: "im1", t: 100, x: 20, y: 30, w: 120, h: 90, cropX: 0.1, cropY: 0.2, cropW: 0.7, cropH: 0.6)
        XCTAssertTrue(cropped.hasCrop)
        let decCropped = try JSONDecoder().decode(InkImageItem.self, from: enc.encode(cropped))
        XCTAssertEqual(decCropped, cropped)

        // 3. PageDeepLink hit-test & JumpBackStack bounded cap (20 entries)
        let ln1 = PageDeepLink(id: "lk1", t: 50, x: 40, y: 60, label: "Theorem 4", targetPageKey: "12")
        let pill = ln1.pillRect()
        XCTAssertEqual(PageDeepLink.hitTest(at: CGPoint(x: pill.midX, y: pill.midY), in: [ln1]), 0)
        XCTAssertNil(PageDeepLink.hitTest(at: CGPoint(x: 400, y: 400), in: [ln1]))

        var stack = JumpBackStack(maxEntries: 20)
        for i in 1...25 {
            stack.push(JumpBackEntry(bookRelativePath: "Book.pdf", pageKey: "\(i)", pageNumber: i))
        }
        XCTAssertEqual(stack.count, 20)
        XCTAssertEqual(stack.pop()?.pageNumber, 25)
        XCTAssertEqual(stack.peek?.pageNumber, 24)

        // 4. StudyExtrasLogPayload CRDT merge for images & links
        var croppedNewer = cropped
        croppedNewer.cropW = 0.5
        croppedNewer.t = 500
        let lnCross = PageDeepLink(id: "lk2", t: 80, x: 100, y: 120, label: "Ref", targetPageKey: "3", targetBookPath: "Notes.pdf")
        let pA = WireCodec.StudyExtrasLogPayload(v: 1, images: ["1": [cropped]], links: ["1": [ln1]])
        let pB = WireCodec.StudyExtrasLogPayload(v: 1, images: ["1": [croppedNewer]], links: ["1": [lnCross]])
        let eA = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "study.ipad.json.gz", bytes: WireCodec.gzipCompress(enc.encode(pA))))
        let eB = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "study.mac.json.gz", bytes: WireCodec.gzipCompress(enc.encode(pB))))
        let combined = DriveSyncManager.combineRemoteEntriesStatic(eA, eB)
        XCTAssertEqual(combined.images?["1"]?.first?.cropW, 0.5)
        XCTAssertEqual(combined.links?["1"]?.count, 2)

        // 5. CommandPaletteEngine actions for Milestone 3B
        let macActs = CommandPaletteEngine.defaultActions(hasOpenDocument: true, isPadPlatform: false)
        XCTAssertTrue(macActs.contains(where: { $0.target == .pasteImage }))
        XCTAssertTrue(macActs.contains(where: { $0.target == .addPageLink }))
        XCTAssertTrue(macActs.contains(where: { $0.target == .pinExcerptCard }))
        XCTAssertTrue(macActs.contains(where: { $0.target == .jumpBack }))
        XCTAssertTrue(macActs.contains(where: { $0.target == .openPageOverview }))
    }

    func testSplitViewMathAndCommandPalette() {
        XCTAssertEqual(SplitViewMath.clampRatio(0.05), 0.28, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.clampRatio(0.95), 0.72, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.clampRatio(0.50), 0.50, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.clampRatio(.nan), 0.50, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.ratioForDividerX(300, totalWidth: 1000), 0.30, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.ratioForDividerX(100, totalWidth: 1000), 0.28, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.resetRatio(), 0.50, accuracy: 0.0001)

        var state = SplitViewState()
        XCTAssertFalse(state.isOpen)
        XCTAssertEqual(state.ratio, 0.50, accuracy: 0.0001)
        state.open(secondaryID: "tab-b", isSameBook: false)
        XCTAssertTrue(state.isOpen)
        XCTAssertFalse(state.isSameBook)
        state.setRatio(0.10)
        XCTAssertEqual(state.ratio, 0.28, accuracy: 0.0001)
        state.resetRatio()
        XCTAssertEqual(state.ratio, 0.50, accuracy: 0.0001)
        state.close()
        XCTAssertFalse(state.isOpen)
        XCTAssertNil(state.secondaryID)

        let acts = CommandPaletteEngine.defaultActions(hasOpenDocument: true, isPadPlatform: false)
        XCTAssertTrue(acts.contains(where: { $0.target == .toggleSplitView }))
        XCTAssertTrue(acts.contains(where: { $0.target == .swapSplitPanes }))
        XCTAssertTrue(acts.contains(where: { $0.target == .closeSplitView }))
    }

    func testStudioCraftV6AdaptiveMetricsAndIcons() {
        let widths: [CGFloat] = [320, 375, 430, 820, 1180, 1440]
        for w in widths {
            let m = DesignTokens.AdaptiveMetrics.forWidth(w)
            XCTAssertGreaterThanOrEqual(m.gridColumnCount, 2, "Width \(w) should show at least 2 grid columns")
            XCTAssertGreaterThan(m.cardWidth, 80.0, "Width \(w) cardWidth must stay positive")
            let totalGridW = CGFloat(m.gridColumnCount) * m.cardWidth
                + CGFloat(max(0, m.gridColumnCount - 1)) * m.gridSpacing
                + m.horizontalPadding * 2
            XCTAssertLessThanOrEqual(totalGridW, w + 0.5, "Grid width at \(w) must not overflow outer padding")
            XCTAssertGreaterThanOrEqual(m.minHitTarget, 32.0, "Hit target must stay >= 32pt at width \(w)")
            XCTAssertEqual(m.isCompact, w < 600)
        }
        XCTAssertEqual(DesignTokens.AdaptiveMetrics.forWidth(375).horizontalPadding, 14)
        XCTAssertEqual(DesignTokens.AdaptiveMetrics.forWidth(1180).horizontalPadding, 24)
        XCTAssertEqual(DesignTokens.AdaptiveMetrics.forWidth(375).minHitTarget, 36)
        XCTAssertEqual(DesignTokens.AdaptiveMetrics.forWidth(1440).minHitTarget, 32)
        XCTAssertEqual(DesignTokens.radiusCard, 12)
        XCTAssertEqual(DesignTokens.radiusPill, 999)
        XCTAssertFalse(DesignIcons.allSymbols.isEmpty)
        for sym in DesignIcons.allSymbols {
            XCTAssertFalse(sym.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    func testSyncStandbyPolicyCutoffAndMultiplier() {
        XCTAssertEqual(SyncStandbyPolicy.nextDelaySeconds(stage: -1, multiplier: 1.0), 6)
        for s in 0...3 {
            XCTAssertEqual(SyncStandbyPolicy.nextDelaySeconds(stage: s, multiplier: 1.0), 6)
        }
        for s in 4...6 {
            XCTAssertEqual(SyncStandbyPolicy.nextDelaySeconds(stage: s, multiplier: 1.0), 15)
        }
        for s in 7...9 {
            XCTAssertEqual(SyncStandbyPolicy.nextDelaySeconds(stage: s, multiplier: 1.0), 45)
        }
        XCTAssertNil(SyncStandbyPolicy.nextDelaySeconds(stage: 10, multiplier: 1.0))
        XCTAssertNil(SyncStandbyPolicy.nextDelaySeconds(stage: 14, multiplier: 1.0))
        XCTAssertNil(SyncStandbyPolicy.nextDelaySeconds(stage: 99, multiplier: 3.5))

        XCTAssertEqual(SyncStandbyPolicy.nextDelaySeconds(stage: 0, multiplier: 2.0), 12)
        XCTAssertEqual(SyncStandbyPolicy.nextDelaySeconds(stage: 5, multiplier: 2.0), 30)
        XCTAssertEqual(SyncStandbyPolicy.nextDelaySeconds(stage: 8, multiplier: 2.0), 90)
        XCTAssertNil(SyncStandbyPolicy.nextDelaySeconds(stage: SyncStandbyPolicy.standbyCutoffStage, multiplier: 2.0))
    }

    func testInkWALStoreDeltaReplayCrashSafetyAndCompaction() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pink-wal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let pdfURL = tmpDir.appendingPathComponent("Textbook.pdf")

        // Build a dense 500-stroke textbook and write compacted `.ink.json`
        var doc = InkDocument.empty(name: "Textbook.pdf")
        var strokes: [InkStroke] = []
        strokes.reserveCapacity(500)
        for i in 0..<500 {
            let x = Double(20 + (i % 25) * 20)
            let y = Double(40 + (i / 25) * 30)
            strokes.append(InkStroke(
                id: "wal-s-\(i)",
                t: Int64(1_700_000_000_000 + i),
                tool: "pen",
                style: "fountain",
                color: "#1c1c1e",
                size: 2.4,
                pts: [x, y, 0.5, x + 12, y + 6, 0.7, x + 22, y + 2, 0.4],
                straight: false,
                _bakedSmooth: true,
                _smoothLevel: 3,
                _sens: 1.0,
                _smartShape: nil
            ))
        }
        doc.pages["1"] = strokes
        try doc.save(for: pdfURL)

        let jsonBytes = try (FileManager.default.attributesOfItem(atPath: InkDocument.sidecarURL(for: pdfURL).path)[.size] as? NSNumber)?.int64Value ?? 0
        XCTAssertGreaterThan(jsonBytes, 10_000)

        // Append a single new stroke + 1 text box via WAL
        var updated = doc
        let addedStroke = InkStroke(
            id: "wal-s-500",
            t: 1_700_000_500_000,
            tool: "pen",
            style: "ball",
            color: "#007aff",
            size: 2.0,
            pts: [10, 10, 0.5, 40, 20, 0.5],
            straight: false,
            _bakedSmooth: true,
            _smoothLevel: 3,
            _sens: 1.0,
            _smartShape: nil
        )
        updated.pages["1"]?.append(addedStroke)
        let deltas = try XCTUnwrap(InkWALStore.computeDelta(from: doc, to: updated))
        XCTAssertEqual(deltas.count, 1)
        try InkWALStore.append(deltas, for: pdfURL)

        let walBytes = InkWALStore.walFileSize(for: pdfURL)
        XCTAssertGreaterThan(walBytes, 0)
        XCTAssertGreaterThan(Double(jsonBytes) / Double(walBytes), 5.0, "WAL delta must be >5x smaller than full .ink.json")

        // Simulate abrupt mid-write crash by appending a truncated JSON line
        let walURL = InkWALStore.walURL(for: pdfURL)
        let handle = try FileHandle(forWritingTo: walURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"op\":\"addStroke\",\"t\":999".utf8))
        try handle.close()

        // Reloading `.ink.json` must replay the valid WAL entry and ignore the corrupted tail
        let replayed = InkDocument.load(for: pdfURL)
        XCTAssertEqual(replayed.pages["1"]?.count, 501)
        XCTAssertEqual(replayed.pages["1"]?.last?.id, "wal-s-500")

        // Compaction deletes `.ink.wal` and persists all 501 strokes cleanly
        try replayed.save(for: pdfURL)
        XCTAssertEqual(InkWALStore.walFileSize(for: pdfURL), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: walURL.path))
        XCTAssertEqual(InkDocument.load(for: pdfURL).pages["1"]?.count, 501)

        // Structural change (blank insert) forces full compaction (`computeDelta == nil`)
        var withBlank = replayed
        withBlank.blanks["b1"] = BlankPage(id: "b1", anchor: 1)
        XCTAssertNil(InkWALStore.computeDelta(from: replayed, to: withBlank))
    }

    func testStrokePathCacheHitSpeedupInvalidationAndPurge() throws {
        StrokePathCache.shared.purge()
        StrokePathCache.shared.resetCounters()

        var strokes: [InkStroke] = []
        strokes.reserveCapacity(400)
        for i in 0..<400 {
            let x = Double((i % 20) * 28 + 20)
            let y = Double((i / 20) * 28 + 20)
            var pts: [Double] = []
            for j in 0..<12 {
                pts.append(x + Double(j) * 2.1)
                pts.append(y + sin(Double(j) * 0.7) * 5.0)
                pts.append(0.35 + Double(j % 4) * 0.16)
            }
            strokes.append(InkStroke(
                id: "spc-\(i)",
                t: Int64(1_700_000_000_000 + i),
                tool: "pen",
                style: (i % 2 == 0) ? "fountain" : "brush",
                color: "#1c1c1e",
                size: 2.6,
                pts: pts,
                straight: false,
                _bakedSmooth: true,
                _smoothLevel: 3,
                _sens: 1.0,
                _smartShape: nil
            ))
        }

        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        for s in strokes { StrokeGeometry.drawCommittedStroke(s, in: ctx) }
        let afterCold = StrokePathCache.shared.snapshotCounts()
        XCTAssertEqual(afterCold.misses, 400)
        XCTAssertEqual(afterCold.hits, 0)

        for s in strokes { StrokeGeometry.drawCommittedStroke(s, in: ctx) }
        let afterWarm = StrokePathCache.shared.snapshotCounts()
        XCTAssertEqual(afterWarm.hits, 400)
        XCTAssertEqual(afterWarm.misses, 400)

        // Direct geometry-builder check (zero CGContext pixel-fill noise): warm lookups must never invoke builder!
        var builderCalls = 0
        let sample = strokes[0]
        _ = StrokePathCache.shared.path(for: sample, isLinear: false, style: sample.style ?? "fountain", baseSize: CGFloat(sample.size), sensitivity: 1.0) {
            builderCalls += 1
            return StrokeGeometry.buildCommittedVariableRibbonPath(flatPts: sample.pts, baseSize: CGFloat(sample.size), style: sample.style ?? "fountain", sensitivity: 1.0)
        }
        XCTAssertEqual(builderCalls, 0, "Warm StrokePathCache lookup must reuse cached CGPath without rebuilding")

        // Bumping timestamp invalidates that single stroke entry
        var modified = strokes[0]
        modified.t += 1
        StrokeGeometry.drawCommittedStroke(modified, in: ctx)
        let afterBump = StrokePathCache.shared.snapshotCounts()
        XCTAssertEqual(afterBump.misses, 401)

        // Purge clears all cached entries cleanly
        StrokePathCache.shared.purge()
        StrokeGeometry.drawCommittedStroke(strokes[1], in: ctx)
        XCTAssertEqual(StrokePathCache.shared.snapshotCounts().misses, 402)
    }
}
