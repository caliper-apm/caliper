# 业务操作与无效流量分析

[Android 操作](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&tab=impact&version=1.1.0&scene=home_feed) · [iOS 流量](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark&platform=ios&tab=waste&version=1.1.0&scene=home_feed) · [English](#english)

## 先选一件用户要完成的事

选一个可重复的业务动作，定义开始、首次反馈、成功、取消和超时。例如点击视频后，加载动画出现算反馈，第一帧真正显示算成功。登录、上传和下单也可以使用这套接口。支付、下单等操作应等到业务确认后再标记成功。

1. 用同一提交的服务端与 SDK 源码，在独立调试应用中试接。`beginAction`、`CaliperDownload` 是新增源码接口，已发布的 1.12.1 不含这些接口。双端新接口正式发版前需通过 [Release 真机开销验证](../benchmarks/REPORT.md)。
2. 按[接入自检](first-event.zh-CN.md)在 dev 启用 `custom_scene`，等待策略续租。每个操作需要两条事件的额度，开始和结束独立检查采样、剩余额度及租约。关闭策略或没有额度时，开始返回空值。保留原有业务流程。
3. 用稳定的英文短标签标记入口和动作。不要传 URL、订单号、账号、资源唯一 ID 或自由文本。`experiment` 和 `variant` 成对传入实际曝光分组。设备档位和网络质量来自应用自己的判定，缺失时保留未知。示例值仅用于演示。
4. 在操作范围内保存一个句柄。重试沿用该句柄。阶段和传输记录各最多 16 条，用返回值检查是否成功。超时由应用按自己的规则调用 `finish`，时间预算仅用于评估。一次尝试最多结束一次，最长 10 分钟。

## Android

```kotlin
import io.caliper.apm.beginAction

val play = client.beginAction(
    name = "open_media", scene = "home_feed", budgetMs = 1500,
    experiment = "prefetch", variant = "adaptive",
    deviceTier = "low", networkQuality = "weak"
)
// 在相应回调中调用，阶段耗时从上一次 checkpoint 起算。
play?.firstFeedback()
play?.checkpoint("fetch")
play?.transfer("cover", wireBytes = 0, disposition = "used", cacheHit = true)
play?.transfer("segment", wireBytes = 512000, disposition = "used", cacheHit = false)
play?.checkpoint("decode")
play?.finish("success")
```

如果已有 OkHttp 监听桥，可以给单次请求加 `CaliperDownload` 标签。从监听器获取响应体字节数，无需读取内容。在请求体接收结束、用途确定后记录一次。对同一笔传输，选择以下方式或手工 `transfer` 之一。

```kotlin
import io.caliper.apm.android.CaliperDownload
import io.caliper.apm.android.CaliperOkHttpNetworkBridge

CaliperOkHttpNetworkBridge.installOnBuilder(builder, client)
val download = CaliperDownload("next_clip")
val tagged = request.newBuilder().tag(CaliperDownload::class.java, download).build()
// 用 builder.build() 的客户端发送 tagged。确认未消费后，结束操作前记录。
play?.let { download.record(it, "unused_prefetch", localCacheHit = false) }
```

每次独立调用使用新标签，重定向等同一调用的响应体回调会累加。没有收到字节回调时保留缺测。只有确认完全命中本地缓存才传 `localCacheHit = true`。

## iOS

```swift
import CaliperSDK

let play = client.beginAction(
    name: "open_media", scene: "home_feed", budgetMS: 1500,
    experiment: "prefetch", variant: "adaptive",
    deviceTier: "low", networkQuality: "weak"
)
// 分别放到首次反馈、请求完成、解码和首帧回调中。
play?.firstFeedback()
play?.checkpoint("fetch")
play?.transfer(resource: "cover", wireBytes: 0, disposition: "used", cacheHit: true)
play?.transfer(resource: "segment", wireBytes: 512000, disposition: "used", cacheHit: false)
play?.checkpoint("decode")
play?.finish("success")
```

使用 URLSession 时也可在拿到 `URLSessionTaskMetrics` 后，对实际传输的每笔 transaction 调一次 `play?.transfer(resource: "segment", transaction: tx, disposition: "used")`，替代手工字节数。按交易归类，避免把重定向、缓存校验和最终内容算成同一用途。未采到字节数时不要补零。

## 一次传输只选一个去向

| disposition | 何时标记 |
| --- | --- |
| `used` | 内容已展示或实际消费 |
| `unused_prefetch` | 预取已过期或已明确丢弃，确认未被使用 |
| `duplicate` | 已有可用副本且本次确实重复传输 |
| `after_exit` | 业务已退出后仍发生且无后续用途的传输 |
| `failed_retry` | 一次失败的请求产生了流量，随后发起重试 |
| `unknown` | 未确认用途，明确排除在浪费量之外 |

中间四类的已测字节之和计为浪费。`retry` 说明本次是否为重试，独立计数，不额外增加浪费量。`cache_hit` 只用于已知命中情况。完整本地命中需记录零字节。如果获取首帧时还不知道下一条视频是否使用，先结束播放操作，另开有明确截止条件的预取动作，在消费或过期时结束。避免等待预取结果拉长首帧耗时。跨操作不能重复计数。

流量按上报覆盖范围统计，只含响应体。计费口径、缓存和传输层开销需另外核对。每千次成功的流量为全部已记录传输量除以成功次数再乘 1,000，要求成功至少 10 次且每笔已上报传输均有字节数。未接入的请求不在统计范围内。

## 统计和比较

- `GET /v1/analytics/impact` 接受全局筛选，返回操作、入口、版本、构建、采样策略、采样率和预算分组。`GET /v1/analytics/journeys` 继续提供终态直方图和阶段统计，支持按入口筛选。旧版 SDK 的终态有填入口和耗时时也可分析。旧聚合无法恢复的入口、曝光和用途不回填。
- 新看板以安装内随机 `attempt_id` 配对，按事件时间保留最早的终态。重复回调不能多算一次业务成功。只有结束的旧样本仅计入终态。开始和结束跨越筛选窗口或采样策略时可能缺配。未配对的开始不能直接认定为流失。
- 已结束成功率 = 成功 / 已结束。按时成功率 = 预算内成功 / 耗时已知的结束。确认转化 = 已配对成功 / 观测开始。曝光安装按实验和安装去重，至少一次配对成功算转化。进入多个分组的安装从安装转化中排除，操作级统计仍按上报标签展示。
- 比率至少需要 10 个样本。日趋势按 UTC 显示，缺失保留间隔。受影响安装在每组内去重，包含未成功或超过预算的终态。超预算等待逐次累加。跨版本估计要求同一操作、入口、策略、非零相同采样率和预算，两组各至少 100 个安装且对照只有一个构建。按当前操作量乘以基线和当前的成功率之差计算，仅用于排查排序。
- 实验分流由宿主完成。先核对曝光、未配对比例和设备构成，再用受控实验确认增益。慢操作与失败可能互为因果。不要将观测差异换算成挽回的订单或收入。
- 操作明细保留约 90 天。一次查询最多处理 100,000 条操作事件，超过时缩小时间、版本或入口范围。看板不输出安装和尝试标识。服务端需要相应数据库迁移权限。

## 分钟告警

在「版本、符号与告警」选择 `journey_success_rate_pct` 并填写操作名，或选 `network_api_success_rate_pct`。按事件发生时间查询最近 5 或 15 分钟。**已有网络成功率规则未指定窗口时改用 15 分钟**，升级后请核对最小样本数。其他指标沿用各自原有口径。

```json
{
  "rule_id": "play-feed", "name": "Playback completion",
  "app_id": "dev.caliper.demo", "env": "prod", "platform": "android",
  "scene": "home_feed", "metric_id": "journey_success_rate_pct",
  "journey_name": "open_media", "operator": "lt", "threshold": 95,
  "window_minutes": 5, "min_samples": 30, "min_failures": 5,
  "delay_seconds": 30, "cooldown_sec": 300, "enabled": true
}
```

通过 `POST /v1/alerts/rules` 保存。示例不含通知地址。单独运行二进制时需要传 `--alert-interval=30s` 开启定时评估，Compose 已配置。也可使用 `POST /v1/alerts/evaluate`。上述示例等待 30 秒再评估 5 分钟窗口，昨日同一时段有足够样本时一并返回计数。未成功次数包含失败、取消和超时。无数据或样本不足时不触发也不自动恢复。公开 Demo 是只读回放，实际通知只在自己的部署中测试。

<a id="english"></a>
## English

Use the Android and Swift examples above with matching SDK and server sources. These APIs are opt-in previews pending physical-device benchmarks. Enable `custom_scene` in dev. Use one handle per action, record first feedback and sequential checkpoints, then finish once with `success`, `failure`, `timeout` or `cancelled`. Each pair consumes two events. Omit personal data, raw URLs and transaction identifiers.

Record each physical download once. Supply measured body bytes manually or through a tagged OkHttp call or URLSession transaction. The app determines whether the content was consumed. Use `unknown` until certain. An expired unused prefetch, duplicate, unused download after exit or failed attempt before a retry contributes once to waste. Track long-lived prefetch separately so its expiry cannot inflate playback time.

Compare terminal success, on-time successes per timed outcome and confirmed successes per observed start. Missing ends remain separate. Install conversion excludes cross-arm exposure. Use controlled experiments to establish causality. The impact API limits one query to 100,000 action events. Filter by date, version or entry when needed.

The example rule above uses five minutes of event time with a 30-second reporting delay. Existing network success rules now default to 15 minutes. Review minimum samples after upgrading. Enable automatic evaluation with `--alert-interval=30s` on the standalone server. A missing window never resolves an open incident.
