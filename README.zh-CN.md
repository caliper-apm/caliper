<div align="center">

# Caliper APM

**开源、可自托管的移动端性能监控平台，支持 Android、iOS、Flutter 和 React Native**

找出哪个版本拖慢了启动，从崩溃堆栈定位到源码行，再用灰度数据判断修复后能否继续放量。

[![CI](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/ci.yml)
[![Docker E2E](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml/badge.svg)](https://github.com/caliper-apm/caliper/actions/workflows/docker-e2e.yml)
[![Release](https://img.shields.io/github/v/release/caliper-apm/caliper)](https://github.com/caliper-apm/caliper/releases)
[![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

[English](README.md) · **简体中文** · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Deutsch](README.de.md)

**[打开在线演示](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=overview)** · [本地运行](#quickstart) · [发布门禁](#release-gate) · [接入 SDK](#sdks) · [采集开销](#benchmarks) · [MCP](docs/mcp.md)

[![Caliper 控制台中的 Android 冷启动趋势，1.1.0 发布后耗时上升，1.2.0 发布后回落](docs/assets/console-overview-zh-dark.png)](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=overview)

_在线演示使用 14 天模拟流量生成的只读快照，无需账号或真机。_

[崩溃与异常](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=stability) · [启动与流畅度](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=fluency) · [网络与资源](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=resources) · [深度诊断](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=diagnostics)

</div>

> **试着排查一次崩溃。** 在[崩溃与异常](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=stability)中点开 `OutOfMemoryError in FeedImageDecoder.decodeSync`，查看「面包屑轨迹」。快速滑过 18 张高清图后，出现了 `RUNNING_CRITICAL` 内存告警。打开「会话时间线」可以继续追查崩溃前后的事件。

<a name="quickstart"></a>

## 在本地运行演示

下文示例基于 `main` 分支，包含最新发布标签之后的改动。Docker Compose 会启动 Go 服务、Web 控制台和示例 API。导入程序先上传符号文件，再通过 SDK 使用的采集接口写入约 3 万条模拟事件。

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
docker compose up --build
```

请在可信网络中运行，演示环境的 `8080` 和 `8090` 端口默认不要求认证。等 `caliper-seed` 以退出码 `0` 结束后，打开[本地控制台](http://127.0.0.1:8080/?lang=zh&theme=dark)。运行 `docker compose down` 可停止服务并保留数据卷。

<details>
<summary>从源码运行，需安装 Go 1.23+、Node.js 22.12+ 和 npm</summary>

克隆仓库后，跳过上面的 Compose 命令，在仓库根目录执行下方脚本。等脚本打印地址后，打开[本地控制台](http://127.0.0.1:8080/?lang=zh&theme=dark)。按 Ctrl+C 停止服务。

```bash
./scripts/dev-quickstart.sh
```

</details>

<a name="release-gate"></a>

## 冷启动明显变慢，为什么门禁显示 GATED？

在 **Android → 应用大盘** 的版本对比区，先选 `1.0.0` 和 `1.1.0`，展开「查看判定依据」。再把基线改为 `1.1.0`，对比 `1.2.0`。下面是一次全新本地演示的结果。

| Android 演示数据 | `1.0.0` | `1.1.0` | `1.2.0` |
| --- | ---: | ---: | ---: |
| 冷启动 P90 | 993 ms | 1,368 ms | 954 ms |
| 冷启动次数 | 1,109 | 743 | 645 |
| 上报冷启动的独立安装数 | 87 | 65 | 39 |
| 版本总独立安装数 | 96 | 69 | 43 |

`1.1.0` 的 **743 次冷启动只来自 65 个独立安装**。默认门禁要求每项指标在两个版本中各有至少 100 次观测，且各自覆盖至少 100 个独立安装。两次对比都返回 `GATED`，暂不评分。在同一台设备上重复启动，无法补足独立安装数。

保持演示服务运行，在第二个终端进入仓库根目录，复现第一次对比。

```bash
docker compose exec -T caliper caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

<details>
<summary>用源码构建 CLI 并执行同一项检查</summary>

```bash
(cd server && go build -o bin/caliper-gate ./cmd/caliper-gate)
server/bin/caliper-gate \
  --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --format text
```

</details>

预期输出包含 `verdict=gated score=withheld` 和 `insufficient_distinct_installs`，退出码为 `3`。CLI 默认检查 14 项必需指标。把输出格式改为 `--format json`，即可查看两组的 `distinct_installs.startup`。

| 退出码 | 接下来怎么做 |
| --- | --- |
| `0` · `PASS` | 核对应用和版本，确认结果为 `pass` 后再放量。 |
| `2` · `BLOCK` | 排查已确认的回归或触发的阻断规则。 |
| `3` · `GATED` | 补充样本，或核对构建、采样策略和指标口径是否可比。 |
| `1` | 检查命令参数、服务连接和返回内容。 |

在 CI 中使用 [GitHub Action](packages/github-action/release-gate/action.yml) 时，保持 `allow-gated` 关闭。指标阈值、关键场景和升级顺序见[采集与发布门禁指南](docs/release-safety.md)。

<a name="sdks"></a>

## 接入自己的应用

原生 SDK 可独立使用。Flutter 和 React Native 页面可以与原生宿主共用同一条会话时间线。上传符号文件时，请核对应用、平台、环境、版本和构建号。

| 接入指南 | 接入后先验证什么 | 符号文件 |
| --- | --- | --- |
| [Android](docs/sdk-android.md) | 结合 `FrameMetrics` 检查主线程慢消息发生时的卡顿。 | R8 / NDK |
| [iOS](docs/sdk-ios.md) | 对照 `CADisplayLink` 和 Watchdog 堆栈定位主线程阻塞。 | dSYM |
| [Flutter](docs/sdk-flutter.md) | 用[示例应用](demo-app/flutter-sample/README.md) 区分 UI 线程和光栅线程卡顿。 | Dart AOT DWARF |
| [React Native](docs/sdk-react-native.md) | 将 JS 长任务与同一时段的原生帧数据对齐。 | Hermes Source Map |

分别标记页面首帧（TTID）和主要内容就绪（TTFD）。没有上报 TTFD 时，控制台保留缺失状态。业务请求成败需单独上报，DNS、TCP、TLS 等阶段耗时用于定位网络瓶颈。

<details>
<summary>查看会话、调用链与页面诊断截图</summary>

| 会话时间线 | Span 调用瀑布图 |
| --- | --- |
| ![会话时间线](docs/assets/console-session-timeline-dark.png) | ![Span 调用瀑布图](docs/assets/console-span-waterfall-dark.png) |
| 页面加载与 TTFD 覆盖率 | 脱敏崩溃线框图 |
| ![页面加载与 TTFD 覆盖率](docs/assets/console-screen-load-dark.png) | ![脱敏崩溃线框图](docs/assets/console-masked-artifact-dark.png) |

脱敏线框图默认关闭。查询会话和布局需要相应权限，并填写审计原因。

</details>

## 部署与工具集成

- **[自托管](docs/self-hosting.md)** · 单机可用内嵌预写日志。集群可通过 Helm 部署，使用 ClickHouse、PostgreSQL 和对象存储。升级时先更新存储和服务端，再更新控制台、CLI 和 SDK。
- **[架构](docs/architecture.md)** · 通过 OTLP 接收链路和日志，导出链路和指标。告警可发往飞书、Slack、Discord 或 HTTP Webhook。
- **[MCP](docs/mcp.md)** · 通过 HTTP 或标准输入输出调用 24 个只读工具，查询同一套发布门禁、崩溃和会话数据。

<a name="benchmarks"></a>

## SDK 的采集开销有多大？

[历史真机报告](benchmarks/REPORT.md) 对应 `v1.8.1`。[Android 模拟器对照实验](benchmarks/android-emulator.md) 中，启用优化后的 SDK 后，按单核计算的平均 CPU 使用率比关闭时高 **0.34 个百分点**，两轮冷启动 P95 增量均超过 15 ms 目标。**[v1.12 的 Android 和 iOS 真机 Release 验收](docs/roadmap-v1.12.md)仍待完成。**

---

[指标口径](spec/metrics-contract.md) · [会话协议](spec/session-context-contract.md) · [与 Measure.sh 对比](docs/competitive/measure-sh.md) · [更新日志](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [Apache 2.0](LICENSE)
