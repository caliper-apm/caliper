# iOS 离线队列里有一份坏文件，新启动还能上报吗？

[运行 iPhone 模拟器示例](first-event.zh-CN.md#ios) · [Swift 接入指南](sdk-ios.md) · [回归测试源码](../packages/sdk-ios/Tests/CaliperSDKTests/OfflineDeliveryTests.swift)

一个用户断网时启动了应用，SDK 将事件暂存到磁盘。下次启动，网络恢复了，但队首的 JSON 文件只剩下一个左花括号。新启动事件已经在内存里。现在调用一次 `flush()`，你希望收到几条事件？

## 一份损坏文件如何影响整条队列

旧实现会先取出内存里的事件，然后按顺序读取磁盘批次，最后发送新事件。解析本地 JSON 和等待 HTTP 回执共用一个错误处理分支。解析队首失败时，客户端会把内存中的新事件写回磁盘，保留坏文件并提前返回。下次调用又从同一个文件开始，连续失败还会触发熔断。

可以在安装完整 Xcode 的 Mac 上从仓库根目录执行以下测试。测试使用独立临时目录和仅对测试会话生效的 `URLProtocol`，不需要外网或生产数据。

```bash
swift test --package-path packages/sdk-ios --filter OfflineDeliveryTests
```

| 实验 | 准备的输入 | 检查结果 |
| --- | --- | --- |
| 本地损坏 | 一份截断 JSON、一份空事件数组、一批可用缓存和一次新启动 | 有效事件成功送达 2 条，`corruptBatches` 增加 2，磁盘剩余 0 批 |
| 服务端回执异常 | 一批有效缓存和一次新启动，第一次 HTTP 200 只返回 `{}` | 首次保留 2 批，`invalidReceipts` 增加 1。换用有效回执重试，送达 2 条 |

[修复后的投递逻辑](../packages/sdk-ios/Sources/CaliperSDK/CaliperClient.swift)只丢弃已成功读出且无法解析、缺失有效事件数组或批次大小越界的本地文件。无法读取的文件留待下次尝试。服务端返回的三项计数必须与发送条数匹配。统计里的 `corruptBatches` 按文件计数，无法从坏文件推断丢失了多少条事件。

## 离线队列要在启动时创建吗？

旧代码在安装 SDK 时就创建状态目录、离线队列目录和诊断附件目录。没有离线数据、没有启用附件采集的应用也会执行这些文件系统操作。现在由写入方在需要时创建相应目录。崩溃处理器和异常退出检测器仍然会为自己的持久化需求准备目录。

[目录回归测试](../packages/sdk-ios/Tests/CaliperSDKTests/ProductionModulesTests.swift)关闭自动刷新和其他采集器，避免后台写入影响断言。初始化后不应有新目录。把启动事件写入离线队列后，队列目录应出现。首次写入附件后，附件目录应出现且只能读回一条记录。

```bash
swift test --package-path packages/sdk-ios --filter testInstallationDefersCreatingSpoolDirectoriesUntilFirstWrite
```

这个测试验证了创建目录的时机。要判断对启动速度的影响，还需要在真机 Release 包上比较开关 SDK 的结果。

## 再用 iPhone 模拟器验证真实网络

测试会话可以稳定复现错误。要检查 SwiftUI、Swift Package、策略和 HTTP 服务能否一起工作，请在第一个终端运行 `./scripts/first-event.sh`，在第二个终端运行 `./scripts/try-ios.sh`。前置条件见[首次接入](first-event.zh-CN.md)。

[SwiftUI 应用](../examples/first-event/ios/FirstEvent.swift)使用仓库内的本地 SDK，只在模拟器 Debug 构建启用。它在首屏出现时标记启动，等待 `startup` 策略，再请求上传。页面只在收到有效接受回执后显示 **Startup received**。脚本还会核对同一应用、同一环境、同一平台的启动成功计数增加。保持一次只运行一个同配置的发送端。

在 [iPhone 16 Pro 模拟器的实跑记录](https://github.com/caliper-apm/caliper/actions/runs/50810531185/job/156807208254)中，iOS 18.5 应用显示了下方回执，服务端同时记录了 `startup 0 → 1 (native)`。

<img src="assets/first-ios-receipt.png" width="224" alt="iOS 模拟器收到本地服务的启动回执">

| 观察到的现象 | 可以先查什么 |
| --- | --- |
| 等待策略 | 本机 8088 端口能否访问，策略中的应用 ID、`ios` 和 `dev` 是否一致 |
| HTTP 成功但页面没显示成功 | 对照 `deliveryStats()` 的 `accepted`、`rejected`、`invalidReceipts`，不要只看 HTTP 状态码 |
| 本地接收了启动，P90 仍为空 | 单条事件足以验证通路。做版本对比还需要更多独立安装和可比的采样策略 |

## 采用前要知道的边界

- 示例使用一个固定的合成安装标识，多次点击运行只代表同一个测试安装。真实项目应按安装生成并持久化随机标识。请勿将原始用户 ID、令牌、完整 URL 或输入内容写入面包屑。
- 示例关闭原生崩溃处理器、看门狗和资源监控，便于和宿主的现有监控分开验证。接收一条启动事件不能证明崩溃捕获、符号还原、撤回同意或真机开销已验收。
- 这些改动位于当前源码。`1.12.1` 标签中的 Swift SDK 没有这次离线修复和资源清单。旧版真机数据见[基准报告](../benchmarks/REPORT.md)，当前构建仍需在目标物理设备上比较 Release 包开关 SDK 的差值。
- Swift 包随附的[隐私清单](../packages/sdk-ios/Sources/CaliperSDK/PrivacyInfo.xcprivacy)列出两项用途。SDK 用系统运行时间计算应用内的时间差，按应用容器内文件的修改时间清理过期的崩溃上下文。Flutter 桥接层另有应用本地偏好设置声明。集成方还需核对实际启用的诊断数据、安装标识、可选账号标识和数据保留策略。请检查最终归档中的[隐私报告](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)。
