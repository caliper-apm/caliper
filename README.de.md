<div align="center">

# Caliper APM

**Open-Source-APM für mobile Apps mit Fokus auf die Nutzererfahrung**

Verfolge Stabilität, Antwortzeiten, Ressourcenverbrauch und Erfolgsraten wichtiger Aktionen.<br>
Prüfe Stacktraces, Flamegraphs und Sitzungsverläufe. Ein Versionsvergleich zeigt, ob die Korrektur wirkt.

Self-Hosting · Android · iOS · React Native · Flutter

**[Demo öffnen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark)** · [SDK installieren](#sdk-installieren) · [Erstes Ereignis senden (EN)](docs/first-event.md) · [Selbst hosten (EN)](docs/self-hosting.md)

[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · **Deutsch**

</div>

**„Seit dem Update ruckelt der Feed beim Scrollen.“** Wie gehst du ohne das betroffene Gerät vor, wenn der Fehler bei dir nicht auftritt?

Vergleiche die Framezeiten nach Version, Ansicht und Gerätemodell. In diesem simulierten Android-Beispiel stieg der Anteil verspäteter Frames im Feed von **1,71 %** auf **3,73 %**.

[![Beim Anzeigen einer Zeile dekodiert der Hauptthread ein Bild. Der Anteil verspäteter Frames stieg von 1,71 % auf 3,73 % und sank nach der Korrektur auf 1,55 %.](docs/assets/investigations/scroll-de.png)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=scroll)

Der Stacktrace des Hauptthreads aus diesem Zeitraum zeigt, dass `onBindViewHolder` die Methode `decodeSync` aufrief. Prüfe in `FeedImageDecoder.kt:92`, ob beim Anzeigen einer Zeile synchron ein Bild dekodiert wird. Nach der Korrektur sank der Anteil verspäteter Frames auf **1,55 %**.

**[Android-Stacktrace ansehen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=scroll)** · [iOS-Stacktrace ansehen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=scroll&platform=ios) · [CPU-Profil prüfen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=cpu)

## Was kannst du mit Caliper untersuchen?

Wähle eine Frage, um die passende Ansicht zu öffnen. Die schreibgeschützte Demo zeigt 14 Tage simulierten Datenverkehr. Die Zeiten in der Tabelle stammen aus der Android-Version `1.1.0`.

| Was fällt auf? | Was du prüfen kannst |
| --- | --- |
| [Seit dem Update ruckelt die Liste.](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=scroll) | Vergleiche den Anteil verspäteter Frames je Version und prüfe den Stacktrace des Hauptthreads aus demselben Zeitraum. |
| [Die Ansicht ist da, aber der Inhalt fehlt noch.](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=load) | Vergleiche das P90 bis zur ersten Anzeige (503 ms) mit dem P90 bis zur vollständigen Anzeige (1.213 ms). Prüfe die Messabdeckung. |
| [Die Anfrage ist schnell. Warum dauert das Neuladen?](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=refresh) | Das P90 lag für die Anfrage bei 94 ms und für die JSON-Analyse bei 265 ms. Prüfe auch das Vorladen der Bilder und die Aktualisierung der Liste. |
| [Die Aktion schlägt trotz HTTP 200 fehl.](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=business) | Unterscheide nach dem letzten Versuch zwischen HTTP-, Parsing- und von der App gemeldeten fachlichen Fehlern. |
| [Der Bildcache wächst weiter.](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=memory) | Verfolge die Referenzen der Heap-Analyse und vergleiche den gebundenen Speicher je Version. |
| [Beim Scrollen steigt die CPU-Last.](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=cpu) | Vergleiche die CPU-Last des Prozesses mit häufigen Aufrufpfaden im nativen Flamegraph. |
| [Was passierte kurz vor dem Absturz?](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=crash) | Gleiche den aufgelösten Stacktrace mit den protokollierten Ereignissen der Sitzung ab. |
| [Im Hintergrund entlädt sich der Akku.](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=power) | Prüfe CPU, Datenverkehr, Standortzugriffe, Wake Locks und Wärmeentwicklung. **Nur im Quellcode** |
| [Wie viele Videodaten wurden umsonst geladen?](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=waste&version=1.1.0&scene=home_feed) | Vergleiche den Anteil pünktlicher Wiedergabestarts mit ungenutzten Downloads. **Nur im Quellcode** |
| [Hat die Korrektur geholfen?](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=release) | Vergleiche die Versionen und prüfe Stichprobengröße und Gründe für die Freigabe oder Sperre. |

[Flutter-Frames ansehen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=flutter) · [Mit MCP untersuchen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=mcp) · [Alle vier SDKs vergleichen (EN)](docs/sdk-capabilities.md)

## Drei Beispiele für den Versionsvergleich

Die simulierten Daten der Android-Demo zeigen die Basisversion `1.0.0`, die fehlerhafte Version `1.1.0` und die Korrektur `1.2.0`. [Eigene App untersuchen](#local-demo).

<a id="warum-ruckelt-der-startbildschirm"></a>

### Warum zuerst die Bilddekodierung prüfen?

Der Stacktrace des Hauptthreads verweist auf `FeedImageDecoder.kt:92`. Auch im [CPU-Profil der betroffenen Version](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=cpu) taucht der Bilddekoder in 58 von 100 nativen Stichproben auf. Prüfe, ob dieser Aufruf den Hauptthread beim Scrollen blockiert.

Verwende beim [Vergleich der drei Versionen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=scroll) dieselbe Ansicht (`home_feed`) und dieselbe Messmethode (`android_frame_metrics_deadline`). Der Anteil verspäteter Frames sank von **3,73 %** in `1.1.0` auf **1,55 %** in `1.2.0`.

### Warum wuchs der Bildcache auf 112 MiB?

Die Zahl der Instanzen stieg von 145 auf 420. Der gebundene Speicher stieg von **44 auf 112 MiB** und fiel wieder auf **44 MiB**. Verfolge die Referenzen aus der [Heap-Analyse (EN)](docs/first-event.md#heap-probe) bis zu `FeedImagePipeline` und prüfe, wann Bilder aus dem Cache entfernt werden. Der Anstieg allein belegt kein Speicherleck.

[![Referenzpfad zum Bildcache und gebundener Speicher je Version](docs/assets/investigations/memory-de.png)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=memory)

### Können Videos schneller starten und dabei weniger Daten verbrauchen?

**Nur im Quellcode** · Bei `open_media` soll das erste Bild spätestens 1,5 Sekunden nach dem Antippen erscheinen. In der fehlerhaften Version blieben **109,84 MiB** der für `next_clip` vorgeladenen Daten ungenutzt.

- [Rechtzeitiger Wiedergabestart (EN)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=impact&version=1.1.0&scene=home_feed) · 95,5 % → **33,0 %** → 98,7 %
- [Anteil verschwendeter Daten (EN)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=waste&version=1.1.0&scene=home_feed) · 8,5 % → **44,9 %** → 8,1 %

[![Englische Ansicht. Von 298,43 MiB wurden 134,12 MiB verschwendet](docs/assets/investigations/waste-en.png)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=waste&version=1.1.0&scene=home_feed)

<details>
<summary>Berechnung und iOS-Beispiele ansehen</summary>

Bei 188 von 193 Versuchen in der fehlerhaften Version lagen Ergebnis und Dauer vor. Bei 62 dieser 188 Versuche begann die Wiedergabe rechtzeitig. Die fünf Versuche ohne Ergebnis werden getrennt gezählt. Der Datenanteil bezieht sich auf die gemessenen Bytes der Antwortinhalte. Beobachtete Unterschiede allein belegen keine Ursache.

[iOS-Ergebnisse (EN)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&platform=ios&tab=impact&version=1.1.0&scene=home_feed) · [iOS-Downloads (EN)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [Anleitung zur Messung (EN)](docs/impact.md#english)

</details>

<details>
<summary>Messwerte für CPU, fachliche Fehler, Energieverbrauch, Ladezeit und Neuladen prüfen</summary>

| Messwert | Simulierter Datenverkehr unter Android |
| --- | --- |
| [Mittlere CPU-Last im Feed](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=cpu) | **16,95 % → 24,83 % → 15,66 %**. In der fehlerhaften Version erscheint der Bilddekoder in 58 von 100 nativen Stichproben. |
| [Fachliche Fehler](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=business) | **26 → 64 → 13**. In der fehlerhaften Version traten bei 34.434 logischen Anfragen zusätzlich 53 Parsing-Fehler auf. Die App muss fachliche Fehler bei HTTP 200 kennzeichnen. |
| [CPU-Last im Hintergrund](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=power) | **0,82 % → 8,32 % → 0,82 %**. Die Akkuentladung betrifft das gesamte Gerät und lässt sich keiner einzelnen App zuschreiben. |
| [P90 bis zur vollständigen Anzeige](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=load) | **1.213 → 751 ms** nach der Korrektur. Vorher lag das P90 bis zur ersten Anzeige bei 503 ms. Von 300 erfolgreichen Ladevorgängen meldeten 298 die vollständige Anzeige. |
| [P90 beim Neuladen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=refresh) | **614 → 351 ms** nach der Korrektur. Zuvor lag das P90 für die Anfrage bei 94 ms und für das Parsen der JSON-Daten bei 265 ms. |

[Energie und Wärme (EN)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=power) · [Messumfang und Abfragen (EN)](docs/power.md#mcp)

</details>

## SDK installieren

| SDK (EN) | 1.12.1 · Einrichtung und Test |
| --- | --- |
| [Android](docs/sdk-android.md) | [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) · API 26+ · Starts im Debug-Build prüfen |
| [iOS](docs/sdk-ios.md) | SwiftPM · iOS 15+ · Im Host den ersten Frame melden |
| [Flutter](docs/sdk-flutter.md) | [pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1) · Native Abhängigkeiten einrichten |
| [React Native](docs/sdk-react-native.md) | [Release-Anhang (EN)](docs/sdk-react-native.md#2-typescript-setup) · Veröffentlichung auf npm steht aus · Bridge registrieren und neu bauen |

- **Android** · `implementation("io.github.caliper-apm:caliper-android:1.12.1")`
- **iOS** · `https://github.com/caliper-apm/caliper.git` · `exact: "1.12.1"` · `CaliperSDK`
- **Flutter** · `flutter pub add caliper_flutter:1.12.1`

> **Hinweise für iOS mit 1.12.1.** Wenn React Native (RN) die Bridge über `init` in Objective-C erzeugt, kann die App abstürzen. Bei Flutter fehlt die Abhängigkeit `FlutterFramework` im SwiftPM-Manifest. Für CocoaPods brauchst du `CaliperSDK` auch lokal. [Die Korrekturen für beide Adapter in 1.12.2 (EN)](docs/adapter-candidate-1.12.2.md) sind noch nicht veröffentlicht.

Verwende bei RN unter Android `resolveNativeBridge(ReactNative)` und prüfe, ob das JS-Ereignis `rn_smoke` ankommt. Filtere bei Flutter die App-Starts mit `--adapter flutter`. [Hinweise zu den Paketen (EN)](docs/sdk-publishing.md#distribution-record-for-1121)

Version 1.12.1 erfasst den thermischen Zustand. Für das Videobeispiel mit `beginAction` und `CaliperDownload` sowie die neuen Energiemessungen musst du SDK und Server aus dem Quellcode desselben Commits bauen. Aktiviere für Aktionen `custom_scene` und vergib Bezeichnungen in der App. Aktiviere für die Energiemessung `power_window`.

[Video (EN)](docs/impact.md#english) · [Power (EN)](docs/power.md#english) · [SDK (EN)](docs/sdk-capabilities.md)

<a id="local-demo"></a>

## Schnellstart

Git · Bash · curl · Go 1.23+ · Node.js 22.13+ · npm · Python 3.9+

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

### Erstes SDK-Ereignis senden

1. Starte `./scripts/first-event.sh` im Stammverzeichnis des Repositorys und lass den Prozess laufen. Der lokale Collector startet ohne Daten.
2. Öffne die Einrichtungsseite ([Android](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=de) · [iOS](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=de)). Prüfe die App-ID `dev.caliper.first`, die Umgebung `dev` und die Stichprobenrate von `100%`.
3. Öffne ein zweites Terminal im selben Verzeichnis. Führe für den [Android-Emulator (EN)](docs/first-event.md#android) `./scripts/try-android.sh` oder für den [iOS-Simulator (EN)](docs/first-event.md#ios) `./scripts/try-ios.sh` aus.

Sobald „Ereignisse empfangen“ erscheint, wähle „Startdaten anzeigen“. Prüfe, ob die Anzahl der Starts gestiegen ist. Bei einem einzelnen Messwert bleibt P90 leer. [Teile deine Erfahrungen](https://github.com/caliper-apm/caliper/discussions/1) ohne Zugangsdaten oder Protokolle.

Beispiele · [Android](examples/first-event/android) · [iOS](examples/first-event/ios) · [Swift](examples/first-event/swift) · [macOS (EN)](docs/first-event.md#swift-sender)

<a id="lokaler-start-ohne-docker-go-123--node-22"></a>

### Simulierte Daten abspielen

Stoppe den Collector mit `Ctrl+C`. Lade die Demodaten in ein neues temporäres Verzeichnis.

```bash
CALIPER_DATA_DIR="$(mktemp -d)" CALIPER_CLEAN_DATA=0 ./scripts/dev-quickstart.sh
```

Untersuche den [Bildcache](http://127.0.0.1:8080/?lang=de&tour=memory) in der [lokalen Konsole](http://127.0.0.1:8080/?lang=de).

Im Vergleich zur nativen Android-Version 1.0.0 ergibt die Prüfung mehrerer Messwerte **BLOCK** für 1.1.0 und **PASS** für 1.2.0.

Führe den Befehl in einem zweiten Terminal im Stammverzeichnis des Repositorys aus.

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

`BLOCK` liefert Exit-Code 2. Ändere das Argument auf `--candidate 1.2.0`, um `PASS` (0) zu erhalten. Ohne `--adapter native` vermischt der Vergleich verschiedene Messverfahren für Frames und ergibt für die korrigierte Version `GATED` (3).

> **[Release-Gate (中文)](docs/release-safety.md)** · Standardmäßig prüft `caliper-gate` **14 Metriken**. Sind die Stabilitätsdaten vergleichbar und tritt ein neuer fataler Absturz mit demselben Fingerabdruck bei **mindestens 3 verschiedenen Installationen** auf, blockiert das Gate den Rollout auch ohne signifikanten Anstieg der gesamten Absturzrate.

<a id="docker-compose-empfohlen"></a>

## Caliper selbst hosten

Prüfe vor dem Start der Demo mit `docker compose up --build` die [Ports und Speicherorte (EN)](docs/self-hosting.md#demo-isolation). Starte das [veröffentlichte Image v1.12.1 (EN)](docs/self-hosting.md#run-a-published-image-with-a-dedicated-volume) mit einem eigenen Volume. Dieses Image unterstützt `--first-app` nicht.

[Einzelknoten und Cluster (EN)](docs/self-hosting.md)

## KI-Coding-Agent-Anbindung (Cursor / Claude Code / Codex / Antigravity)

MCP bietet 24 protokollierte Werkzeuge mit Lesezugriff. Rufe `caliper_evaluate_gate` über `POST /v1/mcp` oder per stdio mit `caliper-mcp` auf. Setze `adapter` auf `native`. Übergib bei aktivierter Authentifizierung einen Schlüssel mit Leserechten über die Umgebungsvariable `CALIPER_API_KEY`. [Verbindung und Beispielanfragen (EN)](docs/mcp.md)

> Vergleiche CPU-Last und Datenverkehr im Hintergrund für alle drei Android-Versionen. Reichen die Daten zur Akkuentladung aus? Was sollten wir auf einem echten Gerät prüfen?

[MCP-Antwort ansehen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tour=mcp)

## Warum Caliper APM?

Die SDKs für Android und iOS lassen sich unabhängig einsetzen. Die Flutter- und RN-Adapter nutzen die native Sitzung mit.

- **Ruckeln.** Filtere nach Ansicht und Gerät. Prüfe im selben Zeitfenster den Stack des Hauptthreads, lange JS-Aufgaben in RN und die Zeiten für UI und Raster in Flutter.
- **Wartezeit.** Vergleiche die Zeiten bis zur ersten Anzeige (TTID) und zur vollständigen Anzeige (TTFD). Untersuche DNS, TCP, TLS und die Zeit bis zum ersten Byte.
- **Ressourcen.** Vergleiche CPU- und Speicherverbrauch je Ansicht. Verfolge in der [Heap-Zusammenfassung eines vorhandenen Messinstruments (EN)](docs/first-event.md#heap-probe), welche Referenzen Objekte im Speicher halten.
- **Wirkung der Korrektur.** Vergleiche dieselbe Ansicht mit demselben Messverfahren. Prüfe die Zahl unterschiedlicher Installationen und die Stichprobenregeln.

Zeitfenster ohne Frames bleiben bei der Auswertung außen vor. Caliper führt DDSketch-Histogramme (±2 %) für die Perzentile zusammen. Fehlende Werte bleiben leer.

<a id="sdk-status"></a>

### Umfang der Tests

Die [CI](.github/workflows/ci.yml) führt [Tests zur Symbolauflösung](server/internal/symbolicator) aus. Prüfe die passenden Symbole für jeden Build in deiner App. Automatische CPU-Stichproben für Dart VM und Hermes JS sowie das Kürzen von HPROF-Dateien auf dem Gerät sind [für v2.0 geplant (EN)](README.md#sdk-status).

<a id="mobile-sdk-funktionsmatrix-android--ios--flutter--react-native"></a>

<details>
<summary>Mobile-SDK-Funktionsmatrix (Android · iOS · Flutter · React Native)</summary>

| Bereich | Android (Kotlin + NDK) | iOS (Swift + C/Mach) | Flutter (`caliper_flutter`) | React Native (TypeScript) |
|---|---|---|---|---|
| **Starts, Screens & Fluency** | 3-Phasen-`cold`-Start + `warm`/`hot`-Isolation, `screen_load` (TTID/TTFD), `FrameMetrics` (`DEADLINE` vs. `heuristic`), `Looper`, `CaliperWatchdog` | 3-Phasen-`cold`-Start + `warm`/`hot`-Isolation, `screen_load` (TTID/TTFD), `CADisplayLink` (120Hz ProMotion), Mach-Watchdog | Pure Flutter & Add-to-App, `flutter_frame_timings` (**UI- vs. Raster-Split**), automatischer `CaliperNavigatorObserver`-TTID | JS-Event-Loop-`LongTask`, `screen_load` (TTID/TTFD) & Native/Flutter/RN-Slicing |
| **Diagnose-Kontext & W3C-Spans (`v1.12`)** | UUIDv4-`session_id`, 200 Breadcrumbs / 32 KiB, `startSpan()` + Checkpoints, Opt-in-Wireframe-PNG & Layout-Tree (Standard AUS) | UUIDv4-`session_id`, 200 Breadcrumbs / 32 KiB, `startSpan()` + Checkpoints, Opt-in-Wireframe-PNG & Layout-Tree (Standard AUS) | Teilt native `session_id`, 200 Breadcrumbs, `startSpan()`, Opt-in-Wireframe-PNG & Layout-Tree | Teilt native `session_id`, 200 Breadcrumbs, `startSpan()` + Checkpoints |
| **Crash · ANR · FOOM** | NDK `libcaliper_native.so` (ohne `libc++_shared.so`, `SIGQUIT`-ANR-Forwarding) + `ApplicationExitInfo` | Pure-C Mach-Exception + `sigaltstack` + **9-Zweig-FOOM-Detektor** + `MetricKit`-Parser | `FlutterError` / `PlatformDispatcher` + native NDK/Mach/ANR/FOOM-Diagnose + **Dart AOT DWARF** | Unbehandelte JS/Hermes-Fehler via `SourceMap v3` auf TS/TSX-Zeilen |
| **Netzwerk · CPU · Build** | 5-Phasen-`OkHttp`-Wasserfall + W3C `traceparent` + Gradle-ASM9/R8-Plugins, `CaliperCpuProfiler` | Transparenter `CaliperAutoURLSessionDelegate`, `CaliperIOSCPUProfiler` (Mach-PC-Sampling), SwiftUI `.caliperScene()`, Fastlane `.dSYM`/IPA | `dart:io` `CaliperHttpOverrides` (5 Domänen · W3C `traceparent` · **≈500× Kompression**), `CaliperNavigatorObserver`, `--split-debug-info`-Batch-Upload | `wrapFetchForDenominator` (5 Fehlerdomänen · **`42 ns` / 550× Bridge-Reduktion**) |
| **Schutz & Koexistenz** | `CaliperExternalProbeBridge` bindet Matrix/KOOM/eigene Probes an, FNV-1a-Lease + begrenzte Disk-Queue | `CaliperExternalProbeBridge`, PII-bereinigtes Ring-Log & auditierter Remote-Log-Abruf | Teilt Offline-Queue, FNV-1a-Lease und `traceparent` mit dem Native-Client | Teilt Offline-Queue, FNV-1a-Lease und `traceparent` mit dem Native-Client |

</details>

## Gemessene Hardware-Benchmarks (Release OFF vs. ON)

Die Gerätemessungen stammen aus `v1.8.1`. Bei 18 iOS-Kaltstarts entspricht das 95. Perzentil nach der Nearest-Rank-Methode dem Maximum. Es stieg von 210,08 auf 227,92 ms. Der Anstieg um **17,84 ms (+8,49 %)** überschritt beide Grenzwerte von 15 ms und 1,5 %. Für Flutter und die neuen Messfunktionen stehen Release-Messungen auf echten Geräten noch aus.

| Test | Ergebnis |
| --- | --- |
| Android · vivo V2343A (Android 14, AOT) · 20 Kaltstarts, 15 schnelle Wischgesten | P50 `+6,0 ms` · P95 `-1 ms` · Jank `+0,00 %` · PSS `+2,67 MiB` · APK `+28,0 KiB` · SDK-bedingte Abstürze `0 / 26` |
| iOS · iPhone 13 Pro Max (120 Hz, `-O`) · 18 Kaltstarts, 3 × 3 s Scrollen | P50 `+3,98 ms` · P95 `+17,84 ms` · Jank `+0,00 %` · `phys_footprint` beim Scrollen `+0,34 MiB` · CPU `+0,10 %` · Mach-O `+247,5 KiB` · SDK-bedingte Abstürze `0 / 20` |
| RN · `sdk-react-native` · 100.000 API-Aufrufe, 10.000 Long Tasks | `42 ns` pro Aufruf · 550× weniger Bridge-Aufrufe |
| Go · HTTP + gzip + WAL · Wiedergabe von 99.996 Ereignissen | 33.566 Ereignisse/s (im Prozess ca. 958.000/s) · Versionsvergleich in 0,34–0,90 ms |

Der [frühere Projektbericht (EN)](README.md#physical-device-measurements-for-v181) nennt rund 3,8 s für 12 E2E-Prüfungen im Chaos Lab.

[`v1.8.1` (EN)](benchmarks/REPORT.md) · [Android Emulator (EN)](benchmarks/android-emulator.md) · [Release OFF / ON (EN)](benchmarks/README.md) · [Flutter (EN)](demo-app/flutter-sample/README.md) · [M4b-Bench (EN)](docs/roadmap-v1.12.md)

## Screenshots

<details>
<summary>Konsolenansichten anzeigen</summary>

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark)

<a href="https://caliper-apm.github.io/caliper/?lang=de&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — Klicken für Interaktive Live-Demo" width="100%" /></a>

| **Bildschirm-Ladezeit (Zero-Lie TTID / TTFD · v1.12)** | **Generischer W3C-Span-Wasserfall & OTLP (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="Zero-Lie TTID- und TTFD-Auswertung pro Screen" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="W3C-Span-Wasserfall mit Checkpoints und OTLP-Trace-Export" width="100%" /> |
| **3-Phasen-Kaltstart & 19-Bucket-Latenzverteilung** | **Netzwerk & Ressourcen (5 Fehlerdomänen + Latenz)** |
| <img src="docs/assets/console-fluency-dark.png" alt="3-Phasen-Kaltstart und 19-Bucket-Histogramm" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="API-Erfolgsrate, 5 Fehlerdomänen und Latenzverteilung" width="100%" /> |
| **Tiefendiagnose (CPU-Flamegraph & Heap-Leckvergleich)** | **Abstürze, ANR & Auto-Symbolisierung (Light Mode)** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="CPU-Flamegraph und Heap-Dominator-Vergleich zwischen Releases" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="Täglicher Crash-/ANR-Trend und Issue-Explorer im Light Mode" width="100%" /> |

</details>

## Systemarchitektur

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — End-to-End Systemarchitektur" width="100%" />
  </picture>
</p>

Die SDKs senden komprimierte Ereignisse über `POST /v1/ingest`. Verwende die zum Build passenden R8-, Source-Map-, dSYM- oder DWARF-Dateien, um Stackframes den Quellzeilen zuzuordnen. Die Go-Binärdatei enthält ein WAL. Richte für mehrere Replikate ClickHouse, PostgreSQL und Objektspeicher ein. Prüfe TLS, RBAC und die Wiederherstellung aus Sicherungen.

Die nativen SDKs kommen ohne RN und Flutter aus. Vorhandene Messinstrumente lassen sich über `CaliperExternalProbeBridge` anbinden. Stichproben pro Installation, ein 24-Stunden-Limit je Gerät und eine Offline-Warteschlange mit fester Kapazität begrenzen das Datenvolumen.

Verwende pseudonyme IDs und prüfe Protokolle und Aktionsverläufe auf sensible Daten. Die Erfassung maskierter Wireframes ist standardmäßig deaktiviert. Prüfe vor der Aktivierung die Zugriffsrechte und Aufbewahrungsfristen.

[SDK (EN)](docs/sdk-capabilities.md) · [Gradle / CI (EN)](README.md#investigate-your-own-app) · [Architecture (EN)](docs/architecture.md) · [Docs (EN)](README.md#documentation-hub)

## Lizenz

Prüfen Sie vor der Weitergabe die [Lizenzdatei](LICENSE) und die [Abweichungen in den Paketen der Version 1.12.1](docs/sdk-publishing.md#distribution-record-for-1121).
