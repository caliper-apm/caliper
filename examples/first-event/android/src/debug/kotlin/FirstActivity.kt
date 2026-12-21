package dev.caliper.first

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import io.caliper.apm.android.CaliperAndroidAgent

/** Debug only. A rendered screen, a policy and an ingest receipt are separate milestones. */
class FirstActivity : Activity() {
    private val client get() = CaliperAndroidAgent.client()
    private lateinit var heading: TextView
    private lateinit var detail: TextView

    private var started = 0L
    private var requested = false
    private val poll = Runnable { checkReceipt() }

    private fun dp(n: Int) = (n * resources.displayMetrics.density).toInt()
    private fun text(label: String, size: Float, color: String, bold: Boolean = false) =
        TextView(this).apply {
            text = label
            textSize = size
            setTextColor(Color.parseColor(color))
            if (bold) typeface = Typeface.DEFAULT_BOLD
            setLineSpacing(0f, 1.12f)
        }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(28), dp(64), dp(28), dp(48))
        }
        val badge = text("CALIPER   /   ANDROID", 14f, "#00685C", true)
        panel.addView(badge)
        heading = text("Waiting for policy", 32f, "#122B43", true).apply {
            setPadding(0, dp(28), 0, dp(12))
            accessibilityLiveRegion = android.view.View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        panel.addView(heading)
        detail = text("Checking the local collector on your computer.", 17f, "#46596A")
        panel.addView(detail)
        val info = text("dev.caliper.first\ndev   ·   127.0.0.1:8088", 15f, "#145950", true).apply {
            setPadding(dp(20), dp(18), dp(20), dp(18))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#E2F3EF"))
                cornerRadius = dp(16).toFloat()
            }
        }
        panel.addView(info, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(44) })
        setContentView(ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(Color.WHITE)
            addView(panel)
        })
        heading.post { CaliperAndroidAgent.markFirstContentFrame() }
    }

    override fun onStart() {
        super.onStart()
        started = SystemClock.elapsedRealtime()
        heading.postDelayed(poll, 350)
    }

    override fun onStop() {
        heading.removeCallbacks(poll)
        super.onStop()
    }

    private fun checkReceipt() {
        val stats = client.deliveryStats()
        when {
            stats.accepted > 0 -> {
                heading.text = "Event received"
                detail.text = "The local collector accepted the upload. Open the Android link in your terminal to check startup data."
                return
            }
            stats.rejected > 0 || stats.invalidReceipts > 0 -> {
                heading.text = "Check the receipt"
                detail.text = "An event was rejected or the response was invalid. Check the local collector logs."
                return
            }
            SystemClock.elapsedRealtime() - started >= 25_000 -> {
                heading.text = "No receipt yet"
                detail.text = "Start ./scripts/first-event.sh and rerun ./scripts/try-android.sh to check the port and policy."
                return
            }
            client.isCollectorEnabled("startup") && !requested -> {
                requested = true
                heading.text = "Sending startup"
                detail.text = "Policy received. Waiting for the collector to accept the event."
                client.flushAsync()
            }
            stats.refreshFailures > 0 -> {
                heading.text = "Collector unreachable"
                detail.text = "Check adb reverse tcp:8088 tcp:8088 and the local server, then restart the app."
            }
        }
        heading.postDelayed(poll, 500)
    }
}
