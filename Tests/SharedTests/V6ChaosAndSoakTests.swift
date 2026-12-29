import XCTest
import CoreGraphics
import Foundation
@testable import PencilInkNative

/// Deterministic, zero-network chaos, fuzz, crash-recovery & memory-bound soak suite
/// exercising Milestones 1–5A together across Shared core models & engines.
final class V6ChaosAndSoakTests: XCTestCase {

    /// Deterministic SplitMix64 PRNG so every CI run reproduces identical chaos sequences.
    private struct SeededRNG {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func nextInt(_ upper: Int) -> Int {
            precondition(upper > 0)
            return Int(next() % UInt64(upper))
        }
        mutating func nextDouble(_ lo: Double, _ hi: Double) -> Double {
            let unit = Double(next() & 0x001F_FFFF_FFFF_FFFF) / Double(0x0020_0000_0000_0000)
            return lo + (hi - lo) * unit
        }
        mutating func nextBool() -> Bool {
            (next() & 1) == 1
        }
    }

    private func assertFinite(_ pt: CGPoint, _ msg: String) {
        XCTAssertTrue(pt.x.isFinite && pt.y.isFinite, "\(msg): non-finite point \(pt)")
    }

    private func assertFinite(_ r: CGRect, _ msg: String) {
        XCTAssertTrue(r.minX.isFinite && r.minY.isFinite && r.width.isFinite && r.height.isFinite, "\(msg): non-finite rect \(r)")
    }

    func testV6ChaosEndToEndMultiFeatureSoak() throws {
        var rng = SeededRNG(seed: 0x5EED_CAFE_2026_0600)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("v6-chaos-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fakePDF = tmpDir.appendingPathComponent("ChaosBook.pdf")

        // Seed a realistic mixed Hobonichi + template + extended-margin document
        var doc = InkDocument.empty(name: "ChaosBook.pdf")
        let cal = HobonichiEngine.calendar
        var dc = DateComponents(); dc.year = 2026; dc.month = 10; dc.day = 14
        let refDate = cal.date(from: dc)!
        let ensured = HobonichiEngine.ensureCurrentWeek(in: &doc, referenceDate: refDate)
        XCTAssertTrue(ensured.addedAny)

        let templates: [PaperTemplate] = [.lined, .cornell, .grid, .dot, .blank]
        for (i, tmpl) in templates.enumerated() {
            let b = BlankPage(id: "tpl-\(i)", anchor: 1, w: 595, h: 842, t: Int64(1_700_000_000_000 + i), pattern: tmpl.rawValue)
            doc.blanks[b.id] = b
        }
        doc.layoutBlanks()

        let basePDFSizes = [HobonichiEngine.pageSize, HobonichiEngine.pageSize, CGSize(width: 612, height: 792)]
        _ = StudyToolsEngine.toggleExtendedMargin(forPageKey: "3", template: "lined", fraction: 0.40, in: &doc)
        _ = StudyToolsEngine.toggleExtendedMargin(forPageKey: "b:tpl-0", template: "grid", fraction: 0.40, in: &doc)
        let slots = doc.buildPageSlots(pdfPageSizes: basePDFSizes)
        XCTAssertGreaterThanOrEqual(slots.count, 8)

        // Verify Extended Right Margin TemplateLineGrid placement on both PDF & template pages
        let pdfExtSlot = try XCTUnwrap(slots.first(where: { $0.key == "3" }))
        let extClick = TemplateLineGrid.placement(
            for: CGPoint(x: pdfExtSlot.originalWidth + 40, y: 120),
            slot: pdfExtSlot,
            isHobonichi: false
        )
        XCTAssertEqual(extClick.lineHeight, 24.0, "Regular PDF extended lined margin must snap to 24pt pitch")
        XCTAssertGreaterThanOrEqual(extClick.origin.x, pdfExtSlot.originalWidth + 13.0)

        let linedExtSlot = try XCTUnwrap(slots.first(where: { $0.key == "b:tpl-0" }))
        let baseClick = TemplateLineGrid.placement(for: CGPoint(x: 150, y: 120), slot: linedExtSlot, isHobonichi: false)
        XCTAssertEqual(baseClick.lineHeight, 28.0)
        XCTAssertLessThanOrEqual(baseClick.origin.x + CGFloat(baseClick.width), linedExtSlot.originalWidth)
        let gridExtClick = TemplateLineGrid.placement(
            for: CGPoint(x: linedExtSlot.originalWidth + 40, y: 120),
            slot: linedExtSlot,
            isHobonichi: false
        )
        XCTAssertEqual(gridExtClick.lineHeight, 18.0, "Extended grid margin must snap to 18pt pitch")

        // Create 1 reusable CGImage for InkAssetStore image round-trips
        let cs = CGColorSpaceCreateDeviceRGB()
        let imgCtx = try XCTUnwrap(CGContext(
            data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        imgCtx.setFillColor(CGColor(red: 0.12, green: 0.48, blue: 0.85, alpha: 1.0))
        imgCtx.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let testCG = try XCTUnwrap(imgCtx.makeImage())

        // Seed layers & JumpBackStack
        let secondaryLayer = StudyToolsEngine.addLayer(name: "Hidden Layer", to: &doc)
        var jumpStack = JumpBackStack(maxEntries: 20)
        let styles = ["ball", "fountain", "brush"]
        let colors = ["#1c1c1e", "#007aff", "#ff3b30", "#ffde59", "#34c759"]

        for step in 0..<240 {
            let slot = slots[rng.nextInt(slots.count)]
            let pageKey = slot.key
            let op = rng.nextInt(10)

            switch op {
            case 0, 1:
                // Stroke add (ball / fountain / brush) + SmartShape detection probe
                let nPts = 4 + rng.nextInt(14)
                var flat: [Double] = []
                flat.reserveCapacity(nPts * 3)
                var rawPts: [InkPoint] = []
                rawPts.reserveCapacity(nPts)
                var cx = rng.nextDouble(20, Double(slot.size.width) - 40)
                var cy = rng.nextDouble(20, Double(slot.size.height) - 40)
                for pIdx in 0..<nPts {
                    cx += rng.nextDouble(-12, 16)
                    cy += rng.nextDouble(-10, 14)
                    let p = rng.nextDouble(0.15, 0.95)
                    flat.append(cx); flat.append(cy); flat.append(p)
                    rawPts.append(InkPoint(x: CGFloat(cx), y: CGFloat(cy), p: CGFloat(p), t: Double(pIdx) * 0.016))
                }
                _ = ShapeDetector.detect(from: rawPts, zoomScale: 1.0)
                let lid: String? = rng.nextBool() ? nil : secondaryLayer.id
                let s = InkStroke(
                    id: "c-\(step)-\(rng.nextInt(9999))",
                    t: Int64(1_710_000_000_000 + step),
                    tool: rng.nextInt(4) == 0 ? "highlighter" : "pen",
                    style: styles[rng.nextInt(styles.count)],
                    color: colors[rng.nextInt(colors.count)],
                    size: rng.nextDouble(1.0, 6.0),
                    pts: flat,
                    straight: false,
                    _bakedSmooth: true,
                    _smoothLevel: 3,
                    _sens: 1.0,
                    _smartShape: nil,
                    layerId: lid
                )
                assertFinite(s.boundingBox(), "Stroke bbox")
                doc.pages[pageKey, default: []].append(s)

            case 2:
                // Eraser cut or Lasso transform on visible strokes only
                let vis = StudyToolsEngine.visibleStrokes(forPageKey: pageKey, in: doc)
                if let target = vis.first {
                    let pt = CGPoint(x: target.boundingBox().midX, y: target.boundingBox().midY)
                    _ = StrokeGeometry.cutStroke(target, at: pt, radius: 10.0)
                    let poly = [
                        CGPoint(x: pt.x - 40, y: pt.y - 40),
                        CGPoint(x: pt.x + 40, y: pt.y - 40),
                        CGPoint(x: pt.x + 40, y: pt.y + 40),
                        CGPoint(x: pt.x - 40, y: pt.y + 40)
                    ]
                    let found = LassoMath.selectStrokes(in: vis, polygon: poly)
                    if let s0 = found.selected.first {
                        let tx = LassoMath.transformedStroke(
                            s0,
                            pivot: CGPoint(x: found.box.midX, y: found.box.midY),
                            tx: CGFloat(rng.nextDouble(-10, 10)),
                            ty: CGFloat(rng.nextDouble(-10, 10)),
                            scale: CGFloat(rng.nextDouble(0.7, 1.3)),
                            rotation: CGFloat(rng.nextDouble(-0.5, 0.5))
                        )
                        assertFinite(tx.boundingBox(), "Transformed stroke bbox")
                    }
                }

            case 3:
                // Line-snapped typing + checklist prefix + checkbox toggle
                let probe = CGPoint(x: rng.nextDouble(20, Double(slot.size.width) - 20), y: rng.nextDouble(60, Double(slot.size.height) - 60))
                let placement = TemplateLineGrid.placement(for: probe, slot: slot, isHobonichi: true)
                assertFinite(placement.origin, "LineGrid origin")
                let text = rng.nextBool() ? "- [ ] Task \(step) ✓\nSecond line" : "Note \(step) — ملخص"
                let box = InkTextBox(
                    id: "tb-\(step)",
                    t: Int64(1_710_000_000_000 + step),
                    x: Double(placement.origin.x),
                    y: Double(placement.origin.y),
                    w: placement.width,
                    text: text,
                    fontSize: placement.recommendedFontSize ?? 14.0,
                    lineHeight: placement.lineHeight,
                    layerId: rng.nextBool() ? nil : secondaryLayer.id
                )
                assertFinite(box.measuredRect(), "TextBox measuredRect")
                let toggled = ChecklistNoteHelper.toggleCheckbox(
                    at: CGPoint(x: placement.origin.x + TemplateLineGrid.padX + 10, y: placement.origin.y + TemplateLineGrid.padY + 10),
                    in: box
                )
                doc.texts[pageKey, default: []].append(toggled ?? box)

            case 4:
                // Study Tape add / peek / reveal all / cover all
                let tape = StudyTapeItem(
                    id: "tp-\(step)",
                    t: Int64(1_710_000_000_000 + step),
                    x: rng.nextDouble(20, 300),
                    y: rng.nextDouble(40, 500),
                    w: rng.nextDouble(40, 140),
                    h: rng.nextDouble(16, 36),
                    color: "#e8a838"
                )
                doc.tapes[pageKey, default: []].append(tape)
                _ = StudyToolsEngine.toggleTapeReveal(id: tape.id, onPageKey: pageKey, in: &doc)
                if step % 3 == 0 {
                    _ = StudyToolsEngine.setAllTapeRevealed(rng.nextBool(), onPageKey: pageKey, in: &doc)
                }

            case 5:
                // Toggle annotation layer visibility & confirm visible filtering invariant
                StudyToolsEngine.toggleLayerVisibility(id: secondaryLayer.id, in: &doc)
                let hidden = StudyToolsEngine.hiddenLayerIDs(in: doc)
                let visS = StudyToolsEngine.visibleStrokes(forPageKey: pageKey, in: doc)
                let visT = StudyToolsEngine.visibleTextBoxes(forPageKey: pageKey, in: doc)
                let visI = StudyToolsEngine.visibleImages(forPageKey: pageKey, in: doc)
                for s in visS { XCTAssertFalse(hidden.contains(StudyToolsEngine.effectiveLayerID(s.layerId))) }
                for t in visT { XCTAssertFalse(hidden.contains(StudyToolsEngine.effectiveLayerID(t.layerId))) }
                for im in visI { XCTAssertFalse(hidden.contains(StudyToolsEngine.effectiveLayerID(im.layerId))) }

            case 6:
                // Pasted Image crop + InkAssetStore round-trip
                let imgID = "ci-\(step)"
                let saved = try InkAssetStore.shared.saveImage(testCG, for: fakePDF, id: imgID)
                let item = InkImageItem(
                    id: imgID,
                    t: Int64(1_710_000_000_000 + step),
                    x: rng.nextDouble(10, 200),
                    y: rng.nextDouble(10, 300),
                    w: 96,
                    h: 72,
                    ext: saved.ext,
                    cropX: 0.1, cropY: 0.1, cropW: 0.8, cropH: 0.8,
                    layerId: rng.nextBool() ? nil : secondaryLayer.id
                )
                doc.images[pageKey, default: []].append(item)
                XCTAssertNotNil(InkAssetStore.shared.loadImage(id: imgID, ext: saved.ext, for: fakePDF))
                InkAssetStore.shared.removeAsset(id: imgID, ext: saved.ext, for: fakePDF)

            case 7:
                // Deep Link + JumpBackStack push/remove/pop
                let targetSlot = slots[rng.nextInt(slots.count)]
                let link = PageDeepLink(
                    id: "lk-\(step)",
                    t: Int64(1_710_000_000_000 + step),
                    x: rng.nextDouble(20, 260),
                    y: rng.nextDouble(30, 500),
                    label: "P.\(targetSlot.index + 1)",
                    targetPageKey: targetSlot.key
                )
                doc.links[pageKey, default: []].append(link)
                jumpStack.push(JumpBackEntry(bookRelativePath: "ChaosBook.pdf", pageKey: pageKey, pageNumber: slot.index + 1))
                XCTAssertLessThanOrEqual(jumpStack.count, 20)
                if step % 5 == 0 {
                    jumpStack.removeEntries(bookRelativePath: "ChaosBook.pdf", pageKey: pageKey)
                }

            case 8:
                // Hobonichi hitTestSpread + quick capture + note metadata
                _ = HobonichiEngine.hitTestSpread(
                    at: CGPoint(x: rng.nextDouble(0, Double(slot.size.width)), y: rng.nextDouble(0, Double(slot.size.height))),
                    slot: slot,
                    doc: doc,
                    allSlots: slots,
                    isHobo: true
                )
                DocumentNoteSearch.setPageTitleAndTag(title: "Chaos \(step)", tag: "#soak", for: slot, in: &doc)
                if step % 4 == 0 {
                    _ = HobonichiEngine.appendQuickCapture("Cap \(step) — üöä 🚀", into: &doc, referenceDate: refDate)
                }

            default:
                // DocumentNoteSearch query pass
                _ = DocumentNoteSearch.search(query: step % 2 == 0 ? "#soak" : "Task", doc: doc, slots: slots, isHobonichi: true)
            }
        }

        // Round-trip save & reload verifies full schema & zero NaN/Inf JSON failure
        try doc.save(for: fakePDF)
        let reloaded = InkDocument.load(for: fakePDF)
        XCTAssertEqual(reloaded.pages.values.reduce(0) { $0 + $1.count }, doc.pages.values.reduce(0) { $0 + $1.count })
        XCTAssertEqual(reloaded.tapes.values.reduce(0) { $0 + $1.count }, doc.tapes.values.reduce(0) { $0 + $1.count })
        XCTAssertEqual(reloaded.links.values.reduce(0) { $0 + $1.count }, doc.links.values.reduce(0) { $0 + $1.count })
    }

    func testWALCrashRecoveryUnicodeAndTwoDeviceCRDTConvergenceSoak() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("v6-wal-soak-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let pdfURL = tmpDir.appendingPathComponent("Convergence.pdf")

        // Device A writes base doc
        var docA = InkDocument.empty(name: "Convergence.pdf")
        let sBase = InkStroke(
            id: "base-1", t: 1000, tool: "pen", style: "ball", color: "#1c1c1e", size: 2.0,
            pts: [10, 10, 0.5, 60, 60, 0.5], straight: false,
            _bakedSmooth: true, _smoothLevel: 3, _sens: 1.0, _smartShape: nil
        )
        docA.pages["1"] = [sBase]
        try docA.save(for: pdfURL)

        // Rapid burst of 40 WAL appends including Arabic, German umlauts, emoji, empty lines, and garbage tails
        let unicodeSamples = ["ملاحظة طبية #قلب", "Prüfungsvorbereitung — äöüß", "Exam TODO 🚀✨", "Line\nwith\nbreaks"]
        var prev = docA
        for i in 0..<40 {
            var next = prev
            let st = InkStroke(
                id: "wa-\(i)", t: Int64(2000 + i), tool: "pen", style: i % 2 == 0 ? "fountain" : "ball",
                color: "#007aff", size: 2.2, pts: [Double(i * 4), 20, 0.5, Double(i * 4 + 12), 40, 0.7],
                straight: false, _bakedSmooth: true, _smoothLevel: 3, _sens: 1.0, _smartShape: nil
            )
            next.pages["1", default: []].append(st)
            if i % 4 == 0 {
                let txt = InkTextBox(
                    id: "wt-\(i)", t: Int64(3000 + i), x: 40, y: Double(40 + i * 2), w: 220,
                    text: unicodeSamples[i % unicodeSamples.count], fontSize: 13.0, lineHeight: 21.0
                )
                next.texts["1", default: []].append(txt)
            }
            if i == 10 {
                next.tapes["1"] = [StudyTapeItem(id: "wtp-1", t: 4000, x: 10, y: 10, w: 80, h: 20, color: "#e8a838")]
                _ = StudyToolsEngine.toggleExtendedMargin(forPageKey: "1", template: "grid", fraction: 0.40, in: &next)
                _ = StudyToolsEngine.togglePinnedPage(forPageKey: "1", in: &next)
                next.links["1"] = [PageDeepLink(id: "wlk-1", t: 4001, x: 20, y: 20, label: "P.2", targetPageKey: "2")]
            }
            let deltas = try XCTUnwrap(InkWALStore.computeDelta(from: prev, to: next))
            try InkWALStore.append(deltas, for: pdfURL)
            // Inject blank lines & truncated JSON tails mid-stream to simulate abrupt crashes
            if i % 10 == 5 {
                let h = try FileHandle(forWritingTo: InkWALStore.walURL(for: pdfURL))
                try h.seekToEnd()
                try h.write(contentsOf: Data("\n\n{\"op\":\"putText\",\"t\":99".utf8))
                try h.write(contentsOf: Data("\n".utf8))
                try h.close()
            }
            prev = next
        }

        // Crash replay must recover 100% of valid strokes, unicode texts, tape, extended margin, pin & link
        let recovered = InkDocument.load(for: pdfURL)
        XCTAssertEqual(recovered.pages["1"]?.count, 41)
        XCTAssertEqual(recovered.texts["1"]?.count, 10)
        XCTAssertEqual(recovered.texts["1"]?.first?.text, unicodeSamples[0])
        XCTAssertEqual(recovered.tapes["1"]?.count, 1)
        XCTAssertEqual(recovered.extendedMargins["1"]?.template, "grid")
        XCTAssertEqual(recovered.pinnedPages["1"]?.on, true)
        XCTAssertEqual(recovered.links["1"]?.count, 1)

        // Compact & verify `.ink.wal` is deleted
        try recovered.save(for: pdfURL)
        XCTAssertEqual(InkWALStore.walFileSize(for: pdfURL), 0)

        // Concurrent 2-device CRDT merge via WireCodec + StudyExtrasLogPayload (order-independent convergence!)
        let enc = JSONEncoder()
        var sMac = InkStroke(
            id: "mac-1", t: 5000, tool: "highlighter", style: "ball", color: "#ffde59", size: 12.0,
            pts: [10, 100, 0.5, 200, 100, 0.5], straight: true,
            _bakedSmooth: false, _smoothLevel: 0, _sens: 1.0, _smartShape: nil
        )
        sMac.layerId = "ly-exam"
        let shardA = try WireCodec.encodePageShard(key: "1", strokes: recovered.pages["1"] ?? [])
        let shardB = try WireCodec.encodePageShard(key: "1", strokes: [sMac])
        let extraA = WireCodec.StudyExtrasLogPayload(
            v: 1,
            tapes: recovered.tapes,
            layers: [AnnotationLayer(id: "ly-exam", name: "Exam", visible: true, order: 1, t: 4500)],
            extendedMargins: recovered.extendedMargins,
            pinnedPages: recovered.pinnedPages,
            links: recovered.links
        )
        let extraB = WireCodec.StudyExtrasLogPayload(
            v: 1,
            tapes: ["1": [StudyTapeItem(id: "wtp-1", t: 9999, x: 10, y: 10, w: 80, h: 20, color: "#e8a838", revealed: true)]]
        )

        let eA = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "log_ipad_p1.json", bytes: shardA))
        let eB = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "log_mac_p1.json", bytes: shardB))
        let exA = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "study.ipad.json.gz", bytes: WireCodec.gzipCompress(enc.encode(extraA))))
        let exB = try XCTUnwrap(DriveSyncManager.parseRemoteEntryStatic(name: "study.mac.json.gz", bytes: WireCodec.gzipCompress(enc.encode(extraB))))

        let ab = DriveSyncManager.combineRemoteEntriesStatic(
            DriveSyncManager.combineRemoteEntriesStatic(eA, eB),
            DriveSyncManager.combineRemoteEntriesStatic(exA, exB)
        )
        let ba = DriveSyncManager.combineRemoteEntriesStatic(
            DriveSyncManager.combineRemoteEntriesStatic(eB, eA),
            DriveSyncManager.combineRemoteEntriesStatic(exB, exA)
        )
        XCTAssertEqual(ab.strokes?.count, 42)
        XCTAssertEqual(ba.strokes?.count, 42)
        XCTAssertEqual(ab.tapes?["1"]?.first?.isRevealed, true)
        XCTAssertEqual(ba.tapes?["1"]?.first?.isRevealed, true)
        XCTAssertEqual(ab.layers?.first?.id, "ly-exam")
        XCTAssertEqual(ba.layers?.first?.id, "ly-exam")
    }

    func test2500PageTextbookFuzzAndStrokePathCacheSoak() throws {
        // 1. 2,500-page virtual slot build + Extended Margins + hidden/restored + Annotated-Only filter
        var doc = InkDocument.empty(name: "Harrison2500.pdf")
        let sizes = Array(repeating: CGSize(width: 595, height: 842), count: 2500)
        for p in stride(from: 10, through: 2500, by: 250) {
            _ = StudyToolsEngine.toggleExtendedMargin(forPageKey: "\(p)", template: "lined", fraction: 0.40, in: &doc)
        }
        doc.removed["100"] = PageMark(on: true, t: 100)
        doc.removed["200"] = PageMark(on: true, t: 100)
        _ = StudyToolsEngine.togglePinnedPage(forPageKey: "50", in: &doc)
        doc.pages["1"] = [
            InkStroke(id: "h1", t: 1, tool: "pen", style: "ball", color: "#1c1c1e", size: 2.0, pts: [10, 10, 0.5, 40, 40, 0.5], straight: false, _bakedSmooth: true, _smoothLevel: 3, _sens: 1.0, _smartShape: nil)
        ]

        let t0 = CFAbsoluteTimeGetCurrent()
        let slots = doc.buildPageSlots(pdfPageSizes: sizes)
        let ann = doc.annotatedPageKeys(slots: slots)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        XCTAssertEqual(slots.count, 2498)
        XCTAssertTrue(ann.contains("1"))
        XCTAssertTrue(ann.contains("50"))
        XCTAssertTrue(ann.contains("10"))
        XCTAssertLessThan(elapsedMs, 2500.0, "2,500-page virtual slot build + annotated filter must remain fast")

        // 2. StrokePathCache 1,000 dense strokes + purge churn
        StrokePathCache.shared.purge()
        StrokePathCache.shared.resetCounters()
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        var dense: [InkStroke] = []
        dense.reserveCapacity(1000)
        for i in 0..<1000 {
            let x = Double((i % 25) * 14 + 10)
            let y = Double((i / 25) * 9 + 10)
            dense.append(InkStroke(
                id: "d-\(i)", t: Int64(1000 + i), tool: "pen", style: i % 2 == 0 ? "fountain" : "ball",
                color: "#1c1c1e", size: 2.0, pts: [x, y, 0.3, x + 6, y + 3, 0.8, x + 12, y, 0.4, x + 18, y + 4, 0.6],
                straight: false, _bakedSmooth: true, _smoothLevel: 3, _sens: 1.0, _smartShape: nil
            ))
        }
        for s in dense { StrokeGeometry.drawCommittedStroke(s, in: ctx) }
        for s in dense { StrokeGeometry.drawCommittedStroke(s, in: ctx) }
        let stats = StrokePathCache.shared.snapshotCounts()
        XCTAssertEqual(stats.misses, 1000)
        XCTAssertEqual(stats.hits, 1000)
        StrokePathCache.shared.purge()

        // 3. Adversarial Fuzz of CommandPaletteEngine & DocumentNoteSearch
        let huge = String(repeating: "a", count: 5000)
        let fuzzQueries = ["", "   \n\t", huge, ":0", ":-5", ":999999", "p 0", "page 999999", "مراجعة #طب", "🚀✨🎯", ".*+?[](){}"]
        let candidates = CommandPaletteEngine.defaultActions(hasOpenDocument: true, isPadPlatform: true)
        for q in fuzzQueries {
            _ = CommandPaletteEngine.search(query: q, candidates: candidates, maxPageCount: 2500)
            _ = DocumentNoteSearch.search(query: q, doc: doc, slots: Array(slots.prefix(50)), isHobonichi: false)
        }
    }

    func testResponsiveLayoutAndStandbyMatrix() {
        let widths: [CGFloat] = [320, 375, 393, 430, 820, 1180, 1280, 1440]
        for w in widths {
            let m = DesignTokens.AdaptiveMetrics.forWidth(w)
            XCTAssertGreaterThanOrEqual(m.gridColumnCount, 2)
            XCTAssertGreaterThan(m.cardWidth, 80.0)
            XCTAssertGreaterThanOrEqual(m.minHitTarget, 32.0)
            let total = CGFloat(m.gridColumnCount) * m.cardWidth
                + CGFloat(max(0, m.gridColumnCount - 1)) * m.gridSpacing
                + m.horizontalPadding * 2
            XCTAssertLessThanOrEqual(total, w + 0.5)
        }

        let thermals: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]
        for th in thermals {
            for lpm in [false, true] {
                let budget = PowerGovernor.computeBudget(thermal: th, lowPower: lpm)
                for s in 0..<SyncStandbyPolicy.standbyCutoffStage {
                    let delay = SyncStandbyPolicy.nextDelaySeconds(stage: s, multiplier: budget.syncIntervalMultiplier)
                    XCTAssertNotNil(delay)
                    XCTAssertGreaterThanOrEqual(delay ?? 0, 6)
                }
                XCTAssertNil(
                    SyncStandbyPolicy.nextDelaySeconds(stage: SyncStandbyPolicy.standbyCutoffStage, multiplier: budget.syncIntervalMultiplier),
                    "Standby cutoff must reach nil (0 wakeups) for thermal=\(th.rawValue) lpm=\(lpm)"
                )
            }
        }
    }

    func testStudyOnlyBooksHasAnyContentAndWALBaselineAfterRemoteMerge() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("v6-studyonly-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Each study-extra-only book (zero strokes & zero texts) must report hasStudyExtras & hasAnyContent == true
        let variants: [(String, (inout InkDocument) -> Void)] = [
            ("tapes", { $0.tapes["1"] = [StudyTapeItem(id: "t1", t: 10, x: 10, y: 10, w: 60, h: 20, color: "#e8a838")] }),
            ("images", { $0.images["1"] = [InkImageItem(id: "im1", t: 10, x: 10, y: 10, w: 80, h: 60)] }),
            ("links", { $0.links["1"] = [PageDeepLink(id: "lk1", t: 10, x: 10, y: 10, label: "P.2", targetPageKey: "2")] }),
            ("layers", { _ = StudyToolsEngine.addLayer(name: "Notes", to: &$0) }),
            ("pinned", { _ = StudyToolsEngine.togglePinnedPage(forPageKey: "1", in: &$0) }),
            ("extMargin", { _ = StudyToolsEngine.toggleExtendedMargin(forPageKey: "1", in: &$0) })
        ]
        for (name, mutate) in variants {
            var doc = InkDocument.empty(name: "\(name).pdf")
            XCTAssertFalse(doc.hasStudyExtras)
            XCTAssertFalse(doc.hasAnyContent)
            mutate(&doc)
            XCTAssertTrue(doc.hasStudyExtras, "\(name) must set hasStudyExtras")
            XCTAssertTrue(doc.hasAnyContent, "\(name) must set hasAnyContent")
            let pdfURL = tmpDir.appendingPathComponent("\(name).pdf")
            try doc.save(for: pdfURL)
            let reloaded = InkDocument.load(for: pdfURL)
            XCTAssertTrue(reloaded.hasStudyExtras, "\(name) must reload with hasStudyExtras")
            XCTAssertTrue(reloaded.hasAnyContent, "\(name) must reload with hasAnyContent")
        }

        // Updating walBaselineDoc after a remote merge ensures next local stroke emits ONLY 1 WAL entry
        let localBefore = InkDocument.empty(name: "Merge.pdf")
        var remoteMerged = localBefore
        remoteMerged.pages["1"] = [
            InkStroke(id: "rem-1", t: 100, tool: "pen", style: "ball", color: "#1c1c1e", size: 2.0, pts: [10, 10, 0.5, 40, 10, 0.5], straight: false, _bakedSmooth: true, _smoothLevel: 3, _sens: 1.0, _smartShape: nil),
            InkStroke(id: "rem-2", t: 101, tool: "pen", style: "ball", color: "#1c1c1e", size: 2.0, pts: [10, 20, 0.5, 40, 20, 0.5], straight: false, _bakedSmooth: true, _smoothLevel: 3, _sens: 1.0, _smartShape: nil)
        ]
        let walBaselineAfterMerge = remoteMerged
        var afterOneLocalEdit = remoteMerged
        afterOneLocalEdit.pages["1"]?.append(
            InkStroke(id: "loc-1", t: 200, tool: "pen", style: "ball", color: "#007aff", size: 2.0, pts: [10, 30, 0.5, 40, 30, 0.5], straight: false, _bakedSmooth: true, _smoothLevel: 3, _sens: 1.0, _smartShape: nil)
        )
        let deltas = try XCTUnwrap(InkWALStore.computeDelta(from: walBaselineAfterMerge, to: afterOneLocalEdit))
        XCTAssertEqual(deltas.count, 1)
        XCTAssertEqual(deltas[0].op, "addStroke")
        XCTAssertEqual(deltas[0].stroke?.id, "loc-1")
    }
}
