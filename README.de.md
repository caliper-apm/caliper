<div align="center">

# Caliper APM

**Selbst gehostetes Open-Source-APM für Android, iOS, Flutter und React Native**

Finde heraus, ab welcher Version der App-Start länger dauert, verfolge Abstürze bis zur Codezeile und prüfe, ob du den Fix weiter ausrollen kannst.

[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper)](https://github.com/caliper-apm/caliper/releases)
[![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · **Deutsch**

**[Live-Demo öffnen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=overview)** · [Lokaler Start](#quickstart) · [Release-Prüfung](#release-gate) · [SDK-Anleitungen](#sdks) · [SDK-Overhead](#benchmarks) · [MCP](docs/mcp.md)

[![Die Android-Kaltstartzeiten in der Caliper-Konsole steigen mit Version 1.1.0 und sinken mit Version 1.2.0 wieder](docs/assets/console-overview-de-dark.png)](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=overview)

_Die schreibgeschützte Demo zeigt 14 Tage simulierten Datenverkehr. Du brauchst weder ein Konto noch ein Gerät._

[Abstürze und ANR](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=stability) · [App-Start und Bildrate](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=fluency) · [Netzwerk und Ressourcen](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=resources) · [Diagnose](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=diagnostics)

</div>

> **Untersuche einen Absturz.** Wähle unter [Abstürze und ANR](https://caliper-apm.github.io/caliper/?lang=de&theme=dark&tab=stability) den Eintrag `OutOfMemoryError in FeedImageDecoder.decodeSync` und öffne **Breadcrumbs**. Auf schnelles Scrollen durch 18 hochauflösende Bilder folgt die Speicherwarnung `RUNNING_CRITICAL`. Unter **Session Timeline** siehst du die Ereignisse rund um den Absturz.

<a name="quickstart"></a>

## Demo lokal starten

Die Beispiele nutzen den Branch `main` mit Änderungen seit dem letzten Release-Tag. Docker Compose startet den Go-Server, die Webkonsole und eine Beispiel-API. Das Startskript lädt die Debug-Symbole hoch und sendet rund 30.000 simulierte Ereignisse über dieselbe Schnittstelle wie die SDKs.

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
```

Nutze ein vertrauenswürdiges Netzwerk, da die Demo die Ports `8080` und `8090` ohne Authentifizierung freigibt. Sobald `caliper-seed` mit Code `0` endet, öffne die [Konsole](http://127.0.0.1:8080/?lang=de&theme=dark). Mit `docker compose down` stoppst du die Dienste. Das Datenvolume bleibt erhalten.

<details>
<summary>Aus dem Quellcode starten mit Go 1.23+, Node.js 22.12+ und npm</summary>

Überspringe nach dem Klonen den Compose-Befehl und führe dieses Skript im Stammverzeichnis des Repositorys aus. Öffne die [Konsole](http://127.0.0.1:8080/?lang=de&theme=dark), sobald die URL erscheint. Mit Strg+C beendest du die Dienste.

```bash
./scripts/dev-quickstart.sh
```

</details>

<a name="release-gate"></a>

## Warum lautet das Ergebnis trotz langsamerem Start GATED?

Vergleiche unter **Android → App-Übersicht** zuerst `1.0.0` mit `1.1.0` und öffne **Decision details**. Vergleiche anschließend `1.1.0` mit `1.2.0`. Die Tabelle zeigt einen lokalen Durchlauf mit leerem Datenspeicher.

| Android-Demo | `1.0.0` | `1.1.0` | `1.2.0` |
| --- | ---: | ---: | ---: |
| Kaltstart P90 | 993 ms | 1.368 ms | 954 ms |
| Kaltstarts | 1.109 | 743 | 645 |
| Installationen mit Kaltstartdaten | 87 | 65 | 39 |
| Installationen insgesamt | 96 | 69 | 43 |

Die **743 Kaltstarts von `1.1.0` stammen aus nur 65 Installationen**. Standardmäßig braucht jede Metrik pro Version mindestens 100 Messwerte aus mindestens 100 verschiedenen Installationen. Beide Vergleiche ergeben `GATED`. Der Score bleibt offen. Weitere Starts derselben Installation erhöhen die Zahl der Installationen nicht.

Lass die Demo laufen und wiederhole den ersten Vergleich in einem zweiten Terminal im Stammverzeichnis des Repositorys.

```bash
docker compose exec -T caliper caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

<details>
<summary>CLI aus dem Quellcode bauen und dieselbe Prüfung ausführen</summary>

```bash
(cd server && go build -o bin/caliper-gate ./cmd/caliper-gate)
server/bin/caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

</details>

Die Ausgabe enthält `verdict=gated score=withheld` und `insufficient_distinct_installs`. Der Exit-Code ist `3`. Die CLI prüft standardmäßig 14 Pflichtmetriken. Mit `--format json` siehst du für beide Gruppen den Wert von `distinct_installs.startup`.

| Exit-Code | Nächster Schritt |
| --- | --- |
| `0` · `PASS` | Prüfe, ob das Ergebnis für die vorgesehene Version `pass` lautet, und setze den Rollout fort. |
| `2` · `BLOCK` | Untersuche die Regression oder die Regel, die den Rollout blockiert. |
| `3` · `GATED` | Sammle mehr Daten oder prüfe, ob Builds, Stichprobenregeln und Metrikdefinitionen vergleichbar sind. |
| `1` | Prüfe Argumente, Serververbindung und Antwort. |

Lass in der [GitHub Action](packages/github-action/release-gate/action.yml) für CI die Option `allow-gated` deaktiviert. Der [Migrationsleitfaden auf Chinesisch](docs/release-safety.md) erklärt Schwellenwerte und die Prüfung kritischer Abläufe.

<a name="sdks"></a>

## Eigene App anbinden

Die nativen SDKs sind eigenständig nutzbar. Flutter und React Native können sich eine Sitzung mit der Host-App teilen. Lade die Symbole hoch, die zu App, Plattform, Umgebung, Version und Build-Nummer der ausgelieferten App passen.

| Anleitung | Erste Prüfung | Symbole |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | Gleiche langsame Nachrichten im Hauptthread mit `FrameMetrics` ab. | R8 / NDK |
| [iOS](docs/sdk-ios.md) | Ordne Aussetzer von `CADisplayLink` den Watchdog-Stacks zu. | dSYM |
| [Flutter](docs/sdk-flutter.md) | Unterscheide in der [Beispiel-App](demo-app/flutter-sample/README.md) die Last im UI- und Raster-Thread. | Dart AOT DWARF |
| [React Native](docs/sdk-react-native.md) | Vergleiche lange JS-Tasks mit nativen Frames aus demselben Zeitfenster. | Hermes Source Map |

Erfasse den ersten sichtbaren Frame (TTID) und den Zeitpunkt, an dem der Inhalt vollständig nutzbar ist (TTFD). Fehlende TTFD-Werte bleiben offen. Erfasse den Erfolg einer Anfrage getrennt von den Laufzeiten für DNS, TCP und TLS.

<details>
<summary>Diagnosebeispiele in der Konsole ansehen</summary>

| Sitzungsverlauf | Wasserfalldiagramm der Spans |
| --- | --- |
| ![Sitzungsverlauf](docs/assets/console-session-timeline-dark.png) | ![Wasserfalldiagramm der Spans](docs/assets/console-span-waterfall-dark.png) |
| Ladezeiten und TTFD-Abdeckung | Maskiertes Layout beim Absturz |
| ![Ladezeiten und TTFD-Abdeckung](docs/assets/console-screen-load-dark.png) | ![Maskiertes Layout beim Absturz](docs/assets/console-masked-artifact-dark.png) |

Die Erfassung maskierter Layouts ist standardmäßig aus. Für Sitzungs- und Layoutabfragen sind die passenden Rechte und eine Begründung für das Auditprotokoll erforderlich.

</details>

## Betrieb und Integrationen

- **[Self-Hosting](docs/self-hosting.md)** · Nutze auf einem Knoten das integrierte Write-Ahead-Log oder betreibe per Helm einen Cluster mit ClickHouse, PostgreSQL und Objektspeicher. Aktualisiere Speicher und Collector vor Konsole, CLI und SDKs.
- **[Architektur](docs/architecture.md)** · Empfange Traces und Logs über OTLP, exportiere Traces und Metriken und sende Alarme an Slack, Feishu, Discord oder einen HTTP-Webhook.
- **[MCP](docs/mcp.md)** · Über HTTP oder die Standardein- und -ausgabe stehen 24 Werkzeuge mit Lesezugriff für Release-Prüfungen und Fehleranalysen bereit.

<a name="benchmarks"></a>

## Wie viel Leistung kostet das SDK?

Der [Bericht zu physischen Geräten](benchmarks/REPORT.md) bezieht sich auf `v1.8.1`. Im [Android-Emulator](benchmarks/android-emulator.md) lag die mittlere CPU-Auslastung mit optimiertem SDK um **0,34 Prozentpunkte** eines Kerns über dem Wert ohne SDK. Der Anstieg der Kaltstartzeit beim 95. Perzentil überschritt in beiden Versuchen den Zielwert von 15 ms. **[Die Prüfung der Release-Builds von v1.12 auf physischen Android- und iOS-Geräten](docs/roadmap-v1.12.md) steht noch aus.**

---

[Metriken](spec/metrics-contract.md) · [Sitzungen](spec/session-context-contract.md) · [Vergleich mit Measure.sh](docs/competitive/measure-sh.md) · [Änderungen](CHANGELOG.md) · [Mitwirken](CONTRIBUTING.md) · [Sicherheit](SECURITY.md) · [Apache 2.0](LICENSE)
