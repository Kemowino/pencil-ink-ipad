import Foundation
import UIKit
import QuartzCore
import Darwin

struct IOSProcessSnapshot {
    let wallTime: CFTimeInterval
    let userTimeSec: Double
    let sysTimeSec: Double
    let footprintMB: Double
    let threadCount: Int
    let cacheStats: PageRasterCache.TelemetryStats
    let thermalState: ProcessInfo.ThermalState
    let isLowPowerMode: Bool
    let batteryLevel: Float
    let batteryState: UIDevice.BatteryState
}

struct IOSIntervalMetrics {
    let durationSec: Double
    let cpuTotalPercent: Double
    let cpuUserPercent: Double
    let cpuSysPercent: Double
    let footprintMB: Double
    let threadCount: Int
    let cacheStats: PageRasterCache.TelemetryStats
    let thermalLabel: String
    let isLowPowerMode: Bool
    let batteryLabel: String
    let fps: Double
    let p50FrameMs: Double
    let p95FrameMs: Double
    let p99FrameMs: Double
    let hitches: Int
}

/// Real Darwin `mach_task_basic_info` / `task_vm_info` / `task_thread_times_info` telemetry collector for iPadOS / iOS.
enum IOSDiagnosticsCollector {
    static func captureSnapshot() -> IOSProcessSnapshot {
        let now = CACurrentMediaTime()
        let footprintMB = PerformanceBenchmarkSuite.currentFootprintMB()

        // Active + terminated thread CPU times via Mach `TASK_THREAD_TIMES_INFO` & `TASK_BASIC_INFO`
        var userSec = 0.0
        var sysSec = 0.0

        var threadTimes = task_thread_times_info_data_t()
        var ttCount = mach_msg_type_number_t(MemoryLayout<task_thread_times_info_data_t>.size / MemoryLayout<natural_t>.size)
        let krTT = withUnsafeMutablePointer(to: &threadTimes) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(ttCount)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_THREAD_TIMES_INFO), intPtr, &ttCount)
            }
        }
        if krTT == KERN_SUCCESS {
            userSec += Double(threadTimes.user_time.seconds) + Double(threadTimes.user_time.microseconds) / 1_000_000.0
            sysSec += Double(threadTimes.system_time.seconds) + Double(threadTimes.system_time.microseconds) / 1_000_000.0
        }

        var basicInfo = mach_task_basic_info_data_t()
        var biCount = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let krBI = withUnsafeMutablePointer(to: &basicInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(biCount)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &biCount)
            }
        }
        if krBI == KERN_SUCCESS {
            userSec += Double(basicInfo.user_time.seconds) + Double(basicInfo.user_time.microseconds) / 1_000_000.0
            sysSec += Double(basicInfo.system_time.seconds) + Double(basicInfo.system_time.microseconds) / 1_000_000.0
        }

        var tCount = 0
        var threadsList: thread_act_array_t?
        var threadsCount: mach_msg_type_number_t = 0
        if task_threads(mach_task_self_, &threadsList, &threadsCount) == KERN_SUCCESS {
            tCount = Int(threadsCount)
            if let list = threadsList {
                for i in 0..<Int(threadsCount) {
                    mach_port_deallocate(mach_task_self_, list[i])
                }
                let size = vm_size_t(MemoryLayout<thread_act_t>.stride * Int(threadsCount))
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), size)
            }
        }

        let dev = UIDevice.current
        if !dev.isBatteryMonitoringEnabled {
            dev.isBatteryMonitoringEnabled = true
        }

        return IOSProcessSnapshot(
            wallTime: now,
            userTimeSec: userSec,
            sysTimeSec: sysSec,
            footprintMB: footprintMB,
            threadCount: tCount,
            cacheStats: PageRasterCache.shared.snapshotTelemetry(),
            thermalState: ProcessInfo.processInfo.thermalState,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            batteryLevel: dev.batteryLevel,
            batteryState: dev.batteryState
        )
    }

    static func computeInterval(from start: IOSProcessSnapshot, to end: IOSProcessSnapshot, frameDurationsMs: [Double] = []) -> IOSIntervalMetrics {
        let dt = max(0.05, end.wallTime - start.wallTime)
        let du = max(0.0, end.userTimeSec - start.userTimeSec)
        let ds = max(0.0, end.sysTimeSec - start.sysTimeSec)
        let cpuU = (du / dt) * 100.0
        let cpuS = (ds / dt) * 100.0

        let thermalStr: String
        switch end.thermalState {
        case .nominal: thermalStr = "Nominal"
        case .fair: thermalStr = "Fair"
        case .serious: thermalStr = "Serious"
        case .critical: thermalStr = "Critical"
        @unknown default: thermalStr = "Unknown"
        }

        let battStr: String
        if end.batteryLevel >= 0 {
            let pct = Int((end.batteryLevel * 100.0).rounded())
            let stateWord: String
            switch end.batteryState {
            case .charging: stateWord = "Charging"
            case .full: stateWord = "Full"
            case .unplugged: stateWord = "Battery"
            default: stateWord = "Unknown"
            }
            battStr = "\(pct)% (\(stateWord))"
        } else {
            battStr = "Simulator / N/A"
        }

        var fps = 0.0
        var p50 = 0.0
        var p95 = 0.0
        var p99 = 0.0
        var hitches = 0
        if !frameDurationsMs.isEmpty {
            let sorted = frameDurationsMs.sorted()
            let avg = frameDurationsMs.reduce(0.0, +) / Double(frameDurationsMs.count)
            fps = avg > 0 ? (1000.0 / avg) : 0
            p50 = sorted[sorted.count / 2]
            p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
            p99 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))]
            let targetFrameMs = max(8.33, p50 * 1.55)
            hitches = frameDurationsMs.filter { $0 > max(20.0, targetFrameMs) }.count
        }

        return IOSIntervalMetrics(
            durationSec: dt,
            cpuTotalPercent: cpuU + cpuS,
            cpuUserPercent: cpuU,
            cpuSysPercent: cpuS,
            footprintMB: end.footprintMB,
            threadCount: end.threadCount,
            cacheStats: end.cacheStats,
            thermalLabel: thermalStr,
            isLowPowerMode: end.isLowPowerMode,
            batteryLabel: battStr,
            fps: fps,
            p50FrameMs: p50,
            p95FrameMs: p95,
            p99FrameMs: p99,
            hitches: hitches
        )
    }
}

@MainActor
private final class PacingDisplayLinkProxy: NSObject {
    weak var owner: IOSFramePacingProbe?
    init(_ owner: IOSFramePacingProbe) { self.owner = owner }
    @objc func onTick(_ dl: CADisplayLink) {
        owner?.handleTick(dl)
    }
}

/// Main-thread `CADisplayLink` frame-pacing probe with weak target proxy (zero retain cycle, 0 idle cost!).
@MainActor
final class IOSFramePacingProbe {
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private(set) var frameDurationsMs: [Double] = []

    deinit {
        link?.invalidate()
    }

    func start() {
        stop()
        frameDurationsMs.removeAll(keepingCapacity: true)
        lastTimestamp = 0
        let dl = CADisplayLink(target: PacingDisplayLinkProxy(self), selector: #selector(PacingDisplayLinkProxy.onTick(_:)))
        let maxFPS = Float(UIScreen.main.maximumFramesPerSecond)
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: max(60, maxFPS), preferred: max(60, maxFPS))
        dl.add(to: .main, forMode: .common)
        link = dl
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    fileprivate func handleTick(_ dl: CADisplayLink) {
        if lastTimestamp > 0 {
            let ms = (dl.timestamp - lastTimestamp) * 1000.0
            if ms > 1.0 && ms < 500.0 {
                frameDurationsMs.append(ms)
            }
        }
        lastTimestamp = dl.timestamp
    }
}
