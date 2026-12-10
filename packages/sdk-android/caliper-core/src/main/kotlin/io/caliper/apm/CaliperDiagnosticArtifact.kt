package io.caliper.apm

import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.zip.CRC32
import java.util.zip.Deflater

/**
 * Sanitized, Zero-PII view hierarchy node used to build `caliper.layout_snapshot.v1` JSON
 * and masked wireframe PNG artifacts. Never carries text content, accessibility labels, or pixels.
 */
data class CaliperLayoutNode(
    val className: String,
    val id: String? = null,
    val bounds: IntArray,
    val masked: Boolean = false,
    val children: List<CaliperLayoutNode> = emptyList(),
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is CaliperLayoutNode) return false
        return className == other.className &&
            id == other.id &&
            bounds.contentEquals(other.bounds) &&
            masked == other.masked &&
            children == other.children
    }

    override fun hashCode(): Int {
        var result = className.hashCode()
        result = 31 * result + (id?.hashCode() ?: 0)
        result = 31 * result + bounds.contentHashCode()
        result = 31 * result + masked.hashCode()
        result = 31 * result + children.hashCode()
        return result
    }
}

/**
 * Pure-Kotlin, Zero-PII diagnostic artifact builder for post-crash / post-ANR opt-in capture.
 *
 * Guarantees by construction:
 * - Never reads or serializes raw text (`TextView.text`, `contentDescription`) or framebuffer pixels.
 * - Layout snapshots strictly emit schema `caliper.layout_snapshot.v1` with `masked: true` and
 *   `pii_mode: "zero_text_zero_image"`.
 * - Masked screenshots are compact RFC 2083 wireframe PNGs synthesized strictly from sanitized
 *   [CaliperLayoutNode] bounding boxes with solid opaque mask blocks over sensitive views.
 */
object CaliperDiagnosticArtifactBuilder {
    const val MAX_ARTIFACT_BYTES: Int = 2 * 1024 * 1024
    const val MAX_DEPTH: Int = 12
    const val MAX_NODES: Int = 128
    const val MAX_WIREFRAME_WIDTH: Int = 360
    const val MAX_DIMENSION_PX: Int = 8192
    const val LAYOUT_SNAPSHOT_SCHEMA: String = "caliper.layout_snapshot.v1"
    const val PII_MODE: String = "zero_text_zero_image"

    private const val MAX_ID_CHARS: Int = 64
    private const val MAX_CLASS_CHARS: Int = 128
    private const val MAX_SCREEN_CHARS: Int = 64
    private const val MAX_WIREFRAME_HEIGHT: Int = 960
    private const val MIN_WIREFRAME_DIM: Int = 16

    private val PNG_SIGNATURE: ByteArray = byteArrayOf(
        0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    )

    private val SENSITIVE_EXACT_NAMES: Set<String> = setOf(
        "TextView",
        "EditText",
        "Button",
        "CheckBox",
        "RadioButton",
        "Switch",
        "ImageView",
        "ImageButton",
        "WebView",
        "SurfaceView",
        "TextureView",
    )

    private val SENSITIVE_SUBSTRINGS: Array<String> = arrayOf(
        "Text",
        "Image",
        "WebView",
        "Input",
        "Edit",
        "Button",
        "CheckBox",
        "RadioButton",
        "Switch",
        "SurfaceView",
        "TextureView",
    )

    private val MEDIA_MASK_SUBSTRINGS: Array<String> = arrayOf(
        "Image",
        "WebView",
        "SurfaceView",
        "TextureView",
        "Video",
    )

    private val HEX_CHARS: CharArray = "0123456789abcdef".toCharArray()

    /**
     * Returns `true` if [className] represents a sensitive view type whose content MUST be masked
     * under Zero-PII policy (text, input, button, toggle, image, web, or media surface views).
     */
    fun isSensitiveViewClass(className: String): Boolean {
        val trimmed = className.trim()
        if (trimmed.isEmpty()) return false
        val simple = trimmed.substringAfterLast('.').substringAfterLast('$')
        if (simple in SENSITIVE_EXACT_NAMES) return true
        for (token in SENSITIVE_SUBSTRINGS) {
            if (simple.contains(token)) return true
        }
        return false
    }

    /**
     * Sanitizes a [CaliperLayoutNode] tree in place (producing a fresh immutable copy):
     * - enforces [maxDepth] (default 12) and total [maxNodes] (default 128)
     * - forces `masked = true` on all sensitive view classes
     * - scrubs PII from `id` and `className` via [CaliperDiagnosticRingLog.scrubPii] and caps lengths
     * - normalizes `bounds` to a 4-element `[left, top, right, bottom]` array with `right >= left`, `bottom >= top`
     */
    fun sanitizeTree(
        root: CaliperLayoutNode,
        maxDepth: Int = MAX_DEPTH,
        maxNodes: Int = MAX_NODES,
    ): CaliperLayoutNode {
        val safeMaxDepth = maxDepth.coerceAtLeast(0)
        val safeMaxNodes = maxNodes.coerceAtLeast(1)
        var emittedNodes = 0

        fun walk(node: CaliperLayoutNode, depth: Int): CaliperLayoutNode {
            emittedNodes += 1
            val cleanClass = sanitizeClassName(node.className)
            val cleanId = sanitizeId(node.id)
            val cleanBounds = sanitizeBounds(node.bounds)
            val isMasked = node.masked || isSensitiveViewClass(cleanClass)

            val cleanChildren = if (depth >= safeMaxDepth || emittedNodes >= safeMaxNodes) {
                emptyList()
            } else {
                val out = ArrayList<CaliperLayoutNode>(node.children.size.coerceAtMost(safeMaxNodes - emittedNodes))
                for (child in node.children) {
                    if (emittedNodes >= safeMaxNodes) break
                    out.add(walk(child, depth + 1))
                }
                out
            }

            return CaliperLayoutNode(
                className = cleanClass,
                id = cleanId,
                bounds = cleanBounds,
                masked = isMasked,
                children = cleanChildren,
            )
        }

        return walk(root, 0)
    }

    /**
     * Encodes a sanitized layout tree into UTF-8 JSON conforming strictly to
     * `caliper.layout_snapshot.v1` with `masked: true` and `pii_mode: "zero_text_zero_image"`.
     */
    fun encodeLayoutSnapshotJson(
        screen: String,
        viewportWidth: Int,
        viewportHeight: Int,
        root: CaliperLayoutNode,
    ): ByteArray {
        val sanitizedRoot = sanitizeTree(root)
        val safeScreen = CaliperDiagnosticRingLog.scrubPii(screen.trim())
            .ifEmpty { "unknown" }
            .take(MAX_SCREEN_CHARS)
        val safeW = viewportWidth.coerceIn(0, MAX_DIMENSION_PX)
        val safeH = viewportHeight.coerceIn(0, MAX_DIMENSION_PX)

        val sb = StringBuilder(512)
        sb.append("{\"schema\":")
        sb.append(CaliperJson.quote(LAYOUT_SNAPSHOT_SCHEMA))
        sb.append(",\"masked\":true,\"pii_mode\":")
        sb.append(CaliperJson.quote(PII_MODE))
        sb.append(",\"screen\":")
        sb.append(CaliperJson.quote(safeScreen))
        sb.append(",\"viewport\":{\"width\":")
        sb.append(safeW)
        sb.append(",\"height\":")
        sb.append(safeH)
        sb.append("},\"root\":")
        appendNodeJson(sb, sanitizedRoot)
        sb.append('}')
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    /**
     * Synthesizes a compact, Zero-PII masked wireframe PNG (`image/png`, max width 360px) strictly
     * from sanitized [CaliperLayoutNode] bounds using pure-Kotlin RFC 2083 PNG encoding.
     *
     * Returns `Triple(pngBytes, widthPx, heightPx)`.
     */
    fun renderMaskedWireframePng(
        viewportWidth: Int,
        viewportHeight: Int,
        root: CaliperLayoutNode,
        targetWidth: Int = 240,
    ): Triple<ByteArray, Int, Int> {
        val safeVpW = viewportWidth.coerceAtLeast(1)
        val safeVpH = viewportHeight.coerceAtLeast(1)
        val widthPx = targetWidth.coerceIn(MIN_WIREFRAME_DIM, MAX_WIREFRAME_WIDTH)
        val heightPx = ((widthPx.toDouble() * safeVpH.toDouble()) / safeVpW.toDouble())
            .toInt()
            .coerceIn(MIN_WIREFRAME_DIM, MAX_WIREFRAME_HEIGHT)

        val sanitizedRoot = sanitizeTree(root)
        val stride = 1 + widthPx * 3
        val scanlines = ByteArray(heightPx * stride)

        fun setPixel(x: Int, y: Int, r: Int, g: Int, b: Int) {
            if (x < 0 || x >= widthPx || y < 0 || y >= heightPx) return
            val idx = y * stride + 1 + x * 3
            scanlines[idx] = r.toByte()
            scanlines[idx + 1] = g.toByte()
            scanlines[idx + 2] = b.toByte()
        }

        fun fillRect(x0: Int, y0: Int, x1: Int, y1: Int, r: Int, g: Int, b: Int) {
            val cx0 = x0.coerceIn(0, widthPx)
            val cy0 = y0.coerceIn(0, heightPx)
            val cx1 = x1.coerceIn(0, widthPx)
            val cy1 = y1.coerceIn(0, heightPx)
            if (cx1 <= cx0 || cy1 <= cy0) return
            val rb = r.toByte()
            val gb = g.toByte()
            val bb = b.toByte()
            for (y in cy0 until cy1) {
                var idx = y * stride + 1 + cx0 * 3
                for (x in cx0 until cx1) {
                    scanlines[idx] = rb
                    scanlines[idx + 1] = gb
                    scanlines[idx + 2] = bb
                    idx += 3
                }
            }
        }

        fun strokeRect(x0: Int, y0: Int, x1: Int, y1: Int, r: Int, g: Int, b: Int) {
            val cx0 = x0.coerceIn(0, widthPx - 1)
            val cy0 = y0.coerceIn(0, heightPx - 1)
            val cx1 = (x1 - 1).coerceIn(0, widthPx - 1)
            val cy1 = (y1 - 1).coerceIn(0, heightPx - 1)
            if (cx1 < cx0 || cy1 < cy0) return
            for (x in cx0..cx1) {
                setPixel(x, cy0, r, g, b)
                setPixel(x, cy1, r, g, b)
            }
            for (y in cy0..cy1) {
                setPixel(cx0, y, r, g, b)
                setPixel(cx1, y, r, g, b)
            }
        }

        // 1. Neutral dark slate canvas background
        fillRect(0, 0, widthPx, heightPx, 18, 23, 33)

        val scaleX = widthPx.toDouble() / safeVpW.toDouble()
        val scaleY = heightPx.toDouble() / safeVpH.toDouble()

        // 2. Render sanitized view containers & solid opaque mask boxes
        fun drawNode(node: CaliperLayoutNode, depth: Int) {
            val b = node.bounds
            val x0 = (b[0] * scaleX).toInt()
            val y0 = (b[1] * scaleY).toInt()
            val x1 = (b[2] * scaleX).toInt()
            val y1 = (b[3] * scaleY).toInt()
            val w = x1 - x0
            val h = y1 - y0

            if (w >= 1 && h >= 1) {
                if (node.masked) {
                    val isMedia = isMediaSensitiveClass(node.className)
                    if (isMedia) {
                        // Solid opaque steel-blue mask block for image/media/web surfaces
                        fillRect(x0, y0, x1, y1, 58, 72, 102)
                        if (w >= 4 && h >= 4) {
                            strokeRect(x0, y0, x1, y1, 90, 110, 148)
                        }
                    } else {
                        // Solid opaque slate-grey mask block for text/input/button views
                        fillRect(x0, y0, x1, y1, 84, 98, 124)
                        if (w >= 4 && h >= 4) {
                            strokeRect(x0, y0, x1, y1, 112, 128, 156)
                        }
                    }
                    // Do not draw unmasked children over a masked parent block.
                    return
                } else {
                    when {
                        depth == 0 -> fillRect(x0, y0, x1, y1, 24, 31, 45)
                        depth == 1 -> fillRect(x0, y0, x1, y1, 30, 39, 56)
                        else -> fillRect(x0, y0, x1, y1, 36, 46, 66)
                    }
                    if (w >= 4 && h >= 4) {
                        strokeRect(x0, y0, x1, y1, 52, 66, 92)
                    }
                }
            }

            for (child in node.children) {
                drawNode(child, depth + 1)
            }
        }

        drawNode(sanitizedRoot, 0)

        // 3. Red fault accent bar at the bottom to clearly indicate post-crash/ANR wireframe capture
        val barMarginX = (widthPx / 18).coerceIn(2, 12)
        val barHeight = (heightPx / 24).coerceIn(4, 14)
        val barBottom = (heightPx - 4).coerceAtLeast(barHeight)
        val barTop = (barBottom - barHeight).coerceAtLeast(0)
        val barRight = (widthPx - barMarginX).coerceAtLeast(barMarginX + 1)
        fillRect(barMarginX, barTop, barRight, barBottom, 245, 63, 63)
        if (barHeight >= 8 && (barRight - barMarginX) >= 16) {
            val innerTop = barTop + (barHeight / 3)
            val innerBottom = (barBottom - (barHeight / 3)).coerceAtLeast(innerTop + 1)
            fillRect(barMarginX + 4, innerTop, barRight - 4, innerBottom, 255, 236, 232)
        }

        val pngBytes = encodeRgbPng(widthPx, heightPx, scanlines)
        return Triple(pngBytes, widthPx, heightPx)
    }

    /** Computes lowercase 64-char hex SHA-256 digest of [bytes]. */
    fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val out = CharArray(digest.size * 2)
        for (i in digest.indices) {
            val v = digest[i].toInt() and 0xFF
            out[i * 2] = HEX_CHARS[v ushr 4]
            out[i * 2 + 1] = HEX_CHARS[v and 0x0F]
        }
        return String(out)
    }

    /**
     * Builds the `diagnostic_artifact` event metadata payload JSON matching `events.schema.json`.
     * Always sets `"masked":true` to satisfy Zero-PII policy enforcement.
     */
    fun buildMetadataPayloadJson(
        artifactType: String,
        triggerEventId: String,
        triggerKind: String,
        contentType: String,
        sizeBytes: Long,
        sha256: String,
        widthPx: Int? = null,
        heightPx: Int? = null,
    ): String {
        val sb = StringBuilder(224)
        sb.append("{\"artifact_type\":")
        sb.append(CaliperJson.quote(artifactType))
        sb.append(",\"trigger_event_id\":")
        sb.append(CaliperJson.quote(triggerEventId))
        sb.append(",\"trigger_kind\":")
        sb.append(CaliperJson.quote(triggerKind))
        sb.append(",\"content_type\":")
        sb.append(CaliperJson.quote(contentType))
        sb.append(",\"size_bytes\":")
        sb.append(sizeBytes)
        sb.append(",\"sha256\":")
        sb.append(CaliperJson.quote(sha256.lowercase()))
        sb.append(",\"masked\":true")
        if (widthPx != null && widthPx in 0..MAX_DIMENSION_PX) {
            sb.append(",\"width_px\":")
            sb.append(widthPx)
        }
        if (heightPx != null && heightPx in 0..MAX_DIMENSION_PX) {
            sb.append(",\"height_px\":")
            sb.append(heightPx)
        }
        sb.append('}')
        return sb.toString()
    }

    private fun isMediaSensitiveClass(className: String): Boolean {
        val simple = className.substringAfterLast('.').substringAfterLast('$')
        for (token in MEDIA_MASK_SUBSTRINGS) {
            if (simple.contains(token)) return true
        }
        return false
    }

    private fun sanitizeClassName(className: String): String {
        val trimmed = className.trim()
        if (trimmed.isEmpty()) return "View"
        return CaliperDiagnosticRingLog.scrubPii(trimmed)
            .take(MAX_CLASS_CHARS)
            .ifEmpty { "View" }
    }

    private fun sanitizeId(id: String?): String? {
        if (id.isNullOrBlank()) return null
        return CaliperDiagnosticRingLog.scrubPii(id.trim())
            .take(MAX_ID_CHARS)
            .ifEmpty { null }
    }

    private fun sanitizeBounds(bounds: IntArray): IntArray {
        val l = if (bounds.isNotEmpty()) bounds[0].coerceIn(-32768, 32768) else 0
        val t = if (bounds.size > 1) bounds[1].coerceIn(-32768, 32768) else 0
        val rawR = if (bounds.size > 2) bounds[2].coerceIn(-32768, 32768) else l
        val rawB = if (bounds.size > 3) bounds[3].coerceIn(-32768, 32768) else t
        val r = if (rawR < l) l else rawR
        val b = if (rawB < t) t else rawB
        return intArrayOf(l, t, r, b)
    }

    private fun appendNodeJson(sb: StringBuilder, node: CaliperLayoutNode) {
        sb.append("{\"class\":")
        sb.append(CaliperJson.quote(node.className))
        node.id?.let {
            sb.append(",\"id\":")
            sb.append(CaliperJson.quote(it))
        }
        sb.append(",\"bounds\":[")
        sb.append(node.bounds[0]).append(',')
        sb.append(node.bounds[1]).append(',')
        sb.append(node.bounds[2]).append(',')
        sb.append(node.bounds[3])
        sb.append("],\"masked\":")
        sb.append(node.masked)
        sb.append(",\"children\":[")
        for (i in node.children.indices) {
            if (i > 0) sb.append(',')
            appendNodeJson(sb, node.children[i])
        }
        sb.append("]}")
    }

    private fun encodeRgbPng(width: Int, height: Int, scanlines: ByteArray): ByteArray {
        val png = ByteArrayOutputStream(1024)
        png.write(PNG_SIGNATURE)

        // IHDR: 13 bytes (width, height, bitDepth=8, colorType=2 RGB, compression=0, filter=0, interlace=0)
        val ihdr = ByteArrayOutputStream(13)
        writeIntBE(ihdr, width)
        writeIntBE(ihdr, height)
        ihdr.write(8)
        ihdr.write(2)
        ihdr.write(0)
        ihdr.write(0)
        ihdr.write(0)
        writeChunk(png, "IHDR", ihdr.toByteArray())

        // IDAT: zlib-compressed scanlines (RFC 1950 via default Deflater)
        val deflater = Deflater(Deflater.DEFAULT_COMPRESSION)
        val idat = ByteArrayOutputStream(scanlines.size / 4 + 64)
        try {
            deflater.setInput(scanlines)
            deflater.finish()
            val buf = ByteArray(4096)
            while (!deflater.finished()) {
                val n = deflater.deflate(buf)
                if (n > 0) {
                    idat.write(buf, 0, n)
                } else if (deflater.needsInput()) {
                    break
                }
            }
        } finally {
            deflater.end()
        }
        writeChunk(png, "IDAT", idat.toByteArray())

        // IEND: 0-byte terminator chunk
        writeChunk(png, "IEND", ByteArray(0))
        return png.toByteArray()
    }

    private fun writeChunk(out: ByteArrayOutputStream, type: String, data: ByteArray) {
        val typeBytes = type.toByteArray(Charsets.US_ASCII)
        writeIntBE(out, data.size)
        out.write(typeBytes)
        if (data.isNotEmpty()) {
            out.write(data)
        }
        val crc = CRC32()
        crc.update(typeBytes)
        if (data.isNotEmpty()) {
            crc.update(data)
        }
        writeIntBE(out, crc.value.toInt())
    }

    private fun writeIntBE(out: ByteArrayOutputStream, value: Int) {
        out.write((value ushr 24) and 0xFF)
        out.write((value ushr 16) and 0xFF)
        out.write((value ushr 8) and 0xFF)
        out.write(value and 0xFF)
    }
}

/**
 * Bounded disk spool persisting pending diagnostic artifact binaries as `<eventId>.bin` +
 * `<eventId>.meta` (UTF-8 content type). Enforces safe filename validation (anti-path-traversal),
 * 2 MiB per-artifact cap, and oldest-first eviction up to [maxFiles].
 */
class CaliperArtifactSpool(
    private val dir: File,
    private val maxFiles: Int = 8,
) {
    data class PendingArtifact(
        val eventId: String,
        val contentType: String,
        val bytes: ByteArray,
    ) {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is PendingArtifact) return false
            return eventId == other.eventId &&
                contentType == other.contentType &&
                bytes.contentEquals(other.bytes)
        }

        override fun hashCode(): Int {
            var result = eventId.hashCode()
            result = 31 * result + contentType.hashCode()
            result = 31 * result + bytes.contentHashCode()
            return result
        }
    }

    private val lock = Any()
    private val cap = maxFiles.coerceIn(1, 32)

    init {
        if (!dir.exists()) dir.mkdirs()
    }

    fun put(eventId: String, contentType: String, bytes: ByteArray): Boolean = synchronized(lock) {
        if (!isSafeEventId(eventId)) return false
        val cleanType = contentType.trim()
        if (cleanType.isEmpty() || cleanType.length > 64) return false
        if (bytes.isEmpty() || bytes.size > CaliperDiagnosticArtifactBuilder.MAX_ARTIFACT_BYTES) return false

        return runCatching {
            if (!dir.exists()) dir.mkdirs()
            val metaTmp = File(dir, "$eventId.meta.tmp")
            val metaFile = File(dir, "$eventId.meta")
            val binTmp = File(dir, "$eventId.bin.tmp")
            val binFile = File(dir, "$eventId.bin")

            metaTmp.writeText(cleanType, Charsets.UTF_8)
            if (metaFile.exists()) metaFile.delete()
            if (!metaTmp.renameTo(metaFile)) {
                metaTmp.delete()
                return false
            }

            binTmp.writeBytes(bytes)
            if (binFile.exists()) binFile.delete()
            if (!binTmp.renameTo(binFile)) {
                binTmp.delete()
                metaFile.delete()
                return false
            }

            evictLocked()
            true
        }.getOrDefault(false)
    }

    fun get(eventId: String): PendingArtifact? = synchronized(lock) {
        if (!isSafeEventId(eventId)) return null
        val binFile = File(dir, "$eventId.bin")
        val metaFile = File(dir, "$eventId.meta")
        if (!binFile.isFile || !metaFile.isFile) return null
        val size = binFile.length()
        if (size <= 0L || size > CaliperDiagnosticArtifactBuilder.MAX_ARTIFACT_BYTES.toLong()) {
            removeLocked(eventId)
            return null
        }
        return runCatching {
            val contentType = metaFile.readText(Charsets.UTF_8).trim()
            if (contentType.isEmpty()) {
                removeLocked(eventId)
                return null
            }
            val bytes = binFile.readBytes()
            if (bytes.isEmpty() || bytes.size > CaliperDiagnosticArtifactBuilder.MAX_ARTIFACT_BYTES) {
                removeLocked(eventId)
                return null
            }
            PendingArtifact(eventId = eventId, contentType = contentType, bytes = bytes)
        }.getOrNull()
    }

    fun listPending(): List<PendingArtifact> = synchronized(lock) {
        val bins = listBinFilesLocked()
        val result = ArrayList<PendingArtifact>(bins.size)
        for (binFile in bins) {
            val eventId = binFile.name.removeSuffix(".bin")
            if (!isSafeEventId(eventId)) {
                runCatching { binFile.delete() }
                continue
            }
            val metaFile = File(dir, "$eventId.meta")
            val size = binFile.length()
            if (!metaFile.isFile || size <= 0L || size > CaliperDiagnosticArtifactBuilder.MAX_ARTIFACT_BYTES.toLong()) {
                removeLocked(eventId)
                continue
            }
            val loaded = runCatching {
                val contentType = metaFile.readText(Charsets.UTF_8).trim()
                if (contentType.isEmpty()) null else PendingArtifact(eventId, contentType, binFile.readBytes())
            }.getOrNull()
            if (loaded != null && loaded.bytes.isNotEmpty() && loaded.bytes.size <= CaliperDiagnosticArtifactBuilder.MAX_ARTIFACT_BYTES) {
                result.add(loaded)
            } else {
                removeLocked(eventId)
            }
        }
        cleanupOrphanFilesLocked()
        result
    }

    fun remove(eventId: String): Boolean = synchronized(lock) {
        if (!isSafeEventId(eventId)) return false
        removeLocked(eventId)
    }

    fun count(): Int = synchronized(lock) { listBinFilesLocked().size }

    private fun removeLocked(eventId: String): Boolean {
        val binDeleted = File(dir, "$eventId.bin").delete()
        val metaDeleted = File(dir, "$eventId.meta").delete()
        File(dir, "$eventId.bin.tmp").delete()
        File(dir, "$eventId.meta.tmp").delete()
        return binDeleted || metaDeleted
    }

    private fun listBinFilesLocked(): List<File> =
        dir.listFiles { f -> f.isFile && f.name.endsWith(".bin") }
            ?.sortedWith(compareBy<File>({ it.lastModified() }, { it.name }))
            ?: emptyList()

    private fun evictLocked() {
        val files = listBinFilesLocked().toMutableList()
        while (files.size > cap) {
            val oldest = files.removeAt(0)
            val id = oldest.name.removeSuffix(".bin")
            if (isSafeEventId(id)) {
                removeLocked(id)
            } else {
                oldest.delete()
            }
        }
        cleanupOrphanFilesLocked()
    }

    private fun cleanupOrphanFilesLocked() {
        val validIds = listBinFilesLocked()
            .map { it.name.removeSuffix(".bin") }
            .toHashSet()
        dir.listFiles()?.forEach { f ->
            if (!f.isFile) return@forEach
            val name = f.name
            when {
                name.endsWith(".meta") -> {
                    val id = name.removeSuffix(".meta")
                    if (id !in validIds) runCatching { f.delete() }
                }
                name.endsWith(".tmp") -> runCatching { f.delete() }
            }
        }
    }

    companion object {
        fun isSafeEventId(eventId: String): Boolean {
            if (eventId.length !in 8..64) return false
            for (ch in eventId) {
                val ok = (ch in 'a'..'z') ||
                    (ch in 'A'..'Z') ||
                    (ch in '0'..'9') ||
                    ch == '-' ||
                    ch == '_'
                if (!ok) return false
            }
            return true
        }
    }
}
