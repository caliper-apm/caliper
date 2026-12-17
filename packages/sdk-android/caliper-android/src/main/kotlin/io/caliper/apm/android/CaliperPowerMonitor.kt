package io.caliper.apm.android

import android.app.Activity
import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.TrafficStats
import android.os.*
import io.caliper.apm.CaliperClient
import io.caliper.apm.PowerReading
import java.io.Closeable
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Opt in at Application.onCreate. Boundary reads run on one worker. No background
 * timer, wake lock, permissions, location request or global API interception.
 */
class CaliperPowerMonitor private constructor(
    private val app: Application, private val client: CaliperClient, private val thread: HandlerThread
) : Application.ActivityLifecycleCallbacks, Closeable {
    private val handler = Handler(thread.looper)
    private val closed = AtomicBoolean(false)
    private var baseline: PowerReading? = null
    private var scene = "unknown"
    private var foreground = false
    private var started = 0
    private var changed = false
    private var observedSource = false
    private val wakes = Usage()
    private val location = Usage()
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context, intent: Intent) { changed = true }
    }
    private val tick = Runnable { runSafe { boundary(scene, foreground) } }

    private class Usage {
        var active = false
        var tracked = false
        var at = 0L
        var accumulated = 0L
        fun update(enabled: Boolean, time: Long) {
            if (active) accumulated += (time - at).coerceAtLeast(0)
            active = enabled
            tracked = true
            at = time
        }
        fun take(now: Long): Long? {
            if (!tracked) return null
            update(active, now)
            return accumulated.also { accumulated = 0 }
        }
    }

    private fun runSafe(action: () -> Unit) {
        if (!closed.get()) runCatching(action).onFailure { close() }
    }
    private fun post(action: () -> Unit) { if (!closed.get()) handler.post { runSafe(action) } }

    /** Pass an aggregate "any active" value for the app's own leases, including initial false. */
    fun setWakeLockActive(active: Boolean) = post { wakes.update(active, SystemClock.elapsedRealtime()) }
    fun setLocationActive(active: Boolean) = post { location.update(active, SystemClock.elapsedRealtime()) }
    fun enterScene(name: String) = post { boundary(name.take(96).ifBlank { "unknown" }, foreground) }
    fun checkpoint() = post { boundary(scene, foreground) }

    private fun read(): PowerReading {
        val snap = CaliperThermalMonitor.captureSnapshot(app)
        val uid = Process.myUid()
        val rx = TrafficStats.getUidRxBytes(uid)
        val tx = TrafficStats.getUidTxBytes(uid)
        val charge = runCatching {
            app.getSystemService(BatteryManager::class.java)?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER)
        }.getOrNull()?.takeIf { it > 0 }?.toLong()
        return PowerReading(SystemClock.elapsedRealtime(), snap.powerSource, snap.thermalLevel,
            snap.batteryLevelPct.takeIf { it >= 0 }, snap.batteryTempCelsius.takeIf { it.isFinite() },
            charge, Process.getElapsedCpuTime(), if (rx >= 0 && tx >= 0) rx + tx else null)
    }

    private fun boundary(next: String, visible: Boolean) {
        handler.removeCallbacks(tick)
        val current = if (client.isCollectorEnabled("power_window")) read() else null
        val now = current?.elapsedMs ?: SystemClock.elapsedRealtime()
        val wakeMs = wakes.take(now)
        val locationMs = location.take(now)
        val prior = baseline
        if (current != null && prior != null) {
            current.encodeSince(prior, if (foreground) "foreground" else "background", changed || !observedSource, wakeMs, locationMs)
                ?.let { client.enqueue("power_window", it, scene = scene) }
        }
        baseline = current
        changed = false
        scene = next
        foreground = visible
        if (visible) handler.postDelayed(tick, if (current == null) 60_000L else 600_000L)
    }

    override fun onActivityStarted(activity: Activity) {
        val name = activity.javaClass.simpleName.take(96)
        if (++started == 1) post { boundary(name, true) }
    }
    override fun onActivityResumed(activity: Activity) {
        val name = activity.javaClass.simpleName.take(96)
        post { if (name != scene) boundary(name, true) }
    }
    override fun onActivityStopped(activity: Activity) {
        started = (started - 1).coerceAtLeast(0)
        if (started == 0) post { boundary(scene, false) }
    }
    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityDestroyed(activity: Activity) {}

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        runCatching { app.unregisterActivityLifecycleCallbacks(this) }
        handler.removeCallbacksAndMessages(null)
        handler.post {
            runCatching { if (observedSource) app.unregisterReceiver(receiver) }
            thread.quitSafely()
        }
    }

    companion object {
        @JvmStatic fun start(app: Application, client: CaliperClient): CaliperPowerMonitor? {
            val worker = runCatching { HandlerThread("CaliperPower").apply { start() } }.getOrNull() ?: return null
            return runCatching {
                val monitor = CaliperPowerMonitor(app, client, worker)
                app.registerActivityLifecycleCallbacks(monitor)
                monitor.post {
                    val filter = IntentFilter(Intent.ACTION_POWER_CONNECTED).apply { addAction(Intent.ACTION_POWER_DISCONNECTED) }
                    monitor.observedSource = runCatching {
                        app.registerReceiver(monitor.receiver, filter, null, monitor.handler)
                    }.isSuccess
                }
                monitor
            }.getOrElse { worker.quitSafely(); null }
        }
    }
}
