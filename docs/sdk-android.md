# Android Native SDK Integration Guide (`packages/sdk-android`)

> Current working tree · [Collection and gate migration](release-safety.md). Installed agents refresh the collector policy automatically. Logical network outcomes and full display require explicit app signals. Historical device numbers apply only to the builds named in the report.

`caliper-core` and `caliper-android` are **100% Pure Kotlin / Android SDK** with **zero React Native or heavy third-party dependencies**.

The [power and thermal integration guide](power.md#android) covers the opt-in source preview, policy switch, measurement limits and verification. These new APIs are absent from the published 1.12.1 package.

---

## 1. Quickstart (`Application.onCreate`)

Use one distribution per build. The [original ZIP](https://github.com/caliper-apm/caliper/releases/tag/v1.12.1) uses the old Maven group. With Central, keep `io.caliper.apm` as the Kotlin import prefix and use `io.github.caliper-apm` for dependencies and plugins. For Gradle plugins include `mavenCentral()` in `pluginManagement.repositories`.

For Maven Central, add `mavenCentral()` to the repositories in your settings and use the following coordinate in your Android module (minSdk 26).

```kotlin
dependencies {
    implementation("io.github.caliper-apm:caliper-android:1.12.1")
}
```

To try the [standalone app](../examples/first-event/android), start `./scripts/first-event.sh` and run `./scripts/try-android.sh` in a second terminal. [First event](first-event.md#android) covers prerequisites and the startup count check. For your own **debug build**, stop the sample collector with Ctrl+C before switching to a different app ID. In the repo root start `./scripts/first-event.sh com.example.shop` with your actual debug package name. Check `adb reverse --list` first. If device port 8088 is free, run `adb reverse --no-rebind tcp:8088 tcp:8088`. Remove only the mapping you created after the test.

Give the app `android.permission.INTERNET`. Register your application class and reference a loopback-only network policy in the [debug manifest](../examples/first-event/android/src/debug/AndroidManifest.xml). Copy [caliper_debug.xml](../examples/first-event/android/src/debug/res/xml/caliper_debug.xml) into `src/debug/res/xml`. For an existing Application, merge the example into its startup code and keep the local configuration in the debug source set.

```kotlin
import android.app.Application
import android.os.Build
import io.caliper.apm.CaliperConfig
import io.caliper.apm.ResourceIdentity
import io.caliper.apm.android.CaliperAndroidAgent
import java.util.UUID

class FirstApp : Application() {
    override fun onCreate() {
        super.onCreate()
        val prefs = getSharedPreferences("caliper-debug", MODE_PRIVATE)
        val installation = prefs.getString("installation", null)
            ?: UUID.randomUUID().toString().replace("-", "").also {
                prefs.edit().putString("installation", it).apply()
            }
        val identity = ResourceIdentity(
            appId = packageName, env = "dev", appVersion = "1.0", buildNumber = "1",
            installHash = installation, deviceModel = Build.MODEL,
            osVersion = "Android " + Build.VERSION.RELEASE,
        )
        CaliperAndroidAgent.install(this, CaliperConfig(
            endpointUrl = "http://127.0.0.1:8088", resource = identity,
        ))
    }
}
```

Mark the first meaningful content in the launch Activity after attaching its view.

```kotlin
window.decorView.post { CaliperAndroidAgent.markFirstContentFrame() }
```

Open the printed Android URL and look for **Events received**. The sample uses version `1.0` and build `1`. Set the real version and build for your app, retain the installation ID across launches and keep the SDK version supplied by Maven Central. For deployment, use your own HTTPS endpoint, explicit environment, credentials and sampling policy. The original GitHub release ZIP used the older Maven group `io.caliper.apm`. Choose one distribution per build.

---

## 2. What `CaliperAndroidAgent` Instruments Automatically

| Domain | Mechanism | Zero-Lie Guarantee |
|---|---|---|
| **Startup (`cold`/`warm`/`hot`)** | `Process.getStartElapsedRealtime()` -> `Application.onCreate` -> `markFirstContentFrame()` (cold) + Activity lifecycle foreground/background tracker (warm/hot) | Single monotonic anchor; `native_init + runtime + first_frame <= total`; `warm`/`hot` emitted with `cold_start=false` and explicit `launch_type` |
| **Session & Breadcrumbs** | `CaliperSessionManager` (lowercase UUIDv4 `session_id`, 30-min background inactivity rotation) + 200-entry `BreadcrumbRingBuffer` | Monotonic clock rotation; PII-scrubbed; normalized UTF-8 bounds (`category <= 32 B`, `message <= 256 B`) & exact 32 KiB attachment cap on `crash`/`anr`/`abnormal_exit` |
| **Screen Load (TTID/TTFD)** | `CaliperScreenLoadTracker` auto-wired on Activity create -> first frame (`enableAutoScreenLoad`), optional `reportFullyDrawn()` | `ttfd_ms` never imputed; explicit `aborted` and 30 s `timeout` outcomes |
| **Fluency** | `Window.OnFrameMetricsAvailableListener` on background `HandlerThread` | API 31+ `FrameMetrics.DEADLINE` strictly separated from API 26–30 `heuristic`; zero-frame windows isolated |
| **Crashes & Abnormal Exits** | Chained `UncaughtExceptionHandler` + **NDK C++ Signal Handler** (`libcaliper_native.so`: `sigaltstack`, `SIGSEGV`/`SIGABRT`/`SIGBUS`/`SIGFPE`/`SIGILL`, `_Unwind_Backtrace` + `/proc/self/maps` relative offsets) + API 30+ `ApplicationExitInfo` | Never swallows existing handlers; zero-malloc POSIX tombstone feeds directly into server `native_elf` DWARF symbolicator |
| **ANR / Watchdog / Looper** | **NDK `SIGQUIT` ANR Interceptor** (forwards to ART Signal Catcher) + **Main-Thread `Looper` Message-Dispatch Latency & History Tracer** (`CaliperLooperMonitor`) + `CaliperWatchdog` (1000 ms poll) | Captures blocking `Handler`/`Runnable` + 20-message `MessageQueue` history without reflection or blocking UI |
| **Memory & CPU** | `Debug.MemoryInfo.totalPss` (`android_pss_kib`) + process CPU sampling | Explicit `memory_kind` tag prevents cross-platform confusion |
| **Offline Durability** | Bounded FIFO `CaliperDiskQueue` + exponential backoff circuit breaker | Drops oldest when byte cap exceeded; never OOMs or loops forever |
| **Remote Logs** | `CaliperDiagnosticRingLog` (automatic email/phone/token PII scrubbing) + `CaliperRemoteLogAgent` | Pulls bounded logs only when authorized task exists |

---

## 3. Custom Multi-Stage Business Journeys

Instrument critical user flows (e.g., feed load, checkout, article open) with ordered stages:

```kotlin
CaliperAndroidAgent.client().recordCustomJourney(
    journeyName = "article_open_to_readable",
    status = "success",
    durationMs = 312.0,
    stages = listOf(
        "cache_lookup" to 18.0,
        "api_fetch" to 184.0,
        "layout_render" to 110.0,
    ),
    scene = "streaming_reader",
)
```

---

## 3.5 Session Context, Breadcrumbs, Screen Load (TTID/TTFD) & Generic Spans (v1.12 · M2)

Every enqueued event automatically carries the active lowercase UUIDv4 `session_id` (rotated on process start and after `>= 30 min` in background using a monotonic clock). Stability events (`crash`, `anr`, `abnormal_exit`) attach up to 200 chronological breadcrumbs capped to 32 KiB serialized JSON.

```kotlin
// 1. Inspect active session or append custom breadcrumbs (auto PII-scrubbed):
val sessionId = CaliperAndroidAgent.currentSessionId()
CaliperAndroidAgent.addBreadcrumb("checkout", "clicked pay button")

// 2. Track screen load with optional Time to Full Display (TTFD):
val trace = CaliperAndroidAgent.startScreenLoad("ArticleDetail", expectFullDisplay = true)
// For a manually started route, signal both milestones on the same handle.
fun onArticleFirstFrame() { trace?.markFirstFrame() }
fun onArticleContentReady() { trace?.reportFullyDrawn() }
// If the user leaves before first frame, call trace?.abort() (emits result="aborted").
// No first frame within 30 s emits result="timeout".

// 3. Emit generic parent/child spans reusing W3C trace_id / span_id:
val root = CaliperAndroidAgent.startSpan("checkout_submit", scene = "checkout")
root?.setAttribute("payment.method", "card")
root?.addCheckpoint("cart_validated")

val child = CaliperAndroidAgent.startSpan("tokenize_card", parent = root)
// ... work ...
child?.end("ok")
root?.end("ok")
```

### Cost and fidelity of frame and message collection

The frame listener counts every valid callback and uses the shared 19 duration buckets. On API 31 and later, a frame of at most 12 ms cannot exceed the strict 1.5× jank threshold with the 8 ms minimum budget. Only longer frames need to read `FrameMetrics.DEADLINE`. On older supported Android versions the budget remains 16.67 ms. Window boundaries, empty-window handling and stall attribution are unchanged.

The Looper tracker retains up to 20 dispatch start lines by default. Each line is capped at 2,048 UTF-16 code units with its beginning and final 64 units preserved for unusually large callback descriptions. Keep sensitive data out of custom Handler and Runnable string representations. Normal dispatches reuse the platform string and primitive timing slots. Slow dispatches freeze the last eight entries for background decoding. Watchdog and SIGQUIT readers request the latest six and eight entries respectively. The default 700 ms slow-message threshold and optional thread CPU timing are independent of this optimization.

> **Verification Status (`AGENTS.md` §4):**
> - `caliper-core` (session manager, 200-item/32 KiB breadcrumb buffer & exact Go-JSON budgeting, `launch_type` classifier/tracker, `screen_load`, generic `span`, batch `session_id` encoding): **Implemented + Contract-Verified** (JVM unit tests + shared `session_context` golden vectors in `packages/sdk-core/fixtures/contract-vectors.json`).
> - `caliper-android` lifecycle wiring (`CaliperAndroidAgent`, `CaliperLooperMonitor`, `CaliperNativeBridge`): compiled with `-PwithAndroid=true` and exercised in a minified ARM64 Release app on the Android 16 emulator. This preflight covers the Android client under a synthetic workload.
> - **E2E-Verified** and **Benchmark-Verified** (physical-device Release OFF-vs-ON check for v1.12 collectors): **pending**.

---

## 4. Zero-Boilerplate ASM Auto-Instrumentation & R8/NDK Symbol Upload

Run Gradle on JDK 21 for the two 1.12.1 plugins below. The basic SDK sample also works with JDK 17. For Maven Central, include `mavenCentral()` in `pluginManagement.repositories`. For a composite build from [`packages/gradle-plugin`](../packages/gradle-plugin), omit the plugin versions.

```kotlin
plugins {
    id("io.github.caliper-apm.symbols") version "1.12.1"
    id("io.github.caliper-apm.autoinstrument") version "1.12.1"
}

caliperAutoInstrument {
    enabled.set(true)
    instrumentOkHttp.set(true)       // Auto-hooks OkHttpClient.Builder.build() -> W3C traceparent + DNS/TCP/TLS/TTFB waterfall
    instrumentCaliperTrace.set(true) // Auto-wraps @CaliperTrace methods (normal + exception exits)
    includePackages.set(listOf("com.example.app"))
}

caliperSymbols {
    serverUrl.set("https://apm.example.com")
    apiKey.set(providers.environmentVariable("CALIPER_API_KEY"))
    appId.set("com.example.app")
    env.set("prod")
    appVersion.set("1.1.0")
    buildNumber.set("110")
    r8MappingFile.set(layout.buildDirectory.file("outputs/mapping/release/mapping.txt"))
    dryRun.set(true)
}
```

With R8 enabled, run `./gradlew :app:assembleRelease && ./gradlew :app:caliperUploadSymbols`. Use separate Gradle invocations so that the mapping file exists before the upload task starts. Adjust the task and file path for your variant. Set the actual app ID, version and build. A dry run validates local inputs and prints a simulated HTTP 200 without sending the file. Set `dryRun` to `false` only after verifying the server and credentials for an authorized upload.

Annotate critical business methods with `@CaliperTrace("checkout_flow", scene = "checkout")` for zero-boilerplate `custom_scene` telemetry, and attach `CaliperWebViewBridge.attach(webView, client)` + `CaliperThermalMonitor.captureAndRecord(ctx, client)` as needed (`CaliperDiskMonitor.scheduleDailyAuditAsync` is already wired inside `CaliperAndroidAgent.install`).

For apps shipping C/C++ JNI libraries, upload unstripped NDK ELF `.so` binaries directly (`--kind native_elf`) — Caliper extracts `.note.gnu.build-id`, parses DWARF line/function/inline tables + ELF symtabs in pure Go, and demangles Itanium C++ frames automatically:

```bash
caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform android --version 1.6.0 --build 160 \
  --kind native_elf --file app/build/intermediates/merged_native_libs/release/out/lib/arm64-v8a/libengine.so
```

---

## 4b. Opt-In Masked Crash / ANR Diagnostic Artifacts (Default OFF)

Caliper supports optional post-crash and post-ANR **Zero-PII** layout snapshots (`caliper.layout_snapshot.v1`) and masked wireframe PNG screenshots (`image/png`) without ever reading raw `TextView.text`, `contentDescription`, or framebuffer pixels:

```kotlin
CaliperAndroidAgent.install(
    application = this,
    config = config,
    options = CaliperAndroidAgentOptions(
        enableCrashDiagnosticArtifacts = true, // default is false
    ),
)
```

Capture activates **only** when BOTH `enableCrashDiagnosticArtifacts = true` locally AND the active remote `/v1/policy` lease includes `"diagnostic_artifact"` in `enabled_collectors` (default OFF). Artifacts are strictly bounded (`maxDepth = 12`, `maxNodes = 128`, `<= 2 MiB`), spooled to disk alongside offline batches (`spoolDir/artifacts`, cap 8 files), and uploaded via `POST /v1/diagnostics/artifacts/{event_id}/upload` with SHA-256 verification right after `/v1/ingest` succeeds.

---

## 5. Verified Physical-Device Release Overhead

Measured on **`vivo V2343A` (Snapdragon 6 Gen 1, Android 14 / API 34, Release AOT `-m speed`)** — full report in [`benchmarks/REPORT.md`](../benchmarks/REPORT.md):
- Cold Start Overhead (`n=20`): **`+6.0 ms` P50 / `-1 ms` P95** (gate ≤ 15 ms)
- 15-Fling Scroll Fluency (`gfxinfo`): **`+0.00%` jank** (0 / 518 jank frames)
- Resident Memory (`TOTAL PSS`): **`+2.67 MiB`** (gate ≤ 4 MiB)
- Release APK Binary Size (pre-R8): **`+28.0 KiB`** (gate < 300 KB)
- Self-Induced Crashes: **`0 / 26`**
