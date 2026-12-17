package io.caliper.apm.android

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.caliper.apm.CaliperClient
import io.caliper.apm.CaliperJson
import io.caliper.apm.CollectionStatus
import io.caliper.apm.FluencyTimeline
import io.caliper.apm.SlidingQuota
import java.util.concurrent.atomic.AtomicBoolean

/** One shared budget on the frame metrics worker, including failed/raced attempts. */
internal class StallBudget {
    private val quota = SlidingQuota(60_000L, 6)
    private var next = 0L

    fun reserve(now: Long): Boolean {
        if (now < next || !quota.tryConsume(now)) return false
        next = now + 2_000L
        return true
    }
}

/** Coalesces Looper starts into one delayed check. Nothing wakes a sleeping Looper. */
internal class ShortStallSampler(
    private val client: CaliperClient,
    private val monitor: CaliperLooperMonitor,
    private val handler: Handler,
    private val timeline: FluencyTimeline,
    private val budget: StallBudget,
    private val scene: () -> String,
) : Runnable {
    private val queued = AtomicBoolean()
    @Volatile private var stopped = false
    @Volatile private var sampled = false
    private var frames: List<String>? = null
    private var sampleAt = 0L
    private var sampleScene = ""

    // Only arm a reused Runnable on the main thread. No decoding, stack walks or policy I/O.
    fun arm(delay: Long = THRESHOLD_MS) {
        if (!sampled && !stopped && !queued.get() && queued.compareAndSet(false, true)) {
            if (!handler.postDelayed(this, delay)) stopped = true
        }
    }

    override fun run() {
        queued.set(false)
        if (stopped || sampled || monitor.sampler !== this) return
        runCatching { checkDispatch() }.onFailure { stopped = true }
    }

    private fun checkDispatch() {
        val start = monitor.tracker.activeDispatchStartMs()
        if (start < 0) return
        val remaining = THRESHOLD_MS - (SystemClock.elapsedRealtime() - start)
        if (remaining > 0) return arm(remaining)
        val name = scene()
        if (client.collectionStatus("fluency_window") != CollectionStatus.READY) return
        val now = SystemClock.elapsedRealtime()
        timeline.advance(now, name)
        if (stopped || sampled || monitor.tracker.activeDispatchStartMs() != start || !budget.reserve(now)) return
        val stack = Looper.getMainLooper().thread.stackTrace
        // A completed dispatch, scene change or pause invalidates the entire sample.
        if (stack.isEmpty() || stopped || monitor.sampler !== this || scene() != name ||
            monitor.tracker.activeDispatchStartMs() != start) return
        frames = stack.take(32).map { CaliperJson.truncateUtf8(it.toString(), 256) }
        sampleAt = now
        sampleScene = name
        sampled = true
    }

    /** Called only by the owning timeline on the same handler, before changing its window. */
    fun finishWindow(name: String, start: Long, end: Long): List<String>? {
        val result = if (name == sampleScene && sampleAt >= start && sampleAt < end) frames else null
        frames = null
        sampled = false
        return result
    }

    fun stop() {
        stopped = true
        if (monitor.sampler === this) monitor.sampler = null
        handler.removeCallbacks(this)
    }

    private companion object { const val THRESHOLD_MS = 80L }
}
