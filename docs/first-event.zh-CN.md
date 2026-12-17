# 让 Caliper 收到第一条 SDK 事件

[English](first-event.md) · [回到首页](../README.zh-CN.md) · [只看在线演示](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark)

**成功标志**　接入页从“等待首条上报”变为“✓ 已收到事件”。下面的服务启动时没有演示数据，只按应用 ID、平台和 `dev` 环境统计已入库事件。仅注册版本或上传符号不会触发成功提示。

**试接反馈**　[告诉我们有没有收到事件](https://github.com/caliper-apm/caliper/discussions/1)。一行写清平台、示例或自己的项目、耗时或卡住的步骤即可。讨论区是公开的，请省略应用 ID、密钥和日志。

## 1. 启动一个空的本地服务

需要 Bash、Go 1.23+、Node.js 22.13+ 和 npm。在仓库根目录运行，首次构建需要联网。保持这个终端运行。

```bash
./scripts/first-event.sh
```

打开 [Android 接入页](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=zh) 或 [iOS 接入页](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=zh)。应看到 `dev.caliper.first`、`dev`、采样率 `100%`。以下示例任选一个，在第二个终端从仓库根目录运行。

## 2. 发送事件

### Android 调试应用

准备 JDK 17 或 21、Gradle 8.11.1、Android SDK 35、`adb` 及一台 API 26+ 模拟器或已授权的 USB 设备。[示例](../examples/first-event/android)从 Maven Central 下载 `1.12.1`。只有 debug 构建会安装 SDK 并允许访问本机 HTTP。

```bash
adb reverse tcp:8088 tcp:8088
gradle -p examples/first-event/android installDebug
adb shell am start -W -n dev.caliper.first/.FirstActivity
```

保持前台约 20 秒。也可以在 Android Studio 中打开 `examples/first-event/android` 并运行 debug 构建，同样需要端口反向转发。有多台设备时，先用 `adb devices` 确认目标，可通过 `ANDROID_SERIAL` 选择设备。再次验证冷启动前可执行 `adb shell am force-stop dev.caliper.first`。

### Swift 上报示例

在装有 Swift 5.10+ 的 macOS 13+ 上运行。SwiftPM 从仓库的 `1.12.1` 标签加载 `CaliperSDK`。

```bash
swift run --package-path examples/first-event/swift FirstEvent
```

控制台输出 `accepted 1` 时，切换到 iOS 接入页。[这个命令行示例](../examples/first-event/swift)验证策略拉取、启动事件和 HTTP 回执。它在 macOS 上运行，每次创建独立的临时安装，不能用于衡量 iPhone 启动性能。接入 UIKit 或 SwiftUI 请看 [iOS 指南](sdk-ios.md)。

## 3. 确认数据并接入自己的应用

看到「已收到事件」后，点击 **查看启动样本**。检查成功启动次数，再看启动耗时分布。只有一条样本时，P90 暂时留空。Flutter 和 React Native 项目还可对照[跨端演示](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tour=flutter)，确认技术栈筛选位置。

展开 **接入自检**，核对所选应用、平台在 `dev` 中收到的渲染帧、带栈窗口、完全展示、业务旅程和网络数据。**策略关闭** 时，点击 **查看采样策略** 核对开关。例如，100% 采样仍需单独启用 `custom_scene` 才能记录业务旅程。保存后等待设备续租，重新触发操作，再点 **重新检查**。**未观察到** 只说明尚无对应记录，单次掉帧也未必有同窗口堆栈。历史计数覆盖所有版本和安装。

页面等待期间每 2.5 秒检查一次。也可以直接查看 `event_count`，iOS 请把 `android` 换为 `ios`。

```bash
curl -fsS 'http://127.0.0.1:8088/v1/releases?app_id=dev.caliper.first&env=dev&platform=android'
```

| 现象 | 处理方法 |
| --- | --- |
| 一直在等待 | 核对终端给出的链接和 SDK 的应用 ID、平台、`env=dev`。Android 检查 `adb reverse --list`、网络权限和[仅调试构建使用的网络配置](../examples/first-event/android/src/debug/res/xml/caliper_debug.xml)。 |
| 服务不可达 | 运行 `curl -fsS http://127.0.0.1:8088/healthz`。在线 Demo 和 `8080` 的回放服务与此服务相互独立。 |
| 已收到事件，P90 仍显示横线 | 单次上报只能验证通路。分位数和发布门禁仍需满足[样本与可比性要求](release-safety.md)。 |

切换到自己的应用时，先用 Ctrl+C 停止示例服务，再执行 `./scripts/first-event.sh com.example.shop`。把参数换成实际的 debug 应用 ID，打开终端打印的新链接。按 [Android](sdk-android.md) 或 [iOS](sdk-ios.md) 指南设置同一 ID、`env=dev` 和稳定的随机安装标识。也可接入 [Flutter](sdk-flutter.md) 或 [React Native](sdk-react-native.md)。

**隔离范围**　服务只监听回环地址，指定应用的 Android 和 iOS 在 `dev` 下使用 5 分钟策略租约，每个安装 24 小时限 500 条。其他应用及生产默认采样率仍为 3%。Ctrl+C 会清除本次服务端内存数据，客户端队列独立保留。Android 可通过 `adb reverse --remove tcp:8088` 撤销转发。真机或生产部署应使用设备可访问的 HTTPS 服务和独立的采集策略，参见[自托管指南](self-hosting.md)。

<a id="heap-probe"></a>

## 可选实验　哪条引用链留住了图片缓存？

在 macOS 上保持第 1 步的 `./scripts/first-event.sh` 运行，沿用默认的 `dev.caliper.first`。从仓库根目录执行以下命令。

```bash
swift run --package-path examples/first-event/swift HeapProbe
```

[示例源码](../examples/first-event/swift/Sources/HeapProbe/main.swift)用两份模拟探针摘要调用已发布 Swift SDK 的 `CaliperExternalProbeBridge`。终端会打印两次 `accepted 1`，并自动核对服务端的差值和引用链。示例只在本机为每个版本授权一条堆事件，不会启动堆扫描或修改服务端策略。

打开[本地深度诊断](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&tab=diagnostics&lang=zh)，找到 `ImageCache`。从 `1.0` 到 `1.1`，缓存保留的内存从 8 MiB 增到 32 MiB。展开「查看候选版引用链」，可见 `AppRoot → GridController → ImageCache`。增长 24 MiB 触发了泄漏嫌疑提示。实际排查时，还应确认离开页面并清理缓存后，这条引用链是否仍存在。

**接入自己的探针**　使用已接入应用的客户端，在采集策略中启用 `heap_snapshot`，保留 `bypassSampling: false`。将探针输出转换为 KiB、实例数和经过审核的类名。仅当探针实际提供引用链时才填写 `retainerPath`，否则传 `nil`。不要上传原始堆、对象内容或用户文本。示例中的固定路径、测试租约和预期差值仅供本地验证。[Android 桥接入口](../packages/sdk-android/caliper-core/src/main/kotlin/io/caliper/apm/CaliperExternalProbeBridge.kt)支持同样的摘要字段。
