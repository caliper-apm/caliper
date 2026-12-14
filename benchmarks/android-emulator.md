# Android collection overhead on an emulator

**14 December 2026 · Android 16 ARM64 · physical-device checks pending**

This preflight measured the Android Looper and frame collection changes in [`7d1a026`](https://github.com/caliper-apm/caliper/commit/7d1a026fcf1774dbac9b25bbada903cd5f23bf5d). The main question was whether doing less work on a normal message reduced CPU use across the whole process.

## Measurements

All three Release APKs ran the same synthetic scrolling feed. **Off** omitted the SDK. **Before** used the candidate immediately before the Looper and frame changes. **After** used the optimized candidate. Both enabled variants used the same local policy, 100% sampling and HTTP uploads.

| Measurement | Off | Before | After |
| --- | ---: | ---: | ---: |
| Mean process CPU as a share of one core | 7.66% | 8.04% | 8.00% |
| Mean PSS after scrolling | 20.76 MiB | 24.40 MiB | 23.88 MiB |
| First frame P95, launch followed by scrolling | 212 ms | 394 ms | 480 ms |
| First frame P95, separate launch-only run | 112 ms | 136 ms | 142 ms |
| ARM64 APK size | 169,395 B | 286,303 B | 286,303 B |

**Process CPU.** The optimized build used 0.34 percentage points more than Off and 0.04 percentage points less than Before. The paired 95% interval for After minus Before was −0.18 to +0.10 percentage points. This experiment cannot establish a reduction in whole-process CPU.

**Cold start.** After exceeded Off by 268 ms in the first run and 30 ms in the separate launch-only run. Both point estimates exceed the [15 ms target](../NORTH_STAR.md). The paired 95% interval for the second increase was −34 to +55 ms. Several of the slowest launches occurred early in the first run. We retained those observations and kept the two runs separate.

**Collection fidelity.** In each of the 25 measured scrolling windows per enabled build, the SDK frame count matched Android `gfxinfo`. The totals were 6,016 frames Before and 6,022 After. A separate 4.4 s main-thread stall produced a slow dispatch and a watchdog report for the same incident in each build.

## Method and limits

- One emulator with 2 vCPUs, 2 GiB of memory and a 1080 × 2400 display. The builds used R8, AGP 8.7.3 and ART `speed` compilation.
- Three warm-up rounds preceded 25 measured rounds. Each round force-stopped and launched all three builds in varied order. Each permutation appeared once per six rounds for the first 24 rounds. Scrolling lasted four seconds per launch.
- First-frame time ran from process start to the callback following the first `onDraw`. The launch-only follow-up used the same installed APKs with caches retained, three warm-ups and 25 new rounds.
- We used equally weighted rounds, nearest-rank P95 and 2,000 paired bootstrap resamples. The short workload does not cover prolonged background activity.
- In an isolated test using prebuilt dispatch log strings, median thread CPU per message fell from 416.9 ns to 53.5 ns. That test excluded system string creation, the full agent and uploads. The process measurement above includes the rest of the workload.

The [historical hardware report](REPORT.md) covers an earlier build. The [physical Android and iOS Release comparison](../docs/roadmap-v1.12.md) remains open. See the [device benchmark instructions](README.md) for the hardware procedure.
