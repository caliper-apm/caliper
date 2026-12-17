import Foundation

public struct CaliperConfig: Sendable {
    public let endpointURL: URL
    public let apiKey: String?
    public let resource: ResourceIdentity
    public let installSeed: String
    public let maxQueueSize: Int
    public let maxConsecutiveFailures: Int
    public let spoolDirectoryURL: URL?
    public let tracePropagationTargets: [String]

    public init(
        endpointURL: URL,
        apiKey: String? = nil,
        resource: ResourceIdentity,
        installSeed: String? = nil,
        maxQueueSize: Int = 200,
        maxConsecutiveFailures: Int = 5,
        spoolDirectoryURL: URL? = nil,
        tracePropagationTargets: [String] = []
    ) {
        self.endpointURL = endpointURL
        self.apiKey = apiKey
        self.resource = resource
        self.installSeed = installSeed ?? resource.installHash
        self.maxQueueSize = max(1, min(maxQueueSize, 200))
        self.maxConsecutiveFailures = max(1, maxConsecutiveFailures)
        self.spoolDirectoryURL = spoolDirectoryURL
        self.tracePropagationTargets = tracePropagationTargets
    }
}

/// Thread-safe, off-main-thread, fail-closed Native iOS APM client.
/// Zero React Native dependencies; optional RN adapters call public enqueue/scene/breadcrumb APIs.
public final class CaliperClient: @unchecked Sendable {
    private let config: CaliperConfig
    public var configuration: CaliperConfig { config }
    private let session: URLSession
    private let diskSpool: CaliperDiskQueue?
    private let artifactSpool: CaliperArtifactSpool?
    private let sessionManager: CaliperSessionManager
    private let worker = DispatchQueue(label: "dev.caliper.apm.worker", qos: .utility)
    private let trackerLock = NSLock()
    private var _screenLoadTracker: CaliperScreenLoadTracker?
    private static let maxPendingArtifacts = 8

    private var currentScene: String = "startup"
    private var breadcrumbs = BreadcrumbRingBuffer(capacity: CaliperSessionContext.maxBreadcrumbsCapacity)
    private var queue: [TelemetryEvent] = []
    private var pendingArtifacts: [CaliperPendingArtifact] = []
    private var lease: PolicyLease?
    private var quota = SlidingQuota(windowMS: 86_400_000, cap: 50)
    private var consecutiveFailures = 0
    private var circuitTripped = false

    public init(
        config: CaliperConfig,
        session: URLSession = .shared,
        sessionManager: CaliperSessionManager = CaliperSessionManager()
    ) {
        self.config = config
        self.session = session
        self.sessionManager = sessionManager
        self.diskSpool = config.spoolDirectoryURL.map { CaliperDiskQueue(directoryURL: $0) }
        self.artifactSpool = config.spoolDirectoryURL.map {
            CaliperArtifactSpool(
                directoryURL: $0.appendingPathComponent("artifacts", isDirectory: true),
                maxEntries: Self.maxPendingArtifacts
            )
        }
    }

    deinit {
        cancelPendingScreenLoads()
    }

    public func currentSessionID() -> String {
        sessionManager.currentSessionID
    }

    @discardableResult
    public func onProcessStart(atMS: Int64? = nil) -> String {
        sessionManager.onProcessStart(atMS: atMS)
    }

    @discardableResult
    public func onBackground(atMS: Int64? = nil) -> String {
        sessionManager.onBackground(atMS: atMS)
    }

    @discardableResult
    public func onForeground(atMS: Int64? = nil) -> String {
        worker.sync {
            let previous = sessionManager.currentSessionID
            let id = sessionManager.onForeground(atMS: atMS)
            if id != previous { breadcrumbs = BreadcrumbRingBuffer(capacity: CaliperSessionContext.maxBreadcrumbsCapacity) }
            persistContext()
            return id
        }
    }

    private let persistence = DispatchQueue(label: "dev.caliper.apm.policy", qos: .utility)
    private var managed = false
    private var restoringQuota = false
    private var pendingStartup: (StartupPayload, Int64, String)?
    private var stats = DeliveryStats()
    private var ledgerURL: URL? { config.spoolDirectoryURL?.appendingPathComponent("quota-v1") }

    private var contextPending = false
    private var quotaWritePending = false

    // Called only on worker. Coalesce updates and keep disk I/O on persistence.
    private func persistContext() {
        guard managed, !contextPending, let dir = config.spoolDirectoryURL else { return }
        contextPending = true
        persistence.async { [weak self] in
            guard let self else { return }
            let snapshot = self.worker.sync {
                self.contextPending = false
                return CrashContext(session: self.currentSessionID(), resource: self.config.resource,
                    policy: self.lease?.policyID, rate: self.lease.map { Int($0.ratePPM) },
                    crumbs: Array(self.breadcrumbs.attachSnapshot().suffix(16)))
            }
            try? snapshot.save(to: dir)
        }
    }

    func importFault(_ event: TelemetryEvent, context: CrashContext?) -> Bool {
        if let context, let diskSpool {
            guard let data = try? JSONEncoder().encode(BatchEnvelope(
                sentAtMS: Int64(Date().timeIntervalSince1970 * 1000),
                resource: context.resource, events: [event])) else { return false }
            return diskSpool.enqueue(data)
        }
        return worker.sync {
            guard queue.count < config.maxQueueSize else { return false }
            queue.append(event)
            scheduleUpload()
            return true
        }
    }

    public func deliveryStats() -> DeliveryStats {
        var result = worker.sync { stats }
        result.evictedBatches = diskSpool?.evictedBatches ?? 0
        return result
    }

    private var uploadPending = false
    private var flushing = false

    private func scheduleUpload() {
        guard managed, !uploadPending else { return }
        uploadPending = true
        worker.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self else { return }
            self.uploadPending = false
            guard !self.queue.isEmpty, !self.circuitTripped else { return }
            Task(priority: .utility) { _ = try? await self.flush() }
        }
    }

    /// Only the platform agent opts into automatic refresh. Standalone clients
    /// retain manual policy control and never fetch on construction.
    public func startPolicyRefresh() {
        let start = worker.sync {
            guard !managed else { return false }
            managed = true
            restoringQuota = true
            return true
        }
        guard start else { return }
        persistence.async { [weak self] in
            guard let self else { return }
            do {
                var times: [Int64] = []
                if let url = self.ledgerURL, FileManager.default.fileExists(atPath: url.path) {
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    guard data.count <= 2_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
                    times = try JSONDecoder().decode([Int64].self, from: data)
                }
                let saved = times.sorted()
                let initial = self.worker.sync {
                    self.quota.timestamps = saved
                    self.restoringQuota = false
                    self.persistContext()
                    return self.lease
                }
                if let initial { self.applyLease(initial) }
                self.refreshPolicy()
            } catch {
                self.worker.sync { self.circuitTripped = true }
            }
        }
    }

    private func refreshPolicy() {
        Task(priority: .utility) { [weak self] in
            guard let self else { return }
            var delay: Int64 = 30_000
            do {
                let next = try await config.fetchPolicy(session: session)
                applyLease(next)
                delay = max(1000, min(next.leaseTTLMS, 86_400_000) * 4 / 5)
            } catch {
                worker.sync { self.stats.refreshFailures += 1 }
            }
            persistence.asyncAfter(deadline: .now() + .milliseconds(Int(delay))) { [weak self] in
                self?.refreshPolicy()
            }
        }
    }

    public func applyLease(_ nextLease: PolicyLease) {
        let deferred = worker.sync { () -> (StartupPayload, Int64, String)? in
            lease = nextLease
            quota.cap = nextLease.maxEvents24h
            persistContext()
            guard !restoringQuota else { return nil }
            defer { pendingStartup = nil }
            return pendingStartup
        }
        if let (payload, ts, sid) = deferred {
            let age = Int64(Date().timeIntervalSince1970 * 1000) - ts
            guard (0...60_000).contains(age) else { worker.sync { stats.dropped += 1 }; return }
            enqueue(kind: "startup", payload: .startup(payload), scene: "startup", sessionID: sid, occurredAtMS: ts)
        }
    }

    func recordFirstStartup(_ payload: StartupPayload) {
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        let sid = currentSessionID()
        let deferred = worker.sync {
            guard managed && (restoringQuota || lease == nil) else { return false }
            if pendingStartup == nil {
                pendingStartup = (payload, ts, sid)
                worker.asyncAfter(deadline: .now() + 60) { [weak self] in
                    guard let self, self.pendingStartup?.1 == ts else { return }
                    self.pendingStartup = nil
                    self.stats.dropped += 1
                }
            }
            return true
        }
        if !deferred { enqueue(kind: "startup", payload: .startup(payload), scene: "startup", sessionID: sid, occurredAtMS: ts) }
    }

    /// Read-only check. Does not enqueue, spend quota, or trigger a policy request.
    public func collectionStatus(_ kind: String) -> CollectionStatus {
        worker.sync {
            if circuitTripped { return .circuitOpen }
            if restoringQuota { return .restoringQuota }
            guard let lease else { return .awaitingPolicy }
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            guard lease.isCurrent(now) else { return .expired }
            guard lease.permits(kind) else { return .disabled }
            guard lease.isActive(nowMS: now, installSeed: config.installSeed) else { return .sampledOut }
            return quota.available(now) ? .ready : .quotaExhausted
        }
    }

    public func isCollectorEnabled(_ collector: String) -> Bool {
        worker.sync {
            guard let lease, !circuitTripped else { return false }
            return lease.permits(collector) && lease.isActive(
                nowMS: Int64(Date().timeIntervalSince1970 * 1000), installSeed: config.installSeed)
        }
    }

    /// Pass a static control identifier, never user text, URLs or accessibility labels.
    @discardableResult
    public func recordAction(gesture: String, control: String) -> Bool {
        guard isCollectorEnabled("ui_action"), isCollectorEnabled("span"),
              ["tap", "submit", "scroll", "back", "swipe"].contains(gesture),
              control.range(of: #"^[a-z][a-z_.-]{0,47}\z"#, options: .regularExpression) != nil else { return false }
        guard let payload = CaliperSpan(name: "ui." + gesture + "." + control).end(),
              enqueue(kind: "span", payload: .span(payload)) else { return false }
        addBreadcrumb(category: "ui_action", message: gesture + ":" + control)
        return true
    }

    public func setScene(_ scene: String) {
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        worker.async {
            self.currentScene = scene
            self.breadcrumbs.append(Breadcrumb(
                timestampMS: ts,
                category: "navigation",
                message: CaliperPIIScrubber.scrub("scene:\(scene)")
            ))
            self.persistContext()
        }
    }

    public func addBreadcrumb(category: String, message: String) {
        addBreadcrumb(
            category: category,
            message: message,
            timestampMS: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    public func addBreadcrumb(category: String, message: String, timestampMS: Int64) {
        worker.async {
            let scrubbed = CaliperPIIScrubber.scrub(message)
            self.breadcrumbs.append(Breadcrumb(
                timestampMS: timestampMS,
                category: category,
                message: scrubbed
            ))
            self.persistContext()
        }
    }

    /// Records a validated `screen_load` event (TTID required on success; TTFD never imputed).
    @discardableResult
    public func recordScreenLoad(
        screenName: String,
        ttidMS: Double? = nil,
        ttfdMS: Double? = nil,
        result: String = "success",
        scene: String? = nil,
        occurredAtMS: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        let safeName = CaliperSessionContext.sanitizeScreenName(screenName)
        let validResults: Set<String> = ["success", "aborted", "timeout"]
        let safeResult = validResults.contains(result) ? result : "aborted"
        let clampedTTID: Double? = ttidMS.flatMap {
            ($0.isFinite && $0 >= 0) ? min($0, CaliperSessionContext.maxDurationMS) : nil
        }
        if safeResult == "success" && clampedTTID == nil {
            return false
        }
        let clampedTTFD: Double?
        if let rawTTFD = ttfdMS, rawTTFD.isFinite, rawTTFD >= 0, let ttid = clampedTTID {
            clampedTTFD = min(max(ttid, rawTTFD), CaliperSessionContext.maxDurationMS)
        } else {
            clampedTTFD = nil
        }
        let payload = ScreenLoadPayload(
            screenName: safeName,
            ttidMS: clampedTTID,
            ttfdMS: clampedTTFD,
            result: safeResult
        )
        return enqueue(
            kind: "screen_load",
            payload: .screenLoad(payload),
            scene: scene ?? safeName,
            occurredAtMS: occurredAtMS
        )
    }

    /// Starts tracking a screen load (`start -> first frame -> optional reportFullyDrawn`, 30 s timeout).
    @discardableResult
    public func startScreenLoad(_ screenName: String, waitForFullDisplay: Bool = false) -> CaliperScreenLoadHandle {
        screenLoadTracker().start(screenName: screenName, waitForFullDisplay: waitForFullDisplay)
    }

    @discardableResult
    public func markScreenFirstFrame(_ screenName: String? = nil) -> ScreenLoadPayload? {
        screenLoadTracker().markFirstFrame(screenName: screenName)
    }

    @discardableResult
    public func reportFullyDrawn(_ screenName: String? = nil) -> ScreenLoadPayload? {
        screenLoadTracker().reportFullyDrawn(screenName: screenName)
    }

    @discardableResult
    public func abortScreenLoad(_ screenName: String? = nil) -> ScreenLoadPayload? {
        screenLoadTracker().abort(screenName: screenName)
    }

    /// Starts a bounded generic parent/child span that enqueues `kind = "span"` upon `end(status:)`.
    public func startSpan(
        name: String,
        parent: CaliperSpan? = nil,
        attributes: [String: String] = [:],
        scene: String? = nil
    ) -> CaliperSpan {
        CaliperSpan(
            name: name,
            parent: parent,
            attributes: attributes,
            onEnd: { [weak self] payload, endWallMS in
                _ = self?.enqueue(
                    kind: "span",
                    payload: .span(payload),
                    scene: scene,
                    occurredAtMS: endWallMS
                )
            }
        )
    }

    /// Records a custom multi-stage business journey trace (e.g. article_open_to_readable).
    @discardableResult
    public func recordCustomJourney(
        journeyName: String,
        status: String = "success",
        durationMS: Double? = nil,
        stages: [SceneStage]? = nil,
        errorCode: String? = nil,
        scene: String? = nil
    ) -> Bool {
        let payload = CustomScenePayload(
            journeyName: journeyName,
            status: status,
            durationMS: durationMS,
            errorCode: errorCode,
            stages: stages?.isEmpty == true ? nil : stages
        )
        return enqueue(kind: "custom_scene", payload: .customScene(payload), scene: scene)
    }

    /// Records an opt-in, Zero-PII masked diagnostic artifact (`screenshot` or `layout_snapshot`)
    /// tied to a `crash`, `anr`, or `abnormal_exit` trigger event.
    ///
    /// Validates type/content-type/size/dimensions and remote policy (`diagnostic_artifact` when
    /// `requirePolicyEnabled == true`), enqueues the `diagnostic_artifact` metadata event with
    /// `bypassSampling: true`, and stages the binary payload in a bounded queue/spool for upload
    /// after batch ingestion succeeds. Returns the generated artifact `event_id`, or `nil` if rejected.
    @discardableResult
    public func recordMaskedArtifact(
        artifactType: String,
        triggerEventID: String,
        triggerKind: String,
        contentType: String,
        data: Data,
        widthPx: Int? = nil,
        heightPx: Int? = nil,
        scene: String? = nil,
        requirePolicyEnabled: Bool = true
    ) -> String? {
        let validType: Bool
        switch artifactType {
        case "screenshot":
            validType = contentType == "image/png" || contentType == "image/webp" || contentType == "image/jpeg"
        case "layout_snapshot":
            validType = contentType == "application/json"
        default:
            validType = false
        }
        guard validType else { return nil }

        guard triggerKind == "crash" || triggerKind == "anr" || triggerKind == "abnormal_exit" else {
            return nil
        }

        let trimmedTriggerID = triggerEventID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTriggerID.count >= 8, trimmedTriggerID.count <= 64 else {
            return nil
        }

        guard !data.isEmpty, data.count <= CaliperDiagnosticArtifactBuilder.maxArtifactBytes else {
            return nil
        }

        if let w = widthPx, (w < 0 || w > CaliperDiagnosticArtifactBuilder.maxDimensionPx) {
            return nil
        }
        if let h = heightPx, (h < 0 || h > CaliperDiagnosticArtifactBuilder.maxDimensionPx) {
            return nil
        }

        if requirePolicyEnabled && !isCollectorEnabled("diagnostic_artifact") {
            return nil
        }

        let sha256 = CaliperDiagnosticArtifactBuilder.sha256Hex(data)
        let artifactEventID = UUID().uuidString.lowercased()
        let payload = DiagnosticArtifactPayload(
            artifactType: artifactType,
            triggerEventID: trimmedTriggerID,
            triggerKind: triggerKind,
            contentType: contentType,
            sizeBytes: Int64(data.count),
            sha256: sha256,
            masked: true,
            widthPx: widthPx,
            heightPx: heightPx
        )

        guard enqueue(
            kind: "diagnostic_artifact",
            payload: .diagnosticArtifact(payload),
            scene: scene,
            bypassSampling: true,
            eventID: artifactEventID
        ) else {
            return nil
        }

        stagePendingArtifact(CaliperPendingArtifact(
            eventID: artifactEventID,
            contentType: contentType,
            data: data
        ))
        return artifactEventID
    }

    /// Enqueues an event if lease is active, quota permits, and circuit breaker is closed.
    @discardableResult
    public func enqueue(
        kind: String,
        payload: EventPayload,
        scene: String? = nil,
        windowID: String? = nil,
        sessionID: String? = nil,
        occurredAtMS: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        bypassSampling: Bool = false,
        eventID: String? = nil
    ) -> Bool {
        worker.sync {
            guard !circuitTripped else { return false }
            let now = managed ? Int64(Date().timeIntervalSince1970 * 1000) : occurredAtMS
            if let lease, !lease.isCurrent(now), managed || !bypassSampling { stats.expiredLease += 1 }
            if bypassSampling, managed, let lease, !lease.isCurrent(now) || !lease.permits(kind) {
                stats.denied += 1
                return false
            }
            if !bypassSampling {
                guard !restoringQuota, let lease, lease.permits(kind),
                      lease.isActive(nowMS: now, installSeed: config.installSeed),
                      quota.tryConsume(timestampMS: now) else {
                    stats.denied += 1
                    return false
                }
                if managed, !quotaWritePending, let url = ledgerURL {
                    quotaWritePending = true
                    persistence.async { [self] in
                        let times = worker.sync {
                            quotaWritePending = false
                            return quota.timestamps
                        }
                        do {
                            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try JSONEncoder().encode(times).write(to: url, options: .atomic)
                        } catch {
                            worker.async { [weak self] in self?.circuitTripped = true }
                        }
                    }
                }
            }
            let activePolicyID = lease?.policyID
            let activeRatePPM = lease.map { Int($0.ratePPM) }

            var effectivePayload = payload
            if (kind == "crash" || kind == "anr" || kind == "abnormal_exit"),
               case .stability(let stability) = payload {
                let resolvedCrumbs: [Breadcrumb]
                if let explicit = stability.breadcrumbs, !explicit.isEmpty {
                    resolvedCrumbs = CaliperSessionContext.attachBreadcrumbs(explicit)
                } else {
                    resolvedCrumbs = breadcrumbs.attachSnapshot()
                }
                effectivePayload = .stability(StabilityPayload(
                    fingerprint: stability.fingerprint,
                    title: stability.title,
                    fatal: stability.fatal,
                    exceptionType: stability.exceptionType,
                    threadName: stability.threadName,
                    exitReason: stability.exitReason,
                    processImportance: stability.processImportance,
                    frames: stability.frames,
                    breadcrumbs: resolvedCrumbs.isEmpty ? nil : resolvedCrumbs
                ))
            }

            if queue.count >= config.maxQueueSize {
                stats.dropped += 1
                queue.removeFirst()
            }
            let resolvedEventID: String
            if let explicit = eventID, explicit.count >= 8, explicit.count <= 64 {
                resolvedEventID = explicit
            } else {
                resolvedEventID = UUID().uuidString.lowercased()
            }
            let event = TelemetryEvent(
                eventID: resolvedEventID,
                kind: kind,
                occurredAtMS: occurredAtMS,
                scene: scene ?? currentScene,
                windowID: windowID,
                sessionID: sessionID ?? sessionManager.currentSessionID,
                policyID: activePolicyID,
                sampleRatePPM: activeRatePPM,
                payload: effectivePayload
            )
            queue.append(event)
            scheduleUpload()
            return true
        }
    }

    /// Captures an immediate process resource reading using public Darwin APIs.
    @discardableResult
    public func captureResourceWindow(windowDurationMS: Int64, cpuPct: Double, sampleCount: Int = 1, bypassSampling: Bool = false) -> Bool {
        guard let memKiB = CaliperSystemMetrics.physicalFootprintKiB() else { return false }
        let payload = ResourceWindowPayload(
            windowDurationMS: windowDurationMS,
            cpuPct: max(0, cpuPct),
            memoryKind: "ios_phys_footprint_kib",
            memoryPeakKiB: memKiB,
            memoryAvgKiB: memKiB,
            sampleCount: max(1, sampleCount)
        )
        return enqueue(kind: "resource_window", payload: .resource(payload), bypassSampling: bypassSampling)
    }

    public func pendingCount() -> Int {
        worker.sync { queue.count }
    }

    public func spooledBatchCount() -> Int {
        diskSpool?.count() ?? 0
    }

    public func pendingArtifactCount() -> Int {
        let memIDs: Set<String> = worker.sync { Set(pendingArtifacts.map(\.eventID)) }
        let spooledIDs: Set<String> = Set((artifactSpool?.loadAll() ?? []).map(\.eventID))
        return memIDs.union(spooledIDs).count
    }

    internal func spoolPendingEventsForCrash() {
        guard let spool = diskSpool else { return }
        let eventsToSpool: [TelemetryEvent] = worker.sync {
            guard !queue.isEmpty else { return [] }
            let batch = queue
            queue.removeAll(keepingCapacity: true)
            return batch
        }
        guard !eventsToSpool.isEmpty else { return }
        if let body = try? JSONEncoder().encode(BatchEnvelope(
            sentAtMS: Int64(Date().timeIntervalSince1970 * 1000),
            resource: config.resource,
            events: eventsToSpool
        )) {
            spool.enqueue(body)
        }
    }

    public func currentBreadcrumbs() -> [Breadcrumb] {
        worker.sync { breadcrumbs.snapshot() }
    }

    /// Returns budget-trimmed breadcrumbs (<= 32 768 Go JSON bytes, chronological order)
    /// ready for attachment to `crash` / `anr` / `abnormal_exit` payloads, or `nil` if empty.
    public func attachedBreadcrumbs(maxBytes: Int = CaliperSessionContext.maxBreadcrumbsAttachBytes) -> [Breadcrumb]? {
        worker.sync {
            let list = breadcrumbs.attachSnapshot(maxBytes: maxBytes)
            return list.isEmpty ? nil : list
        }
    }

    internal func pendingEventsSnapshot() -> [TelemetryEvent] {
        worker.sync { queue }
    }

    internal func cancelPendingScreenLoads() {
        trackerLock.lock()
        let tracker = _screenLoadTracker
        _screenLoadTracker = nil
        trackerLock.unlock()
        tracker?.cancelAll()
    }

    private func screenLoadTracker() -> CaliperScreenLoadTracker {
        trackerLock.lock()
        defer { trackerLock.unlock() }
        if let existing = _screenLoadTracker {
            return existing
        }
        let created = CaliperScreenLoadTracker(
            onEmit: { [weak self] payload, scene, ts in
                _ = self?.enqueue(
                    kind: "screen_load",
                    payload: .screenLoad(payload),
                    scene: scene,
                    occurredAtMS: ts
                )
            }
        )
        _screenLoadTracker = created
        return created
    }

    /// Flushes queued events (plus any previously spooled offline batches) to POST /v1/ingest.
    /// On network failure, persists the encoded batch to `diskSpool` so crashes/FOOMs survive offline boots.
    public func flush() async throws -> Int {
        let acquired = worker.sync {
            guard !flushing else { scheduleUpload(); return false }
            flushing = true
            return true
        }
        guard acquired else { return 0 }
        defer { worker.sync { flushing = false } }
        var sentCount = 0

        // 1. Snapshot current in-memory queue up front so no crash/FOOM is lost if spool drain fails offline.
        let eventsToSend: [TelemetryEvent] = worker.sync {
            guard !circuitTripped, !queue.isEmpty else { return [] }
            let batch = queue
            queue.removeAll(keepingCapacity: true)
            return batch
        }
        let currentBody: Data? = if !eventsToSend.isEmpty {
            try JSONEncoder().encode(BatchEnvelope(
                sentAtMS: Int64(Date().timeIntervalSince1970 * 1000),
                resource: config.resource,
                events: eventsToSend
            ))
        } else {
            nil
        }

        // 2. Drain any previously spooled offline batches first.
        if let spool = diskSpool {
            for file in spool.pendingFiles() {
                do {
                    let body = try Data(contentsOf: file)
                    let envelope = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                    guard let records = envelope?["events"] as? [Any], (1...200).contains(records.count) else {
                        throw URLError(.cannotParseResponse)
                    }
                    sentCount += try await postJSONBody(body, expected: records.count)
                    spool.acknowledge(file)
                } catch {
                    if let cur = currentBody, !spool.enqueue(cur) {
                        worker.sync { stats.dropped += eventsToSend.count }
                    }
                    recordTransportFailure()
                    throw error
                }
            }
        }

        guard let body = currentBody else {
            await flushPendingArtifacts()
            return sentCount
        }
        do {
            sentCount += try await postJSONBody(body, expected: eventsToSend.count)
            worker.sync { consecutiveFailures = 0 }
            await flushPendingArtifacts()
            return sentCount
        } catch {
            if diskSpool?.enqueue(body) != true {
                worker.sync { stats.dropped += eventsToSend.count }
            }
            recordTransportFailure()
            throw error
        }
    }

    private func stagePendingArtifact(_ artifact: CaliperPendingArtifact) {
        if let spool = artifactSpool,
           spool.save(eventID: artifact.eventID, contentType: artifact.contentType, data: artifact.data) {
            return
        }
        worker.sync {
            pendingArtifacts.removeAll { $0.eventID == artifact.eventID }
            if pendingArtifacts.count >= Self.maxPendingArtifacts {
                pendingArtifacts.removeFirst(pendingArtifacts.count - Self.maxPendingArtifacts + 1)
            }
            pendingArtifacts.append(artifact)
        }
    }

    private func flushPendingArtifacts() async {
        let isTripped = worker.sync { circuitTripped }
        guard !isTripped else { return }

        let memItems: [CaliperPendingArtifact] = worker.sync {
            let drained = pendingArtifacts
            pendingArtifacts.removeAll(keepingCapacity: true)
            return drained
        }
        let spooledItems = artifactSpool?.loadAll() ?? []

        var seen = Set<String>()
        var combined: [CaliperPendingArtifact] = []
        combined.reserveCapacity(spooledItems.count + memItems.count)
        for item in spooledItems where seen.insert(item.eventID).inserted {
            combined.append(item)
        }
        for item in memItems where seen.insert(item.eventID).inserted {
            combined.append(item)
        }

        for artifact in combined {
            let outcome = await uploadDiagnosticArtifact(artifact)
            switch outcome {
            case .succeeded, .permanentClientError:
                artifactSpool?.remove(eventID: artifact.eventID)
            case .transientFailure:
                // Fail-closed: retain in disk spool (or bounded in-memory queue) for a future flush.
                if let spool = artifactSpool {
                    _ = spool.save(eventID: artifact.eventID, contentType: artifact.contentType, data: artifact.data)
                } else {
                    worker.sync {
                        if pendingArtifacts.count >= Self.maxPendingArtifacts {
                            pendingArtifacts.removeFirst(pendingArtifacts.count - Self.maxPendingArtifacts + 1)
                        }
                        pendingArtifacts.append(artifact)
                    }
                }
            }
        }
    }

    private enum ArtifactUploadOutcome {
        case succeeded
        case permanentClientError
        case transientFailure
    }

    private func uploadDiagnosticArtifact(_ artifact: CaliperPendingArtifact) async -> ArtifactUploadOutcome {
        guard CaliperArtifactSpool.isSafeEventID(artifact.eventID) else {
            return .permanentClientError
        }
        let url = config.endpointURL
            .appendingPathComponent("v1")
            .appendingPathComponent("diagnostics")
            .appendingPathComponent("artifacts")
            .appendingPathComponent(artifact.eventID)
            .appendingPathComponent("upload")

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(artifact.contentType, forHTTPHeaderField: "Content-Type")
        if let key = config.apiKey, !key.isEmpty {
            req.setValue(key, forHTTPHeaderField: "X-Caliper-Key")
        }
        if let gzipped = CaliperDiagnosticArtifactBuilder.gzipCompress(artifact.data),
           gzipped.count <= CaliperDiagnosticArtifactBuilder.maxArtifactBytes {
            req.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
            req.httpBody = gzipped
        } else {
            req.httpBody = artifact.data
        }

        do {
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .transientFailure
            }
            if (200...299).contains(http.statusCode) {
                return .succeeded
            }
            if (400...499).contains(http.statusCode) {
                return .permanentClientError
            }
            return .transientFailure
        } catch {
            return .transientFailure
        }
    }

    private func postJSONBody(_ body: Data, expected: Int?) async throws -> Int {
        var req = URLRequest(url: config.endpointURL.appendingPathComponent("v1/ingest"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = config.apiKey, !key.isEmpty {
            req.setValue(key, forHTTPHeaderField: "X-Caliper-Key")
        }
        req.httpBody = body
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        do {
            let receipt = try IngestReceipt.parse(data, expected: expected)
            worker.sync {
                stats.accepted += receipt.accepted
                stats.duplicates += receipt.duplicates
                stats.rejected += receipt.rejected
            }
            return receipt.accepted
        } catch {
            worker.sync { stats.invalidReceipts += 1 }
            throw error
        }
    }

    private func recordTransportFailure() {
        worker.sync {
            consecutiveFailures += 1
            if consecutiveFailures >= config.maxConsecutiveFailures {
                circuitTripped = true
            }
        }
    }
}
