# 功耗与发热分析

[Android 后台活动](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=power) · [iOS 系统报告](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&platform=ios&tab=power&scene=metrickit) · [MCP 排查示例](#mcp) · [English summary](#english)

用户说「退出页面以后手机还在发热」，可以先看应用退到后台之后，进程 CPU、网络和定位活动是否回落。再固定版本、场景、机型和系统，核对同一范围内的热状态与整机掉电。后台保留最后一个场景名，页面标签只能缩小排查范围，无法证明页面代码一直在执行。

![后台场景、整机掉电趋势和进程资源占用](assets/console-power-zh-dark.png)

## 两端能看到什么

| 观测项 | Android | iOS |
| --- | --- | --- |
| 热状态 | 系统热等级和可用时的电池温度 | 系统热等级，含 `serious` 和 `critical` |
| 整机电量 | 剩余百分比，设备支持时另有电荷计数器 | 宿主启用电池监控后可读百分比和供电状态 |
| 进程与场景 | 进程 CPU 时间、前后台和 Activity，可自定义场景 | 进程 CPU 时间、物理内存占用、应用生命周期和自定义场景 |
| 网络 | 应用 UID 收发字节，可能涉及多个进程 | 接入的 URLSession 任务或应用主动记录的字节 |
| 持续活动 | 宿主标记应用持有唤醒锁和使用定位的时段 | 宿主标记定位时段。MetricKit 另有后台定位、音频和运行时长 |
| 系统报告 | 无 MetricKit 数据 | 可选应用级 CPU、GPU、前后台运行时长、Wi-Fi 与蜂窝流量 |

**发布状态**　新服务端和看板支持 `power_window`。Android 和 iOS 新采集器是默认关闭的源码预览，尚未随 Maven 或 SwiftPM 发版。请在隔离的调试项目中使用同一版本的服务端和 SDK 源码。设备开销门槛见[真机基准](../benchmarks/REPORT.md)。旧版本的基准数据不能代表新采集器。

先在自托管控制台的「版本、符号与告警」中选择应用、平台与环境。在原采样策略上勾选 `power_window`，保留其他已用采集器，确认采样比例、租约和配额后保存。确保客户端已取得该策略。在线 Demo 只读，无法接收自己的事件。

<a id="android"></a>

## Android 接入

沿用 [Android 安装步骤](sdk-android.md)，将依赖切换到本仓库的 `caliper-android` 和 `caliper-core` 模块。在 `Application.onCreate` 安装一次并保存监控对象。

```kotlin
import io.caliper.apm.android.CaliperAndroidAgent
import io.caliper.apm.android.CaliperPowerMonitor

// Application property
private var power: CaliperPowerMonitor? = null

// In onCreate, with the app's existing config
val client = CaliperAndroidAgent.install(this, config)
power = CaliperPowerMonitor.start(this, client)
```

Activity 前后台自动划分窗口。单 Activity、多路由应用可以在路由变化时调用 `power?.enterScene("home_feed")`。场景名使用固定业务名称，避免用户标识、文件路径和 URL。调用 `power?.checkpoint()` 可结束当前窗口。测试结束时可调用 `power?.close()`。

如果应用已管理唤醒锁或定位，在开始跟踪时和每次状态改变时分别调用 `power?.setWakeLockActive(anyHeld)`、`power?.setLocationActive(anyActive)`。有多个任务时传入「是否至少有一个活跃」的汇总值。初始状态为关闭时也要传 `false`。SDK 不申请定位权限，不获取经纬度，也不会持有唤醒锁。

<a id="ios"></a>

## iOS 接入

使用 [SwiftPM 本地源码包](sdk-ios.md)。在主执行器上保存 `CaliperPowerObserver`，随业务路由更新场景。下例在已有 `CaliperConfig` 的应用中启用可选的 MetricKit 汇总报告。

```swift
import UIKit
import CaliperSDK

@MainActor
final class AppPower {
    let observer: CaliperPowerObserver
    let session: URLSession

    init(config: CaliperConfig) {
        let client = CaliperIOSAgent.install(
            config: config,
            options: CaliperIOSAgentOptions(enableMetricKit: true, enableMetricKitPower: true)
        )
        // Only when the app explicitly opts into device battery readings.
        UIDevice.current.isBatteryMonitoringEnabled = true
        observer = CaliperPowerObserver(client: client, scene: "home_feed")
        session = CaliperAutoURLSessionDelegate.makeSession(
            client: client, powerMonitor: observer.monitor
        ).0
    }
}
```

- 由宿主决定是否启用电池监控。不启用时仍能观察 CPU 和系统热状态。使用 `observer.enterScene("reader")`、`observer.checkpoint()` 和 `observer.monitor.setLocationActive(anyActive)` 记录边界。
- 使用上面的 `session` 时，SDK 从 [URLSession 事务](https://developer.apple.com/documentation/foundation/urlsessiontasktransactionmetrics)汇总已知收发字节，按任务结束时的窗口入账。其他网络栈可调用 `observer.monitor.recordNetworkBytes(count)`，同一次传输只记录一次。没有上报字节的窗口不充当零流量。两端统计范围不同。
- [MetricKit](https://developer.apple.com/documentation/metrickit/mxmetricpayload) 报告独立于页面窗口。SDK 按报告结束时间上报，跳过跨版本、无法匹配当前构建、周期无效或缺少指标的报告。每项均值使用包含该项的报告数。后台音频和定位可能重叠。系统报告有延迟，覆盖范围取决于系统交付和当时的采样策略。
- 进程存活时使用[包含休眠时间的连续时钟](https://developer.apple.com/documentation/kernel/1646199-mach_continuous_time)计算间隔。系统挂起或终止应用可能使电源切换无法被观察到，或使最后一个窗口缺失。没有跨进程拼接。

## 如何读数

- 业务场景切换、前后台切换和主动检查点会结束窗口。稳定前台约每 10 分钟检查一次，后台不设置采样定时器。切换到后台前后记录的掉电属于整台设备。进程 CPU 则来自应用进程，按单核计算，多核并行时可能超过 100%。
- 整机掉电速度用每小时下降的电量百分点 `pp/h` 表示。计算方式为 `Σ(起点百分比 − 终点百分比) × 3,600,000 / Σ有效毫秒`。只纳入 5 分钟至 24 小时、同一供电状态为电池、电量双端已知且没有上升的窗口。分辨率较低的电量计会出现连续零变化。请看长时间趋势。
- Android [电荷计数器](https://developer.android.com/reference/android/os/BatteryManager#BATTERY_PROPERTY_CHARGE_COUNTER)使用微安时，下降量单独折算为 `mAh/h`。缺失或回升时不计算。严禁用整机电量下降估算某个页面独占的毫安时或瓦数。
- 高热样本统计系统严重及以上热等级或 Android 电池温度 ≥42 °C 的观测次数。每个窗口至多计一次。次数不能换算成高热持续时长。温控快照没有时间分母。
- 页面速率至少需要 10 个对应读数。后台异常提示还要求该指标累计观测 ≥5 分钟，按版本、策略和场景分别检查 CPU ≥5%、网络 ≥256 KiB/min、唤醒锁 ≥6 s/min 或定位 ≥10 s/min。这些是排查阈值，不能代替系统诊断或发布判定。
- 旧版 `device_thermal_state` 在新写入或原始日志重放时转换为未分类快照。仅保留明确上报的温度、电量、热告警和内存。历史压缩汇总或已存 ClickHouse 业务行没有完整原始读数，控制台会从业务耗时中移除，无法倒推出掉电。

自托管服务可用 `GET /v1/analytics/power` 查询。平台、版本、日期、技术栈、机型、系统和场景沿用全局筛选。返回按 UTC 日期、状态、版本、场景与策略分组的累加值。只合并同口径的分子与分母。`system_report` 永远单独查看。

<a id="mcp"></a>

## 用 MCP 排查一次后台回归

打开[在线 MCP 示例](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=mcp)，展开查询结果，也可以在本地运行以下命令。脚本只读，直接调用采集服务的 MCP 工具，无需大模型或外部服务。

```bash
./scripts/dev-quickstart.sh
```

在另一个终端执行以下查询。有鉴权时通过环境变量 `CALIPER_API_KEY` 提供密钥，远程地址用 `--server` 指定。

```bash
node scripts/investigate-power.mjs --platform android
node scripts/investigate-power.mjs --platform ios
node scripts/investigate-power.mjs --platform android --scene home_feed
```

也可让[已连接本机 MCP 的助手](../README.zh-CN.md)执行同一调查。

> 对比 dev.caliper.demo 的 Android 1.0.0、1.1.0 和 1.2.0。用 caliper_resource_report 开启 include_power，列出后台 CPU、网络、唤醒锁和设备掉电的有效样本。再用 caliper_network_report 和 caliper_fluency_report 核对整体业务失败和各帧算法的表现。哪些线索值得先查？哪些结论仍需真机对照？

下面是 14 天模拟数据的 MCP 返回值换算结果。`background` 只含后台窗口，`full_scope` 的网络和帧报告覆盖整个查询范围。

| Android | 有效掉电窗口 / 后台窗口 | 整机掉电 pp/h | 进程 CPU | KiB/min | 持锁 s/min |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1.0.0 | 192 / 208 | 0.64 | 0.82% | 16.60 | 0.04 |
| 1.1.0 | 125 / 139 | 4.54 | 8.32% | 468.75 | 7.60 |
| 1.2.0 | 105 / 116 | 0.60 | 0.82% | 16.60 | 0.04 |

问题版排除 14 个外接电源窗口后，掉电观测共 2,500 分钟。同期后台 CPU、传输量与持锁时长都增加。先检查退到后台后仍存活的下载、重试和定时任务，再按场景缩小范围。三个指标同时上升仍不足以断言哪一个导致掉电。应在同一真机固定网络、亮度、环境温度和操作序列，分别关闭可疑任务再复测。iOS 还可独立核对 MetricKit 的后台运行时间，三个版本每份报告平均为 4.48、17.60 和 4.54 分钟。

<a id="english"></a>

## English summary

The source preview needs a local SDK build and the `power_window` policy. Use the [Android](#android) or [iOS](#ios) snippets above. The new monitors await physical device overhead measurements before publication. Device discharge covers all activity on the device. Compare process CPU and network coverage separately. Charging, mixed, unknown, short and increasing battery readings are excluded from percentage loss. MetricKit periods stay separate from scene windows and use one denominator per counter. Run the [MCP commands](#mcp) against a local replay to reproduce the example.
