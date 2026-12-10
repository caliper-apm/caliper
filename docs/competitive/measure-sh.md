# Caliper APM vs Measure.sh — Capability Comparison

> **Snapshot Date:** 2026-12-07  
> **Versions Compared:**
> - **Caliper APM:** `main` @ `1b58d00` (`CHANGELOG.md` through `v1.11.0`; local Git tags through `v1.9.0`; SDKs not yet published to public package registries).
> - **Measure.sh:** `main` @ `8efe2f1` (latest tagged platform release `0.15.2` on 2026-11-14; `main` preparing `0.16` with a message-queue upgrade; SDKs: `android-v0.24.1` [2026-12-03], `ios-v0.19.0` [2026-12-03, min iOS 15, SPM-only / CocoaPods removed], `measure_flutter` `0.10.1` [2026-12-04], `rn-v0.7.0` [2026-12-04], `kmp-v0.4.0` [2026-11-13]).
>
> **Method:** Comparison of Caliper APM's current repository against Measure.sh's public GitHub repository (`main`) and public documentation on `measure.sh/docs` as of 2026-12-07. Both projects evolve rapidly—facts will drift over time, and factual corrections are welcome via Pull Request.

---

## TL;DR

- **Divergent positioning:** Caliper APM focuses on **statistical rigor, mobile fluency semantics, and automated release gating** (`DDSketch ±2%`, KS/Z-tests, BH-FDR, `caliper-gate`, single-binary zero-CGO deployment). Measure.sh focuses on **debugging context and product analytics** (session replay timelines, masked screenshots, layout snapshots, shake-to-report bug reports, funnels, Android trigger-based Perfetto profiles, and a broad MCP + Slack agent surface).
- **Caliper's largest capability gap is pre-incident user context:** Caliper currently lacks full session replay timelines, crash screenshots, layout snapshots, gesture tracking, user journeys, and in-app bug reports—the core workflow around which Measure is built.
- **Measure's gaps align directly with Caliper's moats:** Frame/jank fluency metrics, statistical significance testing, CI/CD release gating, OTLP interoperability, and single-binary low-footprint hosting were not found in Measure's public docs as of 2026-12-07—all of which Caliper already ships and verifies.
- **Registry distribution is Caliper's largest adoption gap:** Measure already publishes SDKs across Maven Central, SwiftPM, npm, and pub.dev, whereas Caliper has not yet cut public registry releases.

---

## Deployment & Footprint

| Dimension | Caliper APM | Measure.sh |
|---|---|---|
| **Supported Platforms** | Android (Kotlin + NDK), iOS (Swift SPM + C/Mach), Flutter (`caliper_flutter`), React Native (optional TS adapter) | Android, iOS (min iOS 15, SPM-only; CocoaPods removed), Flutter, React Native (including Expo), Kotlin Multiplatform (KMP) |
| **Package Distribution** | Source / monorepo only so far (Maven Central, SwiftPM tagged release, npm, and pub.dev pending) | Published on Maven Central, SwiftPM, npm, and pub.dev |
| **Self-Host Topology** | Single zero-CGO Go binary (`~50–100 MiB` RAM with embedded JSONL WAL + local artifacts); optional scale-out to ClickHouse + PostgreSQL + S3/MinIO + Helm | Multi-container stack (`~17` containers: dashboard, api, agent, ingest, ingest-worker, alerts, cleanup, symbolicator, symboloader, migrator, ClickHouse, Postgres, Redis, MinIO, Iggy, clickstack, dbmate) |
| **Minimum Self-Host Resources** | Single laptop/VM (`< 60s` startup via `docker compose` or single binary) | Official minimum: **4 vCPU, 16 GB RAM, 100 GB disk** |
| **License & Business Model** | Apache-2.0, open-source self-hosted | Apache-2.0, open-source self-hosted + managed Measure Cloud with metered billing |

---

## Capability Matrix

| Domain | Caliper APM | Measure.sh | Leader |
|---|---|---|---|
| **Fluency & Jank** | Android `FrameMetrics` (API 31+ `DEADLINE` isolated from API 26–30 heuristics), iOS `CADisplayLink` (120 Hz ready), Flutter UI vs. Raster `flutter_frame_timings`, zero-frame window isolation, RN `LongTask` | Frame/jank/fluency metrics not found in public docs as of 2026-12-07 | **Caliper** |
| **Startup & Screen Load** | 3-stage monotonic cold start (`native + runtime + first_frame <= total`); no warm/hot launch or TTID screen-load spans | Cold, warm, and hot launch tracking plus TTID screen-load spans | **Measure** |
| **JVM / Swift Crashes** | In-house Kotlin/Java and Swift/ObjC crash capture | In-house Android crash capture; iOS built on KSCrash `2.6.1` | Parity |
| **Native Crashes** | In-process Android NDK signal handler across all API levels + `SIGQUIT` ANR forwarder; iOS `8.4 KiB` pure-C/Mach exception core | Android native crashes read `ApplicationExitInfo` tombstones (**Android 12+ only, off by default** via `enableNativeCrashReporting`) | **Caliper** |
| **ANR & App Hangs** | Android `SIGQUIT` ANR forwarder, main-thread `Looper` slow-dispatch tracer, watchdog main-thread stack capture (Android & iOS Mach) | Android 11+ full ART thread-dump collection with grouping by blocking frame / lock holder; iOS app hangs (`2s` threshold) classified as **recovered vs. killed** | **Measure** |
| **OOM & Memory** | iOS 9-branch Foreground OOM (FOOM) state machine; Android PSS/RSS and iOS `phys_footprint` sampling; cross-release trimmed heap dominator diff | Java heap, RSS, PSS, and native heap tracking; "high memory sessions" classified per device-memory tier | Complementary |
| **Production Profiling** | Java and iOS Mach stack-sampling CPU flamegraphs; cross-release heap dominator diff; `CaliperExternalProbeBridge` | Profiles page ingesting Android trigger-based **Perfetto traces and heap dumps** (app fully drawn, ANR, OOM, cold start, excessive CPU; Android 17 triggers supported) | **Measure** |
| **Network Monitoring** | 5-stage transport waterfall (DNS / TCP / TLS / TTFB / Body), 5-domain logical failure denominator, allowlisted automatic W3C `traceparent` injection | Endpoint-pattern normalization, status codes, latency trends, request timeline, connectivity change events, optional Dio JSON body capture | Complementary |
| **Session Replay, Screenshots & Layout Snapshots** | Not implemented (audited UID/session event lookup and bounded remote ring-log pull exist) | Core capability: chronological session timeline (gestures with control labels, navigation, HTTP, lifecycle, CPU/memory), masked crash screenshots, layout snapshots with 3D view | **Measure** |
| **Bug Reports, Funnels & User Journeys** | Custom multi-stage business journeys only; no in-app bug reports, funnels, or navigation-flow graphs | Shake/SDK bug reports, screen-to-screen user journeys, conversion funnels (each step drills into errors, traces, network, and replays), custom events, logs | **Measure** |
| **Custom Tracing** | `@CaliperTrace` method annotation (Gradle ASM9) and multi-stage custom journeys | Generic parent/child span API with checkpoints, attributes, deferred/backdated spans, and sampling | **Measure** |
| **Statistics & Release Gating** | Pure-Go `DDSketch (±2%)` across Embedded & ClickHouse, `DDSketchKSTest`, window-clustered Z-test, Benjamini-Hochberg FDR, sample-size gates, CI/CD `caliper-gate` + GitHub PR Action, same-artifact-kind binary-size gate | Version-over-version deltas and app-size monitoring; statistical significance testing and CI release gates not found in public docs as of 2026-12-07 | **Caliper** |
| **Symbolication** | Pure-Go in-process 6-format engine (R8/ProGuard, Hermes SourceMap v3, Mach-O `.dSYM` / ELF `.so` DWARF, Flutter Dart AOT DWARF, Breakpad `.sym`) + in-process Swift 5+ & Itanium C++ demanglers | External Sentry `symbolicator` sidecar; additionally supports **OTA update symbolication** (CodePush / Expo Updates) | Trade-off (Caliper simpler ops; Measure covers OTA) |
| **Remote Capture Config** | `/v1/policy` deterministic FNV-1a install-level leases (`rate_ppm`, `lease_ttl_ms`, `max_events_24h`, `enabled_collectors`) | Adaptive Capture: per-severity sampling and replay duration, screenshot/layout-snapshot toggles, iOS hang threshold, plus local SDK overrides | **Measure** |
| **Open Standards / Interop** | OTLP/HTTP trace & log ingest, OTLP metrics export, async OTLP trace push (`traceparent` CLIENT spans) | W3C `traceparent` header helper only; OTLP ingest/export not found in public docs as of 2026-12-07 | **Caliper** |
| **Alerting** | Sample-gated threshold rules (including P95/P99) with cooldown deduplication to Feishu, Slack, Discord, and generic JSON webhooks | Crash/ANR/hang spike alerts, bug-report notifications, and daily summaries over Slack and email | Complementary |
| **AI & MCP** | 6 tools over stdio + HTTP (`POST /v1/mcp`), tenant RBAC, **zero server-side LLM keys** | **63 MCP tools** over Streamable HTTP + OAuth (including funnel CRUD and bug-report status updates) + Slack LLM agent (requires server-side LLM key) | **Measure** |
| **Accounts & Teams** | API-key Bearer auth with 4-tier RBAC (`ingest_only`, `viewer`, `operator`, `admin`) and immutable audit logs | Multi-team workspaces, Google/GitHub OAuth, SMTP email, ClickHouse row-level team isolation | **Measure** |
| **Specialty Mobile Probes** | WebView/WKWebView FCP & blank-screen probe, thermal/battery probe, zero-PII bounded disk audit, `CaliperExternalProbeBridge` for Matrix/KOOM | WebView and thermal probes not found in public docs as of 2026-12-07 | **Caliper** |
| **Published SDK Overhead** | Android `vivo V2343A`: `+6.0 ms` cold-start P50; iOS `iPhone 13 Pro Max`: `+3.98 ms` cold-start P50 | Android `Pixel 4a` (labeled `v0.16.0`): `+17.5–31.3 ms` TTID (`24.3 ms` median); iOS microbenchmarks (e.g., `trackEvent` p95 `32 µs`, screenshot `59 ms`) | **Not directly comparable** (see caveat below) |

---

## Where Caliper Leads

- **Zero-Lie statistical rigor and CI/CD release gating:** Caliper treats release decisions as a statistical problem rather than eyeballing raw averages. Pure-Go `DDSketch (±2%)`, `DDSketchKSTest`, window-clustered fluency Z-tests, Benjamini-Hochberg FDR correction, strict sample gates, and same-artifact-kind binary-size checks feed directly into `caliper-gate` and its GitHub PR Action so regressions block merges automatically.
- **Mobile fluency semantics:** Caliper isolates Android `FrameMetrics` `DEADLINE` (API 31+) from older heuristics, supports 120 Hz `CADisplayLink` on iOS, splits Flutter `flutter_frame_timings` into Dart UI-thread vs. Skia/Impeller Raster-thread jank, and never counts zero-frame windows as 0% jank.
- **Single-binary self-hosting and pure-Go symbolication:** Teams can run the entire backend—including 6-format DWARF/R8/SourceMap/Flutter AOT symbolication and Swift 5+/C++ demangling—from one zero-CGO Go binary in ~50–100 MiB RAM before scaling out to ClickHouse + PostgreSQL + S3/MinIO, avoiding an external symbolicator sidecar and a 17-container baseline.
- **Broad native crash reach, OTLP interop, and specialty probes:** In-process NDK crash handling works below Android 12; full OTLP ingest/export connects mobile telemetry to existing backend observability stacks; and built-in WebView, thermal, disk-audit, and `CaliperExternalProbeBridge` integrations cover real-world hybrid-app failure modes without risky global hooks.

---

## Where Measure Leads

- **Pre-incident debugging context:** Measure's chronological session replay timelines—combining labeled user gestures, screen navigation, network calls, lifecycle events, CPU/memory curves, masked crash screenshots, and 3D layout snapshots—dramatically shorten root-cause reproduction for UI and state-driven bugs.
- **Trigger-based Android profiling and ANR/hang precision:** Using Android's public profiling triggers to pull real Perfetto traces and heap dumps from production (including Android 17 triggers), grouping Android 11+ ANRs via full ART thread dumps, and classifying iOS hangs into recovered vs. OS-killed provide high-signal OS evidence.
- **Product-adjacent workflows and flexible tracing:** In-app shake bug reports, conversion funnels tied directly to drop-off errors/replays, user journey graphs, cold/warm/hot launch + TTID tracking, and a generic parent/child span API cover product and performance debugging loops that Caliper does not yet address.
- **Ecosystem maturity and AI breadth:** Measure ships published packages across all major mobile registries (plus Expo and KMP support, OTA symbolication, OAuth/teams, email digests, and Adaptive Capture) and exposes 63 OAuth-backed MCP tools covering almost every dashboard read and mutation workflow.

---

## Caveat: Overhead Numbers Are Not Directly Comparable

Published SDK overhead figures from the two projects **cannot be compared head-to-head**:

- **Different hardware & OS versions:** Caliper benchmarked on a physical `vivo V2343A` (Android 14) and `iPhone 13 Pro Max` (120 Hz ProMotion), whereas Measure's published Android numbers use a `Pixel 4a` (Android 13) and its iOS results report per-operation microbenchmarks rather than end-to-end cold-start deltas.
- **Different metrics & build labels:** Caliper reports end-to-end cold-start P50/P90/P95 deltas, whereas Measure reports Android TTID median (`+17.5–31.3 ms`, median `24.3 ms`, currently documented on `main` ahead of `v0.16.0` and subject to change before release).
- **Future verification:** Any direct overhead claim between the two SDKs should come from a reproducible **same-device, same-app, Release-build A/B benchmark** running both SDKs under identical workloads and timing anchors.

---

## What Caliper Will and Will Not Adopt

- **Approved additions:** Closing Caliper's highest-leverage gaps—session timelines, opt-in masked crash screenshots & layout snapshots, warm/hot launch + TTID + generic spans, Android ANR thread-dump grouping, iOS hang recovered/killed classification, Android `ProfilingManager` triggers, finer-grained policy controls, registry publishing, and broader MCP tooling—are tracked in the approved v1.12 roadmap [`docs/roadmap-v1.12.md`](../roadmap-v1.12.md). In-app bug reports are scheduled for v1.13 (`P1-7`), while product-analytics funnels and navigation-flow user journeys are deferred (out of scope for v1.12/v1.13).
- **Explicit non-adoptions:**
  - **Server-side LLM Slack agent:** Caliper intentionally avoids server-side LLM API keys and cloud-model lock-in; AI access stays on the client side via RBAC-enforced MCP (`POST /v1/mcp` and `caliper-mcp`).
  - **Heavy multi-container default stack:** Single-binary zero-CGO startup in under 60 seconds is a core architectural pillar (`NORTH_STAR.md`); ClickHouse + PostgreSQL + S3 remains an optional scale-out mode, never a prerequisite to run Caliper.

---

## Sources

- Measure.sh GitHub repository: https://github.com/measure-sh/measure
- Measure.sh documentation hub: https://measure.sh/docs
- Measure.sh MCP server docs: https://measure.sh/docs/mcp
- Measure.sh Adaptive Capture docs: https://measure.sh/docs/adaptive-capture
- Measure.sh self-hosting guide: https://measure.sh/docs/hosting
- Measure.sh SDK performance impact benchmarks: https://measure.sh/docs/performance-impact
- Measure.sh trigger-based profiling docs: https://measure.sh/docs/performance-tracing/profiling
- Measure.sh error monitoring docs: https://measure.sh/docs/error-monitoring
- Measure.sh funnels docs: https://measure.sh/docs/funnels
- Measure.sh session replay docs: https://measure.sh/docs/session-replay
- Measure.sh October 2026 product update blog: https://measure.sh/blog/off-the-main-thread-october-2026
