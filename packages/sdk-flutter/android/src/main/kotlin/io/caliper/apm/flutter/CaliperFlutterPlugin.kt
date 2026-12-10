package io.caliper.apm.flutter

import android.app.Application
import android.content.Context
import android.os.Build
import io.caliper.apm.CaliperConfig
import io.caliper.apm.PolicyLease
import io.caliper.apm.ResourceIdentity
import io.caliper.apm.android.CaliperAndroidAgent
import io.caliper.apm.android.CaliperAndroidAgentOptions
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.security.MessageDigest
import java.util.UUID

/**
 * Caliper APM Flutter Android Plugin bridging `dev.caliper.apm/flutter` MethodChannel calls
 * directly onto [CaliperAndroidAgent] and its Native [io.caliper.apm.CaliperClient].
 *
 * Preserves Native-First separation: `sdk-android` retains zero Flutter dependencies, while
 * Flutter apps automatically inherit NDK crash capture, SIGQUIT ANR, ApplicationExitInfo
 * LMK/OOM tracking, PSS/CPU sampling, offline disk spool, and fail-closed circuit breaking.
 */
class CaliperFlutterPlugin : FlutterPlugin, MethodCallHandler {
    private var channel: MethodChannel? = null
    private var applicationContext: Context? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        applicationContext = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        runCatching {
            when (call.method) {
                "initializeNative" -> handleInitializeNative(call, result)
                "setScene" -> {
                    val scene = call.argument<String>("scene") ?: "unknown"
                    CaliperAndroidAgent.setScene(scene)
                    result.success(null)
                }
                "addBreadcrumb" -> {
                    val category = call.argument<String>("category") ?: "custom"
                    val message = call.argument<String>("message") ?: ""
                    if (CaliperAndroidAgent.isInstalled()) {
                        CaliperAndroidAgent.client().addBreadcrumb(category, message)
                    }
                    result.success(null)
                }
                "markRuntimeInitDone" -> {
                    CaliperAndroidAgent.markRuntimeInitDone()
                    result.success(null)
                }
                "markFirstContentFrame" -> {
                    val runtimeInitMs = call.argument<Number>("runtimeInitMs")?.toDouble()
                    CaliperAndroidAgent.markFirstContentFrame(runtimeInitMs)
                    result.success(null)
                }
                "enqueueEvent" -> handleEnqueueEvent(call, result)
                "recordDiagnosticArtifact" -> handleRecordDiagnosticArtifact(call, result)
                "flush" -> {
                    if (CaliperAndroidAgent.isInstalled()) {
                        CaliperAndroidAgent.client().flushAsync()
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }.onFailure {
            // Fail-closed: never crash the Flutter host on telemetry bridge errors.
            result.success(null)
        }
    }

    private fun handleInitializeNative(call: MethodCall, result: Result) {
        val app = applicationContext as? Application
        if (app == null) {
            result.success(null)
            return
        }
        val endpointUrl = call.argument<String>("endpointUrl") ?: ""
        val appId = call.argument<String>("appId") ?: app.packageName
        val env = call.argument<String>("env") ?: "prod"
        val appVersion = call.argument<String>("appVersion") ?: "1.0.0"
        val buildNumber = call.argument<String>("buildNumber") ?: "1"
        val apiKey = call.argument<String>("apiKey")
        val gitSha = call.argument<String>("gitSha")
        val userHash = call.argument<String>("userHash")
        val adapter = call.argument<String>("adapter") ?: "flutter"
        val disableNativeFluency = call.argument<Boolean>("disableNativeFluency") ?: true
        val disableNativeAutoScenes = call.argument<Boolean>("disableNativeAutoScenes") ?: true
        val targets = call.argument<List<String>>("tracePropagationTargets") ?: emptyList()

        if (endpointUrl.isEmpty()) {
            result.success(null)
            return
        }

        val (installSeed, installHash) = loadOrCreateInstallIdentity(app)
        val config = CaliperConfig(
            endpointUrl = endpointUrl,
            apiKey = apiKey,
            resource = ResourceIdentity(
                appId = appId,
                platform = "android",
                env = env,
                appVersion = appVersion,
                buildNumber = buildNumber,
                gitSha = gitSha,
                adapter = adapter,
                sdkName = "caliper-flutter",
                sdkVersion = SDK_VERSION,
                installHash = installHash,
                userHash = userHash,
                osVersion = Build.VERSION.RELEASE,
                deviceModel = Build.MODEL,
            ),
            installSeed = installSeed,
            tracePropagationTargets = targets,
        )
        val options = CaliperAndroidAgentOptions(
            enableAutoFrameMetrics = !disableNativeFluency,
            enableAutoActivityScenes = !disableNativeAutoScenes,
        )
        val bootstrapLease = PolicyLease(
            policyId = "pol-flutter-bootstrap",
            ratePPM = 1_000_000L,
            issuedAtMs = System.currentTimeMillis(),
            leaseTtlMs = 3_600_000L,
            maxEvents24h = 2000,
            enabledCollectors = setOf("startup", "fluency", "resources", "network", "stability", "screen_load", "span"),
        )
        CaliperAndroidAgent.install(
            application = app,
            config = config,
            defaultLease = bootstrapLease,
            options = options,
        )
        result.success(null)
    }

    /**
     * Routes Dart-emitted payloads (`fluency_window`, `network_summary`, `network_transport`,
     * `crash`, `custom_scene`, `screen_load`, `span`, etc.) into Native `CaliperClient`,
     * which owns and attaches `session_id` to every enqueued event.
     */
    private fun handleEnqueueEvent(call: MethodCall, result: Result) {
        if (!CaliperAndroidAgent.isInstalled()) {
            result.success(null)
            return
        }
        val kind = call.argument<String>("kind") ?: ""
        val scene = call.argument<String>("scene")
        val windowId = call.argument<String>("windowId")
        val eventId = call.argument<String>("eventId")?.ifEmpty { null }
        val payloadJson = call.argument<String>("payloadJson") ?: ""
        val bypassArg = call.argument<Boolean>("bypassSampling") ?: false
        if (kind.isEmpty() || payloadJson.isEmpty()) {
            result.success(null)
            return
        }
        val bypass = bypassArg || kind == "crash" || kind == "anr" || kind == "abnormal_exit"
        val client = CaliperAndroidAgent.client()
        client.enqueue(
            kind = kind,
            payloadJson = payloadJson,
            scene = scene?.ifEmpty { null },
            windowId = windowId,
            bypassSampling = bypass,
            eventId = eventId,
        )
        if (bypass) {
            client.flushAsync()
        }
        result.success(null)
    }

    /**
     * Records an opt-in Zero-PII masked crash artifact (`layout_snapshot` or wireframe `screenshot`)
     * into Native `CaliperClient`. Strictly gated by remote policy `diagnostic_artifact` (default OFF).
     */
    private fun handleRecordDiagnosticArtifact(call: MethodCall, result: Result) {
        if (!CaliperAndroidAgent.isInstalled()) {
            result.success(null)
            return
        }
        val client = CaliperAndroidAgent.client()
        if (!client.isCollectorEnabled("diagnostic_artifact")) {
            result.success(null)
            return
        }
        val artifactType = call.argument<String>("artifactType") ?: ""
        val triggerEventId = call.argument<String>("triggerEventId") ?: ""
        val triggerKind = call.argument<String>("triggerKind") ?: "crash"
        val contentType = call.argument<String>("contentType") ?: ""
        val bytes = call.argument<ByteArray>("bytes")
        val widthPx = call.argument<Number>("widthPx")?.toInt()
        val heightPx = call.argument<Number>("heightPx")?.toInt()
        val scene = call.argument<String>("scene")
        if (artifactType.isEmpty() ||
            triggerEventId.isEmpty() ||
            contentType.isEmpty() ||
            bytes == null ||
            bytes.isEmpty() ||
            bytes.size > MAX_ARTIFACT_BYTES
        ) {
            result.success(null)
            return
        }
        client.recordMaskedArtifact(
            artifactType = artifactType,
            triggerEventId = triggerEventId,
            triggerKind = triggerKind,
            contentType = contentType,
            bytes = bytes,
            widthPx = widthPx,
            heightPx = heightPx,
            scene = scene?.ifEmpty { null },
            requirePolicyEnabled = true,
        )
        result.success(null)
    }

    private fun loadOrCreateInstallIdentity(context: Context): Pair<String, String> {
        val prefs = context.getSharedPreferences("caliper_flutter_id", Context.MODE_PRIVATE)
        val seed = prefs.getString("install_seed", null) ?: UUID.randomUUID().toString().also {
            prefs.edit().putString("install_seed", it).apply()
        }
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(seed.toByteArray(Charsets.UTF_8))
            .take(16)
            .joinToString("") { "%02x".format(it) }
        return seed to digest
    }

    companion object {
        const val CHANNEL_NAME = "dev.caliper.apm/flutter"
        const val SDK_VERSION = "1.11.0"
        private const val MAX_ARTIFACT_BYTES = 2 * 1024 * 1024
    }
}
