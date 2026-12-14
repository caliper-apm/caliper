package io.caliper.apm.android

import io.caliper.apm.CaliperConfig
import io.caliper.apm.PolicyLease
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URI
import java.net.URLEncoder

internal fun fetchPolicy(config: CaliperConfig): PolicyLease {
    val r = config.resource
    fun encode(v: String) = URLEncoder.encode(v, "UTF-8")
    val query = "app_id=${encode(r.appId)}&platform=${encode(r.platform)}&env=${encode(r.env)}"
    val url = URI.create("${config.endpointUrl.trimEnd('/')}/v1/policy?$query").toURL()
    val conn = url.openConnection() as HttpURLConnection
    try {
        conn.connectTimeout = 5_000
        conn.readTimeout = 5_000
        conn.useCaches = false
        conn.instanceFollowRedirects = false
        config.apiKey?.let { conn.setRequestProperty("X-Caliper-Key", it) }
        check(conn.responseCode == 200)
        val raw = conn.inputStream.bufferedReader().use { reader ->
            val buf = CharArray(16_385)
            var n = 0
            while (n < buf.size) {
                val count = reader.read(buf, n, buf.size - n)
                if (count <= 0) break
                n += count
            }
            check(n < buf.size)
            String(buf, 0, n)
        }
        val data = JSONObject(raw)
        require(data.getString("app_id") == r.appId && data.getString("platform") == r.platform &&
            data.getString("env") == r.env)
        val enabled = data.getJSONArray("enabled_collectors")
        return PolicyLease(data.getString("policy_id"), data.getLong("rate_ppm"),
            System.currentTimeMillis(), data.getLong("lease_ttl_ms"), data.getInt("max_events_24h"),
            (0 until enabled.length()).map { enabled.getString(it) }.toSet())
    } finally {
        conn.disconnect()
    }
}
