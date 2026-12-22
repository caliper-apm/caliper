<div align="center">

# Caliper APM

**Open-source, self-hosted mobile performance monitoring for Android, iOS, React Native and Flutter.**

Did scrolling get worse after a release? Compare the same screen across versions, inspect a main-thread stack from a stall, and check whether the fix helped.

**[Trace a stall](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=scroll)** · [First SDK event](docs/first-event.md) · [Self-host](docs/self-hosting.md)

[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)

**English** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

## Why did the home feed stutter?

In [14 days of simulated Android traffic](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=scroll), the share of janky frames on `home_feed` fell from **3.73% in 1.1.0 to 1.55% in 1.2.0** using `android_frame_metrics_deadline` for both versions. A stall sample points to `FeedImageDecoder.kt:92`. Check whether decoding blocks the main thread during row binding. [Inspect the iOS stack](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=scroll&platform=ios).

The online demo is a read-only snapshot aggregated from events sent through `/v1/ingest`. [Run locally](#local-demo) to analyze your app.

## Install an SDK

| Platform | Get 1.12.1 | Confirm delivery |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) · `implementation("io.github.caliper-apm:caliper-android:1.12.1")` | API 26+ · start the debug app |
| [iOS](docs/sdk-ios.md) | SwiftPM · `https://github.com/caliper-apm/caliper.git` · exact `1.12.1` · `CaliperSDK` | iOS 15+ · check startup |
| [Flutter](docs/sdk-flutter.md) | `flutter pub add caliper_flutter:1.12.1` | Configure native dependencies, filter by Flutter |
| [React Native](docs/sdk-react-native.md) | [Release archive](docs/sdk-react-native.md#2-typescript-setup) · npm pending | Register the native bridge, rebuild and send a JS screen event |

> **iOS warning for 1.12.1.** The app can crash when React Native (RN) creates the bridge with Objective-C `init`. Flutter's SwiftPM manifest omits `FlutterFramework`. CocoaPods requires a local `CaliperSDK` pod. The [1.12.2 fixes](docs/adapter-candidate-1.12.2.md) are unreleased. Both adapters still need verification in full iOS host apps.

For Android, use `resolveNativeBridge(ReactNative)` and confirm a new `rn_smoke` event in RN. For Flutter, check the startup count with `--adapter flutter`.

Review the [Flutter and RN archive notice](docs/sdk-publishing.md#distribution-record-for-1121). The [prefetch example](docs/impact.md#english) and new [power collectors](docs/power.md#english) need source builds. [Check the evidence](#sdk-status).

[Android emulator quickstart](docs/first-event.md#android) · [iOS Simulator quickstart](docs/first-event.md#ios) · [Flutter example](packages/sdk-flutter/example/main.dart)

<a id="local-demo"></a>
<a id="1-minute-local-quickstart"></a>

## Run locally

Use Bash, Go 1.23+, Node.js 22.13+ and npm. The first-event checks also use Python 3.9+. Clone the repository and choose a starting point.

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

**Send your first event.** Run `./scripts/first-event.sh` and leave it running. Choose a setup page ([Android](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=en) · [iOS](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=en)). Check that it shows `dev.caliper.first` in `dev`. In another terminal run the matching [example](docs/first-event.md). After **Events received** appears, select **View startup samples** to confirm the new startup. This loopback collector starts empty with 100% sampling for the selected app in `dev`.

**Run the full demo.** Stop the first-event collector. From the repository root, run `CALIPER_DATA_DIR="$(mktemp -d)" CALIPER_CLEAN_DATA=0 ./scripts/dev-quickstart.sh` to seed a fresh temporary directory. Inspect the image cache on the [local dashboard](http://127.0.0.1:8080/?lang=en&tour=memory) or run `node scripts/investigate-power.mjs --platform ios` in another terminal. For `docker compose up --build`, check the [ports and storage](docs/self-hosting.md#demo-isolation) first.

<a id="ai-native-debugging-24-tool-audited-mcp-server"></a>

With Android native data and baseline `1.0.0`, the simulated [release check](docs/release-safety.md) blocks `1.1.0` and passes `1.2.0` across multiple metrics. [Inspect a crash](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=crash) or [repeat the investigation with MCP](docs/mcp.md).

<details>
<summary>More examples and optional command-line release checks</summary>

[Crash timeline](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=crash) · [Flutter frame stages](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=flutter) · [Release checks](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=release) · [Local experiment](examples/crash-rollout)

After running the quickstart script, open a second terminal and run the following command.

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

Expect `BLOCK` (exit 2). Replace `--candidate 1.1.0` with `--candidate 1.2.0` for `PASS` (exit 0). Keep `--adapter native`. Combining different frame algorithms yields `GATED` (exit 3) on the fixed build.

</details>

## Investigate your own app

- **Find the screens that stutter.** Use [Android](docs/sdk-android.md) and [iOS](docs/sdk-ios.md) independently. Filter by scene, device and version. When available, inspect a main-thread stack sampled in the same window. Look for JS long tasks in [React Native](docs/sdk-react-native.md) or separate UI and Raster delays in [Flutter](docs/sdk-flutter.md). Each frame algorithm has its own rate.
- **Break down wait time.** Compare first and full display. Inspect DNS, TCP, TLS and time to first byte. [Mark content readiness and custom journeys](docs/release-safety.md#sdk-接入与核对) to track stages such as JSON decoding, image prefetch and list updates.
- **Check resource costs.** Compare CPU and memory with frame timing by scene. Follow a [retainer path from a heap summary](docs/first-event.md#heap-probe) supplied by an existing probe. The SDK does not scan the entire heap by default.
- **Verify the improvement.** Compare versions using the same scene and frame algorithm. [Release checks](docs/release-safety.md) also check distinct installs and sampling policies. See the [device benchmarks and tested builds](benchmarks/REPORT.md).

[Try your own debug build and report back](https://github.com/caliper-apm/caliper/discussions/1)

<details>
<summary><strong>Expand: Gradle ASM9/R8, Android debugging context (breadcrumbs / TTID-TTFD / spans) & CI Gate / Symbol Upload</strong></summary>

**Android instrumentation and R8 symbol checks**

Include `mavenCentral()` in `pluginManagement.repositories` in `settings.gradle.kts`. Merge the following into the app module's `build.gradle.kts`. Match the app ID, version, build number, package prefix and mapping path to the actual artifact.
```kotlin
plugins {
    id("io.github.caliper-apm.autoinstrument") version "1.12.1"
    id("io.github.caliper-apm.symbols") version "1.12.1"
}
caliperAutoInstrument {
    enabled.set(true)
    instrumentOkHttp.set(true)       // Auto-hooks OkHttpClient.Builder -> waterfall + W3C traceparent
    instrumentCaliperTrace.set(true) // Auto-times @CaliperTrace methods
    includePackages.set(listOf("com.example.app"))
}
caliperSymbols {
    serverUrl.set("https://apm.example.com")
    apiKey.set(providers.environmentVariable("CALIPER_API_KEY"))
    appId.set("com.example.app")
    appVersion.set("1.1.0")
    buildNumber.set("110")
    r8MappingFile.set(layout.buildDirectory.file("outputs/mapping/release/mapping.txt"))
    dryRun.set(true)
}
```

Use JDK 21 for these Gradle plugins. With R8 enabled, run `./gradlew :app:assembleRelease && ./gradlew :app:caliperUploadSymbols` in two successive Gradle invocations. This ensures the mapping file exists. In dry-run mode the printed HTTP 200 is simulated and no file is sent. For an authorized upload configure the target and credentials before setting `dryRun` to `false`. See the [Android guide](docs/sdk-android.md).

**Android Kotlin debugging context** · Call the two callbacks below when the first frame and full content are displayed. Use the platform-specific APIs on iOS and Flutter.
```kotlin
CaliperAndroidAgent.addBreadcrumb("checkout", "coupon_applied")

val screen = CaliperAndroidAgent.startScreenLoad("checkout", expectFullDisplay = true)
fun onCheckoutFirstFrame() { screen?.markFirstFrame() } // TTID
fun onCheckoutContentReady() { screen?.reportFullyDrawn() } // TTFD

val root = CaliperAndroidAgent.startSpan("checkout.submit")?.apply {
    setAttribute("payment.method", "card")
    addCheckpoint("cart_validated")
}
val child = CaliperAndroidAgent.startSpan("payment.rpc", parent = root)
child?.end("ok")
root?.end("ok")
```

**CI upload and local gate** · The demo script builds these CLIs. Replace the endpoint, credentials and files before uploading your own artifact. The separate gate command reads local demo data.
```bash
# Upload Android R8 mapping + exact APK bytes (or --kind flutter_dwarf --file build/symbols/android/)
server/bin/caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform android --version 1.1.0 --build 110 --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind r8_mapping --file app/build/outputs/mapping/release/mapping.txt \
  --binary-file app/build/outputs/apk/release/app-release.apk
```

```bash
# Local replay (exit 0 PASS / 2 BLOCK / 3 GATED)
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0 --format markdown
```

</details>

## Self-host Caliper

Use the [single binary and embedded storage](docs/self-hosting.md) or [run the v1.12.1 container with a dedicated volume](docs/self-hosting.md#run-a-published-image-with-a-dedicated-volume). For multiple replicas use ClickHouse, PostgreSQL and object storage. Review Helm image tags, TLS, RBAC and backup recovery before exposing the service.

<a id="sdk-status"></a>

## What has been verified?

| Capability | Availability and evidence |
| --- | --- |
| Startup, frames, network and resources | [Android](docs/sdk-android.md) and [iOS](docs/sdk-ios.md) have published SDKs. [Verify each host](docs/first-event.md) separately. |
| Flutter and RN | [Flutter 1.12.1](https://pub.dev/packages/caliper_flutter/versions/1.12.1) ships on pub.dev. CocoaPods also needs the native pod locally. The [RN adapter](docs/sdk-react-native.md) needs host registration. |
| Symbolication | R8, Source Map, dSYM and DWARF have [implementation tests](server/internal/symbolicator) in [CI](.github/workflows/ci.yml). Supply symbols matching your build. |
| Power and user actions | 1.12.1 includes thermal snapshots. New [power monitoring](docs/power.md#english), `beginAction` and `CaliperDownload` are [source previews](docs/impact.md#english) awaiting device measurements. |
| SDK overhead | [Physical measurements](benchmarks/REPORT.md) cover v1.8.1. The newer collectors and Flutter still need physical Release measurements. |

> *Honest capability status*: Server flamegraphs, cross-release heap dominator diff, Android `CaliperCpuProfiler`, and iOS `CaliperIOSCPUProfiler` are implemented and CI-verified. Automated Dart VM / Hermes JS CPU sampling and optional client HPROF trimmers remain on the v2.0 roadmap (external probes can bridge in today via `CaliperExternalProbeBridge`).

## Physical device measurements for v1.8.1

The [historical report](benchmarks/REPORT.md) retains the slowest iOS launch. With 18 runs, nearest-rank P95 is the maximum. P95 rose from 210.08 to 227.92 ms (+8.49%), exceeding both the 15 ms and 1.5% limits. Measure the current build with the [device protocol](benchmarks/README.md).

| Platform / Component | Release OFF vs ON Workload | Measured Delta |
|---|---|---|
| **Android Physical (`vivo V2343A`, Android 14 / AOT)** | 20 cold starts + 15-fling scroll + `TOTAL PSS` + APK | Cold Start **`+6.0 ms` P50 (`-1 ms` P95)** · Jank **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · Self-Crashes **`0 / 26`** |
| **iOS Physical (`iPhone 13 Pro Max`, 120Hz ProMotion, `-O`)** | 18 cold starts + 3×3s scroll + `phys_footprint` + Mach-O | Cold Start `+3.98 ms` P50 · **`+17.84 ms` P95, above target** · Jank **`+0.00%`** · Memory **`+0.34 MiB`** · CPU **`+0.10%`** · Binary **`+247.5 KiB`** · Self-Crashes **`0 / 20`** |
| **RN Adapter (`sdk-react-native`)** | 100k API calls + 10k LongTasks | **`42 ns / API call`** · **`550×`** bridge traffic reduction |
| **Go Single-Binary Server + Chaos Lab E2E** | 99,996-event gzip WAL replay + 12-assertion Chaos E2E | **`33,566 events/s`** (958k/s in-process) · release compare **`0.34–0.90 ms`** · 12-assertion E2E **`~3.8 s`** |

> *Honest benchmark note*: The physical Android (`vivo V2343A`) and iOS (`iPhone 13 Pro Max`) numbers above were measured on `v1.8.1` Release builds. Physical-device Release OFF-vs-ON re-benchmarking for `caliper_flutter` ([`demo-app/flutter-sample`](demo-app/flutter-sample/README.md)) and `v1.12` collectors (including opt-in masked wireframe capture p50/p95 latency, tracked under `M4b-Bench` in [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md)) is never estimated before hardware execution.

## Explore another investigation

<details>
<summary>Video prefetching and traffic waste · source preview</summary>

### Can better prefetching improve playback and reduce traffic?

Explore 14 days of simulated Android traffic. In the home feed, `open_media` starts with a tap and succeeds when the first frame appears. The time budget is 1.5 seconds.

| Question | Baseline 1.0.0 | Regression 1.1.0 | Fix 1.2.0 |
| --- | ---: | ---: | ---: |
| [How often did playback start on time?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=impact&version=1.1.0&scene=home_feed) | 95.5% | **33.0%** | 98.7% |
| [How much traffic went to waste?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=waste&version=1.1.0&scene=home_feed) | 8.5% | **44.9%** | 8.1% |

Of 193 starts in the regression, 188 have a recorded outcome and 62 met the budget. Five unmatched starts remain separate. Select `next_clip` to inspect 109.84 MiB of unused prefetch. Compare two strategies within one build, check low-tier devices and weak networks, then inspect the stages of an individual attempt.

[Inspect iOS outcomes](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&platform=ios&tab=impact&version=1.1.0&scene=home_feed) · [Inspect iOS downloads](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [Instrument Android and iOS and configure rolling alerts](docs/impact.md#english)

On-time rate uses timed terminal events. Waste share uses measured response-body bytes. These comparisons are observational. The new `beginAction` APIs are source previews pending device benchmarks and are absent from the published `1.12.1` SDKs. Enable `custom_scene` and supply usage labels in the app.

</details>

<details>
<summary>Memory, CPU, business errors, power, startup and refresh</summary>

### Start with a user problem

Explore 14 days of simulated traffic. Select a problem, then a version bar to inspect its samples. The Android examples below follow the baseline (`1.0.0`), regression (`1.1.0`) and fix (`1.2.0`).

| Start here | What to investigate | Across three versions |
| --- | --- | --- |
| [What holds memory?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=memory) | The image cache grows from 145 to 420 instances. Inspect the retainer path and check eviction before concluding there is a leak. | Retained memory **44 → 112 → 44 MiB** |
| [Which code uses CPU?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=cpu) | Open the native flamegraph. See how often the image decoder appears in 100 samples as home feed CPU rises. | Mean process CPU **16.95% → 24.83% → 15.66%** |
| [Why did the action fail?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=business) | Of 34,434 logical calls in the regression, 64 failed business checks and 53 failed parsing. Count final outcomes after retries. | Business failures **26 → 64 → 13** |
| [What keeps running in the background?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=power) | Inspect CPU, traffic, location activity and wake locks alongside device discharge and thermal state. | Background CPU **0.82% → 8.32% → 0.82%** |

[Reproduce the investigation with MCP](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=mcp) · [Explore power and heat](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=power) · [Check platform coverage and run the queries](docs/power.md#mcp)

Battery loss describes the entire device. Other apps and hardware also contribute. The new monitors are opt-in source previews pending physical device overhead tests. The updated server reads existing `1.12.1` thermal snapshots in their original units.

### Startup, scrolling and user journeys

| Try an example | What to investigate | Regression → fix |
| --- | --- | --- |
| [When is the home feed ready?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=load) | First display takes 503 ms at P90. Check what still needs to load and how many successful loads report full display. | Full display P90 **1,213 → 751 ms** |
| [Why does scrolling stutter?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=scroll) | The stall sample points to `FeedImageDecoder.kt:92`. Check whether image decoding blocks the main thread during row binding. [Inspect the iOS stack](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=scroll&platform=ios) | Janky frames **3.73% → 1.55%** |
| [What slows down a refresh?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=refresh) | Network P90 is 94 ms. JSON decoding takes 265 ms at P90. Start there, then measure the entire refresh. | Refresh P90 **614 → 351 ms** |

<a href="https://caliper-apm.github.io/caliper/?lang=en&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Image cache retainer path, retained memory across three builds and daily performance trends" width="100%" /></a>

</details>

<a id="mobile-sdk-capabilities-matrix"></a>

[Compare all four SDKs](docs/sdk-capabilities.md) · [Masked snapshots, ANR and FOOM](docs/sdk-ios.md) · [Android crash capture](docs/sdk-android.md) · [OTLP and trace context](docs/architecture.md)

## Architecture & Mobile Safety Guardrails

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — End-to-End System Architecture (Native-First Mobile Edge, Pure-Go Zero-CGO Server Platform, Dual-Mode Storage, CI Gate & AI MCP)" width="100%" />
  </picture>
</p>

1. **Zero RN / Flutter Dependencies in Native Cores**: Pure Native Android/iOS apps ship zero RN/JSI/Flutter/heavy transitive libraries (`libcaliper_native.so` has zero `libc++_shared.so` dependency; iOS Mach crash core is `8.4 KiB`).
2. **Zero Fragile Global Hooks + Built-In `CaliperExternalProbeBridge`**: Core SDKs avoid brittle private-API hooks while exposing `CaliperExternalProbeBridge` on Android & iOS so existing **Matrix / KOOM / MetricKit / custom probes** feed straight into Caliper's unified symbolication, heap dominator diff, and release gate.
3. **Fail-Closed Sampling & Bounded Offline Durability**: Deterministic **FNV-1a install-level policy leases** (`GET /v1/policy`), hard per-device 24h caps, and bounded FIFO disk queues with exponential backoff circuit breakers.
4. **Diagnostic privacy** · Use pseudonymous IDs. Review custom fields, crash messages, logs and breadcrumbs for sensitive content. Masked wireframes are off by default. Test access and retention rules before enabling diagnostics.

<a id="console-screenshots"></a>

<details>
<summary>Console screenshots</summary>

| **Screen Load Performance (Zero-Lie TTID / TTFD)** | **Generic W3C Span Waterfall & OTLP Export** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="Per-Screen TTID / TTFD Zero-Lie Analytics" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="Generic W3C Span Waterfall Explorer with Checkpoints and Live OTLP Export" width="100%" /> |
| **Audited Session Timeline & Breadcrumbs** | **Opt-In Masked Crash Wireframe Preview** |
| <img src="docs/assets/console-session-timeline-dark.png" alt="Audited Session Timeline with Event Mix and Breadcrumbs" width="100%" /> | <img src="docs/assets/console-masked-artifact-dark.png" alt="Audited Masked Crash Wireframe PNG Preview" width="100%" /> |

<details>
<summary><strong>More Console 2.4 views: Cold Start 3-Stage, Network 5-Domain Failures, CPU Flamegraphs & Light Mode</strong></summary>

| **3-Stage Cold Start & 19-Bucket Latency Histogram** | **Network Intelligence (5-Domain Failure Donut & Latency)** |
| :---: | :---: |
| <img src="docs/assets/console-fluency-dark.png" alt="3-Stage Cold Start & 19-Bucket Latency Histogram" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="Logical API Success Rate, 5-Domain Failure Donut & Latency Distribution" width="100%" /> |
| **Deep Diagnostics (CPU Flamegraph & Heap Dominator Diff)** | **Crash / ANR Stacked Trend & Issue Triage (Light Mode)** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="Online CPU Flamegraph & Trimmed Heap Dominator Leak Diff" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="Daily Crash/ANR/Abnormal Exit Trend & Issue Explorer in Light Mode" width="100%" /> |

</details>

</details>

## Documentation Hub

| Document | Description |
|---|---|
| [SDK capabilities](docs/sdk-capabilities.md) | Platform coverage, native requirements and preview limits |
| [`docs/sdk-android.md`](docs/sdk-android.md) | Pure Kotlin Android SDK (`CaliperAndroidAgent`, `FrameMetrics`, NDK/ANR, ASM9 & R8 Gradle plugins, `vivo V2343A` benches) |
| [`docs/sdk-ios.md`](docs/sdk-ios.md) | Pure Swift SPM iOS SDK (`CaliperIOSAgent`, Mach crash/watchdog/CPU profiler, FOOM, MetricKit, Fastlane, `iPhone 13 Pro Max` benches) |
| [`docs/sdk-flutter.md`](docs/sdk-flutter.md) | First-class Flutter adapter (`caliper_flutter`, CocoaPods + SwiftPM, UI vs Raster fluency, `dart:io` W3C tracing, Dart AOT DWARF) |
| [`docs/sdk-react-native.md`](docs/sdk-react-native.md) | First-class React Native adapter (`wrapFetchForDenominator`, 550× bridge compression, Hermes SourceMap v3) |
| [`demo-app/flutter-sample/README.md`](demo-app/flutter-sample/README.md) | Runnable Flutter Sample & Chaos Lab app (`--dart-define=CALIPER_ENABLED` benchmark toggle, UI/Raster jank triggers) |
| [`benchmarks/REPORT.md`](benchmarks/REPORT.md) | Physical-device Release OFF vs ON benchmark report & North Star performance gates |
| [`docs/mcp.md`](docs/mcp.md) | Connect over HTTP or stdio and run a release check with `caliper_evaluate_gate` |
| [`benchmarks/android-emulator.md`](benchmarks/android-emulator.md) | Android Looper microbenchmark (**416.9 → 53.5 ns** of thread CPU per message), process CPU, cold starts and frame counts |
| [`docs/architecture.md`](docs/architecture.md) | End-to-end topology, Zero-Lie histogram & statistical gate semantics, clean-room invariants |
| [`docs/self-hosting.md`](docs/self-hosting.md) | Embedded WAL single-binary vs ClickHouse + PG + S3 HA cluster, Helm, RBAC, PR gate & Prometheus |
| [`docs/sdk-publishing.md`](docs/sdk-publishing.md) | Public registry publishing runbook & dry-run verification (SwiftPM, Maven Central, npm, pub.dev) |
| [`docs/competitive/measure-sh.md`](docs/competitive/measure-sh.md) | Source-verified capability comparison with Measure.sh (snapshot 2026-12-10) |
| [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md) | v1.12–v1.13 roadmap & milestone verification status (`M1a`–`M6a` & `P2-8b` shipped; `M4b-Bench` tracked) |
| [`spec/session-context-contract.md`](spec/session-context-contract.md) | Cross-platform `session_id`, 200-item / 32 KiB Go-JSON breadcrumbs, launch types & span contract |
| [`spec/metrics-contract.md`](spec/metrics-contract.md) & [`NORTH_STAR.md`](NORTH_STAR.md) | Frozen architectural constitution & Zero-Lie metrics contract |

## License

Review the [repository LICENSE](LICENSE) and the [differences in the 1.12.1 archives](docs/sdk-publishing.md#distribution-record-for-1121) before redistributing.
