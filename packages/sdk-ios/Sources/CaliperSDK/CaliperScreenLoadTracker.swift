import Foundation

/// Handle for one in-flight `screen_load` measurement (`start -> first frame -> optional reportFullyDrawn`,
/// or `aborted` / 30 s `timeout`). All operations are thread-safe and idempotent once finalized.
public final class CaliperScreenLoadHandle: @unchecked Sendable {
    public let screenName: String
    fileprivate let token: UUID
    private weak var tracker: CaliperScreenLoadTracker?

    fileprivate init(screenName: String, token: UUID, tracker: CaliperScreenLoadTracker) {
        self.screenName = screenName
        self.token = token
        self.tracker = tracker
    }

    /// Marks the first rendered frame (TTID) for this screen.
    /// Emits immediately when `waitForFullDisplay` is `false`; otherwise records TTID and awaits `reportFullyDrawn()`.
    @discardableResult
    public func markFirstFrame() -> ScreenLoadPayload? {
        tracker?.markFirstFrame(token: token)
    }

    /// Marks full display completion (TTFD). Never imputed automatically; guaranteed `>= ttid_ms`.
    @discardableResult
    public func reportFullyDrawn() -> ScreenLoadPayload? {
        tracker?.reportFullyDrawn(token: token)
    }

    /// Marks that the user left the screen.
    /// If first frame has not drawn yet, emits `result = "aborted"` (no TTID/TTFD).
    /// If first frame already drew while waiting for TTFD, emits `result = "success"` with TTID only.
    @discardableResult
    public func abort() -> ScreenLoadPayload? {
        tracker?.abort(token: token)
    }

    /// Completes the load without reporting TTFD (emits TTID-only success if first frame drew, else aborts).
    @discardableResult
    public func finish() -> ScreenLoadPayload? {
        tracker?.abort(token: token)
    }
}

/// Off-main-thread, fail-closed `screen_load` tracker measuring TTID and optional TTFD
/// with automatic 30-second timeout protection per `spec/session-context-contract.md` §4.
public final class CaliperScreenLoadTracker: @unchecked Sendable {
    private struct ActiveEntry {
        let token: UUID
        let screenName: String
        let startMonoMS: Int64
        let waitForFullDisplay: Bool
        var ttidMS: Double?
        var timer: DispatchSourceTimer?
    }

    private let lock = NSLock()
    private let timeoutMS: Int64
    private let monotonicClockMS: @Sendable () -> Int64
    private let wallClockMS: @Sendable () -> Int64
    private let scheduleTimers: Bool
    private let onEmit: @Sendable (ScreenLoadPayload, String, Int64) -> Void
    private let timerQueue = DispatchQueue(label: "dev.caliper.apm.screenload.timer", qos: .utility)

    private var activeByToken: [UUID: ActiveEntry] = [:]
    private var latestTokenByScreen: [String: UUID] = [:]
    private var latestActiveToken: UUID?

    public init(
        timeoutMS: Int64 = CaliperSessionContext.defaultScreenLoadTimeoutMS,
        monotonicClockMS: @escaping @Sendable () -> Int64 = { CaliperMonotonicClock.nowMS() },
        wallClockMS: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        scheduleTimers: Bool = true,
        onEmit: @escaping @Sendable (ScreenLoadPayload, String, Int64) -> Void
    ) {
        self.timeoutMS = max(1, timeoutMS)
        self.monotonicClockMS = monotonicClockMS
        self.wallClockMS = wallClockMS
        self.scheduleTimers = scheduleTimers
        self.onEmit = onEmit
    }

    deinit {
        cancelAll()
    }

    /// Starts tracking a screen load (`screen_name` normalized to 1..64 UTF-8 bytes).
    /// Any previously active unfinished load for the exact same screen is finalized first.
    @discardableResult
    public func start(screenName: String, waitForFullDisplay: Bool = false) -> CaliperScreenLoadHandle {
        let normalized = CaliperSessionContext.sanitizeScreenName(screenName)
        let token = UUID()
        let startMS = monotonicClockMS()

        var supersededEmission: (ScreenLoadPayload, String, Int64)? = nil

        lock.lock()
        if let prevToken = latestTokenByScreen[normalized], let prev = activeByToken.removeValue(forKey: prevToken) {
            prev.timer?.cancel()
            supersededEmission = makeAbortOrSuccessEmission(entry: prev)
        }

        var timer: DispatchSourceTimer? = nil
        if scheduleTimers {
            let t = DispatchSource.makeTimerSource(queue: timerQueue)
            t.schedule(deadline: .now() + .milliseconds(Int(min(timeoutMS, Int64(Int.max)))))
            t.setEventHandler { [weak self] in
                _ = self?.handleTimeout(token: token)
            }
            timer = t
        }

        activeByToken[token] = ActiveEntry(
            token: token,
            screenName: normalized,
            startMonoMS: startMS,
            waitForFullDisplay: waitForFullDisplay,
            ttidMS: nil,
            timer: timer
        )
        latestTokenByScreen[normalized] = token
        latestActiveToken = token
        lock.unlock()

        timer?.resume()

        if let (payload, scene, ts) = supersededEmission {
            onEmit(payload, scene, ts)
        }

        return CaliperScreenLoadHandle(screenName: normalized, token: token, tracker: self)
    }

    @discardableResult
    public func markFirstFrame(screenName: String? = nil) -> ScreenLoadPayload? {
        guard let token = resolveToken(for: screenName) else { return nil }
        return markFirstFrame(token: token)
    }

    @discardableResult
    public func reportFullyDrawn(screenName: String? = nil) -> ScreenLoadPayload? {
        guard let token = resolveToken(for: screenName) else { return nil }
        return reportFullyDrawn(token: token)
    }

    @discardableResult
    public func abort(screenName: String? = nil) -> ScreenLoadPayload? {
        guard let token = resolveToken(for: screenName) else { return nil }
        return abort(token: token)
    }

    /// Deterministically evaluates elapsed timeouts against `atMS` (or the injected monotonic clock).
    /// Emits `timeout` for loads without a first frame, or TTID-only `success` for loads still awaiting TTFD.
    @discardableResult
    public func evaluateTimeouts(atMS: Int64? = nil) -> [ScreenLoadPayload] {
        let now = atMS ?? monotonicClockMS()
        var emissions: [(ScreenLoadPayload, String, Int64)] = []

        lock.lock()
        let expiredTokens = activeByToken.values
            .filter { now - $0.startMonoMS >= timeoutMS }
            .map(\.token)
        for token in expiredTokens {
            if let entry = removeEntryLocked(token: token) {
                emissions.append(makeTimeoutOrSuccessEmission(entry: entry))
            }
        }
        lock.unlock()

        for (payload, scene, ts) in emissions {
            onEmit(payload, scene, ts)
        }
        return emissions.map(\.0)
    }

    /// Cancels all in-flight timers and drops active entries without emitting (e.g. teardown/reset).
    public func cancelAll() {
        lock.lock()
        for entry in activeByToken.values {
            entry.timer?.cancel()
        }
        activeByToken.removeAll()
        latestTokenByScreen.removeAll()
        latestActiveToken = nil
        lock.unlock()
    }

    // MARK: - Token Operations

    fileprivate func markFirstFrame(token: UUID) -> ScreenLoadPayload? {
        let nowMono = monotonicClockMS()
        var emission: (ScreenLoadPayload, String, Int64)? = nil

        lock.lock()
        guard var entry = activeByToken[token] else {
            lock.unlock()
            return nil
        }
        let elapsed = clampDuration(nowMono - entry.startMonoMS)
        if entry.ttidMS == nil {
            entry.ttidMS = elapsed
        }
        if entry.waitForFullDisplay {
            activeByToken[token] = entry
        } else {
            _ = removeEntryLocked(token: token)
            let payload = ScreenLoadPayload(
                screenName: entry.screenName,
                ttidMS: entry.ttidMS,
                ttfdMS: nil,
                result: "success"
            )
            emission = (payload, entry.screenName, safeWallMS())
        }
        lock.unlock()

        if let (payload, scene, ts) = emission {
            onEmit(payload, scene, ts)
            return payload
        }
        return nil
    }

    fileprivate func reportFullyDrawn(token: UUID) -> ScreenLoadPayload? {
        let nowMono = monotonicClockMS()
        var emission: (ScreenLoadPayload, String, Int64)? = nil

        lock.lock()
        guard let entry = removeEntryLocked(token: token) else {
            lock.unlock()
            return nil
        }
        let elapsed = clampDuration(nowMono - entry.startMonoMS)
        let ttid = entry.ttidMS ?? elapsed
        let ttfd = max(ttid, elapsed)
        let payload = ScreenLoadPayload(
            screenName: entry.screenName,
            ttidMS: ttid,
            ttfdMS: ttfd,
            result: "success"
        )
        emission = (payload, entry.screenName, safeWallMS())
        lock.unlock()

        if let (payload, scene, ts) = emission {
            onEmit(payload, scene, ts)
            return payload
        }
        return nil
    }

    fileprivate func abort(token: UUID) -> ScreenLoadPayload? {
        var emission: (ScreenLoadPayload, String, Int64)? = nil

        lock.lock()
        if let entry = removeEntryLocked(token: token) {
            emission = makeAbortOrSuccessEmission(entry: entry)
        }
        lock.unlock()

        if let (payload, scene, ts) = emission {
            onEmit(payload, scene, ts)
            return payload
        }
        return nil
    }

    private func handleTimeout(token: UUID) -> ScreenLoadPayload? {
        var emission: (ScreenLoadPayload, String, Int64)? = nil

        lock.lock()
        if let entry = removeEntryLocked(token: token) {
            emission = makeTimeoutOrSuccessEmission(entry: entry)
        }
        lock.unlock()

        if let (payload, scene, ts) = emission {
            onEmit(payload, scene, ts)
            return payload
        }
        return nil
    }

    private func resolveToken(for screenName: String?) -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        if let raw = screenName {
            let norm = CaliperSessionContext.sanitizeScreenName(raw)
            return latestTokenByScreen[norm]
        }
        return latestActiveToken
    }

    private func removeEntryLocked(token: UUID) -> ActiveEntry? {
        guard let entry = activeByToken.removeValue(forKey: token) else {
            return nil
        }
        entry.timer?.cancel()
        if latestTokenByScreen[entry.screenName] == token {
            latestTokenByScreen.removeValue(forKey: entry.screenName)
        }
        if latestActiveToken == token {
            latestActiveToken = activeByToken.values
                .max(by: { $0.startMonoMS < $1.startMonoMS })?
                .token
        }
        return entry
    }

    private func makeAbortOrSuccessEmission(entry: ActiveEntry) -> (ScreenLoadPayload, String, Int64) {
        if let ttid = entry.ttidMS {
            let payload = ScreenLoadPayload(
                screenName: entry.screenName,
                ttidMS: ttid,
                ttfdMS: nil,
                result: "success"
            )
            return (payload, entry.screenName, safeWallMS())
        }
        let payload = ScreenLoadPayload(
            screenName: entry.screenName,
            ttidMS: nil,
            ttfdMS: nil,
            result: "aborted"
        )
        return (payload, entry.screenName, safeWallMS())
    }

    private func makeTimeoutOrSuccessEmission(entry: ActiveEntry) -> (ScreenLoadPayload, String, Int64) {
        if let ttid = entry.ttidMS {
            let payload = ScreenLoadPayload(
                screenName: entry.screenName,
                ttidMS: ttid,
                ttfdMS: nil,
                result: "success"
            )
            return (payload, entry.screenName, safeWallMS())
        }
        let payload = ScreenLoadPayload(
            screenName: entry.screenName,
            ttidMS: nil,
            ttfdMS: nil,
            result: "timeout"
        )
        return (payload, entry.screenName, safeWallMS())
    }

    private func clampDuration(_ deltaMS: Int64) -> Double {
        min(max(0.0, Double(deltaMS)), CaliperSessionContext.maxDurationMS)
    }

    private func safeWallMS() -> Int64 {
        max(1, wallClockMS())
    }
}
