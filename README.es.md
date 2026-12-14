<div align="center">

# Caliper APM

**APM móvil de código abierto para Android, iOS, Flutter y React Native en tu propia infraestructura**

Identifica qué versión ralentizó el arranque, localiza la línea de código que provocó un fallo y comprueba si puedes ampliar el despliegue de la corrección.

[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper)](https://github.com/caliper-apm/caliper/releases)
[![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · **Español** · [Deutsch](README.de.md)

**[Abrir la demo](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tab=overview)** · [Ejecución local](#quickstart) · [Control de despliegue](#release-gate) · [Guías de los SDK](#sdks) · [Impacto del SDK](#benchmarks) · [MCP](docs/mcp.md)

[![La consola de Caliper muestra cómo aumenta el tiempo de arranque en frío en Android con la versión 1.1.0 y se reduce con la 1.2.0](docs/assets/console-overview-es-dark.png)](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tab=overview)

_Explora una instantánea de solo lectura con 14 días de tráfico simulado. No necesitas cuenta ni dispositivo._

[Fallos y ANR](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tab=stability) · [Arranque y fluidez](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tab=fluency) · [Red y recursos](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tab=resources) · [Diagnóstico](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tab=diagnostics)

</div>

> **Investiga un fallo.** En [Fallos y ANR](https://caliper-apm.github.io/caliper/?lang=es&theme=dark&tab=stability), selecciona `OutOfMemoryError in FeedImageDecoder.decodeSync` y abre **Breadcrumbs**. Tras recorrer rápidamente 18 imágenes de alta resolución aparece la alerta de memoria `RUNNING_CRITICAL`. Consulta **Session Timeline** para ver qué ocurrió antes y después del fallo.

<a name="quickstart"></a>

## Ejecuta la demo en local

Los ejemplos usan la rama `main` e incluyen cambios posteriores a la última versión etiquetada. Docker Compose inicia el servidor en Go, la consola web y una API de ejemplo. El proceso de carga sube los símbolos de depuración y envía unos 30 000 eventos simulados por la misma API de ingesta que usan los SDK.

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
```

Usa una red de confianza. La demo expone los puertos `8080` y `8090` sin autenticación. Cuando `caliper-seed` termine con el código `0`, abre [la consola](http://127.0.0.1:8080/?lang=es&theme=dark). El comando `docker compose down` detiene los servicios y conserva el volumen de datos.

<details>
<summary>Ejecutar desde el código fuente con Go 1.23+, Node.js 22.12+ y npm</summary>

Tras clonar el repositorio, omite el comando de Compose y ejecuta este script desde la raíz. Abre [la consola](http://127.0.0.1:8080/?lang=es&theme=dark) cuando aparezca la URL. Pulsa Ctrl+C para detener los servicios.

```bash
./scripts/dev-quickstart.sh
```

</details>

<a name="release-gate"></a>

## ¿Por qué aparece GATED si el arranque es más lento?

En **Android → Panel General**, compara `1.0.0` con `1.1.0` y despliega **Decision details**. Después compara `1.1.0` con `1.2.0`. Estos son los resultados de una primera ejecución local.

| Demo de Android | `1.0.0` | `1.1.0` | `1.2.0` |
| --- | ---: | ---: | ---: |
| P90 del arranque en frío | 993 ms | 1368 ms | 954 ms |
| Arranques en frío | 1109 | 743 | 645 |
| Instalaciones que registraron arranques en frío | 87 | 65 | 39 |
| Instalaciones distintas en total | 96 | 69 | 43 |

Los **743 arranques en frío de `1.1.0` proceden de solo 65 instalaciones**. Por defecto, cada métrica necesita al menos 100 observaciones y 100 instalaciones distintas en cada versión. Ambas comparaciones devuelven `GATED` y dejan la puntuación pendiente. Repetir el arranque en el mismo dispositivo no aumenta el número de instalaciones.

Con la demo en marcha, abre otra terminal en la raíz del repositorio y repite la primera comparación.

```bash
docker compose exec -T caliper caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

<details>
<summary>Compilar la herramienta de línea de comandos y ejecutar la misma comprobación</summary>

```bash
(cd server && go build -o bin/caliper-gate ./cmd/caliper-gate)
server/bin/caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

</details>

La salida incluye `verdict=gated score=withheld` e `insufficient_distinct_installs`. El código de salida es `3`. La herramienta comprueba 14 métricas obligatorias por defecto. Usa `--format json` para consultar `distinct_installs.startup` en cada grupo.

| Código de salida | Qué hacer |
| --- | --- |
| `0` · `PASS` | Confirma que la versión prevista recibió el resultado `pass` antes de continuar. |
| `2` · `BLOCK` | Investiga la regresión o la regla que ha bloqueado el despliegue. |
| `3` · `GATED` | Recopila más datos o revisa si las compilaciones, las políticas de muestreo y las definiciones de las métricas son comparables. |
| `1` | Revisa los argumentos, la conexión y la respuesta del servidor. |

En CI, usa la [acción de GitHub](packages/github-action/release-gate/action.yml) con `allow-gated` desactivado. Consulta la [guía de recopilación y migración (en chino)](docs/release-safety.md) para configurar los umbrales y los flujos críticos.

<a name="sdks"></a>

## Conecta tu aplicación

Los SDK nativos funcionan de forma independiente. Flutter y React Native pueden compartir sesión con la aplicación nativa. Sube los símbolos que correspondan a la aplicación, la plataforma, el entorno, la versión y el número de compilación que vas a distribuir.

| Guía | Primera comprobación | Símbolos |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | Contrasta un mensaje lento del hilo principal con `FrameMetrics`. | R8 / NDK |
| [iOS](docs/sdk-ios.md) | Relaciona las pausas de `CADisplayLink` con las trazas del watchdog. | dSYM |
| [Flutter](docs/sdk-flutter.md) | Separa el coste de la interfaz y el de la rasterización en la [aplicación de ejemplo](demo-app/flutter-sample/README.md). | Dart AOT DWARF |
| [React Native](docs/sdk-react-native.md) | Busca tareas largas de JS en la misma ventana temporal que los fotogramas nativos. | Hermes Source Map |

Registra por separado el primer fotograma (TTID) y el momento en que el contenido está listo (TTFD). Si falta el TTFD, el valor queda vacío. Registra el resultado lógico de cada solicitud por separado de los tiempos de DNS, TCP y TLS.

<details>
<summary>Ver ejemplos de diagnóstico en la consola</summary>

| Cronología de la sesión | Cascada de spans |
| --- | --- |
| ![Cronología de la sesión](docs/assets/console-session-timeline-dark.png) | ![Cascada de spans](docs/assets/console-span-waterfall-dark.png) |
| Carga de pantallas y cobertura de TTFD | Esquema enmascarado de la pantalla al fallar |
| ![Carga de pantallas y cobertura de TTFD](docs/assets/console-screen-load-dark.png) | ![Esquema enmascarado de la pantalla al fallar](docs/assets/console-masked-artifact-dark.png) |

La captura de esquemas enmascarados está desactivada por defecto. Para consultar sesiones y diseños se requieren permisos y un motivo de auditoría.

</details>

## Despliegue e integraciones

- **[Alojamiento propio](docs/self-hosting.md)** · Usa el registro de escritura anticipada integrado en un nodo o despliega un clúster con Helm, ClickHouse, PostgreSQL y almacenamiento de objetos. Actualiza el almacenamiento y el colector antes que la consola, la CLI y los SDK.
- **[Arquitectura](docs/architecture.md)** · Recibe trazas y registros por OTLP, exporta trazas y métricas y envía alertas a Slack, Feishu, Discord o un webhook HTTP.
- **[MCP](docs/mcp.md)** · Consulta los resultados del control de despliegue o investiga un fallo con 24 herramientas de solo lectura por HTTP o entrada y salida estándar.

<a name="benchmarks"></a>

## ¿Qué impacto tiene el SDK?

El [informe en dispositivos físicos](benchmarks/REPORT.md) corresponde a `v1.8.1`. En la [prueba con el emulador de Android](benchmarks/android-emulator.md), el SDK optimizado elevó el uso medio de CPU en **0,34 puntos porcentuales** de un núcleo respecto a la ejecución sin SDK. El aumento del P95 de arranque en frío superó el objetivo de 15 ms en ambas pruebas. **[La validación de las compilaciones Release de v1.12 en dispositivos Android e iOS](docs/roadmap-v1.12.md) sigue pendiente.**

---

[Métricas](spec/metrics-contract.md) · [Sesiones](spec/session-context-contract.md) · [Comparativa con Measure.sh](docs/competitive/measure-sh.md) · [Cambios](CHANGELOG.md) · [Contribuir](CONTRIBUTING.md) · [Seguridad](SECURITY.md) · [Apache 2.0](LICENSE)
