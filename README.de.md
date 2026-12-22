<div align="center">

# Caliper APM

**Quelloffene, selbst gehostete APM-Plattform für Android, iOS, React Native und Flutter. Finde Engpässe und miss, wie sich die App für Nutzer verbessert.**

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark)
[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)
[![MCP: 24 Tools](https://img.shields.io/badge/MCP-24%20Audited%20Tools-722ed1)](#ki-coding-agent-anbindung-cursor--claude-code--codex--antigravity)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · **Deutsch**

**[Zur Online-Demo](https://caliper-apm.github.io/caliper/?lang=de&theme=dark)** · **[Erstes SDK-Ereignis senden](docs/first-event.md)** · [Android](docs/sdk-android.md) · [iOS](docs/sdk-ios.md) · [Flutter](docs/sdk-flutter.md) · [React Native](docs/sdk-react-native.md)

[Speicherbelegung](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=memory) · [CPU-Last](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=cpu) · [Fachliche Fehler](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=business) · [Akkuverbrauch im Hintergrund](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=power) · [Analyse mit MCP](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=mcp)

[Wann ist die Startseite bereit?](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=load) · [Warum ruckelt das Scrollen?](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=scroll) · [Was bremst die Aktualisierung?](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=refresh)

Vergleiche dieselbe Aktion in drei Versionen anhand von 14 Tagen simulierter Daten.

<a href="https://caliper-apm.github.io/caliper/?lang=de&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — Klicken für Interaktive Live-Demo" width="100%" /></a>

</div>

---

## Screenshots

| **Bildschirm-Ladezeit (Zero-Lie TTID / TTFD · v1.12)** | **Generischer W3C-Span-Wasserfall & OTLP (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="Zero-Lie TTID- und TTFD-Auswertung pro Screen" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="W3C-Span-Wasserfall mit Checkpoints und OTLP-Trace-Export" width="100%" /> |
| **3-Phasen-Kaltstart & 19-Bucket-Latenzverteilung** | **Netzwerk & Ressourcen (5 Fehlerdomänen + Latenz)** |
| <img src="docs/assets/console-fluency-dark.png" alt="3-Phasen-Kaltstart und 19-Bucket-Histogramm" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="API-Erfolgsrate, 5 Fehlerdomänen und Latenzverteilung" width="100%" /> |
| **Tiefendiagnose (CPU-Flamegraph & Heap-Leckvergleich)** | **Abstürze, ANR & Auto-Symbolisierung (Light Mode)** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="CPU-Flamegraph und Heap-Dominator-Vergleich zwischen Releases" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="Täglicher Crash-/ANR-Trend und Issue-Explorer im Light Mode" width="100%" /> |

---

## Warum Caliper APM?

Viele mittlere und große mobile Apps setzen **nativen Code für leistungskritische Kernpfade (Feeds, Startzeit, Netzwerk, Medien)** und **Flutter oder React Native für schnell iterierende Produkt-Screens** ein. Caliper APM schließt diese Lücke mit fünf Kernprinzipien:

1. **Native-First-Kern + Erstklassige Flutter- & RN-Adapter**: `sdk-android` (Kotlin + NDK) und `sdk-ios` (Swift SPM + C/Mach) haben **null Flutter- oder React-Native-Abhängigkeiten**. Hybride und Cross-Platform-Apps binden `sdk-flutter` (`caliper_flutter`) und `sdk-react-native` nahtlos in denselben nativen Lebenszyklus, W3C-`traceparent` und dieselbe Symbolisierung ein.
2. **Zero-Lie-Statistik-Engine**: Abhängigkeitsfreies Pure-Go **DDSketch ($\alpha = 2\%$)** für zusammenführbare `P50 / P90 / P95 / P99`-Quantile, **`DDSketchKSTest`**, fenstergeclusterte Z-Tests für Fluency sowie **Benjamini-Hochberg-FDR**-Korrektur. Keine Null-Auffüllung fehlender Tage, strikte Zero-Frame- & Algorithmus-Isolation (inkl. `flutter_frame_timings`) und explizite Stichprobengrenzen (`n >= 100`).
3. **Integrierte Zero-CGO-Auto-Symbolisierung (6 Formate)**: Löst **R8/ProGuard**, **Source Map v3 (JS/Hermes)**, **Mach-O `.dSYM` / ELF `.so` DWARF (inkl. Inline-Expansion, Swift 5+ & Itanium-C++-Demangler)**, **Flutter Dart AOT DWARF (`--split-debug-info`, Multi-ABI Build-ID & `PC-1`)** und **Breakpad `.sym`** direkt im Go-Prozess auf — ohne externe Symbolicator-Dienste.
4. **CI/CD-Release-Gate & Auditierter 24-Tool-MCP-Server**: `caliper-gate` CLI / GitHub Action blockiert statistisch signifikante Regressionen automatisch (`PASS` / `BLOCK` / `GATED` + artefaktreiner Binary-Size-Vergleich), und der Pure-Go-MCP-Server mit **24 Nur-Lese-Tools** (`POST /v1/mcp` + `caliper-mcp`) verbindet Cursor, Claude Code, Codex und Antigravity mit RBAC-Mandantentrennung, unveränderlichem Audit-Log und **ohne serverseitige LLM-Keys** — ergänzt um isolierte Cold/Warm/Hot-Startanalysen und Span-Latenzmetriken (`GET /v1/analytics/spans`).
5. **Single-Binary in 60s → Horizontaler Cluster**: Lokal in Sekunden mit einer Go-Binary (Embedded WAL mit automatischer Kompaktierung) starten und in Produktion ohne SDK-Änderung auf **ClickHouse + PostgreSQL HA + S3/MinIO + Kubernetes Helm** skalieren.

> **[Release-Gate](docs/release-safety.md)** · Standardmäßig prüft `caliper-gate` **14 Metriken**. Sind die Stabilitätsdaten vergleichbar und tritt ein neuer fataler Absturz mit demselben Fingerabdruck bei **mindestens 3 verschiedenen Installationen** auf, blockiert das Gate den Rollout auch ohne signifikanten Anstieg der gesamten Absturzrate.

---

## Mobile-SDK-Funktionsmatrix (Android · iOS · Flutter · React Native)

| Bereich | Android SDK (Kotlin + C++ NDK · **0 RN/Flutter-Deps**) | iOS SDK (Swift SPM + `8.4 KiB` C/Mach · **0 RN/Flutter-Deps**) | Flutter-Adapter (`caliper_flutter` · **0 Dritt-Dart-Deps**) | React Native Adapter (Optional TS) |
|---|---|---|---|---|
| **Starts, Screens & Fluency** | 3-Phasen-`cold`-Start + `warm`/`hot`-Isolation, `screen_load` (TTID/TTFD), `FrameMetrics` (`DEADLINE` vs. `heuristic`), `Looper`, `CaliperWatchdog` | 3-Phasen-`cold`-Start + `warm`/`hot`-Isolation, `screen_load` (TTID/TTFD), `CADisplayLink` (120Hz ProMotion), Mach-Watchdog | Pure Flutter & Add-to-App, `flutter_frame_timings` (**UI- vs. Raster-Split**), automatischer `CaliperNavigatorObserver`-TTID | JS-Event-Loop-`LongTask`, `screen_load` (TTID/TTFD) & Native/Flutter/RN-Slicing |
| **Diagnose-Kontext & W3C-Spans (`v1.12`)** | UUIDv4-`session_id`, 200 Breadcrumbs / 32 KiB, `startSpan()` + Checkpoints, Opt-in-Wireframe-PNG & Layout-Tree (Standard AUS) | UUIDv4-`session_id`, 200 Breadcrumbs / 32 KiB, `startSpan()` + Checkpoints, Opt-in-Wireframe-PNG & Layout-Tree (Standard AUS) | Teilt native `session_id`, 200 Breadcrumbs, `startSpan()`, Opt-in-Wireframe-PNG & Layout-Tree | Teilt native `session_id`, 200 Breadcrumbs, `startSpan()` + Checkpoints |
| **Crash · ANR · FOOM** | NDK `libcaliper_native.so` (ohne `libc++_shared.so`, `SIGQUIT`-ANR-Forwarding) + `ApplicationExitInfo` | Pure-C Mach-Exception + `sigaltstack` + **9-Zweig-FOOM-Detektor** + `MetricKit`-Parser | `FlutterError` / `PlatformDispatcher` + 100 % Native-NDK/Mach/ANR/FOOM-Wiederverwendung + **Dart AOT DWARF** | Unbehandelte JS/Hermes-Fehler via `SourceMap v3` auf TS/TSX-Zeilen |
| **Netzwerk · CPU · Build** | 5-Phasen-`OkHttp`-Wasserfall + W3C `traceparent` + Gradle-ASM9/R8-Plugins, `CaliperCpuProfiler` | Transparenter `CaliperAutoURLSessionDelegate`, `CaliperIOSCPUProfiler` (Mach-PC-Sampling), SwiftUI `.caliperScene()`, Fastlane `.dSYM`/IPA | `dart:io` `CaliperHttpOverrides` (5 Domänen · W3C `traceparent` · **~500× Kompression**), `CaliperNavigatorObserver`, `--split-debug-info`-Batch-Upload | `wrapFetchForDenominator` (5 Fehlerdomänen · **`42 ns` / 550× Bridge-Reduktion**) |
| **Schutz & Koexistenz** | Keine fragilen Global-Hooks; `CaliperExternalProbeBridge` bindet Matrix/KOOM/eigene Probes an; FNV-1a-Lease + begrenzte Disk-Queue | Identisch: `CaliperExternalProbeBridge`, PII-bereinigtes Ring-Log & auditierter Remote-Log-Abruf | Teilt Offline-Queue, FNV-1a-Lease und `traceparent` mit dem Native-Client | Teilt Offline-Queue, FNV-1a-Lease und `traceparent` mit dem Native-Client |

### Erstes SDK-Ereignis senden

[`./scripts/first-event.sh`](docs/first-event.md) · [Android](examples/first-event/android) · [Swift](examples/first-event/swift)

---

## Systemarchitektur

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — End-to-End Systemarchitektur" width="100%" />
  </picture>
</p>

- **Datenebene vs. Kontrollschleife**: Mobile SDKs senden gzip-komprimierte Telemetrie (`POST /v1/ingest`, W3C `traceparent`) und beziehen im Rückkanal deterministische FNV-1a-Sampling-Leases (`GET /v1/policy`) sowie auditierte Remote-Log-Aufträge; die CI-Pipeline lädt Symbole und `binary_size_bytes` hoch.
- **Zero-CGO Pure-Go-Kernplattform**: `server/cmd/caliper` (`CGO_ENABLED=0`) bündelt Fail-Closed-Mandanten-RBAC, Zero-Lie-Statistik (`DDSketch ±2%`, geclusterter Z-Test, KS, FDR) sowie In-Process-Symbolisierung für alle 6 Formate (R8, SourceMap v3, Mach-O `.dSYM`/ELF `.so` DWARF, Flutter Dart AOT DWARF, Swift 5+ / C++, Breakpad) ohne externe Sidecars.
- **Austauschbare Dual-Mode-Persistenz**: Starte in < 60 s mit Embedded WAL (~50–100 MiB RAM) oder skaliere ohne SDK-Änderung horizontal auf **ClickHouse + PostgreSQL + S3/MinIO** — als einheitliche Basis für Console 2.4, `caliper-gate`, MCP (`2025-06-18`), Webhooks und OTLP/HTTP-Push.

---

## Schnellstart

### Docker Compose (Empfohlen)
```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
# http://127.0.0.1:8080/?lang=de
```

### Lokaler Start ohne Docker (Go 1.23+ & Node 22+)
```bash
./scripts/dev-quickstart.sh
```

### KI-Coding-Agent-Anbindung (Cursor / Claude Code / Codex / Antigravity)
```json
{
  "mcpServers": {
    "caliper-apm": {
      "command": "caliper-mcp",
      "args": ["--server", "http://127.0.0.1:8080"],
      "env": { "CALIPER_API_KEY": "${CALIPER_VIEWER_KEY}" }
    }
  }
}
```

---

## Gemessene Hardware-Benchmarks (Release OFF vs. ON)

Vollständige Methodik und Rohdaten in [`benchmarks/REPORT.md`](benchmarks/REPORT.md). Die Messwerte auf physischen Geräten stammen aus `v1.8.1`. Siehe auch den [Vergleich im Android-Emulator](benchmarks/android-emulator.md).

| Plattform / Komponente | Testszenario (Release OFF vs. ON) | Gemessenes Ergebnis |
|---|---|---|
| **Android-Gerät (`vivo V2343A`, API 34, AOT)** | 20 Kaltstarts + 15 Scrolls + PSS + APK | Kaltstart **`+6.0 ms` P50** · Jank **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · Crashes **`0`** |
| **iOS-Gerät (`iPhone 13 Pro Max`, `-O`)** | 18 Kaltstarts + ProMotion + `phys_footprint` | Kaltstart `+3.98 ms` P50 · **`+17.84 ms` P95 (über dem Zielwert)** · Jank **`+0.00%`** · Speicher **`+0.34 MiB`** · CPU **`+0.10%`** · Binary **`+247.5 KiB`** |
| **Go-Server (Single-Binary + WAL)** | 30.002 Events Gzip-Replay + Vergleich | **40.489 Events/s** · Vergleich **1,55–2,47 ms** · RSS **15,2 → 69,0 MiB** |
| **RN-Adapter (`sdk-react-native`)** | 100k API-Aufrufe + 10k LongTasks | **42 ns / API** · **550× weniger Bridge-Traffic** |

---

## Lizenz

Prüfen Sie vor der Weitergabe die [Lizenzdatei](LICENSE) und die [Abweichungen in den Paketen der Version 1.12.1](docs/sdk-publishing.md#distribution-record-for-1121).
