# 崩溃影响率都从 5% 降到 2.5%，为什么还要拦下一版？

[English](README.md) · [试接自己的 App](../../docs/first-event.zh-CN.md)

你在给一个 Android App 做灰度发布。旧版有 120 个独立安装，6 个在打开列表时崩溃。现在有两个候选版，各有 120 个安装，也都只有 3 个安装发生崩溃。你会怎么选？

| 候选版 | 受影响的安装 | 发生了什么 | Caliper 默认判定 |
| --- | ---: | --- | --- |
| A · 1.0.1 | 3 / 120 | 列表页原有的 `Feed.bind` 崩溃减少 | `PASS` |
| B · 1.0.2 | 3 / 120 | 列表页问题消失，结算页出现新的 `Checkout.submit` 崩溃 | `BLOCK` |
| C · 1.0.3 | 0 / 20 | 暂未观察到崩溃，独立安装数不足 | `GATED` |

## 在本地跑一遍

在 macOS 或 Linux 上准备 Git、Go 1.23+ 和 Python 3.9+。首次构建会下载 Go 依赖。

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
python3 examples/crash-rollout/replay.py
```

[脚本](replay.py)在临时目录构建服务端和 `caliper-gate`，选择本机空闲端口，向 `/v1/ingest` 上报合成事件。它会检查每批回执、安装数、判定与退出码，完成后关闭服务并删除临时数据。无需手机或生产数据。

## 看懂差异

运行 `python3 examples/crash-rollout/replay.py --json`，对照报告中的 `fatal_install_rate_pct` 和 `max_new_fatal_installs`。

两次对比都只有 6 个安装与 3 个安装的差别，双比例检验得到相同的 p 值，约 0.308。单看这组数据还无法断言崩溃风险已经下降。A 通过，表示默认检查没有发现阻断项。

B 触发了另一条[判定规则](../../server/internal/analytics/gate.go)。在稳定性数据可比时，同一种基线窗口里没出现过的致命崩溃影响了至少 3 个独立安装。**同一台设备上的同一份安装重复崩溃 3 次只计 1 个安装。** 这个阈值是一条工程规则。C 只有 20 个安装，未达到默认要求的 100 个，判定暂缓。

实验保持其他性能条件一致，使用默认门禁。真实发布还要结合[符号绑定、机型分布和采样策略](../../docs/release-safety.md)。[在线演示](https://caliper-apm.github.io/caliper/?lang=zh&theme=dark)是另一个图片解码故障案例，可以从回归版一路查到源码行。

**你上次暂停放量的依据是什么？** 欢迎[分享判断，或在自己的调试包里试接](https://github.com/caliper-apm/caliper/discussions/1)。请勿贴出生产日志或用户数据。
