import Foundation
import ObjectiveC.runtime
#if canImport(UIKit) && os(iOS)
import UIKit
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

/// Configuration switches for 1-line `CaliperIOSAgent.install(...)` auto-instrumentation.
public struct CaliperIOSAgentOptions: Sendable {
    public var enableNativeCrash: Bool
    public var enableFOOMDetector: Bool
    public var enableWatchdog: Bool
    public var enableMetricKit: Bool
    public var enableFluencyMonitor: Bool
    public var enableResourceMonitor: Bool
    public var resourceSampleIntervalSec: TimeInterval
    public var autoInstrumentViewControllers: Bool
    public var enableThermalMonitor: Bool
    public var enableDailyDiskAudit: Bool
    public var diskQuotaBudgetMiB: Double
    public var watchdogThresholdMS: Int
    public var watchdogPollIntervalMS: Int
    public var stateDirectoryURL: URL?

    public init(
        enableNativeCrash: Bool = true,
        enableFOOMDetector: Bool = true,
        enableWatchdog: Bool = true,
        enableMetricKit: Bool = true,
        enableFluencyMonitor: Bool = true,
        enableResourceMonitor: Bool = true,
        resourceSampleIntervalSec: TimeInterval = 30.0,
        autoInstrumentViewControllers: Bool = true,
        enableThermalMonitor: Bool = true,
        enableDailyDiskAudit: Bool = true,
        diskQuotaBudgetMiB: Double = 500.0,
        watchdogThresholdMS: Int = 3000,
        watchdogPollIntervalMS: Int = 1000,
        stateDirectoryURL: URL? = nil
    ) {
        self.enableNativeCrash = enableNativeCrash
        self.enableFOOMDetector = enableFOOMDetector
        self.enableWatchdog = enableWatchdog
        self.enableMetricKit = enableMetricKit
        self.enableFluencyMonitor = enableFluencyMonitor
        self.enableResourceMonitor = enableResourceMonitor
        self.resourceSampleIntervalSec = max(5.0, resourceSampleIntervalSec)
        self.autoInstrumentViewControllers = autoInstrumentViewControllers
        self.enableThermalMonitor = enableThermalMonitor
        self.enableDailyDiskAudit = enableDailyDiskAudit
        self.diskQuotaBudgetMiB = diskQuotaBudgetMiB
        self.watchdogThresholdMS = watchdogThresholdMS
        self.watchdogPollIntervalMS = watchdogPollIntervalMS
        self.stateDirectoryURL = stateDirectoryURL
    }
}

/// Drop-in 1-line Pure-Native iOS/macOS APM Agent (Zero React Native deps, zero private APIs).
///
/// Automatically wires:
/// - Real-time C/Mach Exception + Unix Signal + NSException crash reporter (`CaliperNativeCrashReporter`)
/// - 9-branch Heuristic Foreground OOM state machine (`CaliperFOOMDetector`)
/// - Off-main-thread Watchdog (real main-thread Mach stack capture) & MetricKit (iOS 14+)
/// - 3-stage Cold Start conservation (`markFirstContentFrame`) from kernel `p_starttime`
/// - `CADisplayLink` fluency windows (Zero-Lie zero-frame preservation) & low-frequency `phys_footprint` + CPU sampling
/// - Zero-swizzle lifecycle & thermal state observers + safe opt-in `UIViewController` scene tracking
/// - Low-frequency bounded sandbox disk audit (`CaliperDiskAuditProbe`)
public final class CaliperIOSAgent: @unchecked Sendable {
    public static let shared = CaliperIOSAgent()

    private let lock = NSLock()
    private var installed = false
    private var _client: CaliperClient?
    private var _crashReporter: CaliperNativeCrashReporter?
    private var _foomDetector: CaliperFOOMDetector?
    private var _watchdog: CaliperMainThreadWatchdog?
    private var _ringLog = CaliperDiagnosticRingLog(maxLines: 500)
    private var observers: [NSObjectProtocol] = []
    private var _lastFOOMClass: FOOMTerminationClass = .none
    private var _currentScene: String = "startup"
    private var _inForeground: Bool = true
    private var _processStartMS: Double = 0
    private var _nativeInitDoneMS: Double = 0
    private var _runtimeInitDoneMS: Double = 0
    private var _firstFrameReported: Bool = false
    private var _resourceTimer: DispatchSourceTimer?
    private var _lastCPUMS: Double?
    private var _lastResourceWallMS: Double?
    private var _fluencyAccumulator = FluencyWindowAccumulator()
    private var _fluencyWindowStartMS: Double = 0
    private var _fluencyWindowScene: String = "startup"
    #if canImport(UIKit) && os(iOS)
    private var _displayLinkSampler: CaliperDisplayLinkSampler?
    #endif
    #if canImport(MetricKit) && os(iOS)
    private var _metricKitBox: AnyObject?
    #endif

    private init() {}

    @discardableResult
    public static func install(
        config: CaliperConfig,
        options: CaliperIOSAgentOptions = CaliperIOSAgentOptions()
    ) -> CaliperClient {
        shared.installInternal(config: config, options: options)
    }

    public static func client() -> CaliperClient? {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        return shared._client
    }

    public static func lastFOOMClassification() -> FOOMTerminationClass {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        return shared._lastFOOMClass
    }

    public static func setScene(_ scene: String) {
        shared.flushFluencyWindowInternal(nextScene: scene)

        shared.lock.lock()
        shared._currentScene = scene
        let c = shared._client
        let cr = shared._crashReporter
        let foom = shared._foomDetector
        shared.lock.unlock()

        c?.setScene(scene)
        cr?.setScene(scene)
        foom?.markForeground(scene: scene)
    }

    /// Records cross-platform runtime bootstrap completion (e.g. Flutter Engine / JS runtime)
    /// on the exact same clock as `p_starttime` / native init to avoid cross-language clock drift.
    public static func markRuntimeInitDone() {
        let nowMS = Date().timeIntervalSince1970 * 1000.0
        shared.lock.lock()
        if shared.installed && shared._runtimeInitDoneMS <= 0 {
            shared._runtimeInitDoneMS = nowMS
        }
        shared.lock.unlock()
    }

    /// Marks initial meaningful UI render once per launch, emitting a stage-conserved Cold Start
    /// event anchored at kernel `kp_proc.p_starttime` (`process_main`).
    public static func markFirstContentFrame(runtimeInitMS: Double? = nil) {
        let nowMS = Date().timeIntervalSince1970 * 1000.0
        shared.lock.lock()
        guard shared.installed, !shared._firstFrameReported, let client = shared._client else {
            shared.lock.unlock()
            return
        }
        shared._firstFrameReported = true
        let startMS = shared._processStartMS > 0 ? shared._processStartMS : nowMS
        let initDoneMS = shared._nativeInitDoneMS > 0 ? shared._nativeInitDoneMS : nowMS
        let runtimeDoneMS = shared._runtimeInitDoneMS
        shared.lock.unlock()

        let total = max(1.0, nowMS - startMS)
        let nativeInit = min(max(0.0, initDoneMS - startMS), total)
        let effectiveRT: Double?
        if let rawRT = runtimeInitMS, rawRT.isFinite {
            effectiveRT = rawRT
        } else if runtimeDoneMS > initDoneMS {
            effectiveRT = runtimeDoneMS - initDoneMS
        } else {
            effectiveRT = nil
        }
        let rt: Double?
        if let rawRT = effectiveRT {
            rt = min(max(0.0, rawRT), max(0.0, total - nativeInit))
        } else {
            rt = nil
        }
        let firstFrame = max(0.0, total - nativeInit - (rt ?? 0.0))

        client.enqueue(
            kind: "startup",
            payload: .startup(StartupPayload(
                totalDurationMS: total,
                nativeInitMS: nativeInit,
                runtimeInitMS: rt,
                firstFrameMS: firstFrame,
                coldStart: true,
                startAnchor: "process_main",
                endAnchor: "first_content_frame",
                result: "success"
            )),
            scene: "startup"
        )
    }

    /// Captures one `phys_footprint` + `getrusage` CPU delta resource window immediately off-main-thread.
    public static func captureResourceSampleNow() {
        shared.captureResourceSampleInternal()
    }

    public static func log(level: String, tag: String, message: String) {
        shared._ringLog.append(level: level, tag: tag, message: message)
    }

    /// Cleanly tears down handlers and observers (primarily for unit tests).
    public static func resetForTesting() {
        shared.lock.lock()
        for obs in shared.observers {
            NotificationCenter.default.removeObserver(obs)
        }
        shared.observers.removeAll()
        shared._resourceTimer?.cancel()
        shared._resourceTimer = nil
        #if canImport(UIKit) && os(iOS)
        let dl = shared._displayLinkSampler
        shared._displayLinkSampler = nil
        #endif
        shared._watchdog?.stop()
        shared._crashReporter?.uninstall()
        shared._watchdog = nil
        shared._crashReporter = nil
        shared._foomDetector = nil
        shared._client = nil
        shared.installed = false
        shared._lastFOOMClass = .none
        shared._currentScene = "startup"
        shared._inForeground = true
        shared._processStartMS = 0
        shared._nativeInitDoneMS = 0
        shared._runtimeInitDoneMS = 0
        shared._firstFrameReported = false
        shared._lastCPUMS = nil
        shared._lastResourceWallMS = nil
        shared._fluencyAccumulator = FluencyWindowAccumulator()
        shared._fluencyWindowStartMS = 0
        shared._fluencyWindowScene = "startup"
        shared.lock.unlock()
        #if canImport(UIKit) && os(iOS)
        if let dl {
            DispatchQueue.main.async { dl.stop() }
        }
        #endif
    }

    private func flushFluencyWindowInternal(nextScene: String?) {
        let nowMS = Date().timeIntervalSince1970 * 1000.0
        lock.lock()
        guard installed, let client = _client, _fluencyWindowStartMS > 0 else {
            if let ns = nextScene {
                _fluencyWindowScene = ns
            }
            lock.unlock()
            return
        }
        let elapsedMS = Int64(max(1.0, nowMS - _fluencyWindowStartMS))
        let acc = _fluencyAccumulator
        let prevScene = _fluencyWindowScene
        _fluencyAccumulator = FluencyWindowAccumulator()
        _fluencyWindowStartMS = nowMS
        if let ns = nextScene {
            _fluencyWindowScene = ns
        }
        lock.unlock()

        // Preserve zero-frame windows truthfully per Zero-Lie contract (never fabricated as 0% jank).
        client.enqueue(
            kind: "fluency_window",
            payload: .fluency(FluencyWindowPayload(
                algorithm: "ios_display_link",
                windowDurationMS: elapsedMS,
                frameCount: acc.frameCount,
                jankFrameCount: acc.jankFrameCount,
                severeJankFrameCount: acc.severeJankFrameCount,
                frameDurationBuckets: acc.frameDurationBuckets
            )),
            scene: prevScene
        )
    }

    private func captureResourceSampleInternal() {
        let nowMS = Date().timeIntervalSince1970 * 1000.0
        guard let footprintKiB = CaliperSystemMetrics.physicalFootprintKiB() else { return }
        let cpuMS = CaliperSystemMetrics.processCPUMilliseconds()

        lock.lock()
        guard installed, let client = _client else {
            lock.unlock()
            return
        }
        let scene = _currentScene
        let foom = _foomDetector
        let prevCPU = _lastCPUMS
        let prevWall = _lastResourceWallMS
        _lastCPUMS = cpuMS
        _lastResourceWallMS = nowMS
        lock.unlock()

        foom?.updateMemoryFootprint(kib: footprintKiB, scene: scene)

        let windowDurationMS: Int64
        let cpuPct: Double
        if let pCPU = prevCPU, let pWall = prevWall, let curCPU = cpuMS, nowMS > pWall {
            let dtWall = nowMS - pWall
            windowDurationMS = Int64(max(1.0, dtWall))
            cpuPct = min(max(0.0, ((curCPU - pCPU) / dtWall) * 100.0), 1600.0)
        } else {
            windowDurationMS = 30_000
            cpuPct = 0.0
        }

        client.enqueue(
            kind: "resource_window",
            payload: .resource(ResourceWindowPayload(
                windowDurationMS: windowDurationMS,
                cpuPct: cpuPct,
                memoryKind: "ios_phys_footprint_kib",
                memoryPeakKiB: footprintKiB,
                memoryAvgKiB: footprintKiB,
                sampleCount: 1
            )),
            scene: scene
        )
    }

    private func installInternal(config: CaliperConfig, options: CaliperIOSAgentOptions) -> CaliperClient {
        lock.lock()
        if installed, let existing = _client {
            lock.unlock()
            return existing
        }

        let stateDir = options.stateDirectoryURL ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("caliper-apm-state")
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)

        let effectiveConfig = CaliperConfig(
            endpointURL: config.endpointURL,
            apiKey: config.apiKey,
            resource: config.resource,
            installSeed: config.installSeed,
            maxQueueSize: config.maxQueueSize,
            maxConsecutiveFailures: config.maxConsecutiveFailures,
            spoolDirectoryURL: config.spoolDirectoryURL ?? stateDir.appendingPathComponent("spool"),
            tracePropagationTargets: config.tracePropagationTargets
        )
        let client = CaliperClient(config: effectiveConfig)
        _client = client

        // 1. Native C/Mach + Signal Crash Reporter (always runs before FOOM check!)
        var priorCrashCount = 0
        if options.enableNativeCrash {
            let reporter = CaliperNativeCrashReporter(directoryURL: stateDir.appendingPathComponent("crashes"))
            priorCrashCount = reporter.install(client: client, enableMachHandler: true, scene: "startup")
            _crashReporter = reporter
        }

        // 2. Heuristic FOOM State Machine
        if options.enableFOOMDetector {
            let foom = CaliperFOOMDetector(directoryURL: stateDir)
            _lastFOOMClass = foom.startSession(
                client: client,
                appVersion: config.resource.appVersion,
                buildNumber: config.resource.buildNumber,
                osVersion: config.resource.osVersion ?? "",
                previousCrashDetected: priorCrashCount > 0,
                initialScene: "startup"
            )
            _foomDetector = foom
        }

        // 3. Watchdog (real main-thread Mach stack capture + DWARF-symbolicable relative addresses)
        if options.enableWatchdog {
            let wd = CaliperMainThreadWatchdog(
                thresholdMS: options.watchdogThresholdMS,
                pollIntervalMS: options.watchdogPollIntervalMS,
                onHangFrames: { durMS, frames in
                    let top = frames.first(where: { $0.inApp == true }) ?? frames.first
                    let fp: String
                    if let top {
                        fp = "ios-watchdog-\(top.module ?? "main")-\(top.address ?? top.symbol)"
                    } else {
                        fp = "ios-watchdog-\(durMS / 500 * 500)"
                    }
                    client.enqueue(
                        kind: "anr",
                        payload: .stability(StabilityPayload(
                            fingerprint: fp,
                            title: "Main Thread Hang (\(durMS)ms)",
                            fatal: false,
                            exceptionType: "WatchdogHang",
                            threadName: "main",
                            frames: Array(frames.prefix(32))
                        )),
                        bypassSampling: true
                    )
                }
            )
            wd.start()
            _watchdog = wd
        }

        // 4. MetricKit (iOS 14+)
        #if canImport(MetricKit) && os(iOS)
        if options.enableMetricKit, #available(iOS 14.0, *) {
            let mk = CaliperMetricKitBridge(client: client)
            mk.start()
            _metricKitBox = mk
        }
        #endif

        // 5. Thermal State Observer (zero swizzle)
        if options.enableThermalMonitor {
            let thermalObs = NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: nil
            ) { _ in
                let snap = CaliperThermalBatteryProbe.captureSnapshot()
                if CaliperThermalBatteryProbe.isSevere(snap) {
                    CaliperThermalBatteryProbe.record(client: client, snapshot: snap)
                }
            }
            observers.append(thermalObs)
        }

        let nowMS = Date().timeIntervalSince1970 * 1000.0
        _processStartMS = CaliperSystemMetrics.processStartEpochMS() ?? nowMS
        _currentScene = "startup"
        _inForeground = true
        _firstFrameReported = false
        _fluencyAccumulator = FluencyWindowAccumulator()
        _fluencyWindowScene = "startup"
        _fluencyWindowStartMS = 0
        _lastCPUMS = CaliperSystemMetrics.processCPUMilliseconds()
        _lastResourceWallMS = nowMS

        // 6. iOS Lifecycle Notifications + CADisplayLink Fluency + Safe Opt-In UIViewController Swizzle
        #if canImport(UIKit) && os(iOS)
        if options.enableFluencyMonitor {
            _fluencyWindowStartMS = nowMS
            let sampler = CaliperDisplayLinkSampler { [weak self] durMS, targetMS in
                guard let self else { return }
                self.lock.lock()
                self._fluencyAccumulator.recordFrame(durationMS: durMS, targetMS: targetMS)
                self.lock.unlock()
            }
            _displayLinkSampler = sampler
            DispatchQueue.main.async { sampler.start() }
        }

        let fgObs = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            self._inForeground = true
            self._fluencyWindowStartMS = Date().timeIntervalSince1970 * 1000.0
            let sampler = self._displayLinkSampler
            self.lock.unlock()
            sampler?.start()
            self._foomDetector?.markForeground()
        }
        let bgObs = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.flushFluencyWindowInternal(nextScene: nil)
            self.lock.lock()
            self._inForeground = false
            let sampler = self._displayLinkSampler
            self.lock.unlock()
            sampler?.stop()
            self._foomDetector?.markBackground()
            Task { try? await client.flush() }
        }
        let termObs = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?._foomDetector?.markCleanTerminate()
        }
        observers.append(contentsOf: [fgObs, bgObs, termObs])

        if options.autoInstrumentViewControllers {
            UIViewController.caliperInstallAutoSceneTracking()
        }
        #endif

        // 6b. Low-frequency off-main-thread phys_footprint + CPU resource monitor
        if options.enableResourceMonitor {
            let intervalMS = Int(options.resourceSampleIntervalSec * 1000.0)
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(
                deadline: .now() + .milliseconds(intervalMS),
                repeating: .milliseconds(intervalMS),
                leeway: .seconds(2)
            )
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let fg = self._inForeground
                self.lock.unlock()
                if fg {
                    self.captureResourceSampleInternal()
                }
            }
            _resourceTimer = timer
            timer.resume()
        }

        // 7. Bounded Daily Disk Audit (background utility queue, at most once per 24h)
        if options.enableDailyDiskAudit {
            let markerURL = stateDir.appendingPathComponent("last_disk_audit.txt")
            let quotaMiB = options.diskQuotaBudgetMiB
            DispatchQueue.global(qos: .utility).async {
                let nowSec = Date().timeIntervalSince1970
                if let prev = try? String(contentsOf: markerURL, encoding: .utf8),
                   let prevSec = Double(prev.trimmingCharacters(in: .whitespacesAndNewlines)),
                   nowSec - prevSec < 86_400 {
                    return
                }
                let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                var roots: [(String, URL)] = [("tmp", tmp)]
                if let caches { roots.append(("cache", caches)) }
                if let docs { roots.append(("documents", docs)) }
                let report = CaliperDiskAuditProbe.auditDirectories(roots: roots)
                CaliperDiskAuditProbe.recordAudit(client: client, report: report, quotaBudgetMiB: quotaMiB)
                try? String(nowSec).write(to: markerURL, atomically: true, encoding: .utf8)
            }
        }

        _nativeInitDoneMS = Date().timeIntervalSince1970 * 1000.0
        installed = true
        lock.unlock()
        _ringLog.append(level: "INFO", tag: "CaliperIOSAgent", message: "installed sdk=\(config.resource.sdkVersion)")
        return client
    }
}

/// Safe forwarding `URLSessionTaskDelegate` proxy preserving host SSL pinning / auth delegate selectors
/// while capturing `URLSessionTaskMetrics` transport waterfalls & W3C `traceparent` correlation automatically.
public final class CaliperAutoURLSessionDelegate: NSObject, URLSessionTaskDelegate, URLSessionDataDelegate {
    private let client: CaliperClient
    private weak var originalDelegate: URLSessionDelegate?

    public init(client: CaliperClient, forwardingTo original: URLSessionDelegate? = nil) {
        self.client = client
        self.originalDelegate = original
        super.init()
    }

    /// Convenience factory creating a `URLSession` wired with `CaliperAutoURLSessionDelegate`.
    public static func makeSession(
        client: CaliperClient,
        configuration: URLSessionConfiguration = .default,
        forwardingTo original: URLSessionDelegate? = nil,
        delegateQueue: OperationQueue? = nil
    ) -> (URLSession, CaliperAutoURLSessionDelegate) {
        let proxy = CaliperAutoURLSessionDelegate(client: client, forwardingTo: original)
        let session = URLSession(configuration: configuration, delegate: proxy, delegateQueue: delegateQueue)
        return (session, proxy)
    }

    /// Injects W3C `traceparent` into `request` when its host matches `client.configuration.tracePropagationTargets`.
    public func instrumentedRequest(_ request: URLRequest, sampled: Bool = true) -> URLRequest {
        CaliperTraceContext.inject(
            into: request,
            targets: client.configuration.tracePropagationTargets,
            collectorEndpointURL: client.configuration.endpointURL,
            sampled: sampled
        ).0
    }

    public override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    public override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let orig = originalDelegate, orig.responds(to: aSelector) {
            return orig
        }
        return super.forwardingTarget(for: aSelector)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        if let tx = metrics.transactionMetrics.last {
            let req = task.currentRequest ?? task.originalRequest
            let reqURL = req?.url
            let collectorURL = client.configuration.endpointURL
            let collectorHost = collectorURL.host?.lowercased()
            let collectorPort = collectorURL.port ?? (collectorURL.scheme?.lowercased() == "https" ? 443 : 80)
            let reqPort = reqURL?.port ?? (reqURL?.scheme?.lowercased() == "https" ? 443 : 80)
            let isCollectorCall = collectorHost != nil &&
                reqURL?.host?.lowercased() == collectorHost &&
                reqPort == collectorPort &&
                (reqURL?.path.hasPrefix("/v1/ingest") ?? false)

            if !isCollectorCall {
                let op = CaliperWebViewProbe.normalizeURL(reqURL?.path.isEmpty == false ? (reqURL?.path ?? "/") : "/")
                let rawMethod = (req?.httpMethod ?? "GET").uppercased()
                let method = ["GET", "POST", "PUT", "PATCH", "DELETE"].contains(rawMethod) ? rawMethod : "GET"
                let code = (task.response as? HTTPURLResponse)?.statusCode ?? 0
                let result: String
                if let err = task.error as NSError? {
                    result = err.code == NSURLErrorCancelled ? "cancelled" : (err.code == NSURLErrorTimedOut ? "timeout" : "failed")
                } else {
                    result = (code >= 500 || code == 0) ? "failed" : "success"
                }
                let dns = deltaMS(tx.domainLookupStartDate, tx.domainLookupEndDate)
                let tcp = deltaMS(tx.connectStartDate, tx.secureConnectionStartDate ?? tx.connectEndDate)
                let tls = deltaMS(tx.secureConnectionStartDate, tx.secureConnectionEndDate)
                let ttfb = deltaMS(tx.requestStartDate, tx.responseStartDate)
                let body = deltaMS(tx.responseStartDate, tx.responseEndDate)
                let total = metrics.taskInterval.duration * 1000.0
                let traceCtx = CaliperTraceContext.parse(
                    traceparent: req?.value(forHTTPHeaderField: CaliperTraceContext.headerName)
                )
                client.enqueue(
                    kind: "network_transport",
                    payload: .networkTransport(NetworkTransportPayload(
                        operation: op,
                        method: method,
                        statusCode: code,
                        result: result,
                        dnsMS: dns,
                        tcpMS: tcp,
                        tlsMS: tls,
                        ttfbMS: ttfb,
                        bodyMS: body,
                        totalMS: max(0, total),
                        connectionReused: tx.isReusedConnection,
                        protocolName: tx.networkProtocolName,
                        traceID: traceCtx?.traceID,
                        spanID: traceCtx?.spanID
                    ))
                )
            }
        }
        if let taskDel = originalDelegate as? URLSessionTaskDelegate {
            taskDel.urlSession?(session, task: task, didFinishCollecting: metrics)
        }
    }

    private func deltaMS(_ start: Date?, _ end: Date?) -> Double? {
        guard let s = start, let e = end else { return nil }
        return max(0, e.timeIntervalSince(s) * 1000.0)
    }
}

#if canImport(UIKit) && os(iOS)
extension UIViewController {
    private static let swizzleOnce: Void = {
        let originalSel = #selector(UIViewController.viewDidAppear(_:))
        let swizzledSel = #selector(UIViewController.caliper_viewDidAppear(_:))
        guard let origMethod = class_getInstanceMethod(UIViewController.self, originalSel),
              let swizMethod = class_getInstanceMethod(UIViewController.self, swizzledSel) else {
            return
        }
        method_exchangeImplementations(origMethod, swizMethod)
    }()

    static func caliperInstallAutoSceneTracking() {
        _ = swizzleOnce
    }

    @objc private func caliper_viewDidAppear(_ animated: Bool) {
        caliper_viewDidAppear(animated)
        let clsName = String(describing: type(of: self))
        // Skip Apple system container VCs (UINavigationController, _UI*, etc.)
        guard !clsName.hasPrefix("UI"), !clsName.hasPrefix("_UI"), !clsName.hasPrefix("SF") else {
            return
        }
        CaliperIOSAgent.setScene(clsName)
    }
}
#endif

#if canImport(SwiftUI)
@available(iOS 15.0, macOS 13.0, *)
public extension View {
    /// Lightweight SwiftUI scene modifier syncing active screen into CaliperClient, CrashReporter, and FOOM detector.
    func caliperScene(_ name: String) -> some View {
        self.onAppear {
            CaliperIOSAgent.setScene(name)
        }
    }
}
#endif
