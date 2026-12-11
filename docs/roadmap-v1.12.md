# Caliper APM — v1.12 Debugging Context Roadmap (Approved)

> **Status: APPROVED — 2026-12-07.** Approved by the project owner (decision details delegated, recorded below). This roadmap extends beyond the frozen North Star stage list (v0.1 / v0.5 / v1.0) in [`NORTH_STAR.md`](../NORTH_STAR.md) and does not modify `NORTH_STAR.md`.

---

## North Star Alignment & Non-Negotiable Gates

This roadmap targets **Outcome 2 (Trustworthy Regression Detection & Root-Cause Speed)** in [`NORTH_STAR.md`](../NORTH_STAR.md): maintaining end-to-end fault attribution SLA `< 30 s` and compressing routine crash/hang/slow-screen triage to `< 5 min` by adding structured pre-incident debugging context without compromising Caliper's statistical rigor or ultra-low Release overhead. See [`docs/competitive/measure-sh.md`](competitive/measure-sh.md) for the full capability gap analysis that motivates these items.

Every deliverable in this proposal MUST satisfy all five permanent gates before merging:
1. **Overhead Veto Power (Outcome 1):** Every new client collector MUST pass reproducible physical-device Release OFF-vs-ON benchmarks (`benchmarks/collect-device-bench.sh`) staying within Outcome 1 budgets (Cold start P95 `≤ 15 ms` or `≤ 1.5%`, Android PSS / iOS `phys_footprint` `≤ 4 MiB`, active CPU `≤ 1%` of a single core, binary delta `< 300 KB` Android / `< 500 KB` iOS, `0` self-induced crashes).
2. **No Private APIs or Unsafe Swizzling:** Only public, documented OS APIs are permitted; all collector paths remain fail-closed and off the main thread.
3. **Zero-PII Default:** Sensitive visual/text capture is opt-in and aggressively masked by default; session lookups remain RBAC-gated and written to immutable audit logs.
4. **Real-Data-Only Console:** Every new Console view or drawer must be powered 100% by live backend ingestion (`POST /v1/ingest`) and verified against seeded/Chaos data (`AGENTS.md` §5).
5. **Native-First Separation:** `packages/sdk-android` and `packages/sdk-ios` retain zero dependency on React Native, Hermes, or Flutter tooling.

---

## Proposed Scope

### P0 — v1.12 Core (Debugging Context & Startup Completeness)

#### P0-1 · Session Timeline & Bounded Breadcrumb Ring Buffer
- **Problem:** Compared with Measure.sh's chronological session replay timelines, Caliper currently exposes only audited UID/session event lookup and bounded remote ring-log pulls—engineers cannot inspect the chronological sequence of screens, lifecycle transitions, network calls, and logs that immediately preceded a crash, ANR, or hang.
- **Design Sketch:**
  - **Server API & Storage:** Add `GET /v1/sessions/{session_id}/timeline` (and `?session_id=` on `GET /v1/sessions/lookup`) in `server/internal/collector/http.go` building directly on `GET /v1/sessions/lookup` and `SummarizeEvent` (`server/internal/storage/embedded.go`), with identical ClickHouse query parity (`server/internal/storage/clickhouse/`). Preserve fail-closed RBAC and immutable audit logging on every lookup.
  - **Protocol & SDKs:** Extend the existing React Native `addBreadcrumb` bridge (`packages/sdk-react-native/src/bridge.ts`) into a native bounded breadcrumb ring buffer in `packages/sdk-android/` and `packages/sdk-ios/` (capturing navigation, lifecycle, network summary references, and diagnostic log markers) and attach breadcrumbs to `crash`, `anr`, and `abnormal_exit` payloads (`server/internal/protocol/types.go`, `spec/protocol/events.schema.json`).
  - **Console:** Add an interactive Session Timeline drawer inside the Stability issue detail view (`console/src/pages/StabilityPage.tsx`) backed strictly by the live timeline endpoint.
- **Implementation Note (M1a, 2026-12-07):** `StabilityPayload.breadcrumbs` already existed with a 32-item cap. M1a raised the server/schema cap to 200 items / 32 KiB serialized size with strict per-field limits (`timestamp_ms > 0`, `category` 1–32 chars, `message` ≤ 256 chars), added optional envelope `session_id` (`^[A-Za-z0-9-]{8,64}$`), indexed `session_id` and stability breadcrumbs in Embedded WAL and ClickHouse timelines, and wired audited `GET /v1/sessions/lookup?session_id=` and `GET /v1/sessions/{session_id}/timeline`. SDK emission lands in M2.
- **Privacy & Overhead Gates:** Hard caps of `≤ 200` breadcrumbs and `≤ 32 KiB` serialized payload per event; automatic PII scrubbing reusing `CaliperDiagnosticRingLog` regex rules; O(1) lock-free/bounded ring buffer with zero main-thread I/O.
- **Exit Criteria (`AGENTS.md` §4):**
  - `Implemented` + `Contract-Verified`: Schema + golden contract tests pass for breadcrumb bounds across Android, iOS, TS, and Go.
  - `E2E-Verified`: Chaos Lab crash triggers attach breadcrumbs and render a complete session timeline in `StabilityPage.tsx` on both Embedded WAL and ClickHouse.
  - `Benchmark-Verified`: Physical OFF-vs-ON benchmarks confirm zero measurable regression against Outcome 1 budgets.

#### P0-2 · Opt-In Crash Screenshots & Layout Snapshots
- **Problem:** Measure.sh pairs crashes and ANRs with masked screenshots and lightweight layout snapshots, letting engineers see exact UI state at failure time; Caliper currently provides stack traces and metrics without visual UI state.
- **Design Sketch:**
  - **SDKs (`packages/sdk-android/`, `packages/sdk-ios/`, `packages/sdk-flutter/`):** Implement an opt-in capture hook triggered **only** after a fatal crash or ANR/hang is detected—never continuous background frame recording. Mask all text and image regions by default (Zero-PII default) and generate a bounded JSON layout snapshot (view bounds, class names, accessibility/semantic identifiers only—no raw text content).
  - **Storage & Policy:** Store binary/compressed artifacts via existing `objectstore.Store` (`server/internal/storage/objectstore/`) with bounded byte limits and retention TTL; gate enablement behind an explicit collector flag in `storage.SamplingPolicy` (`server/internal/storage/store.go`).
  - **Console:** Render masked screenshot preview and collapsible layout hierarchy tab inside the `StabilityPage.tsx` issue detail drawer.
- **Privacy & Overhead Gates:** **Default OFF**; full text and image masking enabled by default when opted in; never runs continuously; must pass physical OFF-vs-ON Release benchmarks and publish measured capture-cost latency (p50/p95) alongside `benchmarks/REPORT.md`.
- **Exit Criteria (`AGENTS.md` §4):**
  - `Implemented` + `Contract-Verified`: Masking unit tests verify zero unmasked text/image leaks and strict payload caps; policy default-OFF verified.
  - `E2E-Verified`: Opted-in demo crash uploads masked artifact to `objectstore.Store` and renders in `StabilityPage.tsx`.
  - `Benchmark-Verified`: Physical-device OFF-vs-ON benchmark passes Outcome 1 budgets and documents single-capture latency.

#### P0-3 · Startup & Screen-Load Completeness + Generic Span API
- **Problem:** Caliper currently tracks only 3-stage cold start (`protocol.StartupPayload.ColdStart`) and `@CaliperTrace` / custom journeys, whereas Measure.sh covers cold/warm/hot launches, TTID screen-load spans, and a general parent/child span waterfall API.
- **Design Sketch:**
  - **Launch Types:** Add `launch_type` (`"cold" | "warm" | "hot"`) to `protocol.StartupPayload` (`server/internal/protocol/types.go`, `spec/protocol/events.schema.json`) while remaining 100% backward compatible with the existing `cold_start` boolean. Update Embedded WAL, ClickHouse (`server/internal/storage/clickhouse/`), and analytics (`server/internal/analytics/`) to slice strictly by `launch_type`.
  - **Screen Load (TTID/TTFD):** Add a dedicated `screen_load` event kind capturing Time to Initial Display (TTID) and optional Time to Full Display (TTFD) across Android, iOS, Flutter, and RN.
  - **Generic Span API & Waterfall:** Expose a lightweight parent/child span API (attributes, checkpoints, bounded depth/count) across native and hybrid SDKs, reusing existing W3C `trace_id`/`span_id` fields and OTLP trace export (`server/internal/otlp/`), paired with an interactive waterfall view in `console/`.
- **Privacy & Overhead Gates:** **Zero-Lie invariant:** never mix `cold`, `warm`, and `hot` launch durations in a single histogram, DDSketch, or statistical comparison; apply the same `n >= 10` / `n >= 100` sample gates and `DDSketch (±2%)` math.
- **Exit Criteria (`AGENTS.md` §4):**
  - `Implemented` + `Contract-Verified`: Backward compatibility with legacy `cold_start`-only payloads verified; launch-type isolation tested in `server/internal/analytics/`.
  - `E2E-Verified`: Seeded and live multi-launch + nested-span flows render waterfalls in Console and export valid OTLP spans.
  - `Benchmark-Verified`: Physical-device OFF-vs-ON overhead passes Outcome 1 gates.

---

### P1 — v1.13 Candidates (Diagnostic Depth)

#### P1-4 · Android ANR Thread-Dump Grouping & iOS Hang Outcome Classification
- **Problem:** Measure.sh parses full Android 11+ ART thread dumps to group ANRs by the actual blocking frame or lock-holding thread, and classifies iOS hangs as `recovered` vs. `killed`. Caliper's current ANR and watchdog pipelines can be made sharper for root-cause deduplication.
- **Design Sketch:**
  - **Android (`packages/sdk-android/`, `server/internal/symbolicator/`, `server/internal/storage/`):** Read `ApplicationExitInfo.getTraceInputStream()` on Android 11+ with strict size bounds, extract the main-thread block point and lock-holder thread signature, and feed that signature into issue fingerprinting.
  - **iOS (`packages/sdk-ios/`):** Persist lightweight watchdog hang state to disk so the next app launch deterministically classifies prior hangs as `recovered` (main thread unblocked before termination) vs. `killed` (OS terminated while hung).
- **Privacy & Overhead Gates:** Public OS APIs only (`ApplicationExitInfo` on API 30+, bounded state file on iOS); zero private APIs; off-main-thread parsing and upload.
- **Exit Criteria (`AGENTS.md` §4):** `Implemented`, `Contract-Verified` (deterministic grouping vectors), `E2E-Verified` (Chaos Lab lock-contention ANR and iOS hang scenarios), and `Benchmark-Verified`.

#### P1-5 · Android Trigger-Based Perfetto & Heap Capture (`ProfilingManager`)
- **Problem:** Measure.sh collects real OS-triggered Perfetto traces and heap dumps on Android (including Android 17 triggers). Caliper's v2.0 roadmap already notes optional client trace/heap capture, and Android's public `ProfilingManager` API fits Caliper's zero-private-API rule.
- **Design Sketch:**
  - **Android (`packages/sdk-android/`):** Register bounded OS-managed profiling triggers via the public `android.os.ProfilingManager` API (ANR, OOM, cold start, app fully drawn, excessive CPU) with strict sampling and upload byte caps.
  - **Server & Console:** Persist bounded profile artifacts in `objectstore.Store`, index metadata in `server/internal/storage/`, and surface downloadable/Perfetto-openable profile links from `console/src/pages/DiagnosticsPage.tsx`.
- **Privacy & Overhead Gates:** Default OFF or tightly sampled via `/v1/policy`; public `ProfilingManager` API only; bounded artifact size and retention TTL; zero raw PII strings exposed in Console summaries.
- **Exit Criteria (`AGENTS.md` §4):** `Implemented`, `E2E-Verified` (trigger artifact ingested and linked from `DiagnosticsPage.tsx`), and `Benchmark-Verified`.

#### P1-6 · Adaptive Capture Granularity (`/v1/policy`)
- **Problem:** Measure.sh's Adaptive Capture lets operators tune sampling rates, replay windows, screenshot toggles, and hang thresholds per severity from the dashboard without shipping a new build. Caliper's `storage.SamplingPolicy` (`server/internal/storage/store.go`) currently supports only a single `rate_ppm`, `lease_ttl_ms`, `max_events_24h`, and `enabled_collectors` slice.
- **Design Sketch:**
  - Extend `storage.SamplingPolicy` and `GET/PUT /v1/policy` (`server/internal/collector/http.go`, Embedded + PostgreSQL MetaStore) with optional per-severity sampling rates (fatal, unhandled, handled), breadcrumb/timeline retention windows, and opt-in screenshot/snapshot collector toggles while preserving backward-compatible defaults.
  - Enforce fail-closed remote-only safe defaults (no accidental 100% screenshot capture on misconfiguration).
- **Privacy & Overhead Gates:** Deterministic FNV-1a lease semantics remain invariant across all platforms (`packages/sdk-core/fixtures/contract-vectors.json`); hard 24h device quota remains enforced.
- **Exit Criteria (`AGENTS.md` §4):** `Implemented`, `Contract-Verified` (shared policy lease vectors), and `E2E-Verified` (live policy update verified via Console `OperationsPage.tsx`).

#### P1-7 · In-App Bug Reports (Shake / SDK Call)
- **Problem:** Measure.sh provides shake-to-report and SDK-triggered bug reports bundled with screenshots and session timelines, cutting QA/support reproduction loops.
- **Design Sketch:**
  - **SDKs (`packages/sdk-android/`, `packages/sdk-ios/`, `packages/sdk-flutter/`, `packages/sdk-react-native/`):** Provide an opt-in shake gesture listener and explicit SDK trigger API that captures a user note, attaches the current session timeline (`P0-1`) plus an optional masked screenshot (`P0-2`), and uploads bounded attachments via `objectstore.Store`.
  - **Server & Console:** Add bug-report ingestion, `open`/`closed` triage status workflow, webhook alert hook (`server/internal/alerts/`), and a real-data Bug Reports list/detail view in `console/`.
- **Privacy & Overhead Gates:** Reuses Zero-PII default masking from `P0-2` and strict attachment count/byte caps; shake detection is opt-in and off by default so passive Release overhead stays zero.
- **Exit Criteria (`AGENTS.md` §4):** `Implemented`, `Contract-Verified` (attachment bounds and masking tests), `E2E-Verified` (demo trigger → `objectstore.Store` → Console triage & alert webhook), and `Benchmark-Verified`.

---

### P2 — Ecosystem & Productization Backlog

- **P2-8a · Public Registry Distribution (Highest Adoption Lever — Can Run in Parallel):** Publish versioned SDK artifacts to **Maven Central** (`sdk-android` + Gradle plugins), **SwiftPM** tagged release (`sdk-ios`), **npm** (`@caliper-apm/react-native`), and **pub.dev** (`caliper_flutter`). *Design sketch:* wire release automation in `.github/workflows/release.yml` and `.goreleaser.yaml`. *Exit criteria:* `E2E-Verified` clean-room consumer sample builds against published registries.
- **P2-8b · Expanded MCP Toolset (`6` → `24` Tools) + Optional HTTP/OAuth:** Extended `server/internal/mcp/` to **24** single-purpose read-only tools covering audited session timelines & Zero-PII layout snapshots (`PermSessionLookup` + fail-closed audit logs), isolated Cold/Warm/Hot startups, fluency, resources, `screen_load`, per-span metrics & trace waterfalls, network waterfalls/samples, custom journeys, trends, breakdowns, releases, symbols, and redacted ops health while retaining **zero server-side LLM API keys** and strict tenant RBAC *(Implemented + E2E-Verified in Chaos Lab assertion #12; optional Streamable HTTP OAuth consent remains future backlog)*.
- **P2-8c · Email Alerts & Daily Summary Digest:** Add optional SMTP channel and scheduled daily release-health summaries to `server/internal/alerts/`. *Exit criteria:* `Implemented` + `E2E-Verified` via local SMTP sink.
- **P2-8d · OAuth Login & Multi-Team Workspaces:** Add optional Google/GitHub OAuth and team-scoped workspaces on top of existing `server/internal/auth/` RBAC while keeping single-binary API-key mode zero-config. *Exit criteria:* `Implemented` + `E2E-Verified`.
- **P2-8e · Expo Config Plugin:** Add an Expo config plugin under `packages/sdk-react-native/` for managed/prebuild React Native apps. *Exit criteria:* `Implemented` + `E2E-Verified` against an Expo sample project.
- **P2-8f · OTA Update Symbolication:** Support CodePush / Expo Updates bundle-versioned SourceMap resolution in `server/internal/symbolicator/`. *Exit criteria:* `Implemented` + `Contract-Verified` + `E2E-Verified`.
- **P2-8g · Kotlin Multiplatform (KMP) Adapter (On Demand):** Optional KMP facade over `sdk-android` and `sdk-ios` if community demand materializes, preserving zero KMP deps in native cores. *Exit criteria:* `Implemented` + `E2E-Verified`.

---

## Owner Decisions (2026-12-07)

All four scoping decisions were delegated by the project owner on 2026-12-07 and are recorded below:

1. **v1.12 Approved (`P0-1`, `P0-2`, `P0-3`):** Approved as the next delivery stage (Session Timeline, Opt-In Masked Crash Screenshots & Layout Snapshots, and Startup/Screen-Load Completeness + Generic Spans) without altering frozen [`NORTH_STAR.md`](../NORTH_STAR.md).
2. **Funnels & Navigation-Flow User Journeys — Deferred (Out of Scope for v1.12 & v1.13):** These belong to product analytics rather than performance/stability APM; existing `custom_scene` journeys already cover business-flow timing, and funnels will only be reconsidered via an explicit future North Star amendment.
3. **In-App Bug Reports (Shake / SDK Call) — Assigned to P1 (v1.13, `P1-7`):** Bug reports directly reuse the `P0-1` session timeline and `P0-2` masked-capture pipeline, so building them after v1.12 avoids duplicating infrastructure.
4. **Crash Screenshot & Layout Snapshot Policy Confirmed:** Default **OFF**; when enabled via policy, **all text and images are masked by default**; a single capture runs **only after a fatal crash or ANR/hang is detected** (never continuous recording).

**Explicit Non-Goals (Will Not Adopt):**
- **Server-side LLM Agent (e.g., Slack LLM bot):** Conflicts with Caliper's zero server-side LLM key design; AI debugging remains client-driven via RBAC-enforced MCP.
- **Multi-container mandatory default deployment:** Single-binary zero-CGO startup in `< 60 s` remains non-negotiable; ClickHouse + PostgreSQL + S3 stays an optional scale-out mode.

---

## Milestone Checklist (v1.12 — Approved)

- [x] **M1a · Session ID, Breadcrumb Bounds & Launch Type (Server):** Added optional envelope `session_id`, 200-item / 32 KiB per-field breadcrumb bounds, `StartupPayload.launch_type` (`cold`/`warm`/`hot`, Zero-Lie cold-only aggregation preserved), Embedded WAL + ClickHouse timeline parity, and audited `GET /v1/sessions/lookup?session_id=` + `GET /v1/sessions/{session_id}/timeline`. *(Implemented + Contract-Verified via Go protocol/Embedded/ClickHouse/collector tests; SDK emission pending M2.)*
- [x] **M1b · `screen_load` (TTID/TTFD), Generic Span Schema & Artifact Metadata:** Added `screen_load`, generic parent/child `span`, and masked-only `diagnostic_artifact` metadata event kinds across `spec/protocol/`, `server/internal/protocol/`, `EmbeddedStore` (incl. snapshot compaction), and `ClickHouseStore` (`caliper_screen_load_events`, `caliper_spans`, `caliper_diagnostic_artifacts`). *(Implemented + Contract-Verified via Go protocol/Embedded/ClickHouse tests; read APIs land in M3/M5, binary artifact upload in M4, SDK emission in M2.)*
- [x] **M2 · Native & Hybrid SDK Session Context, Breadcrumbs, Launch Types, `screen_load` & Spans:** Defined [`spec/session-context-contract.md`](../spec/session-context-contract.md) + Go-verified `session_context` golden vectors in `packages/sdk-core/fixtures/contract-vectors.json`, and implemented `session_id` rotation (native-owned), 200-item / 32 KiB Go-JSON-budgeted breadcrumbs, `cold`/`warm`/`hot` launch classification, `screen_load` (TTID/TTFD), and generic `span` APIs across `sdk-android`, `sdk-ios`, `sdk-react-native`, and `sdk-flutter`. *(Implemented + Contract-Verified locally: Android `caliper-core` 30/30 Gradle tests, iOS `CaliperSDK` 628-assertion `swiftc` harness + 13/13 contract tests, RN 17/17 `node --test`, Flutter pure-Dart 194 assertions + `dart analyze`. Android AGP `caliper-android`, iOS UIKit/MetricKit Xcode XCTest, and `flutter test` remain pending CI; physical-device Release OFF-vs-ON `Benchmark-Verified` gate pending owner devices.)*
- [x] **M3 · Session Timeline API & Console Drawer:** Exposed `sample_session_id` / `sample_event_id` on stability issues (Embedded + ClickHouse), added `GET /v1/diagnostics/artifacts` (stripping `install_hash`), extended `seed-replay` with real multi-event fault session stories flowing through `POST /v1/ingest`, and shipped the audited Session Timeline tab in `console/src/pages/StabilityPage.tsx` (ECharts Event Mix chart, chronological/reverse stream with fault-relative deltas & inline breadcrumbs, kind filters, masked artifact metadata cards, 6-language i18n, Dark/Light themes) plus `session_id` lookup in `DiagnosticsPage.tsx`. *(Implemented + E2E-Verified + Visually Verified against live seeded backend.)*
- [x] **M4a · Masked Artifact Binary Upload, Audited Serve, Policy Opt-In Toggle & Console Preview:** Added `POST /v1/diagnostics/artifacts/{event_id}/upload` (`PermIngest`, exact `size_bytes` + SHA-256 + `masked == true` enforcement, ≤ 2 MiB bounded body, persisted via `objectstore.Store` on Embedded & PostgreSQL + `upload_status=uploaded` parity on ClickHouse), `GET /v1/diagnostics/artifacts/{event_id}/content` (`PermSessionLookup`, fail-closed `artifact_view` audit log, `Content-Security-Policy: default-src 'none'; sandbox`, `nosniff`, `no-store`), default-OFF `diagnostic_artifact` opt-in policy switch in `OperationsPage.tsx`, and interactive masked PNG + collapsible Zero-PII Layout Hierarchy Tree preview in `StabilityPage.tsx`. *(Implemented + E2E-Verified + Visually Verified against live seeded backend.)*
- [x] **M4b-SDK · Client Opt-In Masked Crash/ANR Capture Hooks (Android, iOS, Flutter):** Implemented Zero-PII-by-construction `caliper.layout_snapshot.v1` tree pruning (`maxDepth=12`, `maxNodes=128`, PII ID scrubbing, sensitive-class masking) + pure-Kotlin/Swift/Dart RFC 2083 masked wireframe PNG encoders (zero raw text/pixel reads), double-gated behind local `enableCrashDiagnosticArtifacts = false` (default OFF) AND remote `/v1/policy` `"diagnostic_artifact"` collector flag, with bounded offline disk artifact spooling (cap 8, ≤ 2 MiB) and post-ingest `POST /v1/diagnostics/artifacts/{event_id}/upload` across `sdk-android`, `sdk-ios`, and `sdk-flutter`. *(Implemented + Contract-Verified locally: Android `caliper-core` 37/37 Gradle tests incl. `ImageIO.read` & mock HTTP 2-step upload; iOS 17-file `swiftc` build + `DiagnosticArtifactTests` 6/6 + Watchdog zero-deadlock test + `CGImageSource` decode; Flutter pure-Dart 1,068 assertions + `dart analyze` + `sips` PNG decode. Android AGP, iOS UIKit Xcode XCTest, and `flutter test` remain pending CI.)*
- [ ] **M4b-Bench · Physical-Device Release OFF-vs-ON Benchmark Gate:** Run `benchmarks/collect-device-bench.sh` on physical Android & iOS Release builds (v1.12 OFF vs ON + single masked artifact capture latency p50/p95) and publish measured numbers in `benchmarks/REPORT.md` (**Benchmark-Verified** gate pending owner physical devices).
- [x] **M5 · Screen Load (TTID/TTFD) Analytics, Generic Span Waterfall & OTLP Span Export:** Added Zero-Lie `GET /v1/analytics/screen-loads` (success-only TTID, non-imputed TTFD, `ttfd_coverage_pct`, `n >= 10` gate, DDSketch ±2%), `GET /v1/analytics/traces` + `GET /v1/analytics/traces/{trace_id}` (Embedded + ClickHouse parity), upgraded `GET /v1/otlp/export/traces` and async `TracePushExporter` to export generic parent/child spans + checkpoints as OTLP `events`, and shipped **Screen Load Performance (TTID / TTFD)** in `FluencyPage.tsx` and the interactive **Generic Span Waterfall Explorer** (indented bars, checkpoint markers, attribute inspector, OTLP Trace preview, and session drill-down) in `DiagnosticsPage.tsx`. *(Implemented + E2E-Verified + Visually Verified against live seeded backend.)*
- [x] **M6a · Chaos Lab E2E & v1.12 Documentation:** Extended `demo-app/chaos-lab/run-chaos-e2e.sh` with live v1.12 assertions covering audited session timelines + crash breadcrumbs, strict `cold`/`warm`/`hot` launch-type isolation, Zero-Lie `screen_load` TTID/TTFD gating, parent/child Span Waterfall + OTLP Trace `events` export, default-OFF policy verification, SHA-256 mismatch rejection, masked JSON+PNG artifact upload/audited serve with CSP `sandbox` + `nosniff`, and immutable audit log checks (all 11 assertions passing in `< 4 s`); updated SDK docs and `CHANGELOG.md`. *(Implemented + E2E-Verified.)*
- [ ] **M6b · Owner Sign-Off & `v1.12.0` Release Tag:** Complete physical-device `Benchmark-Verified` gate (`M4b-Bench`), run full CI matrix (AGP/Xcode/Flutter), and cut `v1.12.0` commit/tag **only after written owner approval**.
