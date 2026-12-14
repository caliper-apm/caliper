package io.caliper.apm

import com.sun.net.httpserver.HttpServer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.net.InetSocketAddress
import java.nio.ByteBuffer
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.CRC32
import java.util.zip.GZIPInputStream
import javax.imageio.ImageIO

class DiagnosticArtifactTest {

    private fun testConfig(
        endpointUrl: String = "http://127.0.0.1:1",
        apiKey: String? = null,
        spoolDir: java.io.File? = null,
    ): CaliperConfig = CaliperConfig(
        endpointUrl = endpointUrl,
        apiKey = apiKey,
        resource = ResourceIdentity(
            appId = "dev.caliper.demo",
            platform = "android",
            env = "prod",
            appVersion = "1.12.0",
            buildNumber = "112",
            installHash = "0123456789abcdef",
            osVersion = "15",
            deviceModel = "Pixel 9",
        ),
        installSeed = "seed-artifact-test",
        spoolDir = spoolDir,
    )

    private fun leaseWithCollectors(collectors: Set<String>): PolicyLease = PolicyLease(
        policyId = "pol-m4b-test",
        ratePPM = 1_000_000L,
        issuedAtMs = System.currentTimeMillis() - 1_000L,
        leaseTtlMs = 3_600_000L,
        maxEvents24h = 500,
        enabledCollectors = collectors,
    )

    private fun sampleLayoutTree(): CaliperLayoutNode = CaliperLayoutNode(
        className = "android.widget.FrameLayout",
        id = "root_container",
        bounds = intArrayOf(0, 0, 1080, 2400),
        masked = false,
        children = listOf(
            CaliperLayoutNode(
                className = "android.widget.TextView",
                id = "top_nav_title",
                bounds = intArrayOf(48, 88, 420, 148),
            ),
            CaliperLayoutNode(
                className = "androidx.recyclerview.widget.RecyclerView",
                id = "home_feed_list",
                bounds = intArrayOf(0, 180, 1080, 2200),
                children = listOf(
                    CaliperLayoutNode(
                        className = "android.widget.ImageView",
                        id = "hero_media_tile_0",
                        bounds = intArrayOf(32, 200, 1048, 840),
                    ),
                    CaliperLayoutNode(
                        className = "android.widget.EditText",
                        id = "search_input_alice@example.com",
                        bounds = intArrayOf(32, 864, 880, 960),
                    ),
                    CaliperLayoutNode(
                        className = "android.webkit.WebView",
                        id = "promo_banner_Bearer secretToken999",
                        bounds = intArrayOf(32, 1000, 1048, 1600),
                    ),
                ),
            ),
        ),
    )

    private fun treeDepth(node: CaliperLayoutNode): Int =
        if (node.children.isEmpty()) 0 else 1 + node.children.maxOf { treeDepth(it) }

    private fun countNodes(node: CaliperLayoutNode): Int =
        1 + node.children.sumOf { countNodes(it) }

    private fun gunzip(bytes: ByteArray): ByteArray =
        GZIPInputStream(ByteArrayInputStream(bytes)).use { it.readBytes() }

    @Test
    fun defaultOffPolicyGatingRejectsUnlessDiagnosticArtifactCollectorIsEnabled() {
        val client = CaliperClient(testConfig())
        val triggerId = UUID.randomUUID().toString()
        val sampleJson = CaliperDiagnosticArtifactBuilder.encodeLayoutSnapshotJson(
            screen = "HomeFeed",
            viewportWidth = 1080,
            viewportHeight = 2400,
            root = sampleLayoutTree(),
        )

        // 1. No lease applied -> strictly OFF.
        assertFalse(client.isCollectorEnabled("diagnostic_artifact"))
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "layout_snapshot",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "application/json",
                bytes = sampleJson,
            )
        )
        assertEquals(0, client.pendingCount())
        assertEquals(0, client.pendingArtifactCount())

        // 2. Lease with default collectors (omitting diagnostic_artifact) -> still OFF.
        client.applyLease(leaseWithCollectors(setOf("crash", "anr", "fluency_window")))
        assertTrue(client.isCollectorEnabled("crash"))
        assertFalse(client.isCollectorEnabled("diagnostic_artifact"))
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "layout_snapshot",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "application/json",
                bytes = sampleJson,
            )
        )
        assertEquals(0, client.pendingCount())
        assertEquals(0, client.pendingArtifactCount())

        // 3. Lease explicitly enables diagnostic_artifact -> accepted.
        client.applyLease(leaseWithCollectors(setOf("crash", "anr", "diagnostic_artifact")))
        assertTrue(client.isCollectorEnabled("diagnostic_artifact"))
        val artifactId = client.recordMaskedArtifact(
            artifactType = "layout_snapshot",
            triggerEventId = triggerId,
            triggerKind = "crash",
            contentType = "application/json",
            bytes = sampleJson,
            widthPx = 1080,
            heightPx = 2400,
            scene = "HomeFeed",
        )
        assertNotNull(artifactId)
        assertEquals(1, client.pendingCount())
        assertEquals(1, client.pendingArtifactCount())

        client.shutdown()
    }

    @Test
    @Suppress("UNCHECKED_CAST")
    fun layoutSnapshotSchemaSensitiveMaskingDepthAndNodePruningAndPiiScrubbing() {
        // Verify sensitive class detection
        val sensitiveClasses = listOf(
            "android.widget.TextView",
            "android.widget.EditText",
            "android.widget.Button",
            "android.widget.CheckBox",
            "android.widget.RadioButton",
            "android.widget.Switch",
            "android.widget.ImageView",
            "android.widget.ImageButton",
            "android.webkit.WebView",
            "android.view.SurfaceView",
            "android.view.TextureView",
            "com.example.CustomTextLabel",
            "com.example.AvatarImageCircle",
            "com.example.PinInputBox",
            "com.example.ProfileEditField",
        )
        for (cls in sensitiveClasses) {
            assertTrue("Expected sensitive class: $cls", CaliperDiagnosticArtifactBuilder.isSensitiveViewClass(cls))
        }
        val nonSensitiveContainers = listOf(
            "android.widget.FrameLayout",
            "android.widget.LinearLayout",
            "androidx.recyclerview.widget.RecyclerView",
            "androidx.constraintlayout.widget.ConstraintLayout",
        )
        for (cls in nonSensitiveContainers) {
            assertFalse("Expected non-sensitive container: $cls", CaliperDiagnosticArtifactBuilder.isSensitiveViewClass(cls))
        }

        // Verify depth pruning (chain of depth 18 -> pruned to maxDepth = 12)
        var deep: CaliperLayoutNode = CaliperLayoutNode(
            className = "android.widget.TextView",
            id = "leaf_18",
            bounds = intArrayOf(0, 0, 100, 100),
        )
        for (level in 17 downTo 0) {
            deep = CaliperLayoutNode(
                className = "android.widget.FrameLayout",
                id = "node_$level",
                bounds = intArrayOf(0, 0, 1080, 2400),
                children = listOf(deep),
            )
        }
        val prunedDeep = CaliperDiagnosticArtifactBuilder.sanitizeTree(deep)
        assertEquals(CaliperDiagnosticArtifactBuilder.MAX_DEPTH, treeDepth(prunedDeep))

        // Verify node count pruning (200 direct children -> pruned to maxNodes = 128 including root)
        val manyChildren = (0 until 200).map { i ->
            CaliperLayoutNode(
                className = "android.widget.TextView",
                id = "item_$i",
                bounds = intArrayOf(0, i * 10, 500, i * 10 + 10),
            )
        }
        val wideRoot = CaliperLayoutNode(
            className = "android.widget.LinearLayout",
            id = "wide_root",
            bounds = intArrayOf(0, 0, 1080, 2400),
            children = manyChildren,
        )
        val prunedWide = CaliperDiagnosticArtifactBuilder.sanitizeTree(wideRoot)
        assertEquals(CaliperDiagnosticArtifactBuilder.MAX_NODES, countNodes(prunedWide))

        // Verify long ID capping (64 chars) & PII scrubbing in encoded JSON
        val longIdNode = CaliperLayoutNode(
            className = "android.widget.FrameLayout",
            id = "x".repeat(120),
            bounds = intArrayOf(0, 0, 1080, 2400),
            children = sampleLayoutTree().children,
        )
        val jsonBytes = CaliperDiagnosticArtifactBuilder.encodeLayoutSnapshotJson(
            screen = "CheckoutScreen",
            viewportWidth = 1080,
            viewportHeight = 2400,
            root = longIdNode,
        )
        val jsonText = jsonBytes.toString(Charsets.UTF_8)
        assertFalse("Raw email must be scrubbed", jsonText.contains("alice@example.com"))
        assertFalse("Raw bearer token must be scrubbed", jsonText.contains("secretToken999"))
        assertTrue(jsonText.contains("[REDACTED_EMAIL]"))
        assertTrue(jsonText.contains("[REDACTED_TOKEN]"))

        val doc = TestJsonParser.parseObject(jsonText)
        assertEquals("caliper.layout_snapshot.v1", doc["schema"])
        assertEquals(true, doc["masked"])
        assertEquals("zero_text_zero_image", doc["pii_mode"])
        assertEquals("CheckoutScreen", doc["screen"])

        val viewport = doc["viewport"] as Map<String, Any?>
        assertEquals(1080L, viewport["width"])
        assertEquals(2400L, viewport["height"])

        val rootObj = doc["root"] as Map<String, Any?>
        assertEquals("android.widget.FrameLayout", rootObj["class"])
        assertEquals(64, (rootObj["id"] as String).length)
        assertEquals(false, rootObj["masked"])
        assertEquals(listOf(0L, 0L, 1080L, 2400L), rootObj["bounds"])

        val rootChildren = rootObj["children"] as List<Map<String, Any?>>
        assertEquals(2, rootChildren.size)
        // TextView must be masked=true
        assertEquals("android.widget.TextView", rootChildren[0]["class"])
        assertEquals(true, rootChildren[0]["masked"])
        // RecyclerView container stays masked=false, its sensitive children are masked=true
        assertEquals("androidx.recyclerview.widget.RecyclerView", rootChildren[1]["class"])
        assertEquals(false, rootChildren[1]["masked"])
        val listChildren = rootChildren[1]["children"] as List<Map<String, Any?>>
        assertEquals(3, listChildren.size)
        assertTrue(listChildren.all { it["masked"] == true })
    }

    @Test
    fun maskedWireframePngHasValidRfc2083StructureAndDecodesCleanlyViaImageIo() {
        val (pngBytes, widthPx, heightPx) = CaliperDiagnosticArtifactBuilder.renderMaskedWireframePng(
            viewportWidth = 1080,
            viewportHeight = 2400,
            root = sampleLayoutTree(),
            targetWidth = 240,
        )
        assertEquals(240, widthPx)
        assertEquals(533, heightPx)
        assertTrue("Wireframe PNG should be compact", pngBytes.size in 100..65_536)

        // Exact 8-byte PNG signature
        val expectedSig = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
        assertArrayEquals(expectedSig, pngBytes.copyOfRange(0, 8))

        // Parse chunks and verify every CRC32 + presence of IHDR, IDAT, IEND
        val chunkTypes = mutableListOf<String>()
        val buf = ByteBuffer.wrap(pngBytes)
        buf.position(8)
        while (buf.remaining() >= 12) {
            val length = buf.int
            val typeBytes = ByteArray(4)
            buf.get(typeBytes)
            val data = ByteArray(length)
            buf.get(data)
            val storedCrc = buf.int

            val crc = CRC32()
            crc.update(typeBytes)
            crc.update(data)
            assertEquals("Chunk CRC32 mismatch", crc.value.toInt(), storedCrc)
            chunkTypes.add(String(typeBytes, Charsets.US_ASCII))
        }
        assertEquals(0, buf.remaining())
        assertEquals(listOf("IHDR", "IDAT", "IEND"), chunkTypes)

        // Decode with JVM ImageIO and assert exact dimensions and wireframe visuals
        val decoded = ImageIO.read(ByteArrayInputStream(pngBytes))
        assertNotNull("ImageIO must decode pure-Kotlin PNG", decoded)
        assertEquals(widthPx, decoded.width)
        assertEquals(heightPx, decoded.height)

        // Check masked ImageView pixel (scaled around x=120, y=110) has steel-blue fill (58, 72, 102)
        val maskedPixel = decoded.getRGB(120, 110)
        assertEquals(58, (maskedPixel shr 16) and 0xFF)
        assertEquals(72, (maskedPixel shr 8) and 0xFF)
        assertEquals(102, maskedPixel and 0xFF)

        // Check red fault accent bar exists near bottom edge
        var foundRedAccent = false
        for (y in (heightPx - 20).coerceAtLeast(0) until heightPx) {
            val rgb = decoded.getRGB(widthPx / 2, y)
            val r = (rgb shr 16) and 0xFF
            val g = (rgb shr 8) and 0xFF
            val b = rgb and 0xFF
            if (r == 245 && g == 63 && b == 63) {
                foundRedAccent = true
                break
            }
        }
        assertTrue("Expected red fault accent bar at bottom of wireframe PNG", foundRedAccent)

        // Verify targetWidth > 360 is clamped to 360px max width
        val (clampedBytes, clampedW, clampedH) = CaliperDiagnosticArtifactBuilder.renderMaskedWireframePng(
            viewportWidth = 1080,
            viewportHeight = 2400,
            root = sampleLayoutTree(),
            targetWidth = 720,
        )
        assertEquals(360, clampedW)
        val decodedClamped = ImageIO.read(ByteArrayInputStream(clampedBytes))
        assertNotNull(decodedClamped)
        assertEquals(360, decodedClamped.width)
        assertEquals(clampedH, decodedClamped.height)
    }

    @Test
    fun rejectsOversizedArtifactsAndInvalidInputs() {
        val client = CaliperClient(testConfig())
        client.applyLease(leaseWithCollectors(setOf("diagnostic_artifact")))
        val triggerId = UUID.randomUUID().toString()

        // > 2 MiB rejected
        val oversized = ByteArray(CaliperDiagnosticArtifactBuilder.MAX_ARTIFACT_BYTES + 1) { 0x2A }
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "image/png",
                bytes = oversized,
            )
        )

        // Empty rejected
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "image/png",
                bytes = ByteArray(0),
            )
        )

        // Mismatched content type rejected
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "application/json",
                bytes = "{}".toByteArray(),
            )
        )
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "layout_snapshot",
                triggerEventId = triggerId,
                triggerKind = "anr",
                contentType = "image/png",
                bytes = byteArrayOf(1, 2, 3),
            )
        )

        // Invalid artifactType / triggerKind / triggerEventId / dimensions rejected
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "video",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "image/png",
                bytes = byteArrayOf(1, 2, 3),
            )
        )
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerId,
                triggerKind = "startup",
                contentType = "image/png",
                bytes = byteArrayOf(1, 2, 3),
            )
        )
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = "short",
                triggerKind = "crash",
                contentType = "image/png",
                bytes = byteArrayOf(1, 2, 3),
            )
        )
        assertNull(
            client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "image/png",
                bytes = byteArrayOf(1, 2, 3),
                widthPx = 9000,
            )
        )

        assertEquals(0, client.pendingCount())
        assertEquals(0, client.pendingArtifactCount())
        client.shutdown()
    }

    @Test
    @Suppress("UNCHECKED_CAST")
    fun twoStepHttpFlowIngestsMetadataThenUploadsExactGzippedBinaries() {
        val requestOrder = CopyOnWriteArrayList<String>()
        val ingestBatches = CopyOnWriteArrayList<String>()
        val uploadedBytesById = ConcurrentHashMap<String, ByteArray>()
        val uploadedContentTypeById = ConcurrentHashMap<String, String>()
        val uploadedEncodingById = ConcurrentHashMap<String, String>()
        val uploadedApiKeyById = ConcurrentHashMap<String, String>()

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/v1/ingest") { ex ->
            requestOrder.add("POST ${ex.requestURI.path}")
            val raw = gunzip(ex.requestBody.readBytes()).toString(Charsets.UTF_8)
            ingestBatches.add(raw)
            val resp = """{"accepted":3,"duplicates":0,"rejected":0}""".toByteArray()
            ex.sendResponseHeaders(202, resp.size.toLong())
            ex.responseBody.use { it.write(resp) }
        }
        server.createContext("/v1/diagnostics/artifacts/") { ex ->
            val path = ex.requestURI.path
            requestOrder.add("POST $path")
            val eventId = path.removePrefix("/v1/diagnostics/artifacts/").removeSuffix("/upload")
            uploadedContentTypeById[eventId] = ex.requestHeaders.getFirst("Content-Type") ?: ""
            uploadedEncodingById[eventId] = ex.requestHeaders.getFirst("Content-Encoding") ?: ""
            uploadedApiKeyById[eventId] = ex.requestHeaders.getFirst("X-Caliper-Key") ?: ""
            uploadedBytesById[eventId] = gunzip(ex.requestBody.readBytes())
            val resp = """{"upload_status":"uploaded"}""".toByteArray()
            ex.sendResponseHeaders(200, resp.size.toLong())
            ex.responseBody.use { it.write(resp) }
        }
        server.start()

        try {
            val client = CaliperClient(
                testConfig(
                    endpointUrl = "http://127.0.0.1:${server.address.port}",
                    apiKey = "test-key-m4b",
                )
            )
            client.applyLease(leaseWithCollectors(setOf("crash", "diagnostic_artifact")))

            val triggerEventId = UUID.randomUUID().toString()
            val enqueuedCrashId = client.enqueueWithEventId(
                kind = "crash",
                payloadJson = """{"fingerprint":"fp-m4b","title":"OOM in Feed","fatal":true,"frames":[]}""",
                scene = "HomeFeed",
                bypassSampling = true,
                eventId = triggerEventId,
            )
            assertEquals(triggerEventId, enqueuedCrashId)

            val tree = sampleLayoutTree()
            val layoutBytes = CaliperDiagnosticArtifactBuilder.encodeLayoutSnapshotJson(
                screen = "HomeFeed",
                viewportWidth = 1080,
                viewportHeight = 2400,
                root = tree,
            )
            val (pngBytes, pngW, pngH) = CaliperDiagnosticArtifactBuilder.renderMaskedWireframePng(
                viewportWidth = 1080,
                viewportHeight = 2400,
                root = tree,
            )

            val layoutEventId = client.recordMaskedArtifact(
                artifactType = "layout_snapshot",
                triggerEventId = triggerEventId,
                triggerKind = "crash",
                contentType = "application/json",
                bytes = layoutBytes,
                widthPx = 1080,
                heightPx = 2400,
                scene = "HomeFeed",
            )
            val pngEventId = client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerEventId,
                triggerKind = "crash",
                contentType = "image/png",
                bytes = pngBytes,
                widthPx = pngW,
                heightPx = pngH,
                scene = "HomeFeed",
            )
            assertNotNull(layoutEventId)
            assertNotNull(pngEventId)

            val flushed = client.flushBlocking()
            assertEquals(3, flushed)
            assertEquals(0, client.pendingCount())
            assertEquals(0, client.pendingArtifactCount())

            // Step 1 MUST be /v1/ingest before any /v1/diagnostics/artifacts/{id}/upload
            assertEquals(3, requestOrder.size)
            assertEquals("POST /v1/ingest", requestOrder[0])
            assertTrue(requestOrder[1].startsWith("POST /v1/diagnostics/artifacts/"))
            assertTrue(requestOrder[2].startsWith("POST /v1/diagnostics/artifacts/"))

            // Verify metadata payloads in /v1/ingest
            assertEquals(1, ingestBatches.size)
            val batchObj = TestJsonParser.parseObject(ingestBatches[0])
            val events = batchObj["events"] as List<Map<String, Any?>>
            assertEquals(3, events.size)
            assertEquals(triggerEventId, events[0]["event_id"])
            assertEquals("crash", events[0]["kind"])

            val expectedLayoutSha = CaliperDiagnosticArtifactBuilder.sha256Hex(layoutBytes)
            val expectedPngSha = CaliperDiagnosticArtifactBuilder.sha256Hex(pngBytes)

            val layoutMeta = events[1]["payload"] as Map<String, Any?>
            assertEquals(layoutEventId, events[1]["event_id"])
            assertEquals("diagnostic_artifact", events[1]["kind"])
            assertEquals("layout_snapshot", layoutMeta["artifact_type"])
            assertEquals(triggerEventId, layoutMeta["trigger_event_id"])
            assertEquals("crash", layoutMeta["trigger_kind"])
            assertEquals("application/json", layoutMeta["content_type"])
            assertEquals(layoutBytes.size.toLong(), layoutMeta["size_bytes"])
            assertEquals(expectedLayoutSha, layoutMeta["sha256"])
            assertEquals(true, layoutMeta["masked"])

            val pngMeta = events[2]["payload"] as Map<String, Any?>
            assertEquals(pngEventId, events[2]["event_id"])
            assertEquals("diagnostic_artifact", events[2]["kind"])
            assertEquals("screenshot", pngMeta["artifact_type"])
            assertEquals(triggerEventId, pngMeta["trigger_event_id"])
            assertEquals("crash", pngMeta["trigger_kind"])
            assertEquals("image/png", pngMeta["content_type"])
            assertEquals(pngBytes.size.toLong(), pngMeta["size_bytes"])
            assertEquals(expectedPngSha, pngMeta["sha256"])
            assertEquals(true, pngMeta["masked"])
            assertEquals(pngW.toLong(), pngMeta["width_px"])
            assertEquals(pngH.toLong(), pngMeta["height_px"])

            // Verify step-2 binary uploads match byte-for-byte & exact SHA-256
            assertArrayEquals(layoutBytes, uploadedBytesById[layoutEventId])
            assertEquals(expectedLayoutSha, CaliperDiagnosticArtifactBuilder.sha256Hex(uploadedBytesById[layoutEventId]!!))
            assertEquals("application/json", uploadedContentTypeById[layoutEventId])
            assertEquals("gzip", uploadedEncodingById[layoutEventId])
            assertEquals("test-key-m4b", uploadedApiKeyById[layoutEventId])

            assertArrayEquals(pngBytes, uploadedBytesById[pngEventId])
            assertEquals(expectedPngSha, CaliperDiagnosticArtifactBuilder.sha256Hex(uploadedBytesById[pngEventId]!!))
            assertEquals("image/png", uploadedContentTypeById[pngEventId])
            assertEquals("gzip", uploadedEncodingById[pngEventId])
            assertEquals("test-key-m4b", uploadedApiKeyById[pngEventId])

            client.shutdown()
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun artifactUploadDrops4xxAndRetries5xxWithoutBreakingBatchFlush() {
        val uploadAttempts = AtomicInteger(0)
        val serverStatusMode = AtomicInteger(400)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/v1/ingest") { ex ->
            ex.requestBody.readBytes()
            val receipt = """{"accepted":1,"duplicates":0,"rejected":0}""".toByteArray()
            ex.sendResponseHeaders(202, receipt.size.toLong())
            ex.responseBody.use { it.write(receipt) }
        }
        server.createContext("/v1/diagnostics/artifacts/") { ex ->
            ex.requestBody.readBytes()
            uploadAttempts.incrementAndGet()
            val status = serverStatusMode.get()
            ex.sendResponseHeaders(status, 0)
            ex.responseBody.close()
        }
        server.start()

        try {
            val client = CaliperClient(testConfig(endpointUrl = "http://127.0.0.1:${server.address.port}"))
            client.applyLease(leaseWithCollectors(setOf("diagnostic_artifact")))
            val triggerId = UUID.randomUUID().toString()
            val bytes = """{"schema":"caliper.layout_snapshot.v1","masked":true}""".toByteArray()

            // 1. 400 permanent reject -> drops artifact and does not fail batch flush
            serverStatusMode.set(400)
            assertNotNull(
                client.recordMaskedArtifact(
                    artifactType = "layout_snapshot",
                    triggerEventId = triggerId,
                    triggerKind = "anr",
                    contentType = "application/json",
                    bytes = bytes,
                )
            )
            assertEquals(1, client.flushBlocking())
            assertEquals(0, client.pendingArtifactCount())
            assertEquals(1, uploadAttempts.get())

            // Second flush must not retry dropped 4xx artifact
            assertEquals(0, client.flushBlocking())
            assertEquals(1, uploadAttempts.get())

            // 2. 503 transient failure -> keeps artifact for retry without throwing from flushBlocking
            serverStatusMode.set(503)
            assertNotNull(
                client.recordMaskedArtifact(
                    artifactType = "layout_snapshot",
                    triggerEventId = triggerId,
                    triggerKind = "anr",
                    contentType = "application/json",
                    bytes = bytes,
                )
            )
            assertEquals(1, client.flushBlocking())
            assertEquals(1, client.pendingArtifactCount())
            assertEquals(2, uploadAttempts.get())

            // Server recovers -> subsequent flush drains spooled artifact even with empty event queue
            serverStatusMode.set(200)
            assertEquals(0, client.flushBlocking())
            assertEquals(0, client.pendingArtifactCount())
            assertEquals(3, uploadAttempts.get())

            client.shutdown()
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun artifactSpoolValidatesFilenamesEvictsOldestAndRecoversOfflineArtifacts() {
        val dir = Files.createTempDirectory("caliper-artifact-spool-test").toFile()
        try {
            val spool = CaliperArtifactSpool(dir, maxFiles = 3)
            // Safe filename validation rejects path traversal and malformed IDs
            assertFalse(spool.put("../escape-id", "image/png", byteArrayOf(1, 2, 3)))
            assertFalse(spool.put("short", "image/png", byteArrayOf(1, 2, 3)))
            assertFalse(spool.put("bad/slash/event123", "image/png", byteArrayOf(1, 2, 3)))

            assertTrue(spool.put("artifact-0001", "image/png", byteArrayOf(1)))
            Thread.sleep(15)
            assertTrue(spool.put("artifact-0002", "image/png", byteArrayOf(2)))
            Thread.sleep(15)
            assertTrue(spool.put("artifact-0003", "image/png", byteArrayOf(3)))
            Thread.sleep(15)
            assertTrue(spool.put("artifact-0004", "application/json", byteArrayOf(4)))

            // Oldest (artifact-0001) evicted by maxFiles=3
            assertEquals(3, spool.count())
            assertNull(spool.get("artifact-0001"))
            val pending = spool.listPending()
            assertEquals(listOf("artifact-0002", "artifact-0003", "artifact-0004"), pending.map { it.eventId })
            assertEquals("application/json", pending.last().contentType)

            assertTrue(spool.remove("artifact-0002"))
            assertEquals(2, spool.count())
        } finally {
            dir.deleteRecursively()
        }

        // End-to-end offline spool recovery across process restart
        val sharedSpoolDir = Files.createTempDirectory("caliper-offline-recovery").toFile()
        val requestOrder = CopyOnWriteArrayList<String>()
        val uploadedById = ConcurrentHashMap<String, ByteArray>()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/v1/ingest") { ex ->
            requestOrder.add("ingest")
            ex.requestBody.readBytes()
            val receipt = """{"accepted":1,"duplicates":0,"rejected":0}""".toByteArray()
            ex.sendResponseHeaders(202, receipt.size.toLong())
            ex.responseBody.use { it.write(receipt) }
        }
        server.createContext("/v1/diagnostics/artifacts/") { ex ->
            val id = ex.requestURI.path.removePrefix("/v1/diagnostics/artifacts/").removeSuffix("/upload")
            requestOrder.add("upload:$id")
            uploadedById[id] = gunzip(ex.requestBody.readBytes())
            ex.sendResponseHeaders(200, 0)
            ex.responseBody.close()
        }

        try {
            // Client 1: offline endpoint -> fails ingest, persists metadata batch + artifact binary on disk
            val offlineClient = CaliperClient(
                testConfig(endpointUrl = "http://127.0.0.1:1", spoolDir = sharedSpoolDir)
            )
            offlineClient.applyLease(leaseWithCollectors(setOf("crash", "diagnostic_artifact")))
            val triggerId = UUID.randomUUID().toString()
            val (pngBytes, w, h) = CaliperDiagnosticArtifactBuilder.renderMaskedWireframePng(
                viewportWidth = 1080,
                viewportHeight = 2400,
                root = sampleLayoutTree(),
            )
            val artId = offlineClient.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerId,
                triggerKind = "crash",
                contentType = "image/png",
                bytes = pngBytes,
                widthPx = w,
                heightPx = h,
            )
            assertNotNull(artId)
            val flushResult = runCatching { offlineClient.flushBlocking() }
            assertTrue("Expected offline flush to fail and spool", flushResult.isFailure)
            offlineClient.shutdown()

            // Client 2: new process pointing at live server & same spoolDir
            server.start()
            val recoveredClient = CaliperClient(
                testConfig(
                    endpointUrl = "http://127.0.0.1:${server.address.port}",
                    spoolDir = sharedSpoolDir,
                )
            )
            val recoveredCount = recoveredClient.flushBlocking()
            assertEquals(1, recoveredCount)
            assertEquals(0, recoveredClient.pendingArtifactCount())
            assertEquals(listOf("ingest", "upload:$artId"), requestOrder)
            assertArrayEquals(pngBytes, uploadedById[artId])
            recoveredClient.shutdown()
        } finally {
            server.stop(0)
            sharedSpoolDir.deleteRecursively()
        }
    }
}
