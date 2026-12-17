package io.caliper.apm

import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URI
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPOutputStream

data class ResourceIdentity(
    val appId: String,
    val platform: String = "android",
    val env: String = "prod",
    val appVersion: String,
    val buildNumber: String,
    val gitSha: String? = null,
    val symbolId: String? = null,
    val adapter: String = "native",
    val sdkName: String = "caliper-android",
    val sdkVersion: String = "1.12.1",
    val installHash: String,
    val userHash: String? = null,
    val osVersion: String? = null,
    val deviceModel: String? = null
)

data class CaliperConfig(
    val endpointUrl: String,
    val apiKey: String? = null,
    val resource: ResourceIdentity,
    val installSeed: String = resource.installHash,
    val maxQueueSize: Int = 200,
    val maxConsecutiveFailures: Int = 5,
    val spoolDir: File? = null,
    val tracePropagationTargets: List<String> = emptyList(),
)

data class TelemetryEvent(
    val eventId: String = UUID.randomUUID().toString(),
    val kind: String,
    val occurredAtMs: Long,
    val contractVersion: Int = 1,
    val scene: String? = null,
    val windowId: String? = null,
    val policyId: String? = null,
    val sampleRatePPM: Long? = null,
    val payloadJson: String,
    val sessionId: String? = null,
)

/**
 * Thread-safe, off-main-thread, fail-closed Pure-Kotlin Native Android APM runtime.
 * Zero React Native dependencies; optional RN adapters call setScene / enqueueRaw / addBreadcrumb.
 */
class CaliperClient @JvmOverloads constructor(
    private val config: CaliperConfig,
    private val monotonicClockMs: () -> Long = { System.nanoTime() / 1_000_000L },
    private val wallClockMs: () -> Long = { System.currentTimeMillis() },
) {
    private val worker = java.util.concurrent.ScheduledThreadPoolExecutor(1) { r ->
        Thread(r, "caliper-apm-worker").apply {
            isDaemon = true
            priority = Thread.MIN_PRIORITY
        }
    }.apply { executeExistingDelayedTasksAfterShutdownPolicy = false }

    private val lock = Any()
    private var currentScene: String = "startup"
    private val breadcrumbs = BreadcrumbRingBuffer(BreadcrumbRingBuffer.DEFAULT_CAPACITY)
    private val sessionManager = CaliperSessionManager(monotonicClockMs = monotonicClockMs)
    private val screenLoadTracker = CaliperScreenLoadTracker(
        client = this,
        monotonicClockMs = monotonicClockMs,
    )
    private val queue = ArrayDeque<TelemetryEvent>(config.maxQueueSize.coerceIn(1, 200))
    private var lease: PolicyLease? = null
    private val quota = SlidingQuota(86_400_000L, 50)
    private var consecutiveFailures = 0
    private var circuitTripped = false
    private val diskSpool: CaliperDiskQueue? = config.spoolDir?.let { CaliperDiskQueue(it) }
    private val artifactSpool: CaliperArtifactSpool? =
        config.spoolDir?.let { CaliperArtifactSpool(File(it, "artifacts"), MAX_PENDING_ARTIFACTS) }
    private val pendingArtifacts = ArrayDeque<CaliperArtifactSpool.PendingArtifact>(MAX_PENDING_ARTIFACTS)

    fun getConfig(): CaliperConfig = config
    fun currentSceneName(): String = synchronized(lock) { currentScene }
    fun currentSessionId(): String = sessionManager.currentSessionId()
    fun sessionManager(): CaliperSessionManager = sessionManager

    @JvmOverloads
    fun onProcessStart(nowMonotonicMs: Long = monotonicClockMs()): String =
        sessionManager.onProcessStart(nowMonotonicMs)

    @JvmOverloads
    fun onBackground(nowMonotonicMs: Long = monotonicClockMs()): String =
        sessionManager.onBackground(nowMonotonicMs)

    @JvmOverloads
    fun onForeground(nowMonotonicMs: Long = monotonicClockMs()): String = synchronized(lock) {
        val previous = currentSessionId()
        sessionManager.onForeground(nowMonotonicMs).also {
            if (it != previous) breadcrumbs.clear()
            persistContext()
        }
    }

    private var stats = DeliveryStats()
    private var quotaWritePending = false
    private var quotaFile: QuotaFile? = null
    private var restoring = false
    private var policyStarted = false
    private var pendingStartup: TelemetryEvent? = null

    private var contextPending = false
    private fun persistContext() {
        val dir = config.spoolDir ?: return
        synchronized(lock) {
            if (!policyStarted || contextPending || worker.isShutdown) return
            contextPending = true
            runCatching { worker.execute {
                val snapshot = synchronized(lock) {
                    contextPending = false
                    CrashContext(currentSessionId(), config.resource.appVersion, config.resource.buildNumber,
                        lease?.policyId, lease?.ratePPM, breadcrumbs.snapshot().takeLast(16))
                }
                runCatching { snapshot.save(dir) }
            } }
        }
    }

    internal fun importFault(event: TelemetryEvent, context: CrashContext?): Boolean {
        if (context != null && diskSpool != null) {
            // Preserve the original build, never assign the new user's UID or symbols.
            val original = config.resource.copy(appVersion = context.version, buildNumber = context.build,
                userHash = null, symbolId = null, gitSha = null)
            return diskSpool.enqueueBatch(encodeBatchJson(wallClockMs(), original, listOf(event)), 1)
        }
        synchronized(lock) {
            if (queue.size >= config.maxQueueSize.coerceIn(1, 200)) return false
            queue.addLast(event)
            return true
        }
    }

    /** Keep slow dispatch serialization off the main Looper. */
    fun dispatchDiagnostic(task: () -> Unit) {
        runCatching { worker.execute { runCatching(task) } }
    }

    fun deliveryStats(): DeliveryStats = synchronized(lock) {
        stats.copy(evictedBatches = diskSpool?.evictedBatches() ?: 0L)
    }

    private var uploadPending = false

    // One timer per non-empty managed queue, no idle polling.
    private fun scheduleUpload() {
        if (!policyStarted || uploadPending || worker.isShutdown) return
        uploadPending = true
        runCatching {
            worker.schedule({
                val ready = synchronized(lock) {
                    uploadPending = false
                    queue.isNotEmpty() && !circuitTripped
                }
                if (ready) runCatching { flushBlocking() }
            }, 15, TimeUnit.SECONDS)
        }.onFailure { uploadPending = false }
    }

    /** Called once by the platform agent. The loader runs off the main thread. */
    fun startPolicyRefresh(initial: PolicyLease?, load: (() -> PolicyLease)?) {
        synchronized(lock) {
            if (policyStarted) return
            policyStarted = true
            restoring = true
        }
        worker.execute {
            try {
                val file = config.spoolDir?.let(::QuotaFile)
                val saved = file?.read().orEmpty()
                synchronized(lock) {
                    quota.restore(saved)
                    quotaFile = file
                    restoring = false
                }
                persistContext()
                initial?.let(::applyLease)
                if (load != null) refresh(load)
            } catch (_: Throwable) {
                synchronized(lock) { circuitTripped = true }
            }
        }
    }

    private fun refresh(load: () -> PolicyLease) {
        val delay = try {
            val next = load()
            require(next.policyId.isNotBlank() && next.leaseTtlMs > 0 &&
                next.ratePPM in 0L..1_000_000L && next.maxEvents24h in 0..100_000)
            applyLease(next)
            (next.leaseTtlMs.coerceAtMost(86_400_000L) * 4 / 5).coerceAtLeast(1_000L)
        } catch (_: Throwable) {
            synchronized(lock) { stats = stats.copy(refreshFailures = stats.refreshFailures + 1) }
            30_000L
        }
        if (!worker.isShutdown) runCatching { worker.schedule({ refresh(load) }, delay, TimeUnit.MILLISECONDS) }
    }

    fun applyLease(nextLease: PolicyLease) {
        synchronized(lock) {
            lease = nextLease
            quota.cap = nextLease.maxEvents24h
            persistContext()
            if (restoring) return
            val deferred = pendingStartup ?: return
            pendingStartup = null
            if (wallClockMs() - deferred.occurredAtMs in 0L..60_000L) {
                enqueueWithEventId("startup", deferred.payloadJson, deferred.scene,
                    occurredAtMs = deferred.occurredAtMs, sessionId = deferred.sessionId)
            } else stats = stats.copy(dropped = stats.dropped + 1)
        }
    }

    /** One bounded startup slot, never uploaded until a live policy admits it. */
    fun recordFirstStartup(payloadJson: String) = synchronized(lock) {
        if (policyStarted && (restoring || lease == null)) {
            if (pendingStartup != null || circuitTripped || worker.isShutdown) return@synchronized false
            val event = TelemetryEvent(kind = "startup", occurredAtMs = wallClockMs(),
                scene = "startup", payloadJson = payloadJson, sessionId = sessionManager.currentSessionId())
            pendingStartup = event
            runCatching {
                worker.schedule({
                    synchronized(lock) {
                        if (pendingStartup === event) {
                            pendingStartup = null
                            stats = stats.copy(dropped = stats.dropped + 1)
                        }
                    }
                }, 60, TimeUnit.SECONDS)
            }.onFailure { pendingStartup = null }.isSuccess
        } else enqueue("startup", payloadJson, "startup")
    }

    /** Read-only check. Does not enqueue, spend quota, or trigger a policy request. */
    fun collectionStatus(kind: String): CollectionStatus = synchronized(lock) {
        if (circuitTripped || worker.isShutdown) return CollectionStatus.CIRCUIT_OPEN
        if (restoring) return CollectionStatus.RESTORING_QUOTA
        val active = lease ?: return CollectionStatus.AWAITING_POLICY
        val now = wallClockMs()
        when {
            !active.isCurrent(now) -> CollectionStatus.EXPIRED
            !active.permits(kind) -> CollectionStatus.DISABLED
            !active.isActive(now, config.installSeed) -> CollectionStatus.SAMPLED_OUT
            !quota.available(now) -> CollectionStatus.QUOTA_EXHAUSTED
            else -> CollectionStatus.READY
        }
    }

    fun isCollectorEnabled(collector: String): Boolean = synchronized(lock) {
        val active = lease ?: return false
        !circuitTripped && active.isActive(wallClockMs(), config.installSeed) && active.permits(collector)
    }

    fun setScene(scene: String) {
        synchronized(lock) { currentScene = scene }
        breadcrumbs.append(wallClockMs(), "navigation", CaliperDiagnosticRingLog.scrubPii("scene:$scene"))
        persistContext()
    }

    @JvmOverloads
    fun addBreadcrumb(
        category: String,
        message: String,
        timestampMs: Long = wallClockMs(),
    ) {
        breadcrumbs.append(timestampMs, category, CaliperDiagnosticRingLog.scrubPii(message))
        persistContext()
    }

    /** Caller passes a stable UI identifier, never a label, typed value or URL. */
    fun recordAction(gesture: String, control: String): Boolean {
        if (!isCollectorEnabled("ui_action") || !isCollectorEnabled("span") ||
            gesture !in setOf("tap", "submit", "scroll", "back", "swipe") ||
            !Regex("[a-z][a-z_.-]{0,47}").matches(control)) return false
        if (!startSpan("ui.$gesture.$control").end()) return false
        addBreadcrumb("ui_action", "$gesture:$control")
        return true
    }

    fun breadcrumbsSnapshot(): List<BreadcrumbRingBuffer.Crumb> = breadcrumbs.snapshot()

    @JvmOverloads
    fun breadcrumbsForAttachment(
        extra: List<BreadcrumbRingBuffer.Crumb> = emptyList(),
        maxBytes: Int = BreadcrumbRingBuffer.MAX_ATTACH_BYTES,
    ): List<BreadcrumbRingBuffer.Crumb> {
        val base = breadcrumbs.snapshot()
        val combined = if (extra.isEmpty()) {
            base
        } else {
            val merged = ArrayList<BreadcrumbRingBuffer.Crumb>(base.size + extra.size)
            merged.addAll(base)
            for (c in extra) {
                merged.add(BreadcrumbRingBuffer.normalize(c.timestampMs, c.category, c.message))
            }
            merged
        }
        return BreadcrumbRingBuffer.selectForAttachment(combined, maxBytes)
    }

    @JvmOverloads
    fun breadcrumbsJsonForAttachment(
        extra: List<BreadcrumbRingBuffer.Crumb> = emptyList(),
        maxBytes: Int = BreadcrumbRingBuffer.MAX_ATTACH_BYTES,
    ): String? {
        val selected = breadcrumbsForAttachment(extra, maxBytes)
        if (selected.isEmpty()) return null
        return BreadcrumbRingBuffer.encodeJsonArray(selected)
    }

    fun setScreenLoadTimeoutScheduler(scheduler: ((delayMs: Long, task: Runnable) -> (() -> Unit))?) {
        screenLoadTracker.setTimeoutScheduler(scheduler)
    }

    @JvmOverloads
    fun startScreenLoad(
        screenName: String,
        expectFullDisplay: Boolean = false,
    ): CaliperScreenLoadTrace = screenLoadTracker.startScreen(screenName, expectFullDisplay)

    fun activeScreenLoad(screenName: String): CaliperScreenLoadTrace? =
        screenLoadTracker.activeTrace(screenName)

    fun markScreenFirstFrame(screenName: String): Boolean =
        screenLoadTracker.markFirstFrame(screenName)

    @JvmOverloads
    fun reportScreenFullyDrawn(screenName: String = currentSceneName()): Boolean =
        screenLoadTracker.reportFullyDrawn(screenName)

    fun abortScreenLoad(screenName: String): Boolean =
        screenLoadTracker.abortScreen(screenName)

    @JvmOverloads
    fun checkScreenLoadTimeouts(nowMonotonicMs: Long = monotonicClockMs()): Int =
        screenLoadTracker.checkTimeouts(nowMonotonicMs)

    @JvmOverloads
    fun startSpan(
        name: String,
        parent: CaliperSpan? = null,
        scene: String? = null,
    ): CaliperSpan {
        val traceId = parent?.traceId ?: CaliperTraceContext.generateTraceId()
        val parentSpanId = parent?.spanId
        val spanId = CaliperTraceContext.generateSpanId(excluding = parentSpanId)
        val resolvedScene = (scene ?: parent?.scene)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?.let { CaliperJson.truncateUtf8(it, 64) }
        return CaliperSpan(
            client = this,
            rawName = name,
            traceId = traceId,
            spanId = spanId,
            parentSpanId = parentSpanId,
            startTimeMs = wallClockMs().coerceAtLeast(1L),
            startMonotonicMs = monotonicClockMs(),
            scene = resolvedScene,
            monotonicClockMs = monotonicClockMs,
        )
    }

    @JvmOverloads
    fun enqueue(
        kind: String,
        payloadJson: String,
        scene: String? = null,
        windowId: String? = null,
        occurredAtMs: Long = wallClockMs(),
        bypassSampling: Boolean = false,
        eventId: String? = null,
    ): Boolean = enqueueWithEventId(
        kind = kind,
        payloadJson = payloadJson,
        scene = scene,
        windowId = windowId,
        occurredAtMs = occurredAtMs,
        bypassSampling = bypassSampling,
        eventId = eventId,
    ) != null

    @JvmOverloads
    fun enqueueWithEventId(
        kind: String,
        payloadJson: String,
        scene: String? = null,
        windowId: String? = null,
        occurredAtMs: Long = wallClockMs(),
        bypassSampling: Boolean = false,
        eventId: String? = null,
        sessionId: String? = currentSessionId(),
    ): String? = synchronized(lock) {
        if (circuitTripped) return null
        val active = lease
        // Old occurrence timestamps cannot extend a managed lease or refill quota.
        val now = if (policyStarted) wallClockMs() else occurredAtMs
        if (active != null && !active.isCurrent(now) && (policyStarted || !bypassSampling)) {
            stats = stats.copy(expiredLease = stats.expiredLease + 1)
        }
        if (bypassSampling && policyStarted && active != null &&
            (!active.isCurrent(now) || !active.permits(kind))) {
            stats = stats.copy(denied = stats.denied + 1)
            return null
        }
        if (!bypassSampling) {
            if (restoring || active == null || !active.permits(kind) ||
                !active.isActive(now, config.installSeed) || !quota.tryConsume(now)) {
                stats = stats.copy(denied = stats.denied + 1)
                return null
            }
            quotaFile?.let { file ->
                if (!quotaWritePending) {
                    quotaWritePending = true
                    runCatching { worker.execute {
                        val times = synchronized(lock) {
                            quotaWritePending = false
                            quota.snapshot()
                        }
                        runCatching { file.save(times) }.onFailure { synchronized(lock) { circuitTripped = true } }
                    } }.onFailure { quotaWritePending = false; circuitTripped = true }
                }
            }
        }
        val activePolicyId = active?.policyId
        val activeRatePPM = active?.ratePPM

        val resolvedEventId = eventId?.trim()?.takeIf { it.isNotEmpty() } ?: UUID.randomUUID().toString()
        val maxCap = config.maxQueueSize.coerceIn(1, 200)
        while (queue.size >= maxCap) {
            queue.removeFirst()
            stats = stats.copy(dropped = stats.dropped + 1)
        }
        queue.addLast(
            TelemetryEvent(
                eventId = resolvedEventId,
                kind = kind,
                occurredAtMs = occurredAtMs,
                scene = scene ?: currentScene,
                windowId = windowId,
                policyId = activePolicyId,
                sampleRatePPM = activeRatePPM,
                payloadJson = payloadJson,
                sessionId = sessionId,
            )
        )
        scheduleUpload()
        resolvedEventId
    }

    /**
     * Records a Zero-PII masked post-crash/ANR diagnostic artifact (`screenshot` or `layout_snapshot`).
     * Enqueues a `diagnostic_artifact` metadata event (`masked: true`, `bypassSampling = true`) and
     * stages the binary payload for 2-step upload on [flushBlocking].
     *
     * Returns the generated `artifactEventId` if accepted, or `null` if rejected by policy or validation.
     */
    @JvmOverloads
    fun recordMaskedArtifact(
        artifactType: String,
        triggerEventId: String,
        triggerKind: String,
        contentType: String,
        bytes: ByteArray,
        widthPx: Int? = null,
        heightPx: Int? = null,
        scene: String? = null,
        requirePolicyEnabled: Boolean = true,
    ): String? {
        val cleanType = artifactType.trim()
        val cleanContentType = contentType.trim().lowercase()
        val contentTypeValid = when (cleanType) {
            "screenshot" -> cleanContentType == "image/png" ||
                cleanContentType == "image/webp" ||
                cleanContentType == "image/jpeg"
            "layout_snapshot" -> cleanContentType == "application/json"
            else -> false
        }
        if (!contentTypeValid) return null

        val cleanTriggerKind = triggerKind.trim()
        if (cleanTriggerKind != "crash" && cleanTriggerKind != "anr" && cleanTriggerKind != "abnormal_exit") {
            return null
        }

        val cleanTriggerEventId = triggerEventId.trim()
        if (cleanTriggerEventId.length !in 8..64) return null

        if (bytes.isEmpty() || bytes.size > CaliperDiagnosticArtifactBuilder.MAX_ARTIFACT_BYTES) {
            return null
        }
        if (widthPx != null && widthPx !in 0..CaliperDiagnosticArtifactBuilder.MAX_DIMENSION_PX) {
            return null
        }
        if (heightPx != null && heightPx !in 0..CaliperDiagnosticArtifactBuilder.MAX_DIMENSION_PX) {
            return null
        }
        if (requirePolicyEnabled && !isCollectorEnabled("diagnostic_artifact")) {
            return null
        }

        val payloadCopy = bytes.copyOf()
        val sha256 = CaliperDiagnosticArtifactBuilder.sha256Hex(payloadCopy)
        val artifactEventId = UUID.randomUUID().toString()
        val metadataJson = CaliperDiagnosticArtifactBuilder.buildMetadataPayloadJson(
            artifactType = cleanType,
            triggerEventId = cleanTriggerEventId,
            triggerKind = cleanTriggerKind,
            contentType = cleanContentType,
            sizeBytes = payloadCopy.size.toLong(),
            sha256 = sha256,
            widthPx = widthPx,
            heightPx = heightPx,
        )

        synchronized(lock) {
            if (circuitTripped) return null
            if (requirePolicyEnabled && lease?.enabledCollectors?.contains("diagnostic_artifact") != true) {
                return null
            }
            val maxCap = config.maxQueueSize.coerceIn(1, 200)
            while (queue.size >= maxCap) {
                queue.removeFirst()
                stats = stats.copy(dropped = stats.dropped + 1)
            }
            queue.addLast(
                TelemetryEvent(
                    eventId = artifactEventId,
                    kind = "diagnostic_artifact",
                    occurredAtMs = wallClockMs(),
                    scene = scene ?: currentScene,
                    windowId = null,
                    policyId = lease?.policyId,
                    sampleRatePPM = lease?.ratePPM,
                    payloadJson = metadataJson,
                    sessionId = sessionManager.currentSessionId(),
                )
            )
            while (pendingArtifacts.size >= MAX_PENDING_ARTIFACTS) {
                pendingArtifacts.removeFirst()
            }
            pendingArtifacts.addLast(
                CaliperArtifactSpool.PendingArtifact(
                    eventId = artifactEventId,
                    contentType = cleanContentType,
                    bytes = payloadCopy,
                )
            )
            artifactSpool?.put(artifactEventId, cleanContentType, payloadCopy)
        }
        return artifactEventId
    }

    fun pendingCount(): Int = synchronized(lock) { queue.size }

    fun pendingArtifactCount(): Int {
        val ids = HashSet<String>()
        artifactSpool?.listPending()?.forEach { ids.add(it.eventId) }
        synchronized(lock) {
            pendingArtifacts.forEach { ids.add(it.eventId) }
        }
        return ids.size
    }

    internal fun pendingEventsSnapshot(): List<TelemetryEvent> = synchronized(lock) { queue.toList() }

    fun flushAsync(onComplete: ((Int, Throwable?) -> Unit)? = null) {
        worker.submit {
            val result = runCatching { flushBlocking() }
            onComplete?.invoke(result.getOrDefault(0), result.exceptionOrNull())
        }
    }

    /** Gzip-compresses and posts queued batch (+ offline disk spool) to POST /v1/ingest; fail-closed on repeated errors. */
    fun flushBlocking(): Int {
        var sentCount = 0
        // 1. Drain any previously spooled offline batches first.
        diskSpool?.drainBatches { spooledJson, expected ->
            sentCount += postGzipJson(spooledJson, expected)
        }

        val batch: List<TelemetryEvent> = synchronized(lock) {
            if (circuitTripped) return sentCount
            if (queue.isEmpty()) {
                emptyList()
            } else {
                val copy = queue.toList()
                queue.clear()
                copy
            }
        }
        if (batch.isNotEmpty()) {
            val bodyJson = encodeBatchJson(wallClockMs(), config.resource, batch)
            try {
                sentCount += postGzipJson(bodyJson, batch.size)
                synchronized(lock) { consecutiveFailures = 0 }
            } catch (t: Throwable) {
                if (diskSpool?.enqueueBatch(bodyJson, batch.size) != true) synchronized(lock) {
                    stats = stats.copy(dropped = stats.dropped + batch.size)
                }
                recordFailure()
                throw t
            }
        }

        // 2. Drain pending masked diagnostic artifact binaries after metadata batches succeed.
        drainPendingArtifacts()
        return sentCount
    }

    private fun drainPendingArtifacts() {
        val isTripped = synchronized(lock) { circuitTripped }
        if (isTripped) return
        if (diskSpool != null && diskSpool.count() > 0) {
            // Defer binary upload until all offline metadata batches are ingested first.
            return
        }

        val unsentMetadataIds: Set<String>
        val toUpload = LinkedHashMap<String, CaliperArtifactSpool.PendingArtifact>()
        artifactSpool?.listPending()?.forEach { item ->
            toUpload[item.eventId] = item
        }
        synchronized(lock) {
            unsentMetadataIds = queue.mapNotNullTo(HashSet()) { ev ->
                if (ev.kind == "diagnostic_artifact") ev.eventId else null
            }
            for (item in pendingArtifacts) {
                toUpload.putIfAbsent(item.eventId, item)
            }
        }
        if (toUpload.isEmpty()) return

        for (artifact in toUpload.values) {
            if (artifact.eventId in unsentMetadataIds) continue
            val status = try {
                postGzipArtifact(artifact)
            } catch (_: Throwable) {
                // Transient transport error: keep/spool for next flush and never break batch flush.
                artifactSpool?.put(artifact.eventId, artifact.contentType, artifact.bytes)
                break
            }
            if (status in 200..299 || status in 400..499) {
                synchronized(lock) {
                    pendingArtifacts.removeAll { it.eventId == artifact.eventId }
                    artifactSpool?.remove(artifact.eventId)
                }
            } else {
                // 5xx or unexpected response: keep/spool for retry on next flush.
                artifactSpool?.put(artifact.eventId, artifact.contentType, artifact.bytes)
                break
            }
        }
    }

    private fun postGzipArtifact(artifact: CaliperArtifactSpool.PendingArtifact): Int {
        val compressed = gzip(artifact.bytes)
        val encodedId = URLEncoder.encode(artifact.eventId, "UTF-8")
        val url = "${config.endpointUrl.trimEnd('/')}/v1/diagnostics/artifacts/$encodedId/upload"
        val conn = (URI.create(url).toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10_000
            readTimeout = 10_000
            doOutput = true
            setRequestProperty("Content-Type", artifact.contentType)
            setRequestProperty("Content-Encoding", "gzip")
            config.apiKey?.takeIf { it.isNotEmpty() }?.let { setRequestProperty("X-Caliper-Key", it) }
        }
        return try {
            conn.outputStream.use { it.write(compressed) }
            conn.responseCode
        } finally {
            conn.disconnect()
        }
    }

    private fun postGzipJson(bodyJson: String, expected: Int?): Int {
        val compressed = gzip(bodyJson.toByteArray(Charsets.UTF_8))
        val conn = (URI.create("${config.endpointUrl.trimEnd('/')}/v1/ingest").toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10_000
            readTimeout = 10_000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Content-Encoding", "gzip")
            config.apiKey?.takeIf { it.isNotEmpty() }?.let { setRequestProperty("X-Caliper-Key", it) }
        }
        try {
            conn.outputStream.use { it.write(compressed) }
            val status = conn.responseCode
            if (status !in 200..299) {
                throw IllegalStateException("ingest HTTP $status")
            }
            val receipt = IngestReceipt.read(conn.inputStream, expected)
            if (receipt == null) {
                synchronized(lock) { stats = stats.copy(invalidReceipts = stats.invalidReceipts + 1) }
                throw IllegalStateException("invalid ingest receipt")
            }
            synchronized(lock) {
                stats = stats.copy(accepted = stats.accepted + receipt.accepted,
                    duplicates = stats.duplicates + receipt.duplicates, rejected = stats.rejected + receipt.rejected)
            }
            return receipt.accepted
        } finally {
            conn.disconnect()
        }
    }

    fun shutdown() {
        worker.shutdown()
        runCatching { worker.awaitTermination(2, TimeUnit.SECONDS) }
    }

    /** Records a custom multi-stage business journey trace (e.g. article_open_to_readable). */
    fun recordCustomJourney(
        journeyName: String,
        status: String = "success",
        durationMs: Double? = null,
        stages: List<Pair<String, Double>> = emptyList(),
        errorCode: String? = null,
        scene: String? = null,
    ): Boolean {
        val sb = StringBuilder(128)
        sb.append("""{"journey_name":${q(journeyName)},"status":${q(status)}""")
        if (durationMs != null && durationMs.isFinite() && durationMs >= 0.0) {
            sb.append(""","duration_ms":$durationMs""")
        }
        if (!errorCode.isNullOrEmpty()) {
            sb.append(""","error_code":${q(errorCode)}""")
        }
        if (stages.isNotEmpty()) {
            sb.append(""","stages":[""")
            stages.take(16).forEachIndexed { idx, (name, ms) ->
                if (idx > 0) sb.append(',')
                val safeMs = if (ms.isFinite() && ms >= 0.0) ms else 0.0
                sb.append("""{"name":${q(name)},"duration_ms":$safeMs}""")
            }
            sb.append(']')
        }
        sb.append('}')
        return enqueue(kind = "custom_scene", payloadJson = sb.toString(), scene = scene)
    }

    private fun recordFailure() = synchronized(lock) {
        consecutiveFailures += 1
        if (consecutiveFailures >= config.maxConsecutiveFailures) {
            circuitTripped = true
        }
    }

    companion object {
        private const val MAX_PENDING_ARTIFACTS = 8

        internal fun encodeBatchJson(sentAtMs: Long, r: ResourceIdentity, events: List<TelemetryEvent>): String {
            val sb = StringBuilder(256 + events.size * 180)
            sb.append("""{"schema_version":1,"sent_at_ms":$sentAtMs,"resource":{""")
            sb.append(""""app_id":${q(r.appId)},"platform":${q(r.platform)},"env":${q(r.env)},""")
            sb.append(""""app_version":${q(r.appVersion)},"build_number":${q(r.buildNumber)},""")
            r.gitSha?.let { sb.append(""""git_sha":${q(it)},""") }
            r.symbolId?.let { sb.append(""""symbol_id":${q(it)},""") }
            sb.append(""""adapter":${q(r.adapter)},"sdk_name":${q(r.sdkName)},"sdk_version":${q(r.sdkVersion)},""")
            sb.append(""""install_hash":${q(r.installHash)}""")
            r.userHash?.let { sb.append(""","user_hash":${q(it)}""") }
            r.osVersion?.let { sb.append(""","os_version":${q(it)}""") }
            r.deviceModel?.let { sb.append(""","device_model":${q(it)}""") }
            sb.append("""},"events":[""")
            events.forEachIndexed { idx, ev ->
                if (idx > 0) sb.append(',')
                sb.append("""{"event_id":${q(ev.eventId)},"kind":${q(ev.kind)},"occurred_at_ms":${ev.occurredAtMs},"contract_version":${ev.contractVersion}""")
                ev.scene?.let { sb.append(""","scene":${q(it)}""") }
                ev.windowId?.let { sb.append(""","window_id":${q(it)}""") }
                ev.sessionId?.takeIf { it.isNotEmpty() }?.let { sb.append(""","session_id":${q(it)}""") }
                ev.policyId?.let { sb.append(""","policy_id":${q(it)}""") }
                ev.sampleRatePPM?.let { sb.append(""","sample_rate_ppm":$it""") }
                sb.append(""","payload":${ev.payloadJson}}""")
            }
            sb.append("]}")
            return sb.toString()
        }

        private fun q(s: String): String = CaliperJson.quote(s)

        private fun gzip(raw: ByteArray): ByteArray {
            val out = ByteArrayOutputStream(raw.size)
            GZIPOutputStream(out).use { it.write(raw) }
            return out.toByteArray()
        }
    }
}
