# Caliper 采集、诊断与发布门禁

适用于 `v1.12.1`。先升级服务端及存储，再部署控制台、CLI 和 SDK。历史真机数据不能用于本版本。生产放量前仍需核对 [M4b-Bench 和 M6b](roadmap-v1.12.md)。

## 哪些情况可以放量

部署流程只接受新版 CLI 的退出码 `0` 及对应版本的 `pass`。退出码 `2` 表示发现回归或触发明确的阻断规则，`3` 表示缺少可比证据，`1` 表示使用、连接或响应错误。保留的 `--allow-gated` 会把退出码 3 改成 0，仅供展示报告，部署任务不能启用。健康分只供参考，证据不足时返回 `score_valid=false` 和 `health_score=null`。

### 先复现演示的默认判定

从当前主分支的仓库根目录运行 `./scripts/dev-quickstart.sh`。在新终端分别传入两个候选版本。保留 `--adapter native`，与[演示中的原生版本案例](https://caliper-apm.github.io/caliper/?lang=zh&tour=release)一致。`1.1.0` 应返回 2，`1.2.0` 应返回 0。首日灰度限定到回放第 5 个 UTC 日结束，可在控制台切换到该阶段查看退出码 3。

```bash
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0
server/bin/caliper-gate --server http://127.0.0.1:8080 --app-id dev.caliper.demo \
  --platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.2.0
```

当前演示还包括独立的 Flutter 安装样本。用 `--adapter flutter` 可单独评估 Flutter。省略 `--adapter` 时，原生与 Flutter 的帧算法不可直接比较，`1.2.0` 返回 `GATED`，其他已确认的阻断项仍有优先级。线上快照的版本检查按平台、技术栈和时间窗口计算，不随列表的机型、系统和场景筛选而变化。

### 生产环境的附加要求

下例额外要求符号、机型分布和 `checkout` 业务场景的证据，演示数据不保证满足这些条件。从仓库根目录运行下列命令。按实际应用替换版本、日期和路由。启用认证时通过环境变量 `CALIPER_API_KEY` 配置有相应应用读取权限的凭据。

```bash
(cd server && go build -o bin/caliper-gate ./cmd/caliper-gate)
server/bin/caliper-gate --server http://127.0.0.1:8080 \
  --app-id dev.caliper.demo --platform android --env prod \
  --baseline 1.0.0 --candidate 1.1.0 --min-samples 100 \
  --require-symbols --require-device-mix --critical-scenes checkout --format json
```

同一门禁可通过 `POST /v1/analytics/release-gate` 或 `caliper_evaluate_gate` 调用。额外检查关键业务的逻辑成功率时，再运行一次单场景门禁，并要求两次均通过。

```json
{
  "app_id": "dev.caliper.demo",
  "platform": "android",
  "env": "prod",
  "adapter": "native",
  "baseline_version": "1.0.0",
  "candidate_version": "1.1.0",
  "scene": "checkout",
  "required_metrics": [
    "fluency_jank_rate_pct",
    "screen_ttfd_p90_ms",
    "screen_ttfd_coverage_pct",
    "network_api_success_rate_pct",
    "network_api_p90_ms"
  ],
  "require_device_mix": true,
  "require_symbol_bound": true
}
```

- 全局默认有 14 个必需指标。单场景默认检查卡顿率、TTFD P90 和 TTFD 覆盖率。`critical_scenes` 最多 12 个，与单个 `scene` 互斥。CLI 可用 `--scene checkout --required-metrics ...` 指定逗号分隔清单。
- 自定义清单只调整所需覆盖范围，其他有充分证据的回归仍会参与判定。已确认的回归优先于其他指标缺失。全局按场景扫描卡顿和内存，并在多场景检验中校正 FDR。指定的关键场景会单独评估。
- `--start-day-utc` 与 `--end-day-utc` 使用 YYYY-MM-DD，含首尾日。两组要使用相同时间范围、App、环境和平台。如使用框架筛选，两端传相同的 `adapter`。每个版本内构建必须唯一，版本间可以有不同的构建号。
- 每组每个指标默认至少需要 100 个观测和 100 个贡献该类数据的独立安装。跨天和跨场景用安装哈希求并集。调用次数、帧数和单台设备循环上报无法替代独立安装数。该下限不能消除同一安装内的所有统计相关性。
- 算法、内存口径、契约版本、策略 ID、采样率和分母须可比。不要复用同一策略 ID 表示不同的采集配置。历史快照缺少安装索引时，等待新窗口或从保留的源事件重建。ClickHouse 时间线保留 30 天，超出保留范围的统计与明细数量可能不匹配。
- 机型分布按安装计算总变差距离，即各机型占比差绝对值之和的一半。超过 **20 个百分点**，或只有一方具备有效机型数据时暂停判断。双方均未提供机型时默认警告，生产建议开启 `--require-device-mix`。该检查无法消除系统版本、地域、机型内性能差异。
- 候选版有基线窗口内未出现的同一致命指纹，影响 **至少 3 个独立安装** 时直接拦截。未满 3 个提示复核。此规则需要稳定性安装率证据可用。3 和 20 是本次选定的工程阈值，可用历史事故回放校准，不能解释为统计显著性。
- 符号绑定按应用、环境、平台、版本和构建号核对。绑定只说明有对应归档。上线前仍需用真实符号文件抽样还原具体源码行。

| 默认指标 | 退化幅度门槛 | 证据 |
|---|---|---|
| 冷启 P50、P90、P95、P99 | 分别增加 50、100、120、180 ms | 仅成功冷启动，排除暖、热启动 |
| 卡顿率 | 增加 0.5 个百分点 | 相同算法且有帧的窗口 |
| 平均 CPU、峰值内存 P90 | 分别增加 2 个百分点、16 MiB | CPU 用阈值，内存要求相同测量口径 |
| 逻辑请求成功率、P90 | 下降 0.5 个百分点、增加 50 ms | 需要 network_summary，传输瀑布无法提供业务成功分母 |
| 致命崩溃、ANR、Hang 受影响安装率 | 各增加 0.5 个百分点 | 每类安装去重，分母为窗口内有观测的安装 |
| 页面 TTFD P90、覆盖率 | 增加 100 ms、下降 5 个百分点 | 耗时只用真实 TTFD，覆盖率分母包含退出、超时及只报首帧的尝试 |

幅度门槛与检验结果共同决定统计回归，默认显著性水平 0.01。稳定性比率只描述已观测样本，不能外推全量 DAU。关闭稳定性采集、故障优先上报或采样差异会影响分母，放量前应验证两端策略和故障探针。新 SDK 将心跳超时、慢消息、SIGQUIT 等与 ANR 分开。旧客户端上报的泛化 ANR 无法追溯到具体来源，混用时需单独复核。

## SDK 接入与核对

通过 Android 或 iOS Agent 安装后，默认后台拉取并在租约有效期约 80% 时刷新策略。首次拉取前仅暂存一个首启样本，最多等 60 秒。常规事件要求有效租约、探针开关、确定性采样和 24 小时滑动额度同时满足。默认服务端策略为 3% 和每 24 小时 50 条。新工程调试可在独立测试环境设置 100% 采样和足够额度，并使用真实、稳定的安装标识及机型。

直接构造 `CaliperClient` 保留手动模式。原生宿主可传 `automaticallyRefreshPolicy = false` 或 Swift 的 `automaticallyRefreshPolicy: false`，此时由宿主维护 `applyLease` 和提交时机。托管模式用磁盘恢复额度，续租不会清空记录。磁盘写入异步合并，进程突停仍有丢失最近记录的风险。故障应急通道可跳过抽样和普通额度，托管模式已经收到的禁用或过期租约仍会阻止常规入队路径的应急上报。上次运行的崩溃补报独立处理。

### 路由和网络

Android 可把需上报内容就绪的 Activity 类名放入 `fullDisplayScreens`。Fragment、Compose 和单 Activity 路由可用以下方式。路由由业务层接管时，关闭对应 Activity 自动场景和自动页面追踪，避免双计。iOS 手动路由建议关闭 `autoInstrumentViewControllers`。首次渲染、主要内容可用、用户提前离开分别在对应回调中打点。

```kotlin
import io.caliper.apm.*
import io.caliper.apm.android.CaliperAndroidAgent

val checkout = CaliperAndroidAgent.beginRoute("checkout")
checkout?.markFirstFrame()      // 首帧回调
checkout?.reportFullyDrawn()    // 主要内容就绪回调
checkout?.abort()               // 离开回调，已完成的句柄不会再次结算
```

```swift
let checkout = CaliperIOSAgent.beginRoute("checkout")
checkout?.markFirstFrame()      // 首帧回调
checkout?.reportFullyDrawn()    // 主要内容就绪回调
checkout?.abort()               // 离开回调
```

在业务网络层收集最终结果，每个逻辑调用在重试完成后只计一次，按场景和连续前台窗口在后台提交一次。示例中的 2 条调用有 1 条业务失败，预期成功率为 50%。不要与同一调用的 RN 或 Flutter 摘要重复上报。

```kotlin
client.recordLogicalCalls(listOf(LogicalCall(200.0), LogicalCall(80.0, CallFailure.BUSINESS)),
    windowDurationMs = 1000, scene = "checkout")
```

```swift
client.recordLogicalCalls([LogicalCall(durationMS: 200), LogicalCall(durationMS: 80, failure: .business)],
                          windowDurationMS: 1000, scene: "checkout")
```

错误域支持 HTTP、业务、解析、网络、超时。HTTP 200 的业务失败由调用方判定。耗时桶合计须等于调用数。原生帧按场景、前后台和约 120 秒边界结算，服务端只接受最长 300 秒的窗口。零帧保留缺失语义。

### 交付与诊断

- 托管模式普通入队触发约 15 秒的合并提交，前后台回调可提前提交。通过 `client.deliveryStats()` 查看进程内接收、重复、拒绝、丢弃、策略拒绝、过期、无效回执、刷新失败和磁盘淘汰批数。过期是拒绝的子集。事件数和批次数不能直接相加。断网时离线队列有容量上限。
- HTTP 202 仍需核对 `accepted + duplicates + rejected`。有效部分拒收是终态，缺失或不一致的回执不能记成功。老 Android 离线批次可能缺少预期条数。已有事件 ID 用于补报去重。回执只有汇总计数，无法逐条还原拒收原因。
- 排查时先看版本和构建，再按会话查看路线、动作、Span、首帧与就绪。需要用户操作事件时，在远程策略同时开启 `ui_action` 和 `span`，并显式调用 `recordAction`，例如手势 `tap` 和静态控件名 `checkout.submit`。静态标识不应含账号、输入值、URL 或正文。
- 同场景同窗口有实际采样时才展示卡顿栈。Android 可显式开启 `enableLooperCpuTiming`，线程运行时间与剩余墙钟时间无法单独证明锁竞争。外部探针可通过 `lockOwnerFrames` 补充持锁栈。iOS 主线程实际响应后才会记录恢复，开启 Span 后可关联 `watchdog.recovered`。未收到响应时结局未知。
- 在资源与网络页展开慢请求查看错误域和已测最长阶段。阶段缺失不能推断为该阶段失败。在诊断页展开堆快照的引用链，只有采样器实际提交的符号路径才会显示。单侧缺失类不据此认定内存增长。当前不自动反查持锁人或扫描整个堆。
- 崩溃上下文按会话匹配，最近最多 4 份，每份至多 16 条面包屑。无匹配记录的旧故障缺少原会话证据。掩码附件、用户操作默认关闭。路径模板化、敏感字段过滤和日志脱敏只能覆盖部分格式。上线前需抽查业务自定义字段、原始异常、外部栈和附件，对敏感页面关闭采集。按权限和原因审计诊断查询，按部署环境验证删除与保留策略。

## 复现和验收边界

```bash
python3 scripts/verify-release-gate.py > /tmp/caliper-gate.json
# 可选，独立环境装有 chdb 4.5.1 时可运行
python3.12 scripts/verify-clickhouse-gate.py < /tmp/caliper-gate.json > /tmp/caliper-clickhouse.json
(cd server && go vet ./... && go test -race ./...)
bash demo-app/chaos-lab/run-chaos-e2e.sh
(cd console && npm ci && npm test && npm run build)
bash scripts/check-rn-consumer.sh
bash scripts/check-android-consumer.sh -PcaliperNdkVersion=24.0.8215888
bash scripts/check-swift-consumer.sh
python3 benchmarks/test_device_runs.py
bash benchmarks/collect-device-bench.sh check
```

第一项通过本地 HTTP 写入合成事件，调用实际 CLI 并检查退出码。第二项使用本地 chDB 执行 ClickHouse SQL，按表合并写入并复核判定、覆盖和新增致命问题。该测试不覆盖生产副本、一致性延迟和权限配置。Android 验证使用本机构建的 AAR 与 JAR，RN 使用 npm pack 的本地包，SwiftPM 使用本地包路径。它们不能证明线上仓库可安装。正式消费验证还需锁定实际发布的 Maven、SwiftPM、npm、pub.dev 版本以及符号文件。

[真机测量步骤](../benchmarks/README.md) 覆盖同一设备的 SDK OFF、仅 Caliper、仅 Measure 和仅 APMPlus。发布前分别验证 Android 和 iOS 实机、敏感页和冷暖缓存。在独立盲测中记录从故障发生到可查的延迟及首次正确定位耗时，核验 30 秒、5 分钟与空白宿主 15 分钟接入目标。回放不能证明这些时限。
