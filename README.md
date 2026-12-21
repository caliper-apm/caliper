<div align="center">

# Caliper APM

**Open-source, self-hosted mobile APM for Android, iOS, React Native and Flutter**

**Find performance problems that interrupt user actions, uncover wasted downloads and measure the effect of a fix.**

Do people still wait when playback takes two seconds longer? How much prefetched content goes unwatched? Start with an entry point, device tier or network condition, then inspect individual actions, requests, stack samples and release changes.

**[Explore the demo](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)** · **[Send your first SDK event](docs/first-event.md)** · [Run locally](#local-demo) · [Self-host](docs/self-hosting.md)

[Android emulator quickstart](docs/first-event.md#android) · [iOS Simulator quickstart](docs/first-event.md#ios) · [Flutter example](packages/sdk-flutter/example/main.dart)

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)

**English** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

## Can better prefetching improve playback and reduce traffic?

Explore 14 days of simulated Android traffic. In the home feed, `open_media` starts with a tap and succeeds when the first frame appears. The time budget is 1.5 seconds.

| Question | Baseline 1.0.0 | Regression 1.1.0 | Fix 1.2.0 |
| --- | ---: | ---: | ---: |
| [How often did playback start on time?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=impact&version=1.1.0&scene=home_feed) | 95.5% | **33.0%** | 98.7% |
| [How much traffic went to waste?](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=waste&version=1.1.0&scene=home_feed) | 8.5% | **44.9%** | 8.1% |

Of 193 starts in the regression, 188 have a recorded outcome and 62 met the budget. Five unmatched starts remain separate. Select `next_clip` to inspect 109.84 MiB of unused prefetch. Compare two strategies within one build, check low-tier devices and weak networks, then inspect the stages of an individual attempt.

[Inspect iOS outcomes](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&platform=ios&tab=impact&version=1.1.0&scene=home_feed) · [Inspect iOS downloads](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [Instrument Android and iOS and configure rolling alerts](docs/impact.md#english)

On-time rate uses timed terminal events. Waste share uses measured response-body bytes. These comparisons are observational. The new `beginAction` APIs are source previews pending device benchmarks and are absent from the published `1.12.1` SDKs. Enable `custom_scene` and supply usage labels in the app.

## Start with a user problem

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

The demo shows a read-only snapshot of 14 days of simulated activity sent through `/v1/ingest` and aggregated by the server. [Start a local collector](docs/first-event.md) to analyze your own app.

<a href="https://caliper-apm.github.io/caliper/?lang=en&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Image cache retainer path, retained memory across three builds and daily performance trends" width="100%" /></a>

## Investigate your own app

- **Find the screens that stutter.** Use [Android](docs/sdk-android.md) and [iOS](docs/sdk-ios.md) independently. Filter by scene, device and version. When available, inspect a main-thread stack sampled in the same window. Look for JS long tasks in [React Native](docs/sdk-react-native.md) or separate UI and Raster delays in [Flutter](docs/sdk-flutter.md). Each frame algorithm has its own rate.
- **Break down wait time.** Compare first and full display. Inspect DNS, TCP, TLS and time to first byte. [Mark content readiness and custom journeys](docs/release-safety.md#sdk-接入与核对) to track stages such as JSON decoding, image prefetch and list updates.
- **Check resource costs.** Compare CPU and memory with frame timing by scene. Follow a [retainer path from a heap summary](docs/first-event.md#heap-probe) supplied by an existing probe. The SDK does not scan the entire heap by default.
- **Verify the improvement.** Compare versions using the same scene and frame algorithm. [Release checks](docs/release-safety.md) also check distinct installs and sampling policies. See the [device benchmarks and tested builds](benchmarks/REPORT.md).

[Try your own debug build and report back](https://github.com/caliper-apm/caliper/discussions/1)

<a id="local-demo"></a>
<a id="1-minute-local-quickstart"></a>

## Run locally

Install Go 1.23+, Node.js 22.13+ and npm. Clone the repository and choose a starting point.

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

**Verify the SDK** · Run `./scripts/first-event.sh` and open the [local setup page](http://127.0.0.1:8088/?lang=en). Follow the [Android or Swift example](docs/first-event.md) until you see **Events received**. Select **View startup samples** to inspect the first launch. This loopback server starts empty and samples 100% only for the selected app in `dev`.

**Run the full demo.** Start `./scripts/dev-quickstart.sh` and open the [local dashboard](http://127.0.0.1:8080/?lang=en&tour=memory). Inspect the image cache across releases or run `node scripts/investigate-power.mjs --platform ios` for iOS background activity. You can also start the demo with `docker compose up --build`.

<details>
<summary>More examples and optional command-line release checks</summary>

[Crash timeline](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=crash) · [Flutter frame stages](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=flutter) · [Release checks](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=release) · [Local experiment](examples/crash-rollout)

After running the quickstart script, open a second terminal and run the following command.

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

Expect `BLOCK` (exit 2). Change `--candidate` to `1.2.0` for `PASS` (exit 0). Keep `--adapter native`. Combining different frame algorithms yields `GATED` (exit 3) on the fixed build.

</details>

## Console screenshots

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

---

## AI-Native Debugging: 24-Tool Audited MCP Server

[![caliper-apm/caliper MCP server](https://glama.ai/mcp/servers/caliper-apm/caliper/badges/score.svg)](https://glama.ai/mcp/servers/caliper-apm/caliper)

Caliper embeds a zero-dependency **Model Context Protocol (MCP) JSON-RPC 2.0** server (`POST /v1/mcp` Streamable HTTP `2025-06-18` + `caliper-mcp` stdio CLI) with **zero server-side LLM API keys**, strict multi-tenant RBAC workspace isolation, `Origin` DNS-rebinding guards, redacted webhook secrets, and fail-closed immutable audit logging on session/layout lookups.

Connect **Cursor, Claude Code, Codex, or Antigravity** in 5 lines:

```json
{
  "mcpServers": {
    "caliper-apm": {
      "command": "caliper-mcp",
      "args": ["--server", "http://127.0.0.1:8080"],
      "env": { "CALIPER_API_KEY": "${CALIPER_API_KEY}" }
    }
  }
}
```

Example agent prompts that work end-to-end out of the box:
- *"Evaluate the release gate for Android `1.1.0` vs `1.0.0`, scan per-scene regressions, and explain the verdict."*
- *"Inspect the top Android crash fingerprint, pull its audited session timeline (`reason: INC-402`), and check the Zero-PII layout tree + slowest span before the crash."*
- *"Compare Flutter UI vs Raster jank, screen load TTID/TTFD, and `checkout.submit` P95 latency on `1.1.0`."*

<details>
<summary><strong>View all 24 read-only MCP tools (RBAC & audit policy included)</strong></summary>

| Category | Tools | Access / Safety Policy |
|---|---|---|
| **Release & Regression (4)** | `caliper_overview`, `caliper_compare_releases`, `caliper_evaluate_gate`, `caliper_scan_regressions` | `PermReadAnalytics` + tenant `app_id` scope |
| **Stability & Debugging Context (5)** | `caliper_list_issues`, `caliper_inspect_issue`, `caliper_list_artifacts`, **`caliper_get_session_timeline`**, **`caliper_inspect_layout_snapshot`** | Bold tools require **`PermSessionLookup`** (`operator`/`admin` in RBAC; blocks `viewer`), audit `reason ≥ 4` chars & fail-closed immutable audit log; strips `install_hash`, rejects binary PNGs & unmasked artifacts |
| **Launches, Fluency, Resources & Spans (7)** | `caliper_startup_report` *(Cold + isolated Warm/Hot)*, `caliper_fluency_report` *(incl. Flutter UI/Raster)*, `caliper_resource_report`, `caliper_screen_loads` *(TTID/TTFD)*, `caliper_span_metrics` *(per-span P50–P99 & error %)*, `caliper_list_traces`, `caliper_inspect_trace` | `PermReadAnalytics` + bounded context budgets |
| **Network, Journeys & Trends (5)** | `caliper_network_report`, `caliper_network_samples`, `caliper_custom_journeys`, `caliper_timeseries`, `caliper_breakdown` | `PermReadAnalytics`; `install_hash` stripped on samples |
| **Builds, Symbols & Ops Health (3)** | `caliper_list_releases`, `caliper_list_symbols`, `caliper_ops_status` | `PermReadAnalytics`; alert `webhook_url` secrets & server storage paths redacted |

</details>

---

## Physical device measurements for v1.8.1

The [historical report](benchmarks/REPORT.md) retains the slowest iOS launch. With 18 runs, nearest-rank P95 is the maximum. P95 rose from 210.08 to 227.92 ms (+8.49%), exceeding both the 15 ms and 1.5% limits. Measure the current build with the [device protocol](benchmarks/README.md).

| Platform / Component | Release OFF vs ON Workload | Measured Delta |
|---|---|---|
| **Android Physical (`vivo V2343A`, Android 14 / AOT)** | 20 cold starts + 15-fling scroll + `TOTAL PSS` + APK | Cold Start **`+6.0 ms` P50 (`-1 ms` P95)** · Jank **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · Self-Crashes **`0 / 26`** |
| **iOS Physical (`iPhone 13 Pro Max`, 120Hz ProMotion, `-O`)** | 18 cold starts + 3×3s scroll + `phys_footprint` + Mach-O | Cold Start `+3.98 ms` P50 · **`+17.84 ms` P95, above target** · Jank **`+0.00%`** · Memory **`+0.34 MiB`** · CPU **`+0.10%`** · Binary **`+247.5 KiB`** · Self-Crashes **`0 / 20`** |
| **RN Adapter (`sdk-react-native`)** | 100k API calls + 10k LongTasks | **`42 ns / API call`** · **`550×`** bridge traffic reduction |
| **Go Single-Binary Server + Chaos Lab E2E** | 99,996-event gzip WAL replay + 12-assertion Chaos E2E | **`33,566 events/s`** (958k/s in-process) · release compare **`0.34–0.90 ms`** · 12-assertion E2E **`~3.8 s`** |

> *Honest benchmark note*: The physical Android (`vivo V2343A`) and iOS (`iPhone 13 Pro Max`) numbers above were measured on `v1.8.1` Release builds. Physical-device Release OFF-vs-ON re-benchmarking for `caliper_flutter` ([`demo-app/flutter-sample`](demo-app/flutter-sample/README.md)) and `v1.12` collectors (including opt-in masked wireframe capture p50/p95 latency, tracked under `M4b-Bench` in [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md)) is never estimated before hardware execution.

---

## Mobile SDK Capabilities Matrix

| Domain | Android SDK (Kotlin + C++ NDK · **Zero RN/Flutter Deps**) | iOS SDK (Swift SPM + `8.4 KiB` Pure C/Mach · **Zero RN/Flutter Deps**) | Flutter Adapter (`caliper_flutter` · **CocoaPods + SwiftPM · Zero 3rd-Party Dart Deps**) | React Native Adapter (Optional TS) |
|---|---|---|---|---|
| **Launches & Screen Loads (`TTID`/`TTFD`)** | 3-stage `cold` start + isolated `warm`/`hot` analytics + auto Activity/manual `screen_load` (`TTID` + non-imputed `TTFD`) | 3-stage `cold` start + isolated `warm`/`hot` analytics + `startScreenLoad` (`TTID`/`TTFD`, 30s timeout) | Pure Flutter & Add-to-App cold start + `CaliperNavigatorObserver` auto `TTID` + explicit `reportFullyDrawn` `TTFD` | Attaches to Native cold start; `CaliperScreenLoadTracker` (`TTID`/optional `TTFD`) & multi-stage journeys |
| **Debugging Context & W3C Spans** | Native UUIDv4 `session_id`, 200-item/32 KiB PII-scrubbed breadcrumbs, `startSpan()` + per-span P50–P99 metrics, default-OFF masked `View` wireframe PNG & layout tree | Native UUIDv4 `session_id`, 200-item/32 KiB breadcrumbs, `startSpan()` + per-span P50–P99 metrics, default-OFF masked `UIWindow` wireframe PNG & layout tree | Shares native `session_id`; 200-item breadcrumbs, `startSpan()`, default-OFF masked `Element` wireframe PNG & layout tree bridged to Native spool | Shares native `session_id`; 200-item breadcrumbs, `startSpan()` + checkpoints & bridge forwarding |
| **Fluency & Hangs** | Background `FrameMetrics` (API 31+ `DEADLINE` isolated from API 26–30), zero-frame isolation, `Looper` slow-dispatch + 20-msg history, `CaliperWatchdog` | `CADisplayLink` (120Hz ProMotion), background Mach `thread_suspend` + `vm_read_overwrite` main-thread hang stacks (zero self-deadlock) | `SchedulerBinding.addTimingsCallback` (`flutter_frame_timings` isolated from Native); `max(build, raster)` + **UI vs Raster** jank split | JS Event-Loop `LongTask` window aggregation correlated with Native fluency windows |
| **Crash / ANR / FOOM** | Chained Java + NDK `libcaliper_native.so` (**zero `libc++_shared.so`**, `sigaltstack` + `SIGQUIT` ANR forwarder) + API 30+ `ApplicationExitInfo` | Pure C Mach Exception + `sigaltstack` + **9-branch Foreground OOM (FOOM) state machine** + `MetricKit` callstack parser | `FlutterError.onError` + `PlatformDispatcher.onError` (obfuscated AOT & symbolic Dart) + 100% Native NDK/Mach/ANR/FOOM reuse | Unhandled JS / Hermes errors auto-symbolicated via Hermes `SourceMap v3` |
| **Network & Distributed Tracing** | `OkHttp` 5-stage waterfall + allowlisted W3C `traceparent` + **Gradle ASM9 zero-boilerplate weaving** | `CaliperAutoURLSessionDelegate` forwarding proxy (preserves SSL pinning) + `URLSessionTaskMetrics` + W3C `traceparent` | `dart:io` `CaliperHttpOverrides` (`Dio` / `http` / `Image.network`) 5-domain denominator + W3C `traceparent` (**~500× compression**) | `wrapFetchForDenominator` 5-domain denominator (`42 ns/call`, **550× bridge reduction**) |
| **Profiling, Probes & Build Plugins** | `CaliperCpuProfiler`, `/proc` PSS/CPU, thermal, disk audit, WebView FCP/blank-screen, `@CaliperTrace`, Gradle plugins (AGP 8.7 + R8 8.7 verified) | `CaliperIOSCPUProfiler`, `phys_footprint`, thermal, disk audit, `WKWebView` probe, SwiftUI `.caliperScene()`, Fastlane `.dSYM` + IPA size | `CaliperNavigatorObserver` scenes + `startJourney()` + `--split-debug-info` batch upload (pure-Go **Dart AOT DWARF**) | `recordCustomJourney`, `caliper-symbols` Hermes `.map` upload |

### Install an SDK

Start with an [empty local collector](docs/first-event.md) and the [Android debug app](examples/first-event/android), [iOS Simulator app](examples/first-event/ios) or [Swift sender for macOS](examples/first-event/swift).

- **Android** — Add `io.github.caliper-apm:caliper-android:1.12.1` from [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) (API 26+). For the optional Gradle plugins, include `mavenCentral()` in `pluginManagement.repositories`. [Android guide](docs/sdk-android.md)
- **iOS** — Add `https://github.com/caliper-apm/caliper.git` in [SwiftPM](docs/sdk-ios.md) and select version `1.12.1` and product `CaliperSDK`.
- **Flutter** — Run `flutter pub add caliper_flutter:1.12.1`. See the [native requirements on pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1).
- **React Native** — [Install the v1.12.1 release archive and register the native bridge](docs/sdk-react-native.md).

<details>
<summary><strong>Expand: Gradle ASM9/R8, Fastlane IPA size, Debugging Context API (breadcrumbs / TTID-TTFD / spans) & CI Gate / Symbol Upload</strong></summary>

**Android Gradle ASM9 Auto-Instrumentation + R8 Symbol Upload (`app/build.gradle.kts`):**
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
}
```

**Debugging Context API (symmetric on Android Kotlin, iOS Swift & Flutter Dart):**
```kotlin
CaliperAndroidAgent.addBreadcrumb("checkout", "coupon_applied")

val screen = CaliperAndroidAgent.startScreenLoad("checkout", expectFullDisplay = true)
screen?.markFirstFrame()               // Records TTID
CaliperAndroidAgent.reportFullyDrawn() // Optional TTFD (never imputed if omitted)

val root = CaliperAndroidAgent.startSpan("checkout.submit")?.apply {
    setAttribute("payment.method", "card")
    addCheckpoint("cart_validated")
}
val child = CaliperAndroidAgent.startSpan("payment.rpc", parent = root)
child?.end("ok")
root?.end("ok")
```

**CI Symbol & Binary Size Upload + Automated PR Release Gate:**
```bash
# Upload Android R8 mapping + exact APK bytes (or --kind flutter_dwarf --file build/symbols/android/)
caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform android --version 1.1.0 --build 110 --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind r8_mapping --file app/build/outputs/mapping/release/mapping.txt \
  --binary-file app/build/outputs/apk/release/app-release.apk

# Block regressed releases in CI (exit 0 PASS / 2 BLOCK / 3 GATED)
caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo --platform android --adapter native --baseline 1.0.0 --candidate 1.1.0 --format markdown
```

</details>

---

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

> *Honest capability status*: Server flamegraphs, cross-release heap dominator diff, Android `CaliperCpuProfiler`, and iOS `CaliperIOSCPUProfiler` are implemented and CI-verified. Automated Dart VM / Hermes JS CPU sampling and optional client HPROF trimmers remain on the v2.0 roadmap (external probes can bridge in today via `CaliperExternalProbeBridge`).

---

## Documentation Hub

| Document | Description |
|---|---|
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

---

## License

Apache License 2.0 — see [`LICENSE`](LICENSE).
