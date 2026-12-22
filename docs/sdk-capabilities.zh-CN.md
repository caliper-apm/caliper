# 移动端核心能力全景

[首页](../README.zh-CN.md) · [English](sdk-capabilities.md)

Android 和 iOS 可以独立使用。Flutter 与 React Native 复用原生客户端。请先核对[安装方式与验证范围](../README.zh-CN.md#sdk-status)。

| 监控与诊断维度 | Android SDK（Kotlin + C++ NDK · **零 RN/Flutter 依赖**） | iOS SDK（Swift SPM + `8.4 KiB` 纯 C/Mach · **零 RN/Flutter 依赖**） | Flutter 适配层（`caliper_flutter` · **CocoaPods + SwiftPM 双支持 · 零三方 Dart 依赖**） | React Native 适配层（可选 TS） |
|---|---|---|---|---|
| **启动 & 页面加载（`TTID`/`TTFD`）** | 三阶段 `cold` + 独立 `warm`/`hot` 分布 + 自动 Activity/手动 `screen_load`（`TTID` + 非插补 `TTFD`） | 三阶段 `cold` + 独立 `warm`/`hot` 分布 + `startScreenLoad`（`TTID`/`TTFD`、30s 超时） | 纯 Flutter & Add-to-App 冷启 + `CaliperNavigatorObserver` 自动 `TTID` + 显式 `reportFullyDrawn` `TTFD` | 挂载原生冷启；`CaliperScreenLoadTracker`（`TTID`/可选 `TTFD`）与多阶段业务链路 |
| **排障上下文 & W3C Span** | 原生 UUIDv4 `session_id`、200 条/32 KiB 脱敏面包屑、`startSpan()` + 按 Span 聚合 P50–P99、默认关闭按需 `View` 打码线框 PNG & 布局树 | 原生 UUIDv4 `session_id`、200 条/32 KiB 面包屑、`startSpan()` + 按 Span 聚合 P50–P99、默认关闭按需 `UIWindow` 线框 PNG & 布局树 | 共享原生 `session_id`；200 条面包屑、`startSpan()`、默认关闭按需 `Element` 线框 PNG & 布局树桥接至原生队列 | 共享原生 `session_id`；200 条面包屑、`startSpan()` + Checkpoint 与原生桥接透传 |
| **流畅度 & 卡顿** | 后台 `FrameMetrics`（API 31+ `DEADLINE` 与 API 26–30 严格隔离）、零帧隔离、`Looper` 慢派发与 20 条历史、`CaliperWatchdog` | `CADisplayLink`（120Hz ProMotion）、后台 Mach `thread_suspend` + `vm_read_overwrite` 抓真主线程栈（零自死锁） | `SchedulerBinding.addTimingsCallback`（`flutter_frame_timings` 与原生隔离），`max(build, raster)` + **UI vs Raster** 卡顿拆解 | JS Event-Loop `LongTask` 窗口聚合，与原生流畅度同窗归因 |
| **崩溃 / ANR / FOOM** | 链式 Java + NDK `libcaliper_native.so`（**零 `libc++_shared.so`**、`sigaltstack` + `SIGQUIT` ANR 透传）+ API 30+ `ApplicationExitInfo` | 纯 C Mach Exception + `sigaltstack` + **9 分支 FOOM 前台 OOM 状态机** + `MetricKit` 调用栈解析 | `FlutterError.onError` + `PlatformDispatcher.onError`（混淆 AOT & 符号栈）+ 100% 复用原生 NDK/Mach/ANR/FOOM | 未处理 JS / Hermes 异常，服务端自动 Hermes `SourceMap v3` 还原 |
| **网络 & 全链路追踪** | `OkHttp` 5 阶段瀑布 + 白名单 W3C `traceparent` + **Gradle ASM9 无侵入织入** | `CaliperAutoURLSessionDelegate` 透传代理（兼容 SSL Pinning）+ `URLSessionTaskMetrics` + W3C `traceparent` | `dart:io` `CaliperHttpOverrides`（`Dio`/`http`/`Image.network`）5 域分母 + W3C `traceparent`（**~500× 压缩**） | `wrapFetchForDenominator` 5 域分母（`42 ns`，**550× 过桥压缩**） |
| **CPU 采样、探针与构建插件** | `CaliperCpuProfiler`、`/proc` PSS/CPU、温控、磁盘审计、WebView 白屏/FCP、`@CaliperTrace`、Gradle 插件（实测 AGP 8.7 + R8 8.7） | `CaliperIOSCPUProfiler`、`phys_footprint`、温控、磁盘审计、`WKWebView` 探针、SwiftUI `.caliperScene()`、Fastlane `.dSYM` & IPA 体积 | `CaliperNavigatorObserver` 路由场景、`startJourney()`、`--split-debug-info` 批量上传（纯 Go **Dart AOT DWARF**） | `recordCustomJourney`、`caliper-symbols` 上传 Hermes `.map` |

## 分发与限制

[Android](sdk-android.md) 通过 Maven Central 分发，[iOS](sdk-ios.md) 使用 SwiftPM，[Flutter](sdk-flutter.md) 从 pub.dev 获取，[React Native](sdk-react-native.md) 使用发布附件。[操作接口](impact.md)和[新增功耗采集器](power.md)需要源码构建。[真机报告](../benchmarks/REPORT.md)仅适用于标注的构建。
