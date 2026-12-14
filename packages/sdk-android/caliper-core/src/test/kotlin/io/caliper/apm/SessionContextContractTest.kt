package io.caliper.apm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

@Suppress("UNCHECKED_CAST")
class SessionContextContractTest {

    private val uuidV4LowerRegex =
        Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
    private val serverSessionIdRegex = Regex("^[A-Za-z0-9-]{8,64}$")
    private val serverTraceIdRegex = Regex("^[a-f0-9]{32}$")
    private val serverSpanIdRegex = Regex("^[a-f0-9]{16}$")
    private val serverSpanAttrKeyRegex = Regex("^[a-z0-9_.]{1,32}$")

    private fun loadSessionContextSection(): Map<String, Any?> {
        val candidates = listOf(
            File("../../sdk-core/fixtures/contract-vectors.json"),
            File("../sdk-core/fixtures/contract-vectors.json"),
            File("packages/sdk-core/fixtures/contract-vectors.json"),
        )
        val file = candidates.firstOrNull { it.exists() }
            ?: error("Could not locate contract-vectors.json from ${File(".").absolutePath}")
        val root = TestJsonParser.parseObject(file.readText(Charsets.UTF_8))
        return root["session_context"] as? Map<String, Any?>
            ?: error("contract-vectors.json missing session_context section")
    }

    private fun makeActiveClient(
        monoClock: () -> Long = { 10_000L },
        wallClock: () -> Long = { 1_763_540_000_000L },
    ): CaliperClient {
        val client = CaliperClient(
            config = CaliperConfig(
                endpointUrl = "http://127.0.0.1:8080",
                resource = ResourceIdentity(
                    appId = "dev.caliper.demo",
                    appVersion = "1.12.0",
                    buildNumber = "1120",
                    installHash = "0123456789abcdef",
                ),
            ),
            monotonicClockMs = monoClock,
            wallClockMs = wallClock,
        )
        client.applyLease(
            PolicyLease(
                policyId = "pol-session-context",
                ratePPM = 1_000_000L,
                issuedAtMs = wallClock() - 10_000L,
                leaseTtlMs = 86_400_000L,
                maxEvents24h = 200,
                enabledCollectors = setOf("startup", "custom_scene", "screen_load", "span", "crash", "anr", "abnormal_exit"),
            )
        )
        return client
    }

    @Test
    fun sessionRotationVectorsMatchFixture() {
        val sc = loadSessionContextSection()
        val timeoutMs = (sc["session_inactivity_timeout_ms"] as Number).toLong()
        assertEquals(CaliperSessionManager.DEFAULT_INACTIVITY_TIMEOUT_MS, timeoutMs)

        val cases = sc["session_rotation_cases"] as List<Map<String, Any?>>
        assertTrue("Expected at least 5 session_rotation_cases", cases.size >= 5)

        for (caseObj in cases) {
            val name = caseObj["name"] as String
            val steps = caseObj["steps"] as List<Map<String, Any?>>
            val expectedIndices = (caseObj["expected_session_index"] as List<Number>).map { it.toInt() }
            assertEquals("step/index length mismatch in $name", steps.size, expectedIndices.size)

            val mgr = CaliperSessionManager(inactivityTimeoutMs = timeoutMs)
            val seenIds = LinkedHashMap<String, Int>()
            val actualIndices = ArrayList<Int>(steps.size)

            for (step in steps) {
                val event = step["event"] as String
                val tMs = (step["t_ms"] as Number).toLong()
                val sid = when (event) {
                    "process_start" -> mgr.onProcessStart(tMs)
                    "background" -> mgr.onBackground(tMs)
                    "foreground" -> mgr.onForeground(tMs)
                    else -> error("Unknown step event $event in $name")
                }
                assertTrue("session_id must be lowercase UUIDv4 ($name): $sid", uuidV4LowerRegex.matches(sid))
                assertTrue("session_id must satisfy server pattern ($name): $sid", serverSessionIdRegex.matches(sid))
                assertTrue(CaliperSessionManager.isValidSessionId(sid))
                val idx = seenIds.getOrPut(sid) { seenIds.size }
                actualIndices.add(idx)
            }
            assertEquals("session rotation mismatch in $name", expectedIndices, actualIndices)
        }
    }

    @Test
    fun launchTypeVectorsMatchFixture() {
        val sc = loadSessionContextSection()
        val cases = sc["launch_type_cases"] as List<Map<String, Any?>>
        assertEquals(4, cases.size)

        for (caseObj in cases) {
            val firstFg = caseObj["first_foreground_in_process"] as Boolean
            val uiRetained = caseObj["ui_retained"] as Boolean
            val expected = caseObj["expected"] as String
            val expectedCold = caseObj["expected_cold_start"] as Boolean

            val actual = CaliperLaunchClassifier.classify(firstFg, uiRetained)
            assertEquals("launch_type for ($firstFg, $uiRetained)", expected, actual.wireValue)
            assertEquals("cold_start for ($firstFg, $uiRetained)", expectedCold, actual.isColdStart)
        }
    }

    @Test
    fun breadcrumbCapacityVectorMatchesFixture() {
        val sc = loadSessionContextSection()
        val capCase = sc["breadcrumb_capacity"] as Map<String, Any?>
        val appends = (capCase["appends"] as Number).toInt()
        val capacity = (capCase["capacity"] as Number).toInt()
        val expectedKept = (capCase["expected_kept"] as Number).toInt()
        val expectedFirstTs = (capCase["expected_first_timestamp_ms"] as Number).toLong()

        assertEquals(BreadcrumbRingBuffer.DEFAULT_CAPACITY, capacity)
        val buf = BreadcrumbRingBuffer()
        for (i in 1..appends) {
            buf.append(i.toLong(), "log", "entry-$i")
        }
        val snap = buf.snapshot()
        assertEquals(expectedKept, snap.size)
        assertEquals(expectedFirstTs, snap.first().timestampMs)
        assertEquals(appends.toLong(), snap.last().timestampMs)
    }

    @Test
    fun breadcrumbNormalizationVectorsMatchFixture() {
        val sc = loadSessionContextSection()
        val cases = sc["breadcrumb_normalization_cases"] as List<Map<String, Any?>>
        assertTrue("Expected at least 6 breadcrumb_normalization_cases", cases.size >= 6)

        for ((idx, caseObj) in cases.withIndex()) {
            val input = caseObj["input"] as Map<String, Any?>
            val expected = caseObj["expected"] as Map<String, Any?>
            val expectedCatLen = (caseObj["expected_category_len"] as Number).toInt()
            val expectedMsgLen = (caseObj["expected_message_len"] as Number).toInt()

            val ts = (input["timestamp_ms"] as Number).toLong()
            val cat = input["category"] as String
            val msg = input["message"] as String

            val norm = BreadcrumbRingBuffer.normalize(ts, cat, msg)
            assertEquals("case $idx timestamp_ms", (expected["timestamp_ms"] as Number).toLong(), norm.timestampMs)
            assertEquals("case $idx category", expected["category"] as String, norm.category)
            assertEquals("case $idx message", expected["message"] as String, norm.message)
            assertEquals("case $idx category UTF-8 bytes", expectedCatLen, norm.category.toByteArray(Charsets.UTF_8).size)
            assertEquals("case $idx message UTF-8 bytes", expectedMsgLen, norm.message.toByteArray(Charsets.UTF_8).size)

            // Also verify ring buffer append applies identical normalization.
            val buf = BreadcrumbRingBuffer()
            buf.append(ts, cat, msg)
            assertEquals(norm, buf.snapshot().single())
        }
    }

    @Test
    fun allEightBreadcrumbAttachVectorsMatchFixtureExactly() {
        val sc = loadSessionContextSection()
        val budgetBytes = (sc["breadcrumb_attach_budget_bytes"] as Number).toInt()
        assertEquals(BreadcrumbRingBuffer.MAX_ATTACH_BYTES, budgetBytes)

        val cases = sc["breadcrumb_attach_cases"] as List<Map<String, Any?>>
        assertEquals("Must test all 8 breadcrumb_attach_cases", 8, cases.size)

        for (caseObj in cases) {
            val name = caseObj["name"] as String
            val count = (caseObj["count"] as Number).toInt()
            val category = caseObj["category"] as String
            val repeatUnit = caseObj["message_repeat_unit"] as String
            val repeatCount = (caseObj["message_repeat_count"] as Number).toInt()
            val expectedKept = (caseObj["expected_kept"] as Number).toInt()
            val expectedJsonBytes = (caseObj["expected_json_bytes"] as Number).toInt()
            val expectedFirstTs = (caseObj["expected_first_timestamp_ms"] as Number).toLong()

            val message = repeatUnit.repeat(repeatCount)
            val buf = BreadcrumbRingBuffer()
            val baseTs = 1_763_540_000_000L
            for (i in 1..count) {
                buf.append(baseTs + i.toLong(), category, message)
            }

            val attached = buf.selectForAttachment(budgetBytes)
            assertEquals("$name: expected_kept", expectedKept, attached.size)
            assertEquals("$name: expected_first_timestamp_ms", expectedFirstTs, attached.first().timestampMs)
            assertEquals("$name: last timestamp chronological", baseTs + count.toLong(), attached.last().timestampMs)

            val estimatedBytes = BreadcrumbRingBuffer.estimatedJsonArrayBytes(attached)
            assertEquals("$name: estimated expected_json_bytes", expectedJsonBytes, estimatedBytes)

            val encoded = BreadcrumbRingBuffer.encodeJsonArray(attached)
            val actualBytes = encoded.toByteArray(Charsets.UTF_8).size
            assertEquals("$name: encoded UTF-8 byte size", expectedJsonBytes, actualBytes)
            assertTrue("$name: encoded must fit budget", actualBytes <= budgetBytes)

            // Verify emitted JSON parses strictly under RFC 8259 and preserves exact content & order.
            val parsed = TestJsonParser.parseArray(encoded)
            assertEquals("$name: parsed array length", expectedKept, parsed.size)
            val firstObj = parsed.first() as Map<String, Any?>
            assertEquals(expectedFirstTs, (firstObj["timestamp_ms"] as Number).toLong())
            assertEquals(category, firstObj["category"])
            assertEquals(message, firstObj["message"])
        }
    }

    @Test
    fun spanAttributeSanitizeVectorsMatchFixture() {
        val sc = loadSessionContextSection()
        val cases = sc["span_attribute_sanitize_cases"] as List<Map<String, Any?>>
        assertTrue("Expected at least 2 span_attribute_sanitize_cases", cases.size >= 2)

        val client = makeActiveClient()
        for (caseObj in cases) {
            val name = caseObj["name"] as String
            val inputRaw = (caseObj["input"] as Map<String, Any?>).mapValues { it.value as String }
            val expected = (caseObj["expected"] as Map<String, Any?>).mapValues { it.value as String }

            val sanitized = CaliperSpan.sanitizeAttributes(inputRaw)
            assertEquals("$name: sanitizeAttributes result", expected, sanitized)
            assertEquals("$name: sorted ascending key order", expected.keys.sorted(), sanitized.keys.toList())

            // Also verify live CaliperSpan produces identical attributes even when inserted in reverse order.
            val span = client.startSpan("sanitize_check_$name")
            for (k in inputRaw.keys.sortedDescending()) {
                span.setAttribute(k, inputRaw.getValue(k))
            }
            assertTrue(span.end(SpanStatus.OK))
            val lastEvent = client.pendingEventsSnapshot().last()
            val payload = TestJsonParser.parseObject(lastEvent.payloadJson)
            val emittedAttrs = (payload["attributes"] as Map<String, Any?>).mapValues { it.value as String }
            assertEquals("$name: live span attributes", expected, emittedAttrs)
        }
        client.shutdown()
    }

    @Test
    fun encodeBatchJsonEmitsSessionIdAndRotatesAfterTimeout() {
        var monoNow = 0L
        val wallNow = 1_763_540_000_000L
        val client = makeActiveClient(monoClock = { monoNow }, wallClock = { wallNow })
        val sid0 = client.currentSessionId()
        assertTrue(uuidV4LowerRegex.matches(sid0))

        assertTrue(client.enqueue("custom_scene", """{"journey_name":"step1","status":"success"}"""))

        // Short background (< 30 min) keeps session_id.
        monoNow = 10_000L
        assertEquals(sid0, client.onBackground())
        monoNow = 1_809_999L
        assertEquals(sid0, client.onForeground())
        assertTrue(client.enqueue("custom_scene", """{"journey_name":"step2","status":"success"}"""))

        // Long background (>= 30 min) rotates session_id.
        monoNow = 2_000_000L
        client.onBackground()
        monoNow = 3_800_000L
        val sid1 = client.onForeground()
        assertNotEquals(sid0, sid1)
        assertTrue(uuidV4LowerRegex.matches(sid1))
        assertTrue(client.enqueue("custom_scene", """{"journey_name":"step3","status":"success"}"""))

        val batchJson = CaliperClient.encodeBatchJson(
            sentAtMs = wallNow,
            r = client.getConfig().resource,
            events = client.pendingEventsSnapshot(),
        )
        val batchObj = TestJsonParser.parseObject(batchJson)
        val events = batchObj["events"] as List<Map<String, Any?>>
        assertEquals(3, events.size)
        assertEquals(sid0, events[0]["session_id"])
        assertEquals(sid0, events[1]["session_id"])
        assertEquals(sid1, events[2]["session_id"])

        // Manually built TelemetryEvent with null sessionId must omit session_id.
        val noSessionJson = CaliperClient.encodeBatchJson(
            sentAtMs = wallNow,
            r = client.getConfig().resource,
            events = listOf(
                TelemetryEvent(
                    kind = "custom_scene",
                    occurredAtMs = wallNow,
                    payloadJson = """{"journey_name":"legacy","status":"success"}""",
                    sessionId = null,
                )
            ),
        )
        val noSessionEvents = (TestJsonParser.parseObject(noSessionJson)["events"] as List<Map<String, Any?>>)
        assertFalse(noSessionEvents.single().containsKey("session_id"))
        client.shutdown()
    }

    @Test
    fun launchTrackerEmitsValidColdWarmHotAndAbortedStartupPayloads() {
        var monoNow = 1_000L
        val wallNow = 1_763_540_000_000L
        val client = makeActiveClient(monoClock = { monoNow }, wallClock = { wallNow })
        val tracker = CaliperAppLaunchTracker(client = client, monotonicClockMs = { monoNow })

        // Cold start payload builder includes explicit launch_type="cold" and cold_start=true.
        val coldJson = CaliperStartupPayload.buildJson(
            totalDurationMs = 450.0,
            launchType = LaunchType.COLD,
            startAnchor = "process_start",
            endAnchor = "first_content_frame",
            result = "success",
            nativeInitMs = 120.0,
            runtimeInitMs = 180.0,
            firstFrameMs = 150.0,
        )
        assertValidStartupPayload(coldJson, expectedLaunchType = "cold", expectedColdStart = true, expectedResult = "success")

        // 1. First foreground in process -> COLD (handled by markFirstContentFrame, tracker does not double-emit).
        tracker.onActivityCreated(activityId = 1)
        assertEquals(LaunchType.COLD, tracker.onActivityStarted(activityId = 1))
        assertFalse(tracker.hasPendingWarmHotLaunch())
        assertEquals(0, client.pendingCount())

        // 2. Configuration change must NOT trigger background, session rotation, or warm/hot launch.
        val sidBeforeRotate = client.currentSessionId()
        monoNow += 2_000_000L
        assertFalse(tracker.onActivityStopped(activityId = 1, isChangingConfigurations = true))
        tracker.onActivityDestroyed(activityId = 1, isChangingConfigurations = true)
        tracker.onActivityCreated(activityId = 2)
        assertNull(tracker.onActivityStarted(activityId = 2))
        assertEquals(sidBeforeRotate, client.currentSessionId())
        assertEquals(0, client.pendingCount())

        // 3. Background while Activity 2 remains alive -> return to foreground -> HOT launch.
        monoNow += 1_000L
        assertTrue(tracker.onActivityStopped(activityId = 2, isChangingConfigurations = false))
        monoNow += 5_000L
        assertEquals(LaunchType.HOT, tracker.onActivityStarted(activityId = 2))
        assertTrue(tracker.hasPendingWarmHotLaunch())
        monoNow += 85L
        assertTrue(tracker.onFirstFrameDrawn())
        assertFalse(tracker.hasPendingWarmHotLaunch())

        val hotEvent = client.pendingEventsSnapshot().last()
        assertEquals("startup", hotEvent.kind)
        assertValidStartupPayload(hotEvent.payloadJson, expectedLaunchType = "hot", expectedColdStart = false, expectedResult = "success")
        assertEquals(85.0, (TestJsonParser.parseObject(hotEvent.payloadJson)["total_duration_ms"] as Number).toDouble(), 1e-6)

        // 4. Background + Activity 2 destroyed -> relaunch -> WARM launch (anchored at onActivityCreated) + session rotation after 30 min.
        monoNow += 1_000L
        assertTrue(tracker.onActivityStopped(activityId = 2, isChangingConfigurations = false))
        tracker.onActivityDestroyed(activityId = 2, isChangingConfigurations = false)
        monoNow += 1_800_000L
        tracker.onActivityCreated(activityId = 3)
        monoNow += 120L
        assertEquals(LaunchType.WARM, tracker.onActivityStarted(activityId = 3))
        assertNotEquals(sidBeforeRotate, client.currentSessionId())
        monoNow += 60L
        assertTrue(tracker.onFirstFrameDrawn())

        val warmEvent = client.pendingEventsSnapshot().last()
        assertEquals("startup", warmEvent.kind)
        assertEquals(client.currentSessionId(), warmEvent.sessionId)
        assertValidStartupPayload(warmEvent.payloadJson, expectedLaunchType = "warm", expectedColdStart = false, expectedResult = "success")
        assertEquals(180.0, (TestJsonParser.parseObject(warmEvent.payloadJson)["total_duration_ms"] as Number).toDouble(), 1e-6)

        // 5. Aborted hot launch (user backgrounds before first frame draws).
        monoNow += 1_000L
        assertTrue(tracker.onActivityStopped(activityId = 3, isChangingConfigurations = false))
        monoNow += 1_000L
        assertEquals(LaunchType.HOT, tracker.onActivityStarted(activityId = 3))
        monoNow += 40L
        assertTrue(tracker.onActivityStopped(activityId = 3, isChangingConfigurations = false))
        val abortedEvent = client.pendingEventsSnapshot().last()
        assertValidStartupPayload(abortedEvent.payloadJson, expectedLaunchType = "hot", expectedColdStart = false, expectedResult = "aborted")
        client.shutdown()
    }

    @Test
    fun screenLoadTrackerProducesServerValidPayloadsForAllOutcomes() {
        var monoNow = 10_000L
        val wallNow = 1_763_540_000_000L
        val client = makeActiveClient(monoClock = { monoNow }, wallClock = { wallNow })

        // 1. TTID-only success (ttfd_ms must NOT be imputed).
        val t1 = client.startScreenLoad("HomeFeed", expectFullDisplay = false)
        monoNow += 145L
        assertTrue(t1.markFirstFrame())
        assertTrue(t1.isFinished())
        assertFalse(t1.markFirstFrame()) // idempotent
        val ev1 = client.pendingEventsSnapshot().last()
        assertEquals("screen_load", ev1.kind)
        val p1 = assertValidScreenLoadPayload(ev1.payloadJson)
        assertEquals("HomeFeed", p1["screen_name"])
        assertEquals("success", p1["result"])
        assertEquals(145.0, (p1["ttid_ms"] as Number).toDouble(), 1e-6)
        assertFalse("ttfd_ms must never be imputed", p1.containsKey("ttfd_ms"))

        // 2. TTID + explicit reportFullyDrawn (TTFD >= TTID).
        val t2 = client.startScreenLoad("ArticleDetail", expectFullDisplay = true)
        monoNow += 90L
        assertTrue(t2.markFirstFrame())
        assertFalse(t2.isFinished())
        monoNow += 210L
        assertTrue(client.reportScreenFullyDrawn("ArticleDetail"))
        assertTrue(t2.isFinished())
        assertFalse(t2.reportFullyDrawn()) // idempotent
        val ev2 = client.pendingEventsSnapshot().last()
        val p2 = assertValidScreenLoadPayload(ev2.payloadJson)
        assertEquals("ArticleDetail", p2["screen_name"])
        assertEquals("success", p2["result"])
        assertEquals(90.0, (p2["ttid_ms"] as Number).toDouble(), 1e-6)
        assertEquals(300.0, (p2["ttfd_ms"] as Number).toDouble(), 1e-6)

        // 3. Aborted before first frame.
        val t3 = client.startScreenLoad("Checkout", expectFullDisplay = false)
        monoNow += 500L
        assertTrue(t3.abort())
        val p3 = assertValidScreenLoadPayload(client.pendingEventsSnapshot().last().payloadJson)
        assertEquals("aborted", p3["result"])
        assertFalse(p3.containsKey("ttid_ms"))
        assertFalse(p3.containsKey("ttfd_ms"))

        // 4. Aborted AFTER first frame while awaiting optional TTFD -> emits success with ttid_ms only.
        val t4 = client.startScreenLoad("Profile", expectFullDisplay = true)
        monoNow += 75L
        assertTrue(t4.markFirstFrame())
        monoNow += 500L
        assertTrue(t4.abort())
        val p4 = assertValidScreenLoadPayload(client.pendingEventsSnapshot().last().payloadJson)
        assertEquals("success", p4["result"])
        assertEquals(75.0, (p4["ttid_ms"] as Number).toDouble(), 1e-6)
        assertFalse(p4.containsKey("ttfd_ms"))

        // 5. 30 s timeout before first frame via checkScreenLoadTimeouts.
        val t5 = client.startScreenLoad("SlowDashboard", expectFullDisplay = false)
        monoNow += 29_999L
        assertEquals(0, client.checkScreenLoadTimeouts())
        assertFalse(t5.isFinished())
        monoNow += 1L
        assertEquals(1, client.checkScreenLoadTimeouts())
        assertTrue(t5.isFinished())
        val p5 = assertValidScreenLoadPayload(client.pendingEventsSnapshot().last().payloadJson)
        assertEquals("timeout", p5["result"])
        assertFalse(p5.containsKey("ttid_ms"))
        assertFalse(p5.containsKey("ttfd_ms"))

        // 6. Multibyte screen_name > 64 bytes is truncated code-point safely and passes server validation.
        val longScreen = "日本語画面名".repeat(10) // 180 UTF-8 bytes
        val t6 = client.startScreenLoad(longScreen, expectFullDisplay = false)
        monoNow += 50L
        assertTrue(t6.markFirstFrame())
        val p6 = assertValidScreenLoadPayload(client.pendingEventsSnapshot().last().payloadJson)
        val emittedName = p6["screen_name"] as String
        assertTrue(emittedName.toByteArray(Charsets.UTF_8).size in 1..64)

        // 7. Timeout scheduler hook fires & cancels cleanly.
        var scheduledTask: Runnable? = null
        var cancelled = false
        client.setScreenLoadTimeoutScheduler { _, task ->
            scheduledTask = task
            val cancel: () -> Unit = { cancelled = true }
            cancel
        }
        val t7 = client.startScreenLoad("ScheduledScreen")
        assertNotNull(scheduledTask)
        monoNow += 30_000L
        scheduledTask!!.run()
        assertTrue(t7.isFinished())
        assertTrue(cancelled)
        assertEquals("timeout", assertValidScreenLoadPayload(client.pendingEventsSnapshot().last().payloadJson)["result"])
        client.shutdown()
    }

    @Test
    fun genericSpanApiEnforcesW3CIdsCheckpointsClampingAndServerRules() {
        var monoNow = 50_000L
        val wallNow = 1_763_540_000_000L
        val client = makeActiveClient(monoClock = { monoNow }, wallClock = { wallNow })

        val root = client.startSpan("checkout_submit", scene = "checkout")
        assertNull(root.parentSpanId)
        assertTrue(serverTraceIdRegex.matches(root.traceId))
        assertNotEquals("00000000000000000000000000000000", root.traceId)
        assertTrue(serverSpanIdRegex.matches(root.spanId))
        assertNotEquals("0000000000000000", root.spanId)

        root.setAttribute("payment.method", "card")
            .setAttribute("Invalid Key", "dropped")
            .setAttribute("retry_count", "1")

        monoNow += 40L
        root.addCheckpoint("validate_cart")

        val child = client.startSpan("tokenize_card", parent = root)
        assertEquals(root.traceId, child.traceId)
        assertEquals(root.spanId, child.parentSpanId)
        assertNotEquals(root.spanId, child.spanId)
        assertEquals("00-${child.traceId}-${child.spanId}-01", child.traceContext().toTraceparent())

        // Add > 16 checkpoints including blank and > 48 byte names; verify max 16 & UTF-8 bounds.
        for (i in 1..20) {
            monoNow += 5L
            child.addCheckpoint("cp_${i}_${"日".repeat(20)}")
        }
        child.addCheckpoint("   ") // ignored
        monoNow += 10L
        assertTrue(child.end(SpanStatus.ERROR))
        assertFalse(child.end(SpanStatus.OK)) // idempotent

        val childEvent = client.pendingEventsSnapshot().last()
        assertEquals("span", childEvent.kind)
        assertEquals("checkout", childEvent.scene)
        val childPayload = assertValidSpanPayload(childEvent.payloadJson)
        assertEquals(root.traceId, childPayload["trace_id"])
        assertEquals(child.spanId, childPayload["span_id"])
        assertEquals(root.spanId, childPayload["parent_span_id"])
        assertEquals("error", childPayload["status"])
        val childCps = childPayload["checkpoints"] as List<Map<String, Any?>>
        assertEquals(16, childCps.size)

        // End root with cancelled status and verify > 600s duration clamps both duration_ms & checkpoint offset_ms.
        monoNow += 700_000L
        root.addCheckpoint("after_cap")
        assertTrue(root.end("cancelled"))
        val rootEvent = client.pendingEventsSnapshot().last()
        val rootPayload = assertValidSpanPayload(rootEvent.payloadJson)
        assertFalse(rootPayload.containsKey("parent_span_id"))
        assertEquals("cancelled", rootPayload["status"])
        assertEquals(600_000.0, (rootPayload["duration_ms"] as Number).toDouble(), 1e-6)
        val rootAttrs = rootPayload["attributes"] as Map<String, Any?>
        assertEquals(mapOf("payment.method" to "card", "retry_count" to "1"), rootAttrs)
        val rootCps = rootPayload["checkpoints"] as List<Map<String, Any?>>
        assertEquals(2, rootCps.size)
        assertEquals(40.0, (rootCps[0]["offset_ms"] as Number).toDouble(), 1e-6)
        assertEquals(600_000.0, (rootCps[1]["offset_ms"] as Number).toDouble(), 1e-6)
        client.shutdown()
    }

    @Test
    fun stabilityBuildersAttachBoundedPiiScrubbedBreadcrumbs() {
        val client = makeActiveClient()
        client.addBreadcrumb("auth", "login alice@example.com with Bearer superSecretToken123")
        client.addBreadcrumb("ui", "clicked <submit> & saved\nline2")

        // 1. Legacy tombstones must never inherit current-session context
        val dir = Files.createTempDirectory("caliper-tomb-crumbs").toFile()
        try {
            File(dir, "crash.tombstone").writeText(
                """
                mechanism=signal
                exception=SIGSEGV
                timestamp_ms=1763540000100
                scene=checkout
                frame=libengine.so||0x1234|0x7b001234
                """.trimIndent()
            )
            assertEquals(1, NativeTombstoneParser.ingestPendingDir(dir, client))
        } finally {
            dir.deleteRecursively()
        }

        // 2. WebView JS error crash attaches breadcrumbs
        assertTrue(
            CaliperWebViewProbe.ingestMessageJson(
                """{"type":"js_error","url":"https://m.example.com/pay","message":"ReferenceError: x"}""",
                client,
            )
        )

        // 3. External crash & lag bridges attach client + external breadcrumbs within budget
        assertTrue(
            CaliperExternalProbeBridge.ingestExternalCrash(
                client = client,
                source = "xcrash",
                exceptionType = "SIGABRT",
                title = "Abort",
                frames = listOf(ExternalStackFrame(symbol = "0x10", module = "libapp.so")),
                breadcrumbs = listOf("native" to "extra note"),
            )
        )
        assertTrue(
            CaliperExternalProbeBridge.ingestExternalLagOrAnr(
                client = client,
                source = "matrix",
                durationMs = 900L,
                frames = listOf(ExternalStackFrame(symbol = "com.example.Main.run")),
                traceReference = "trace-1",
            )
        )

        val events = client.pendingEventsSnapshot()
        assertEquals(4, events.size)
        assertEquals(null, events.first().sessionId)
        assertFalse(events.first().payloadJson.contains("breadcrumbs"))
        for (ev in events.drop(1)) {
            val payload = TestJsonParser.parseObject(ev.payloadJson)
            val crumbs = payload["breadcrumbs"] as List<Map<String, Any?>>
            assertTrue("expected non-empty breadcrumbs on ${ev.kind}", crumbs.size >= 2)
            assertTrue(crumbs.size <= 200)
            for (c in crumbs) {
                val ts = (c["timestamp_ms"] as Number).toLong()
                val cat = c["category"] as String
                val msg = c["message"] as String
                assertTrue(ts > 0L)
                assertTrue(cat.toByteArray(Charsets.UTF_8).size in 1..32)
                assertTrue(msg.toByteArray(Charsets.UTF_8).size <= 256)
                assertFalse("email must be scrubbed", msg.contains("alice@example.com"))
                assertFalse("bearer token must be scrubbed", msg.contains("superSecretToken123"))
            }
        }
        client.shutdown()
    }

    @Test
    fun jsonEscapingMatchesGoContractForHtmlLineSeparatorsAndChildTraceContext() {
        val tricky = "a<b&c>d\u2028e\u2029f\b\u000C\n\r\t\"\\\u0000\u001f😀"
        val quoted = CaliperJson.quote(tricky)
        val expectedContentBytes = CaliperJson.escapedContentUtf8Bytes(tricky)
        assertEquals(expectedContentBytes + 2, quoted.toByteArray(Charsets.UTF_8).size)
        assertTrue(quoted.contains("\\u003c"))
        assertTrue(quoted.contains("\\u0026"))
        assertTrue(quoted.contains("\\u003e"))
        assertTrue(quoted.contains("\\u2028"))
        assertTrue(quoted.contains("\\u2029"))
        assertTrue(quoted.contains("\\b\\f\\n\\r\\t\\\"\\\\"))
        assertTrue(quoted.contains("\\u0000"))
        assertTrue(quoted.contains("\\u001f"))
        assertEquals(tricky, TestJsonParser.parse(quoted))

        val rootCtx = CaliperTraceContext.newRoot(sampled = true)
        val childCtx = CaliperTraceContext.newChild(rootCtx)
        assertEquals(rootCtx.traceId, childCtx.traceId)
        assertNotEquals(rootCtx.spanId, childCtx.spanId)
        assertTrue(serverSpanIdRegex.matches(childCtx.spanId))
        assertNotEquals("0000000000000000", childCtx.spanId)
    }

    // ---- Authoritative server/internal/protocol/types.go validation mirrors ----

    private fun assertValidStartupPayload(
        json: String,
        expectedLaunchType: String,
        expectedColdStart: Boolean,
        expectedResult: String,
    ): Map<String, Any?> {
        val p = TestJsonParser.parseObject(json)
        val total = (p["total_duration_ms"] as Number).toDouble()
        assertTrue(total.isFinite() && total in 0.0..600_000.0)
        assertEquals(expectedLaunchType, p["launch_type"])
        assertEquals(expectedColdStart, p["cold_start"])
        assertEquals(expectedResult, p["result"])
        assertTrue((p["start_anchor"] as String).isNotEmpty())
        assertTrue((p["end_anchor"] as String).isNotEmpty())
        val nativeMs = (p["native_init_ms"] as? Number)?.toDouble()
        val rtMs = (p["runtime_init_ms"] as? Number)?.toDouble()
        val ffMs = (p["first_frame_ms"] as? Number)?.toDouble()
        assertTrue(CaliperContract.validateStartupStages(total, nativeMs, rtMs, ffMs))
        return p
    }

    private fun assertValidScreenLoadPayload(json: String): Map<String, Any?> {
        val p = TestJsonParser.parseObject(json)
        val screenName = p["screen_name"] as String
        assertTrue(screenName.toByteArray(Charsets.UTF_8).size in 1..64)
        val result = p["result"] as String
        assertTrue(result in setOf("success", "aborted", "timeout"))
        val ttid = (p["ttid_ms"] as? Number)?.toDouble()
        val ttfd = (p["ttfd_ms"] as? Number)?.toDouble()
        if (ttid != null) assertTrue(ttid.isFinite() && ttid in 0.0..600_000.0)
        if (ttfd != null) assertTrue(ttfd.isFinite() && ttfd in 0.0..600_000.0)
        if (result == "success") assertNotNull("ttid_ms required on success", ttid)
        if (ttfd != null) {
            assertNotNull("ttfd_ms requires ttid_ms", ttid)
            assertTrue("ttfd_ms must be >= ttid_ms", ttfd >= ttid!!)
        }
        return p
    }

    private fun assertValidSpanPayload(json: String): Map<String, Any?> {
        val p = TestJsonParser.parseObject(json)
        val traceId = p["trace_id"] as String
        val spanId = p["span_id"] as String
        val parentSpanId = p["parent_span_id"] as? String
        assertTrue(serverTraceIdRegex.matches(traceId) && traceId != "00000000000000000000000000000000")
        assertTrue(serverSpanIdRegex.matches(spanId) && spanId != "0000000000000000")
        if (parentSpanId != null) {
            assertTrue(serverSpanIdRegex.matches(parentSpanId) && parentSpanId != "0000000000000000")
            assertNotEquals(spanId, parentSpanId)
        }
        val name = p["name"] as String
        assertTrue(name.toByteArray(Charsets.UTF_8).size in 1..64)
        val startMs = (p["start_time_ms"] as Number).toLong()
        assertTrue(startMs > 0L)
        val durationMs = (p["duration_ms"] as Number).toDouble()
        assertTrue(durationMs.isFinite() && durationMs in 0.0..600_000.0)
        val status = p["status"] as String
        assertTrue(status in setOf("ok", "error", "cancelled"))
        val attrs = p["attributes"] as? Map<String, Any?>
        if (attrs != null) {
            assertTrue(attrs.size <= 16)
            for ((k, v) in attrs) {
                assertTrue("invalid attr key $k", serverSpanAttrKeyRegex.matches(k))
                assertTrue((v as String).toByteArray(Charsets.UTF_8).size <= 128)
            }
        }
        val cps = p["checkpoints"] as? List<Map<String, Any?>>
        if (cps != null) {
            assertTrue(cps.size <= 16)
            for (cp in cps) {
                val cpName = cp["name"] as String
                val off = (cp["offset_ms"] as Number).toDouble()
                assertTrue(cpName.toByteArray(Charsets.UTF_8).size in 1..48)
                assertTrue(off.isFinite() && off in 0.0..durationMs)
            }
        }
        return p
    }
}
