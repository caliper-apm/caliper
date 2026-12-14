<div align="center">

# Caliper APM

**Open-source, self-hosted mobile APM for Android, iOS, Flutter and React Native**

Find the release that slowed startup, trace a crash back to its source line and check whether the fix is ready to roll out.

[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper)](https://github.com/caliper-apm/caliper/releases)
[![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

**English** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

**[Try the live demo](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=overview)** · [Run locally](#quickstart) · [Release gate](#release-gate) · [SDK guides](#sdks) · [Overhead](#benchmarks) · [MCP](docs/mcp.md)

[![Android cold start percentiles rise with 1.1.0 and fall after 1.2.0 in the Caliper console](docs/assets/console-overview-dark.png)](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=overview)

_Explore a read-only snapshot of 14 days of simulated traffic. No account or device required._

[Crashes & ANR](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=stability) · [Startup & fluency](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=fluency) · [Network & resources](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=resources) · [Diagnostics](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=diagnostics)

</div>

> **Try a crash investigation.** Open [Crashes & ANR](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tab=stability), select `OutOfMemoryError in FeedImageDecoder.decodeSync` and open **Breadcrumbs**. A fast scroll through 18 high-resolution items is followed by a `RUNNING_CRITICAL` memory warning. Check **Session Timeline** for the events around the crash.

<a name="quickstart"></a>

## Run the demo locally

These examples use `main`, including changes since the latest tagged release. Docker Compose starts the Go server, the web console and a sample API. The seeder uploads debug symbols and sends about 30,000 simulated events through the same ingestion API the SDKs use.

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
```

Use a trusted network. The demo exposes ports `8080` and `8090` without authentication. When `caliper-seed` exits with code `0`, open [the console](http://127.0.0.1:8080/?lang=en&theme=dark). `docker compose down` stops the services and keeps the data volume.

<details>
<summary>Run from source with Go 1.23+, Node.js 22.12+ and npm</summary>

After cloning, run this from the repository root in place of the Compose command. Open [the same console](http://127.0.0.1:8080/?lang=en&theme=dark) when the script prints its URL. Press Ctrl+C to stop.

```bash
./scripts/dev-quickstart.sh
```

</details>

<a name="release-gate"></a>

## Why is a slower release marked GATED?

In **Android → App Overview**, compare `1.0.0` with `1.1.0` and expand **Decision details**. Then compare `1.1.0` with `1.2.0`. A fresh local replay shows the slowdown and recovery.

| Android demo | `1.0.0` | `1.1.0` | `1.2.0` |
| --- | ---: | ---: | ---: |
| Cold start P90 | 993 ms | 1,368 ms | 954 ms |
| Cold starts | 1,109 | 743 | 645 |
| Installs reporting cold starts | 87 | 65 | 39 |
| Distinct installs across all metrics | 96 | 69 | 43 |

**743 cold starts came from just 65 installs** on `1.1.0`. The default gate requires at least 100 observations **and** 100 distinct contributing installs per metric on each side. Both comparisons return `GATED` and withhold the score. Repeated launches on one device cannot fill that gap.

From a second terminal in the repository root, check the first comparison against the running demo.

```bash
docker compose exec -T caliper caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

<details>
<summary>Run the same check from source</summary>

```bash
(cd server && go build -o bin/caliper-gate ./cmd/caliper-gate)
server/bin/caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

</details>

Expect `verdict=gated score=withheld`, `insufficient_distinct_installs` and exit code `3`. The CLI checks 14 required metrics by default. Use `--format json` to see `distinct_installs.startup` in each cohort.

| Exit code | What to do |
| --- | --- |
| `0` · `PASS` | Proceed if the verdict for the intended release is `pass`. |
| `2` · `BLOCK` | Investigate the regression or blocking rule before rollout. |
| `3` · `GATED` | Collect more data or align the builds, sampling policies and metric definitions. |
| `1` | Check the arguments, server connection and response. |

For CI, use the [GitHub Action](packages/github-action/release-gate/action.yml) and leave `allow-gated` disabled. See the [collection and migration guide (Chinese)](docs/release-safety.md) for thresholds and critical scenes.

<a name="sdks"></a>

## Connect your app

Start with the guide for your stack. The native SDKs work independently. Flutter and React Native can share a session with the host app. Upload symbols for the exact app, platform, environment, version and build you ship.

| Guide | First check | Symbols |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | Inspect a slow main-thread dispatch alongside `FrameMetrics`. | R8 / NDK |
| [iOS](docs/sdk-ios.md) | Correlate `CADisplayLink` stalls with watchdog stacks. | dSYM |
| [Flutter](docs/sdk-flutter.md) | Separate UI and raster work in the [sample app](demo-app/flutter-sample/README.md). | Dart AOT DWARF |
| [React Native](docs/sdk-react-native.md) | Match a JS long task to a native frame window. | Hermes Source Map |

Report when the first frame appears (TTID) and when the content is fully usable (TTFD). Missing TTFD stays missing. Record logical request outcomes separately from DNS, TCP and TLS timings.

<details>
<summary>Inspect the evidence in the console</summary>

| Session timeline | Span waterfall |
| --- | --- |
| ![Session timeline](docs/assets/console-session-timeline-dark.png) | ![Span waterfall](docs/assets/console-span-waterfall-dark.png) |
| Screen load and TTFD coverage | Masked crash wireframe |
| ![Screen load and TTFD coverage](docs/assets/console-screen-load-dark.png) | ![Masked crash wireframe](docs/assets/console-masked-artifact-dark.png) |

Masked wireframes are off by default. Session and layout lookups require an audit reason and the appropriate permissions.

</details>

## Run Caliper with your stack

- **[Self-hosting](docs/self-hosting.md)** · Start with the embedded write-ahead log or deploy ClickHouse, PostgreSQL and object storage with Helm. Upgrade storage and the collector before the console, CLI and SDKs.
- **[Architecture](docs/architecture.md)** · Receive OTLP traces and logs, export traces and metrics, and send alerts to Slack, Feishu, Discord or an HTTP webhook.
- **[MCP](docs/mcp.md)** · Query the same release gate or inspect a crash with 24 read-only tools over HTTP or stdio.

<a name="benchmarks"></a>

## What does the SDK cost?

The [physical-device report](benchmarks/REPORT.md) covers `v1.8.1`. In the [Android emulator comparison](benchmarks/android-emulator.md), enabling the optimized SDK raised mean process CPU by **0.34 percentage points** of one core. The cold start P95 increase exceeded the 15 ms target in both runs. **[Physical Android and iOS Release checks for v1.12](docs/roadmap-v1.12.md) are pending.**

---

[Metrics](spec/metrics-contract.md) · [Session contract](spec/session-context-contract.md) · [Measure.sh comparison](docs/competitive/measure-sh.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Apache 2.0](LICENSE)
