package io.caliper.apm.android

import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.view.FrameMetrics
import android.view.Window
import io.caliper.apm.BreadcrumbRingBuffer
import io.caliper.apm.CaliperAppLaunchTracker
import io.caliper.apm.CaliperAutoInstrumentHooks
import io.caliper.apm.CaliperClient
import io.caliper.apm.CaliperConfig
import io.caliper.apm.CaliperDiagnosticRingLog
import io.caliper.apm.CaliperProcessCpuSampler
import io.caliper.apm.CaliperRemoteLogAgent
import io.caliper.apm.CaliperScreenLoadTrace
import io.caliper.apm.CaliperSpan
import io.caliper.apm.CaliperStartupPayload
import io.caliper.apm.CaliperWatchdog
import io.caliper.apm.FluencyTimeline
import io.caliper.apm.CaliperJson
import io.caliper.apm.LaunchType
import io.caliper.apm.PolicyLease
import java.io.File
import java.lang.ref.WeakReference
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Framework-agnostic configuration switches for [CaliperAndroidAgent.install].
 * Core performance collectors default to `true` for pure Native Android apps.
 * Post-crash/ANR diagnostic artifacts (`enableCrashDiagnosticArtifacts`) strictly default to
 * `false` (Zero-PII opt-in + remote policy lease `"diagnostic_artifact"` gate).
 * Optional cross-platform adapters (e.g. Flutter) may disable native Activity FrameMetrics /
 * automatic Activity scene naming when the cross-platform rendering engine owns frame timing
 * and route scenes.
 */
data class CaliperAndroidAgentOptions(
    val enableAutoFrameMetrics: Boolean = true,
    val enableAutoActivityScenes: Boolean = true,
    val enableResourceMonitor: Boolean = true,
    val enableWatchdog: Boolean = true,
    val enableLooperMonitor: Boolean = true,
    val enableDailyDiskAudit: Boolean = true,
    val enableAutoScreenLoad: Boolean = true,
    val enableCrashDiagnosticArtifacts: Boolean = false,
    val enableLooperCpuTiming: Boolean = false,
    val automaticallyRefreshPolicy: Boolean = true,
    /** Activity simple names whose real content is signalled via reportFullyDrawn. */
    val fullDisplayScreens: Set<String> = emptySet(),
    /** Experimental, requires the Looper and FrameMetrics monitors. No change to ANR thresholds. */
    val enableShortStallStacks: Boolean = false,
)

/**
 * Drop-in Pure-Native Android APM Agent (Zero React Native or Flutter dependencies).
 *
 * Wires public Android OS APIs automatically on [install]:
 * - Single-anchor 3-stage Cold Start conservation (`Process.getStartElapsedRealtime()` -> first content frame)
 * - API 31+ `FrameMetrics.DEADLINE` vs API 26-30 `heuristic` strictly isolated fluency windows
 * - API 30+ `ActivityManager.getHistoricalProcessExitReasons` (ANR / OOM / LMK abnormal exit attribution)
 * - Chained `UncaughtExceptionHandler` (never swallows host/other crash handlers)
 * - Off-main-thread Watchdog ANR / stall stack sampler + bounded offline disk spool + remote log poller
 */
object CaliperAndroidAgent {
    private val installed = AtomicBoolean(false)
    private lateinit var client: CaliperClient
    private val ringLog = CaliperDiagnosticRingLog(maxLines = 500)
    private val cpuSampler = CaliperProcessCpuSampler()
    private val activeForegroundActivities = AtomicInteger(0)
    @Volatile
    private var currentScene: String = "startup"
    @Volatile
    private var agentOptions: CaliperAndroidAgentOptions = CaliperAndroidAgentOptions()
    @Volatile
    private var topActivityRef: WeakReference<Activity>? = null
    private var watchdog: CaliperWatchdog? = null
    private var looperMonitor: CaliperLooperMonitor? = null
    private var launchTracker: CaliperAppLaunchTracker? = null
    private var processStartElapsedMs: Long = 0L
    private var nativeInitDoneElapsedMs: Long = 0L
    @Volatile
    private var runtimeInitDoneElapsedMs: Long = 0L
    private val firstFrameReported = AtomicBoolean(false)
    private const val RESOURCE_SAMPLE_INTERVAL_MS = 30_000L

    @JvmStatic
    @JvmOverloads
    fun install(
        application: Application,
        config: CaliperConfig,
        defaultLease: PolicyLease? = null,
        options: CaliperAndroidAgentOptions = CaliperAndroidAgentOptions(),
    ): CaliperClient {
        if (!installed.compareAndSet(false, true)) {
            return client
        }
        agentOptions = options
        processStartElapsedMs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            Process.getStartElapsedRealtime()
        } else {
            SystemClock.elapsedRealtime()
        }
        val spool = config.spoolDir ?: File(application.filesDir, "caliper-spool")
        client = CaliperClient(
            config = config.copy(spoolDir = spool),
            monotonicClockMs = { SystemClock.elapsedRealtime() },
        )
        launchTracker = CaliperAppLaunchTracker(
            client = client,
            monotonicClockMs = { SystemClock.elapsedRealtime() },
        )
        if (options.automaticallyRefreshPolicy) {
            client.startPolicyRefresh(defaultLease) { fetchPolicy(config) }
        } else {
            defaultLease?.let(client::applyLease)
        }

        if (options.enableLooperMonitor) {
            looperMonitor = CaliperLooperMonitor(client, measureCpu = options.enableLooperCpuTiming).also { it.start() }
        }
        val tombstoneDir = File(application.filesDir, "caliper-tombstones")
        CaliperNativeBridge.install(
            tombstoneDir = tombstoneDir,
            client = client,
            looperTracker = looperMonitor?.tracker,
            enableSigQuitAnr = true,
        )
        installUncaughtExceptionChain()
        client.dispatchDiagnostic { reportHistoricalAbnormalExits(application) }
        installLifecycleAndFrameMetrics(application, options)
        if (options.enableWatchdog) {
            installWatchdog()
        }
        wireAutoInstrumentHooks()
        if (options.enableDailyDiskAudit) {
            CaliperDiskMonitor.scheduleDailyAuditAsync(application, client)
        }

        nativeInitDoneElapsedMs = SystemClock.elapsedRealtime()
        ringLog.append("INFO", "Caliper", "installed android agent sdk=${config.resource.sdkVersion}")
        return client
    }

    @JvmStatic
    fun isInstalled(): Boolean = installed.get()

    @JvmStatic
    fun client(): CaliperClient = client

    /** Returns the active lowercase UUIDv4 `session_id`, or `null` if [install] has not been called. */
    @JvmStatic
    fun currentSessionId(): String? = if (installed.get()) client.currentSessionId() else null

    /** Appends a normalized, PII-scrubbed breadcrumb to the bounded 200-entry ring buffer. */
    @JvmStatic
    fun addBreadcrumb(category: String, message: String) {
        if (installed.get()) {
            client.addBreadcrumb(category, message)
        }
    }

    /**
     * Starts a `screen_load` (TTID / optional TTFD) trace for [screenName].
     * Set [expectFullDisplay] to `true` when you will call [reportFullyDrawn] after initial render.
     */
    @JvmStatic
    @JvmOverloads
    fun startScreenLoad(
        screenName: String,
        expectFullDisplay: Boolean = false,
    ): CaliperScreenLoadTrace? {
        if (!installed.get()) return null
        return client.startScreenLoad(screenName = screenName, expectFullDisplay = expectFullDisplay)
    }

    /** Reports Time to Full Display (TTFD) for [screenName] (defaults to the active scene). */
    @JvmStatic
    @JvmOverloads
    fun reportFullyDrawn(screenName: String? = null): Boolean {
        if (!installed.get()) return false
        return client.reportScreenFullyDrawn(screenName ?: currentScene)
    }

    /** Starts a generic parent/child [CaliperSpan] reusing W3C `trace_id`/`span_id` identifiers. */
    @JvmStatic
    @JvmOverloads
    fun startSpan(
        name: String,
        parent: CaliperSpan? = null,
        scene: String? = null,
    ): CaliperSpan? {
        if (!installed.get()) return null
        return client.startSpan(name = name, parent = parent, scene = scene)
    }

    /** Fragment, Compose or router entry. Signal real frame and content readiness on the returned trace. */
    @JvmStatic
    @JvmOverloads
    fun beginRoute(name: String, expectFullDisplay: Boolean = true): CaliperScreenLoadTrace? {
        if (!installed.get() || !Regex("[A-Za-z][A-Za-z_.-]{0,63}").matches(name)) return null
        setScene(name)
        return client.startScreenLoad(name, expectFullDisplay)
    }

    /** Synchronizes active route/scene across resource sampler, telemetry client, and NDK tombstone context. */
    @JvmStatic
    fun setScene(scene: String) {
        val clean = scene.trim().ifEmpty { "unknown" }
        currentScene = clean
        if (installed.get()) {
            client.setScene(clean)
            CaliperNativeBridge.setScene(clean)
        }
    }

    /** Records runtime engine bootstrap completion on the same monotonic clock used for process start. */
    @JvmStatic
    fun markRuntimeInitDone() {
        if (!installed.get() || runtimeInitDoneElapsedMs > 0L) return
        runtimeInitDoneElapsedMs = SystemClock.elapsedRealtime()
    }

    @JvmStatic
    fun log(level: String, tag: String, message: String) {
        ringLog.append(level, tag, message)
    }

    /** Call once when the first meaningful screen renders its initial content. */
    @JvmStatic
    @JvmOverloads
    fun markFirstContentFrame(runtimeInitMs: Double? = null) {
        if (!installed.get() || !firstFrameReported.compareAndSet(false, true)) return
        val now = SystemClock.elapsedRealtime()
        val total = (now - processStartElapsedMs).coerceAtLeast(1L).toDouble()
        val nativeInit = (nativeInitDoneElapsedMs - processStartElapsedMs).coerceIn(0L, total.toLong()).toDouble()
        val derivedRt = runtimeInitMs ?: if (runtimeInitDoneElapsedMs > nativeInitDoneElapsedMs) {
            (runtimeInitDoneElapsedMs - nativeInitDoneElapsedMs).toDouble()
        } else {
            null
        }
        val rt = derivedRt?.coerceIn(0.0, (total - nativeInit).coerceAtLeast(0.0))
        val firstFrame = (total - nativeInit - (rt ?: 0.0)).coerceAtLeast(0.0)

        val payload = CaliperStartupPayload.buildJson(
            totalDurationMs = total,
            launchType = LaunchType.COLD,
            startAnchor = "process_start",
            endAnchor = "first_content_frame",
            result = "success",
            nativeInitMs = nativeInit,
            runtimeInitMs = rt,
            firstFrameMs = firstFrame,
        )
        client.recordFirstStartup(payload)
        client.flushAsync()
    }

    @JvmStatic
    @JvmOverloads
    fun captureProcessMemoryAndCpu(
        scene: String = currentScene,
        cpuPct: Double? = null,
        windowDurationMs: Long = RESOURCE_SAMPLE_INTERVAL_MS,
    ) {
        if (!installed.get()) return
        val memInfo = Debug.MemoryInfo()
        Debug.getMemoryInfo(memInfo)
        val totalPssKiB = memInfo.totalPss.toDouble().coerceAtLeast(0.0)
        val resolvedCpu = (cpuPct ?: cpuSampler.sampleSelf(SystemClock.elapsedRealtime()) ?: 0.0).coerceAtLeast(0.0)
        val safeWindow = windowDurationMs.coerceAtLeast(1L)
        val payload = """{"window_duration_ms":$safeWindow,"cpu_pct":$resolvedCpu,"memory_kind":"android_pss_kib","memory_peak_kib":$totalPssKiB,"memory_avg_kib":$totalPssKiB,"sample_count":1}"""
        client.enqueue(kind = "resource_window", payloadJson = payload, scene = scene)
    }

    @JvmStatic
    fun pollRemoteLogTasksAsync() {
        if (!installed.get()) return
        Thread({
            runCatching { CaliperRemoteLogAgent(client.getConfig(), ringLog).pollAndFulfillOnce() }
        }, "caliper-rlog-poller").apply { isDaemon = true; start() }
    }

    private fun installUncaughtExceptionChain() {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            runCatching {
                val top = throwable.stackTrace.firstOrNull()
                val fp = "android-${throwable.javaClass.simpleName}-${top?.className ?: "unknown"}-${top?.lineNumber ?: 0}"
                val framesJson = throwable.stackTrace.take(32).joinToString(",") { f ->
                    """{"symbol":"${esc("${f.className}.${f.methodName}")}","file":"${esc(f.fileName ?: "SourceFile")}","line":${f.lineNumber.coerceAtLeast(0)},"in_app":true}"""
                }
                val crumbsJson = client.breadcrumbsJsonForAttachment()
                val crumbsPart = if (crumbsJson != null) ""","breadcrumbs":$crumbsJson""" else ""
                val title = esc("${throwable.javaClass.simpleName}: ${throwable.message ?: "uncaught exception"}").take(240)
                val payload = """{"fingerprint":"${esc(fp)}","title":"$title","fatal":true,"exception_type":"${esc(throwable.javaClass.name)}","thread_name":"${esc(thread.name)}","frames":[$framesJson]$crumbsPart}"""
                val triggerEventId = UUID.randomUUID().toString()
                client.enqueue(
                    kind = "crash",
                    payloadJson = payload,
                    bypassSampling = true,
                    eventId = triggerEventId,
                )
                if (agentOptions.enableCrashDiagnosticArtifacts && client.isCollectorEnabled("diagnostic_artifact")) {
                    runCatching {
                        CaliperAndroidArtifactCapturer.captureAndEnqueue(
                            activity = topActivityRef?.get(),
                            client = client,
                            triggerEventId = triggerEventId,
                            triggerKind = "crash",
                            scene = currentScene,
                        )
                    }
                }
                // Persist synchronously to disk spool if network flush cannot finish before death.
                runCatching { client.flushBlocking() }
            }
            previous?.uncaughtException(thread, throwable)
        }
    }

    private fun reportHistoricalAbnormalExits(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        runCatching {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return
            val prefs = context.getSharedPreferences("caliper_apm_state", Context.MODE_PRIVATE)
            val lastReportedTs = prefs.getLong("last_exit_ts", 0L)
            val exits = am.getHistoricalProcessExitReasons(context.packageName, 0, 5)
            var newest = lastReportedTs
            for (info in exits) {
                if (info.timestamp <= lastReportedTs) continue
                if (info.timestamp > newest) newest = info.timestamp
                if (info.reason == ApplicationExitInfo.REASON_LOW_MEMORY ||
                    info.reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
                    info.reason == ApplicationExitInfo.REASON_ANR
                ) {
                    val reasonName = when (info.reason) {
                        ApplicationExitInfo.REASON_LOW_MEMORY -> "REASON_LOW_MEMORY"
                        ApplicationExitInfo.REASON_CRASH_NATIVE -> "REASON_CRASH_NATIVE"
                        ApplicationExitInfo.REASON_ANR -> "REASON_ANR"
                        else -> "REASON_OTHER"
                    }
                    val payload = """{"fingerprint":"android-exit-$reasonName","title":"Abnormal Process Exit ($reasonName)","fatal":${info.reason != ApplicationExitInfo.REASON_ANR},"exit_reason":"$reasonName","process_importance":"${info.importance}","frames":[]}"""
                    client.enqueueWithEventId(kind = if (info.reason == ApplicationExitInfo.REASON_ANR) "anr" else "abnormal_exit", payloadJson = payload, scene = "unknown", occurredAtMs = info.timestamp, bypassSampling = true, sessionId = null)
                }
            }
            if (newest > lastReportedTs) {
                prefs.edit().putLong("last_exit_ts", newest).apply()
            }
        }
    }

    private data class Stall(val scene: String, val at: Long, val frames: List<String>)
    @Volatile private var lastStall: Stall? = null

    private data class ActiveFluencyWindow(
        val timeline: FluencyTimeline,
        val listener: Window.OnFrameMetricsAvailableListener,
        val roll: Runnable,
        val sampler: ShortStallSampler?,
    )

    private fun installLifecycleAndFrameMetrics(application: Application, options: CaliperAndroidAgentOptions) {
        val metricsThread = HandlerThread("caliper-framemetrics", Process.THREAD_PRIORITY_BACKGROUND).apply { start() }
        val metricsHandler = Handler(metricsThread.looper)
        val stallBudget = if (options.enableShortStallStacks && options.enableAutoFrameMetrics &&
            looperMonitor != null) StallBudget() else null

        client.setScreenLoadTimeoutScheduler { delayMs, task ->
            metricsHandler.postDelayed(task, delayMs)
            val cancel: () -> Unit = { metricsHandler.removeCallbacks(task) }
            cancel
        }

        if (options.enableResourceMonitor) {
            // Prime CPU baseline off the main thread and schedule low-frequency foreground PSS/CPU sampling.
            metricsHandler.post { runCatching { cpuSampler.sampleSelf(SystemClock.elapsedRealtime()) } }
            val periodicResourceSampler = object : Runnable {
                override fun run() {
                    if (!installed.get()) return
                    if (activeForegroundActivities.get() > 0) {
                        runCatching {
                            captureProcessMemoryAndCpu(scene = currentScene, cpuPct = null, windowDurationMs = RESOURCE_SAMPLE_INTERVAL_MS)
                        }
                    }
                    metricsHandler.postDelayed(this, RESOURCE_SAMPLE_INTERVAL_MS)
                }
            }
            metricsHandler.postDelayed(periodicResourceSampler, RESOURCE_SAMPLE_INTERVAL_MS)
        }

        application.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            private val listeners = HashMap<Int, ActiveFluencyWindow>()
            private val autoScreenTraces = HashMap<Int, CaliperScreenLoadTrace>()

            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
                val id = System.identityHashCode(activity)
                launchTracker?.onActivityCreated(id)
                if (options.enableAutoScreenLoad) {
                    autoScreenTraces[id] = client.startScreenLoad(
                        screenName = activity.javaClass.simpleName,
                        expectFullDisplay = activity.javaClass.simpleName in options.fullDisplayScreens,
                    )
                }
            }

            override fun onActivityStarted(activity: Activity) {
                activeForegroundActivities.incrementAndGet()
                val transition = launchTracker?.onActivityStarted(System.identityHashCode(activity))
                if (transition == LaunchType.WARM || transition == LaunchType.HOT) {
                    CaliperNativeBridge.setSession(client.currentSessionId())
                    client.addBreadcrumb("lifecycle", "foreground:${transition.wireValue}")
                }
            }

            override fun onActivityStopped(activity: Activity) {
                if (activeForegroundActivities.decrementAndGet() < 0) {
                    activeForegroundActivities.set(0)
                }
                val id = System.identityHashCode(activity)
                val changingConfig = activity.isChangingConfigurations
                if (!changingConfig) {
                    autoScreenTraces.remove(id)?.abort()
                }
                val wentBackground = launchTracker?.onActivityStopped(id, changingConfig) == true
                if (wentBackground) {
                    client.addBreadcrumb("lifecycle", "background")
                    client.flushAsync()
                }
            }

            override fun onActivityResumed(activity: Activity) {
                topActivityRef = WeakReference(activity)
                val screenName = activity.javaClass.simpleName
                if (options.enableAutoActivityScenes) {
                    currentScene = screenName
                    client.setScene(screenName)
                    CaliperNativeBridge.setScene(screenName)
                }
                val needsWarmHotFrame = launchTracker?.hasPendingWarmHotLaunch() == true
                val activeScreenTrace = if (options.enableAutoScreenLoad) {
                    client.activeScreenLoad(screenName)
                } else {
                    null
                }
                if (needsWarmHotFrame || (activeScreenTrace != null && !activeScreenTrace.isFinished())) {
                    val onFirstFrame = Runnable {
                        if (needsWarmHotFrame) {
                            runCatching {
                                if (launchTracker?.onFirstFrameDrawn() == true) {
                                    client.flushAsync()
                                }
                            }
                        }
                        if (activeScreenTrace != null) {
                            runCatching { activeScreenTrace.markFirstFrame() }
                        }
                    }
                    val decorView = activity.window?.decorView
                    if (decorView != null) {
                        decorView.post(onFirstFrame)
                    } else {
                        onFirstFrame.run()
                    }
                }
                if (options.enableAutoFrameMetrics && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    val usesDeadline = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                    val algo = if (usesDeadline) {
                        "android_frame_metrics_deadline"
                    } else {
                        "android_frame_metrics_heuristic"
                    }
                    var sampler: ShortStallSampler? = null
                    val timeline = FluencyTimeline(SystemClock.elapsedRealtime(), currentScene) { scene, start, end, acc ->
                        val stack = lastStall?.takeIf { it.scene == scene && it.at >= start && it.at < end }
                        val shortFrames = sampler?.finishWindow(scene, start, end)
                        val suffix = (stack?.frames ?: shortFrames)?.take(32)?.joinToString(",") { CaliperJson.quote(it.take(256)) }
                            ?.let { ""","stall_stack":[$it]""" }.orEmpty()
                        val buckets = acc.frameDurationBuckets.joinToString(",")
                        val payload = """{"algorithm":"$algo","window_duration_ms":${end - start},"frame_count":${acc.frameCount},"jank_frame_count":${acc.jankFrameCount},"severe_jank_frame_count":${acc.severeJankFrameCount},"frame_duration_buckets":[$buckets]$suffix}"""
                        client.enqueue(kind = "fluency_window", payloadJson = payload, scene = scene)
                    }
                    val roll = object : Runnable {
                        override fun run() {
                            runCatching { timeline.rotate(SystemClock.elapsedRealtime(), currentScene) }
                            metricsHandler.postDelayed(this, FluencyTimeline.INTERVAL)
                        }
                    }
                    val listener = Window.OnFrameMetricsAvailableListener { _, frameMetrics, _ ->
                        runCatching {
                            val totalNs = frameMetrics.getMetric(FrameMetrics.TOTAL_DURATION)
                            timeline.recordAndroidFrame(SystemClock.elapsedRealtime(), currentScene, totalNs, usesDeadline) {
                                frameMetrics.getMetric(FrameMetrics.DEADLINE)
                            }
                        }
                    }
                    runCatching {
                        activity.window?.addOnFrameMetricsAvailableListener(listener, metricsHandler)
                        val monitor = looperMonitor
                        if (stallBudget != null && monitor != null) {
                            sampler = ShortStallSampler(client, monitor, metricsHandler, timeline, stallBudget) { currentScene }
                            monitor.sampler = sampler
                        }
                        listeners[System.identityHashCode(activity)] = ActiveFluencyWindow(timeline, listener, roll, sampler)
                        metricsHandler.postDelayed(roll, FluencyTimeline.INTERVAL)
                    }
                }
            }

            override fun onActivityPaused(activity: Activity) {
                if (topActivityRef?.get() === activity) {
                    topActivityRef = null
                }
                val entry = listeners.remove(System.identityHashCode(activity)) ?: return
                entry.sampler?.stop()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    runCatching { activity.window?.removeOnFrameMetricsAvailableListener(entry.listener) }
                }
                metricsHandler.post {
                    metricsHandler.removeCallbacks(entry.roll)
                    runCatching { entry.timeline.rotate(SystemClock.elapsedRealtime(), currentScene, finish = true) }
                    client.flushAsync()
                }
            }

            override fun onActivitySaveInstanceState(a: Activity, outState: Bundle) {}

            override fun onActivityDestroyed(activity: Activity) {
                if (topActivityRef?.get() === activity) {
                    topActivityRef = null
                }
                val id = System.identityHashCode(activity)
                val changingConfig = activity.isChangingConfigurations
                launchTracker?.onActivityDestroyed(id, changingConfig)
                autoScreenTraces.remove(id)?.abort()
            }
        })
    }

    private fun installWatchdog() {
        val mainHandler = Handler(Looper.getMainLooper())
        watchdog = CaliperWatchdog(
            mainThread = Looper.getMainLooper().thread,
            postToMain = { mainHandler.post(it) },
            hangThresholdMs = 3000L,
            pollIntervalMs = 1000L,
            onHangDetected = { durMs, frames ->
                val framesJson = frames.joinToString(",") { f -> """{"symbol":"${esc(f)}","in_app":true}""" }
                val nowWall = System.currentTimeMillis()
                val nowMono = SystemClock.elapsedRealtime()
                lastStall = Stall(currentScene, nowMono, frames)
                val extraCrumbs = ArrayList<BreadcrumbRingBuffer.Crumb>()
                extraCrumbs.add(BreadcrumbRingBuffer.Crumb(nowWall, "main_thread",
                    "state=${Looper.getMainLooper().thread.state.name} blocked_ms=$durMs"))
                looperMonitor?.tracker?.currentInFlight(nowMono)?.let { inf ->
                    val wallTs = (nowWall - (nowMono - inf.startedAtMs).coerceAtLeast(0L)).coerceAtLeast(1L)
                    extraCrumbs.add(
                        BreadcrumbRingBuffer.Crumb(
                            timestampMs = wallTs,
                            category = "looper_inflight",
                            message = "${inf.target} (${inf.callback}:${inf.what}) blocked ${inf.elapsedMs}ms",
                        )
                    )
                }
                looperMonitor?.tracker?.snapshotHistory(6)?.forEach { rec ->
                    val wallTs = (nowWall - (nowMono - rec.endedAtMs).coerceAtLeast(0L)).coerceAtLeast(1L)
                    extraCrumbs.add(
                        BreadcrumbRingBuffer.Crumb(
                            timestampMs = wallTs,
                            category = "looper_history",
                            message = "${rec.target} (${rec.callback}:${rec.what}) ${rec.durationMs}ms",
                        )
                    )
                }
                val crumbsJson = client.breadcrumbsJsonForAttachment(extra = extraCrumbs)
                val crumbsPart = if (crumbsJson != null) ""","breadcrumbs":$crumbsJson""" else ""
                val payload = """{"fingerprint":"android-anr-${frames.firstOrNull()?.hashCode() ?: 0}","title":"Main Thread Stall (${durMs}ms)","fatal":false,"exception_type":"WatchdogHang","thread_name":"main","frames":[$framesJson]$crumbsPart}"""
                val triggerEventId = UUID.randomUUID().toString()
                client.enqueue(
                    kind = "anr",
                    payloadJson = payload,
                    bypassSampling = true,
                    eventId = triggerEventId,
                )
                if (agentOptions.enableCrashDiagnosticArtifacts && client.isCollectorEnabled("diagnostic_artifact")) {
                    runCatching {
                        CaliperAndroidArtifactCapturer.captureAndEnqueue(
                            activity = topActivityRef?.get(),
                            client = client,
                            triggerEventId = triggerEventId,
                            triggerKind = "anr",
                            scene = currentScene,
                        )
                    }
                }
                client.flushAsync()
            },
        ).also { it.start() }
    }

    private fun wireAutoInstrumentHooks() {
        CaliperAutoInstrumentHooks.traceSink = { name, scene, durMs, failed ->
            client.recordCustomJourney(
                journeyName = name,
                status = if (failed) "failure" else "success",
                durationMs = durMs,
                errorCode = if (failed) "TRACE_EXCEPTION" else null,
                scene = scene.ifEmpty { null },
            )
        }
        CaliperAutoInstrumentHooks.activityStageSink = { activityName, stage, durMs ->
            client.recordCustomJourney(
                journeyName = "page_load_$activityName",
                status = "success",
                durationMs = durMs,
                stages = listOf(stage to durMs),
                scene = activityName,
            )
        }
        CaliperAutoInstrumentHooks.okHttpBuilderHook = { builder ->
            // Attach W3C traceparent interceptor + OkHttp EventListener safely when OkHttp is on classpath.
            runCatching {
                Class.forName("okhttp3.OkHttpClient")
                CaliperOkHttpNetworkBridge.installOnBuilder(
                    builderObj = builder,
                    client = client,
                    tracePropagationTargets = client.getConfig().tracePropagationTargets,
                )
            }
        }
    }

    private fun esc(s: String): String =
        s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ")
}
