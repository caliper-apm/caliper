package io.caliper.apm.android

import io.caliper.apm.CaliperAction
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Associate a fresh tag with one OkHttp request. Complete it after the body
 * closes, when the app can distinguish unused prefetch from a displayed image.
 * Never reads the body or sends the URL. A missing network callback is unknown.
 */
class CaliperDownload(private val resource: String) {
    private val submitted = AtomicBoolean()
    @Volatile private var received: Long? = null

    internal fun onNetworkBody(bytes: Long) {
        if (bytes >= 0) received = (received ?: 0) + bytes
    }

    fun record(action: CaliperAction, disposition: String, retry: Boolean = false, localCacheHit: Boolean? = null): Boolean {
        if (!submitted.compareAndSet(false, true)) return false
        return action.transfer(resource, if (localCacheHit == true) 0L else received, disposition, retry, localCacheHit)
    }
}
