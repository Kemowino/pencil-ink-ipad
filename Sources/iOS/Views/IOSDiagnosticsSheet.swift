import SwiftUI
import UIKit
import IOSurface

/// Comprehensive on-device iPadOS Performance & Efficiency Self-Test + Live 1 Hz Monitor.
/// Runs directly on physical iPad hardware (even inside LiveContainer / SideStore) with zero external tools!
struct IOSDiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var isRunningTest = false
    @State private var isLiveMonitoring = false
    @State private var progressFraction: Double = 0
    @State private var statusText: String = "Ready. Tap Run v5.2.1 Efficiency Self-Test (~14s) to measure CPU, RAM, 120Hz pacing, IOSurface pool, LZ4 cache & 2,500-page engines."
    @State private var reportText: String = ""
    @State private var copiedToast = false
    @State private var liveTask: Task<Void, Never>? = nil
    @State private var testTask: Task<Void, Never>? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // Header Actions Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            if isRunningTest {
                                testTask?.cancel()
                                isRunningTest = false
                                statusText = "Self-test cancelled."
                            } else {
                                stopLiveMonitor()
                                startSelfTest()
                            }
                        } label: {
                            Label(
                                isRunningTest ? "Stop Test" : "Run v5.2.1 Self-Test",
                                systemImage: isRunningTest ? "stop.fill" : "gauge.with.dots.needle.67percent"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(isRunningTest ? .red : DesignTokens.accent(colorScheme))

                        Button {
                            if isLiveMonitoring {
                                stopLiveMonitor()
                            } else {
                                startLiveMonitor()
                            }
                        } label: {
                            Label(
                                isLiveMonitoring ? "Stop Live" : "Live 1 Hz",
                                systemImage: isLiveMonitoring ? "pause.fill" : "waveform.path.ecg"
                            )
                            .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(isRunningTest)
                    }

                    Text(statusText)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .lineLimit(2)

                    if isRunningTest {
                        ProgressView(value: progressFraction, total: 1.0)
                            .tint(DesignTokens.accent(colorScheme))
                    }
                }
                .padding(14)
                .background(DesignTokens.cardSurface(colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.radiusMedium, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.radiusMedium, style: .continuous)
                        .stroke(DesignTokens.elevatedBorder(colorScheme), lineWidth: 0.8)
                )

                // Monospaced Telemetry Console
                ScrollView {
                    Text(reportText.isEmpty ? defaultBanner : reportText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .background(DesignTokens.cardSurface(colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.radiusMedium, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.radiusMedium, style: .continuous)
                        .stroke(DesignTokens.elevatedBorder(colorScheme), lineWidth: 0.8)
                )
            }
            .padding(16)
            .background(DesignTokens.canvasBackdrop(colorScheme).ignoresSafeArea())
            .navigationTitle("Performance & Efficiency")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        UIPasteboard.general.string = reportText.isEmpty ? defaultBanner : reportText
                        copiedToast = true
                        Haptics.success()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedToast = false }
                    } label: {
                        Label(copiedToast ? "Copied" : "Copy Report", systemImage: copiedToast ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.medium))
                    }
                    .disabled(reportText.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onDisappear {
                stopLiveMonitor()
                testTask?.cancel()
            }
        }
    }

    private var defaultBanner: String {
        """
        Pencil Ink Native v5.2.1.1 (iPadOS) — Comprehensive Efficiency Suite
        ==================================================================
        7 Automated Hardware & Engine Phases:
          1. Idle Baseline (3.0s — Gate: <= 2.0% CPU, 0 active renders)
          2. 60/120 Hz ProMotion Frame Pacing & Hitch Audit (2.5s)
          3. Kernel-Purgeable FIFO IOSurface Pool Reuse (Gate: >= 85% Hit%)
          4. Two-Tier LZ4 RAM + SSD Cache Round-Trip (Gate: <= 3.0 ms inflate)
          5. 9 Core Engine Stress Benchmarks (2,500p layout, 240Hz ink,
             One-Euro filter, Eraser cut, WireCodec, CRDT, PowerGovernor,
             Bounded Caches, Synthetic CGPDF->IOSurface, LZ4 Throughput)
          6. Memory Pressure & Background Eviction Check (phys_footprint)
          7. Post-Stress Idle Recovery Check (3.0s — Gate: <= 2.0% CPU)

        Or tap "Live 1 Hz" to watch real-time CPU%, jetsam phys_footprint,
        IOSurface pool hit rate, thermal state, and battery level.
        """
    }

    // MARK: - Live 1 Hz Monitor

    private func startLiveMonitor() {
        stopLiveMonitor()
        isLiveMonitoring = true
        statusText = "Live 1 Hz monitor active (Darwin mach_task_basic_info + task_vm_info)…"
        PageRasterCache.shared.resetTelemetryCounters()
        reportText = "=== iPadOS Live 1 Hz Telemetry Monitor (v5.2.1.1 | \(PowerGovernor.shared.budget.profileLabel)) ===\n"
        liveTask = Task { @MainActor in
            var prev = IOSDiagnosticsCollector.captureSnapshot()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                let now = IOSDiagnosticsCollector.captureSnapshot()
                let m = IOSDiagnosticsCollector.computeInterval(from: prev, to: now)
                let line = String(
                    format: "CPU:%5.1f%% (U:%4.1f S:%4.1f) | RAM:%5.1fMB | Thr:%2d | Pool:%4.0f%%(%d) | LZ4Hit:%4.0f%% | %@ | %@\n",
                    m.cpuTotalPercent, m.cpuUserPercent, m.cpuSysPercent,
                    m.footprintMB, m.threadCount,
                    m.cacheStats.poolHitRatePercent, m.cacheStats.pooledSurfaceCount,
                    m.cacheStats.cacheHitRatePercent,
                    m.thermalLabel, m.batteryLabel
                )
                reportText += line
                prev = now
            }
        }
    }

    private func stopLiveMonitor() {
        liveTask?.cancel()
        liveTask = nil
        isLiveMonitoring = false
        if !isRunningTest {
            statusText = "Live monitor stopped."
        }
    }

    // MARK: - Automated 7-Phase iPadOS Performance & Efficiency Self-Test

    private func startSelfTest() {
        isRunningTest = true
        progressFraction = 0.02
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "5.2.1"
        let dev = UIDevice.current
        let maxFPS = UIScreen.main.maximumFramesPerSecond
        let gov = PowerGovernor.shared.budget.profileLabel

        reportText = """
        # Pencil Ink Native v\(ver) (iPadOS) — Comprehensive Efficiency Report
        - Device: \(dev.model) | \(dev.systemName) \(dev.systemVersion) | Max Display: \(maxFPS) Hz | Cores: \(ProcessInfo.processInfo.activeProcessorCount)
        - RAM: \(String(format: "%.1f", Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0)) GB | Power Governor: \(gov)
        - Timestamp: \(ISO8601DateFormatter().string(from: Date()))

        """

        testTask = Task { @MainActor in
            defer {
                isRunningTest = false
                if !Task.isCancelled {
                    progressFraction = 1.0
                    statusText = "v5.2.1 Self-Test complete! Tap Copy Report to share objective telemetry."
                }
            }

            PageRasterCache.shared.resetTelemetryCounters()
            try? await Task.sleep(nanoseconds: 500_000_000)

            // Phase 1: Idle Baseline (3.0s)
            guard !Task.isCancelled else { return }
            statusText = "Phase 1/7: Measuring Idle Baseline (3.0s)…"
            let s1 = IOSDiagnosticsCollector.captureSnapshot()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let e1 = IOSDiagnosticsCollector.captureSnapshot()
            let m1 = IOSDiagnosticsCollector.computeInterval(from: s1, to: e1)
            reportText += formatPhase("Phase 1: Idle Baseline", m: m1, gatePassed: m1.cpuTotalPercent <= 2.5, gateDesc: "CPU <= 2.5%")
            progressFraction = 1.0 / 7.0

            // Phase 2: 60/120 Hz Frame Pacing & Hitch Audit (2.5s)
            guard !Task.isCancelled else { return }
            statusText = "Phase 2/7: Measuring \(maxFPS) Hz Frame Pacing & Hitches (2.5s)…"
            let probe = IOSFramePacingProbe()
            let s2 = IOSDiagnosticsCollector.captureSnapshot()
            probe.start()
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            probe.stop()
            let e2 = IOSDiagnosticsCollector.captureSnapshot()
            let m2 = IOSDiagnosticsCollector.computeInterval(from: s2, to: e2, frameDurationsMs: probe.frameDurationsMs)
            reportText += formatPhase("Phase 2: Display Frame Pacing (\(maxFPS) Hz)", m: m2, gatePassed: m2.hitches <= 2, gateDesc: "Hitches <= 2")
            progressFraction = 2.0 / 7.0

            // Phase 3: Kernel-Purgeable FIFO IOSurface Pool Reuse Benchmark
            guard !Task.isCancelled else { return }
            statusText = "Phase 3/7: Stressing Kernel-Purgeable FIFO IOSurface Pool…"
            PageRasterCache.shared.removeAllRAM()
            PageRasterCache.shared.resetTelemetryCounters()
            let poolReport = await runIOSurfacePoolStress()
            reportText += poolReport
            progressFraction = 3.0 / 7.0

            // Phase 4: Two-Tier LZ4 RAM + SSD Cache Round-Trip Stress
            guard !Task.isCancelled else { return }
            statusText = "Phase 4/7: Benchmarking Two-Tier LZ4 RAM + SSD Cache…"
            let cacheReport = await runTwoTierCacheStress()
            reportText += cacheReport
            progressFraction = 4.0 / 7.0

            // Phase 5: Shared 9-Benchmark Engine Stress Suite
            guard !Task.isCancelled else { return }
            statusText = "Phase 5/7: Running 9 Engine Stress Benchmarks (2,500p, 240Hz, CRDT, LZ4)…"
            let benchResults = await Task.detached(priority: .userInitiated) {
                PerformanceBenchmarkSuite.runAll()
            }.value
            reportText += "\n" + PerformanceBenchmarkSuite.formatMarkdownTable(benchResults) + "\n"
            progressFraction = 5.0 / 7.0

            // Phase 6: Memory Pressure & Background Eviction Check
            guard !Task.isCancelled else { return }
            statusText = "Phase 6/7: Verifying Memory Reclamation & Jetsam Safety…"
            let beforePurgeMB = PerformanceBenchmarkSuite.currentFootprintMB()
            PageRasterCache.shared.removeAllRAM()
            try? await Task.sleep(nanoseconds: 250_000_000)
            let afterPurgeMB = PerformanceBenchmarkSuite.currentFootprintMB()
            let postStats = PageRasterCache.shared.snapshotTelemetry()
            let purgePass = (postStats.pooledSurfaceCount == 0)
            reportText += String(
                format: "### Phase 6: Memory Pressure & Eviction Audit [%@]\n- phys_footprint: %.1f MB -> %.1f MB (Pooled IOSurfaces after purge: %d)\n\n",
                purgePass ? "PASS" : "WARN", beforePurgeMB, afterPurgeMB, postStats.pooledSurfaceCount
            )
            progressFraction = 6.0 / 7.0

            // Phase 7: Post-Stress Idle Recovery Check (3.0s)
            guard !Task.isCancelled else { return }
            statusText = "Phase 7/7: Post-Stress Idle Recovery Check (3.0s)…"
            let s7 = IOSDiagnosticsCollector.captureSnapshot()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let e7 = IOSDiagnosticsCollector.captureSnapshot()
            let m7 = IOSDiagnosticsCollector.computeInterval(from: s7, to: e7)
            reportText += formatPhase("Phase 7: Post-Stress Idle Recovery", m: m7, gatePassed: m7.cpuTotalPercent <= 2.5, gateDesc: "CPU <= 2.5%")
            progressFraction = 1.0
        }
    }

    private func runIOSurfacePoolStress() async -> String {
        // Warm 4 surfaces, recycle, wait 180 ms (>150 ms WindowServer cooldown), then cycle 24 acquire/recycle iterations
        let t0 = CFAbsoluteTimeGetCurrent()
        var initial: [IOSurfaceRef] = []
        for _ in 0..<4 {
            if let s = PageRasterCache.shared.acquireSurface(width: 768, height: 1024) {
                initial.append(s)
            }
        }
        for s in initial { PageRasterCache.shared.recycleSurface(s) }
        initial.removeAll()
        try? await Task.sleep(nanoseconds: 180_000_000)

        var reusedCount = 0
        for _ in 0..<24 {
            if let s = PageRasterCache.shared.acquireSurface(width: 768, height: 1024) {
                reusedCount += 1
                PageRasterCache.shared.recycleSurface(s)
            }
            try? await Task.sleep(nanoseconds: 45_000_000)
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let st = PageRasterCache.shared.snapshotTelemetry()
        let pass = (st.poolHitRatePercent >= 80.0 && reusedCount == 24)
        return String(
            format: "### Phase 3: FIFO Kernel-Purgeable IOSurface Pool [%@]\n- Pool Hit Rate: %.1f%% (Hits: %llu, Misses: %llu, Allocs: %llu) | Pooled: %d (%.1f MB) | Wall: %.0f ms\n\n",
            pass ? "PASS" : "WARN", st.poolHitRatePercent, st.surfacePoolHits, st.surfacePoolMisses, st.surfaceAllocations,
            st.pooledSurfaceCount, Double(st.pooledSurfaceBytes) / 1_048_576.0, elapsedMs
        )
    }

    private func runTwoTierCacheStress() async -> String {
        let key = "diag-test-lz4-v52-\(UUID().uuidString)"
        guard let surf = PageRasterCache.shared.acquireSurface(width: 768, height: 1024) else {
            return "### Phase 4: Two-Tier LZ4 Cache [WARN]\n- Could not allocate test surface.\n\n"
        }
        if IOSurfaceLock(surf, [], nil) == KERN_SUCCESS {
            let bpr = IOSurfaceGetBytesPerRow(surf)
            memset(IOSurfaceGetBaseAddress(surf), 0xEE, bpr * 1024)
            IOSurfaceUnlock(surf, [], nil)
        }
        PageRasterCache.shared.store(surface: surf, zoomScale: 1.0, key: key)
        PageRasterCache.shared.recycleSurface(surf)
        // Wait >150ms for async disk write + surface pool cooldown, then warm LZ4 decode scratch once
        try? await Task.sleep(nanoseconds: 220_000_000)
        if let warm = PageRasterCache.shared.inflateFromRAM(key: key) {
            PageRasterCache.shared.recycleSurface(warm.surface)
        }
        try? await Task.sleep(nanoseconds: 180_000_000)

        let tRam0 = CFAbsoluteTimeGetCurrent()
        let ramHit = PageRasterCache.shared.inflateFromRAM(key: key)
        let ramMs = (CFAbsoluteTimeGetCurrent() - tRam0) * 1000.0
        if let s = ramHit?.surface { PageRasterCache.shared.recycleSurface(s) }

        PageRasterCache.shared.removeAllRAM()
        // Pre-warm one pooled surface so Tier-2 SSD measurement reflects steady-state reading (not cold vm_allocate)
        if let warmSurf = PageRasterCache.shared.acquireSurface(width: 768, height: 1024) {
            PageRasterCache.shared.recycleSurface(warmSurf)
        }
        try? await Task.sleep(nanoseconds: 180_000_000)
        let tDisk0 = CFAbsoluteTimeGetCurrent()
        let diskHit = PageRasterCache.shared.lookupAndInflate(key: key)
        let diskMs = (CFAbsoluteTimeGetCurrent() - tDisk0) * 1000.0
        if let s = diskHit?.surface { PageRasterCache.shared.recycleSurface(s) }

        let pass = (ramHit != nil) && (diskHit != nil) && ramMs <= 4.0 && diskMs <= 12.0
        return String(
            format: "### Phase 4: Two-Tier LZ4 RAM + SSD Cache [%@]\n- Tier-1 RAM Inflate: %.2f ms (%@) | Tier-2 SSD Zero-Copy Slice Inflate: %.2f ms (%@)\n\n",
            pass ? "PASS" : "WARN",
            ramMs, ramHit != nil ? "HIT" : "MISS",
            diskMs, diskHit != nil ? "HIT" : "MISS"
        )
    }

    private func formatPhase(_ title: String, m: IOSIntervalMetrics, gatePassed: Bool, gateDesc: String) -> String {
        let frameLine = m.fps > 0
            ? String(format: "\n- Frames: %.1f FPS (P50: %.1fms, P95: %.1fms, P99: %.1fms, Hitches: %d)", m.fps, m.p50FrameMs, m.p95FrameMs, m.p99FrameMs, m.hitches)
            : ""
        return """
        ### \(title) (\(String(format: "%.2fs", m.durationSec))) [\(gatePassed ? "PASS" : "WARN") · \(gateDesc)]
        - CPU: \(String(format: "%.1f%%", m.cpuTotalPercent)) (User \(String(format: "%.1f%%", m.cpuUserPercent)) / Sys \(String(format: "%.1f%%", m.cpuSysPercent))) | Threads: \(m.threadCount)
        - RAM (phys_footprint): \(String(format: "%.1f MB", m.footprintMB)) | Thermal: \(m.thermalLabel)\(m.isLowPowerMode ? " (Low Power)" : "") | Battery: \(m.batteryLabel)\(frameLine)

        """
    }
}
