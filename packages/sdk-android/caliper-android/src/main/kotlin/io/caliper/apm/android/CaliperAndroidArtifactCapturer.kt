package io.caliper.apm.android

import android.app.Activity
import android.view.View
import android.view.ViewGroup
import io.caliper.apm.CaliperClient
import io.caliper.apm.CaliperDiagnosticArtifactBuilder
import io.caliper.apm.CaliperLayoutNode

/**
 * Pure-Native, Zero-PII post-crash / post-ANR Android view hierarchy & wireframe artifact capturer.
 *
 * Uses strictly public Android APIs (`Activity.window?.decorView`, `ViewGroup`,
 * `View.getLocationInWindow`, `View.resources.getResourceEntryName`) inside `runCatching`.
 * Never reads `TextView.text`, `contentDescription`, or framebuffer pixels (`Bitmap`/`PixelCopy`).
 */
object CaliperAndroidArtifactCapturer {
    data class LayoutSnapshotCapture(
        val root: CaliperLayoutNode,
        val viewportWidth: Int,
        val viewportHeight: Int,
    )

    /**
     * Captures a sanitized [CaliperLayoutNode] snapshot from the foreground [activity] using
     * geometry, class names, and resource entry names only. Returns `null` if unavailable.
     */
    @JvmStatic
    @JvmOverloads
    fun snapshotActivityLayout(
        activity: Activity?,
        maxDepth: Int = CaliperDiagnosticArtifactBuilder.MAX_DEPTH,
        maxNodes: Int = CaliperDiagnosticArtifactBuilder.MAX_NODES,
    ): LayoutSnapshotCapture? {
        if (activity == null) return null
        return runCatching {
            if (activity.isDestroyed) return null
            val decorView = activity.window?.decorView ?: return null
            val vpW = decorView.width
            val vpH = decorView.height
            if (vpW <= 0 || vpH <= 0) return null

            val safeMaxDepth = maxDepth.coerceAtLeast(0)
            val safeMaxNodes = maxNodes.coerceAtLeast(1)
            val visited = intArrayOf(0)
            val locationScratch = IntArray(2)
            val rawRoot = walkView(
                view = decorView,
                depth = 0,
                maxDepth = safeMaxDepth,
                maxNodes = safeMaxNodes,
                visited = visited,
                locationScratch = locationScratch,
            ) ?: return null

            val sanitized = CaliperDiagnosticArtifactBuilder.sanitizeTree(
                root = rawRoot,
                maxDepth = safeMaxDepth,
                maxNodes = safeMaxNodes,
            )
            LayoutSnapshotCapture(
                root = sanitized,
                viewportWidth = vpW,
                viewportHeight = vpH,
            )
        }.getOrNull()
    }

    /**
     * Captures BOTH a `layout_snapshot` (`application/json`, `caliper.layout_snapshot.v1`) and a
     * masked wireframe `screenshot` (`image/png`) strictly from sanitized [CaliperLayoutNode] bounds
     * and enqueues them via [CaliperClient.recordMaskedArtifact].
     *
     * No-op if [activity] is null or the remote policy lease does not enable `"diagnostic_artifact"`.
     */
    @JvmStatic
    fun captureAndEnqueue(
        activity: Activity?,
        client: CaliperClient,
        triggerEventId: String,
        triggerKind: String,
        scene: String,
    ) {
        if (activity == null) return
        if (!client.isCollectorEnabled("diagnostic_artifact")) return
        runCatching {
            val capture = snapshotActivityLayout(activity) ?: return
            val safeScene = scene.trim().ifEmpty { activity.javaClass.simpleName }

            val layoutJsonBytes = CaliperDiagnosticArtifactBuilder.encodeLayoutSnapshotJson(
                screen = safeScene,
                viewportWidth = capture.viewportWidth,
                viewportHeight = capture.viewportHeight,
                root = capture.root,
            )
            client.recordMaskedArtifact(
                artifactType = "layout_snapshot",
                triggerEventId = triggerEventId,
                triggerKind = triggerKind,
                contentType = "application/json",
                bytes = layoutJsonBytes,
                widthPx = capture.viewportWidth.coerceIn(0, CaliperDiagnosticArtifactBuilder.MAX_DIMENSION_PX),
                heightPx = capture.viewportHeight.coerceIn(0, CaliperDiagnosticArtifactBuilder.MAX_DIMENSION_PX),
                scene = safeScene,
                requirePolicyEnabled = true,
            )

            val (pngBytes, pngWidth, pngHeight) = CaliperDiagnosticArtifactBuilder.renderMaskedWireframePng(
                viewportWidth = capture.viewportWidth,
                viewportHeight = capture.viewportHeight,
                root = capture.root,
            )
            client.recordMaskedArtifact(
                artifactType = "screenshot",
                triggerEventId = triggerEventId,
                triggerKind = triggerKind,
                contentType = "image/png",
                bytes = pngBytes,
                widthPx = pngWidth,
                heightPx = pngHeight,
                scene = safeScene,
                requirePolicyEnabled = true,
            )
        }
    }

    private fun walkView(
        view: View,
        depth: Int,
        maxDepth: Int,
        maxNodes: Int,
        visited: IntArray,
        locationScratch: IntArray,
    ): CaliperLayoutNode? {
        if (visited[0] >= maxNodes) return null
        val visible = runCatching { view.visibility == View.VISIBLE }.getOrDefault(false)
        if (!visible) return null
        visited[0] += 1

        locationScratch[0] = 0
        locationScratch[1] = 0
        runCatching { view.getLocationInWindow(locationScratch) }
        val left = locationScratch[0]
        val top = locationScratch[1]
        val width = runCatching { view.width.coerceAtLeast(0) }.getOrDefault(0)
        val height = runCatching { view.height.coerceAtLeast(0) }.getOrDefault(0)
        val right = left + width
        val bottom = top + height

        val className = view.javaClass.name
        val resIdName = if (view.id != View.NO_ID) {
            runCatching { view.resources?.getResourceEntryName(view.id) }.getOrNull()
        } else {
            null
        }
        val masked = CaliperDiagnosticArtifactBuilder.isSensitiveViewClass(className)

        val children = if (view is ViewGroup && depth < maxDepth && visited[0] < maxNodes) {
            val childCount = runCatching { view.childCount }.getOrDefault(0).coerceAtLeast(0)
            val list = ArrayList<CaliperLayoutNode>(childCount.coerceAtMost(maxNodes - visited[0]))
            for (i in 0 until childCount) {
                if (visited[0] >= maxNodes) break
                val child = runCatching { view.getChildAt(i) }.getOrNull() ?: continue
                val childNode = walkView(
                    view = child,
                    depth = depth + 1,
                    maxDepth = maxDepth,
                    maxNodes = maxNodes,
                    visited = visited,
                    locationScratch = locationScratch,
                )
                if (childNode != null) {
                    list.add(childNode)
                }
            }
            list
        } else {
            emptyList()
        }

        return CaliperLayoutNode(
            className = className,
            id = resIdName,
            bounds = intArrayOf(left, top, right, bottom),
            masked = masked,
            children = children,
        )
    }
}
