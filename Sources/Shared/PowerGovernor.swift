import Foundation
import CoreGraphics

extension Notification.Name {
    static let powerGovernorBudgetDidChange = Notification.Name("pencilink.powerGovernor.budgetDidChange")
}

/// Zero-timer, event-driven system power & thermal governor shared by iPadOS and macOS.
/// Reacts instantaneously to `ProcessInfo.thermalStateDidChangeNotification` and Low Power Mode
/// (`NSProcessInfoPowerStateDidChange`), allowing renderers, display links, and sync pulses
/// to shed CPU/GPU/radio overhead automatically before fans spin up or battery drains.
final class PowerGovernor {
    static let shared = PowerGovernor()

    struct Budget: Equatable {
        let thermalState: ProcessInfo.ThermalState
        let isLowPowerMode: Bool
        /// Area multiplier applied to PDF raster pixel caps (1.0 nominal, 0.78 fair/LPM, 0.58 serious/critical).
        let pixelAreaMultiplier: CGFloat
        /// Whether offscreen lookahead page prefetching is permitted during scrolling.
        let allowOffscreenPrefetch: Bool
        /// Whether high-res viewport zoom-crop upgrades are permitted.
        let allowZoomCropUpgrades: Bool
        /// Multiplier applied to foreground adaptive Drive Changes-API check intervals.
        let syncIntervalMultiplier: Double
        /// Maximum target FPS for hardware-VSync display links during scrolling.
        let maxScrollFPS: Float
        /// Adaptive inter-page cooldown (ms) between consecutive heavy cold PDF decodes to prevent Intel Turbo Boost spikes.
        let coldDecodeCooldownMs: Int

        var profileLabel: String {
            if thermalState == .critical { return "Thermal Critical" }
            if thermalState == .serious { return "Thermal Serious" }
            if isLowPowerMode { return "Low Power" }
            if thermalState == .fair { return "Thermal Fair" }
            return "Nominal"
        }
    }

    private let lock = NSLock()
    private var currentBudget: Budget
    private var thermalObserver: NSObjectProtocol?
    private var powerObserver: NSObjectProtocol?

    var budget: Budget {
        lock.lock()
        let snap = currentBudget
        lock.unlock()
        return snap
    }

    private init() {
        self.currentBudget = Self.computeBudget(
            thermal: ProcessInfo.processInfo.thermalState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.refresh()
        }
        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        if let o = thermalObserver { NotificationCenter.default.removeObserver(o) }
        if let o = powerObserver { NotificationCenter.default.removeObserver(o) }
    }

    func refresh() {
        let next = Self.computeBudget(
            thermal: ProcessInfo.processInfo.thermalState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        lock.lock()
        let changed = (next != currentBudget)
        currentBudget = next
        lock.unlock()
        if changed {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .powerGovernorBudgetDidChange, object: self)
            }
        }
    }

    static func computeBudget(thermal: ProcessInfo.ThermalState, lowPower: Bool) -> Budget {
        switch thermal {
        case .critical:
            return Budget(
                thermalState: thermal,
                isLowPowerMode: lowPower,
                pixelAreaMultiplier: 0.55,
                allowOffscreenPrefetch: false,
                allowZoomCropUpgrades: false,
                syncIntervalMultiplier: 3.5,
                maxScrollFPS: 30,
                coldDecodeCooldownMs: 55
            )
        case .serious:
            return Budget(
                thermalState: thermal,
                isLowPowerMode: lowPower,
                pixelAreaMultiplier: 0.62,
                allowOffscreenPrefetch: false,
                allowZoomCropUpgrades: false,
                syncIntervalMultiplier: 3.0,
                maxScrollFPS: 45,
                coldDecodeCooldownMs: 32
            )
        case .fair:
            return Budget(
                thermalState: thermal,
                isLowPowerMode: lowPower,
                pixelAreaMultiplier: lowPower ? 0.72 : 0.82,
                allowOffscreenPrefetch: false,
                allowZoomCropUpgrades: true,
                syncIntervalMultiplier: lowPower ? 2.5 : 1.75,
                maxScrollFPS: 60,
                coldDecodeCooldownMs: lowPower ? 24 : 18
            )
        default:
            if lowPower {
                return Budget(
                    thermalState: thermal,
                    isLowPowerMode: true,
                    pixelAreaMultiplier: 0.78,
                    allowOffscreenPrefetch: false,
                    allowZoomCropUpgrades: true,
                    syncIntervalMultiplier: 2.0,
                    maxScrollFPS: 60,
                    coldDecodeCooldownMs: 20
                )
            }
            return Budget(
                thermalState: thermal,
                isLowPowerMode: false,
                pixelAreaMultiplier: 1.0,
                allowOffscreenPrefetch: true,
                allowZoomCropUpgrades: true,
                syncIntervalMultiplier: 1.0,
                maxScrollFPS: 120,
                coldDecodeCooldownMs: 8
            )
        }
    }
}

/// Shared finite idle-sync backoff schedule reaching true **0.00 wakeups/hr** standby after ~3–4 minutes
/// with zero local edits and zero remote Drive changes.
enum SyncStandbyPolicy {
    /// First stage where idle polling cancels completely and returns `nil`.
    static let standbyCutoffStage = 10

    /// Returns the delay (in seconds) until the next lightweight Changes-API pulse,
    /// or `nil` once the app should cancel its timer and enter zero-wakeup standby.
    static func nextDelaySeconds(stage: Int, multiplier: Double = 1.0) -> Int? {
        let s = max(0, stage)
        let baseDelay: Int
        if s < 4 {
            baseDelay = 6
        } else if s < 7 {
            baseDelay = 15
        } else if s < standbyCutoffStage {
            baseDelay = 45
        } else {
            return nil
        }
        return max(6, Int((Double(baseDelay) * max(0.5, multiplier)).rounded()))
    }
}
