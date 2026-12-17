# Same-window native stall stacks

Source preview on `perf/stall-evidence`. Published SDK 1.12.1 does not include the new switch or local admission check. Keep the switch off in production pending the [physical Release comparison](../benchmarks/README.md). Upgrade the collector first so it can resolve Apple frames.

## Enable in a test build

Use the options on the existing install call. Both platforms default to `false`. Keep the `fluency` collector enabled for the selected app, platform and environment.

```kotlin
val client = CaliperAndroidAgent.install(
    application, config,
    options = CaliperAndroidAgentOptions(enableShortStallStacks = true)
)
val status = client.collectionStatus("fluency_window")
```

```swift
let client = CaliperIOSAgent.install(
    config: config,
    options: CaliperIOSAgentOptions(enableShortStallStacks: true)
)
let status = client.collectionStatus("fluency_window")
```

Check status after policy renewal. `collectionStatus` predicts admission for a regular event at the time of the call. It consumes no quota and sends no data. It can report a pending lease, quota restoration, expired lease, disabled collector, sampled-out installation, exhausted quota or an open circuit. Check the local options separately. Use `deliveryStats()` for aggregate upload receipts and the [dev integration check](first-event.md) for records that reached the server. For business journeys query `collectionStatus("custom_scene")`.

## What a stack means

- Android requires the Looper monitor and Activity FrameMetrics. iOS requires the foreground fluency monitor. Use `setScene` when the visible route changes.
- A busy Looper dispatch or main RunLoop can trigger a background check after 80 ms. Checks coalesce. The sampler stops scheduling while idle and discards a raced capture. Short samples do not generate ANRs or lower the watchdog threshold.
- At most one stack of 32 frames is attached per window. The short sampler spends at most six capture attempts per rolling minute per process, with at least two seconds between attempts. The existing long-hang watchdog takes precedence. No extra event is sent for a short stall.
- The stack is evidence of main-thread work in this window. It cannot identify every dropped frame, GPU bottleneck, Dart or JS call. A missed threshold, policy, quota, scheduler delay or scene transition can leave a window without a stack. A zero-frame window still has no jank rate.
- Upload the matching R8 mapping or dSYM for each build. iOS sends `stall_frames` with module-relative address, available image UUID, and `pc` or `return`. The server tries the preceding instruction for caller addresses only. `stall_stack` remains the text fallback for older servers. Historical symbol-only Apple samples cannot recover a missing address.

## Verify before release

Dispatch the CI workflow on this branch. The iOS simulator test blocks immediately after a scene transition. The job ingests the XCTest attachment into a temporary collector and looks up the precise call using that run’s dSYM. Android smoke testing should include isolated 110, 150 and 600 ms blocks, a long watchdog hang, a smooth scene, and an R8 build with its own mapping.

Run separate physical Release plans for SDK off vs default and SDK off vs short stacks enabled, using the same app revision and workload. Keep raw startup, memory, CPU, package size and crash measurements. Host and simulator tests only verify behavior and help spot performance regressions.
