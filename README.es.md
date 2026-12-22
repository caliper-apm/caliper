<div align="center">

# Caliper APM

**APM de código abierto para analizar el rendimiento y medir mejoras en la experiencia de uso en Android, iOS, React Native y Flutter. Puedes alojarlo en tu infraestructura.**

**[Investigar los tirones al desplazarse](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=scroll)** · [Enviar el primer evento del SDK (EN)](docs/first-event.md) · [Alojar Caliper (EN)](docs/self-hosting.md)

[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)
[![MCP: 24 Tools](https://img.shields.io/badge/MCP-24%20Audited%20Tools-722ed1)](#integración-con-agentes-de-código-ia-cursor--claude-code--codex--antigravity)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · **Español** · [Deutsch](README.de.md)

</div>

## ¿Por qué se entrecorta la lista de inicio?

Compara la misma interacción en tres versiones con 14 días de datos simulados. En `home_feed` de Android, el porcentaje de fotogramas con retraso bajó del **3,73 %** en la versión 1.1.0 al **1,55 %** en la 1.2.0 con el algoritmo `android_frame_metrics_deadline`. La traza de la pila durante un bloqueo apunta a `FeedImageDecoder.kt:92`. Comprueba si el hilo principal decodifica imágenes al mostrar cada fila.

La demo es de solo lectura. Muestra una instantánea de los eventos agregados tras su envío a `/v1/ingest`. Las versiones de la demo identifican compilaciones de la app.

[Demo de solo lectura](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=scroll) · [iOS](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=scroll&platform=ios) · [Analizar tu aplicación](#local-demo)

## Instalar el SDK

| SDK (EN) | 1.12.1 · Instalación y prueba |
| --- | --- |
| [Android](docs/sdk-android.md) | [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) · API 26+ · Comprueba los arranques en modo de depuración |
| [iOS](docs/sdk-ios.md) | SwiftPM · iOS 15+ · Registra el primer fotograma en la app |
| [Flutter](docs/sdk-flutter.md) | [pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1) · Configura las dependencias nativas |
| [React Native](docs/sdk-react-native.md) | [Archivo de la versión (EN)](docs/sdk-react-native.md#2-typescript-setup) · pendiente en npm · Registra el puente y vuelve a compilar |

- **Android** · `implementation("io.github.caliper-apm:caliper-android:1.12.1")`
- **iOS** · `https://github.com/caliper-apm/caliper.git` · `exact: "1.12.1"` · `CaliperSDK`
- **Flutter** · `flutter pub add caliper_flutter:1.12.1`

> **Precauciones para iOS en 1.12.1.** La app puede cerrarse si React Native (RN) crea el puente con `init` de Objective-C. En Flutter, falta la dependencia `FlutterFramework` en el manifiesto de SwiftPM. Si usas CocoaPods, también necesitas `CaliperSDK` en local. [Las correcciones de ambos adaptadores en 1.12.2 (EN)](docs/adapter-candidate-1.12.2.md) aún no se han publicado.

En Android con RN, usa `resolveNativeBridge(ReactNative)` y comprueba que llegue `rn_smoke` desde JS. En Flutter, filtra los arranques con `--adapter flutter`. [Notas sobre los archivos distribuidos (EN)](docs/sdk-publishing.md#distribution-record-for-1121)

La versión 1.12.1 registra el estado térmico. Las siguientes funciones solo están disponibles en el código fuente. Para probar la precarga de vídeo con `beginAction` y `CaliperDownload` o los nuevos monitores de energía, compila el SDK y el servidor a partir del mismo commit. Para las acciones, activa `custom_scene` y añade etiquetas en la app. Para el consumo de energía, activa `power_window`.

[Video (EN)](docs/impact.md#english) · [Power (EN)](docs/power.md#english) · [SDK (EN)](docs/sdk-capabilities.md)

<a id="local-demo"></a>

## Inicio rápido

Git · Bash · curl · Go 1.23+ · Node.js 22.13+ · npm · Python 3.9+

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

### Enviar el primer evento del SDK

1. Ejecuta `./scripts/first-event.sh` en la raíz del repositorio y déjalo en marcha. El colector local empieza vacío.
2. Abre la página de configuración ([Android](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=es) · [iOS](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=es)). Comprueba el identificador `dev.caliper.first`, el entorno `dev` y el muestreo al `100%`.
3. Abre otra terminal en el mismo directorio. Ejecuta `./scripts/try-android.sh` para el [emulador de Android (EN)](docs/first-event.md#android) o `./scripts/try-ios.sh` para el [simulador de iOS (EN)](docs/first-event.md#ios).

Cuando aparezca «Eventos recibidos», pulsa «Ver arranques» y comprueba que el contador haya aumentado. El P90 queda en blanco con una sola muestra. [Cuéntanos cómo te fue](https://github.com/caliper-apm/caliper/discussions/1) sin incluir credenciales ni registros.

Ejemplos · [Android](examples/first-event/android) · [iOS](examples/first-event/ios) · [Swift](examples/first-event/swift) · [macOS (EN)](docs/first-event.md#swift-sender)

<a id="arranque-local-sin-docker-go-123-y-node-22"></a>

### Reproducir datos simulados

Detén el colector anterior con `Ctrl+C`. Carga la demo en un directorio temporal nuevo.

```bash
CALIPER_DATA_DIR="$(mktemp -d)" CALIPER_CLEAN_DATA=0 ./scripts/dev-quickstart.sh
```

Abre la [consola local](http://127.0.0.1:8080/?lang=es) y examina la [caché de imágenes](http://127.0.0.1:8080/?lang=es&tour=memory).

Al comparar varias métricas con la versión nativa 1.0.0 de Android, el control de despliegue devuelve **BLOCK** para 1.1.0 y **PASS** para 1.2.0.

En otra terminal, ejecuta este comando desde la raíz del repositorio.

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

`BLOCK` devuelve el código de salida 2. Cambia el argumento a `--candidate 1.2.0` para obtener `PASS` (0). Si omites `--adapter native` en la versión corregida, se mezclan métodos de medición de fotogramas y el resultado es `GATED` (3).

> **[Control de despliegue (中文)](docs/release-safety.md)** · Se evalúan **14 métricas** por defecto. Si los datos de estabilidad son comparables y un fallo fatal con la misma huella nueva afecta a **3 o más instalaciones distintas**, `caliper-gate` bloquea el despliegue aunque la tasa global de fallos no aumente de forma significativa.

<a id="docker-compose-recomendado"></a>

### Alojar Caliper

Antes de iniciar la demo con `docker compose up --build`, revisa los [puertos y el almacenamiento (EN)](docs/self-hosting.md#demo-isolation). Usa un volumen exclusivo para [la imagen publicada v1.12.1 (EN)](docs/self-hosting.md#run-a-published-image-with-a-dedicated-volume). Esa imagen no admite `--first-app`.

[Un solo nodo o clúster (EN)](docs/self-hosting.md)

## ¿Por qué Caliper APM?

Los SDK de Android e iOS funcionan de forma independiente. Los adaptadores de Flutter y RN comparten la sesión nativa.

- **Fluidez.** Filtra por pantalla y dispositivo. Revisa la pila del hilo principal en el mismo intervalo, las tareas largas de JS en RN y los tiempos de UI y Raster en Flutter.
- **Esperas.** Compara el tiempo hasta la primera visualización (TTID) con el de la carga completa (TTFD). Revisa DNS, TCP, TLS y el tiempo hasta el primer byte.
- **Recursos.** Compara CPU y memoria por pantalla. Sigue las referencias que retienen objetos en un [resumen del heap de una sonda existente (EN)](docs/first-event.md#heap-probe).
- **Efecto de la corrección.** Compara la misma pantalla con el mismo algoritmo. Revisa el número de instalaciones distintas y las políticas de muestreo.

Se excluyen los intervalos sin fotogramas. Caliper combina los histogramas DDSketch (±2 %) para calcular percentiles y deja en blanco los datos ausentes.

<a id="sdk-status"></a>

### Alcance de las pruebas

[CI](.github/workflows/ci.yml) ejecuta las [pruebas de simbolización](server/internal/symbolicator). Verifica los símbolos de cada compilación en tu app. El muestreo automático de CPU en Dart VM y Hermes JS y la reducción de archivos HPROF en el cliente forman parte del [plan para v2.0 (EN)](README.md#sdk-status).

<a id="capacidades-de-los-sdk-móviles-android--ios--flutter--react-native"></a>

<details>
<summary>Capacidades de los SDK Móviles (Android · iOS · Flutter · React Native)</summary>

| Dominio | Android (Kotlin + NDK) | iOS (Swift + C/Mach) | Flutter (`caliper_flutter`) | React Native (TypeScript) |
|---|---|---|---|---|
| **Arranque, Pantallas y Fluidez** | Arranque `cold` en 3 fases + aislamiento `warm`/`hot`, `screen_load` (TTID/TTFD), `FrameMetrics` (`DEADLINE` vs `heuristic`), historial `Looper`, `CaliperWatchdog` | Arranque `cold` en 3 fases + aislamiento `warm`/`hot`, `screen_load` (TTID/TTFD), `CADisplayLink` (120Hz ProMotion), Watchdog Mach | Pure Flutter y Add-to-App, `flutter_frame_timings` (**UI vs Raster**), `CaliperNavigatorObserver` TTID automático | `LongTask` del bucle JS, `screen_load` (TTID/TTFD) y comparativa Native / Flutter / RN |
| **Contexto de Depuración y Spans W3C (`v1.12`)** | `session_id` UUIDv4, 200 breadcrumbs/32 KiB, `startSpan()` + checkpoints, wireframe PNG enmascarado y árbol de layout opt-in (OFF por defecto) | `session_id` UUIDv4, 200 breadcrumbs/32 KiB, `startSpan()` + checkpoints, wireframe PNG enmascarado y árbol de layout opt-in (OFF por defecto) | Comparte `session_id` nativo, 200 breadcrumbs, `startSpan()`, wireframe PNG y árbol de layout opt-in | Comparte `session_id` nativo, 200 breadcrumbs, `startSpan()` + checkpoints |
| **Crash · ANR · FOOM** | NDK `libcaliper_native.so` (sin `libc++_shared.so`, reenvío `SIGQUIT` ANR) + `ApplicationExitInfo` | Excepción Mach en C + `sigaltstack` + **detector FOOM de 9 ramas** + parser `MetricKit` | `FlutterError` / `PlatformDispatcher` + integración nativa con NDK/Mach/ANR/FOOM + **Dart AOT DWARF** | Errores JS/Hermes simbolizados con `SourceMap v3` a líneas TS/TSX |
| **Red · CPU · Build** | Cascada `OkHttp` de 5 fases + W3C `traceparent` + plugins Gradle ASM9/R8, `CaliperCpuProfiler` | Proxy transparente `CaliperAutoURLSessionDelegate`, `CaliperIOSCPUProfiler` (Mach PC), SwiftUI `.caliperScene()`, plugin Fastlane `.dSYM`/IPA | `dart:io` `CaliperHttpOverrides` (5 dominios · W3C `traceparent` · **≈500× compresión**), `CaliperNavigatorObserver`, carga por lotes `--split-debug-info` | `wrapFetchForDenominator` (5 dominios de fallo · **`42 ns` / compresión 550×**) |
| **Seguridad y Coexistencia** | `CaliperExternalProbeBridge` integra Matrix/KOOM/sondas propias, sampling FNV-1a + cola en disco acotada | `CaliperExternalProbeBridge`, logs con limpieza automática de PII y extracción remota auditada | Comparte cola offline, lease FNV-1a y `traceparent` del cliente Nativo | Reutiliza la cola offline, lease FNV-1a y `traceparent` del cliente Nativo |

</details>

## Benchmarks Reales en Dispositivos Físicos (Release OFF vs ON)

Las mediciones en dispositivos físicos corresponden a `v1.8.1`. Con 18 arranques en frío de iOS, el P95 por rango más próximo coincide con el máximo. Pasó de 210,08 a 227,92 ms. El aumento de **17,84 ms (+8,49 %)** superó ambos límites, 15 ms y 1,5 %. Quedan pendientes las pruebas de Flutter y los nuevos colectores en dispositivos físicos con compilaciones Release.

| Prueba | Resultado |
| --- | --- |
| Android · vivo V2343A (Android 14, AOT) · 20 arranques en frío y 15 desplazamientos rápidos | P50 `+6,0 ms` · P95 `-1 ms` · Jank `+0,00 %` · PSS `+2,67 MiB` · APK `+28,0 KiB` · Cierres causados por el SDK `0 / 26` |
| iOS · iPhone 13 Pro Max (120 Hz, `-O`) · 18 arranques en frío y 3 desplazamientos de 3 s | P50 `+3,98 ms` · P95 `+17,84 ms` · Jank `+0,00 %` · `phys_footprint` al desplazarse `+0,34 MiB` · CPU `+0,10 %` · Mach-O `+247,5 KiB` · Cierres causados por el SDK `0 / 20` |
| RN · `sdk-react-native` · 100 000 llamadas a la API y 10 000 tareas largas | `42 ns` por llamada · 550× menos llamadas al puente |
| Go · HTTP + gzip + WAL · Reproducción de 99 996 eventos | 33 566 eventos/s (unos 958 000/s en el proceso) · Comparación de versiones en 0,34–0,90 ms |

El [historial del proyecto (EN)](README.md#physical-device-measurements-for-v181) registra unos 3,8 s para las 12 comprobaciones E2E de Chaos Lab.

[`v1.8.1` (EN)](benchmarks/REPORT.md) · [Android Emulator (EN)](benchmarks/android-emulator.md) · [Release OFF / ON (EN)](benchmarks/README.md) · [Flutter (EN)](demo-app/flutter-sample/README.md) · [M4b-Bench (EN)](docs/roadmap-v1.12.md)

## Integración con Agentes de Código IA (Cursor / Claude Code / Codex / Antigravity)

MCP ofrece 24 herramientas auditadas de solo lectura. Llama a `caliper_evaluate_gate` mediante `POST /v1/mcp` o por stdio con `caliper-mcp`. Asigna `native` a `adapter`. Si necesitas autenticación, pasa la clave de lectura en la variable de entorno `CALIPER_API_KEY`. [Conexión y ejemplos de solicitudes (EN)](docs/mcp.md)

## Capturas de pantalla

<details>
<summary>Más ejemplos y capturas</summary>

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=es&theme=dark)

[Memoria retenida](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=memory) · [Uso de CPU](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=cpu) · [Fallos de negocio](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=business) · [Batería en segundo plano](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=power) · [Investigar con MCP](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=mcp)

[¿Cuándo está lista la pantalla de inicio?](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=load) · [¿Por qué se entrecorta el desplazamiento?](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=scroll) · [¿Qué ralentiza la actualización?](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=refresh)

[Cronología de un fallo](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=crash) · [Fotogramas en Flutter](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=flutter) · [Control de despliegue](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tour=release) · [Precarga de vídeo (EN)](README.md#can-better-prefetching-improve-playback-and-reduce-traffic)

<a href="https://caliper-apm.github.io/caliper/?lang=es&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — Haz clic para abrir la Demo Interactiva" width="100%" /></a>

| **Carga de Pantalla (Zero-Lie TTID / TTFD · v1.12)** | **Cascada W3C Span y Exportación OTLP (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="Rendimiento TTID / TTFD por pantalla (Zero-Lie)" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="Explorador de cascada W3C Span y exportación OTLP" width="100%" /> |
| **Arranque en Frío (3 Fases) y Distribución en 19 Cubetas** | **Red y Recursos (5 Dominios de Fallo + Latencia)** |
| <img src="docs/assets/console-fluency-dark.png" alt="Desglose de arranque en frío en 3 fases e histograma de 19 cubetas" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="Tasa de éxito API, dominios de fallo y distribución de latencia" width="100%" /> |
| **Diagnóstico Profundo (Flamegraph CPU y Fugas Heap)** | **Fallos, ANR y Simbolización Automática (Modo Claro)** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="Flamegraph de CPU y comparativa de dominadores Heap entre versiones" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="Tendencia diaria de fallos y ANR en modo claro" width="100%" /> |

</details>

## Arquitectura del Sistema

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — Arquitectura de Sistema de Extremo a Extremo" width="100%" />
  </picture>
</p>

Los SDK envían eventos comprimidos mediante `POST /v1/ingest`. Usa los archivos R8, Source Map, dSYM o DWARF de la compilación correspondiente para recuperar las líneas de código. El binario de Go integra un WAL. Para varias réplicas, configura ClickHouse, PostgreSQL y almacenamiento de objetos. Comprueba TLS, RBAC y la restauración de copias de seguridad.

Los SDK nativos funcionan sin RN ni Flutter. Puedes conectar sondas existentes con `CaliperExternalProbeBridge`. El muestreo por instalación, los límites por dispositivo cada 24 horas y la cola local de tamaño limitado controlan el volumen de datos.

Usa identificadores seudónimos y revisa los registros y el historial de acciones para detectar datos sensibles. La captura de esquemas de pantalla con datos enmascarados está desactivada por defecto. Verifica los permisos de acceso y los plazos de conservación antes de activarla.

[SDK (EN)](docs/sdk-capabilities.md) · [Gradle / CI (EN)](README.md#investigate-your-own-app) · [Architecture (EN)](docs/architecture.md) · [Docs (EN)](README.md#documentation-hub)

## Licencia

Antes de redistribuir, consulta la [licencia del repositorio](LICENSE) y las [diferencias en los paquetes de la versión 1.12.1](docs/sdk-publishing.md#distribution-record-for-1121).
