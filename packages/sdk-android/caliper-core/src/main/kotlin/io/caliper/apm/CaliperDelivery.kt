package io.caliper.apm

import java.io.File
import java.io.InputStream

/** Local admission for an ordinary event, independent of the eventual HTTP receipt. */
enum class CollectionStatus {
    READY, AWAITING_POLICY, RESTORING_QUOTA, EXPIRED, DISABLED, SAMPLED_OUT, QUOTA_EXHAUSTED, CIRCUIT_OPEN,
}

data class DeliveryStats(
    val accepted: Long = 0, val duplicates: Long = 0, val rejected: Long = 0,
    val dropped: Long = 0, val denied: Long = 0, val invalidReceipts: Long = 0,
    val refreshFailures: Long = 0, val evictedBatches: Long = 0, val expiredLease: Long = 0,
)

internal fun PolicyLease.permits(kind: String): Boolean {
    val collector = when (kind) {
        "fluency_window" -> "fluency"
        "resource_window" -> "resources"
        "network_transport", "network_summary" -> "network"
        "crash", "anr", "abnormal_exit" -> "stability"
        else -> kind
    }
    return collector in enabledCollectors || kind in enabledCollectors
}

// The collector returns exactly three integer counters. Reject nested,
// duplicated, negative and oversized values without a JSON runtime dependency.
internal data class IngestReceipt(val accepted: Int, val duplicates: Int, val rejected: Int) {
    companion object {
        private val field = Regex("""\s*"(accepted|duplicates|rejected)"\s*:\s*([0-9]{1,3})\s*""")
        fun read(input: InputStream, expected: Int?): IngestReceipt? {
            val raw = input.bufferedReader().use { reader ->
                val buf = CharArray(1025)
                var n = 0
                while (n < buf.size) {
                    val count = reader.read(buf, n, buf.size - n)
                    if (count <= 0) break
                    n += count
                }
                if (n == buf.size) return null
                String(buf, 0, n).trim()
            }
            if (!raw.startsWith("{") || !raw.endsWith("}")) return null
            val fields = mutableMapOf<String, Int>()
            for (part in raw.substring(1, raw.length - 1).split(',')) {
                val groups = field.matchEntire(part)?.groupValues ?: return null
                if (fields.put(groups[1], groups[2].toInt()) != null) return null
            }
            val result = IngestReceipt(fields["accepted"] ?: return null,
                fields["duplicates"] ?: return null, fields["rejected"] ?: return null)
            val total = result.accepted + result.duplicates + result.rejected
            return result.takeIf { total in 1..200 && (expected == null || total == expected) }
        }
    }
}

// All I/O runs on the agent's serial worker. A malformed ledger must not
// silently reset an installation's 24-hour budget.
internal class QuotaFile(private val dir: File) {
    private val file = File(dir, "quota-v1")
    fun read(): List<Long> {
        if (!file.exists()) return emptyList()
        check(file.length() <= 2_000_000L)
        return file.readLines().map { it.toLong() }
    }
    fun save(times: List<Long>) {
        dir.mkdirs()
        val tmp = File(dir, "quota-v1.tmp")
        tmp.writeText(times.joinToString("\n"))
        check(tmp.renameTo(file))
    }
}

/** Last bounded snapshot for one run. Never serialize heap values or raw view content. */
internal data class CrashContext(
    val session: String, val version: String, val build: String,
    val policy: String?, val rate: Long?, val crumbs: List<BreadcrumbRingBuffer.Crumb>,
) {
    fun save(dir: File) {
        dir.mkdirs()
        val tmp = File(dir, "context-v1.tmp")
        java.io.DataOutputStream(tmp.outputStream().buffered()).use { out ->
            out.writeUTF(session)
            out.writeUTF(version)
            out.writeUTF(build)
            out.writeUTF(policy.orEmpty())
            out.writeLong(rate ?: 0)
            out.writeInt(crumbs.size)
            for (c in crumbs) {
                out.writeLong(c.timestampMs)
                out.writeUTF(c.category)
                out.writeUTF(c.message)
            }
        }
        check(tmp.renameTo(File(dir, "context-$session")))
        dir.listFiles { f -> f.name.startsWith("context-") && f.name != "context-v1.tmp" }
            ?.sortedByDescending { it.lastModified() }?.drop(4)?.forEach { it.delete() }
    }

    companion object {
        fun load(dir: File?, id: String?): CrashContext? {
            if (dir == null || id == null || !CaliperSessionManager.isValidSessionId(id)) return null
            return runCatching {
                java.io.DataInputStream(File(dir, "context-$id").inputStream().buffered()).use { input ->
                    check(id == input.readUTF())
                    val version = input.readUTF()
                    val build = input.readUTF()
                    val policy = input.readUTF().ifEmpty { null }
                    val rate = input.readLong().takeIf { it > 0 }
                    val size = input.readInt()
                    check(size in 0..16)
                    CrashContext(id, version, build, policy, rate, List(size) {
                        BreadcrumbRingBuffer.normalize(input.readLong(), input.readUTF(), input.readUTF())
                    })
                }
            }.getOrNull()
        }
    }
}

/** One terminal business operation, inclusive of retries. Do not add individual HTTP attempts. */
enum class CallFailure { HTTP, BUSINESS, PARSE, NETWORK, TIMEOUT }
data class LogicalCall(val durationMs: Double, val failure: CallFailure? = null)

fun CaliperClient.recordLogicalCalls(
    calls: List<LogicalCall>, windowDurationMs: Long, scene: String? = null,
): Boolean {
    if (windowDurationMs !in 1L..300_000L || calls.size !in 1..100_000) return false
    val buckets = IntArray(CaliperContract.DURATION_BOUNDS_MS.size + 1)
    val failures = IntArray(CallFailure.values().size)
    var sum = 0.0
    for (call in calls) {
        if (call.durationMs !in 0.0..600_000.0) return false
        buckets[CaliperContract.durationBucketIndex(call.durationMs)]++
        call.failure?.let { failures[it.ordinal]++ }
        sum += call.durationMs
    }
    val counts = CallFailure.values().joinToString(",") { """"${it.name.lowercase()}":${failures[it.ordinal]}""" }
    val json = """{"window_duration_ms":$windowDurationMs,"call_count":${calls.size},"failure_counts":{$counts},"duration_buckets":[${buckets.joinToString(",")}],"duration_sum_ms":$sum}"""
    return enqueue("network_summary", json, scene)
}
