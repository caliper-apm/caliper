<div align="center">

# Caliper APM

**Native ファースト・Flutter & React Native 一級対応・統計ゼロ虚偽（Zero-Lie）のオープンソース・モバイル APM プラットフォーム**

[![Live Demo](https://img.shields.io/badge/Live%20Demo-Console%202.4-00b42a)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)
[![MCP: 24 Tools](https://img.shields.io/badge/MCP-24%20Audited%20Tools-722ed1)](#ai-コーディングエージェント連携cursor--claude-code--codex--antigravity)

[English](README.md) · [简体中文](README.zh-CN.md) · **日本語** · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

**[🚀 オンラインデモ Console を開く](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark)** · [アーキテクチャ](docs/architecture.md) · [セルフホスト](docs/self-hosting.md) · [Android SDK](docs/sdk-android.md) · [iOS SDK](docs/sdk-ios.md) · [Flutter アダプター](docs/sdk-flutter.md) · [RN アダプター](docs/sdk-react-native.md) · [実測ベンチマーク](benchmarks/REPORT.md) · [vs. Measure.sh](docs/competitive/measure-sh.md) · [更新履歴](CHANGELOG.md)

<br />

<a href="https://caliper-apm.github.io/caliper/?lang=ja&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — クリックしてオンラインデモを開く" width="100%" /></a>

*ゼロ CGO 単一 Go バイナリ（待機 ~15 MiB / 3 万イベント ~69 MiB）で動作する実データ Console 2.4。DDSketch（±2%）P50/P90/P95/P99 推移、リリース切替マーカー、Native / Flutter / React Native 比較（UI vs Raster ジャンク分解対応）、ダーク/ライトテーマ、6 言語 UI を搭載。*

</div>

---

## Console 2.4 スクリーンショット（100% 実データ）

| **画面ロード性能 (Zero-Lie TTID / TTFD · v1.12)** | **汎用 W3C Span ウォーターフォール & OTLP 出力 (v1.12)** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="画面ロード TTID / TTFD Zero-Lie 分析" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="汎用 W3C Span ウォーターフォールと OTLP Trace エクスポート" width="100%" /> |
| **コールド起動 3 段階 & 19 バケット遅延分布** | **ネットワーク監視（5 ドメイン失敗分類 & 遅延分布）** |
| <img src="docs/assets/console-fluency-dark.png" alt="コールド起動 3 段階内訳と 19 バケット分布" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="論理 API 成功率、5 ドメイン失敗内訳、遅延分布" width="100%" /> |
| **詳細診断（CPU フレームグラフ & ヒープリーク差分）** | **クラッシュ・ANR 推移 & イシュー管理（ライトモード）** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="CPU フレームグラフとリリース間ヒープ Dominator 比較" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="日次クラッシュ・ANR 積み上げ推移（ライトモード）" width="100%" /> |

---

## なぜ Caliper APM なのか？

中〜大規模モバイルアプリの多くは、**コア体験（フィード・起動・通信・動画）を Native で実装し、高頻度変更画面やクロスプラットフォーム画面を Flutter / React Native で実装**しています。Caliper APM は以下の 5 つの設計原則で既存ツールの断絶を解消します：

1. **Native ファースト + Flutter & RN 一級アダプター**：`sdk-android`（Kotlin + NDK）および `sdk-ios`（Swift SPM + C/Mach）は **Flutter / React Native 依存ゼロ**。ハイブリッド／クロスプラットフォームアプリでは `sdk-flutter`（`caliper_flutter`）や `sdk-react-native` を同じ Native ライフサイクル・W3C `traceparent`・シンボル化タイムラインに統合します。
2. **Zero-Lie 統計分析エンジン**：純 Go ゼロ依存の **DDSketch（$\alpha = 2\%$）** による可合算 `P50 / P90 / P95 / P99`、**`DDSketchKSTest`** によるバケット内回帰検出、フレーム相関誤検知を防ぐ**ウィンドウクラスタ Z 検定**、**Benjamini-Hochberg FDR** 多重検定補正を内蔵。欠損日ゼロ補完なし・ゼロフレーム／アルゴリズム隔離（`flutter_frame_timings` 含む）・サンプル数ゲート（`n >= 100`）を厳守します。
3. **純 Go ゼロ CGO 6 形式内蔵自動シンボル化**：外部 Symbolicator サービス不要で **R8/ProGuard**、**Source Map v3（JS/Hermes）**、**Mach-O `.dSYM` / Android ELF `.so` DWARF（インライン展開・Swift 5+ & Itanium C++ Demangler）**、**Flutter Dart AOT DWARF（`--split-debug-info`・多 ABI Build-ID・`PC-1`）**、**Breakpad `.sym`** をプロセス内で自動復元します。
4. **CI/CD 統計リリースゲート & 24 ツール監査付き AI MCP Server**：`caliper-gate` CLI / GitHub Action による自動カナリア遮断（`PASS` / `BLOCK` / `GATED` + 同一形式バイナリサイズ比較）と、**サーバー側 LLM キー不要**・RBAC テナント隔離・不変監査ログ対応の **24 ツール**純 Go MCP Server（`POST /v1/mcp` + `caliper-mcp`）を搭載。独立した Cold / Warm / Hot 起動分析や Span 単位の P50–P99 集計（`GET /v1/analytics/spans`）も完備。
5. **1 分で動く単一バイナリ → クラスター水平拡張**：開発機では 1 つの Go バイナリ（Embedded WAL 圧縮対応）で即起動し、本番規模では SDK コード無変更のまま **ClickHouse + PostgreSQL HA + S3/MinIO + Kubernetes Helm** へ拡張できます。

> **[リリース判定](docs/release-safety.md)** · 既定で **14 指標**を確認します。安定性データが比較可能で、同じ新規の致命的クラッシュが **3 件以上の異なるインストール**で発生した場合、全体のクラッシュ率に有意な上昇がなくても `caliper-gate` が配信を止めます。

---

## モバイル SDK 機能一覧（Android · iOS · Flutter · React Native）

| 監視領域 | Android SDK（Kotlin + C++ NDK · **RN/Flutter 依存ゼロ**） | iOS SDK（Swift SPM + `8.4 KiB` C/Mach · **RN/Flutter 依存ゼロ**） | Flutter アダプター（`caliper_flutter` · **三方 Dart 依存ゼロ**） | React Native アダプター（任意 TS） |
|---|---|---|---|---|
| **起動・滑らかさ** | 3 段階 `cold` 起動 + `warm`/`hot` 隔離、`screen_load` (TTID/TTFD)、`FrameMetrics`（`DEADLINE`/`heuristic` 隔離）、`Looper` 遅延履歴、`CaliperWatchdog` | 3 段階 `cold` 起動 + `warm`/`hot` 隔離、`screen_load` (TTID/TTFD)、`CADisplayLink`（120Hz ProMotion）、Mach `thread_suspend` Watchdog | Pure Flutter & Add-to-App、`flutter_frame_timings`（**UI vs Raster** 分解）、`CaliperNavigatorObserver` 自動 TTID | JS Event-Loop `LongTask`、`screen_load` (TTID/TTFD)、Native / Flutter / RN 比較 |
| **デバッグ文脈 & W3C Span (`v1.12`)** | UUIDv4 `session_id`、200 件/32 KiB パンくず、`startSpan()` + チェックポイント、デフォルト OFF マスク済みワイヤーフレーム PNG & レイアウトツリー | UUIDv4 `session_id`、200 件/32 KiB パンくず、`startSpan()` + チェックポイント、デフォルト OFF マスク済み PNG & レイアウトツリー | Native `session_id` 共有、200 件パンくず、`startSpan()`、デフォルト OFF マスク済み PNG & レイアウトツリー | Native `session_id` 共有、200 件パンくず、`startSpan()` + チェックポイント |
| **クラッシュ・ANR・FOOM** | NDK `libcaliper_native.so`（`libc++_shared.so` 不要、`SIGQUIT` ANR 転送）+ `ApplicationExitInfo` | 純 C Mach 例外 + `sigaltstack` + **9 分岐 FOOM 検出** + `MetricKit` 解析 | `FlutterError` / `PlatformDispatcher` + ネイティブ NDK/Mach/ANR/FOOM 完全継承 + **Dart AOT DWARF** 自動復元 | 未処理 JS/Hermes 例外 + Hermes `SourceMap v3` 自動復元 |
| **ネットワーク・CPU・連携** | `OkHttp` 5 段階ウォーターフォール + W3C `traceparent` + Gradle ASM9/R8 プラグイン、`CaliperCpuProfiler` | `CaliperAutoURLSessionDelegate` 透過プロキシ、`CaliperIOSCPUProfiler`（Mach PC 採取）、SwiftUI `.caliperScene()`、Fastlane `.dSYM`/IPA 連携 | `dart:io` `CaliperHttpOverrides`（5 ドメイン失敗分母・W3C `traceparent`・**~500× 圧縮**）、`CaliperNavigatorObserver`、`--split-debug-info` 一括アップロード | `wrapFetchForDenominator`（5 ドメイン失敗分母・**`42 ns` / 550× 過橋圧縮**） |
| **安全ガード & 共存** | 危険なグローバル Hook ゼロ、`CaliperExternalProbeBridge` で Matrix/KOOM 等の外部プローブを統合可能、FNV-1a サンプリング + 有界ディスクキュー | 同左：`CaliperExternalProbeBridge` 完備、PII 自動マスク付きリングログ + 監査付きリモートログ取得 | Native `CaliperClient` のリース・キュー・W3C `traceparent`・オフラインスプールを完全共有 | Native `CaliperClient` のリース・キュー・W3C `traceparent` を共有 |

### 1 行モバイル SDK 導入（詳細：[`sdk-android.md`](docs/sdk-android.md) · [`sdk-ios.md`](docs/sdk-ios.md) · [`sdk-flutter.md`](docs/sdk-flutter.md) · [`sdk-react-native.md`](docs/sdk-react-native.md)）

```kotlin
// Android (Application.onCreate) — Gradle ASM9/R8 プラグイン併用可
CaliperAndroidAgent.install(this, config)
// Activity.onCreate (after setContentView)
window.decorView.post { CaliperAndroidAgent.markFirstContentFrame() }
```

```swift
// iOS (SwiftPM) — SwiftUI .caliperScene() & URLSession 透過プロキシ対応
let client = CaliperIOSAgent.install(config: config)
CaliperIOSAgent.markFirstContentFrame()
```

```dart
// Flutter (Pure Flutter & Add-to-App) — UI vs Raster 計測 & Dart AOT DWARF 対応
await CaliperFlutter.init(CaliperFlutterConfig(endpointUrl: 'https://apm.example.com', appId: 'com.example.app', appVersion: '1.1.0', buildNumber: '110'));
runApp(MaterialApp(navigatorObservers: [CaliperNavigatorObserver()], home: const HomeScreen()));
```

```ts
// React Native — 550× 過橋圧縮 & 5 ドメイン API 分母
globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, { allowlist: [/^https:\/\/api\.example\.com\//] });
caliperRN.setRouteScene('home_feed');
```

---

## システムアーキテクチャ

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — エンドツーエンド システムアーキテクチャ" width="100%" />
  </picture>
</p>

- **データプレーンとコントロールループの分離**：モバイル SDK は gzip 圧縮・W3C `traceparent` 対応のテレメトリ（`POST /v1/ingest`）を送信しつつ、FNV-1a 決定論的サンプリングリース（`GET /v1/policy`）および監査付きリモートログ取得タスクを逆方向に取得します。
- **純 Go ゼロ CGO オールインワンサーバー**：単一静的バイナリ（`CGO_ENABLED=0`）内に Fail-Closed マルチテナント RBAC、Zero-Lie `DDSketch (±2%)` 統計分析、および 6 形式内蔵シンボリケーター（R8・SourceMap v3・Mach-O `.dSYM`/ELF `.so` DWARF・Flutter Dart AOT DWARF・Swift 5+ / C++・Breakpad）を統合。
- **デュアルモードストレージ & オープンエコシステム**：Embedded WAL（~50–100 MiB RAM）から **ClickHouse + PostgreSQL + S3/MinIO** クラスターへ SDK 無変更で拡張でき、Console 2.4・`caliper-gate`・MCP Server（`2025-06-18`）・Webhook・OTLP Push を一貫提供します。

---

## クイックスタート（1 分以内）

### Docker Compose（推奨）
```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
# http://localhost:8080 を開くと v1.0.0 -> v1.1.0（劣化）-> v1.2.0（改善）の 14 日間実データが表示されます
```

### ローカル ゼロ Docker 起動（Go 1.23+ & Node 22+）
```bash
./scripts/dev-quickstart.sh
```

### AI コーディングエージェント連携（Cursor / Claude Code / Codex / Antigravity）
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

## 実機ベンチマーク（Release ビルド OFF vs ON）

詳細な検証手順と生データ：[`benchmarks/REPORT.md`](benchmarks/REPORT.md) 実機の数値は `v1.8.1` で測定しました。[Android エミュレータでの比較](benchmarks/android-emulator.md)も参照できます。

| プラットフォーム / コンポーネント | 検証条件（Release OFF vs ON） | 実測結果 |
|---|---|---|
| **Android 実機（`vivo V2343A`, API 34, AOT）** | コールド起動 20 回 + スクロール 15 回 + PSS + APK | コールド起動 **`+6.0 ms` P50** · ジャンク **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · 自クラッシュ **`0`** |
| **iOS 実機（`iPhone 13 Pro Max`, `-O`）** | コールド起動 18 回 + ProMotion 計測 + `phys_footprint` | コールド起動 **`+3.98 ms` P50** · ジャンク **`+0.00%`** · メモリ **`+0.34 MiB`** · CPU **`+0.10%`** · バイナリ **`+247.5 KiB`** |
| **Go サーバー（単一バイナリ + WAL）** | 30,002 イベント Gzip 回放 + 統計比較 | **40,489 events/s** · 比較応答 **1.55–2.47 ms** · RSS **15.2 → 69.0 MiB** |
| **RN アダプター（`sdk-react-native`）** | 10 万回 API + 1 万回 LongTask | **42 ns / API** · **ブリッジ通信 550× 削減** |

---

## ライセンス

[Apache License 2.0](LICENSE) の下でオープンソース公開されています。
