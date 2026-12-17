package io.caliper.apm

/** Single writer on the frame metrics handler. Each frame belongs to one window only. */
class FluencyTimeline(
    startMs: Long, initialScene: String,
    private val emit: (scene: String, start: Long, end: Long, frames: FluencyWindowAccumulator) -> Unit,
) {
    private var start = startMs
    private var scene = initialScene
    private var frames = FluencyWindowAccumulator()
    private var closed = false

    /**
     * Both Android sources have a budget of at least 8 ms. At or below 12 ms
     * even that minimum cannot trip the strict 1.5x jank test. Read DEADLINE
     * lazily for the other frames, without allocating a supplier per callback.
     */
    inline fun recordAndroidFrame(
        now: Long, currentScene: String, durationNs: Long, usesDeadline: Boolean,
        deadlineNs: () -> Long,
    ) {
        val budgetMs = when {
            !usesDeadline -> 16.67
            durationNs <= 12_000_000L -> 8.0
            else -> (deadlineNs() / 1_000_000.0).coerceAtLeast(8.0)
        }
        record(now, currentScene, durationNs / 1_000_000.0, budgetMs)
    }

    fun record(now: Long, currentScene: String, duration: Double, budget: Double) {
        if (closed) return
        advance(now, currentScene)
        frames.recordFrame(duration, budget)
    }

    /** A stall may precede the first completed frame of a new scene. */
    fun advance(now: Long, currentScene: String) {
        if (!closed && (scene != currentScene || now - start >= INTERVAL)) rotate(now, currentScene)
    }

    fun rotate(now: Long, nextScene: String, finish: Boolean = false) {
        if (closed || now < start) return
        closed = finish
        // A delayed callback after sleep can leave a long idle gap. Do not
        // invent frames or assign the whole gap to the last active window.
        val end = minOf(now, start + INTERVAL)
        if (end > start || frames.frameCount > 0) emit(scene, start, maxOf(end, start + 1), frames)
        frames = FluencyWindowAccumulator()
        start = now
        scene = nextScene
    }

    companion object { const val INTERVAL = 120_000L }
}

/** Strip identifiers and query strings before adding a path to a diagnostic. */
fun safeOperation(path: String): String =
    path.substringBefore('?').substringBefore('#').split('/').joinToString("/") { part ->
        when {
            part.isEmpty() -> ""
            part.length > 32 || part.any { !it.isLetter() && it != '-' && it != '_' } -> ":id"
            else -> part
        }
    }.take(128).ifEmpty { "/" }
