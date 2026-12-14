<div align="center">

# Caliper APM

**Android・iOS・Flutter・React Native に対応した、セルフホスト型のオープンソースモバイル APM**

起動が遅くなったバージョンを特定し、クラッシュした箇所をソースコードまでたどり、修正版の配信を広げてよいか判断できます。

[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper)](https://github.com/caliper-apm/caliper/releases)
[![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

[English](README.md) · [简体中文](README.zh-CN.md) · **日本語** · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

**[デモを開く](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=overview)** · [ローカルで実行](#quickstart) · [リリース判定](#release-gate) · [SDK 導入](#sdks) · [計測負荷](#benchmarks) · [MCP](docs/mcp.md)

[![Caliper の Android コールドスタートの推移。1.1.0 で起動時間が延び、1.2.0 で短縮した様子](docs/assets/console-overview-ja-dark.png)](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=overview)

_14 日間の模擬トラフィックを使った読み取り専用のデモです。アカウントも実機も不要です。_

[クラッシュと ANR](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=stability) · [起動と描画](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=fluency) · [ネットワークとリソース](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=resources) · [詳細診断](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=diagnostics)

</div>

> **クラッシュを調べてみましょう。** [クラッシュと ANR](https://caliper-apm.github.io/caliper/?lang=ja&theme=dark&tab=stability) で `OutOfMemoryError in FeedImageDecoder.decodeSync` を選び、**Breadcrumbs** を開きます。高解像度画像 18 枚の高速スクロールに続いて、メモリ警告 `RUNNING_CRITICAL` が記録されています。**Session Timeline** で前後のイベントを確認できます。

<a name="quickstart"></a>

## ローカルでデモを実行する

以下の例は、最新のリリースタグ以降の変更を含む `main` ブランチを使用します。Docker Compose で Go サーバー、Web コンソール、サンプル API を起動します。初期データの投入時にシンボルファイルをアップロードし、SDK と同じ収集 API に約 3 万件の模擬イベントを送信します。

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
```

デモはポート `8080` と `8090` を認証なしで公開するため、信頼できるネットワークで実行してください。`caliper-seed` が終了コード `0` で完了したら、[コンソール](http://127.0.0.1:8080/?lang=ja&theme=dark)を開きます。`docker compose down` でデータボリュームを残して停止できます。

<details>
<summary>ソースから実行する場合は Go 1.23 以上、Node.js 22.12 以上、npm が必要です</summary>

クローン後、Compose の手順を省き、リポジトリのルートで次のスクリプトを実行します。URL が表示されたら[コンソール](http://127.0.0.1:8080/?lang=ja&theme=dark)を開きます。停止するには Ctrl+C を押します。

```bash
./scripts/dev-quickstart.sh
```

</details>

<a name="release-gate"></a>

## 起動が遅くなったのに、判定が GATED になるのはなぜですか？

**Android → アプリ概要** で `1.0.0` と `1.1.0` を比較し、**Decision details** を開きます。次に `1.1.0` と `1.2.0` を比較します。ローカルで初回実行したときの結果です。

| Android デモ | `1.0.0` | `1.1.0` | `1.2.0` |
| --- | ---: | ---: | ---: |
| コールドスタート P90 | 993 ms | 1,368 ms | 954 ms |
| コールドスタート回数 | 1,109 | 743 | 645 |
| 起動を報告したインストール数 | 87 | 65 | 39 |
| 全指標のユニークインストール数 | 96 | 69 | 43 |

`1.1.0` の **743 回のコールドスタートを報告したのは 65 件のインストール**です。既定では指標ごとに、両バージョンでそれぞれ 100 件以上の観測と 100 件以上の異なるインストールが必要です。どちらの比較も `GATED` となり、スコアは保留されます。同じ端末で起動を繰り返してもインストール数は増えません。

デモを起動したまま別のターミナルを開き、リポジトリのルートで最初の比較を実行します。

```bash
docker compose exec -T caliper caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

<details>
<summary>ソースから CLI をビルドして同じ判定を実行する</summary>

```bash
(cd server && go build -o bin/caliper-gate ./cmd/caliper-gate)
server/bin/caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

</details>

出力には `verdict=gated score=withheld` と `insufficient_distinct_installs` が含まれ、終了コードは `3` です。既定では 14 の必須指標を確認します。`--format json` を使うと各グループの `distinct_installs.startup` を確認できます。

| 終了コード | 次の手順 |
| --- | --- |
| `0` · `PASS` | 対象バージョンの判定が `pass` であることを確認して配信を進めます。 |
| `2` · `BLOCK` | 性能の悪化や配信を止めたルールを調べます。 |
| `3` · `GATED` | データを追加するか、ビルド、サンプリング方針、指標の定義を確認します。 |
| `1` | 引数、サーバー接続、応答を確認します。 |

CI では [GitHub Action](packages/github-action/release-gate/action.yml) の `allow-gated` を無効のままにしてください。しきい値や重要な画面の設定は[収集と移行ガイド（中国語）](docs/release-safety.md)を参照してください。

<a name="sdks"></a>

## アプリに SDK を導入する

ネイティブ SDK は単独で利用できます。Flutter と React Native はホストアプリとセッションを共有できます。配信するアプリ、プラットフォーム、環境、バージョン、ビルド番号に一致するシンボルをアップロードします。

| 導入ガイド | 最初に確認すること | シンボル |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | メインスレッドの遅い処理を `FrameMetrics` と照合します。 | R8 / NDK |
| [iOS](docs/sdk-ios.md) | `CADisplayLink` の停止と Watchdog のスタックを照合します。 | dSYM |
| [Flutter](docs/sdk-flutter.md) | [サンプルアプリ](demo-app/flutter-sample/README.md)で UI とラスタライズの負荷を切り分けます。 | Dart AOT DWARF |
| [React Native](docs/sdk-react-native.md) | JS の長時間タスクと同じ時間帯のネイティブフレームを確認します。 | Hermes Source Map |

初回描画（TTID）と主要コンテンツの表示完了（TTFD）を個別に記録します。未報告の TTFD は欠損として扱います。リクエストの成否も DNS、TCP、TLS の各処理時間とは別に記録します。

<details>
<summary>セッションと画面の診断例を見る</summary>

| セッションのタイムライン | スパンのウォーターフォール |
| --- | --- |
| ![セッションのタイムライン](docs/assets/console-session-timeline-dark.png) | ![スパンのウォーターフォール](docs/assets/console-span-waterfall-dark.png) |
| 画面の読み込みと TTFD の報告率 | マスク済みのワイヤーフレーム |
| ![画面の読み込みと TTFD の報告率](docs/assets/console-screen-load-dark.png) | ![マスク済みのワイヤーフレーム](docs/assets/console-masked-artifact-dark.png) |

ワイヤーフレームの収集は初期設定で無効です。セッションやレイアウトの照会には権限と監査用の理由が必要です。

</details>

## 運用とツール連携

- **[セルフホスト](docs/self-hosting.md)** · 単一ノードでは組み込みの WAL を利用できます。クラスタは Helm で展開し、ClickHouse、PostgreSQL、オブジェクトストレージを利用できます。ストレージと収集サーバーを先に更新し、続いてコンソール、CLI、SDK を更新します。
- **[アーキテクチャ](docs/architecture.md)** · OTLP でトレースとログを受信し、トレースとメトリクスを出力します。通知先は Slack、Feishu、Discord、HTTP Webhook に対応しています。
- **[MCP](docs/mcp.md)** · HTTP または標準入出力から 24 個の読み取り専用ツールでリリース判定やクラッシュを確認できます。

<a name="benchmarks"></a>

## SDK の負荷はどのくらいですか？

[実機レポート](benchmarks/REPORT.md)の対象は `v1.8.1` です。[Android エミュレータでの比較](benchmarks/android-emulator.md)では、最適化後の SDK を有効にすると 1 コア換算の CPU 使用率が無効時より平均 **0.34 ポイント**増加しました。コールドスタート P95 の増加幅は 2 回とも目標の 15 ms を超えました。**[v1.12 の Android・iOS 実機での Release ビルド検証](docs/roadmap-v1.12.md)は未完了です。**

---

[指標の定義](spec/metrics-contract.md) · [セッション仕様](spec/session-context-contract.md) · [Measure.sh との比較](docs/competitive/measure-sh.md) · [変更履歴](CHANGELOG.md) · [貢献ガイド](CONTRIBUTING.md) · [セキュリティ](SECURITY.md) · [Apache 2.0](LICENSE)
