package dev.caliper.first

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView
import io.caliper.apm.android.CaliperAndroidAgent

class FirstActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val title = TextView(this).apply {
            gravity = Gravity.CENTER
            text = "Caliper · First screen"
            textSize = 22f
        }
        setContentView(title)
        title.post { CaliperAndroidAgent.markFirstContentFrame() }
    }
}
