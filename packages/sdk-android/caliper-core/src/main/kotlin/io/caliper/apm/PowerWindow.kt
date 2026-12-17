package io.caliper.apm

/** A monotonic boundary. Battery and charge counters belong to the whole device. */
data class PowerReading(
    val elapsedMs: Long, val source: String, val thermal: String,
    val level: Int? = null, val temperature: Double? = null, val chargeUah: Long? = null,
    val cpuMs: Long? = null, val uidBytes: Long? = null
) {
    /** Only compare within the same foreground/background interval and business scene. */
    fun encodeSince(
        start: PowerReading?, state: String, sourceChanged: Boolean = false,
        wakeLockMs: Long? = null, locationMs: Long? = null,
    ): String? {
        val ms = start?.let { elapsedMs - it.elapsedMs } ?: 0L
        if (state !in states || (start != null && ms !in 1L..86_400_000L)) return null
        val power = when {
            sourceChanged || (start != null && source != start.source) -> "mixed"
            source == "battery" || source == "external" -> source
            else -> "unknown"
        }
        val heat = thermal.takeIf { it in heatLevels } ?: "unknown"
        val fields = mutableListOf("\"state\":\"$state\"", "\"window_ms\":$ms", "\"power_source\":\"$power\"", "\"thermal_state\":\"$heat\"")
        fun put(key: String, value: Number) { fields.add("\"$key\":$value") }
        if (level != null && level in 0..100) {
            put("battery_pct", level)
            start?.level?.takeIf { it in 0..100 }?.let { put("start_battery_pct", it) }
        }
        temperature?.takeIf { it in -50.0..120.0 }?.let { put("battery_temp_c", it) }
        if (start != null) {
            if (power == "battery" && chargeUah != null && chargeUah > 0 && start.chargeUah != null) {
                (start.chargeUah - chargeUah).takeIf { it in 0..100_000_000 }?.let { put("charge_used_uah", it) }
            }
            if (cpuMs != null && start.cpuMs != null)
                (cpuMs - start.cpuMs).takeIf { it in 0..64*ms }?.let { put("cpu_time_ms", it) }
            if (uidBytes != null && start.uidBytes != null)
                (uidBytes - start.uidBytes).takeIf { it in 0..(1L shl 50) }?.let { put("network_bytes", it) }
            wakeLockMs?.takeIf { it in 0..ms }?.let { put("wake_lock_ms", it) }
            locationMs?.takeIf { it in 0..ms }?.let { put("location_ms", it) }
        }
        if (heat == "unknown" && fields.size == 4) return null
        return fields.joinToString(",", "{", "}")
    }

    companion object {
        private val states = setOf("foreground", "background", "unknown")
        private val heatLevels = setOf("nominal", "light", "moderate", "severe", "critical", "emergency")
    }
}
