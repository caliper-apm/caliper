<div align="center">

# Caliper APM

**面向真实用户体验的移动端性能监控与诊断平台**

持续监测应用稳定性、响应速度、资源消耗和关键业务操作的成功率。<br>
结合采样栈、火焰图和会话时间线排查线上问题，对比不同版本验证优化效果。

开源自托管 · Android · iOS · React Native · Flutter

**[演示总览](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark)** · [安装 SDK](#安装-sdk) · [接收首条事件](docs/first-event.zh-CN.md) · [自托管部署](docs/self-hosting.md)

[![License file](https://img.shields.io/badge/License-view%20text-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper?color=165dff)](https://github.com/caliper-apm/caliper/releases)
[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)

[English](README.md) · **简体中文** · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

**“更新后，刷首页偶尔会卡一下。”** 拿不到用户的手机，本地也复现不了，怎么查？

先按版本、页面和机型查看卡顿分布。在这个 Android 模拟案例中，首页的卡顿帧占比从 **1.71%** 升至 **3.73%**。

[![首页卡顿帧占比从 1.71% 升至 3.73%，修复后降至 1.55%。卡顿时段的主线程栈显示列表绑定调用了同步图片解码](docs/assets/investigations/scroll-zh.png)](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=scroll)

卡顿时的主线程采样栈显示，`onBindViewHolder` 调用了 `decodeSync`。从 `FeedImageDecoder.kt:92` 查起，看看列表绑定时是否在主线程同步解码图片。修复版的卡顿帧占比降至 **1.55%**。

**[Android 采样栈](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=scroll)** · [iOS 采样栈](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=scroll&platform=ios) · [对照 CPU 采样](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=cpu)

<a id="移动端核心能力全景"></a>
<a id="继续排查其他问题"></a>

## Caliper 能帮你解决哪些问题？

点击问题，打开对应的控制台视图。只读演示使用 14 天模拟数据，表中耗时来自 Android 问题版 `1.1.0`。

| 排查场景 | 在控制台查什么 |
| --- | --- |
| [更新后，刷列表变卡了？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=scroll) | 比较各版本的卡顿帧占比，查看同一时段采到的主线程栈 |
| [首页出来了，内容还在加载？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=load) | 对比首次显示和完整显示的 P90（503 ms 和 1,213 ms），核对上报覆盖率 |
| [请求很快，刷新为什么还慢？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=refresh) | 分阶段看耗时。网络请求 P90 为 94 ms，JSON 解析 P90 为 265 ms，还可检查图片预取和列表更新 |
| [HTTP 200，操作却失败了？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=business) | 按重试后的最终结果区分 HTTP 错误、解析失败和应用标记的业务失败 |
| [图片缓存怎么越用越大？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=memory) | 沿堆探针记录的引用链查找持有者，对比各版保留内存 |
| [滑动时，谁在占用 CPU？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=cpu) | 对照进程 CPU 趋势和原生火焰图，找出采样最集中的调用路径 |
| [闪退前，用户做了什么？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=crash) | 对照还原后的异常堆栈，查看崩溃前会话时间线中记录的操作和事件 |
| [退到后台还在耗电？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=power) | 对照后台 CPU、流量、定位、唤醒锁和发热情况 · **源码预览** |
| [视频预取浪费了多少流量？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=waste&version=1.1.0&scene=home_feed) | 对比按时播放率和未使用的下载量 · **源码预览** |
| [修复版可以继续放量吗？](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=release) | 比较基线版和候选版，核对样本量与发布门禁的判断依据 |

[Flutter 帧分析](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=flutter) · [用 MCP 复查](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=mcp) · [四端能力对照](docs/sdk-capabilities.zh-CN.md)

## 从问题版到修复版

用 Android 模拟数据对比基线版 `1.0.0`、问题版 `1.1.0` 和修复版 `1.2.0`。[用自己的应用验证](#local-demo)

<a id="首页列表为什么卡"></a>

### 为什么优先检查图片解码？

卡顿时段的主线程栈指向 `FeedImageDecoder.kt:92`。再看[问题版的 CPU 采样](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=cpu)，100 次原生采样中有 58 次出现了图片解码函数。下一步可以检查 `FeedAdapter.kt:148`，确认列表在什么条件下会触发同步解码。

[对比三个版本](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=scroll)时，保持页面 `home_feed` 和帧算法 `android_frame_metrics_deadline` 一致。卡顿帧占比从 `1.1.0` 的 **3.73%** 降至 `1.2.0` 的 **1.55%**。

### 图片缓存为什么涨到 112 MiB？

图片缓存的实例数从 145 增到 420，三个版本的保留内存为 **44 → 112 → 44 MiB**。沿引用链找到持有缓存的 `FeedImagePipeline`，再检查缓存淘汰策略。仅凭内存增长还不能断定泄漏。[接入已有堆探针](docs/first-event.zh-CN.md#heap-probe)

[![图片缓存的引用链和各版本保留内存](docs/assets/investigations/memory-zh.png)](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=memory)

### 一次视频预取优化，能同时改善播放和流量吗？

**源码预览** · 点击视频后，`open_media` 在 1.5 秒内显示首帧就算按时播放。问题版中，`next_clip` 有 **109.84 MiB** 的预取数据没有用上。

- [按时播放率](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=impact&version=1.1.0&scene=home_feed)　95.5% → **33.0%** → 98.7%
- [无效流量占比](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=waste&version=1.1.0&scene=home_feed)　8.5% → **44.9%** → 8.1%

[![问题版测得下行流量 298.43 MiB，其中 134.12 MiB 确认为浪费](docs/assets/investigations/waste-zh.png)](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=waste&version=1.1.0&scene=home_feed)

<details>
<summary>查看播放和流量的统计口径、iOS 示例与接入条件</summary>

问题版共发起 193 次播放，188 次记录了耗时和结果，其中 62 次按时播放。另有 5 次缺少结果，单独列出。浪费占比以测得的响应体字节为分母。可在同一版本内对比两种预取策略，按弱网、低端机和单次操作的阶段耗时继续排查。观测差异本身不能证明因果关系。

`beginAction` 和 `CaliperDownload` 尚未包含在 1.12.1 中。需要从源码构建，开启 `custom_scene` 并在应用中标记资源用途。

[查看 iOS 操作结果](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&platform=ios&tab=impact&version=1.1.0&scene=home_feed) · [查看 iOS 无效下载](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [Android 和 iOS 接入与分钟告警](docs/impact.md)

</details>

<a id="从一个用户问题找到值得改的代码"></a>
<a id="启动滑动和关键操作"></a>

<details>
<summary>核对 CPU、业务失败、后台功耗、页面加载与刷新样本</summary>

| 指标 | Android 模拟回放 |
| --- | --- |
| [首页进程 CPU 均值](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=cpu) | **16.95% → 24.83% → 15.66%**。问题版的 100 次原生采样中，图片解码函数出现 58 次。 |
| [业务失败次数](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=business) | **26 → 64 → 13 次**。问题版共 34,434 次逻辑请求，另有 53 次解析失败。HTTP 200 中的业务失败需应用标记。 |
| [后台进程 CPU](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=power) | **0.82% → 8.32% → 0.82%**。整机掉电无法单独归因给应用。 |
| [首页完整显示 P90](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=load) | 问题版到修复版为 **1,213 → 751 ms**。问题版首次显示 P90 为 503 ms，300 次成功加载中有 298 次上报完整显示。 |
| [刷新耗时 P90](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=refresh) | 问题版到修复版为 **614 → 351 ms**。问题版网络请求 P90 为 94 ms，JSON 解析 P90 为 265 ms。 |

新功耗采集器需从源码构建并显式开启策略，尚待真机测量。新服务端可按原始单位展示 1.12.1 的温控快照。[功耗与发热看板](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=power) · [两端采集范围与复现命令](docs/power.md#mcp)

</details>

<a id="sdk-安装与示例"></a>

## 安装 SDK

| 平台 | 获取 1.12.1 | 验证上报 |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | [Maven Central](https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/1.12.1/) · `implementation("io.github.caliper-apm:caliper-android:1.12.1")` | API 26+，启动调试应用 |
| [iOS](docs/sdk-ios.md) | SwiftPM · `https://github.com/caliper-apm/caliper.git` · 固定 `1.12.1` · `CaliperSDK` | iOS 15+，确认启动样本 |
| [Flutter](docs/sdk-flutter.md) | `flutter pub add caliper_flutter:1.12.1` | 配置原生依赖，筛选 Flutter 启动 |
| [React Native](docs/sdk-react-native.md) | [发布附件](docs/sdk-react-native.md#2-typescript-setup)，npm 待发布 | 注册原生桥、重建宿主并发送 JS 页面事件 |

> **iOS 混合应用接入提醒（1.12.1）**　React Native（RN）通过 Objective-C 的 `init` 创建桥接对象时，应用可能崩溃。Flutter 的 SwiftPM 清单缺少 `FlutterFramework`，使用 CocoaPods 还需本地 `CaliperSDK` Pod。[1.12.2 修复候选](docs/adapter-candidate-1.12.2.md)尚未发布，两种适配器都还需要在完整的 iOS 宿主应用中验证。

在 Android 上，RN 使用 `resolveNativeBridge(ReactNative)` 获取桥接对象，检查 `rn_smoke` 事件是否新增。Flutter 使用 `--adapter flutter` 核对启动计数增量。

请查看 [Flutter 和 RN 历史包勘误](docs/sdk-publishing.md#distribution-record-for-1121)。[预取示例](docs/impact.md)与[新功耗采集器](docs/power.md)需要源码构建。[查看验证范围](#sdk-status)。

[Android 模拟器接入](docs/first-event.zh-CN.md#android) · [iOS 模拟器接入](docs/first-event.zh-CN.md#ios) · [Flutter 示例](packages/sdk-flutter/example/main.dart) · [iOS 离线队列故障复现](docs/ios-delivery.zh-CN.md)

<a id="local-demo"></a>
<a id="1-分钟本地极速体验"></a>

## 本地运行

准备 Bash、Go 1.23+、Node.js 22.13+ 和 npm。自动检查首事件还需要 Python 3.9+。先克隆仓库，再选择下方一个入口。

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
```

**接收首条事件**　运行 `./scripts/first-event.sh`，保持终端打开。选择接入页（[Android](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=zh) · [iOS](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=zh)），确认应用为 `dev.caliper.first`、环境为 `dev`。在另一个终端按[接入指南](docs/first-event.zh-CN.md)运行对应示例。看到“已收到事件”后，点击「查看启动样本」核对新增启动。该服务只监听本机，初始数据为空，指定应用在 `dev` 下全量采样。

**运行完整演示**　停止首事件服务。在仓库根目录运行 `CALIPER_DATA_DIR="$(mktemp -d)" CALIPER_CLEAN_DATA=0 ./scripts/dev-quickstart.sh`，把模拟流量写入独立临时目录。打开[本地大盘](http://127.0.0.1:8080/?lang=zh&tour=memory)，在「内存被谁占着？」中查看三个版本的引用链。也可另开终端运行 `node scripts/investigate-power.mjs --platform ios`。若选择 `docker compose up --build`，请先阅读[端口及存储说明](docs/self-hosting.md#demo-isolation)。

在 Android 原生模拟回放中，以 `1.0.0` 为基线，[发布门禁](docs/release-safety.md)综合多项指标，拦截 `1.1.0`，放行 `1.2.0`。

<details>
<summary>用命令行复现发布门禁</summary>

[本地复现实验](examples/crash-rollout/README.zh-CN.md)

使用本地脚本启动后，在另一个终端运行以下命令。

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
```

回归版返回 `BLOCK`（退出码 2）。把 `--candidate 1.1.0` 换成 `--candidate 1.2.0` 可验证 `PASS`（退出码 0）。保留 `--adapter native`。混合技术栈的卡顿算法不同，修复版会返回 `GATED`（退出码 3）。

</details>

## 如何分析自己的应用

- **找到卡顿场景**　[Android](docs/sdk-android.md) 和 [iOS](docs/sdk-ios.md) 可独立使用。按页面、机型和版本查看卡顿率。有采样时，可查看同一时间窗口的主线程栈。[React Native](docs/sdk-react-native.md) 可结合 JS 长任务分析，[Flutter](docs/sdk-flutter.md) 可分别排查 UI 构建和光栅化。不同帧算法分开统计。
- **拆解用户等待时间**　对照首次显示与完整显示，查看请求的 DNS、TCP、TLS 和首字节耗时。由应用[标记内容就绪和关键操作](docs/release-safety.md#sdk-接入与核对)，就能继续追踪解析、图片预取和列表更新等阶段。
- **排查资源开销**　按场景对照 CPU、内存与卡顿变化。已有探针的团队还可以[从堆摘要追查引用链](docs/first-event.zh-CN.md#heap-probe)。路径由探针提供，SDK 默认不会扫描整个堆。
- **验证优化效果**　对比同一场景、同一帧算法下的版本指标。[版本检查](docs/release-safety.md)还会核对独立安装数和采样策略。[查看真机开销与测试版本](benchmarks/REPORT.md)。

[用自己的调试包试接并反馈](https://github.com/caliper-apm/caliper/discussions/1)

<details>
<summary><strong>展开查看：Gradle ASM9/R8 插件、排障上下文 API（面包屑 / TTID-TTFD / Span）、CI 符号上传与发布门禁命令</strong></summary>

**Android 插桩与 R8 符号校验**

在 `settings.gradle.kts` 的 `pluginManagement.repositories` 中添加 `mavenCentral()`。将下面的配置合并到应用模块的 `build.gradle.kts`。应用 ID、版本、构建号、包名前缀和映射路径都要与实际产物一致。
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
    appVersion.set("1.1.0")
    buildNumber.set("110")
    r8MappingFile.set(layout.buildDirectory.file("outputs/mapping/release/mapping.txt"))
    dryRun.set(true)
}
```

这两个 Gradle 插件需要 JDK 21。开启 R8 后运行 `./gradlew :app:assembleRelease && ./gradlew :app:caliperUploadSymbols`，分两次调用 Gradle，确保映射文件已生成。示例开启了 `dryRun`，即使日志显示 HTTP 200 也没有上传文件。正式上传前配置服务地址和凭据，确认目标后将 `dryRun` 改为 `false`。参见 [Android 指南](docs/sdk-android.md)。

**Android Kotlin 排障示例**　首帧和内容就绪时分别调用下面两个回调。iOS 和 Flutter 请使用各自的 SDK 接口。
```kotlin
CaliperAndroidAgent.addBreadcrumb("checkout", "coupon_applied")

val screen = CaliperAndroidAgent.startScreenLoad("checkout", expectFullDisplay = true)
fun onCheckoutFirstFrame() { screen?.markFirstFrame() } // TTID
fun onCheckoutContentReady() { screen?.reportFullyDrawn() } // TTFD

val root = CaliperAndroidAgent.startSpan("checkout.submit")?.apply {
    setAttribute("payment.method", "card")
    addCheckpoint("cart_validated")
}
val child = CaliperAndroidAgent.startSpan("payment.rpc", parent = root)
child?.end("ok")
root?.end("ok")
```

**CI 上传与本地门禁**　下面的 CLI 由本地演示脚本构建。上传示例使用自有应用，需先替换地址、凭据和文件。后面的门禁命令只查询本机模拟数据。
```bash
# 上传 Android R8 mapping + 精确 APK 体积（Flutter 用 --kind flutter_dwarf --file build/symbols/android/）
server/bin/caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform android --version 1.1.0 --build 110 --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind r8_mapping --file app/build/outputs/mapping/release/mapping.txt \
  --binary-file app/build/outputs/apk/release/app-release.apk
```

```bash
# 本地模拟回放（退出码 0 PASS / 2 BLOCK / 3 GATED）
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0 --format markdown
```

</details>

## 自托管部署

从[单二进制和嵌入式存储](docs/self-hosting.md)开始，或[用独立数据卷运行 v1.12.1 镜像](docs/self-hosting.md#run-a-published-image-with-a-dedicated-volume)。多副本部署可配合 ClickHouse、PostgreSQL 和对象存储。对外开放前核对 Helm 镜像标签、TLS、访问权限和备份恢复流程。

<a id="ai-原生排障24-个强审计-mcp-工具"></a>

## 用 AI 助手排查问题（MCP）

[在线查看 MCP 查询结果](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=mcp) · [连接自己的助手](docs/mcp.md)

Caliper 通过 HTTP 或本地 `caliper-mcp` 进程提供 24 个只读工具。连接后，可以请助手复查后台耗电问题。

> 对比 Android 三个版本的后台 CPU 和流量。掉电样本够吗？哪些结论还需要真机验证？

要复查发布门禁，用 `caliper_evaluate_gate` 查询，指定 `adapter` 为 `native`，与上面的命令行示例保持一致。

<a id="sdk-status"></a>

## 哪些能力已经验证？

| 能力 | 分发与验证范围 |
| --- | --- |
| 启动、卡顿、网络与资源 | [Android](docs/sdk-android.md) 和 [iOS](docs/sdk-ios.md) 原生 SDK 已发布。分别[验证宿主上报](docs/first-event.zh-CN.md)。 |
| Flutter 与 RN | [Flutter 1.12.1](https://pub.dev/packages/caliper_flutter/versions/1.12.1) 已发布，CocoaPods 还需本地原生 Pod。[RN 适配层](docs/sdk-react-native.md)随附件分发，需注册桥接。 |
| 符号化 | R8、Source Map、dSYM、DWARF 有[实现与测试](server/internal/symbolicator)，纳入 [CI](.github/workflows/ci.yml)。需要与应用构建匹配的符号文件。 |
| 功耗与业务操作 | 1.12.1 已有温控快照。[新功耗采集器](docs/power.md)、`beginAction` 和 `CaliperDownload` 为[源码预览](docs/impact.md)，待真机测量。 |
| SDK 开销 | [真机报告](benchmarks/REPORT.md)覆盖 v1.8.1。新采集器和 Flutter 仍需 Release 真机复测。 |

> *能力边界诚实说明*：服务端火焰图、堆 Dominator 跨版本 Diff、Android `CaliperCpuProfiler` 与 iOS `CaliperIOSCPUProfiler` 均已实装并纳入 CI；Dart VM / Hermes 自动 CPU 采样器与端侧可选 HPROF 自动裁剪采集规划在 v2.0，现阶段可通过 `CaliperExternalProbeBridge` 接入现有堆诊断探针。

## 真机开销记录（v1.8.1）

[历史报告](benchmarks/REPORT.md)保留了 iOS 最慢的一次启动。18 次测量中按最近秩计算的 P95 就是最大值。打开 SDK 后，P95 从 210.08 ms 增至 227.92 ms（+8.49%），超过 15 ms 和 1.5% 两项上限。当前版本需按[真机测量步骤](benchmarks/README.md)重新验证。

| 实测平台 / 组件 | 压测场景（Release OFF vs ON） | 实测增量结果 |
|---|---|---|
| **Android 真机（`vivo V2343A`，Android 14 / AOT）** | 20 轮冷启 + 15 轮滑动 + `TOTAL PSS` + APK | 冷启 **`+6.0 ms` P50（`-1 ms` P95）** · 掉帧 **`+0.00%`** · PSS **`+2.67 MiB`** · APK **`+28.0 KiB`** · 自崩溃 **`0 / 26`** |
| **iOS 真机（`iPhone 13 Pro Max`，120Hz ProMotion，`-O`）** | 18 轮冷启 + 3×3s 滑动 + `phys_footprint` + Mach-O | 冷启 `+3.98 ms` P50 · **`+17.84 ms` P95，超出目标** · 掉帧 **`+0.00%`** · 内存 **`+0.34 MiB`** · CPU **`+0.10%`** · 体积 **`+247.5 KiB`** · 自崩溃 **`0 / 20`** |
| **RN 适配层（`sdk-react-native`）** | 10 万次逻辑 API + 1 万次 LongTask | 单次 API **`42 ns`** · **`550×`** 过桥流量压缩 |
| **Go 单二进制服务端 + Chaos Lab E2E** | 99,996 条 Gzip WAL 回放 + 12 项全链路断言 | 吞吐 **`33,566 events/s`**（进程内 958k/s）· 版本对比 **`0.34–0.90 ms`** · 12 项 E2E **`~3.8 s`** |

> *诚实基准说明*：上方 Android（`vivo V2343A`）与 iOS（`iPhone 13 Pro Max`）物理真机数据在 `v1.8.1` Release 包实测得到。`caliper_flutter`（[`demo-app/flutter-sample`](demo-app/flutter-sample/README.md)）及 `v1.12` 新采集器（含按需打码线框捕获耗时 P50/P95，见 [`docs/roadmap-v1.12.md`](docs/roadmap-v1.12.md) `M4b-Bench`）坚持绝不估算，待真机执行后补充。

[四端能力对照](docs/sdk-capabilities.zh-CN.md) · [脱敏线框与 FOOM](docs/sdk-ios.md) · [Android 崩溃与 ANR](docs/sdk-android.md) · [OTLP 与追踪上下文](docs/architecture.md)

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

<a id="控制台截图"></a>

<details>
<summary>控制台截图</summary>

<a href="https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=memory"><img src="docs/assets/console-overview-zh-dark.png" alt="Caliper 图片缓存引用链、三个版本的保留内存和每日性能趋势" width="100%" /></a>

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

</details>

## 文档中心

| 文档 | 内容概览 |
|---|---|
| [SDK 能力矩阵](docs/sdk-capabilities.zh-CN.md) | 平台覆盖、原生依赖与预览限制 |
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

## 开源协议

再分发前请核对[仓库许可文本](LICENSE)与 [1.12.1 发布包中的许可差异](docs/sdk-publishing.md#distribution-record-for-1121)。
