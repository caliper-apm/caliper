package io.caliper.apm.android

import android.os.Looper
import android.os.SystemClock
import android.util.Printer
import io.caliper.apm.BreadcrumbRingBuffer
import io.caliper.apm.CaliperClient
import io.caliper.apm.LooperDispatchTracker

/**
 * Public-API Android Main-Thread Looper Message-Dispatch Monitor (zero reflection, zero hidden APIs).
 * Tracks slow UI message dispatches and maintains a bounded MessageQueue history ring for ANR attribution.
 */
class CaliperLooperMonitor(
    private val client: CaliperClient,
    slowThresholdMs: Long = 700L,
    maxHistory: Int = 20,
    private val measureCpu: Boolean = false,
) {
    @Volatile internal var sampler: ShortStallSampler? = null
    private var cpuStartNs = -1L
    val tracker = LooperDispatchTracker(slowThresholdMs, maxHistory)

    private val printer = Printer { line ->
        if (line != null) runCatching {
            val observer = sampler
            if ((measureCpu || observer != null) && line.startsWith(">>>>> Dispatching to ")) {
                if (measureCpu) cpuStartNs = android.os.Debug.threadCpuTimeNanos()
                observer?.arm()
            }
            val nowMono = SystemClock.elapsedRealtime()
            val dispatch = tracker.recordPrinterLine(line, nowMono, 8) ?: return@runCatching
            val cpuMs = if (measureCpu && cpuStartNs >= 0L) {
                ((android.os.Debug.threadCpuTimeNanos() - cpuStartNs) / 1_000_000L)
                    .takeIf { it in 0..dispatch.durationMs }
            } else null
            val scene = client.currentSceneName()
            val session = client.currentSessionId()
            val nowWall = System.currentTimeMillis()
            client.dispatchDiagnostic {
                if (client.currentSessionId() != session) return@dispatchDiagnostic
                val history = dispatch.history()
                val slow = history.lastOrNull() ?: dispatch.message()
                val extraCrumbs = history.map { rec ->
                    val wallTs = (nowWall - (nowMono - rec.endedAtMs).coerceAtLeast(0L)).coerceAtLeast(1L)
                    BreadcrumbRingBuffer.Crumb(
                        timestampMs = wallTs,
                        category = "looper_history",
                        message = "${rec.target} (${rec.callback}:${rec.what}) ${rec.durationMs}ms",
                    )
                }
                val timing = if (cpuMs == null) emptyList() else listOf(
                    BreadcrumbRingBuffer.Crumb(nowWall, "main_thread",
                        "wall_ms=${slow.durationMs} cpu_ms=$cpuMs off_cpu_ms=${slow.durationMs - cpuMs}"))
                val crumbsJson = client.breadcrumbsJsonForAttachment(extra = extraCrumbs + timing)
                val crumbsPart = if (crumbsJson != null) ""","breadcrumbs":$crumbsJson""" else ""
                val title = "Slow Main-Thread Looper Message (${slow.durationMs}ms): ${slow.target} (${slow.callback}:${slow.what})"
                val fp = "android-looper-slow-${slow.target}-${slow.what}"
                val payload = """{"fingerprint":"${esc(fp)}","title":"${esc(title)}","fatal":false,"exception_type":"LOOPER_SLOW_DISPATCH","thread_name":"main","frames":[{"symbol":"${esc("${slow.target}.${slow.callback}")}","in_app":true}]$crumbsPart}"""
                client.enqueueWithEventId(kind = "anr", payloadJson = payload, scene = scene,
                    occurredAtMs = nowWall, sessionId = session)
            }
        }
    }

    fun start() {
        Looper.getMainLooper().setMessageLogging(printer)
    }

    fun stop() {
        Looper.getMainLooper().setMessageLogging(null)
    }

    private fun esc(s: String): String =
        s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ")
}
