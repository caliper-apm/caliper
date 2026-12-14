<div align="center">

# Caliper APM

**Self-hosted mobile APM (Android, iOS, Flutter & React Native) in a single ~100 MiB Go binary.**

*Pure-Go 6-format symbolication · Zero-Lie `DDSketch` CI release gates · Ultra-low measured Release overhead · 24-tool RBAC MCP server (zero server-side LLM keys).*

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Interactive%20Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)
[![MCP: 24 Tools](https://img.shields.io/badge/MCP-24%20Audited%20Tools-722ed1)](#ai-native-debugging-24-tool-audited-mcp-server)

**English** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

**[🚀 Launch Live Demo Console](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)** · [Quickstart](#1-minute-local-quickstart) · [Benchmarks](benchmarks/REPORT.md) · [SDK Guides](#mobile-sdk-capabilities-matrix) · [24-Tool MCP](#ai-native-debugging-24-tool-audited-mcp-server) · [Architecture](docs/architecture.md) · [vs. Measure.sh](docs/competitive/measure-sh.md) · [Changelog](CHANGELOG.md)

<br />

<a href="https://caliper-apm.github.io/caliper/?lang=en&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — Click to open Live Interactive Demo" width="100%" /></a>

*Click the preview above (or **[open the Live Interactive Demo](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)**) to explore 30,000+ real replayed events right in your browser — DDSketch (±2%) P50/P90/P95/P99 trends, isolated Cold/Warm/Hot launches, audited Session Timelines, Screen Load TTID/TTFD, Span Latency & W3C Waterfalls, masked Zero-PII crash wireframes, Native / Flutter / RN slicing, CPU flamegraphs, Dark/Light themes & 6 languages.*

</div>

---

## At a Glance — Why Switch?

| | Traditional Self-Hosted / SaaS APM | **Caliper APM (Apache-2.0)** |
|---|---|---|
| **Self-Host Footprint** | 15–20+ containers, 16–32 GB RAM, external symbolicator sidecar & message queues | **1 zero-CGO Go binary (`~50–100 MiB` RAM, `< 60 s` boot)** with built-in 6-format symbolication; scales out to ClickHouse + PostgreSQL 16 + S3/MinIO + Helm |
| **Release Math & CI Gate** | Averaged daily P90s, zero-frame windows counted as 0% jank, noisy manual triage | **Zero-Lie `DDSketch (±2%)`**, `DDSketchKSTest`, window-clustered Z-tests, **BH-FDR**, sample gates & **`caliper-gate`** PR Action |
| **Mobile SDK Overhead\*** | Heavy cross-platform wrappers, private-API hooks, or client-only libs with no backend | Android `vivo V2343A`: **`+6.0 ms`** P50, **`+28 KiB`** APK · iOS `iPhone 13 Pro Max`: **`+3.98 ms`** P50, **`+0.34 MiB`** mem · **`0`** self-crashes |
| **AI Debugging (MCP)** | Requires server-side LLM API keys & sends telemetry to third-party model APIs | **24 read-only MCP tools** (`POST /v1/mcp` + `caliper-mcp` stdio) with tenant RBAC, fail-closed audit logs & **zero server-side LLM keys** for Cursor, Claude Code, Codex & Antigravity |

> \* Hardware overhead was measured on `v1.8.1` Release builds ([`benchmarks/REPORT.md`](benchmarks/REPORT.md)); re-benchmarking for Flutter & `v1.12` collectors (`M4b-Bench`) is tracked transparently in [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md).

---

## 1-Minute Local Quickstart

Boot the full backend + Console 2.4 preloaded with a simulated 14-day `v1.0.0 → v1.1.0 (regressed) → v1.2.0 (fixed)` canary replay:

```bash
# Option A: Docker Compose (Recommended)
git clone https://github.com/caliper-apm/caliper.git && cd caliper
docker compose up --build

# Option B: Zero-Docker local run (requires Go 1.23+ & Node 22+)
./scripts/dev-quickstart.sh

# Optional: also replay Flutter UI/Raster fluency & Dart AOT traces
# seed-replay --target http://127.0.0.1:8080 --include-flutter
# Open http://localhost:8080
```

Verify the full end-to-end pipeline in **~3.8 seconds** with the 12-assertion Chaos Lab suite:

```bash
./demo-app/chaos-lab/run-chaos-e2e.sh
```

> Verifies live 4-engine symbolication (R8 + Hermes SourceMap v3 + iOS dSYM + Flutter Dart AOT DWARF `PC-1`), Flutter UI-vs-Raster fluency, live 502 fault injection + real Feishu/Slack webhooks, audited Session Timelines + crash breadcrumbs, isolated Cold/Warm/Hot launch analytics, Zero-Lie `screen_load` TTID/TTFD gating, per-span latency metrics + W3C Span Waterfalls + OTLP Trace `events` export, default-OFF masked PNG/JSON artifacts with CSP `sandbox`, and the 24-tool RBAC-enforced MCP server.

---

## Why Mobile Teams Choose Caliper APM

Most mid-to-large mobile apps run a **hybrid or cross-platform stack**: **Native** powers performance-critical paths (cold start, home feeds, media, low-level networking) while **Flutter** or **React Native** powers rapidly iterating screens. Teams usually get trapped between three broken options:

- **Client-only diagnostic libraries (Matrix / KOOM / xCrash)** collect rich local signals but lack a telemetry backend, build-bound auto-symbolication, cross-release statistical comparisons, alerting, and CI release gating.
- **Heavy general-purpose observability stacks** demand 16–32 GB RAM and 15–20+ containers upfront while missing mobile semantics like Android `FrameMetrics` vs. Flutter UI/Raster pipeline isolation, iOS 9-branch FOOM detection, 3-stage cold-start conservation, and cross-runtime bridge compression.
- **Closed-source SaaS APMs** are expensive black boxes that quietly average daily P90s or report zero-frame windows as 0% jank.

**Caliper APM** unifies four production engineering loops in one lean Apache-2.0 stack:

1. **Zero-Lie Statistical Engine (Embedded WAL & ClickHouse Parity)**: Pure-Go **`DDSketch (α = 2%)`** mergeable quantiles (`P50 / P90 / P95 / P99`) + `DDSketchKSTest` (never averaging daily P90s), missing days never zero-filled, zero-frame windows & platform fluency algorithms strictly isolated, window-clustered fluency Z-test (`cluster_proportion_z`), **Benjamini-Hochberg FDR**, and explicit sample gates (`n >= 10` display / `n >= 100` comparison).
2. **Pre-Incident Debugging Context Without Steady-State Overhead**: RBAC-audited **Session Timelines** (UUIDv4 `session_id`, 200-item / 32 KiB PII-scrubbed breadcrumbs), strictly isolated **Cold / Warm / Hot** launch distributions, Zero-Lie **`screen_load` TTID + non-imputed TTFD** (`ttfd_coverage_pct`), **per-span-name latency metrics (`GET /v1/analytics/spans`) + W3C Span Waterfalls**, and **double-gated default-OFF Zero-PII-by-construction** post-crash wireframe PNGs & `caliper.layout_snapshot.v1` JSON trees (never reading raw text or framebuffer pixels).
3. **Pure-Go 6-Format In-Process Symbolication & CI Release Gate**: Resolves **R8/ProGuard**, **JS/Hermes SourceMap v3**, **Mach-O `.dSYM` / Android NDK ELF `.so` DWARF** (inline frame unwinding), **Flutter Dart AOT `--split-debug-info` DWARF** (multi-ABI Build-ID + `PC-1`, zero Dart SDK on server), **Swift 5+** (18/18 cross-verified against Apple `xcrun swift-demangle`) & **Itanium C++**, and **Breakpad `.sym`** inside one Go binary — feeding **`caliper-gate`** & its GitHub PR Action (`0` PASS / `2` BLOCK / `3` GATED, including same-artifact-kind `apk`/`aab`/`ipa` binary-size checks).
4. **Full-Duplex OTLP & Actionable Alerts**: Receives OTLP/HTTP traces & logs, exports OTLP metrics & traces (including generic spans with checkpoint `events`), runs an async **OTLP Trace Push Exporter** (`--otlp-traces-endpoint` → Jaeger / Tempo / OTel Collector), and fires sample-gated webhooks to **Feishu, Slack, Discord, and generic HTTP**.

> **[Release gate](docs/release-safety.md)** · Caliper checks **14 metrics** by default. Even if the overall crash rate shows no significant increase, `caliper-gate` blocks rollout when comparable data shows the same new fatal crash fingerprint on **3 or more distinct installs**.

---

## Console 2.4 Visual Tour (100% Real Ingested Data)

| **Screen Load Performance (Zero-Lie TTID / TTFD)** | **Generic W3C Span Waterfall & OTLP Export** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="Per-Screen TTID / TTFD Zero-Lie Analytics" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="Generic W3C Span Waterfall Explorer with Checkpoints and Live OTLP Export" width="100%" /> |
| **Audited Session Timeline & Breadcrumbs** | **Opt-In Masked Crash Wireframe Preview (Zero-PII)** |
| <img src="docs/assets/console-session-timeline-dark.png" alt="Audited Session Timeline with Event Mix and Breadcrumbs" width="100%" /> | <img src="docs/assets/console-masked-artifact-dark.png" alt="Audited Masked Crash Wireframe PNG Preview (Zero-PII)" width="100%" /> |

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

## Verified Physical-Device Release Overhead

Full methodology, scripts (`./benchmarks/collect-device-bench.sh`), and raw unedited distributions live in [`benchmarks/REPORT.md`](benchmarks/REPORT.md):

| Platform / Component | Release OFF vs ON Workload | Measured Delta |
|---|---|---|
| **Android Physical (`vivo V2343A`, Android 14 / AOT)** | 20 cold starts + 15-fling scroll + `TOTAL PSS` + APK | Cold Start **`+6.0 ms` P50 (`-1 ms` P95)** · Jank **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · Self-Crashes **`0 / 26`** |
| **iOS Physical (`iPhone 13 Pro Max`, 120Hz ProMotion, `-O`)** | 18 cold starts + 3×3s scroll + `phys_footprint` + Mach-O | Cold Start **`+3.98 ms` P50 (`+1.51 ms` P90)** · Jank **`+0.00%`** · Memory **`+0.34 MiB`** · CPU **`+0.10%`** · Binary **`+247.5 KiB`** · Self-Crashes **`0 / 20`** |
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

### 3-Minute Quick Integration

- **Android** — Add `io.github.caliper-apm:caliper-android:1.12.1` from [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) (API 26+). For the optional Gradle plugins, include `mavenCentral()` in `pluginManagement.repositories`. [Android guide](docs/sdk-android.md)
- **iOS** — Add `https://github.com/caliper-apm/caliper.git` in [SwiftPM](docs/sdk-ios.md) and select version `1.12.1` and product `CaliperSDK`.
- **Flutter** — Run `flutter pub add caliper_flutter:^1.12.1`. See the [native requirements on pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1).

```kotlin
// Android (Application.onCreate) — full guide: docs/sdk-android.md
CaliperAndroidAgent.install(this, config)
// Activity.onCreate (after setContentView)
window.decorView.post { CaliperAndroidAgent.markFirstContentFrame() }
```

```swift
// iOS (SwiftPM) — full guide: docs/sdk-ios.md
let client = CaliperIOSAgent.install(config: config)
CaliperIOSAgent.markFirstContentFrame()
```

```dart
// Flutter (Pure Flutter or Add-to-App) — full guide: docs/sdk-flutter.md
await CaliperFlutter.init(CaliperFlutterConfig(endpointUrl: 'https://apm.example.com', apiKey: apiKey, appId: 'com.example.app', appVersion: '1.1.0', buildNumber: '110'));
runApp(MaterialApp(navigatorObservers: [CaliperNavigatorObserver()], home: const HomeScreen()));
```

```ts
// React Native (optional TS layer over Native SDK) — full guide: docs/sdk-react-native.md
globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, { allowlist: [/^https:\/\/api\.example\.com\//] });
caliperRN.setRouteScene('streaming_reader');
```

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
caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo --platform android --baseline 1.0.0 --candidate 1.1.0 --format markdown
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
4. **Privacy-First by Construction**: Non-PII hex `user_hash`/`install_hash`, automatic PII scrubbing in ring logs & breadcrumbs, double-gated default-OFF geometric wireframes (never touching raw text/pixels), and immutable audit trails.

> *Honest capability status*: Server flamegraphs, cross-release heap dominator diff, Android `CaliperCpuProfiler`, and iOS `CaliperIOSCPUProfiler` are implemented and CI-verified. Automated Dart VM / Hermes JS CPU sampling and optional client HPROF trimmers remain on the v2.0 roadmap (external probes can bridge in today via `CaliperExternalProbeBridge`).

---

## Honest Ecosystem Positioning

| Solution | License | Core Strengths | Where Caliper APM Differs |
|---|---|---|---|
| **Tencent Matrix / ByteDance (`btrace`/`ShadowHook`/`ByteHook`/`Tailor`) / Kuaishou KOOM / xCrash** | BSD-3 / Apache-2.0 / MIT | Best-in-class low-level device hooks, HPROF trimming, Perfetto tracing & leak analysis. | Client-only diagnostic libraries without a turnkey telemetry backend, symbolication pipeline, or release gate. Caliper enforces zero risky global hooks in core SDKs while providing `CaliperExternalProbeBridge` to ingest their output into a full end-to-end loop. |
| **Sentry Self-Hosted** *(+ GlitchTip / Bugsink)* | FSL-1.1-Apache-2.0 *(converts after 2 yrs)* | 30+ languages, Session Replay, massive plugin ecosystem. | Self-hosted Sentry requires 16–32 GB RAM and 20+ containers; GlitchTip/Bugsink focus on error tracking rather than mobile performance regression math. Caliper is pure OSI **Apache-2.0**, boots from one zero-CGO Go binary, and focuses on Zero-Lie statistical release gating. |
| **Measure.sh** | Apache-2.0 | Open-source mobile observability (Android/iOS/Flutter/RN incl. Expo/KMP) built around continuous visual debugging & product workflows: click/screen layout snapshots, pixel-masked crash screenshots, shake bug reports, funnels & user journeys, Android 16+ `ProfilingManager` Perfetto profiles, ART lock-holder ANR grouping, iOS hang `recovered`/`killed`, 25+ Adaptive Capture knobs, and 63 MCP tools + Slack LLM agent. | Caliper differentiates on **Zero-Lie statistical rigor** (`DDSketch ±2%` across Embedded + ClickHouse, window-clustered Z-tests, BH-FDR, sample gates), **fluency semantics** (Android `FrameMetrics` / iOS `CADisplayLink` / Flutter **UI-vs-Raster** with zero-frame isolation), non-imputed **`screen_load` TTFD**, CI **`caliper-gate`**, full-duplex **OTLP**, **single-binary zero-CGO self-hosting** (`~50–100 MiB` vs. 19 containers / 16 GB RAM minimum), CocoaPods+SPM Flutter support, and **24 audited MCP tools with zero server-side LLM keys**. Full source-verified comparison (2026-12-10): [`docs/competitive/measure-sh.md`](docs/competitive/measure-sh.md). |
| **OpenTelemetry Mobile / Embrace OSS + Grafana / SigNoz** | Apache-2.0 | Vendor-neutral OTLP ecosystem unified with backend microservices. | Requires assembling mobile fluency/FOOM semantics, native dSYM/R8/SourceMap/Flutter DWARF symbolication & statistical release gates yourself. Caliper speaks OTLP ingress + async OTLP Trace Push while shipping the mobile workflow out of the box. |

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
