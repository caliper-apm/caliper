package dev.caliper.first

import android.app.Application
import android.os.Build
import io.caliper.apm.CaliperConfig
import io.caliper.apm.ResourceIdentity
import io.caliper.apm.android.CaliperAndroidAgent
import java.util.UUID

class FirstApp : Application() {
    override fun onCreate() {
        super.onCreate()
        val prefs = getSharedPreferences("caliper-debug", MODE_PRIVATE)
        val installation = prefs.getString("installation", null)
            ?: UUID.randomUUID().toString().replace("-", "").also {
                prefs.edit().putString("installation", it).apply()
            }
        val identity = ResourceIdentity(
            appId = packageName, env = "dev", appVersion = "1.0", buildNumber = "1",
            installHash = installation, deviceModel = Build.MODEL,
            osVersion = "Android " + Build.VERSION.RELEASE,
        )
        CaliperAndroidAgent.install(this, CaliperConfig(
            endpointUrl = "http://127.0.0.1:8088", resource = identity,
        ))
    }
}
