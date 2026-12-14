<div align="center">

# Caliper APM

**单二进制（~100 MiB 内存）开源自托管移动端 APM：全栈覆盖 Android / iOS / Flutter / React Native。**

*纯 Go 内置 6 格式符号化 · 统计学零谎言（Zero-Lie）CI 发版门禁 · 双端真机实测超低开销 · 24 工具强审计 MCP（服务端零 LLM Key）。*

[![在线体验](https://img.shields.io/badge/%E5%9C%A8%E7%BA%BF%E4%BD%93%E9%AA%8C-Console%202.4%20%E6%BC%94%E7%A4%BA%E5%90%8E%E5%8F%B0-00b42a)](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Go: Zero-CGO](https://img.shields.io/badge/Go-1.23%2B%20Zero--CGO-00ADD8.svg)](server/go.mod)
[![MCP: 24 工具](https://img.shields.io/badge/MCP-24%20%E4%B8%AA%E5%BC%BA%E5%AE%A1%E8%AE%A1%E5%B7%A5%E5%85%B7-722ed1)](#ai-原生排障24-个强审计-mcp-工具)

[English](README.md) · **简体中文** · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

**[🚀 在线体验 Web 后台（3 万条真实回放数据）](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark)** · [1 分钟跑通](#1-分钟本地极速体验) · [真机实测](benchmarks/REPORT.md) · [SDK 矩阵](#移动端核心能力全景) · [24 工具 MCP](#ai-原生排障24-个强审计-mcp-工具) · [系统架构](docs/architecture.md) · [对比 Measure.sh](docs/competitive/measure-sh.md) · [更新日志](CHANGELOG.md)

<br />

<a href="https://caliper-apm.github.io/caliper/?lang=zh&theme=dark"><img src="docs/assets/console-overview-dark.png" alt="Caliper APM Console 2.4 — 点击直接进入在线演示 Web 后台" width="100%" /></a>

*点击上方预览图（或 **[直接打开在线交互演示后台](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark)**），无需部署即可在浏览器里实操 30,000+ 条真实回放数据——覆盖 DDSketch（±2%）P50/P90/P95/P99、独立冷/温/热启动、强审计会话时间线、页面加载 TTID/TTFD、Span 聚合耗时与 W3C 瀑布图、零 PII 打码崩溃线框图、Native / Flutter / RN 切面、在线 CPU 火焰图、暗黑/亮色主题与 6 国语言。*

</div>

---

## 核心差异速览

| 维度 | 传统自托管 / 商业 APM | **Caliper APM（Apache-2.0）** |
|---|---|---|
| **自托管资源门槛** | 动辄 15–20+ 容器、16–32 GB 内存、外置符号化 sidecar 与消息队列 | **1 个零 CGO Go 二进制（`~50–100 MiB` 内存，`< 60 s` 启动）**内置 6 格式符号化；支持平滑扩容至 ClickHouse + PG 16 + S3/MinIO + Helm |
| **统计学与发版门禁** | 日均 P90 直接求平均、零帧窗口算 0% 卡顿、人工盯大盘 | **Zero-Lie 纯 Go `DDSketch (±2%)`**、`DDSketchKSTest`、窗口聚类 Z 检验、**BH-FDR**、样本门禁与 CI **`caliper-gate`** PR Action |
| **端侧真机实测开销\*** | 重度跨端封装、易崩私有 API Hook，或有端无后端的诊断库 | Android `vivo V2343A`：**`+6.0 ms`** P50、**`+28 KiB`** APK · iOS `iPhone 13 Pro Max`：**`+3.98 ms`** P50、**`+0.34 MiB`** 内存 · **`0`** 自崩溃 |
| **AI 原生排障（MCP）** | 服务端需托管第三方 LLM Key，存在数据出境与越权风险 | **24 个只读 MCP 工具**（`POST /v1/mcp` + `caliper-mcp` stdio），多租户 RBAC + Fail-Closed 审计且**服务端零 LLM Key**，即插即用 Cursor / Claude Code / Codex / Antigravity |

> \* 真机基准数据基于 `v1.8.1` Release 包实测（[`benchmarks/REPORT.md`](benchmarks/REPORT.md)）；`caliper_flutter` 及 `v1.12` 新采集器的物理真机复测（`M4b-Bench`）持续透明追踪于 [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md)。

---

## 1 分钟本地极速体验

一键拉起完整服务端 + Console 2.4，自动回放 14 天模拟灰度数据（`v1.0.0 → v1.1.0 回归劣化 → v1.2.0 修复验证`）：

```bash
# 方式一：Docker Compose（推荐）
git clone https://github.com/caliper-apm/caliper.git && cd caliper
docker compose up --build

# 方式二：零 Docker 本地启动（需 Go 1.23+ & Node 22+）
./scripts/dev-quickstart.sh

# 可选：同步注入 Flutter UI/Raster 流畅度与 Dart AOT 演练数据
# seed-replay --target http://127.0.0.1:8080 --include-flutter
# 打开 http://localhost:8080 即可体验完整大盘
```

**~3.8 秒** 跑通全链路 12 项 Chaos Lab 实测断言：

```bash
./demo-app/chaos-lab/run-chaos-e2e.sh
```

> 自动校验：4 引擎符号还原（R8 + Hermes SourceMap v3 + iOS dSYM + Flutter Dart AOT DWARF `PC-1`）、Flutter UI vs Raster 卡顿拆分、502 故障注入与真实飞书/Slack Webhook、强审计会话时间线 + 崩溃面包屑、独立冷/温/热启动分析、Zero-Lie `screen_load` TTID/TTFD 门禁、按 Span 聚合耗时 + W3C Span 瀑布 + OTLP Trace `events` 导出、默认关闭按需打码 PNG/JSON 与 CSP `sandbox` 审计预览，以及 24 工具 RBAC MCP Server 越权拦截。

---

## 为什么客户端团队需要 Caliper APM？

中大型移动 App 普遍采用 **Native 承载核心高体验链路（首页 Feed、冷启动、底层网络、音视频）+ Flutter / React Native 承载高频迭代或跨端页面** 的混合架构。传统方案往往卡在三个痛点上：

- **纯端侧诊断库（Matrix / KOOM / xCrash）缺后端闭环**：只能本地产数据，缺少自动符号化、跨版本统计学对比、告警与 CI 发版阻断门禁；
- **重型通用可观测平台“不懂移动端”**：自托管动辄 16–32 GB 内存与 15–20+ 容器起步，且缺少 Android `FrameMetrics` / Flutter UI-vs-Raster 隔离、iOS 9 分支 FOOM 状态机、三阶段冷启动守恒拆分与跨端通道压缩；
- **闭源商业 APM 昂贵且统计黑盒**：把每日 P90 直接求平均、把零帧窗口算作 0% 卡顿，难以支撑可信的灰度放量决策。

**Caliper APM** 在一个纯 Apache-2.0 轻量底座内打通四大生产闭环：

1. **Zero-Lie 统计学回归引擎（单机与 ClickHouse 精度一致）**：纯 Go **`DDSketch（α = 2%）`** 输出严格可合并的 `P50 / P90 / P95 / P99` 与 `DDSketchKSTest` 桶内劣化检测；缺失日绝不补零、零帧窗口与算法口径严格隔离、卡顿率采用窗口聚类 Z 检验（`cluster_proportion_z`）+ **Benjamini-Hochberg FDR** 多重检验校正 + 样本量门禁（`n >= 10` 展示 / `n >= 100` 对比）。
2. **零常态损耗的现场排障上下文**：RBAC 强审计 **会话时间线**（UUIDv4 `session_id` + 200 条/32 KiB 脱敏面包屑）、严格隔离的 **冷 / 温 / 热启动分布**、Zero-Lie **`screen_load` TTID + 永不臆测补齐的 TTFD**（`ttfd_coverage_pct`）、**按 Span 名称聚合耗时（`GET /v1/analytics/spans`）+ W3C 瀑布图**，以及**双重默认关闭、构造即零 PII** 的崩溃后打码线框图与 `caliper.layout_snapshot.v1` 布局树（永不读取文本或原始像素）。
3. **纯 Go 进程内 6 格式自动符号化 & CI 质量门禁**：单二进制内置 **R8/ProGuard**、**JS/Hermes SourceMap v3**、**Mach-O `.dSYM` / Android NDK ELF `.so` DWARF（内联栈展开）**、**Flutter Dart AOT `--split-debug-info` DWARF**（多 ABI Build-ID + `PC-1`，服务端零 Dart SDK 依赖）、**Swift 5+**（18/18 实编符号与 Apple `xcrun swift-demangle` 一致）& **Itanium C++**、**Breakpad `.sym`**；直接驱动 **`caliper-gate`** 与 GitHub PR Action（`0` PASS / `2` BLOCK / `3` GATED，含同格式 `apk`/`aab`/`ipa` 包体积门禁）。
4. **全双工 OTLP 互通与可执行告警**：接收 OTLP/HTTP Traces & Logs，导出 OTLP Metrics & Traces（含通用 Span 的 Checkpoint `events`），支持后台异步 **OTLP Trace Push**（直连 Jaeger / Grafana Tempo / OTel Collector），并内置样本门禁驱动的 **飞书交互卡片 / Slack / Discord / 通用 Webhook**。

> **[灰度发布门禁](docs/release-safety.md)** · 默认核验 **14 项核心指标**。即使整体崩溃率没有显著上升，只要两版稳定性数据可比，同一新增致命崩溃指纹影响 **3 个及以上独立安装**，`caliper-gate` 就会阻断放量。

---

## Console 2.4 控制台实拍（100% 真实入库数据）

| **页面加载性能 Zero-Lie TTID / TTFD** | **通用 W3C Span 瀑布与实时 OTLP 导出** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="分页面 TTID 与 TTFD 零谎言统计" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="通用 W3C Span 瀑布、Checkpoint 打点与实时 OTLP Trace 导出" width="100%" /> |
| **强审计会话时间线与面包屑轨迹** | **按需打码崩溃线框图预览（Zero-PII）** |
| <img src="docs/assets/console-session-timeline-dark.png" alt="强审计会话时间线、事件构成图与崩溃面包屑" width="100%" /> | <img src="docs/assets/console-masked-artifact-dark.png" alt="强审计零 PII 打码线框截图预览" width="100%" /> |

<details>
<summary><strong>展开查看更多 Console 2.4 视图：冷启动三阶段、网络 5 域失败、CPU 火焰图与亮色模式</strong></summary>

| **冷启动三阶段 & 19 桶耗时分布** | **网络监控（5 域失败归因 + 延迟分布）** |
| :---: | :---: |
| <img src="docs/assets/console-fluency-dark.png" alt="冷启动三阶段拆解与 19 桶直方图" width="100%" /> | <img src="docs/assets/console-network-dark.png" alt="逻辑 API 成功率、5 域失败占比与耗时分布" width="100%" /> |
| **深度诊断（在线 CPU 火焰图 & 堆 Dominator 对比）** | **崩溃 / ANR 堆叠趋势与异常治理（亮色模式）** |
| <img src="docs/assets/console-diagnostics-dark.png" alt="在线 CPU 火焰图与跨版本堆内存泄漏对比" width="100%" /> | <img src="docs/assets/console-stability-light.png" alt="每日崩溃 ANR 堆叠趋势与异常排查列表（亮色模式）" width="100%" /> |

</details>

---

## AI 原生排障：24 个强审计 MCP 工具

[![caliper-apm/caliper MCP server](https://glama.ai/mcp/servers/caliper-apm/caliper/badges/score.svg)](https://glama.ai/mcp/servers/caliper-apm/caliper)

Caliper 内置零依赖纯 Go **Model Context Protocol (MCP) JSON-RPC 2.0** 服务端（`POST /v1/mcp` Streamable HTTP `2025-06-18` + `caliper-mcp` stdio CLI），**服务端无需配置任何 LLM API Key**，全程强执行多租户 RBAC 隔离、`Origin` 防 DNS Rebinding、告警 Webhook 密钥脱敏，以及会话/布局树查阅的不可变安全审计日志。

5 行配置直连 **Cursor / Claude Code / Codex / Antigravity**：

```json
{
  "mcpServers": {
    "caliper-apm": {
      "command": "caliper-mcp",
      "args": ["--server", "http://127.0.0.1:8080"],
      "env": { "CALIPER_API_KEY": "${CALIPER_API_KEY}" }
    }
  }
}
```

开箱即可在 IDE 里直接对 AI Coding Agent 提问：
- *“评估 Android `1.1.0` 对比 `1.0.0` 的发版质量门禁，扫描各场景显著回归，解释门禁判定依据。”*
- *“查一下 Android 排第一的崩溃指纹，拉取对应会话时间线（`reason: INC-402`），再看看崩溃前的零 PII 布局树和最慢 Span。”*
- *“排查 `1.1.0` 里 Flutter 的 UI vs Raster 掉帧拆分、各页面 TTID/TTFD 和 `checkout.submit` 的 P95 耗时。”*

<details>
<summary><strong>展开查看全部 24 个只读 MCP 工具清单（含 RBAC 与审计策略）</strong></summary>

| 分类 | 工具名称 | 权限与安全策略 |
|---|---|---|
| **发版门禁与回归 (4)** | `caliper_overview`, `caliper_compare_releases`, `caliper_evaluate_gate`, `caliper_scan_regressions` | `PermReadAnalytics` + 多租户 `app_id` 强隔离 |
| **稳定性与现场上下文 (5)** | `caliper_list_issues`, `caliper_inspect_issue`, `caliper_list_artifacts`, **`caliper_get_session_timeline`**, **`caliper_inspect_layout_snapshot`** | 加粗工具强制 **`PermSessionLookup`**（RBAC 模式下拦截 `viewer`）、必填审计 `reason ≥ 4` 字符并 Fail-Closed 写审计日志；自动剥离 `install_hash`，拒绝二进制 PNG 与未打码产物 |
| **启动、流畅度、资源与 Span (7)** | `caliper_startup_report` *(冷 + 独立温/热启动)*, `caliper_fluency_report` *(含 Flutter UI/Raster)*, `caliper_resource_report`, `caliper_screen_loads` *(TTID/TTFD)*, `caliper_span_metrics` *(按 Span 聚合 P50–P99 与错误率)*, `caliper_list_traces`, `caliper_inspect_trace` | `PermReadAnalytics` + 上下文有界截断 |
| **网络、业务链路与多维趋势 (5)** | `caliper_network_report`, `caliper_network_samples`, `caliper_custom_journeys`, `caliper_timeseries`, `caliper_breakdown` | `PermReadAnalytics`；样本自动剥离 `install_hash` |
| **构建、符号与运维健康 (3)** | `caliper_list_releases`, `caliper_list_symbols`, `caliper_ops_status` | `PermReadAnalytics`；自动脱敏告警 `webhook_url` 密钥与服务端路径 |

</details>

---

## 双端物理真机 Release 开销实测

完整方法、复现脚本（`./benchmarks/collect-device-bench.sh`）与原始分布见 [`benchmarks/REPORT.md`](benchmarks/REPORT.md)：

| 实测平台 / 组件 | 压测场景（Release OFF vs ON） | 实测增量结果 |
|---|---|---|
| **Android 真机（`vivo V2343A`，Android 14 / AOT）** | 20 轮冷启 + 15 轮滑动 + `TOTAL PSS` + APK | 冷启 **`+6.0 ms` P50（`-1 ms` P95）** · 掉帧 **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · 自崩溃 **`0 / 26`** |
| **iOS 真机（`iPhone 13 Pro Max`，120Hz ProMotion，`-O`）** | 18 轮冷启 + 3×3s 滑动 + `phys_footprint` + Mach-O | 冷启 **`+3.98 ms` P50（`+1.51 ms` P90）** · 掉帧 **`+0.00%`** · 内存 **`+0.34 MiB`** · CPU **`+0.10%`** · 体积 **`+247.5 KiB`** · 自崩溃 **`0 / 20`** |
| **RN 适配层（`sdk-react-native`）** | 10 万次逻辑 API + 1 万次 LongTask | 单次 API **`42 ns`** · **`550×`** 过桥流量压缩 |
| **Go 单二进制服务端 + Chaos Lab E2E** | 99,996 条 Gzip WAL 回放 + 12 项全链路断言 | 吞吐 **`33,566 events/s`**（进程内 958k/s）· 版本对比 **`0.34–0.90 ms`** · 12 项 E2E **`~3.8 s`** |

> *诚实基准说明*：上方 Android（`vivo V2343A`）与 iOS（`iPhone 13 Pro Max`）物理真机数据在 `v1.8.1` Release 包实测得到。`caliper_flutter`（[`demo-app/flutter-sample`](demo-app/flutter-sample/README.md)）及 `v1.12` 新采集器（含按需打码线框捕获耗时 P50/P95，见 [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md) `M4b-Bench`）坚持绝不估算，待真机执行后补充。

---

## 移动端核心能力全景

| 监控与诊断维度 | Android SDK（Kotlin + C++ NDK · **零 RN/Flutter 依赖**） | iOS SDK（Swift SPM + `8.4 KiB` 纯 C/Mach · **零 RN/Flutter 依赖**） | Flutter 适配层（`caliper_flutter` · **CocoaPods + SwiftPM 双支持 · 零三方 Dart 依赖**） | React Native 适配层（可选 TS） |
|---|---|---|---|---|
| **启动 & 页面加载（`TTID`/`TTFD`）** | 三阶段 `cold` + 独立 `warm`/`hot` 分布 + 自动 Activity/手动 `screen_load`（`TTID` + 非插补 `TTFD`） | 三阶段 `cold` + 独立 `warm`/`hot` 分布 + `startScreenLoad`（`TTID`/`TTFD`、30s 超时） | 纯 Flutter & Add-to-App 冷启 + `CaliperNavigatorObserver` 自动 `TTID` + 显式 `reportFullyDrawn` `TTFD` | 挂载原生冷启；`CaliperScreenLoadTracker`（`TTID`/可选 `TTFD`）与多阶段业务链路 |
| **排障上下文 & W3C Span** | 原生 UUIDv4 `session_id`、200 条/32 KiB 脱敏面包屑、`startSpan()` + 按 Span 聚合 P50–P99、默认关闭按需 `View` 打码线框 PNG & 布局树 | 原生 UUIDv4 `session_id`、200 条/32 KiB 面包屑、`startSpan()` + 按 Span 聚合 P50–P99、默认关闭按需 `UIWindow` 线框 PNG & 布局树 | 共享原生 `session_id`；200 条面包屑、`startSpan()`、默认关闭按需 `Element` 线框 PNG & 布局树桥接至原生队列 | 共享原生 `session_id`；200 条面包屑、`startSpan()` + Checkpoint 与原生桥接透传 |
| **流畅度 & 卡顿** | 后台 `FrameMetrics`（API 31+ `DEADLINE` 与 API 26–30 严格隔离）、零帧隔离、`Looper` 慢派发与 20 条历史、`CaliperWatchdog` | `CADisplayLink`（120Hz ProMotion）、后台 Mach `thread_suspend` + `vm_read_overwrite` 抓真主线程栈（零自死锁） | `SchedulerBinding.addTimingsCallback`（`flutter_frame_timings` 与原生隔离），`max(build, raster)` + **UI vs Raster** 卡顿拆解 | JS Event-Loop `LongTask` 窗口聚合，与原生流畅度同窗归因 |
| **崩溃 / ANR / FOOM** | 链式 Java + NDK `libcaliper_native.so`（**零 `libc++_shared.so`**、`sigaltstack` + `SIGQUIT` ANR 透传）+ API 30+ `ApplicationExitInfo` | 纯 C Mach Exception + `sigaltstack` + **9 分支 FOOM 前台 OOM 状态机** + `MetricKit` 调用栈解析 | `FlutterError.onError` + `PlatformDispatcher.onError`（混淆 AOT & 符号栈）+ 100% 复用原生 NDK/Mach/ANR/FOOM | 未处理 JS / Hermes 异常，服务端自动 Hermes `SourceMap v3` 还原 |
| **网络 & 全链路追踪** | `OkHttp` 5 阶段瀑布 + 白名单 W3C `traceparent` + **Gradle ASM9 无侵入织入** | `CaliperAutoURLSessionDelegate` 透传代理（兼容 SSL Pinning）+ `URLSessionTaskMetrics` + W3C `traceparent` | `dart:io` `CaliperHttpOverrides`（`Dio`/`http`/`Image.network`）5 域分母 + W3C `traceparent`（**~500× 压缩**） | `wrapFetchForDenominator` 5 域分母（`42 ns`，**550× 过桥压缩**） |
| **CPU 采样、探针与构建插件** | `CaliperCpuProfiler`、`/proc` PSS/CPU、温控、磁盘审计、WebView 白屏/FCP、`@CaliperTrace`、Gradle 插件（实测 AGP 8.7 + R8 8.7） | `CaliperIOSCPUProfiler`、`phys_footprint`、温控、磁盘审计、`WKWebView` 探针、SwiftUI `.caliperScene()`、Fastlane `.dSYM` & IPA 体积 | `CaliperNavigatorObserver` 路由场景、`startJourney()`、`--split-debug-info` 批量上传（纯 Go **Dart AOT DWARF**） | `recordCustomJourney`、`caliper-symbols` 上传 Hermes `.map` |

### 3 分钟极简接入

- **Android**　从 [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) 引入 `io.github.caliper-apm:caliper-android:1.12.1`，最低 API 26。使用 Gradle 插件时，在 `pluginManagement.repositories` 中加入 `mavenCentral()`。[接入指南](docs/sdk-android.md)
- **iOS**　在 [SwiftPM](docs/sdk-ios.md) 中添加 `https://github.com/caliper-apm/caliper.git`，选择版本 `1.12.1` 和产品 `CaliperSDK`。
- **Flutter**　运行 `flutter pub add caliper_flutter:^1.12.1`。参阅 [pub.dev 上的原生依赖说明](https://pub.dev/packages/caliper_flutter/versions/1.12.1)。

```kotlin
// Android (Application.onCreate) — 完整指南：docs/sdk-android.md
CaliperAndroidAgent.install(this, config)
// Activity.onCreate (after setContentView)
window.decorView.post { CaliperAndroidAgent.markFirstContentFrame() }
```

```swift
// iOS (SwiftPM) — 完整指南：docs/sdk-ios.md
let client = CaliperIOSAgent.install(config: config)
CaliperIOSAgent.markFirstContentFrame()
```

```dart
// Flutter（纯 Flutter 或 Add-to-App）— 完整指南：docs/sdk-flutter.md
await CaliperFlutter.init(CaliperFlutterConfig(endpointUrl: 'https://apm.example.com', apiKey: apiKey, appId: 'com.example.app', appVersion: '1.1.0', buildNumber: '110'));
runApp(MaterialApp(navigatorObservers: [CaliperNavigatorObserver()], home: const HomeScreen()));
```

```ts
// React Native（可选 TS 适配层）— 完整指南：docs/sdk-react-native.md
globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, { allowlist: [/^https:\/\/api\.example\.com\//] });
caliperRN.setRouteScene('streaming_reader');
```

<details>
<summary><strong>展开查看：Gradle ASM9/R8 插件、排障上下文 API（面包屑 / TTID-TTFD / Span）、CI 符号上传与发布门禁命令</strong></summary>

**Android Gradle ASM9 字节码插桩 + R8 符号自动上传（`app/build.gradle.kts`）：**
```kotlin
plugins {
    id("io.github.caliper-apm.autoinstrument") version "1.12.1"
    id("io.github.caliper-apm.symbols") version "1.12.1"
}
caliperAutoInstrument {
    enabled.set(true)
    instrumentOkHttp.set(true)       // 自动挂接 OkHttp 5 阶段瀑布 + W3C traceparent
    instrumentCaliperTrace.set(true) // 自动统计 @CaliperTrace 标注函数
    includePackages.set(listOf("com.example.app"))
}
caliperSymbols {
    serverUrl.set("https://apm.example.com")
    apiKey.set(providers.environmentVariable("CALIPER_API_KEY"))
    appId.set("com.example.app")
}
```

**排障上下文 API（Android Kotlin / iOS Swift / Flutter Dart 保持对称体验）：**
```kotlin
CaliperAndroidAgent.addBreadcrumb("checkout", "coupon_applied")

val screen = CaliperAndroidAgent.startScreenLoad("checkout", expectFullDisplay = true)
screen?.markFirstFrame()               // 记录 TTID
CaliperAndroidAgent.reportFullyDrawn() // 可选 TTFD（未上报绝不臆测补齐）

val root = CaliperAndroidAgent.startSpan("checkout.submit")?.apply {
    setAttribute("payment.method", "card")
    addCheckpoint("cart_validated")
}
val child = CaliperAndroidAgent.startSpan("payment.rpc", parent = root)
child?.end("ok")
root?.end("ok")
```

**CI 符号包 & 包体积上传 + 自动化 PR 质量门禁：**
```bash
# 上传 Android R8 mapping + 精确 APK 体积（Flutter 用 --kind flutter_dwarf --file build/symbols/android/）
caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform android --version 1.1.0 --build 110 --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind r8_mapping --file app/build/outputs/mapping/release/mapping.txt \
  --binary-file app/build/outputs/apk/release/app-release.apk

# CI 灰度发布质量阻断门禁（退出码 0 PASS / 2 BLOCK / 3 GATED）
caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo --platform android --baseline 1.0.0 --candidate 1.1.0 --format markdown
```

</details>

---

## 系统架构与端侧安全红线

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.png" />
    <img src="docs/assets/architecture-light.png" alt="Caliper APM — 端到端系统架构图（Native-First 移动端边缘层、纯 Go 零 CGO 核心引擎、双模存储与 CI 门禁 / AI MCP 生态）" width="100%" />
  </picture>
</p>

1. **Native 内核零 RN / Flutter 依赖**：纯原生 App 零额外跨端依赖；`libcaliper_native.so` 零 `libc++_shared.so`，iOS Mach 崩溃内核仅 `8.4 KiB`。
2. **零高危全局 Hook + `CaliperExternalProbeBridge`**：核心 SDK 拒绝易崩私有 API Hook，同时在 Android / iOS 双端开放外部探针桥接，将 **Matrix / KOOM / MetricKit / 自研探针** 数据直接接入统一符号化、堆 Dominator 对比与发布门禁。
3. **Fail-Closed 确定性采样与有界离线队列**：基于 FNV-1a 的设备租约（`GET /v1/policy`）、24h 硬上限与有界 FIFO 磁盘队列 + 指数退避熔断，绝不撑爆磁盘或引发 OOM。
4. **构造即零 PII**：仅传非 PII 十六进制哈希、环形日志与面包屑自动脱敏、崩溃线框图双开关默认关闭且永不读取文本或原始像素、单点/产物查询强制写入不可篡改审计日志。

> *能力边界诚实说明*：服务端火焰图、堆 Dominator 跨版本 Diff、Android `CaliperCpuProfiler` 与 iOS `CaliperIOSCPUProfiler` 均已实装并纳入 CI；Dart VM / Hermes 自动 CPU 采样器与端侧可选 HPROF 自动裁剪采集规划在 v2.0，现阶段可通过 `CaliperExternalProbeBridge` 接入现有堆诊断探针。

---

## 生态差异化定位（零夸大诚实对标）

| 开源 / 商业方案 | 协议 | 核心长板 | 与 Caliper APM 的定位差异 |
|---|---|---|---|
| **腾讯 Matrix / 字节开源工具（`btrace`/`ShadowHook`/`ByteHook`/`Tailor`）/ 快手 KOOM / xCrash** | BSD-3 / Apache-2.0 / MIT | 业界顶尖的端侧底层 Hook、HPROF 裁剪、Perfetto 深度 Trace 与内存泄漏分析。 | 属于纯端侧诊断库，缺少采集后端、符号化流水线、跨版本对比大盘与发版门禁。Caliper 坚守零高危 Hook 红线，同时提供 `CaliperExternalProbeBridge` 承接其数据形成端云闭环。 |
| **Sentry Self-Hosted** *（及轻量化平替 GlitchTip / Bugsink）* | FSL-1.1-Apache-2.0 *（2 年后转 Apache-2.0）* | 30+ 语言成熟生态、移动端 Session Replay 与海量插件。 | Sentry 自托管需 16–32 GB 内存与 20+ 容器；GlitchTip/Bugsink 偏错误追踪。Caliper 为纯 OSI **Apache-2.0**，单二进制零 CGO 起步，聚焦移动端 Zero-Lie 统计学发版门禁。 |
| **Measure.sh** | Apache-2.0 | 新一代移动端开源可观测平台（Android/iOS/Flutter/RN 含 Expo/KMP），围绕连续视觉排障与产品分析构建：点击/页面布局快照、真实像素打码截图、摇一摇 Bug 反馈、转化漏斗与用户路径、Android 16+ `ProfilingManager` Perfetto、ART 锁持有者 ANR 聚类、iOS Hang `recovered`/`killed`、25+ 项 Adaptive Capture，以及 63 工具 MCP + Slack LLM Agent。 | Caliper 差异化在于 **Zero-Lie 统计学严谨度**（单机与 ClickHouse 全链路 `DDSketch ±2%`、窗口聚类 Z 检验、BH-FDR、样本门禁）、**流畅度语义**（Android `FrameMetrics` / iOS `CADisplayLink` / Flutter **UI vs Raster** 与零帧隔离）、非插补 **`screen_load` TTFD**、原生 CI **`caliper-gate`**、全双工 **OTLP**、**单二进制零 CGO 自托管**（`~50–100 MiB` 对比 19 容器 / 16 GB 内存最低要求）、Flutter CocoaPods+SPM 双兼容，以及**零服务端 LLM Key 的 24 个强审计 MCP 工具**。完整源码核验对比（2026-12-10）：[`docs/competitive/measure-sh.md`](docs/competitive/measure-sh.md)。 |
| **OpenTelemetry Mobile / Embrace 开源 SDK + Grafana / SigNoz** | Apache-2.0 | 开放中立的 OTLP 生态，易于与后端微服务统一。 | 需自建移动端流畅度/FOOM 口径、原生 dSYM/R8/SourceMap/Flutter DWARF 符号化与灰度统计门禁。Caliper 通过 OTLP 接收 + 异步 Trace 推送与其无缝互通，同时开箱补齐移动端专属闭环。 |

---

## 文档中心

| 文档 | 内容概览 |
|---|---|
| [`docs/sdk-android.md`](docs/sdk-android.md) | 纯 Kotlin Android 接入（`CaliperAndroidAgent`、`FrameMetrics`、NDK/ANR、ASM9 与 R8 Gradle 插件、`vivo V2343A` 实测） |
| [`docs/sdk-ios.md`](docs/sdk-ios.md) | 纯 Swift SPM iOS 接入（`CaliperIOSAgent`、Mach 崩溃/Watchdog/CPU 采样、FOOM、MetricKit、Fastlane、`iPhone 13 Pro Max` 实测） |
| [`docs/sdk-flutter.md`](docs/sdk-flutter.md) | Flutter 一等适配层（`caliper_flutter`、CocoaPods + SwiftPM、UI vs Raster 流畅度、`dart:io` W3C 追踪、Dart AOT DWARF） |
| [`docs/sdk-react-native.md`](docs/sdk-react-native.md) | React Native 一等适配层（`wrapFetchForDenominator`、550× 过桥流量压缩、Hermes SourceMap v3、原生桥接） |
| [`demo-app/flutter-sample/README.md`](demo-app/flutter-sample/README.md) | Flutter 示例应用与 Chaos Lab（`--dart-define=CALIPER_ENABLED` 压测开关、UI/Raster 卡顿注入、AOT 符号上传脚本） |
| [`benchmarks/REPORT.md`](benchmarks/REPORT.md) | 双真机 Release OFF vs ON 全量基准测试数据与 North Star 性能门禁 |
| [`docs/mcp.md`](docs/mcp.md) | 通过 HTTP 或 stdio 接入 MCP，调用 `caliper_evaluate_gate` 检查灰度版本 |
| [`benchmarks/android-emulator.md`](benchmarks/android-emulator.md) | Android 模拟器 Looper 微基准（单条消息的线程 CPU 耗时 **416.9 → 53.5 ns**），附整进程 CPU、冷启动和帧数核验 |
| [`docs/architecture.md`](docs/architecture.md) | 端到端系统拓扑、Zero-Lie 直方图与统计门禁原理、Clean-Room 架构设计 |
| [`docs/self-hosting.md`](docs/self-hosting.md) | Embedded WAL 单二进制 vs ClickHouse + PG + S3 高可用集群、Helm 部署、RBAC、PR 门禁与 Prometheus |
| [`docs/sdk-publishing.md`](docs/sdk-publishing.md) | 公共包仓发布手册与本地预检闭环（SwiftPM、Maven Central、npm、pub.dev） |
| [`docs/competitive/measure-sh.md`](docs/competitive/measure-sh.md) | 与 Measure.sh 的源码核验能力对比（2026-12-10 快照） |
| [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md) | v1.12–v1.13 路线图与里程碑验收状态（`M1a`–`M6a` 与 `P2-8b` 已交付，物理真机复测见 `M4b-Bench`） |
| [`spec/session-context-contract.md`](spec/session-context-contract.md) | 四端统一 `session_id`、200 条/32 KiB Go-JSON 面包屑、启动类型与 Span 契约 |
| [`spec/metrics-contract.md`](spec/metrics-contract.md) & [`NORTH_STAR.md`](NORTH_STAR.md) | 冻结北极星宪章与 Zero-Lie 统计契约 |

---

## 开源协议

基于 [Apache License 2.0](LICENSE) 开源。
