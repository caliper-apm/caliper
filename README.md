<div align="center">

# Caliper APM

**Open-source mobile APM built for mobile engineers: Native-first SDKs, first-class Flutter & React Native fusion, Zero-PII session timelines & W3C span waterfalls, ultra-low measured Release overhead, and Zero-Lie statistical release gating.**

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Interactive%20Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)

**English** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

**[🚀 Launch Live Demo Console](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)** · [Android SDK](docs/sdk-android.md) · [iOS SDK](docs/sdk-ios.md) · [RN Adapter](docs/sdk-react-native.md) · [Flutter Adapter](docs/sdk-flutter.md) · [Device Benchmarks](benchmarks/REPORT.md) · [Architecture](docs/architecture.md) · [Self-Hosting](docs/self-hosting.md) · [Changelog](CHANGELOG.md)

<br />

<a href="https://caliper-apm.github.io/caliper/?lang=en&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — Click to open Live Interactive Demo" width="100%" /></a>

*Click the preview above (or **[open Live Interactive Demo](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)**) to explore 30,000+ real replay events directly in your browser — DDSketch (±2%) P50/P90/P95/P99 trends, audited Session Timelines, Screen Load TTID/TTFD, interactive W3C Span Waterfalls, masked crash wireframes & layout trees, Native / RN / Flutter adapter slicing, CPU flamegraphs, heap dominator diff, Dark/Light themes & 6 languages.*

</div>

---

## Console 2.4 Visual Tour (100% Real Ingested Data)

| **Screen Load Performance (Zero-Lie TTID / TTFD · v1.12)** | **Generic W3C Span Waterfall & OTLP Export (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="Per-Screen TTID / TTFD Zero-Lie Analytics" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="Generic W3C Span Waterfall Explorer with Checkpoints and Live OTLP Export" width="100%" /> |
| **Audited Session Timeline & Breadcrumbs (v1.12)** | **Opt-In Masked Crash Wireframe Preview (Zero-PII · v1.12)** |
| <img src="docs/assets/console-session-timeline-dark.png" alt="Audited Session Timeline with Event Mix and Breadcrumbs" width="100%" /> | <img src="docs/assets/console-masked-artifact-dark.png" alt="Audited Masked Crash Wireframe PNG Preview (Zero-PII)" width="100%" /> |
| **3-Stage Cold Start & 19-Bucket Latency Histogram** | **Network Intelligence (5-Domain Failure Donut & Latency)** |
| <img src="docs/assets/console-fluency-dark.png" alt="3-Stage Cold Start & 19-Bucket Latency Histogram" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="Logical API Success Rate, 5-Domain Failure Donut & Latency Distribution" width="100%" /> |
| **Deep Diagnostics (CPU Flamegraph & Heap Dominator Diff)** | **Crash / ANR Stacked Trend & Issue Triage (Light Mode)** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="Online CPU Flamegraph & Trimmed Heap Dominator Leak Diff" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="Daily Crash/ANR/Abnormal Exit Trend & Issue Explorer in Light Mode" width="100%" /> |

---

## What's New in `v1.12.0` — Pre-Incident Debugging Context

`v1.12.0` closes the gap between **statistical release gating** and **fast single-incident root-cause triage** while preserving Caliper's Zero-Lie math and Zero-PII-by-construction guardrails:

- **Audited Session Timelines & 200-Item Breadcrumbs**: Native-owned lowercase UUIDv4 `session_id` (30-min background rotation) + Go-JSON-budgeted 200-item / 32 KiB PII-scrubbed breadcrumb rings across Android, iOS, Flutter & RN, queried via RBAC-enforced `GET /v1/sessions/{session_id}/timeline` (fail-closed immutable audit trail) and rendered directly inside the Stability issue drawer.
- **Cold / Warm / Hot Launch Isolation & Screen Load (`TTID` / `TTFD`)**: Additive `launch_type` (`cold` | `warm` | `hot`) strictly isolates non-cold resumes from cold-start distributions; dedicated `screen_load` events compute success-only **TTID** and non-imputed **TTFD** (`ttfd_coverage_pct`, `DDSketch ±2%`, `n >= 10` gate) across Embedded WAL & ClickHouse.
- **Generic Parent/Child W3C Spans, Console Waterfall & OTLP Trace Export**: Lightweight `startSpan()` API with sanitized attributes and up to 16 checkpoints per span across all 4 SDKs, visualized in the interactive **Span Waterfall Explorer** and exported via `GET /v1/otlp/export/traces` + async OTLP Trace Push (checkpoints mapped to OTLP span `events`).
- **Opt-In Zero-PII Crash Wireframes & Layout Snapshots (Default OFF)**: Post-crash/ANR capture double-gated behind local `enableCrashDiagnosticArtifacts = false` AND remote `/v1/policy` default-OFF `"diagnostic_artifact"`. Walks public view/widget bounds only (never reads raw text or framebuffer pixels), persists SHA-256-verified blobs in `objectstore.Store`, and serves CSP-sandboxed audited previews (wireframe PNG + collapsible Layout Hierarchy Tree) in Console.

---

## Why Mobile Teams Choose Caliper APM

Most mid-to-large mobile apps run a **hybrid or cross-platform architecture**: **Native** powers performance-critical paths (cold start, home feeds, media, low-level networking) while **Flutter** or **React Native** powers rapidly iterating product screens. Mobile engineers usually get stuck between three broken options:

- **Client-only diagnostic libraries (Matrix / KOOM / xCrash)** capture rich local signals but lack a telemetry backend, cross-release statistical comparison, automatic symbolication, alerting, and CI release gating.
- **Heavy general-purpose observability stacks** demand 16–32 GB RAM and 10+ containers while missing mobile-specific semantics like Android `FrameMetrics` vs Flutter UI/Raster pipeline isolation, iOS 9-branch FOOM detection, 3-stage cold-start conservation, and cross-runtime bridge compression.
- **Closed-source SaaS APMs** are expensive black boxes that quietly average daily P90s or count zero-frame windows as 0% jank.

**Caliper APM** gives mobile teams **Native-first, bounded-overhead SDKs** (Android, iOS, plus first-class **Flutter** & **React Native** adapters) backed by a **single-binary Zero-CGO Go engine** that turns client telemetry into statistically honest release decisions.

---

## Mobile SDK Capabilities Matrix (Android · iOS · Flutter · React Native)

| Domain | Android SDK (Kotlin + C++ NDK · **Zero RN/Flutter Deps**) | iOS SDK (Swift SPM + `8.4 KiB` Pure C/Mach · **Zero RN/Flutter Deps**) | Flutter Adapter (`caliper_flutter` · **Zero 3rd-Party Dart Deps**) | React Native Adapter (Optional TS) |
|---|---|---|---|---|
| **Launches & Screen Loads (`TTID`/`TTFD`)** | 3-stage `cold` start (`Process.getStartElapsedRealtime`) + isolated `warm`/`hot` resumes + Activity/manual `screen_load` (`TTID` + optional `reportFullyDrawn` `TTFD`) | 3-stage `cold` start (`p_starttime`) + isolated `warm`/`hot` resumes + `startScreenLoad` (`TTID`/`TTFD`, 30s timeout) | Pure Flutter & Add-to-App cold start + `CaliperNavigatorObserver` auto `TTID` + explicit `reportFullyDrawn` `TTFD` | Attaches to Native cold start; `CaliperScreenLoadTracker` (`TTID`/optional `TTFD`) & multi-stage journeys |
| **Debugging Context & W3C Spans (`v1.12`)** | Native UUIDv4 `session_id`, 200-item/32 KiB PII-scrubbed breadcrumbs, `startSpan()` + checkpoints, opt-in default-OFF masked `View` wireframe PNG & `caliper.layout_snapshot.v1` | Native UUIDv4 `session_id`, 200-item/32 KiB breadcrumbs, `startSpan()` + checkpoints, opt-in default-OFF masked `UIWindow` wireframe PNG & layout snapshot (zero Watchdog deadlock) | Shares native `session_id`; 200-item breadcrumbs, `startSpan()`, opt-in default-OFF masked `Element` wireframe PNG & layout snapshot bridged to Native spool | Shares native `session_id`; 200-item breadcrumbs, `startSpan()` + checkpoints & bridge forwarding |
| **Fluency & Hangs** | Background `HandlerThread` `FrameMetrics` (API 31+ `DEADLINE` strictly isolated from API 26–30 `heuristic`), zero-frame isolation, main-thread `Looper` slow-dispatch + 20-msg history, `CaliperWatchdog` | `CADisplayLink` (120Hz ProMotion ready), background Mach `thread_suspend` + `vm_read_overwrite` real main-thread hang stack capture (never self-deadlocks) | `SchedulerBinding.addTimingsCallback` (`flutter_frame_timings` strictly isolated from Native); evaluates `max(build, raster)` vs refresh budget + **UI vs Raster** jank split | JS Event-Loop `LongTask` window aggregation correlated with Native fluency windows |
| **Crash / ANR / FOOM** | Chained Java handler + NDK `libcaliper_native.so` (**zero `libc++_shared.so`**, `sigaltstack` + `_Unwind_Backtrace` + `SIGQUIT` ANR forwarder) + API 30+ `ApplicationExitInfo` | Pure C Mach Exception + `sigaltstack` + corrupted-FP safe unwinder + **9-branch Foreground OOM (FOOM) state machine** + `MetricKit` callstack tree parser | `FlutterError.onError` + `PlatformDispatcher.onError` (obfuscated AOT & symbolic Dart stacks) + 100% Native NDK/Mach/ANR/FOOM reuse | Unhandled JS / Hermes error capture auto-symbolicated via Hermes `SourceMap v3` to original TS/TSX lines |
| **Network & Distributed Tracing** | `OkHttp` 5-stage waterfall (DNS / TCP / TLS / TTFB / Body + reuse) + allowlisted W3C `traceparent` + **Gradle ASM9 zero-boilerplate weaving** | `CaliperAutoURLSessionDelegate` transparent forwarding proxy (preserves SSL pinning & auth) + `URLSessionTaskMetrics` waterfall + W3C `traceparent` | `dart:io` `CaliperHttpOverrides` (`Dio` / `http` / `Image.network`) 5-domain denominator + allowlisted W3C `traceparent` (**~500× channel compression**) | `wrapFetchForDenominator` full 5-domain failure denominator (`42 ns/call`, **550× bridge traffic reduction**) |
| **CPU Profiling & Specialty Probes** | `CaliperCpuProfiler` Java stack sampler, `/proc` PSS/CPU, thermal/battery, zero-PII disk audit, WebView blank-screen/FCP, `@CaliperTrace` journeys | `CaliperIOSCPUProfiler` (hot-path zero-`dladdr` Mach PC sampler), `phys_footprint` / `getrusage`, thermal, disk audit, `WKWebView` probe, SwiftUI `.caliperScene()` | `CaliperNavigatorObserver` route scenes + `CaliperFlutter.startJourney()` multi-stage flows; one-click **Native / Flutter / RN** slicing in Console 2.4 | `recordCustomJourney` multi-stage flows; one-click **Native / Flutter / RN** slicing in Console 2.4 |
| **Build Plugins & Symbolication** | Gradle `io.caliper.apm.autoinstrument` & `io.caliper.apm.symbols` (verified on **AGP 8.7.3 + R8 8.7.18 + NDK 27**) | Fastlane `.dSYM` + IPA size plugin; pure-Go in-process Mach-O DWARF inline expansion + **Swift 5+ / Itanium C++ Demangler** | `caliper-symbols` / Gradle `flutterSymbolsDir` / Fastlane batch-upload `--split-debug-info`; pure-Go **Dart AOT DWARF** (multi-ABI Build-ID + `PC-1` + inline frames) | `caliper-symbols` uploads Hermes `.map` bundles; pure-Go VLQ decoder |

---

## Verified Physical-Device Release Overhead (2026-11-23)

Before shipping any APM SDK to production, mobile teams ask four questions: *Does it slow cold start? Drop frames? Bloat the binary? Ever crash the app?* Full methodology and raw distributions live in [`benchmarks/REPORT.md`](benchmarks/REPORT.md) (reproducible via `./benchmarks/collect-device-bench.sh`):

| Platform / Component | Release OFF vs ON Workload | Measured Delta |
|---|---|---|
| **Android Physical (`vivo V2343A`, Android 14 / AOT)** | 20 cold starts + 15-fling scroll + `TOTAL PSS` + APK | Cold Start **`+6.0 ms` P50 (`-1 ms` P95)** · Jank **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · Self-Crashes **`0 / 26`** |
| **iOS Physical (`iPhone 13 Pro Max`, 120Hz ProMotion, `-O`)** | 18 cold starts + 3×3s scroll + `phys_footprint` + Mach-O | Cold Start **`+3.98 ms` P50 (`+1.51 ms` P90)** · Jank **`+0.00%`** · Memory **`+0.34 MiB`** · CPU **`+0.10%`** · Binary **`+247.5 KiB`** · Self-Crashes **`0 / 20`** |
| **RN Adapter (`sdk-react-native`)** | 100k API calls + 10k LongTasks | **`42 ns / API call`** · **`550×`** bridge traffic reduction |
| **Go Single-Binary Server + Chaos Lab E2E** | 99,996-event gzip WAL replay + 11-assertion v1.12 Chaos E2E (4-engine symbolication + timelines + launch isolation + TTID/TTFD + spans/OTLP + masked artifacts + Webhooks) | **`33.6k–76.9k events/s`** · release compare **`0.17–0.90 ms`** · full 11-assertion E2E **`~3.4 s`** |

> *Honest benchmark note*: The physical-device Android (`vivo V2343A`) and iOS (`iPhone 13 Pro Max`) numbers above were measured on `v1.8.1` Release builds (`benchmarks/REPORT.md`). Physical-device Release OFF-vs-ON re-benchmarking for `caliper_flutter` ([`demo-app/flutter-sample`](demo-app/flutter-sample/README.md) `--dart-define=CALIPER_ENABLED=false|true`) and the new `v1.12` collectors (incl. opt-in masked artifact capture p50/p95 latency, tracked under `M4b-Bench` in [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md)) is intentionally never estimated before hardware execution.

---

## 3-Minute Mobile SDK Integration

### 1. Android (Pure Kotlin, Zero RN / Flutter Dependencies · [`docs/sdk-android.md`](docs/sdk-android.md))

One call in `Application.onCreate` wires 3-stage cold start, `FrameMetrics` fluency, NDK + Java crash capture, ANR/Looper tracing, resource sampling, disk audit, and remote log polling:

```kotlin
class MyApp : Application() {
    override fun onCreate() {
        super.onCreate()
        val config = CaliperConfig(
            endpointUrl = "https://apm.example.com",
            apiKey = BuildConfig.CALIPER_INGEST_KEY,
            resource = ResourceIdentity(
                appId = packageName,
                appVersion = BuildConfig.VERSION_NAME,
                buildNumber = BuildConfig.VERSION_CODE.toString(),
                gitSha = BuildConfig.GIT_SHA,
                installHash = InstallationHash.stableHex16(this), // Non-PII 16-64 hex
            ),
            tracePropagationTargets = listOf(".example.com"), // Allowlisted W3C traceparent
        )
        CaliperAndroidAgent.install(this, config)
    }
}

// Mark first meaningful content frame in your launch Activity:
window.decorView.post { CaliperAndroidAgent.markFirstContentFrame() }
```

Enable **zero-boilerplate Gradle ASM9 bytecode weaving (`OkHttp` + `@CaliperTrace`) + automated R8 symbol uploads** in `app/build.gradle.kts`:

```kotlin
plugins {
    id("io.caliper.apm.autoinstrument")
    id("io.caliper.apm.symbols")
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

### 2. iOS (Pure SwiftPM, Zero RN / Flutter / Third-Party Dependencies · [`docs/sdk-ios.md`](docs/sdk-ios.md))

Add `packages/sdk-ios` via Swift Package Manager and install in one line — wiring the `8.4 KiB` C/Mach crash core, 9-branch FOOM state machine, Mach watchdog, MetricKit, UIViewController scene tracking, thermal observer, and daily disk audit:

```swift
import CaliperSDK

let config = CaliperConfig(
    endpointURL: URL(string: "https://apm.example.com")!,
    apiKey: ProcessInfo.processInfo.environment["CALIPER_INGEST_KEY"],
    resource: ResourceIdentity(
        appID: Bundle.main.bundleIdentifier ?? "com.example.app",
        appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0",
        buildNumber: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1",
        installHash: InstallationHash.stableHex16()
    ),
    tracePropagationTargets: [".example.com"]
)
let client = CaliperIOSAgent.install(config: config)

// Launch first-frame marker / SwiftUI scene / SSL-pinning-safe URLSession proxy:
CaliperIOSAgent.markFirstContentFrame()
// SwiftUI: RootView().caliperScene("home_feed")
// Network: let session = CaliperAutoURLSessionDelegate.makeSession(client: client, forwardingTo: myDelegate)
// WKWebView: CaliperWKWebViewBridge.attach(to: webView.configuration.userContentController, client: client)
```

Upload `.dSYM` + exact IPA byte size automatically in `Fastfile`:

```ruby
caliper_upload_symbols(
  server_url: "https://apm.example.com",
  api_key: ENV["CALIPER_API_KEY"],
  app_id: "com.example.app",
  app_version: get_version_number,
  build_number: get_build_number,
  kind: "dsym",
  symbol_path: lane_context[SharedValues::DSYM_OUTPUT_PATH],
  binary_path: lane_context[SharedValues::IPA_OUTPUT_PATH] # Tracks exact IPA bytes with zero SDK overhead
)
```

### 3. React Native Hybrid Adapter (Optional TS Layer · [`docs/sdk-react-native.md`](docs/sdk-react-native.md))

Mounts onto the Native `CaliperClient` so sampling leases, offline queues, W3C `traceparent`, and device identity are never duplicated across JS and Native:

```ts
import { CaliperRNAdapter, wrapFetchForDenominator } from '@caliper-apm/react-native';
import { NativeModules } from 'react-native';

export const caliperRN = new CaliperRNAdapter({
  setScene: (scene) => NativeModules.CaliperRNBridge.setScene(scene),
  enqueueEvent: (kind, scene, windowId, payloadJson) =>
    NativeModules.CaliperRNBridge.enqueueEvent(kind, scene, windowId, payloadJson),
});

// 1. Aggregate logical API calls across 5 failure domains in JS memory (550x bridge reduction)
globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, {
  allowHosts: ['api.example.com'],
});
// 2. Align scene transitions with Native windows & flush per window
caliperRN.setScene('streaming_reader');
setInterval(() => caliperRN.flushWindow(), 30_000);
```

### 4. Flutter Adapter (`caliper_flutter` · Pure Flutter & Add-to-App · [`docs/sdk-flutter.md`](docs/sdk-flutter.md))

Zero third-party Dart dependencies; layers directly onto `CaliperAndroidAgent` & `CaliperIOSAgent` to combine **UI vs Raster** `flutter_frame_timings`, Dart AOT/symbolic error capture, and `dart:io` W3C tracing with full Native NDK/Mach/ANR/FOOM coverage (full runnable Chaos Lab app in [`demo-app/flutter-sample`](demo-app/flutter-sample/README.md)):

```dart
import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CaliperFlutter.init(
    CaliperFlutterConfig(
      endpointUrl: 'https://apm.example.com',
      apiKey: const String.fromEnvironment('CALIPER_API_KEY'),
      appId: 'com.example.app', appVersion: '1.1.0', buildNumber: '110',
      apiAllowlist: ['api.example.com'], tracePropagationTargets: ['api.example.com'],
      // Set attachToExistingNative: true for Add-to-App hybrids with an existing Native agent
    ),
  );
  runApp(MaterialApp(navigatorObservers: [CaliperNavigatorObserver()], home: const HomeScreen()));
}
```

### 5. `v1.12` Debugging Context: Breadcrumbs, Screen Load (`TTID`/`TTFD`), W3C Spans & Opt-In Masked Artifacts

```kotlin
// Android Kotlin (identical ergonomics on iOS Swift via CaliperIOSAgent & Flutter via CaliperFlutter)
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

// Opt-in post-crash/ANR masked wireframe PNG + layout tree (default OFF locally & in remote /v1/policy):
// CaliperAndroidAgent.install(this, config, options = CaliperAndroidAgentOptions(enableCrashDiagnosticArtifacts = true))
```

### 6. CI Symbol & Binary Size Upload (`r8_mapping` · `native_elf` · `dsym` · `hermes_sourcemap` · `flutter_dwarf`)

```bash
# Android R8 mapping + exact APK byte size
caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform android --version 1.1.0 --build 110 --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind r8_mapping --file app/build/outputs/mapping/release/mapping.txt \
  --binary-file app/build/outputs/apk/release/app-release.apk

# Flutter Dart AOT --split-debug-info directory (auto-uploads every ABI .symbols with Build-ID)
caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform android --version 1.1.0 --build 110 --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind flutter_dwarf --file build/symbols/android/
```

---

## Mobile Safety Guardrails & Coexistence With Existing Probes

1. **Zero RN / Flutter Dependencies in Native Cores**: Pure Native Android/iOS apps ship zero RN/JSI/Flutter/heavy transitive libraries (`libcaliper_native.so` has zero `libc++_shared.so` dependency; iOS Mach crash core is `8.4 KiB`).
2. **Zero Fragile Global Hooks + Built-In `CaliperExternalProbeBridge`**: Core SDKs avoid brittle private-API hooks while exposing `CaliperExternalProbeBridge` on both Android and iOS (`ingestExternalCrash`, `ingestExternalLagOrAnr` / `ingestExternalHangOrLag`, `ingestExternalHeapSnapshot`, `ingestExternalDiagnosticJourney`), so teams can feed existing **Matrix / KOOM / MetricKit / custom memory or lag probes** straight into Caliper's unified symbolication, heap dominator diff, and release gate.
3. **Fail-Closed Sampling & Bounded Offline Durability**: Deterministic **FNV-1a install-level policy leases** (`GET /v1/policy` with live rate & collector toggles), hard per-device 24h event caps, and bounded FIFO disk queues with exponential backoff circuit breakers prevent runaway traffic and OOMs.
4. **Privacy-First Diagnostics**: Non-PII hex `user_hash` / `install_hash` lookups, automatic email/phone/token PII scrubbing in `CaliperDiagnosticRingLog`, and TTL/byte-bounded remote log pull tasks recorded in an immutable audit trail.

---

## Architecture

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — End-to-End System Architecture (Native-First Mobile Edge, Pure-Go Zero-CGO Server Platform, Dual-Mode Storage, CI Gate & AI MCP)" width="100%" />
  </picture>
</p>

- **Data Plane vs. Control Loop**: Mobile SDKs push gzipped OTLP-aligned telemetry (`POST /v1/ingest`, W3C `traceparent`) while pulling deterministic FNV-1a sampling leases (`GET /v1/policy`) and bounded remote log tasks (`/v1/diagnostics/log-tasks/*`) back from the Go Core.
- **Zero-CGO All-in-One Server Platform**: `server/cmd/caliper` (`CGO_ENABLED=0`) unifies fail-closed multi-tenant RBAC, Zero-Lie `DDSketch (±2%)` statistical analytics & profiling, and pure-Go in-process symbolication (R8, SourceMap v3, Mach-O `.dSYM`/ELF `.so` DWARF, **Flutter Dart AOT DWARF**, Swift 5+ & Itanium C++, Breakpad) with zero external symbolicator sidecars.
- **Pluggable Dual-Mode Storage & Ecosystem**: Start in < 60s with embedded JSONL WAL + local artifacts (~50–100 MiB RAM), or scale horizontally onto **ClickHouse + PostgreSQL + S3/MinIO** via identical `storage.Store` / `objectstore.Store` interfaces — serving Console 2.4, `caliper-gate`, AI-Native MCP (`2025-06-18`), webhooks, and async OTLP/HTTP export with zero SDK changes.

---

## 1-Minute Backend Quickstart, CI Release Gate & AI MCP

### Launch Locally (< 1 Minute, Preloaded With 14-Day Regression Scenario)
```bash
# Option A: Docker Compose (Recommended)
git clone https://github.com/caliper-apm/caliper.git && cd caliper
docker compose up --build
# Option B: Zero-Docker local run (Go 1.23+ & Node 22+): ./scripts/dev-quickstart.sh
# Add Flutter UI/Raster + Dart AOT telemetry into any local server: seed-replay --include-flutter
# Open http://localhost:8080 to explore v1.0.0 -> v1.1.0 (regression) -> v1.2.0 (fix)
```
Run `./demo-app/chaos-lab/run-chaos-e2e.sh` (~3.4 seconds) to verify 11 live end-to-end assertions: 4-engine R8 / SourceMap / dSYM / **Flutter Dart AOT DWARF (`PC-1`)** symbolication, Flutter UI vs Raster fluency, live 502 fault injection + Feishu/Slack webhooks, audited **Session Timelines** + breadcrumbs, `cold`/`warm`/`hot` launch isolation, Zero-Lie **`screen_load` TTID/TTFD** gating, **Span Waterfalls + OTLP Trace `events`** export, and default-OFF **masked PNG/JSON artifact** upload + CSP-sandboxed audited serve.

### End-to-End Release & Debugging Loops
- **Zero-Lie Statistical Engine (Identical Across Embedded & ClickHouse)**: Pure-Go **DDSketch ($\alpha = 2\%$)** mergeable quantiles (`P50 / P90 / P95 / P99`) + `DDSketchKSTest` (never averaging daily P90s), missing days never zero-filled, zero-frame windows & fluency algorithms (`android_frame_metrics_*` / `ios_display_link` / `flutter_frame_timings`) strictly isolated, window-clustered fluency Z-test (`cluster_proportion_z`), **Benjamini-Hochberg FDR** correction across scenes, and `n >= 100` sample gates.
- **Pure-Go 6-Format Auto-Symbolicator**: In-process **R8/ProGuard**, **JS/Hermes SourceMap v3**, **Mach-O `.dSYM` / Android NDK ELF `.so` DWARF** (inline frame unwinding), **Flutter Dart AOT `--split-debug-info` DWARF** (multi-ABI Build-ID exact match + `PC - 1` + inline expansion, zero Dart SDK on server), **Swift 5+** (18/18 compiled symbols cross-verified against Apple `xcrun swift-demangle`) & **Itanium C++** demangling, and **Breakpad `.sym`**.
- **Automated CI Release Gate (`caliper-gate` + GitHub PR Action)**: Blocks regressions automatically (`0` PASS / `2` BLOCK / `3` GATED) with health score, symbol coverage checks, and same-kind binary size delta (`apk`/`aab`/`ipa` never mixed):
  ```bash
  caliper-gate --server http://127.0.0.1:8080 --platform android --baseline 1.0.0 --candidate 1.1.0 --format markdown
  ```
- **AI-Native MCP Server (`POST /v1/mcp` + `caliper-mcp`)**: Zero-dependency MCP JSON-RPC 2.0 (`2025-06-18`, Origin DNS-rebinding guard, fail-closed tenant RBAC, **zero server-side LLM API keys**) exposing `caliper_overview`, `caliper_compare_releases`, `caliper_evaluate_gate`, `caliper_scan_regressions`, `caliper_list_issues`, and `caliper_inspect_issue` (live symbolication) directly to **Cursor, Claude Code, Codex, and Antigravity**:
  ```json
  {
    "mcpServers": {
      "caliper-apm": {
        "command": "caliper-mcp",
        "args": ["--server", "http://127.0.0.1:8080"]
      }
    }
  }
  ```
- **Alerts, Full-Duplex OTLP & Cluster Scale-Out**: Sample-gated webhooks (**Feishu, Slack, Discord, generic JSON**), async **OTLP/HTTP Trace Push Exporter** (`--otlp-traces-endpoint` → Jaeger / Grafana Tempo / Datadog), and seamless scale-out to **ClickHouse + PostgreSQL + S3/MinIO + Kubernetes Helm** ([`docs/self-hosting.md`](docs/self-hosting.md)).
  > *Honest capability status*: Server flamegraphs, cross-release heap dominator diff, Android `CaliperCpuProfiler`, and iOS `CaliperIOSCPUProfiler` (Mach hot-path sampling) are implemented and CI-verified. Automated Dart VM / Hermes JS CPU sampling and optional client HPROF/heap trimmers remain on the v2.0 roadmap (and external probes can bridge in today via `CaliperExternalProbeBridge`).

---

## How Caliper Compares (Honest Ecosystem Positioning)

| Solution | License | Core Strengths | Where Caliper APM Differs |
|---|---|---|---|
| **Tencent Matrix / ByteDance (`btrace`/`ShadowHook`/`ByteHook`/`Tailor`) / Kuaishou KOOM / xCrash** | BSD-3 / Apache-2.0 / MIT | Best-in-class low-level device hooks, HPROF trimming, Perfetto tracing & leak analysis. | Client-only diagnostic libraries without a turnkey telemetry backend, symbolication pipeline, or release gate. Caliper enforces zero risky global hooks in core SDKs while offering `CaliperExternalProbeBridge` to ingest their findings into a full cloud-client loop. |
| **Sentry Self-Hosted** *(+ lightweight GlitchTip / Bugsink)* | FSL-1.1-Apache-2.0 *(converts to Apache-2.0 after 2 yrs)* | 30+ languages, Session Replay, huge plugin ecosystem. | Self-hosted Sentry requires 16–32 GB RAM and 20+ containers; GlitchTip/Bugsink focus on error tracking rather than mobile performance regression math. Caliper is pure OSI **Apache-2.0**, boots from a single zero-CGO Go binary, and focuses on Zero-Lie statistical release gating. |
| **Measure.sh** | Apache-2.0 | Modern open-source mobile observability (Android/iOS/Flutter/RN incl. Expo/KMP) centered on debugging context: session replay timelines with screenshots & layout snapshots, bug reports, funnels & user journeys, Android trigger-based Perfetto profiles, ANR thread-dump grouping, iOS app hangs, adaptive capture, and a broad MCP server + Slack agent. | Caliper differentiates on **Zero-Lie statistical rigor** (DDSketch ±2% across Embedded + ClickHouse, window-clustered Z-tests, BH-FDR, sample gates), **fluency semantics** (Android `FrameMetrics` / iOS `CADisplayLink` / Flutter UI-vs-Raster with zero-frame isolation), a built-in CI/CD `caliper-gate`, full-duplex OTLP, single-binary zero-CGO self-hosting (vs. a multi-container stack recommending 16 GB RAM), and pure-Go in-process symbolication. **`v1.12.0` ships** audited Session Timelines, 200-item breadcrumbs, `cold`/`warm`/`hot` launch isolation, `screen_load` TTID/TTFD, generic W3C Span Waterfalls, and default-OFF opt-in masked crash wireframes & layout snapshots; in-app bug reports, ANR thread-dump grouping, and Android `ProfilingManager` follow in v1.13 ([`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md)). Full comparison: [`docs/competitive/measure-sh.md`](docs/competitive/measure-sh.md). |
| **OpenTelemetry Mobile / Embrace OSS + Grafana / SigNoz** | Apache-2.0 | Vendor-neutral OTLP ecosystem unified with backend microservices. | Requires building mobile fluency/FOOM semantics, native dSYM/R8/SourceMap/Flutter DWARF symbolication & statistical release gates yourself. Caliper speaks OTLP ingress + async OTLP Trace Push while shipping the mobile workflow out of the box. |

---

## Documentation Hub

| Document | Description |
|---|---|
| [`docs/sdk-android.md`](docs/sdk-android.md) | Pure Kotlin Android SDK (`CaliperAndroidAgent`, `FrameMetrics`, NDK/ANR, ASM9 & R8 Gradle plugins, `vivo V2343A` benches) |
| [`docs/sdk-ios.md`](docs/sdk-ios.md) | Pure Swift SPM iOS SDK (`CaliperIOSAgent`, Mach crash/watchdog/CPU profiler, FOOM, MetricKit, Fastlane, `iPhone 13 Pro Max` benches) |
| [`docs/sdk-flutter.md`](docs/sdk-flutter.md) | First-class Flutter adapter (`caliper_flutter`, UI vs Raster `flutter_frame_timings`, `dart:io` W3C tracing, Dart AOT DWARF symbolication) |
| [`docs/sdk-react-native.md`](docs/sdk-react-native.md) | First-class React Native adapter (`wrapFetchForDenominator`, 550× bridge compression, Hermes SourceMap v3) |
| [`demo-app/flutter-sample/README.md`](demo-app/flutter-sample/README.md) | Runnable Flutter Sample & Chaos Lab app (`--dart-define=CALIPER_ENABLED` benchmark toggle, UI/Raster jank triggers, AOT upload script) |
| [`benchmarks/REPORT.md`](benchmarks/REPORT.md) | Physical-device Release OFF vs ON benchmark report & North Star performance gates |
| [`docs/architecture.md`](docs/architecture.md) | End-to-end topology, Zero-Lie histogram & statistical gate semantics, clean-room invariants |
| [`docs/self-hosting.md`](docs/self-hosting.md) | Embedded WAL single-binary vs ClickHouse + PG + S3 HA cluster, Helm, RBAC, PR gate & Prometheus |
| [`docs/competitive/measure-sh.md`](docs/competitive/measure-sh.md) | Honest capability comparison with Measure.sh (snapshot 2026-12-07) |
| [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md) | v1.12 roadmap & milestone verification status (`M1a`–`M6a` shipped; physical `M4b-Bench` tracked) |
| [`spec/session-context-contract.md`](spec/session-context-contract.md) | Cross-platform `session_id`, 200-item / 32 KiB Go-JSON breadcrumbs, launch types & span contract |
| [`spec/metrics-contract.md`](spec/metrics-contract.md) & [`NORTH_STAR.md`](NORTH_STAR.md) | Frozen architectural constitution & Zero-Lie metrics contract |

---

## License

Apache License 2.0 — see [`LICENSE`](LICENSE).
