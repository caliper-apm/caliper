<div align="center">

# Caliper APM

**Android、iOS、React Native、Flutter の性能を分析し、ユーザー体験の改善効果を測定できる、セルフホスト型のオープンソース APM です。**

**[スクロールのカクつきを調べる](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll)** · [SDK の初回送信 (EN)](docs/first-event.md) · [セルフホストする (EN)](docs/self-hosting.md)

[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)
[![MCP: 24 Tools](https://img.shields.io/badge/MCP-24%20Audited%20Tools-722ed1)](#ai-コーディングエージェント連携cursor--claude-code--codex--antigravity)

[English](README.md) · [简体中文](README.zh-CN.md) · **日本語** · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

## ホーム画面のスクロールが重くなったのはなぜ？

14 日分のシミュレーションデータで、同じ操作を 3 つのバージョンで比較できます。Android の `home_feed` を`android_frame_metrics_deadline`で比べると、カクついたフレームの割合は問題のある 1.1.0 の **3.73%** から修正後の 1.2.0 では **1.55%** に下がりました。採取したスタックの `FeedImageDecoder.kt:92` を手がかりに、リストの描画時にメインスレッドで画像をデコードしていないか確認します。

デモは `/v1/ingest` 経由のイベントを集計した読み取り専用のスナップショットです。 デモ用の各バージョンは SDK の配布バージョンとは別です。

[読み取り専用のデモ](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll) · [iOS](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll&platform=ios) · [自分のアプリを調べる](#local-demo)

## SDK の導入

| SDK (EN) | 1.12.1 · 導入と確認 |
| --- | --- |
| [Android](docs/sdk-android.md) | [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) · API 26+ · デバッグ版で起動件数を確認 |
| [iOS](docs/sdk-ios.md) | SwiftPM · iOS 15+ · ホストで初回描画を報告 |
| [Flutter](docs/sdk-flutter.md) | [pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1) · ネイティブ依存関係を設定 |
| [React Native](docs/sdk-react-native.md) | [リリース添付ファイル (EN)](docs/sdk-react-native.md#2-typescript-setup) · npm 公開待ち · ブリッジを登録して再ビルド |

- **Android** · `implementation("io.github.caliper-apm:caliper-android:1.12.1")`
- **iOS** · `https://github.com/caliper-apm/caliper.git` · `exact: "1.12.1"` · `CaliperSDK`
- **Flutter** · `flutter pub add caliper_flutter:1.12.1`

> **iOS での注意点**　1.12.1 では、React Native (RN) が Objective-C の `init` でブリッジを生成するとアプリが異常終了することがあります。Flutter の SwiftPM 定義には `FlutterFramework` がありません。CocoaPods を使う場合は `CaliperSDK` をローカルにも用意してください。[両アダプターの修正候補 1.12.2 (EN)](docs/adapter-candidate-1.12.2.md) は未公開です。

Android の RN では `resolveNativeBridge(ReactNative)` を使い、JS からの `rn_smoke` を確認します。Flutter では `--adapter flutter` で起動イベントを確認します。[配布ファイルの注意事項 (EN)](docs/sdk-publishing.md#distribution-record-for-1121)

1.12.1 は温度状態のスナップショットに対応しています。動画の先読みを調べる `beginAction`、`CaliperDownload` と新しい電力計測はソース版でのみ試せます。SDK とサーバーは同じコミットからビルドしてください。操作の計測には `custom_scene` を有効にしてアプリ側でラベルを付け、電力計測には `power_window` を有効にします。

[Video (EN)](docs/impact.md#english) · [Power (EN)](docs/power.md#english) · [SDK (EN)](docs/sdk-capabilities.md)

<a id="local-demo"></a>

## クイックスタート

Git · Bash · curl · Go 1.23+ · Node.js 22.13+ · npm · Python 3.9+

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

### SDK の初回送信

1. リポジトリのルートで `./scripts/first-event.sh` を起動したままにします。ローカルのコレクターは空の状態で起動します。
2. 設定画面（[Android](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=ja) · [iOS](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=ja)）で `dev.caliper.first`、環境 `dev`、サンプリング率 `100%` を確認します。
3. 別のターミナルで同じディレクトリを開き、[Android エミュレーター (EN)](docs/first-event.md#android) なら `./scripts/try-android.sh`、[iOS シミュレーター (EN)](docs/first-event.md#ios) なら `./scripts/try-ios.sh` を実行します。

「イベント受信済み」と表示されたら「起動サンプルを表示」を選び、起動件数が増えたことを確認します。1 件では P90 は空欄です。[結果やつまずいた点を共有する](https://github.com/caliper-apm/caliper/discussions/1)際は、認証情報やログを載せないでください。

サンプル · [Android](examples/first-event/android) · [iOS](examples/first-event/ios) · [Swift](examples/first-event/swift) · [macOS (EN)](docs/first-event.md#swift-sender)

<a id="ローカル-ゼロ-docker-起動go-123--node-22"></a>

### 模擬データで検証

先ほどのコレクターを `Ctrl+C` で停止し、次のコマンドで新しい一時ディレクトリにデモデータを読み込みます。

```bash
CALIPER_DATA_DIR="$(mktemp -d)" CALIPER_CLEAN_DATA=0 ./scripts/dev-quickstart.sh
```

[ローカルのコンソール](http://127.0.0.1:8080/?lang=ja)で[画像キャッシュ](http://127.0.0.1:8080/?lang=ja&tour=memory)を調べられます。

Android のネイティブ版を 1.0.0 と比較すると、複数の指標に基づくリリース判定は 1.1.0 が **BLOCK**、1.2.0 が **PASS** です。

別のターミナルでリポジトリのルートから実行します。

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

終了コードは `BLOCK` が 2、`--candidate 1.2.0` に変更すると `PASS` で 0 です。修正版で `--adapter native` を外すと異なるフレーム判定方式が混在し、`GATED`（3）になります。

> **[リリース判定 (中文)](docs/release-safety.md)** · 既定で **14 指標**を確認します。安定性データが比較可能で、同じ新規の致命的クラッシュが **3 件以上の異なるインストール**で発生した場合、全体のクラッシュ率に有意な上昇がなくても `caliper-gate` が配信を止めます。

<a id="docker-compose推奨"></a>

### セルフホスト

デモ用に `docker compose up --build` を使う場合は、先に[ポートと保存先 (EN)](docs/self-hosting.md#demo-isolation)を確認します。[公開イメージ v1.12.1 (EN)](docs/self-hosting.md#run-a-published-image-with-a-dedicated-volume) は専用ボリュームで起動します。このイメージでは `--first-app` は使えません。

[単一ノードとクラスター (EN)](docs/self-hosting.md)

## なぜ Caliper APM なのか？

Android と iOS の SDK はそれぞれ単独で使えます。Flutter と RN のアダプターはネイティブと同じセッションを使います。

- **カクつき**　画面と端末を絞り、同じ時間帯のスタック、RN の JS ロングタスク、Flutter の UI と Raster の処理時間を確認します。
- **待ち時間**　初回表示（TTID）と完全表示（TTFD）を比較し、DNS、TCP、TLS、最初のバイトの受信までを追います。
- **リソース**　CPU とメモリを画面ごとに比較します。[既存のプローブで得たヒープの要約 (EN)](docs/first-event.md#heap-probe)から、オブジェクトを保持する参照をたどれます。
- **修正の確認**　同じ画面、同じ判定方式で比較し、インストール数とサンプリング条件を確認します。

フレーム数が 0 の区間は判定から除きます。DDSketch（±2%）を結合してパーセンタイルを求め、欠損値は空欄にします。

<a id="sdk-status"></a>

### 動作確認の範囲

[シンボル化のテスト](server/internal/symbolicator)は [CI](.github/workflows/ci.yml) で実行しています。各アプリではビルドに対応するシンボルで確認してください。Dart VM と Hermes JS の自動 CPU サンプリング、端末側の HPROF 縮小は [v2.0 の計画 (EN)](README.md#sdk-status)です。

<a id="モバイル-sdk-機能一覧android--ios--flutter--react-native"></a>

<details>
<summary>モバイル SDK 機能一覧（Android · iOS · Flutter · React Native）</summary>

| 監視領域 | Android (Kotlin + NDK) | iOS (Swift + C/Mach) | Flutter (`caliper_flutter`) | React Native (TypeScript) |
|---|---|---|---|---|
| **起動・滑らかさ** | 3 段階 `cold` 起動 + `warm`/`hot` 隔離、`screen_load` (TTID/TTFD)、`FrameMetrics`（`DEADLINE`/`heuristic` 隔離）、`Looper` 遅延履歴、`CaliperWatchdog` | 3 段階 `cold` 起動 + `warm`/`hot` 隔離、`screen_load` (TTID/TTFD)、`CADisplayLink`（120Hz ProMotion）、Mach `thread_suspend` Watchdog | Pure Flutter & Add-to-App、`flutter_frame_timings`（**UI vs Raster** 分解）、`CaliperNavigatorObserver` 自動 TTID | JS Event-Loop `LongTask`、`screen_load` (TTID/TTFD)、Native / Flutter / RN 比較 |
| **デバッグ文脈 & W3C Span (`v1.12`)** | UUIDv4 `session_id`、200 件/32 KiB パンくず、`startSpan()` + チェックポイント、デフォルト OFF マスク済みワイヤーフレーム PNG & レイアウトツリー | UUIDv4 `session_id`、200 件/32 KiB パンくず、`startSpan()` + チェックポイント、デフォルト OFF マスク済み PNG & レイアウトツリー | Native `session_id` 共有、200 件パンくず、`startSpan()`、デフォルト OFF マスク済み PNG & レイアウトツリー | Native `session_id` 共有、200 件パンくず、`startSpan()` + チェックポイント |
| **クラッシュ・ANR・FOOM** | NDK `libcaliper_native.so`（`libc++_shared.so` 不要、`SIGQUIT` ANR 転送）+ `ApplicationExitInfo` | 純 C Mach 例外 + `sigaltstack` + **9 分岐 FOOM 検出** + `MetricKit` 解析 | `FlutterError` / `PlatformDispatcher` + ネイティブ NDK/Mach/ANR/FOOM + **Dart AOT DWARF** 自動復元 | 未処理 JS/Hermes 例外 + Hermes `SourceMap v3` 自動復元 |
| **ネットワーク・CPU・連携** | `OkHttp` 5 段階ウォーターフォール + W3C `traceparent` + Gradle ASM9/R8 プラグイン、`CaliperCpuProfiler` | `CaliperAutoURLSessionDelegate` 透過プロキシ、`CaliperIOSCPUProfiler`（Mach PC 採取）、SwiftUI `.caliperScene()`、Fastlane `.dSYM`/IPA 連携 | `dart:io` `CaliperHttpOverrides`（5 ドメイン失敗分母・W3C `traceparent`・**≈500× 圧縮**）、`CaliperNavigatorObserver`、`--split-debug-info` 一括アップロード | `wrapFetchForDenominator`（5 ドメイン失敗分母・**`42 ns` / 550× 過橋圧縮**） |
| **安全ガード & 共存** | `CaliperExternalProbeBridge` で Matrix/KOOM 等の外部プローブを統合可能、FNV-1a サンプリング + 有界ディスクキュー | `CaliperExternalProbeBridge` 完備、PII 自動マスク付きリングログ + 監査付きリモートログ取得 | Native `CaliperClient` のリース・キュー・W3C `traceparent`・オフラインスプールを完全共有 | Native `CaliperClient` のリース・キュー・W3C `traceparent` を共有 |

</details>

## 実機ベンチマーク（Release ビルド OFF vs ON）

実機の数値は `v1.8.1` の記録です。iOS のコールド起動は 18 回で、nearest-rank 法による P95 は最大値です。210.08 ms から 227.92 ms に増加し、**+17.84 ms（+8.49%）** は 15 ms と 1.5% の両方の目標を超えました。Flutter と新しいコレクターの実機 Release 測定は未実施です。

| 測定条件 | 測定結果 |
| --- | --- |
| Android · vivo V2343A（Android 14、AOT） · コールド起動 20 回、フリック 15 回 | P50 `+6.0 ms` · P95 `-1 ms` · Jank `+0.00%` · PSS `+2.67 MiB` · APK `+28.0 KiB` · SDK 起因のクラッシュ `0 / 26` |
| iOS · iPhone 13 Pro Max（120 Hz、`-O`） · コールド起動 18 回、スクロール 3 秒 × 3 回 | P50 `+3.98 ms` · P95 `+17.84 ms` · Jank `+0.00%` · スクロール時の `phys_footprint` `+0.34 MiB` · CPU `+0.10%` · Mach-O `+247.5 KiB` · SDK 起因のクラッシュ `0 / 20` |
| RN · `sdk-react-native` · API 呼び出し 10 万回、LongTask 1 万件 | `42 ns` / 回 · ブリッジ呼び出しを 1/550 に削減（550×） |
| Go · HTTP + gzip + WAL · 99,996 イベントを再生 | 33,566 件/秒（プロセス内では約 958,000 件/秒）· バージョン比較 0.34–0.90 ms |

プロジェクトの[過去の記録 (EN)](README.md#physical-device-measurements-for-v181)では Chaos Lab の E2E 検証 12 項目に約 3.8 秒かかりました。

[`v1.8.1` (EN)](benchmarks/REPORT.md) · [Android Emulator (EN)](benchmarks/android-emulator.md) · [Release OFF / ON (EN)](benchmarks/README.md) · [Flutter (EN)](demo-app/flutter-sample/README.md) · [M4b-Bench (EN)](docs/roadmap-v1.12.md)

## AI コーディングエージェント連携（Cursor / Claude Code / Codex / Antigravity）

MCP では監査対象の読み取り専用ツールを 24 個使えます。`POST /v1/mcp` または stdio の `caliper-mcp` で `caliper_evaluate_gate` を呼び出し、`adapter` に `native` を指定します。認証が必要な場合は閲覧用のキーを環境変数 `CALIPER_API_KEY` で渡します。[接続方法とリクエスト例 (EN)](docs/mcp.md)

## スクリーンショット

<details>
<summary>ほかの調査例と画面</summary>

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark)

[メモリの保持元](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=memory) · [CPU の負荷](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=cpu) · [業務エラー](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=business) · [バックグラウンドの消費電力](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=power) · [MCP で調査](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=mcp)

[ホームはいつ使える？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=load) · [スクロールが引っかかるのはなぜ？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll) · [更新のどこで時間がかかる？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=refresh)

[クラッシュの時系列](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=crash) · [Flutter のフレーム](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=flutter) · [リリース判定](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=release) · [動画の先読み (EN)](README.md#can-better-prefetching-improve-playback-and-reduce-traffic)

<a href="https://caliper-apm.github.io/caliper/?lang=ja&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — クリックしてオンラインデモを開く" width="100%" /></a>

| **画面ロード性能 (Zero-Lie TTID / TTFD · v1.12)** | **汎用 W3C Span ウォーターフォール & OTLP 出力 (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="画面ロード TTID / TTFD Zero-Lie 分析" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="汎用 W3C Span ウォーターフォールと OTLP Trace エクスポート" width="100%" /> |
| **コールド起動 3 段階 & 19 バケット遅延分布** | **ネットワーク監視（5 ドメイン失敗分類 & 遅延分布）** |
| <img src="docs/assets/console-fluency-dark.png" alt="コールド起動 3 段階内訳と 19 バケット分布" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="論理 API 成功率、5 ドメイン失敗内訳、遅延分布" width="100%" /> |
| **詳細診断（CPU フレームグラフ & ヒープリーク差分）** | **クラッシュ・ANR 推移 & イシュー管理（ライトモード）** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="CPU フレームグラフとリリース間ヒープ Dominator 比較" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="日次クラッシュ・ANR 積み上げ推移（ライトモード）" width="100%" /> |

</details>

## システムアーキテクチャ

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — エンドツーエンド システムアーキテクチャ" width="100%" />
  </picture>
</p>

SDK は圧縮したイベントを `POST /v1/ingest` で送信します。ビルドに対応する R8、Source Map、dSYM、DWARF でスタックを復元します。Go の単一バイナリは組み込み WAL を使います。複数台で運用する場合は ClickHouse、PostgreSQL、オブジェクトストレージを用意し、TLS、RBAC、バックアップからの復元を確認します。

ネイティブ SDK に RN や Flutter は不要です。既存のプローブは `CaliperExternalProbeBridge` で接続できます。インストール単位のサンプリング、端末ごとの 24 時間の上限、容量制限付きのオフラインキューで送信量を抑えます。

診断には仮名化した ID を使い、ログや操作履歴に機密情報が含まれていないか確認してください。マスク済みワイヤーフレームの収集は初期設定で無効です。有効にする前に閲覧権限と保存期間を検証します。

[SDK (EN)](docs/sdk-capabilities.md) · [Gradle / CI (EN)](README.md#investigate-your-own-app) · [Architecture (EN)](docs/architecture.md) · [Docs (EN)](README.md#documentation-hub)

## ライセンス

再配布の前に、[リポジトリのライセンス](LICENSE)と [1.12.1 の配布物に含まれるライセンスの相違点](docs/sdk-publishing.md#distribution-record-for-1121)をご確認ください。
