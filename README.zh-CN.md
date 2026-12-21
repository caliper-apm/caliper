<div align="center">

# Caliper APM

**开源、可自托管的移动端性能分析与体验优化平台**

**找出影响用户完成操作的性能问题，定位浪费的资源，验证优化效果。**

视频首帧晚了两秒，用户还会等吗？预取的内容有多少从未播放？从入口、设备和网络找到受影响的用户群，再看单次操作、请求、采样栈和版本差异。支持 Android、iOS、React Native 和 Flutter。

**[在线体验](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark)** · **[接收第一条 SDK 事件](docs/first-event.zh-CN.md)** · [本地运行](#local-demo) · [自托管部署](docs/self-hosting.md)

[Android 模拟器接入](docs/first-event.zh-CN.md#android) · [iOS 模拟器接入](docs/first-event.zh-CN.md#ios) · [Flutter 示例](packages/sdk-flutter/example/main.dart) · [iOS 离线队列故障复现](docs/ios-delivery.zh-CN.md)

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)

[English](README.md) · **简体中文** · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

## 一次视频预取优化，能同时改善播放和流量吗？

用 14 天模拟数据试一次。打开 Android 首页的 `open_media`，比较三个版本。每次操作从点击开始，首帧出现算成功，时间预算为 1.5 秒。

| 想回答的问题 | 基线 1.0.0 | 问题版 1.1.0 | 修复版 1.2.0 |
| --- | ---: | ---: | ---: |
| [有多少次按时开始播放？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=impact&version=1.1.0&scene=home_feed) | 95.5% | **33.0%** | 98.7% |
| [下载的流量有多少被浪费？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=waste&version=1.1.0&scene=home_feed) | 8.5% | **44.9%** | 8.1% |

问题版有 193 次开始，188 次记录到结果，其中 62 次按时播放。另有 5 次缺少结果，单独列出。点开 `next_clip`，可以看到 109.84 MiB 的预取内容没有用到。切到同版本实验，对比两种预取策略，再检查弱网、低端机和单次操作的阶段耗时。

[查看 iOS 操作结果](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&platform=ios&tab=impact&version=1.1.0&scene=home_feed) · [查看 iOS 无效下载](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [Android 和 iOS 接入、统计口径与分钟告警](docs/impact.md)

按时播放率以已记录耗时的终态为分母，浪费占比以测得的响应体字节为分母。示例只展示观测差异。新增 `beginAction` 接口提供双端源码预览，尚未包含在 `1.12.1`。应用需启用 `custom_scene` 并标记资源用途。

## 从一个用户问题，找到值得改的代码

在线 Demo 使用 14 天模拟流量。点击问题，再选一个版本查看样本。表中数字来自 Android 示例，依次为基线 `1.0.0`、问题版 `1.1.0`、修复版 `1.2.0`。

| 用户遇到的问题 | 顺着哪些线索排查 | 三个版本的观测值 |
| --- | --- | --- |
| [内存被谁占着？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=memory) | 图片缓存的实例数从 145 增到 420。沿引用链找到持有缓存的对象，再确认回收策略。 | 缓存保留内存 **44 → 112 → 44 MiB** |
| [哪些代码消耗 CPU？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=cpu) | 首页进程 CPU 升高。展开 Native 火焰图，查看图片解码路径在 100 次采样中出现了多少次。 | 首页进程 CPU **16.95% → 24.83% → 15.66%** |
| [请求返回了，操作为什么失败？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=business) | 问题版有 34,434 次逻辑请求，其中业务失败 64 次、解析失败 53 次。按最终结果拆分，避免重试把请求数算多。 | 业务失败 **26 → 64 → 13 次** |
| [退到后台为什么还在耗电？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=power) | 查看后台进程 CPU、流量、定位和唤醒锁，再核对同一时段的整机掉电和热状态。 | 后台进程 CPU **0.82% → 8.32% → 0.82%** |

[用 MCP 复查这次回归](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=mcp) · [打开功耗与发热看板](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=power) · [查看两端采集范围与复现命令](docs/power.md#mcp)

掉电速度反映整台设备的变化，无法单独归因给应用。新功耗采集器仅在源码中提供，需显式接入并开启策略，待真机开销验证后发布。已发布的 `1.12.1` 温控快照可由新服务端按原始单位展示。

### 启动、滑动和关键操作

| 体验问题 | 从哪里开始查 | 问题版 → 修复版 |
| --- | --- | --- |
| [首页多久能用？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=load) | 首次显示 P90 只有 503 ms，主要内容却要等更久。对照完整显示时间和上报覆盖率，排查首帧之后的加载。 | 完整显示 P90 **1,213 → 751 ms** |
| [列表为什么卡？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=scroll) | 卡顿窗口的采样栈指向 `FeedImageDecoder.kt:92`。检查列表绑定时是否在主线程解码图片。[查看 iOS 的 Swift 栈](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=scroll&platform=ios) | 卡顿帧占比 **3.73% → 1.55%** |
| [刷新慢在哪一步？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=refresh) | 网络请求 P90 为 94 ms，JSON 解析却要 265 ms。先查解析逻辑，再看整次刷新的耗时。 | 刷新耗时 P90 **614 → 351 ms** |

在线 Demo 展示 14 天模拟流量经 `/v1/ingest` 上报、由服务端计算的只读快照。要分析自己的应用，请[启动本地采集服务](docs/first-event.zh-CN.md)。

<a href="https://caliper-apm.github.io/caliper/?lang=zh&theme=dark"><img src="docs/assets/console-overview-zh-dark.png" alt="Caliper 图片缓存引用链、三个版本的保留内存和每日性能趋势" width="100%" /></a>

## 如何分析自己的应用

- **找到卡顿场景**　[Android](docs/sdk-android.md) 和 [iOS](docs/sdk-ios.md) 可独立使用。按页面、机型和版本查看卡顿率。有采样时，可查看同一时间窗口的主线程栈。[React Native](docs/sdk-react-native.md) 可结合 JS 长任务分析，[Flutter](docs/sdk-flutter.md) 可分别排查 UI 构建和光栅化。不同帧算法分开统计。
- **拆解用户等待时间**　对照首次显示与完整显示，查看请求的 DNS、TCP、TLS 和首字节耗时。由应用[标记内容就绪和关键操作](docs/release-safety.md#sdk-接入与核对)，就能继续追踪解析、图片预取和列表更新等阶段。
- **排查资源开销**　按场景对照 CPU、内存与卡顿变化。已有探针的团队还可以[从堆摘要追查引用链](docs/first-event.zh-CN.md#heap-probe)。路径由探针提供，SDK 默认不会扫描整个堆。
- **验证优化效果**　对比同一场景、同一帧算法下的版本指标。[版本检查](docs/release-safety.md)还会核对独立安装数和采样策略。[查看真机开销与测试版本](benchmarks/REPORT.md)。

[用自己的调试包试接并反馈](https://github.com/caliper-apm/caliper/discussions/1)

<a id="local-demo"></a>
<a id="1-分钟本地极速体验"></a>

## 本地运行

准备 Go 1.23+、Node.js 22.13+ 和 npm。先克隆仓库，再选择下方一个入口。

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

**验证自己的 SDK**　运行 `./scripts/first-event.sh`，打开 [本地接入页](http://127.0.0.1:8088/?lang=zh)。按[接入指南](docs/first-event.zh-CN.md)启动 Android 或 Swift 示例，看到“已收到事件”后，点击「查看启动样本」核对首次启动。此服务仅在本机运行，初始数据为空，仅对指定应用的 `dev` 环境全量采样。

**运行完整演示**　运行 `./scripts/dev-quickstart.sh`，打开[本地大盘](http://127.0.0.1:8080/?lang=zh&tour=memory)。在「内存被谁占着？」中查看三个版本的引用链，或运行 `node scripts/investigate-power.mjs --platform ios` 读取 iOS 后台活动。也可以用 `docker compose up --build` 启动演示。

<details>
<summary>更多案例与命令行版本检查</summary>

[崩溃会话时间线](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=crash) · [Flutter 帧阶段](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=flutter) · [版本检查](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=release) · [本地复现实验](examples/crash-rollout/README.zh-CN.md)

使用本地脚本启动后，在另一个终端运行以下命令。

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

回归版返回 `BLOCK`（退出码 2）。把 `--candidate` 改为 `1.2.0` 可验证 `PASS`（退出码 0）。保留 `--adapter native`。混合技术栈的卡顿算法不同，修复版会返回 `GATED`（退出码 3）。

</details>

## 控制台截图

| **页面加载性能 Zero-Lie TTID / TTFD** | **通用 W3C Span 瀑布与实时 OTLP 导出** |
| :---: | :---: |
| <img src="docs/assets/console-screen-load-dark.png" alt="分页面 TTID 与 TTFD 零谎言统计" width="100%" /> | <img src="docs/assets/console-span-waterfall-dark.png" alt="通用 W3C Span 瀑布、Checkpoint 打点与实时 OTLP Trace 导出" width="100%" /> |
| **强审计会话时间线与面包屑轨迹** | **按需打码崩溃线框图预览** |
| <img src="docs/assets/console-session-timeline-dark.png" alt="强审计会话时间线、事件构成图与崩溃面包屑" width="100%" /> | <img src="docs/assets/console-masked-artifact-dark.png" alt="打码线框预览" width="100%" /> |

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

## 真机开销记录（v1.8.1）

[历史报告](benchmarks/REPORT.md)保留了 iOS 最慢的一次启动。18 次测量中按最近秩计算的 P95 就是最大值。打开 SDK 后，P95 从 210.08 ms 增至 227.92 ms（+8.49%），超过 15 ms 和 1.5% 两项上限。当前版本需按[真机测量步骤](benchmarks/README.md)重新验证。

| 实测平台 / 组件 | 压测场景（Release OFF vs ON） | 实测增量结果 |
|---|---|---|
| **Android 真机（`vivo V2343A`，Android 14 / AOT）** | 20 轮冷启 + 15 轮滑动 + `TOTAL PSS` + APK | 冷启 **`+6.0 ms` P50（`-1 ms` P95）** · 掉帧 **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · 自崩溃 **`0 / 26`** |
| **iOS 真机（`iPhone 13 Pro Max`，120Hz ProMotion，`-O`）** | 18 轮冷启 + 3×3s 滑动 + `phys_footprint` + Mach-O | 冷启 `+3.98 ms` P50 · **`+17.84 ms` P95，超出目标** · 掉帧 **`+0.00%`** · 内存 **`+0.34 MiB`** · CPU **`+0.10%`** · 体积 **`+247.5 KiB`** · 自崩溃 **`0 / 20`** |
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

### SDK 安装与示例

先用[空白环境接收第一条事件](docs/first-event.zh-CN.md)。仓库包含可运行的 [Android 调试应用](examples/first-event/android)、[iOS 模拟器应用](examples/first-event/ios)和 [macOS Swift 上报示例](examples/first-event/swift)。

- **Android**　从 [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) 引入 `io.github.caliper-apm:caliper-android:1.12.1`，最低 API 26。使用 Gradle 插件时，在 `pluginManagement.repositories` 中加入 `mavenCentral()`。[接入指南](docs/sdk-android.md)
- **iOS**　在 [SwiftPM](docs/sdk-ios.md) 中添加 `https://github.com/caliper-apm/caliper.git`，选择版本 `1.12.1` 和产品 `CaliperSDK`。
- **Flutter**　运行 `flutter pub add caliper_flutter:1.12.1`。参阅 [pub.dev 上的原生依赖说明](https://pub.dev/packages/caliper_flutter/versions/1.12.1)。
- **React Native**　安装 [v1.12.1 发行包并注册原生桥接模块](docs/sdk-react-native.md)。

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
caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo --platform android --adapter native --baseline 1.0.0 --candidate 1.1.0 --format markdown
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
4. **诊断隐私**　使用假名化标识。掩码线框默认关闭。上线前请抽查自定义字段、异常消息、日志和面包屑，并验证访问权限与保留策略。

> *能力边界诚实说明*：服务端火焰图、堆 Dominator 跨版本 Diff、Android `CaliperCpuProfiler` 与 iOS `CaliperIOSCPUProfiler` 均已实装并纳入 CI；Dart VM / Hermes 自动 CPU 采样器与端侧可选 HPROF 自动裁剪采集规划在 v2.0，现阶段可通过 `CaliperExternalProbeBridge` 接入现有堆诊断探针。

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
