package io.caliper.apm

import com.sun.net.httpserver.HttpServer
import java.io.File
import java.net.InetSocketAddress
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class DeliveryTest {
    private val now = 1_760_000_000_000L
    private val cfg = CaliperConfig("http://127.0.0.1:1", resource = ResourceIdentity(
        "dev.caliper.delivery", appVersion = "2", buildNumber = "20", installHash = "0000111122223333"))
    private fun lease(vararg kinds: String) = PolicyLease("p", 1_000_000, now, 60_000, 1, kinds.toSet())

    @Test fun actionPairsStartAndTerminalWithoutBypassingQuota() {
        val client = CaliperClient(cfg, wallClockMs = { now })
        assertNull(client.beginAction("open", "feed", 800))
        client.applyLease(lease("custom_scene").copy(maxEvents24h = 2))
        assertNull(client.beginAction("open", "feed", 800, "prefetch"))
        val a = client.beginAction("open", "feed", 800, "prefetch", "off", "low", "weak")!!
        a.firstFeedback()
        assertTrue(a.checkpoint("decode"))
        assertFalse(a.transfer("https://private.invalid/id", 5, "used"))
        assertFalse(a.transfer("image", 1, "used", cacheHit = true))
        assertTrue(a.transfer("image", 512, "after_exit", true, false))
        assertTrue(a.finish("cancelled"))
        assertFalse(a.finish("success"))
        assertNull(client.beginAction("open", "feed", 800))
        val events = client.pendingEventsSnapshot()
        assertEquals(2, events.size)
        assertTrue(events.first().payloadJson.contains("\"started\""))
        assertTrue(events.last().payloadJson.contains("\"wire_bytes\":512"))
        assertEquals(events.first().payloadJson.substringBefore("status"), events.last().payloadJson.substringBefore("status"))
        client.shutdown()
    }

    @Test fun renewalAndDisabledCollectorsCannotBypassBudget() {
        val client = CaliperClient(cfg, wallClockMs = { now })
        client.applyLease(lease("network"))
        assertFalse(client.enqueue("startup", "{}"))
        assertTrue(client.enqueue("network_summary", "{}"))
        client.applyLease(lease("startup"))
        assertFalse(client.enqueue("startup", "{}"))
        assertEquals(2L, client.deliveryStats().denied)
        client.shutdown()
    }

    @Test fun coldLaunchWaitsForPolicyAndRestartRestoresBudget() {
        val dir = Files.createTempDirectory("budget").toFile()
        try {
            val config = cfg.copy(spoolDir = dir)
            val first = CaliperClient(config, wallClockMs = { now })
            val fetch = CountDownLatch(1)
            first.startPolicyRefresh(null) { fetch.await(2, TimeUnit.SECONDS); lease("startup") }
            first.recordFirstStartup("{}")
            assertEquals(0, first.pendingCount())
            fetch.countDown()
            val until = System.nanoTime() + 2_000_000_000
            while (first.pendingCount() == 0 && System.nanoTime() < until) Thread.sleep(5)
            first.shutdown()
            assertEquals(1, first.pendingCount())
            assertEquals(listOf(now), QuotaFile(dir).read())
            val second = CaliperClient(config, wallClockMs = { now + 50 })
            val ready = CountDownLatch(1)
            second.startPolicyRefresh(lease("startup")) { ready.countDown(); lease("startup") }
            assertTrue(ready.await(2, TimeUnit.SECONDS))
            assertFalse(second.enqueue("startup", "{}"))
            second.shutdown()
        } finally { dir.deleteRecursively() }
    }

    @Test fun partialReceiptIsTerminalAndMalformedIsNeverSuccess() {
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/v1/ingest") { exchange ->
            exchange.requestBody.readBytes()
            val body = """{"accepted":1,"duplicates":1,"rejected":1}""".toByteArray()
            exchange.sendResponseHeaders(202, body.size.toLong())
            exchange.responseBody.use { it.write(body) }
        }
        server.start()
        val client = CaliperClient(cfg.copy(endpointUrl = "http://127.0.0.1:${server.address.port}"))
        try {
            repeat(3) { client.enqueue("crash", "{}", bypassSampling = true) }
            assertEquals(1, client.flushBlocking())
            assertEquals(DeliveryStats(accepted = 1, duplicates = 1, rejected = 1), client.deliveryStats())
            assertEquals(0, client.flushBlocking())
            for (bad in listOf("{}", """{"accepted":1,"duplicates":0,"rejected":0}""",
                """{"accepted":1,"accepted":0,"duplicates":0,"rejected":3}""")) {
                assertNull(IngestReceipt.read(bad.byteInputStream(), 3))
            }
        } finally { server.stop(0); client.shutdown() }
    }

    @Test fun tenMinutesAndSceneSwitchPreserveFramesAndWindowBounds() {
        val windows = mutableListOf<Pair<String, Long>>()
        val timeline = FluencyTimeline(0, "list") { scene, start, end, frames ->
            assertTrue(end - start in 1L..120_000L)
            assertEquals(frames.frameCount, frames.frameDurationBuckets.sum())
            windows.add(scene to frames.frameCount)
        }
        for (i in 0 until 600) timeline.record(i * 1000L, if (i < 170) "list" else "cart", 19.0, 16.7)
        timeline.rotate(600_000, "cart", finish = true)
        timeline.record(600_001, "cart", 15.0, 16.7)
        assertEquals(170L, windows.filter { it.first == "list" }.sumOf { it.second })
        assertEquals(430L, windows.filter { it.first == "cart" }.sumOf { it.second })
    }

    @Test fun crashUsesPriorBuildAndMatchingSessionOnly() {
        val dir = Files.createTempDirectory("context").toFile()
        val client = CaliperClient(cfg.copy(spoolDir = dir))
        try {
            val session = "prior-session"
            CrashContext(session, "1", "10", "p", 1000000L, listOf(
                BreadcrumbRingBuffer.Crumb(now - 1, "nav", "old-only"),
                BreadcrumbRingBuffer.Crumb(now + 1, "nav", "future"))).save(dir)
            File(dir,"sample.tombstone").writeText("session_id=$session\nexception=SIGSEGV\ntimestamp_ms=$now\n")
            client.addBreadcrumb("nav", "new-only")
            assertEquals(1, NativeTombstoneParser.ingestPendingDir(dir, client))
            val envelope = dir.listFiles()!!.single { it.name.endsWith(".batch.json") }.readText()
            assertTrue(envelope.contains(""""app_version":"1""""))
            assertTrue(envelope.contains(session) && envelope.contains("old-only"))
            assertFalse(envelope.contains("new-only") || envelope.contains("future"))
        } finally { client.shutdown(); dir.deleteRecursively() }
    }

    @Test fun interactionPrivacySessionRotationAndNetworkPath() {
        val client = CaliperClient(cfg, wallClockMs = { now })
        client.applyLease(lease("span", "ui_action"))
        assertFalse(client.recordAction("tap", "alice@example.com"))
        assertTrue(client.recordAction("tap", "checkout.submit"))
        assertTrue(client.pendingEventsSnapshot().single().payloadJson.contains("ui.tap.checkout.submit"))
        assertEquals(mapOf("route" to "/list"), CaliperSpan.sanitizeAttributes(
            mapOf("access.token" to "opaque", "route" to "/list?q=private")))
        assertEquals("/order/:id", safeOperation("/order/127391?secret=opaque"))
        client.addBreadcrumb("http", "token=opaque")
        assertFalse(client.breadcrumbsSnapshot().last().message.contains("opaque"))
        client.onBackground(1)
        client.onForeground(1_800_002)
        assertTrue(client.breadcrumbsSnapshot().isEmpty())
        client.shutdown()
    }

    @Test fun logicalCallsRequireTerminalResultsAndConserveCounts() {
        val client = CaliperClient(cfg, wallClockMs = { now })
        client.applyLease(lease("network"))
        assertFalse(client.recordLogicalCalls(emptyList(), 1000))
        assertFalse(client.recordLogicalCalls(listOf(LogicalCall(Double.NaN)), 1000))
        assertTrue(client.recordLogicalCalls(listOf(LogicalCall(200.0), LogicalCall(80.0, CallFailure.BUSINESS)), 1000, "checkout"))
        val event = client.pendingEventsSnapshot().single()
        assertEquals("network_summary", event.kind)
        assertTrue(event.payloadJson.contains(""""business":1"""))
        assertTrue(event.payloadJson.contains(""""call_count":2"""))
        val buckets = event.payloadJson.substringAfter('[').substringBefore(']').split(",").map(String::toInt)
        assertEquals(19, buckets.size)
        assertEquals(2, buckets.sum())
        client.shutdown()
    }

    @Test fun failedDrainRetainsExpectedCountAndCountsEvictions() {
        val dir = Files.createTempDirectory("offline").toFile()
        try {
            val q = CaliperDiskQueue(dir, maxFiles = 1)
            assertTrue(q.enqueueBatch("first", 2))
            assertTrue(q.enqueueBatch("last", 3))
            assertEquals(1L, q.evictedBatches())
            assertEquals(0, q.drainBatches { _, _ -> error("offline") })
            assertEquals(1, q.count())
            assertEquals(1, q.drainBatches { body, expected ->
                assertEquals("last", body)
                assertEquals(3, expected)
            })
        } finally { dir.deleteRecursively() }
    }
}
