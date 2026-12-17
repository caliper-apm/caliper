# Both builds cut the crash rate in half. Why block one?

[简体中文](README.zh-CN.md) · [Try your own app](../../docs/first-event.md)

The Android baseline has 120 distinct installs. Six crashed while binding a feed item. Two candidate builds each have three affected installs out of 120. Which one would you roll out?

| Candidate | Affected installs | What changed | Default decision |
| --- | ---: | --- | --- |
| A · 1.0.1 | 3 / 120 | Fewer installs hit the existing `Feed.bind` crash | `PASS` |
| B · 1.0.2 | 3 / 120 | The feed crash disappeared and a new `Checkout.submit` crash appeared | `BLOCK` |
| C · 1.0.3 | 0 / 20 | No crash observed yet, with too few installs to judge | `GATED` |

## Reproduce locally

Use Git, Go 1.23+ and Python 3.9+ on macOS or Linux. The first build downloads Go dependencies.

```bash
git clone https://github.com/caliper-apm/caliper.git
cd caliper
python3 examples/crash-rollout/replay.py
```

The [script](replay.py) builds the collector and `caliper-gate` in a temporary directory and sends synthetic events to `/v1/ingest` over loopback. It checks batch receipts, install counts, verdicts and exit codes, then stops the collector and removes its temporary data. You can run it without a phone or a production dataset.

## Read the evidence

Run `python3 examples/crash-rollout/replay.py --json`. Compare `fatal_install_rate_pct` with `max_new_fatal_installs` in the reports.

For A and B the rate fell from 5% to 2.5%. Both two-proportion tests yield p ≈ 0.308. The data alone cannot establish a decrease in risk. A passed because the default checks found no blockers.

B triggered a [separate rule](../../server/internal/analytics/gate.go). With comparable stability evidence, a fatal fingerprint absent from the baseline window blocks the rollout when it affects at least three distinct installs. **Three crashes on one install still count as one affected install.** The threshold is an engineering decision. C has only 20 installs, below the default minimum of 100.

This experiment holds the other performance inputs constant. For your own releases, check symbol binding, device mix and sampling policy. The [interactive demo](https://caliper-apm.github.io/caliper/?lang=en&theme=dark) covers a separate image decoder regression with a symbolicated stack.

**What made you stop your last rollout?** [Share your experience or try Caliper on a debug build](https://github.com/caliper-apm/caliper/discussions/1). Keep production logs and user data private.
