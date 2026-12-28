<div align="center">

# Caliper APM

**実際のユーザー体験に着目したモバイルアプリの性能監視・診断プラットフォーム**

アプリの安定性、応答速度、リソース使用量、主要な操作の成功率を継続的に監視します。<br>
スタックやフレームグラフ、セッションの時系列から原因を探り、バージョン間で改善効果を確かめられます。

オープンソースでセルフホスト可能。Android、iOS、React Native、Flutter に対応。

**[オンラインデモ](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark)** · [SDK の導入](#sdk-の導入) · [最初のイベントを送る (EN)](docs/first-event.md) · [セルフホスト (EN)](docs/self-hosting.md)

[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)

[English](README.md) · [简体中文](README.zh-CN.md) · **日本語** · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

**「アップデートしてから、ホーム画面のスクロールが時々引っかかる」** ユーザーの端末が手元になく、テスト端末でも再現しない場合、どこから調べますか？

まず、バージョン、画面、機種ごとにフレームの遅延を比較します。以下の Android のシミュレーション例では、ホーム画面で遅延したフレームの割合が **1.71%** から **3.73%** に上昇しました。

[![リストの行を表示する際の同期画像デコードを示すスタックと、1.71% から 3.73% に上昇し、修正後に 1.55% に下がった遅延フレームの割合](docs/assets/investigations/scroll-ja.png)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll)

遅延時に採取したメインスレッドのスタックを見ると、`onBindViewHolder` が `decodeSync` を呼び出しています。`FeedImageDecoder.kt:92` で、行の表示時に画像を同期的にデコードしていないか確認します。修正版では遅延フレームの割合が **1.55%** に下がりました。

**[Android のスタックを見る](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll)** · [iOS のスタックを見る](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll&platform=ios) · [CPU サンプルと照合する](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=cpu)

## Caliper で何を調べられる？

気になる症状を選ぶと、該当する画面が開きます。読み取り専用デモには 14 日分のシミュレーションデータを使用しています。表の所要時間は Android 版 `1.1.0` の値です。

| 調べたい症状 | 確認できること |
| --- | --- |
| [更新後にスクロールがカクつく？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll) | バージョン別の遅延フレーム率と、遅延時に採取したメインスレッドのスタックを確認します。 |
| [画面が出ても、まだ中身が見えない？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=load) | 初回表示（P90 で 503 ms）と完全表示（P90 で 1,213 ms）を比べ、完全表示の報告率を確認します。 |
| [通信は速いのに更新が遅い？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=refresh) | 通信の P90 は 94 ms、JSON 解析の P90 は 265 ms です。画像の先読みやリスト更新の時間も確認できます。 |
| [HTTP 200 でも操作が失敗する？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=business) | 再試行後の結果を HTTP、解析、アプリが報告した業務処理のエラーに分けます。 |
| [画像キャッシュが増え続ける？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=memory) | ヒーププローブが記録した参照をたどり、各バージョンのメモリ保持量を比較します。 |
| [スクロール中に CPU 使用率が上がる？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=cpu) | プロセスの CPU 使用率とネイティブのフレームグラフで、負荷が集中する処理を探します。 |
| [クラッシュ直前に何が起きた？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=crash) | 復元したスタックとセッションに記録されたイベントを照合します。 |
| [バックグラウンドで電池が減る？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=power) | CPU、通信量、位置情報、WakeLock、発熱を確認します。**ソース版のみ** |
| [先読みした動画は使われた？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=waste&version=1.1.0&scene=home_feed) | 時間内に再生できた割合と未使用のダウンロード量を比べます。**ソース版のみ** |
| [修正版の配信を広げてよい？](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=release) | 基準版と候補版のサンプル数、リリース判定の根拠を確認します。 |

[Flutter のフレーム分析](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=flutter) · [MCP で調査](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=mcp) · [4 種類の SDK を比較 (EN)](docs/sdk-capabilities.md)

## 3 つのバージョンで修正の効果を確かめる

Android デモアプリのシミュレーションデータで、基準版 `1.0.0`、問題のある `1.1.0`、修正版 `1.2.0` を比較します。[自分のアプリを調べる](#local-demo)

<a id="ホーム画面のスクロールが重くなったのはなぜ"></a>

### なぜ画像のデコードから調べるのか？

遅延時のメインスレッドのスタックは `FeedImageDecoder.kt:92` を指しています。[問題が起きたバージョンの CPU サンプル](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=cpu)でも、ネイティブのサンプル 100 件中 58 件に画像デコード関数が現れました。スクロール中にこの処理がメインスレッドをブロックしていないか確認します。

[各バージョンを比較](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=scroll)するときは、画面を `home_feed`、計測方法を `android_frame_metrics_deadline` にそろえます。遅延したフレームの割合は `1.1.0` の **3.73%** から `1.2.0` の **1.55%** に下がりました。

### 画像キャッシュが 112 MiB に増えたのはなぜ？

インスタンス数が 145 から 420 に増え、メモリ保持量は **44 → 112 → 44 MiB** と推移しました。リークと判断する前に、[ヒーププローブ (EN)](docs/first-event.md#heap-probe) が記録した参照をたどり、`FeedImagePipeline` がキャッシュを破棄する条件を確認します。

[![画像キャッシュへの参照と各バージョンのメモリ保持量](docs/assets/investigations/memory-ja.png)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=memory)

### 先読みを見直すと再生開始と通信量はどう変わる？

**ソース版のみ** · `open_media` ではタップから 1.5 秒以内に最初のフレームが表示されたかを測ります。問題のあるバージョンでは `next_clip` の先読みのうち **109.84 MiB** が未使用でした。

- [時間内に再生を開始した割合 (EN)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=impact&version=1.1.0&scene=home_feed) · 95.5% → **33.0%** → 98.7%
- [無駄になった通信の割合 (EN)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=waste&version=1.1.0&scene=home_feed) · 8.5% → **44.9%** → 8.1%

[![英語画面。計測した 298.43 MiB のうち 134.12 MiB が無駄になった例](docs/assets/investigations/waste-en.png)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=waste&version=1.1.0&scene=home_feed)

<details>
<summary>集計方法と iOS の例を確認する</summary>

問題のあるバージョンで 193 回の再生を試みました。所要時間と結果が記録された 188 回のうち、62 回が時間内に再生を開始しました。結果のない 5 回は別に扱います。無駄になった通信の割合は、計測したレスポンスボディの総バイト数を分母にしています。観測した差だけで因果関係は判断できません。

[iOS の操作結果 (EN)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&platform=ios&tab=impact&version=1.1.0&scene=home_feed) · [iOS の通信量 (EN)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [計測の設定 (EN)](docs/impact.md#english)

</details>

<details>
<summary>CPU、業務エラー、電力、画面表示、更新の測定値を確認する</summary>

| 指標 | Android のシミュレーション結果 |
| --- | --- |
| [ホーム画面の平均 CPU 使用率](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=cpu) | **16.95% → 24.83% → 15.66%**。問題のあるバージョンでは、ネイティブの 100 サンプル中 58 件に画像デコード処理が現れました。 |
| [業務エラー](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=business) | **26 → 64 → 13 件**。問題のあるバージョンの論理リクエスト 34,434 件には、別に 53 件の解析エラーがありました。HTTP 200 での業務エラーはアプリ側で記録します。 |
| [バックグラウンドの CPU 使用率](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=power) | **0.82% → 8.32% → 0.82%**。バッテリー消費は端末全体の値で、特定のアプリだけに起因するとは限りません。 |
| [完全表示の P90](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=load) | 修正前後で **1,213 → 751 ms**。修正前の初回表示は P90 で 503 ms、読み込みに成功した 300 件中 298 件で完全表示の報告がありました。 |
| [更新時間の P90](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=refresh) | 修正前後で **614 → 351 ms**。修正前の通信は P90 で 94 ms、JSON 解析は 265 ms でした。 |

[電力と発熱の画面 (EN)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=power) · [計測範囲と再現手順 (EN)](docs/power.md#mcp)

</details>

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

## セルフホスト

デモ用に `docker compose up --build` を使う場合は、先に[ポートと保存先 (EN)](docs/self-hosting.md#demo-isolation)を確認します。[公開イメージ v1.12.1 (EN)](docs/self-hosting.md#run-a-published-image-with-a-dedicated-volume) は専用ボリュームで起動します。このイメージでは `--first-app` は使えません。

[単一ノードとクラスター (EN)](docs/self-hosting.md)

## AI コーディングエージェント連携（Cursor / Claude Code / Codex / Antigravity）

MCP では監査対象の読み取り専用ツールを 24 個使えます。`POST /v1/mcp` または stdio の `caliper-mcp` で `caliper_evaluate_gate` を呼び出し、`adapter` に `native` を指定します。認証が必要な場合は閲覧用のキーを環境変数 `CALIPER_API_KEY` で渡します。[接続方法とリクエスト例 (EN)](docs/mcp.md)

> Android の 3 つのバージョンでバックグラウンドの CPU 使用率と通信量を比較してください。バッテリーのサンプル数は十分ですか？実機で確認すべき点は何ですか？

[MCP の応答例を見る](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tour=mcp)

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

## スクリーンショット

<details>
<summary>コンソールの画面を表示</summary>

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark)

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
