import Foundation
import Darwin

// Use a continuous monotonic clock. Device sleep is part of the elapsed
// background interval, even though no process CPU can accrue while suspended.
private func powerClockMS() -> Int64 {
    Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000)
}

#if canImport(UIKit) && os(iOS)
import UIKit
#endif

/// A zero-length observation has no rate. Missing device readings are omitted.
public struct PowerWindowPayload: Codable, Sendable, Equatable {
    public let state: String
    public let windowMS: Int64
    public let powerSource: String
    public let thermalState: String
    public let batteryPct: Double?
    public let startBatteryPct: Double?
    public let cpuTimeMS: Double?
    public let footprintMiB: Double?
    public let networkBytes: Int64?
    public let locationMS: Int64?
    public internal(set) var metricKit: [String: Double]? = nil

    static func systemReport(windowMS: Int64, metrics: [String: Double]) -> Self? {
        guard (1...172_800_000).contains(windowMS) else { return nil }
        let counters = metrics.filter { key, value in
            guard value.isFinite && value >= 0 else { return false }
            switch key {
            case "foreground_ms", "background_ms", "background_audio_ms", "background_location_ms":
                return value <= Double(windowMS)
            case "cpu_ms", "gpu_ms": return value <= Double(windowMS) * 64
            case "wifi_bytes", "cellular_bytes": return value <= Double(1 << 50)
            default: return false
            }
        }
        guard !counters.isEmpty else { return nil }
        return Self(state: "system_report", windowMS: windowMS, powerSource: "unknown", thermalState: "unknown",
                    batteryPct: nil, startBatteryPct: nil, cpuTimeMS: nil, footprintMiB: nil, networkBytes: nil,
                    locationMS: nil, metricKit: counters)
    }

    enum CodingKeys: String, CodingKey {
        case metricKit = "metric_kit", state, windowMS = "window_ms", powerSource = "power_source", thermalState = "thermal_state"
        case batteryPct = "battery_pct", startBatteryPct = "start_battery_pct"
        case cpuTimeMS = "cpu_time_ms", footprintMiB = "footprint_mib"
        case networkBytes = "network_bytes", locationMS = "location_ms"
    }
}

struct PowerReading: Sendable {
    let time: Int64
    let source: String
    let battery: Double?
    let thermal: String
    let cpu: Double?
    let footprint: Double?

    func window(since start: PowerReading?, state: String, mixed: Bool = false,
                bytes: Int64? = nil, location: Int64? = nil) -> PowerWindowPayload? {
        let ms = start.map { time - $0.time } ?? 0
        guard start == nil || (1...86_400_000).contains(ms) else { return nil }
        let sourceChanged = mixed || (start != nil && start?.source != source)
        var cpuDelta: Double?
        if let before = start?.cpu, let after = cpu, (0...Double(ms)*64).contains(after - before) {
            cpuDelta = after - before
        }
        let level = battery.flatMap { (0...100).contains($0) ? $0 : nil }
        let size = footprint.flatMap { (0...1_048_576).contains($0) ? $0 : nil }
        let count = bytes.flatMap { ms > 0 && (0...(1 << 50)).contains($0) ? $0 : nil }
        let active = location.flatMap { ms > 0 && (0...ms).contains($0) ? $0 : nil }
        guard thermal != "unknown" || level != nil || size != nil || cpuDelta != nil || count != nil || active != nil else { return nil }
        return PowerWindowPayload(
            state: state, windowMS: ms, powerSource: sourceChanged ? "mixed" : source,
            thermalState: thermal, batteryPct: level,
            startBatteryPct: level == nil ? nil : start?.battery.flatMap { (0...100).contains($0) ? $0 : nil },
            cpuTimeMS: cpuDelta, footprintMiB: size, networkBytes: count, locationMS: active
        )
    }
}

/// One serial worker per opted-in monitor. No background timer or location request.
/// Retain the monitor and call transition when the business scene changes.
public final class CaliperPowerMonitor: @unchecked Sendable {
    private let client: CaliperClient
    private let queue = DispatchQueue(label: "caliper.power.windows", qos: .utility)
    private var start: PowerReading?
    private var scene = "unknown"
    private var foreground = true
    private var mixed = false
    private var bytes: Int64?
    private var locationStart: Int64?
    private var locationTotal: Int64?

    public init(client: CaliperClient) { self.client = client }

    /// App-accounted payload bytes. Do not combine multiple observers of the same request.
    public func recordNetworkBytes(_ count: Int64) {
        guard (0...(1 << 50)).contains(count) else { return }
        queue.async {
            guard self.start != nil else { return }
            self.bytes = min((self.bytes ?? 0) + count, 1 << 50)
        }
    }

    /// Task-level coverage only. Ignore local cache hits and count redirects once.
    func recordNetworkMetrics(_ metrics: URLSessionTaskMetrics) {
        var total: Int64?
        for tx in metrics.transactionMetrics where tx.resourceFetchType == .networkLoad {
            let values = [tx.countOfRequestHeaderBytesSent, tx.countOfRequestBodyBytesSent,
                          tx.countOfResponseHeaderBytesReceived, tx.countOfResponseBodyBytesReceived]
            for value in values {
                guard (0...(1 << 50)).contains(value) else { return }
                total = (total ?? 0) + value
                guard (total ?? 0) <= 1 << 50 else { return }
            }
        }
        if let total { recordNetworkBytes(total) }
    }

    /// Call with the aggregate state of app-owned location sessions, including initial false.
    public func setLocationActive(_ enabled: Bool) {
        queue.async {
            let now = powerClockMS()
            self.locationTotal = (self.locationTotal ?? 0) + max(0, now - (self.locationStart ?? now))
            self.locationStart = enabled ? now : nil
        }
    }

    /// Supply battery state from a public, main-actor UIDevice read. This method
    /// never enables battery monitoring or keeps the process alive in background.
    public func transition(scene: String, foreground: Bool, batteryPct: Double? = nil, onBattery: Bool? = nil) {
        let name = String(scene.prefix(64))
        queue.async {
            let now = powerClockMS()
            let duration = self.locationTotal.map { $0 + max(0, now - (self.locationStart ?? now)) }
            defer {
                self.scene = name.isEmpty ? "unknown" : name
                self.foreground = foreground
                self.mixed = false
                self.bytes = nil
                if self.locationStart != nil { self.locationStart = now }
                if self.locationTotal != nil { self.locationTotal = 0 }
            }
            guard self.client.isCollectorEnabled("power_window") else { self.start = nil; return }
            let end = PowerReading(
                time: now, source: onBattery.map { $0 ? "battery" : "external" } ?? "unknown",
                battery: batteryPct, thermal: CaliperThermalBatteryProbe.thermalLevelString(ProcessInfo.processInfo.thermalState),
                cpu: CaliperSystemMetrics.processCPUMilliseconds(),
                footprint: CaliperSystemMetrics.physicalFootprintKiB().map { $0 / 1024 }
            )
            defer { self.start = end }
            guard let previous = self.start, let payload = end.window(
                since: previous, state: self.foreground ? "foreground" : "background",
                mixed: self.mixed, bytes: self.bytes, location: duration
            ) else { return }
            self.client.enqueue(kind: "power_window", payload: .power(payload), scene: self.scene)
        }
    }

    public func powerSourceChanged() { queue.async { self.mixed = true } }
}

#if canImport(UIKit) && os(iOS)
/// Install once on the main actor. UIKit owns the battery reading. All CPU,
/// memory, encoding, quota and delivery work stays off the main actor.
@MainActor public final class CaliperPowerObserver: NSObject {
    public let monitor: CaliperPowerMonitor
    private var scene: String
    private var foreground: Bool
    private var timer: Timer?
    private var firstCheckpoint = true

    public init(client: CaliperClient, scene: String) {
        self.monitor = CaliperPowerMonitor(client: client)
        self.scene = scene
        foreground = UIApplication.shared.applicationState != .background
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(willEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(sourceChanged), name: UIDevice.batteryStateDidChangeNotification, object: nil)
        checkpoint()
    }
    deinit { timer?.invalidate(); NotificationCenter.default.removeObserver(self) }

    public func enterScene(_ name: String) { scene = name; checkpoint() }
    @objc private func sourceChanged() { monitor.powerSourceChanged() }
    @objc private func didEnterBackground() { foreground = false; checkpoint() }
    @objc private func willEnterForeground() { foreground = true; checkpoint() }

    public func checkpoint() {
        let device = UIDevice.current
        let enabled = device.isBatteryMonitoringEnabled
        let level = enabled && device.batteryLevel >= 0 ? Double(device.batteryLevel) * 100 : nil
        let battery: Bool? = enabled && device.batteryState != .unknown ? device.batteryState == .unplugged : nil
        monitor.transition(scene: scene, foreground: foreground, batteryPct: level, onBattery: battery)
        timer?.invalidate()
        if foreground {
            // Allow the first remote lease to arrive without waiting ten minutes.
            let delay: TimeInterval = firstCheckpoint ? 60 : 600
            firstCheckpoint = false
            timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.checkpoint() }
            }
            timer?.tolerance = delay / 20
        }
    }
}
#endif
