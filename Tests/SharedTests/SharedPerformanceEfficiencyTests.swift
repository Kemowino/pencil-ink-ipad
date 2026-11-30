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
}
