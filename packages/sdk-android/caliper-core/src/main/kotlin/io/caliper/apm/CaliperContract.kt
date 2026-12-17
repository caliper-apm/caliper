package io.caliper.apm

/**
 * Zero-Lie cross-platform contract primitives (byte-for-byte parity with contract-vectors.json).
 * Pure Kotlin with zero React Native or third-party dependencies.
 */
object CaliperContract {
    const val MAX_SAMPLING_RATE_PPM: Long = 1_000_000L
    const val HISTOGRAM_BUCKET_COUNT: Int = 19

    val DURATION_BOUNDS_MS: DoubleArray = doubleArrayOf(
        16.0, 33.0, 50.0, 100.0, 250.0, 500.0, 750.0, 1000.0, 1500.0, 2000.0,
        3000.0, 5000.0, 8000.0, 10000.0, 15000.0, 30000.0, 60000.0, 120000.0
    )

    val MEMORY_BOUNDS_MIB: DoubleArray = doubleArrayOf(
        64.0, 96.0, 128.0, 160.0, 192.0, 224.0, 256.0, 320.0, 384.0, 448.0,
        512.0, 640.0, 768.0, 896.0, 1024.0, 1536.0, 2048.0, 4096.0
    )

    /** Unsigned 32-bit FNV-1a over ASCII bytes, returned as non-negative Long in [0, 2^32-1]. */
    fun fnv1a32(input: String): Long {
        var hash: UInt = 2166136261u
        for (byte in input.toByteArray(Charsets.UTF_8)) {
            hash = (hash xor byte.toUByte().toUInt()) * 16777619u
        }
        return hash.toLong()
    }

    fun samplingBucketPPM(installSeed: String, policyId: String): Long {
        return fnv1a32("$installSeed|$policyId") % MAX_SAMPLING_RATE_PPM
    }

    fun isAdmitted(installSeed: String, policyId: String, ratePPM: Long): Boolean {
        if (ratePPM <= 0L) return false
        if (ratePPM >= MAX_SAMPLING_RATE_PPM) return true
        return samplingBucketPPM(installSeed, policyId) < ratePPM
    }

    fun durationBucketIndex(ms: Double): Int = bucketIndex(DURATION_BOUNDS_MS, ms)

    fun memoryBucketIndex(mib: Double): Int = bucketIndex(MEMORY_BOUNDS_MIB, mib)

    private fun bucketIndex(bounds: DoubleArray, value: Double): Int {
        if (!value.isFinite() || value < 0.0) return bounds.size
        for (i in bounds.indices) {
            if (value <= bounds[i]) return i
        }
        return bounds.size
    }

    fun validateStartupStages(
        totalMs: Double,
        nativeInitMs: Double? = null,
        runtimeInitMs: Double? = null,
        firstFrameMs: Double? = null
    ): Boolean {
        if (!totalMs.isFinite() || totalMs < 0.0) return false
        var sum = 0.0
        for (stage in listOfNotNull(nativeInitMs, runtimeInitMs, firstFrameMs)) {
            if (!stage.isFinite() || stage < 0.0) return false
            sum += stage
        }
        return sum <= totalMs + 1e-6
    }
}

data class FluencyAssessment(
    val jankRatio: Double?,
    val severity: String
)

/** Accumulates frame intervals in a bounded window; frameCount == 0 MUST yield unknown. */
class FluencyWindowAccumulator {
    var frameCount: Long = 0
        private set
    var jankFrameCount: Long = 0
        private set
    var severeJankFrameCount: Long = 0
        private set
    val frameDurationBuckets: LongArray = LongArray(CaliperContract.HISTOGRAM_BUCKET_COUNT)

    fun recordFrame(durationMs: Double, targetMs: Double) {
        if (!durationMs.isFinite() || durationMs < 0.0 || !targetMs.isFinite() || targetMs <= 0.0) return
        frameCount += 1
        // Most frames already fit the first bucket. Skip the second validation
        // and bounds scan there, keeping the shared contract for all other values.
        val bucket = if (durationMs <= CaliperContract.DURATION_BOUNDS_MS[0]) 0
            else CaliperContract.durationBucketIndex(durationMs)
        frameDurationBuckets[bucket] += 1
        if (durationMs > targetMs * 1.5) {
            jankFrameCount += 1
            if (durationMs > targetMs * 3.0) severeJankFrameCount += 1
        }
    }

    fun classify(): FluencyAssessment = classify(frameCount, jankFrameCount)

    companion object {
        fun classify(frameCount: Long, jankFrameCount: Long): FluencyAssessment {
            if (frameCount <= 0L || jankFrameCount < 0L || jankFrameCount > frameCount) {
                return FluencyAssessment(jankRatio = null, severity = "unknown")
            }
            val ratio = jankFrameCount.toDouble() / frameCount.toDouble()
            val severity = when {
                ratio >= 0.10 -> "critical"
                ratio >= 0.03 -> "degraded"
                else -> "healthy"
            }
            return FluencyAssessment(jankRatio = ratio, severity = severity)
        }
    }
}

/** Rolling 24h (or configurable window) installation event cap. */
class SlidingQuota(
    val windowMs: Long,
    var cap: Int
) {
    private val timestamps = ArrayDeque<Long>()

    internal fun snapshot(): List<Long> = timestamps.toList()
    internal fun restore(saved: List<Long>) {
        timestamps.addAll(saved.sorted())
    }

    internal fun available(timestampMs: Long): Boolean {
        if (cap <= 0 || windowMs <= 0L) return false
        if (timestamps.size < cap) return true
        return timestamps[timestamps.size - cap] <= timestampMs - windowMs
    }

    fun tryConsume(timestampMs: Long): Boolean {
        if (cap <= 0 || windowMs <= 0L) return false
        val cutoff = timestampMs - windowMs
        while (timestamps.isNotEmpty() && timestamps.first() <= cutoff) {
            timestamps.removeFirst()
        }
        if (timestamps.size >= cap) return false
        timestamps.addLast(timestampMs)
        return true
    }
}

/** Fail-closed remote policy lease; expired leases automatically stop collection. */
data class PolicyLease(
    val policyId: String,
    val ratePPM: Long,
    val issuedAtMs: Long,
    val leaseTtlMs: Long,
    val maxEvents24h: Int,
    val enabledCollectors: Set<String>
) {
    internal fun isCurrent(nowMs: Long): Boolean =
        issuedAtMs >= 0 && nowMs >= issuedAtMs && nowMs - issuedAtMs < leaseTtlMs

    fun isActive(nowMs: Long, installSeed: String): Boolean =
        isCurrent(nowMs) && CaliperContract.isAdmitted(installSeed, policyId, ratePPM)
}

/**
 * UTF-8 and Go `encoding/json`-compatible JSON string utilities shared across Caliper SDK modules.
 *
 * Escaping rules mirror `spec/session-context-contract.md`:
 * - `"`, `\`, `\b`, `\f`, `\n`, `\r`, `\t` -> 2 bytes
 * - other control chars `< 0x20`, `<`, `>`, `&`, U+2028, U+2029 -> 6 bytes (`\uXXXX`)
 * - all other valid Unicode code points -> raw UTF-8 byte length (1..4 bytes)
 */
object CaliperJson {
    private val HEX = "0123456789abcdef".toCharArray()

    /** Truncates [input] to at most [maxBytes] UTF-8 bytes without splitting any Unicode code point. */
    fun truncateUtf8(input: String, maxBytes: Int): String {
        if (maxBytes <= 0 || input.isEmpty()) return ""
        var bytes = 0
        var i = 0
        val len = input.length
        while (i < len) {
            val cp = Character.codePointAt(input, i)
            val charCount = Character.charCount(cp)
            val effectiveCp = if (cp in 0xD800..0xDFFF) 0xFFFD else cp
            val cpBytes = utf8ByteLength(effectiveCp)
            if (bytes + cpBytes > maxBytes) {
                break
            }
            bytes += cpBytes
            i += charCount
        }
        return if (i == len) input else input.substring(0, i)
    }

    /** Exact UTF-8 byte length of [input] once escaped for a JSON string literal (excluding outer quotes). */
    fun escapedContentUtf8Bytes(input: String): Int {
        var total = 0
        var i = 0
        val len = input.length
        while (i < len) {
            val cp = Character.codePointAt(input, i)
            val charCount = Character.charCount(cp)
            total += when {
                cp == '"'.code || cp == '\\'.code ||
                    cp == '\b'.code || cp == '\u000C'.code ||
                    cp == '\n'.code || cp == '\r'.code || cp == '\t'.code -> 2
                cp < 0x20 || cp == '<'.code || cp == '>'.code || cp == '&'.code ||
                    cp == 0x2028 || cp == 0x2029 -> 6
                cp in 0xD800..0xDFFF -> 3 // replaced with U+FFFD
                else -> utf8ByteLength(cp)
            }
            i += charCount
        }
        return total
    }

    /** Encodes [input] as a quoted JSON string literal matching [escapedContentUtf8Bytes] byte-for-byte. */
    fun quote(input: String): String {
        val sb = StringBuilder(input.length + 2)
        sb.append('"')
        var i = 0
        val len = input.length
        while (i < len) {
            val cp = Character.codePointAt(input, i)
            val charCount = Character.charCount(cp)
            when {
                cp == '"'.code -> sb.append("\\\"")
                cp == '\\'.code -> sb.append("\\\\")
                cp == '\b'.code -> sb.append("\\b")
                cp == '\u000C'.code -> sb.append("\\f")
                cp == '\n'.code -> sb.append("\\n")
                cp == '\r'.code -> sb.append("\\r")
                cp == '\t'.code -> sb.append("\\t")
                cp < 0x20 || cp == '<'.code || cp == '>'.code || cp == '&'.code ||
                    cp == 0x2028 || cp == 0x2029 -> appendUnicodeEscape(sb, cp)
                cp in 0xD800..0xDFFF -> sb.append('\uFFFD')
                charCount == 2 -> {
                    sb.append(input[i])
                    sb.append(input[i + 1])
                }
                else -> sb.append(cp.toChar())
            }
            i += charCount
        }
        sb.append('"')
        return sb.toString()
    }

    private fun appendUnicodeEscape(sb: StringBuilder, codeUnit: Int) {
        sb.append("\\u")
        sb.append(HEX[(codeUnit ushr 12) and 0xF])
        sb.append(HEX[(codeUnit ushr 8) and 0xF])
        sb.append(HEX[(codeUnit ushr 4) and 0xF])
        sb.append(HEX[codeUnit and 0xF])
    }

    internal fun utf8ByteLength(codePoint: Int): Int = when {
        codePoint <= 0x7F -> 1
        codePoint <= 0x7FF -> 2
        codePoint <= 0xFFFF -> 3
        else -> 4
    }
}

/**
 * Bounded pre-fault breadcrumb ring buffer (v1.12 M2 session context contract).
 *
 * Enforces capacity 200 (drop-oldest), code-point-safe UTF-8 normalization (category <= 32 bytes,
 * empty -> "custom"; message <= 256 bytes), and exact Go `encoding/json` 32 KiB attachment budgeting.
 */
class BreadcrumbRingBuffer(private val capacity: Int = DEFAULT_CAPACITY) {
    data class Crumb(val timestampMs: Long, val category: String, val message: String)

    private val items = ArrayDeque<Crumb>(capacity.coerceAtLeast(1))

    @Synchronized
    fun append(timestampMs: Long, category: String, message: String) {
        val cap = capacity.coerceAtLeast(1)
        val normalized = normalize(timestampMs, category, message)
        while (items.size >= cap) items.removeFirst()
        items.addLast(normalized)
    }

    @Synchronized
    fun snapshot(): List<Crumb> = items.toList()

    @Synchronized
    fun clear() = items.clear()

    /**
     * Selects the most recent crumbs in chronological order whose exact Go `encoding/json`
     * array serialization fits within [maxBytes] (default 32 768).
     */
    @Synchronized
    fun selectForAttachment(maxBytes: Int = MAX_ATTACH_BYTES): List<Crumb> =
        selectForAttachment(items.toList(), maxBytes)

    companion object {
        const val DEFAULT_CAPACITY: Int = 200
        const val MAX_CATEGORY_BYTES: Int = 32
        const val MAX_MESSAGE_BYTES: Int = 256
        const val MAX_ATTACH_BYTES: Int = 32_768
        const val DEFAULT_CATEGORY: String = "custom"

        // Exact UTF-8 bytes of `{"timestamp_ms":,"category":"","message":""}`
        private const val CRUMB_FIXED_JSON_BYTES: Int = 44

        fun normalize(timestampMs: Long, category: String, message: String): Crumb {
            val safeTs = if (timestampMs > 0L) timestampMs else 1L
            val normCategory = CaliperJson.truncateUtf8(category, MAX_CATEGORY_BYTES)
                .ifEmpty { DEFAULT_CATEGORY }
            val normMessage = CaliperJson.truncateUtf8(message, MAX_MESSAGE_BYTES)
            return Crumb(
                timestampMs = safeTs,
                category = normCategory,
                message = normMessage,
            )
        }

        fun estimatedCrumbJsonBytes(crumb: Crumb): Int {
            val tsBytes = crumb.timestampMs.toString().length
            val catBytes = CaliperJson.escapedContentUtf8Bytes(crumb.category)
            val msgBytes = CaliperJson.escapedContentUtf8Bytes(crumb.message)
            return CRUMB_FIXED_JSON_BYTES + tsBytes + catBytes + msgBytes
        }

        fun estimatedJsonArrayBytes(crumbs: List<Crumb>): Int {
            if (crumbs.isEmpty()) return 2
            var total = 2 // '[' and ']'
            for (i in crumbs.indices) {
                if (i > 0) total += 1 // ','
                total += estimatedCrumbJsonBytes(crumbs[i])
            }
            return total
        }

        /**
         * Keeps the most recent crumbs (at most [DEFAULT_CAPACITY]) in chronological order
         * whose exact Go `encoding/json` array serialization is `<= maxBytes`.
         */
        fun selectForAttachment(
            crumbs: List<Crumb>,
            maxBytes: Int = MAX_ATTACH_BYTES,
        ): List<Crumb> {
            if (crumbs.isEmpty() || maxBytes < 2) return emptyList()
            val bounded = if (crumbs.size > DEFAULT_CAPACITY) {
                crumbs.subList(crumbs.size - DEFAULT_CAPACITY, crumbs.size)
            } else {
                crumbs
            }
            val keptReversed = ArrayList<Crumb>(bounded.size)
            var usedBytes = 2 // '[' and ']'
            for (i in bounded.lastIndex downTo 0) {
                val norm = normalize(bounded[i].timestampMs, bounded[i].category, bounded[i].message)
                val itemBytes = estimatedCrumbJsonBytes(norm)
                val added = if (keptReversed.isEmpty()) itemBytes else itemBytes + 1
                if (usedBytes + added > maxBytes) {
                    break
                }
                usedBytes += added
                keptReversed.add(norm)
            }
            keptReversed.reverse()
            return keptReversed
        }

        /** Encodes [crumbs] as a JSON array matching [estimatedJsonArrayBytes] byte-for-byte. */
        fun encodeJsonArray(crumbs: List<Crumb>): String {
            if (crumbs.isEmpty()) return "[]"
            val sb = StringBuilder(estimatedJsonArrayBytes(crumbs))
            sb.append('[')
            for (i in crumbs.indices) {
                if (i > 0) sb.append(',')
                val c = crumbs[i]
                sb.append("{\"timestamp_ms\":")
                sb.append(c.timestampMs)
                sb.append(",\"category\":")
                sb.append(CaliperJson.quote(c.category))
                sb.append(",\"message\":")
                sb.append(CaliperJson.quote(c.message))
                sb.append('}')
            }
            sb.append(']')
            return sb.toString()
        }
    }
}
