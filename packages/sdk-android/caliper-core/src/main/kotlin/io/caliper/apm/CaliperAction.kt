package io.caliper.apm

import java.util.UUID

private val actionLabel = Regex("[A-Za-z][A-Za-z0-9_.-]{0,47}")

/** A sampled logical attempt. Use stable labels, never URLs or customer identifiers. */
fun CaliperClient.beginAction(
    name: String, scene: String, budgetMs: Int,
    experiment: String? = null, variant: String? = null,
    deviceTier: String? = null, networkQuality: String? = null,
): CaliperAction? = runCatching {
    if (!actionLabel.matches(name) || !actionLabel.matches(scene) || budgetMs !in 1..600000 ||
        (experiment == null) != (variant == null) ||
        (experiment != null && (!actionLabel.matches(experiment) || !actionLabel.matches(variant.orEmpty()))) ||
        deviceTier !in listOf(null, "low", "mid", "high") ||
        networkQuality !in listOf(null, "normal", "weak", "offline")
    ) return null
    val id = UUID.randomUUID().toString().replace("-", "")
    val fields = buildString {
        append(""""journey_name":"$name","attempt_id":"$id","budget_ms":$budgetMs""")
        if (experiment != null) append(""","experiment":"$experiment","variant":"$variant"""")
        if (deviceTier != null) append(""","device_tier":"$deviceTier"""")
        if (networkQuality != null) append(""","network_quality":"$networkQuality"""")
    }
    val action = CaliperAction(this, scene, fields)
    if (enqueue("custom_scene", """{$fields,"status":"started"}""", scene)) action else null
}.getOrNull()

/** Small, bounded in-memory recorder. Both envelopes use the existing lease, quota and spool. */
class CaliperAction internal constructor(
    private val client: CaliperClient, private val scene: String, private val fields: String,
) {
    private val began = System.nanoTime()
    private var last = 0L
    private var feedback: Long? = null
    private val stages = mutableListOf<String>()
    private val transfers = mutableListOf<String>()
    private var finished = false
    private fun elapsed() = (System.nanoTime() - began) / 1_000_000

    @Synchronized fun firstFeedback() {
        if (!finished && feedback == null) feedback = elapsed()
    }

    /** Duration since the previous checkpoint, or the initial tap. */
    @Synchronized fun checkpoint(name: String): Boolean {
        if (finished || stages.size >= 16 || !actionLabel.matches(name)) return false
        val now = elapsed()
        stages += """{"name":"$name","duration_ms":${now - last}}"""
        last = now
        return true
    }

    /** Record once per physical response after its disposition is known. Missing bytes stay missing. */
    @Synchronized fun transfer(
        resource: String, wireBytes: Long?, disposition: String, retry: Boolean = false, cacheHit: Boolean? = null,
    ): Boolean {
        if (finished || transfers.size >= 16 || !actionLabel.matches(resource) ||
            (wireBytes != null && wireBytes !in 0..(1L shl 40)) || (cacheHit == true && wireBytes != 0L) ||
            disposition !in listOf("used", "unused_prefetch", "duplicate", "after_exit", "failed_retry", "unknown")
        ) return false
        transfers += buildString {
            append("""{"resource":"$resource","disposition":"$disposition","retry":$retry""")
            if (wireBytes != null) append(""","wire_bytes":$wireBytes""")
            if (cacheHit != null) append(""","cache_hit":$cacheHit""")
            append('}')
        }
        return true
    }

    @Synchronized fun finish(status: String, errorCode: String? = null): Boolean {
        if (finished || status !in listOf("success", "failure", "timeout", "cancelled") ||
            (errorCode != null && !actionLabel.matches(errorCode))) return false
        finished = true
        val ms = elapsed()
        if (ms !in 0..600000) return false
        return runCatching {
            val body = buildString {
                append("""{$fields,"status":"$status","duration_ms":$ms""")
                feedback?.let { append(""","feedback_ms":$it""") }
                if (errorCode != null) append(""","error_code":"$errorCode"""")
                append(""","stages":[${stages.joinToString(",")}],"transfers":[${transfers.joinToString(",")}]}""")
            }
            client.enqueue("custom_scene", body, scene)
        }.getOrDefault(false)
    }
}
