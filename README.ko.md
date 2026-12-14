<div align="center">

# Caliper APM

**Android, iOS, Flutter, React Native를 지원하는 자체 호스팅 오픈 소스 모바일 APM**

앱 시작이 느려진 버전을 찾고, 크래시가 발생한 소스 코드 줄을 확인한 뒤, 수정 버전의 배포를 확대해도 되는지 판단하세요.

[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper)](https://github.com/caliper-apm/caliper/releases)
[![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · **한국어** · [Español](README.es.md) · [Deutsch](README.de.md)

**[온라인 데모 열기](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=overview)** · [로컬 실행](#quickstart) · [배포 판정](#release-gate) · [SDK 연동](#sdks) · [성능 오버헤드](#benchmarks) · [MCP](docs/mcp.md)

[![Android 콜드 스타트 시간이 1.1.0에서 늘었다가 1.2.0에서 줄어든 모습을 보여 주는 Caliper 콘솔](docs/assets/console-overview-ko-dark.png)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=overview)

_14일간의 모의 트래픽으로 만든 읽기 전용 데모입니다. 계정이나 실제 기기 없이 살펴볼 수 있습니다._

[크래시 및 ANR](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=stability) · [앱 시작과 렌더링](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=fluency) · [네트워크 및 리소스](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=resources) · [상세 진단](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=diagnostics)

</div>

> **크래시를 직접 조사해 보세요.** [크래시 및 ANR](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=stability)에서 `OutOfMemoryError in FeedImageDecoder.decodeSync`를 선택하고 **Breadcrumbs**를 엽니다. 고해상도 이미지 18장을 빠르게 스크롤한 뒤 `RUNNING_CRITICAL` 메모리 경고가 나타납니다. **Session Timeline**에서 전후 이벤트를 확인하세요.

<a name="quickstart"></a>

## 로컬에서 데모 실행하기

아래 예제는 최신 릴리스 태그 이후의 변경 사항을 포함한 `main` 브랜치를 사용합니다. Docker Compose가 Go 서버, 웹 콘솔, 예제 API를 시작합니다. 초기 데이터 적재 과정에서 심볼 파일을 업로드하고 SDK와 같은 수집 API로 모의 이벤트 약 3만 건을 전송합니다.

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
```

데모는 `8080`, `8090` 포트를 인증 없이 개방하므로 신뢰할 수 있는 네트워크에서 실행하세요. `caliper-seed`가 종료 코드 `0`으로 끝나면 [콘솔](http://127.0.0.1:8080/?lang=ko&theme=dark)을 엽니다. `docker compose down`을 실행하면 데이터 볼륨은 유지한 채 서비스가 중지됩니다.

<details>
<summary>소스에서 실행하려면 Go 1.23 이상, Node.js 22.12 이상, npm이 필요합니다</summary>

저장소를 복제한 후 Compose 단계는 건너뛰고 저장소 루트에서 아래 스크립트를 실행하세요. 주소가 출력되면 [콘솔](http://127.0.0.1:8080/?lang=ko&theme=dark)을 엽니다. 종료하려면 Ctrl+C를 누르세요.

```bash
./scripts/dev-quickstart.sh
```

</details>

<a name="release-gate"></a>

## 앱 시작이 느려졌는데 왜 GATED로 표시될까요?

**Android → 앱 대시보드**에서 `1.0.0`과 `1.1.0`을 비교하고 **Decision details**를 펼치세요. 다음으로 `1.1.0`과 `1.2.0`을 비교하세요. 아래는 로컬에서 처음 실행했을 때의 결과입니다.

| Android 데모 | `1.0.0` | `1.1.0` | `1.2.0` |
| --- | ---: | ---: | ---: |
| 콜드 스타트 P90 | 993 ms | 1,368 ms | 954 ms |
| 콜드 스타트 횟수 | 1,109 | 743 | 645 |
| 콜드 스타트를 보고한 고유 설치 수 | 87 | 65 | 39 |
| 버전별 전체 고유 설치 수 | 96 | 69 | 43 |

`1.1.0`의 **콜드 스타트 743건은 고유 설치 65개**에서 발생했습니다. 기본 규칙은 지표마다 각 버전에서 관측값 100개 이상과 해당 지표를 보고한 고유 설치 100개 이상을 요구합니다. 두 비교 모두 `GATED`로 판정돼 점수 산정을 보류합니다. 같은 기기에서 앱을 여러 번 실행해도 고유 설치 수는 늘지 않습니다.

데모를 실행한 상태에서 다른 터미널을 열고 저장소 루트에서 첫 번째 비교를 다시 실행하세요.

```bash
docker compose exec -T caliper caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

<details>
<summary>소스에서 CLI를 빌드해 같은 검사 실행하기</summary>

```bash
(cd server && go build -o bin/caliper-gate ./cmd/caliper-gate)
server/bin/caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

</details>

결과에 `verdict=gated score=withheld`와 `insufficient_distinct_installs`가 표시되며 종료 코드는 `3`입니다. 기본적으로 필수 지표 14개를 검사합니다. `--format json`으로 각 그룹의 `distinct_installs.startup`을 확인할 수 있습니다.

| 종료 코드 | 다음 단계 |
| --- | --- |
| `0` · `PASS` | 대상 버전의 판정이 `pass`인지 확인한 뒤 배포를 진행하세요. |
| `2` · `BLOCK` | 성능 저하나 배포를 차단한 규칙을 조사하세요. |
| `3` · `GATED` | 표본을 추가하거나 빌드, 샘플링 정책, 지표 정의가 비교 가능한지 확인하세요. |
| `1` | 인수, 서버 연결, 응답을 확인하세요. |

CI에서 [GitHub Action](packages/github-action/release-gate/action.yml)을 사용할 때는 `allow-gated`를 비활성화한 상태로 유지하세요. 임계값과 주요 화면 설정은 [수집 및 마이그레이션 가이드(중국어)](docs/release-safety.md)를 참조하세요.

<a name="sdks"></a>

## 앱에 SDK 연동하기

네이티브 SDK는 독립적으로 사용할 수 있습니다. Flutter와 React Native는 호스트 앱과 세션을 공유할 수 있습니다. 배포하는 앱, 플랫폼, 환경, 버전, 빌드 번호에 맞는 심볼을 업로드하세요.

| 연동 가이드 | 먼저 확인할 항목 | 심볼 |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | 메인 스레드에서 지연된 메시지 처리와 `FrameMetrics`를 대조합니다. | R8 / NDK |
| [iOS](docs/sdk-ios.md) | `CADisplayLink` 지연과 Watchdog 스택을 대조합니다. | dSYM |
| [Flutter](docs/sdk-flutter.md) | [예제 앱](demo-app/flutter-sample/README.md)에서 UI 스레드와 래스터 스레드의 지연을 구분합니다. | Dart AOT DWARF |
| [React Native](docs/sdk-react-native.md) | JS 장기 작업을 같은 시간대의 네이티브 프레임과 대조합니다. | Hermes Source Map |

첫 프레임 표시 시점(TTID)과 주요 콘텐츠 표시 완료 시점(TTFD)을 각각 기록하세요. TTFD를 보고하지 않으면 결측값으로 남습니다. 요청의 최종 성공 여부는 DNS, TCP, TLS 소요 시간과 별도로 기록하세요.

<details>
<summary>콘솔에서 세션과 화면 진단 예시 보기</summary>

| 세션 타임라인 | 스팬 워터폴 |
| --- | --- |
| ![세션 타임라인](docs/assets/console-session-timeline-dark.png) | ![스팬 워터폴](docs/assets/console-span-waterfall-dark.png) |
| 화면 로드 및 TTFD 보고율 | 마스킹된 크래시 와이어프레임 |
| ![화면 로드 및 TTFD 보고율](docs/assets/console-screen-load-dark.png) | ![마스킹된 크래시 와이어프레임](docs/assets/console-masked-artifact-dark.png) |

마스킹된 와이어프레임 수집은 기본적으로 꺼져 있습니다. 세션과 레이아웃을 조회하려면 권한과 감사용 사유가 필요합니다.

</details>

## 배포 및 도구 연동

- **[자체 호스팅](docs/self-hosting.md)** · 단일 노드에서는 내장 WAL을 사용하고, 클러스터는 Helm으로 배포해 ClickHouse, PostgreSQL, 객체 스토리지를 연결할 수 있습니다. 스토리지와 수집 서버를 먼저 업데이트한 다음 콘솔, CLI, SDK를 업데이트하세요.
- **[아키텍처](docs/architecture.md)** · OTLP로 트레이스와 로그를 수신하고 트레이스와 지표를 내보냅니다. Slack, Feishu, Discord 또는 HTTP 웹훅으로 알림을 보낼 수 있습니다.
- **[MCP](docs/mcp.md)** · HTTP 또는 표준 입출력을 통해 읽기 전용 도구 24개로 배포 판정과 크래시를 조회합니다.

<a name="benchmarks"></a>

## SDK의 성능 오버헤드는 얼마나 될까요?

[실기기 보고서](benchmarks/REPORT.md)는 `v1.8.1` 기준입니다. [Android 에뮬레이터 비교](benchmarks/android-emulator.md)에서 최적화한 SDK를 켰을 때 단일 코어 기준 평균 CPU 사용률이 껐을 때보다 **0.34%p** 높았습니다. 두 실험 모두 콜드 스타트 P95 증가량이 목표인 15 ms를 넘었습니다. **[v1.12의 Android 및 iOS 실기기 Release 빌드 검증](docs/roadmap-v1.12.md)은 아직 완료되지 않았습니다.**

---

[지표 정의](spec/metrics-contract.md) · [세션 명세](spec/session-context-contract.md) · [Measure.sh 비교](docs/competitive/measure-sh.md) · [변경 이력](CHANGELOG.md) · [기여 방법](CONTRIBUTING.md) · [보안](SECURITY.md) · [Apache 2.0](LICENSE)
