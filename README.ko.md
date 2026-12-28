<div align="center">

# Caliper APM

**실제 사용자 경험을 중심으로 모바일 앱 성능을 모니터링하고 진단하는 오픈 소스 플랫폼**

앱 안정성, 응답 속도, 리소스 사용량과 주요 작업의 성공률을 지속적으로 확인하세요.<br>
호출 스택 샘플, 플레임 그래프, 세션 타임라인으로 원인을 조사하고 버전별 지표를 비교해 개선 효과를 검증하세요.

자체 호스팅 · Android · iOS · React Native · Flutter

**[온라인 데모](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark)** · [SDK 설치](#sdk-설치) · [첫 이벤트 전송 (EN)](docs/first-event.md) · [직접 호스팅하기 (EN)](docs/self-hosting.md)

[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · **한국어** · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

**“업데이트하고 나서 홈 피드를 스크롤할 때 가끔 끊겨요.”** 사용자 기기를 직접 확인할 수도 없고 테스트 기기에서 재현되지도 않는다면 어디서부터 살펴봐야 할까요?

먼저 버전, 화면, 기기 모델별로 프레임 지연을 비교합니다. 아래 Android 시뮬레이션 예시에서는 홈 피드의 지연 프레임 비율이 <strong>1.71%</strong>에서 <strong>3.73%</strong>로 올랐습니다.

[![목록 항목을 표시할 때 이미지를 동기적으로 디코딩한 메인 스레드 스택과 1.71%에서 3.73%로 올랐다가 수정 후 1.55%로 떨어진 지연 프레임 비율](docs/assets/investigations/scroll-ko.png)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=scroll)

지연 구간에 수집된 메인 스레드 스택을 보면 `onBindViewHolder`가 `decodeSync`를 호출했습니다. `FeedImageDecoder.kt:92`에서 목록 항목을 표시할 때 이미지를 동기적으로 디코딩하는지 확인하세요. 수정 버전에서는 지연 프레임 비율이 <strong>1.55%</strong>로 낮아졌습니다.

**[Android 스택 보기](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=scroll)** · [iOS 스택 보기](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=scroll&platform=ios) · [CPU 샘플과 비교하기](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=cpu)

## Caliper로 어떤 문제를 분석할 수 있나요?

증상을 선택하면 해당 분석 화면이 열립니다. 읽기 전용 데모는 14일간의 모의 데이터를 사용합니다. 표의 소요 시간은 Android 버전 `1.1.0` 기준입니다.

| 문제 상황 | 확인할 단서 |
| --- | --- |
| [업데이트 후 스크롤이 끊기나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=scroll) | 버전별 지연 프레임 비율을 비교하고 같은 구간에 수집된 메인 스레드 스택을 확인합니다. |
| [화면이 뜬 뒤에도 내용을 기다려야 하나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=load) | 첫 표시 시간(P90 503 ms)과 전체 표시 시간(P90 1,213 ms)을 비교하고 전체 표시 보고 비율을 확인합니다. |
| [요청은 빠른데 새로고침은 왜 느릴까요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=refresh) | 네트워크 요청은 P90 94 ms, JSON 파싱은 P90 265 ms입니다. 이미지 미리 가져오기와 목록 갱신 시간도 확인할 수 있습니다. |
| [HTTP 200인데 작업은 실패했나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=business) | 재시도 후 최종 결과를 HTTP 오류, 파싱 오류, 앱이 보고한 비즈니스 로직 오류로 구분합니다. |
| [이미지 캐시가 계속 커지나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=memory) | 힙 프로브의 참조 경로를 따라가며 버전별 보유 메모리를 비교합니다. |
| [스크롤할 때 CPU 사용량이 급증하나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=cpu) | 프로세스 CPU 추이와 네이티브 플레임 그래프에서 부하가 집중되는 호출 경로를 찾습니다. |
| [크래시 직전에 무슨 일이 있었나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=crash) | 복원한 호출 스택과 세션 타임라인의 이벤트를 대조합니다. |
| [백그라운드에서 배터리가 빨리 닳나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=power) | CPU, 트래픽, 위치 정보 사용, 웨이크 락과 발열을 확인합니다. **소스 빌드 전용** |
| [미리 받은 영상 중 얼마나 쓰지 않았나요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=waste&version=1.1.0&scene=home_feed) | 시간 내 재생 비율과 사용하지 않은 다운로드 용량을 비교합니다. **소스 빌드 전용** |
| [수정 버전 배포를 확대해도 될까요?](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=release) | 기준 버전과 배포 후보의 표본 수와 배포 판정 근거를 확인합니다. |

[Flutter 프레임 분석](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=flutter) · [MCP로 분석](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=mcp) · [네 가지 SDK 비교 (EN)](docs/sdk-capabilities.md)

## 세 버전으로 살펴보는 수정 효과

Android 데모 앱의 모의 데이터로 기준 버전 `1.0.0`, 문제가 생긴 `1.1.0`, 수정 버전 `1.2.0`을 비교합니다. [내 앱 분석하기](#local-demo)

<a id="홈-피드-스크롤이-왜-끊길까요"></a>

### 왜 이미지 디코딩부터 확인할까요?

프레임이 지연된 구간의 메인 스레드 스택이 `FeedImageDecoder.kt:92`를 가리킵니다. [문제가 발생한 버전의 CPU 샘플](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=cpu)을 보면 네이티브 샘플 100개 중 58개에서도 이미지 디코딩 함수가 나타납니다. 스크롤할 때 이 호출이 메인 스레드를 차단하는지 확인하세요.

[세 버전을 비교](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=scroll)할 때는 같은 화면 `home_feed`와 같은 측정 방식 `android_frame_metrics_deadline`을 사용합니다. 지연 프레임 비율은 `1.1.0`의 <strong>3.73%</strong>에서 `1.2.0`의 <strong>1.55%</strong>로 낮아졌습니다.

### 이미지 캐시가 왜 112 MiB까지 늘어났나요?

인스턴스 수는 145개에서 420개로 늘었고 보유 메모리는 **44 → 112 → 44 MiB** 순으로 변했습니다. 누수로 판단하기 전에 [힙 프로브 (EN)](docs/first-event.md#heap-probe)의 참조 경로를 따라 `FeedImagePipeline`이 언제 캐시를 비우는지 확인하세요.

[![이미지 캐시 참조 경로와 세 버전의 보유 메모리](docs/assets/investigations/memory-ko.png)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=memory)

### 동영상을 더 빨리 재생하면서 트래픽도 줄일 수 있을까요?

**소스 빌드 전용** · `open_media`는 탭한 후 1.5초 안에 첫 프레임이 표시되는지 측정합니다. 문제가 생긴 버전에서 `next_clip`을 미리 받아 놓고 사용하지 않은 용량은 <strong>109.84 MiB</strong>였습니다.

- [시간 내 재생 시작 비율 (EN)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=impact&version=1.1.0&scene=home_feed) · 95.5% → **33.0%** → 98.7%
- [낭비한 트래픽 비율 (EN)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=waste&version=1.1.0&scene=home_feed) · 8.5% → **44.9%** → 8.1%

[![영어 화면에서 측정한 298.43 MiB 중 낭비한 트래픽은 134.12 MiB](docs/assets/investigations/waste-en.png)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=waste&version=1.1.0&scene=home_feed)

<details>
<summary>집계 기준과 iOS 예제 보기</summary>

문제가 생긴 버전에서 193회 시작했고 소요 시간과 결과를 기록한 188회 중 62회가 시간 내에 재생됐습니다. 결과가 없는 5회는 별도로 집계합니다. 낭비 비율의 분모는 측정한 응답 본문의 바이트 수입니다. 관측값 차이만으로 인과관계를 확정할 수 없습니다.

[iOS 작업 결과 (EN)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&platform=ios&tab=impact&version=1.1.0&scene=home_feed) · [iOS 다운로드 (EN)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [수집 설정 (EN)](docs/impact.md#english)

</details>

<details>
<summary>CPU, 비즈니스 오류, 전력, 화면 표시 및 새로고침 측정값 확인하기</summary>

| 지표 | Android 모의 데이터 |
| --- | --- |
| [홈 피드 평균 CPU 사용률](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=cpu) | **16.95% → 24.83% → 15.66%**. 문제가 생긴 버전의 네이티브 샘플 100개 중 58개에 이미지 디코딩 함수가 나타납니다. |
| [비즈니스 오류](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=business) | **26 → 64 → 13건**. 문제가 생긴 버전의 논리 요청 34,434건 중 파싱 오류가 별도로 53건 있었습니다. HTTP 200 응답의 비즈니스 오류는 앱에서 표시해야 합니다. |
| [백그라운드 CPU 사용률](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=power) | **0.82% → 8.32% → 0.82%**. 배터리 감소량은 기기 전체의 수치여서 한 앱의 영향으로 단정할 수 없습니다. |
| [전체 표시 P90](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=load) | 수정 전후 **1,213 → 751 ms**. 수정 전 첫 표시 P90은 503 ms였고 로드에 성공한 300건 중 298건에서 전체 표시를 보고했습니다. |
| [새로고침 P90](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=refresh) | 수정 전후 **614 → 351 ms**. 수정 전 네트워크 요청의 P90은 94 ms, JSON 파싱의 P90은 265 ms였습니다. |

[전력 및 발열 화면 (EN)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tab=power) · [수집 범위와 재현 방법 (EN)](docs/power.md#mcp)

</details>

## SDK 설치

| SDK (EN) | 1.12.1 · 설정과 확인 |
| --- | --- |
| [Android](docs/sdk-android.md) | [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) · API 26+ · 디버그 앱 시작 횟수 확인 |
| [iOS](docs/sdk-ios.md) | SwiftPM · iOS 15+ · 호스트에서 첫 프레임 보고 |
| [Flutter](docs/sdk-flutter.md) | [pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1) · 네이티브 의존성 설정 |
| [React Native](docs/sdk-react-native.md) | [릴리스 첨부 파일 (EN)](docs/sdk-react-native.md#2-typescript-setup) · npm 게시 대기 중 · 브리지 등록 후 다시 빌드 |

- **Android** · `implementation("io.github.caliper-apm:caliper-android:1.12.1")`
- **iOS** · `https://github.com/caliper-apm/caliper.git` · `exact: "1.12.1"` · `CaliperSDK`
- **Flutter** · `flutter pub add caliper_flutter:1.12.1`

> **iOS 연동 시 주의 사항**　1.12.1에서는 React Native(RN)가 Objective-C의 `init`으로 브리지를 생성할 때 앱이 비정상 종료될 수 있습니다. Flutter의 SwiftPM 설정에는 `FlutterFramework` 의존성이 빠져 있습니다. CocoaPods를 사용하려면 로컬에 `CaliperSDK`도 준비하세요. [두 어댑터의 수정 후보 1.12.2 (EN)](docs/adapter-candidate-1.12.2.md)는 아직 배포되지 않았습니다.

Android에서 RN을 사용할 때는 `resolveNativeBridge(ReactNative)`를 호출하고 JS에서 보낸 `rn_smoke`를 확인하세요. Flutter에서는 `--adapter flutter`로 시작 이벤트를 확인하세요. [배포 파일 관련 안내 (EN)](docs/sdk-publishing.md#distribution-record-for-1121)

1.12.1은 기기의 열 상태를 기록합니다. 동영상 미리 가져오기 예제의 `beginAction`, `CaliperDownload`와 새 전력 수집기는 소스에서 빌드해야 합니다. 같은 커밋의 SDK와 서버를 사용하세요. 작업을 측정하려면 `custom_scene`을 켜고 앱에서 라벨을 지정하세요. 전력 측정에는 `power_window`를 켜세요.

[Video (EN)](docs/impact.md#english) · [Power (EN)](docs/power.md#english) · [SDK (EN)](docs/sdk-capabilities.md)

<a id="local-demo"></a>

## 빠른 시작

Git · Bash · curl · Go 1.23+ · Node.js 22.13+ · npm · Python 3.9+

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

### 첫 SDK 이벤트 전송

1. 저장소 루트에서 `./scripts/first-event.sh`를 실행하고 터미널을 열어 두세요. 로컬 수집기는 데이터가 없는 상태에서 시작합니다.
2. 설정 화면([Android](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=ko) · [iOS](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=ko))에서 앱 ID `dev.caliper.first`, 환경 `dev`, 샘플링 비율 `100%`를 확인하세요.
3. 새 터미널에서 같은 디렉터리로 이동하세요. [Android 에뮬레이터 (EN)](docs/first-event.md#android)는 `./scripts/try-android.sh`를, [iOS 시뮬레이터 (EN)](docs/first-event.md#ios)는 `./scripts/try-ios.sh`를 실행하세요.

‘이벤트 수신 완료’가 표시되면 ‘시작 샘플 보기’를 눌러 시작 횟수가 늘었는지 확인하세요. 샘플이 하나일 때는 P90이 비어 있습니다. [결과나 어려웠던 점을 공유할 때](https://github.com/caliper-apm/caliper/discussions/1) 인증 정보와 로그는 제외하세요.

예제 · [Android](examples/first-event/android) · [iOS](examples/first-event/ios) · [Swift](examples/first-event/swift) · [macOS (EN)](docs/first-event.md#swift-sender)

<a id="로컬-docker-없이-실행-go-123--node-22"></a>

### 모의 데이터로 확인하기

`Ctrl+C`로 첫 이벤트 수집기를 중지하세요. 다음 명령은 새 임시 디렉터리에 데모 데이터를 저장합니다.

```bash
CALIPER_DATA_DIR="$(mktemp -d)" CALIPER_CLEAN_DATA=0 ./scripts/dev-quickstart.sh
```

[로컬 콘솔](http://127.0.0.1:8080/?lang=ko)에서 [이미지 캐시](http://127.0.0.1:8080/?lang=ko&tour=memory)를 확인하세요.

Android 네이티브 1.0.0을 기준으로 여러 지표를 비교하면 릴리스 판정은 1.1.0에서 **BLOCK**, 1.2.0에서 <strong>PASS</strong>입니다.

새 터미널에서 저장소 루트로 이동한 후 다음 명령을 실행하세요.

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

`BLOCK`의 종료 코드는 2입니다. `--candidate 1.2.0`으로 바꾸면 `PASS`(0)가 됩니다. 수정 버전에서 `--adapter native`를 빼면 여러 프레임 판정 방식이 섞여 `GATED`(3)가 됩니다.

> **[배포 판정 (中文)](docs/release-safety.md)** · 기본적으로 **14개 지표**를 확인합니다. 두 버전의 안정성 데이터를 비교할 수 있고 동일한 신규 치명적 크래시가 **서로 다른 설치 3개 이상**에서 발생하면 전체 크래시율이 유의하게 오르지 않아도 `caliper-gate`가 배포를 차단합니다.

<a id="docker-compose-권장"></a>

## 직접 호스팅하기

데모용으로 `docker compose up --build`를 실행하기 전에 [포트와 저장 경로 (EN)](docs/self-hosting.md#demo-isolation)를 확인하세요. [배포된 v1.12.1 이미지 (EN)](docs/self-hosting.md#run-a-published-image-with-a-dedicated-volume)는 전용 볼륨으로 실행하세요. 이 이미지는 `--first-app`을 지원하지 않습니다.

[단일 노드 및 클러스터 (EN)](docs/self-hosting.md)

## AI 코딩 에이전트 연동 (Cursor / Claude Code / Codex / Antigravity)

MCP는 감사 기록을 남기는 읽기 전용 도구 24개를 제공합니다. `POST /v1/mcp` 또는 stdio용 `caliper-mcp`로 `caliper_evaluate_gate`를 호출하고 `adapter`를 `native`로 설정하세요. 인증이 필요하면 환경 변수 `CALIPER_API_KEY`로 조회 전용 키를 전달하세요. [연결 방법과 요청 예시 (EN)](docs/mcp.md)

> Android 세 버전의 백그라운드 CPU와 트래픽을 비교해 주세요. 배터리 표본은 충분한가요? 실기기에서 확인할 사항은 무엇인가요?

[MCP 응답 예제 보기](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark&tour=mcp)

## 왜 Caliper APM인가요?

Android와 iOS SDK는 각각 독립적으로 사용할 수 있습니다. Flutter와 RN 어댑터는 네이티브 세션을 공유합니다.

- **화면 끊김**　화면과 기기로 필터링하세요. 같은 시간대에 수집한 메인 스레드 스택, RN의 JS 장기 작업, Flutter의 UI 및 Raster 처리 시간을 확인하세요.
- **대기 시간**　최초 표시 시간(TTID)과 전체 표시 시간(TTFD)을 비교하고 DNS, TCP, TLS, 첫 바이트 수신까지의 시간을 살펴보세요.
- **리소스**　화면별로 CPU와 메모리를 비교하세요. [기존 프로브가 제공한 힙 요약 (EN)](docs/first-event.md#heap-probe)에서 객체가 해제되지 않는 이유를 추적할 수 있습니다.
- **개선 효과**　같은 화면과 프레임 판정 방식을 기준으로 버전을 비교하고 설치 수와 샘플링 정책도 확인하세요.

프레임이 없는 구간은 판정에서 제외합니다. DDSketch(±2%)를 병합해 백분위수를 계산하고 누락된 값은 비워 둡니다.

<a id="sdk-status"></a>

### 검증 범위

[심볼 복원 테스트](server/internal/symbolicator)는 [CI](.github/workflows/ci.yml)에서 실행합니다. 각 앱에서 빌드와 일치하는 심볼로 확인하세요. Dart VM과 Hermes JS의 자동 CPU 샘플링 및 클라이언트의 HPROF 축소는 [v2.0 계획 (EN)](README.md#sdk-status)에 포함되어 있습니다.

<a id="모바일-sdk-핵심-기능-매트릭스-android--ios--flutter--react-native"></a>

<details>
<summary>모바일 SDK 핵심 기능 매트릭스 (Android · iOS · Flutter · React Native)</summary>

| 영역 | Android (Kotlin + NDK) | iOS (Swift + C/Mach) | Flutter (`caliper_flutter`) | React Native (TypeScript) |
|---|---|---|---|---|
| **실행 · 화면 로딩 & 프레임** | 3단계 `cold` 스타트 + `warm`/`hot` 격리, `screen_load`(TTID/TTFD), `FrameMetrics`(`DEADLINE`/`heuristic` 격리), `Looper` 이력, `CaliperWatchdog` | 3단계 `cold` 스타트 + `warm`/`hot` 격리, `screen_load`(TTID/TTFD), `CADisplayLink`(120Hz ProMotion), Mach Watchdog | Pure Flutter & Add-to-App, `flutter_frame_timings`(**UI vs Raster** 분해), `CaliperNavigatorObserver` 자동 TTID | JS Event-Loop `LongTask`, `screen_load`(TTID/TTFD), Native / Flutter / RN 슬라이싱 |
| **디버깅 컨텍스트 & W3C Span (`v1.12`)** | UUIDv4 `session_id`, 200건/32 KiB 브레드크럼, `startSpan()` + 체크포인트, 기본 OFF 마스킹 와이어프레임 PNG & 레이아웃 트리 | UUIDv4 `session_id`, 200건/32 KiB 브레드크럼, `startSpan()` + 체크포인트, 기본 OFF 마스킹 PNG & 레이아웃 트리 | Native `session_id` 공유, 200건 브레드크럼, `startSpan()`, 기본 OFF 마스킹 PNG & 레이아웃 트리 | Native `session_id` 공유, 200건 브레드크럼, `startSpan()` + 체크포인트 |
| **크래시 · ANR · FOOM** | NDK `libcaliper_native.so`(`libc++_shared.so` 무의존, `SIGQUIT` ANR 전달) + `ApplicationExitInfo` | 순수 C Mach 예외 + `sigaltstack` + **9분기 FOOM 상태 머신** + `MetricKit` 파서 | `FlutterError` / `PlatformDispatcher` + 네이티브 NDK/Mach/ANR/FOOM 연동 + **Dart AOT DWARF** 복원 | 미처리 JS/Hermes 에러 + Hermes `SourceMap v3` 자동 심볼 복원 |
| **네트워크 · CPU · 빌드** | `OkHttp` 5단계 워터폴 + W3C `traceparent` + Gradle ASM9/R8 플러그인, `CaliperCpuProfiler` | `CaliperAutoURLSessionDelegate` 투과 프록시, `CaliperIOSCPUProfiler`(Mach PC 샘플링), SwiftUI `.caliperScene()`, Fastlane `.dSYM`/IPA 플러그인 | `dart:io` `CaliperHttpOverrides`(5대 실패 도메인 · W3C `traceparent` · **≈500× 압축**), `CaliperNavigatorObserver`, `--split-debug-info` 일괄 업로드 | `wrapFetchForDenominator`(5대 실패 도메인 분모 · **`42 ns` / 550× 브리지 압축**) |
| **안전 가드 & 공존** | `CaliperExternalProbeBridge`로 Matrix/KOOM 등 기존 프로브 연동, FNV-1a 리스 + 유한 디스크 큐 | `CaliperExternalProbeBridge` 내장, PII 자동 마스킹 링 로그 + 감사 원격 로그 수집 | Native `CaliperClient`의 샘플링 리스 · 디스크 큐 · `traceparent` 완전 공유 | Native `CaliperClient`의 샘플링 리스 · 디스크 큐 · `traceparent` 공유 |

</details>

## 실기기 벤치마크 (Release 빌드 OFF vs ON)

실기기 수치는 `v1.8.1`에서 측정했습니다. iOS 콜드 스타트 18회에서 최근접 순위법(nearest rank)으로 계산한 P95는 최댓값입니다. 210.08 ms에서 227.92 ms로 늘어났습니다. 증가 폭 <strong>+17.84 ms(+8.49%)</strong>가 15 ms와 1.5% 기준을 모두 초과했습니다. Flutter와 새 수집기는 실기기 Release 빌드에서 아직 측정하지 않았습니다.

| 측정 조건 | 측정 결과 |
| --- | --- |
| Android · vivo V2343A (Android 14, AOT) · 콜드 스타트 20회, 빠른 스크롤 15회 | P50 `+6.0 ms` · P95 `-1 ms` · Jank `+0.00%` · PSS `+2.67 MiB` · APK `+28.0 KiB` · SDK로 인한 크래시 `0 / 26` |
| iOS · iPhone 13 Pro Max (120 Hz, `-O`) · 콜드 스타트 18회, 3초씩 스크롤 3회 | P50 `+3.98 ms` · P95 `+17.84 ms` · Jank `+0.00%` · 스크롤 중 `phys_footprint` `+0.34 MiB` · CPU `+0.10%` · Mach-O `+247.5 KiB` · SDK로 인한 크래시 `0 / 20` |
| RN · `sdk-react-native` · API 호출 10만 회, LongTask 1만 건 | 호출당 `42 ns` · 브리지 호출 수 1/550로 감소(550×) |
| Go · HTTP + gzip + WAL · 이벤트 99,996건 재생 | 초당 33,566건(프로세스 내부 약 958,000건) · 버전 비교 0.34–0.90 ms |

[기존 기록 (EN)](README.md#physical-device-measurements-for-v181)에서 Chaos Lab의 E2E 검증 12개 항목은 약 3.8초가 걸렸습니다.

[`v1.8.1` (EN)](benchmarks/REPORT.md) · [Android Emulator (EN)](benchmarks/android-emulator.md) · [Release OFF / ON (EN)](benchmarks/README.md) · [Flutter (EN)](demo-app/flutter-sample/README.md) · [M4b-Bench (EN)](docs/roadmap-v1.12.md)

## 스크린샷

<details>
<summary>콘솔 화면 보기</summary>

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=ko&theme=dark)

<a href="https://caliper-apm.github.io/caliper/?lang=ko&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — 클릭하여 라이브 데모 열기" width="100%" /></a>

| **화면 로딩 성능 (Zero-Lie TTID / TTFD · v1.12)** | **범용 W3C Span 워터폴 & OTLP 내보내기 (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="화면별 TTID / TTFD Zero-Lie 분석" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="범용 W3C Span 워터폴 및 실시간 OTLP Trace 내보내기" width="100%" /> |
| **콜드 스타트 3단계 & 19버킷 지연 분포** | **네트워크 모니터링 (5대 실패 도메인 & 지연 분포)** |
| <img src="docs/assets/console-fluency-dark.png" alt="콜드 스타트 3단계 분해 및 19버킷 히스토그램" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="논리 API 성공률, 5대 실패 도메인 및 지연 분포" width="100%" /> |
| **심층 진단 (CPU 플레임그래프 & 힙 누수 비교)** | **크래시 · ANR 추이 및 이슈 관리 (라이트 모드)** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="온라인 CPU 플레임그래프 및 릴리즈 간 힙 Dominator 비교" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="일별 크래시·ANR 추이 및 이슈 탐색기 (라이트 모드)" width="100%" /> |

</details>

## 시스템 아키텍처

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — 엔드투엔드 시스템 아키텍처" width="100%" />
  </picture>
</p>

SDK는 압축한 이벤트를 `POST /v1/ingest`로 전송합니다. 빌드와 일치하는 R8, Source Map, dSYM, DWARF로 스택을 복원합니다. Go 단일 바이너리는 내장 WAL을 사용합니다. 여러 인스턴스를 운영할 때는 ClickHouse, PostgreSQL, 객체 스토리지를 구성하고 TLS, RBAC, 백업 복구를 확인하세요.

네이티브 SDK는 RN이나 Flutter에 의존하지 않습니다. 기존 프로브는 `CaliperExternalProbeBridge`로 연결할 수 있습니다. 설치별 샘플링, 기기별 24시간 한도, 용량이 제한된 오프라인 큐로 전송량을 관리합니다.

진단에는 가명 처리된 ID를 사용하고 로그와 활동 기록에 민감한 정보가 있는지 확인하세요. 마스킹된 와이어프레임 수집은 기본적으로 꺼져 있습니다. 켜기 전에 접근 권한과 보관 기간을 확인하세요.

[SDK (EN)](docs/sdk-capabilities.md) · [Gradle / CI (EN)](README.md#investigate-your-own-app) · [Architecture (EN)](docs/architecture.md) · [Docs (EN)](README.md#documentation-hub)

## 라이선스

재배포하기 전에 [저장소의 라이선스](LICENSE)와 [1.12.1 배포 패키지의 라이선스 차이](docs/sdk-publishing.md#distribution-record-for-1121)를 확인하세요.
