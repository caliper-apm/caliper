package io.caliper.apm

import java.security.SecureRandom
import java.util.TreeMap

/**
 * Monotonic-clock session manager implementing the Caliper v1.12 M2 session context contract.
 *
 * - Generates cryptographically random lowercase RFC 4122 UUIDv4 session IDs (Zero-PII).
 * - Rotates on every `process_start`.
 * - Rotates on `foreground` following a `background` iff `foreground.t - background.t >= inactivityTimeoutMs`
 *   (default 1,800,000 ms / 30 minutes).
 * - Keeps the current session on `foreground` without a preceding `background`.
 */
class CaliperSessionManager @JvmOverloads constructor(
    val inactivityTimeoutMs: Long = DEFAULT_INACTIVITY_TIMEOUT_MS,
    private val monotonicClockMs: () -> Long = { System.nanoTime() / 1_000_000L },
    private val uuidGenerator: () -> String = { generateUuidV4() },
) {
    private val lock = Any()
    private var sessionId: String = uuidGenerator()
    private var backgroundAtMs: Long? = null

    fun currentSessionId(): String = synchronized(lock) { sessionId }

    fun onProcessStart(nowMonotonicMs: Long = monotonicClockMs()): String = synchronized(lock) {
        backgroundAtMs = null
        sessionId = uuidGenerator()
        sessionId
    }

    fun onBackground(nowMonotonicMs: Long = monotonicClockMs()): String = synchronized(lock) {
        if (backgroundAtMs == null) {
            backgroundAtMs = nowMonotonicMs
        }
        sessionId
    }

    fun onForeground(nowMonotonicMs: Long = monotonicClockMs()): String = synchronized(lock) {
        val bg = backgroundAtMs
        backgroundAtMs = null
        if (bg != null && (nowMonotonicMs - bg) >= inactivityTimeoutMs) {
            sessionId = uuidGenerator()
        }
        sessionId
    }

    companion object {
        const val DEFAULT_INACTIVITY_TIMEOUT_MS: Long = 1_800_000L
        private val HEX = "0123456789abcdef".toCharArray()
        private val rng = SecureRandom()
        private val sessionIdRegex = Regex("^[A-Za-z0-9-]{8,64}$")

        /** Generates a lowercase 36-char RFC 4122 UUIDv4 string using [SecureRandom]. */
        fun generateUuidV4(): String {
            val bytes = ByteArray(16)
            rng.nextBytes(bytes)
            // RFC 4122 version 4 and variant 10xx
            bytes[6] = ((bytes[6].toInt() and 0x0F) or 0x40).toByte()
            bytes[8] = ((bytes[8].toInt() and 0x3F) or 0x80).toByte()

            val chars = CharArray(36)
            var out = 0
            for (i in 0 until 16) {
                if (i == 4 || i == 6 || i == 8 || i == 10) {
                    chars[out++] = '-'
                }
                val v = bytes[i].toInt() and 0xFF
                chars[out++] = HEX[v ushr 4]
                chars[out++] = HEX[v and 0x0F]
            }
            return String(chars)
        }

        fun isValidSessionId(id: String): Boolean = sessionIdRegex.matches(id)
    }
}

/** Explicit startup launch classification (Zero-Lie: cold/warm/hot are never mixed server-side). */
enum class LaunchType(val wireValue: String, val isColdStart: Boolean) {
    COLD("cold", true),
    WARM("warm", false),
    HOT("hot", false),
}

/** Language-neutral launch type classifier matching `session_context.launch_type_cases`. */
object CaliperLaunchClassifier {
    fun classify(firstForegroundInProcess: Boolean, uiRetained: Boolean): LaunchType = when {
        firstForegroundInProcess -> LaunchType.COLD
        uiRetained -> LaunchType.HOT
        else -> LaunchType.WARM
    }
}

/** Schema-validated builder for `startup` event payloads (cold, warm, and hot launches). */
object CaliperStartupPayload {
    const val MAX_DURATION_MS: Double = 600_000.0

    fun buildJson(
        totalDurationMs: Double,
        launchType: LaunchType,
        startAnchor: String,
        endAnchor: String,
        result: String = "success",
        nativeInitMs: Double? = null,
        runtimeInitMs: Double? = null,
        firstFrameMs: Double? = null,
    ): String {
        val safeTotal = if (totalDurationMs.isFinite() && totalDurationMs >= 0.0) {
            totalDurationMs.coerceAtMost(MAX_DURATION_MS)
        } else {
            0.0
        }
        val safeStartAnchor = CaliperJson.truncateUtf8(startAnchor.trim(), 64).ifEmpty { "process_start" }
        val safeEndAnchor = CaliperJson.truncateUtf8(endAnchor.trim(), 64).ifEmpty { "first_content_frame" }
        val safeResult = when (result) {
            "success", "aborted", "timeout" -> result
            else -> "success"
        }

        // Enforce strict stage conservation: native + runtime + firstFrame <= total.
        var remaining = safeTotal
        val safeNative = nativeInitMs?.takeIf { it.isFinite() && it >= 0.0 }?.let { v ->
            val clamped = v.coerceAtMost(remaining)
            remaining = (remaining - clamped).coerceAtLeast(0.0)
            clamped
        }
        val safeRuntime = runtimeInitMs?.takeIf { it.isFinite() && it >= 0.0 }?.let { v ->
            val clamped = v.coerceAtMost(remaining)
            remaining = (remaining - clamped).coerceAtLeast(0.0)
            clamped
        }
        val safeFirstFrame = firstFrameMs?.takeIf { it.isFinite() && it >= 0.0 }?.let { v ->
            v.coerceAtMost(remaining)
        }

        return buildString(192) {
            append("{\"total_duration_ms\":")
            append(safeTotal)
            if (safeNative != null) {
                append(",\"native_init_ms\":")
                append(safeNative)
            }
            if (safeRuntime != null) {
                append(",\"runtime_init_ms\":")
                append(safeRuntime)
            }
            if (safeFirstFrame != null) {
                append(",\"first_frame_ms\":")
                append(safeFirstFrame)
            }
            append(",\"cold_start\":")
            append(launchType.isColdStart)
            append(",\"launch_type\":")
            append(CaliperJson.quote(launchType.wireValue))
            append(",\"start_anchor\":")
            append(CaliperJson.quote(safeStartAnchor))
            append(",\"end_anchor\":")
            append(CaliperJson.quote(safeEndAnchor))
            append(",\"result\":")
            append(CaliperJson.quote(safeResult))
            append('}')
        }
    }
}

/**
 * Pure-Kotlin Activity foreground/background & warm/hot launch tracker.
 *
 * Coordinates [CaliperSessionManager] rotation on foreground/background transitions while
 * ignoring transient configuration changes (`isChangingConfigurations = true`). Emits
 * `startup` events with `cold_start=false` and explicit `launch_type` (`"warm"` or `"hot"`);
 * cold starts remain anchored to process start via `markFirstContentFrame()`.
 */
class CaliperAppLaunchTracker @JvmOverloads constructor(
    private val client: CaliperClient,
    private val monotonicClockMs: () -> Long = { System.nanoTime() / 1_000_000L },
) {
    private data class PendingLaunch(
        val launchType: LaunchType,
        val startMonotonicMs: Long,
        val startAnchor: String,
    )

    private val lock = Any()
    private val createdActivityIds = HashSet<Int>()
    private val startedActivityIds = HashSet<Int>()
    private var hasEnteredForegroundOnce = false
    private var inBackground = false
    private var hadZeroActivitiesInBackground = false
    private var warmCreateStartMs: Long? = null
    private var pendingLaunch: PendingLaunch? = null

    fun onActivityCreated(activityId: Int, nowMonotonicMs: Long = monotonicClockMs()) {
        synchronized(lock) {
            val wasEmpty = createdActivityIds.isEmpty()
            createdActivityIds.add(activityId)
            if (inBackground && wasEmpty) {
                hadZeroActivitiesInBackground = true
                warmCreateStartMs = nowMonotonicMs
            }
        }
    }

    /**
     * Records an Activity entering the started state. Returns the classified [LaunchType]
     * when the app enters foreground (`COLD` once per process, or `WARM`/`HOT` when returning
     * from background), or `null` when navigating within an already-foregrounded app or
     * recreating after a configuration change.
     */
    fun onActivityStarted(activityId: Int, nowMonotonicMs: Long = monotonicClockMs()): LaunchType? {
        var foregroundTransition: LaunchType? = null
        var notifyForeground = false
        synchronized(lock) {
            createdActivityIds.add(activityId)
            val wasNoStarted = startedActivityIds.isEmpty()
            startedActivityIds.add(activityId)
            if (!wasNoStarted) return null

            if (!hasEnteredForegroundOnce) {
                hasEnteredForegroundOnce = true
                inBackground = false
                hadZeroActivitiesInBackground = false
                warmCreateStartMs = null
                foregroundTransition = LaunchType.COLD
            } else if (inBackground) {
                inBackground = false
                val uiRetained = !hadZeroActivitiesInBackground
                val classified = CaliperLaunchClassifier.classify(
                    firstForegroundInProcess = false,
                    uiRetained = uiRetained,
                )
                val startMs = if (classified == LaunchType.WARM) {
                    warmCreateStartMs ?: nowMonotonicMs
                } else {
                    nowMonotonicMs
                }
                val startAnchor = if (classified == LaunchType.WARM) {
                    "activity_create"
                } else {
                    "activity_restart"
                }
                hadZeroActivitiesInBackground = false
                warmCreateStartMs = null
                pendingLaunch = PendingLaunch(classified, startMs, startAnchor)
                foregroundTransition = classified
                notifyForeground = true
            }
        }
        if (notifyForeground) {
            client.onForeground(nowMonotonicMs)
        }
        return foregroundTransition
    }

    fun hasPendingWarmHotLaunch(): Boolean = synchronized(lock) { pendingLaunch != null }

    /** Completes a pending warm or hot launch once its first content frame has drawn. */
    fun onFirstFrameDrawn(nowMonotonicMs: Long = monotonicClockMs()): Boolean {
        val launch = synchronized(lock) {
            val current = pendingLaunch ?: return false
            pendingLaunch = null
            current
        }
        val durationMs = (nowMonotonicMs - launch.startMonotonicMs)
            .coerceAtLeast(0L)
            .toDouble()
            .coerceAtMost(CaliperStartupPayload.MAX_DURATION_MS)
        val payload = CaliperStartupPayload.buildJson(
            totalDurationMs = durationMs,
            launchType = launch.launchType,
            startAnchor = launch.startAnchor,
            endAnchor = "first_content_frame",
            result = "success",
            firstFrameMs = durationMs,
        )
        return client.enqueue(kind = "startup", payloadJson = payload, scene = "startup")
    }

    /**
     * Records an Activity stopping. Returns `true` iff the app transitioned to background
     * (last started Activity stopped and not a configuration change).
     */
    fun onActivityStopped(
        activityId: Int,
        isChangingConfigurations: Boolean = false,
        nowMonotonicMs: Long = monotonicClockMs(),
    ): Boolean {
        var wentBackground = false
        var abortedLaunch: PendingLaunch? = null
        synchronized(lock) {
            startedActivityIds.remove(activityId)
            if (startedActivityIds.isEmpty() && !isChangingConfigurations && hasEnteredForegroundOnce && !inBackground) {
                inBackground = true
                hadZeroActivitiesInBackground = createdActivityIds.isEmpty()
                warmCreateStartMs = null
                wentBackground = true
                abortedLaunch = pendingLaunch
                pendingLaunch = null
            }
        }
        if (abortedLaunch != null) {
            val durationMs = (nowMonotonicMs - abortedLaunch!!.startMonotonicMs)
                .coerceAtLeast(0L)
                .toDouble()
                .coerceAtMost(CaliperStartupPayload.MAX_DURATION_MS)
            val payload = CaliperStartupPayload.buildJson(
                totalDurationMs = durationMs,
                launchType = abortedLaunch!!.launchType,
                startAnchor = abortedLaunch!!.startAnchor,
                endAnchor = "backgrounded",
                result = "aborted",
            )
            client.enqueue(kind = "startup", payloadJson = payload, scene = "startup")
        }
        if (wentBackground) {
            client.onBackground(nowMonotonicMs)
        }
        return wentBackground
    }

    fun onActivityDestroyed(activityId: Int, isChangingConfigurations: Boolean = false) {
        synchronized(lock) {
            createdActivityIds.remove(activityId)
            startedActivityIds.remove(activityId)
            if (inBackground && createdActivityIds.isEmpty() && !isChangingConfigurations) {
                hadZeroActivitiesInBackground = true
            }
        }
    }
}

/** Terminal outcome for a `screen_load` (TTID / optional TTFD) measurement. */
enum class ScreenLoadResult(val wireValue: String) {
    SUCCESS("success"),
    ABORTED("aborted"),
    TIMEOUT("timeout"),
}

/** Schema-validated builder for `screen_load` event payloads. */
object CaliperScreenLoadPayload {
    const val MAX_SCREEN_NAME_BYTES: Int = 64
    const val MAX_DURATION_MS: Double = 600_000.0

    fun normalizeScreenName(raw: String): String =
        CaliperJson.truncateUtf8(raw.trim(), MAX_SCREEN_NAME_BYTES).ifEmpty { "unknown" }

    fun buildJson(
        screenName: String,
        result: ScreenLoadResult,
        ttidMs: Double? = null,
        ttfdMs: Double? = null,
    ): String {
        val safeName = normalizeScreenName(screenName)
        val safeTtid = ttidMs?.takeIf { it.isFinite() && it >= 0.0 }?.coerceAtMost(MAX_DURATION_MS)
        // Enforce server invariant: ttfd_ms requires ttid_ms and must be >= ttid_ms; never imputed.
        val safeTtfd = if (safeTtid != null && ttfdMs != null && ttfdMs.isFinite() && ttfdMs >= 0.0) {
            maxOf(safeTtid, ttfdMs).coerceAtMost(MAX_DURATION_MS)
        } else {
            null
        }
        val effectiveResult = if (result == ScreenLoadResult.SUCCESS && safeTtid == null) {
            ScreenLoadResult.ABORTED
        } else {
            result
        }

        return buildString(128) {
            append("{\"screen_name\":")
            append(CaliperJson.quote(safeName))
            if (safeTtid != null) {
                append(",\"ttid_ms\":")
                append(safeTtid)
            }
            if (safeTtfd != null) {
                append(",\"ttfd_ms\":")
                append(safeTtfd)
            }
            append(",\"result\":")
            append(CaliperJson.quote(effectiveResult.wireValue))
            append('}')
        }
    }
}

/**
 * Active `screen_load` trace tracking navigation start -> first frame (TTID) -> optional
 * explicit `reportFullyDrawn()` (TTFD), with aborted and 30 s timeout semantics.
 */
class CaliperScreenLoadTrace internal constructor(
    rawScreenName: String,
    val expectFullDisplay: Boolean,
    private val startMonotonicMs: Long,
    private val timeoutMs: Long,
    private val monotonicClockMs: () -> Long,
    private val onEmit: (screenName: String, result: ScreenLoadResult, ttidMs: Double?, ttfdMs: Double?) -> Boolean,
    private val onTerminal: (CaliperScreenLoadTrace) -> Unit,
) {
    val screenName: String = CaliperScreenLoadPayload.normalizeScreenName(rawScreenName)

    private val lock = Any()
    private var ttidMs: Double? = null
    private var finished: Boolean = false
    private var cancelTimer: (() -> Unit)? = null

    internal fun attachCancelTimer(cancel: (() -> Unit)?) {
        val shouldCancelImmediately: Boolean
        synchronized(lock) {
            shouldCancelImmediately = finished
            if (!finished) {
                cancelTimer = cancel
            }
        }
        if (shouldCancelImmediately) {
            cancel?.invoke()
        }
    }

    fun isFinished(): Boolean = synchronized(lock) { finished }

    /**
     * Marks initial display (first frame drawn) for this screen.
     * - If elapsed exceeds [timeoutMs] (30 s), emits `result="timeout"` without `ttid_ms`.
     * - Otherwise records `ttid_ms` and immediately emits `result="success"` when
     *   [expectFullDisplay] is `false`, or waits for [reportFullyDrawn] when `true`.
     */
    fun markFirstFrame(nowMonotonicMs: Long = monotonicClockMs()): Boolean {
        var emitResult: ScreenLoadResult? = null
        var emitTtid: Double? = null
        var timerToCancel: (() -> Unit)? = null
        var becameTerminal = false

        synchronized(lock) {
            if (finished || ttidMs != null) return false
            val elapsed = (nowMonotonicMs - startMonotonicMs).coerceAtLeast(0L).toDouble()
            if (elapsed > timeoutMs.toDouble()) {
                finished = true
                becameTerminal = true
                timerToCancel = cancelTimer
                cancelTimer = null
                emitResult = ScreenLoadResult.TIMEOUT
            } else {
                val clamped = elapsed.coerceAtMost(CaliperScreenLoadPayload.MAX_DURATION_MS)
                ttidMs = clamped
                if (!expectFullDisplay) {
                    finished = true
                    becameTerminal = true
                    timerToCancel = cancelTimer
                    cancelTimer = null
                    emitResult = ScreenLoadResult.SUCCESS
                    emitTtid = clamped
                }
            }
        }

        timerToCancel?.invoke()
        if (becameTerminal) {
            onTerminal(this)
        }
        val res = emitResult ?: return true
        return onEmit(screenName, res, emitTtid, null)
    }

    /**
     * Explicitly reports Time to Full Display (TTFD).
     * Never imputes `ttfd_ms`; enforces `ttfd_ms >= ttid_ms`.
     */
    fun reportFullyDrawn(nowMonotonicMs: Long = monotonicClockMs()): Boolean {
        val emitResult: ScreenLoadResult
        val emitTtid: Double?
        val emitTtfd: Double?
        val timerToCancel: (() -> Unit)?

        synchronized(lock) {
            if (finished) return false
            finished = true
            timerToCancel = cancelTimer
            cancelTimer = null
            val elapsed = (nowMonotonicMs - startMonotonicMs).coerceAtLeast(0L).toDouble()
            val recordedTtid = ttidMs
            if (recordedTtid == null) {
                if (elapsed > timeoutMs.toDouble()) {
                    emitResult = ScreenLoadResult.TIMEOUT
                    emitTtid = null
                    emitTtfd = null
                } else {
                    val clamped = elapsed.coerceAtMost(CaliperScreenLoadPayload.MAX_DURATION_MS)
                    ttidMs = clamped
                    emitResult = ScreenLoadResult.SUCCESS
                    emitTtid = clamped
                    emitTtfd = clamped
                }
            } else {
                emitResult = ScreenLoadResult.SUCCESS
                emitTtid = recordedTtid
                emitTtfd = maxOf(recordedTtid, elapsed).coerceAtMost(CaliperScreenLoadPayload.MAX_DURATION_MS)
            }
        }

        timerToCancel?.invoke()
        onTerminal(this)
        return onEmit(screenName, emitResult, emitTtid, emitTtfd)
    }

    /**
     * Aborts an in-flight screen load (e.g., user navigated away before first frame).
     * If TTID was already recorded while awaiting optional TTFD, emits `success` with
     * `ttid_ms` only (never imputing `ttfd_ms`).
     */
    fun abort(nowMonotonicMs: Long = monotonicClockMs()): Boolean {
        val emitResult: ScreenLoadResult
        val emitTtid: Double?
        val timerToCancel: (() -> Unit)?

        synchronized(lock) {
            if (finished) return false
            finished = true
            timerToCancel = cancelTimer
            cancelTimer = null
            val recordedTtid = ttidMs
            if (recordedTtid != null) {
                emitResult = ScreenLoadResult.SUCCESS
                emitTtid = recordedTtid
            } else {
                val elapsed = (nowMonotonicMs - startMonotonicMs).coerceAtLeast(0L)
                emitResult = if (elapsed > timeoutMs) ScreenLoadResult.TIMEOUT else ScreenLoadResult.ABORTED
                emitTtid = null
            }
        }

        timerToCancel?.invoke()
        onTerminal(this)
        return onEmit(screenName, emitResult, emitTtid, null)
    }

    /** Evaluates the 30 s timeout against [nowMonotonicMs]; emits `timeout` (or TTID-only `success`) if expired. */
    fun checkTimeout(nowMonotonicMs: Long = monotonicClockMs()): Boolean {
        val emitResult: ScreenLoadResult
        val emitTtid: Double?
        val timerToCancel: (() -> Unit)?

        synchronized(lock) {
            if (finished) return false
            val elapsed = (nowMonotonicMs - startMonotonicMs).coerceAtLeast(0L)
            if (elapsed < timeoutMs) return false
            finished = true
            timerToCancel = cancelTimer
            cancelTimer = null
            val recordedTtid = ttidMs
            if (recordedTtid != null) {
                emitResult = ScreenLoadResult.SUCCESS
                emitTtid = recordedTtid
            } else {
                emitResult = ScreenLoadResult.TIMEOUT
                emitTtid = null
            }
        }

        timerToCancel?.invoke()
        onTerminal(this)
        return onEmit(screenName, emitResult, emitTtid, null)
    }

    internal fun supersede() {
        val timerToCancel: (() -> Unit)?
        synchronized(lock) {
            if (finished) return
            finished = true
            timerToCancel = cancelTimer
            cancelTimer = null
        }
        timerToCancel?.invoke()
    }
}

/**
 * Bounded manager for active [CaliperScreenLoadTrace] instances.
 * Enforces a 30 s default timeout and max 32 concurrent active traces.
 */
class CaliperScreenLoadTracker @JvmOverloads constructor(
    private val client: CaliperClient,
    private val monotonicClockMs: () -> Long = { System.nanoTime() / 1_000_000L },
    private val timeoutMs: Long = DEFAULT_TIMEOUT_MS,
    timeoutScheduler: ((delayMs: Long, task: Runnable) -> (() -> Unit))? = null,
) {
    private val lock = Any()
    private val active = LinkedHashMap<String, CaliperScreenLoadTrace>()
    @Volatile
    private var scheduler: ((delayMs: Long, task: Runnable) -> (() -> Unit))? = timeoutScheduler

    fun setTimeoutScheduler(next: ((delayMs: Long, task: Runnable) -> (() -> Unit))?) {
        scheduler = next
    }

    @JvmOverloads
    fun startScreen(screenName: String, expectFullDisplay: Boolean = false): CaliperScreenLoadTrace {
        val normName = CaliperScreenLoadPayload.normalizeScreenName(screenName)
        val startedAt = monotonicClockMs()
        val trace = CaliperScreenLoadTrace(
            rawScreenName = normName,
            expectFullDisplay = expectFullDisplay,
            startMonotonicMs = startedAt,
            timeoutMs = timeoutMs,
            monotonicClockMs = monotonicClockMs,
            onEmit = { name, result, ttid, ttfd ->
                val payload = CaliperScreenLoadPayload.buildJson(
                    screenName = name,
                    result = result,
                    ttidMs = ttid,
                    ttfdMs = ttfd,
                )
                client.enqueue(kind = "screen_load", payloadJson = payload, scene = name)
            },
            onTerminal = { finishedTrace ->
                synchronized(lock) {
                    if (active[finishedTrace.screenName] === finishedTrace) {
                        active.remove(finishedTrace.screenName)
                    }
                }
            },
        )

        var displaced: CaliperScreenLoadTrace? = null
        var evicted: CaliperScreenLoadTrace? = null
        synchronized(lock) {
            displaced = active.remove(normName)
            if (active.size >= MAX_ACTIVE_TRACES) {
                val oldestKey = active.entries.firstOrNull()?.key
                if (oldestKey != null) {
                    evicted = active.remove(oldestKey)
                }
            }
            active[normName] = trace
        }
        displaced?.supersede()
        evicted?.supersede()

        val sched = scheduler
        if (sched != null && timeoutMs > 0L) {
            val cancel = runCatching {
                sched.invoke(timeoutMs, Runnable {
                    runCatching { trace.checkTimeout() }
                })
            }.getOrNull()
            trace.attachCancelTimer(cancel)
        }
        return trace
    }

    fun activeTrace(screenName: String): CaliperScreenLoadTrace? {
        val normName = CaliperScreenLoadPayload.normalizeScreenName(screenName)
        return synchronized(lock) { active[normName] }
    }

    fun markFirstFrame(screenName: String): Boolean =
        activeTrace(screenName)?.markFirstFrame() ?: false

    fun reportFullyDrawn(screenName: String): Boolean =
        activeTrace(screenName)?.reportFullyDrawn() ?: false

    fun abortScreen(screenName: String): Boolean =
        activeTrace(screenName)?.abort() ?: false

    fun checkTimeouts(nowMonotonicMs: Long = monotonicClockMs()): Int {
        val snapshot = synchronized(lock) { active.values.toList() }
        var timedOut = 0
        for (trace in snapshot) {
            if (trace.checkTimeout(nowMonotonicMs)) {
                timedOut++
            }
        }
        return timedOut
    }

    fun activeCount(): Int = synchronized(lock) { active.size }

    companion object {
        const val DEFAULT_TIMEOUT_MS: Long = 30_000L
        const val MAX_ACTIVE_TRACES: Int = 32
    }
}

/** Terminal status for a generic parent/child `span` event. */
enum class SpanStatus(val wireValue: String) {
    OK("ok"),
    ERROR("error"),
    CANCELLED("cancelled");

    companion object {
        fun fromWireValue(raw: String): SpanStatus = when (raw.trim().lowercase()) {
            "ok" -> OK
            "cancelled", "canceled" -> CANCELLED
            else -> ERROR
        }
    }
}

/** Named monotonic checkpoint inside a [CaliperSpan]. */
data class SpanCheckpoint(
    val name: String,
    val offsetMs: Double,
)

/**
 * Bounded generic parent/child span reusing W3C `trace_id` / `span_id` identifiers.
 *
 * Enforces contract bounds fail-closed:
 * - `trace_id`: 32 lowercase non-zero hex; `span_id` / `parent_span_id`: 16 lowercase non-zero hex
 *   with `parent_span_id != span_id`.
 * - Attributes: keys matching `^[a-z0-9_.]{1,32}$`, sorted ascending, first 16 kept, values
 *   truncated to 128 UTF-8 bytes without splitting a code point.
 * - Checkpoints: max 16, name 1..48 UTF-8 bytes, `offset_ms` clamped to `[0, duration_ms]`.
 * - `duration_ms`: monotonic elapsed time clamped to `[0, 600000]`.
 */
class CaliperSpan internal constructor(
    private val client: CaliperClient,
    rawName: String,
    val traceId: String,
    val spanId: String,
    val parentSpanId: String?,
    val startTimeMs: Long,
    private val startMonotonicMs: Long,
    val scene: String?,
    private val monotonicClockMs: () -> Long,
) {
    val name: String = normalizeName(rawName)

    private val lock = Any()
    private val attributes = TreeMap<String, String>()
    private val checkpoints = ArrayList<SpanCheckpoint>(4)
    private var ended: Boolean = false

    fun setAttribute(key: String, value: String): CaliperSpan {
        if (!isValidAttributeKey(key)) return this
        val normVal = CaliperJson.truncateUtf8(value, MAX_ATTR_VALUE_BYTES)
        synchronized(lock) {
            if (ended) return this
            attributes[key] = normVal
            while (attributes.size > MAX_ATTRIBUTES) {
                attributes.pollLastEntry()
            }
        }
        return this
    }

    fun setAttributes(raw: Map<String, String>): CaliperSpan {
        if (raw.isEmpty()) return this
        synchronized(lock) {
            if (ended) return this
            for ((k, v) in raw) {
                if (!isValidAttributeKey(k)) continue
                attributes[k] = CaliperJson.truncateUtf8(v, MAX_ATTR_VALUE_BYTES)
            }
            while (attributes.size > MAX_ATTRIBUTES) {
                attributes.pollLastEntry()
            }
        }
        return this
    }

    fun addCheckpoint(name: String): CaliperSpan {
        val normName = CaliperJson.truncateUtf8(name.trim(), MAX_CHECKPOINT_NAME_BYTES)
        if (normName.isEmpty()) return this
        val nowMono = monotonicClockMs()
        val offset = (nowMono - startMonotonicMs).coerceAtLeast(0L).toDouble().coerceAtMost(MAX_DURATION_MS)
        synchronized(lock) {
            if (ended || checkpoints.size >= MAX_CHECKPOINTS) return this
            checkpoints.add(SpanCheckpoint(name = normName, offsetMs = offset))
        }
        return this
    }

    /** Starts a child span inheriting this span's [traceId] with `parent_span_id = this.spanId`. */
    @JvmOverloads
    fun startChild(name: String, scene: String? = null): CaliperSpan =
        client.startSpan(name = name, parent = this, scene = scene ?: this.scene)

    fun traceContext(sampled: Boolean = true): CaliperTraceContext =
        CaliperTraceContext(traceId = traceId, spanId = spanId, sampled = sampled)

    fun isEnded(): Boolean = synchronized(lock) { ended }

    @JvmOverloads
    fun end(status: SpanStatus = SpanStatus.OK): Boolean {
        val payload: String
        synchronized(lock) {
            if (ended) return false
            ended = true
            val durationMs = (monotonicClockMs() - startMonotonicMs)
                .coerceAtLeast(0L)
                .toDouble()
                .coerceAtMost(MAX_DURATION_MS)
            val clampedCheckpoints = if (checkpoints.isEmpty()) {
                emptyList()
            } else {
                checkpoints.map { cp ->
                    SpanCheckpoint(
                        name = cp.name,
                        offsetMs = cp.offsetMs.coerceIn(0.0, durationMs),
                    )
                }
            }
            payload = buildPayloadJson(
                traceId = traceId,
                spanId = spanId,
                parentSpanId = parentSpanId,
                name = name,
                startTimeMs = startTimeMs,
                durationMs = durationMs,
                status = status,
                attributes = LinkedHashMap(attributes),
                checkpoints = clampedCheckpoints,
            )
        }
        return client.enqueue(
            kind = "span",
            payloadJson = payload,
            scene = scene,
        )
    }

    fun end(status: String): Boolean = end(SpanStatus.fromWireValue(status))

    companion object {
        const val MAX_ATTRIBUTES: Int = 16
        const val MAX_CHECKPOINTS: Int = 16
        const val MAX_ATTR_KEY_LEN: Int = 32
        const val MAX_ATTR_VALUE_BYTES: Int = 128
        const val MAX_NAME_BYTES: Int = 64
        const val MAX_CHECKPOINT_NAME_BYTES: Int = 48
        const val MAX_DURATION_MS: Double = 600_000.0

        fun normalizeName(raw: String): String =
            CaliperJson.truncateUtf8(raw.trim(), MAX_NAME_BYTES).ifEmpty { "span" }

        /** Checks `^[a-z0-9_.]{1,32}$` without regex overhead on the hot path. */
        fun isValidAttributeKey(key: String): Boolean {
            if (key.isEmpty() || key.length > MAX_ATTR_KEY_LEN) return false
            for (ch in key) {
                val ok = (ch in 'a'..'z') || (ch in '0'..'9') || ch == '_' || ch == '.'
                if (!ok) return false
            }
            return true
        }

        /**
         * Contract attribute sanitizer (`session_context.span_attribute_sanitize_cases`):
         * drops keys not matching `^[a-z0-9_.]{1,32}$`, sorts remaining keys ascending, keeps
         * the first 16, and truncates values to 128 UTF-8 bytes without splitting a code point.
         */
        private val sensitiveKey = Regex("(^|[_.])(authorization|cookie|password|passwd|secret|token|apikey|api_key|email|phone)([_.]|$)")

        fun sanitizeAttributes(raw: Map<String, String>): Map<String, String> {
            if (raw.isEmpty()) return emptyMap()
            val sortedValidKeys = raw.keys
                .filter { isValidAttributeKey(it) && !sensitiveKey.containsMatchIn(it) }
                .sorted()
                .take(MAX_ATTRIBUTES)
            val result = LinkedHashMap<String, String>(sortedValidKeys.size)
            for (k in sortedValidKeys) {
                val v = raw[k] ?: ""
                result[k] = CaliperJson.truncateUtf8(
                    CaliperDiagnosticRingLog.scrubPii(v.substringBefore('?').substringBefore('#')), MAX_ATTR_VALUE_BYTES)
            }
            return result
        }

        fun buildPayloadJson(
            traceId: String,
            spanId: String,
            parentSpanId: String? = null,
            name: String,
            startTimeMs: Long,
            durationMs: Double,
            status: SpanStatus,
            attributes: Map<String, String> = emptyMap(),
            checkpoints: List<SpanCheckpoint> = emptyList(),
        ): String {
            val safeName = normalizeName(name)
            val safeStart = if (startTimeMs > 0L) startTimeMs else 1L
            val safeDuration = if (durationMs.isFinite() && durationMs >= 0.0) {
                durationMs.coerceAtMost(MAX_DURATION_MS)
            } else {
                0.0
            }
            val cleanAttrs = sanitizeAttributes(attributes)
            val cleanCheckpoints = checkpoints
                .asSequence()
                .mapNotNull { cp ->
                    val cpName = CaliperJson.truncateUtf8(cp.name.trim(), MAX_CHECKPOINT_NAME_BYTES)
                    if (cpName.isEmpty()) {
                        null
                    } else {
                        val safeOff = if (cp.offsetMs.isFinite()) {
                            cp.offsetMs.coerceIn(0.0, safeDuration)
                        } else {
                            0.0
                        }
                        SpanCheckpoint(cpName, safeOff)
                    }
                }
                .take(MAX_CHECKPOINTS)
                .toList()

            return buildString(256) {
                append("{\"trace_id\":")
                append(CaliperJson.quote(traceId))
                append(",\"span_id\":")
                append(CaliperJson.quote(spanId))
                if (!parentSpanId.isNullOrEmpty() && parentSpanId != spanId) {
                    append(",\"parent_span_id\":")
                    append(CaliperJson.quote(parentSpanId))
                }
                append(",\"name\":")
                append(CaliperJson.quote(safeName))
                append(",\"start_time_ms\":")
                append(safeStart)
                append(",\"duration_ms\":")
                append(safeDuration)
                append(",\"status\":")
                append(CaliperJson.quote(status.wireValue))
                if (cleanAttrs.isNotEmpty()) {
                    append(",\"attributes\":{")
                    var idx = 0
                    for ((k, v) in cleanAttrs) {
                        if (idx++ > 0) append(',')
                        append(CaliperJson.quote(k))
                        append(':')
                        append(CaliperJson.quote(v))
                    }
                    append('}')
                }
                if (cleanCheckpoints.isNotEmpty()) {
                    append(",\"checkpoints\":[")
                    cleanCheckpoints.forEachIndexed { idx, cp ->
                        if (idx > 0) append(',')
                        append("{\"name\":")
                        append(CaliperJson.quote(cp.name))
                        append(",\"offset_ms\":")
                        append(cp.offsetMs)
                        append('}')
                    }
                    append(']')
                }
                append('}')
            }
        }
    }
}
