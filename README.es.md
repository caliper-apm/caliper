<div align="center">

# Caliper APM

**APM Móvil Open-Source Native-First, Compatible con Flutter & React Native y Basado en Evidencia (Zero-Lie)**

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=es&theme=dark)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)
[![MCP: 24 Tools](https://img.shields.io/badge/MCP-24%20Audited%20Tools-722ed1)](#integración-con-agentes-de-código-ia-cursor--claude-code--codex--antigravity)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · **Español** · [Deutsch](README.de.md)

**[🚀 Abrir Demo Interactiva](https://caliper-apm.github.io/caliper/?lang=es&theme=dark)** · [Arquitectura](docs/architecture.md) · [Auto-hospedaje](docs/self-hosting.md) · [SDK Android](docs/sdk-android.md) · [SDK iOS](docs/sdk-ios.md) · [Adaptador Flutter](docs/sdk-flutter.md) · [Adaptador RN](docs/sdk-react-native.md) · [Benchmarks](benchmarks/REPORT.md) · [vs. Measure.sh](docs/competitive/measure-sh.md) · [Changelog](CHANGELOG.md)

<br />

<a href="https://caliper-apm.github.io/caliper/?lang=es&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — Haz clic para abrir la Demo Interactiva" width="100%" /></a>

*Console 2.4 con datos reales ejecutándose en un único binario Go sin CGO (~15 MiB en reposo / ~69 MiB con 30k eventos): tendencias DDSketch (±2%) P50/P90/P95/P99, marcadores de despliegue, corte Native / Flutter / React Native (con desglose UI vs Raster), tema oscuro/claro e interfaz en 6 idiomas.*

</div>

---

## Recorrido Visual de Console 2.4 (100% Datos Reales)

| **Carga de Pantalla (Zero-Lie TTID / TTFD · v1.12)** | **Cascada W3C Span y Exportación OTLP (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="Rendimiento TTID / TTFD por pantalla (Zero-Lie)" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="Explorador de cascada W3C Span y exportación OTLP" width="100%" /> |
| **Arranque en Frío (3 Fases) y Distribución en 19 Cubetas** | **Red y Recursos (5 Dominios de Fallo + Latencia)** |
| <img src="docs/assets/console-fluency-dark.png" alt="Desglose de arranque en frío en 3 fases e histograma de 19 cubetas" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="Tasa de éxito API, dominios de fallo y distribución de latencia" width="100%" /> |
| **Diagnóstico Profundo (Flamegraph CPU y Fugas Heap)** | **Fallos, ANR y Simbolización Automática (Modo Claro)** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="Flamegraph de CPU y comparativa de dominadores Heap entre versiones" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="Tendencia diaria de fallos y ANR en modo claro" width="100%" /> |

---

## ¿Por qué Caliper APM?

La mayoría de las apps móviles medianas y grandes combinan **código Nativo en flujos críticos (feeds, arranque, red, multimedia)** con **Flutter o React Native en pantallas de iteración rápida**. Caliper APM resuelve esta brecha con 5 principios:

1. **Núcleo Native-First + Adaptadores Flutter & RN de Primera Clase**: `sdk-android` (Kotlin + NDK) y `sdk-ios` (Swift SPM + C/Mach) tienen **cero dependencias de Flutter o React Native**. Las apps híbridas o multiplataforma conectan `sdk-flutter` (`caliper_flutter`) y `sdk-react-native` al mismo ciclo de vida nativo, trazado W3C `traceparent` y simbolización.
2. **Motor Estadístico Zero-Lie**: **DDSketch ($\alpha = 2\%$)** en Go puro sin dependencias para cuantiles fusionables `P50 / P90 / P95 / P99`, pruebas **`DDSketchKSTest`**, prueba Z agrupada por ventana para fluidez y corrección **Benjamini-Hochberg FDR**. Nunca rellena días faltantes con ceros, aísla ventanas sin frames y algoritmos (`flutter_frame_timings` incluido) y exige puertas de muestra (`n >= 100`).
3. **Auto-Simbolización Integrada de 6 Formatos Sin CGO**: Resuelve **R8/ProGuard**, **Source Map v3 (JS/Hermes)**, **Mach-O `.dSYM` / ELF `.so` DWARF (con expansión inline y demanglers Swift 5+ / Itanium C++)**, **Flutter Dart AOT DWARF (`--split-debug-info`, Build-ID multi-ABI y `PC-1`)** y **Breakpad `.sym`** dentro del mismo binario Go, sin microservicios externos.
4. **Puerta de Calidad CI/CD y Servidor MCP Auditado de 24 Herramientas**: `caliper-gate` CLI / GitHub Action bloquea automáticamente versiones con regresiones (`PASS` / `BLOCK` / `GATED` + seguimiento de tamaño binario por mismo formato), y el servidor MCP en Go puro con **24 herramientas de solo lectura** (`POST /v1/mcp` + `caliper-mcp`) conecta Cursor, Claude Code, Codex y Antigravity con aislamiento RBAC, auditoría inmutable y **sin claves LLM en el servidor**, junto con analítica aislada de arranque Cold/Warm/Hot y métricas de latencia por span (`GET /v1/analytics/spans`).
5. **De Un Solo Binario en 60s a Clúster Horizontal**: Comienza con un binario Go (WAL embebido con compactación automática) y escala a **ClickHouse + PostgreSQL HA + S3/MinIO + Kubernetes Helm** sin cambiar una sola línea en tus apps móviles.

> **[Control de despliegue](docs/release-safety.md)** · Se evalúan **14 métricas** por defecto. Si los datos de estabilidad son comparables y un fallo fatal con la misma huella nueva afecta a **3 o más instalaciones distintas**, `caliper-gate` bloquea el despliegue aunque la tasa global de fallos no aumente de forma significativa.

---

## Capacidades de los SDK Móviles (Android · iOS · Flutter · React Native)

| Dominio | Android SDK (Kotlin + C++ NDK · **Cero RN/Flutter**) | iOS SDK (Swift SPM + `8.4 KiB` C/Mach · **Cero RN/Flutter**) | Adaptador Flutter (`caliper_flutter` · **Cero Deps Dart**) | Adaptador React Native (TS Opcional) |
|---|---|---|---|---|
| **Arranque, Pantallas y Fluidez** | Arranque `cold` en 3 fases + aislamiento `warm`/`hot`, `screen_load` (TTID/TTFD), `FrameMetrics` (`DEADLINE` vs `heuristic`), historial `Looper`, `CaliperWatchdog` | Arranque `cold` en 3 fases + aislamiento `warm`/`hot`, `screen_load` (TTID/TTFD), `CADisplayLink` (120Hz ProMotion), Watchdog Mach | Pure Flutter y Add-to-App, `flutter_frame_timings` (**UI vs Raster**), `CaliperNavigatorObserver` TTID automático | `LongTask` del bucle JS, `screen_load` (TTID/TTFD) y comparativa Native / Flutter / RN |
| **Contexto de Depuración y Spans W3C (`v1.12`)** | `session_id` UUIDv4, 200 breadcrumbs/32 KiB, `startSpan()` + checkpoints, wireframe PNG enmascarado y árbol de layout opt-in (OFF por defecto) | `session_id` UUIDv4, 200 breadcrumbs/32 KiB, `startSpan()` + checkpoints, wireframe PNG enmascarado y árbol de layout opt-in (OFF por defecto) | Comparte `session_id` nativo, 200 breadcrumbs, `startSpan()`, wireframe PNG y árbol de layout opt-in | Comparte `session_id` nativo, 200 breadcrumbs, `startSpan()` + checkpoints |
| **Crash · ANR · FOOM** | NDK `libcaliper_native.so` (sin `libc++_shared.so`, reenvío `SIGQUIT` ANR) + `ApplicationExitInfo` | Excepción Mach en C + `sigaltstack` + **detector FOOM de 9 ramas** + parser `MetricKit` | `FlutterError` / `PlatformDispatcher` + 100% reutilización Nativa NDK/Mach/ANR/FOOM + **Dart AOT DWARF** | Errores JS/Hermes simbolizados con `SourceMap v3` a líneas TS/TSX |
| **Red · CPU · Build** | Cascada `OkHttp` de 5 fases + W3C `traceparent` + plugins Gradle ASM9/R8, `CaliperCpuProfiler` | Proxy transparente `CaliperAutoURLSessionDelegate`, `CaliperIOSCPUProfiler` (Mach PC), SwiftUI `.caliperScene()`, plugin Fastlane `.dSYM`/IPA | `dart:io` `CaliperHttpOverrides` (5 dominios · W3C `traceparent` · **~500× compresión**), `CaliperNavigatorObserver`, carga por lotes `--split-debug-info` | `wrapFetchForDenominator` (5 dominios de fallo · **`42 ns` / compresión 550×**) |
| **Seguridad y Coexistencia** | Sin hooks globales frágiles; `CaliperExternalProbeBridge` integra Matrix/KOOM/sondas propias; sampling FNV-1a + cola en disco acotada | Igual: `CaliperExternalProbeBridge`, logs con limpieza automática de PII y extracción remota auditada | Comparte cola offline, lease FNV-1a y `traceparent` del cliente Nativo | Reutiliza la cola offline, lease FNV-1a y `traceparent` del cliente Nativo |

### Integración en Una Línea ([`sdk-android.md`](docs/sdk-android.md) · [`sdk-ios.md`](docs/sdk-ios.md) · [`sdk-flutter.md`](docs/sdk-flutter.md) · [`sdk-react-native.md`](docs/sdk-react-native.md))

```kotlin
// Android (Application.onCreate) — con plugins Gradle ASM9 y R8
CaliperAndroidAgent.install(this, config)
// Activity.onCreate (after setContentView)
window.decorView.post { CaliperAndroidAgent.markFirstContentFrame() }
```

```swift
// iOS (SwiftPM) — compatible con SwiftUI .caliperScene() y proxy URLSession
let client = CaliperIOSAgent.install(config: config)
CaliperIOSAgent.markFirstContentFrame()
```

```dart
// Flutter (Pure Flutter & Add-to-App) — Fluidez UI vs Raster y Dart AOT DWARF
await CaliperFlutter.init(CaliperFlutterConfig(endpointUrl: 'https://apm.example.com', appId: 'com.example.app', appVersion: '1.1.0', buildNumber: '110'));
runApp(MaterialApp(navigatorObservers: [CaliperNavigatorObserver()], home: const HomeScreen()));
```

```ts
// React Native — reducción 550× del puente y denominador API de 5 dominios
globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, { allowlist: [/^https:\/\/api\.example\.com\//] });
caliperRN.setRouteScene('home_feed');
```

---

## Arquitectura del Sistema

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — Arquitectura de Sistema de Extremo a Extremo" width="100%" />
  </picture>
</p>

- **Plano de Datos y Bucle de Control**: Los SDK móviles envían telemetría comprimida (`POST /v1/ingest`, W3C `traceparent`) mientras reciben políticas deterministas FNV-1a (`GET /v1/policy`) y tareas acotadas de extracción remota de logs; el pipeline CI sube símbolos y el tamaño binario (`binary_size_bytes`).
- **Motor Go Todo-en-Uno Sin CGO**: `server/cmd/caliper` (`CGO_ENABLED=0`) unifica RBAC multi-tenant fail-closed, analítica estadística Zero-Lie (`DDSketch ±2%`, Z-Test agrupado, KS y FDR) y simbolización en proceso para 6 formatos (R8, SourceMap v3, Mach-O `.dSYM`/ELF `.so` DWARF, Flutter Dart AOT DWARF, Swift 5+ / C++, Breakpad) sin microservicios externos.
- **Almacenamiento Dual Intercambiable**: Inicia en < 60 s con WAL embebido (~50–100 MiB RAM) o escala horizontalmente a **ClickHouse + PostgreSQL + S3/MinIO** sin tocar una línea en tus SDKs, alimentando Console 2.4, `caliper-gate`, MCP (`2025-06-18`), webhooks y exportación OTLP/HTTP.

---

## Inicio Rápido (< 1 Minuto)

### Docker Compose (Recomendado)
```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
# Abre http://localhost:8080 — precargado con v1.0.0 -> v1.1.0 (regresión) -> v1.2.0 (corregida)
```

### Arranque Local sin Docker (Go 1.23+ y Node 22+)
```bash
./scripts/dev-quickstart.sh
```

### Integración con Agentes de Código IA (Cursor / Claude Code / Codex / Antigravity)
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

## Benchmarks Reales en Dispositivos Físicos (Release OFF vs ON)

Metodología completa y distribuciones reales en [`benchmarks/REPORT.md`](benchmarks/REPORT.md). Las mediciones en dispositivos físicos corresponden a `v1.8.1`. Consulta también la [comparación en el emulador de Android](benchmarks/android-emulator.md).

| Plataforma / Componente | Carga de Prueba (Release OFF vs ON) | Resultado Medido |
|---|---|---|
| **Android Físico (`vivo V2343A`, API 34, AOT)** | 20 arranques en frío + 15 scrolls + PSS + APK | Arranque **`+6.0 ms` P50** · Jank **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · Crashes **`0`** |
| **iOS Físico (`iPhone 13 Pro Max`, `-O`)** | 18 arranques en frío + ProMotion + `phys_footprint` | Arranque **`+3.98 ms` P50** · Jank **`+0.00%`** · Memoria **`+0.34 MiB`** · CPU **`+0.10%`** · Binario **`+247.5 KiB`** |
| **Servidor Go (Binario Único + WAL)** | Replay Gzip de 30,002 eventos + comparación | **40,489 events/s** · Comparación **1.55–2.47 ms** · RSS **15.2 → 69.0 MiB** |
| **Adaptador RN (`sdk-react-native`)** | 100k llamadas API + 10k LongTasks | **42 ns / API** · **Reducción 550× del tráfico de bridge** |

---

## Licencia

Distribuido bajo licencia [Apache License 2.0](LICENSE).
