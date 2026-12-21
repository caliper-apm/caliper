package dev.caliper.first

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

class FirstActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val title = TextView(this).apply {
            gravity = Gravity.CENTER
            text = "Run the Debug variant to send a local event."
            textSize = 22f
        }
        setContentView(title)
    }
}
