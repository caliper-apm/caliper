package io.caliper.apm

import org.junit.Assert.*
import org.junit.Test
import java.util.Random
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

class CollectorHotPathTest {
    private val finish = "<<<<< Finished to Handler (Reader) {abc} task"
    private fun start(i: Int) = ">>>>> Dispatching to Handler (Handler$i) {abc} task:child$i: $i"

    @Test fun deferredSlowDispatchSurvivesWrapAndRespectsSnapshotLimit() {
        val tracker = LooperDispatchTracker(slowThresholdMs = 10, maxHistory = 4)
        var saved: LooperDispatchTracker.SlowDispatch? = null
        for (i in 0..50) {
            val time = i * 100L
            assertNull(tracker.recordPrinterLine(start(i), time, 3))
            val duration = if (i == 9) 10L else 9L
            val record = tracker.recordPrinterLine(finish, time + duration, 3)
            if (i == 9) saved = record else assertNull(record)
        }
        val slow = checkNotNull(saved)
        assertEquals(LooperMessageRecord("Handler9", "task:child9", "9", 10, 910), slow.message())
        assertEquals(listOf("7","8","9"), slow.history().map { it.what })
        assertEquals(listOf("47","48","49","50"), tracker.snapshotHistory().map { it.what })
        assertEquals(listOf("49","50"), tracker.snapshotHistory(2).map { it.what })
        assertTrue(tracker.snapshotHistory(0).isEmpty())
    }

    @Test fun zeroHistoryStillReportsCurrentAndSlowMessages() {
        val slow = mutableListOf<LooperMessageRecord>()
        val tracker = LooperDispatchTracker(5, 0) { event, history ->
            assertTrue(history.isEmpty())
            slow.add(event)
        }
        tracker.onPrinterLine(finish, 0)
        tracker.onPrinterLine(start(1), 0)
        tracker.onPrinterLine("unexpected", 1)
        assertEquals(1L, tracker.currentInFlight(1)?.elapsedMs)
        tracker.onPrinterLine(finish, 5)
        tracker.onPrinterLine(finish, 6)
        assertEquals(5L, slow.single().durationMs)
        assertNull(tracker.currentInFlight(7))
        assertTrue(tracker.snapshotHistory().isEmpty())
    }

    @Test fun malformedAndOversizedMessagesAreBounded() {
        val tracker = LooperDispatchTracker(maxHistory = 2)
        tracker.onPrinterLine(">>>>> Dispatching to ???", 100)
        tracker.onPrinterLine(finish, 90)
        assertEquals(LooperMessageRecord("Handler", "null", "0", 0, 90), tracker.snapshotHistory().single())
        tracker.onPrinterLine(">>>>> Dispatching to Handler (Long) {a} " + "x".repeat(100_000) + ": 42", 200)
        val msg = checkNotNull(tracker.currentInFlight(220))
        assertEquals("42", msg.what)
        assertEquals("Long", msg.target)
        assertTrue(msg.callback.length < 2048)
        tracker.onPrinterLine(finish, 240)
        assertEquals(msg.callback, tracker.snapshotHistory(1).single().callback)
    }

    @Test fun watchdogReadsConsistentMessageAndHistoryDuringConcurrentDispatches() {
        val tracker = LooperDispatchTracker()
        val done = AtomicBoolean()
        val writer = thread {
            try {
                repeat(25_000) { i ->
                    tracker.onPrinterLine(start(i), i * 10L)
                    tracker.onPrinterLine(finish, i * 10L + 1)
                }
            } finally { done.set(true) }
        }
        do {
            tracker.currentInFlight(300_000L)?.let {
                assertEquals("Handler" + it.what, it.target)
                assertEquals(it.what.toLong() * 10L, it.startedAtMs)
            }
            val tail = tracker.snapshotHistory(6)
            assertTrue(tail.size <= 6)
            for (event in tail) {
                assertEquals("task:child" + event.what, event.callback)
                assertEquals(event.what.toLong() * 10L + 1L, event.endedAtMs)
            }
        } while (!done.get())
        writer.join()
        assertEquals("24999", tracker.snapshotHistory().last().what)
    }

    @Test fun androidFastPathMatchesStrictThresholdsAndAllHistogramEdges() {
        val random = Random(42)
        val boundaries = (CaliperContract.DURATION_BOUNDS_MS.map { (it * 1e6).toLong() } +
            listOf(0L,12_000_000L,24_000_000L,25_005_000L,50_010_000L))
            .flatMap { listOf(it-1L,it,it+1L) }
        for (useDeadline in listOf(true, false)) {
            var reads = 0
            var expectedReads = 0
            var n = 0L
            var jank = 0L
            var severe = 0L
            val hist = LongArray(19)
            var result: FluencyWindowAccumulator? = null
            val timeline = FluencyTimeline(0L, "feed") { _, _, _, frames -> result = frames }
            fun add(ns: Long, deadline: Long) {
                timeline.recordAndroidFrame(1, "feed", ns, useDeadline) { reads++; deadline }
                if (useDeadline && ns > 12_000_000L) expectedReads++
                if (ns < 0) return
                val ms = ns / 1_000_000.0
                val budget = if (useDeadline) (deadline / 1_000_000.0).coerceAtLeast(8.0) else 16.67
                hist[CaliperContract.durationBucketIndex(ms)]++
                n++
                if (ms > budget * 1.5) jank++
                if (ms > budget * 3) severe++
            }
            for (deadline in listOf(-1L, 8_000_000L, 8_333_333L, 16_670_000L, 33_333_333L)) {
                for (ns in boundaries) add(ns, deadline)
            }
            repeat(20_000) { add(random.nextInt(90_000_000).toLong(), random.nextInt(35_000_000).toLong()) }
            timeline.rotate(1000L, "feed", finish = true)
            val frames = checkNotNull(result)
            assertEquals(expectedReads, reads)
            assertEquals(n, frames.frameCount)
            assertEquals(jank, frames.jankFrameCount)
            assertEquals(severe, frames.severeJankFrameCount)
            assertArrayEquals(hist, frames.frameDurationBuckets)
        }
    }
}
