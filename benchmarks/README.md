# Physical Release overhead measurements

Run the preflight and create a separate plan for each physical device, refresh rate, cache condition and feature configuration. The preflight only reports hardware availability. The plan contains no measurements. Store completed files outside Git.

```bash
bash benchmarks/collect-device-bench.sh check
mkdir -p .benchmarks
python3 benchmarks/verify-device-runs.py --plan android --matrix > .benchmarks/android.json
python3 benchmarks/verify-device-runs.py --plan ios --matrix > .benchmarks/ios.json
python3 benchmarks/verify-device-runs.py --input .benchmarks/android.json --matrix
python3 benchmarks/verify-device-runs.py --input .benchmarks/ios.json --matrix
```

Omit `--matrix` on both commands for a two-arm Caliper OFF/ON comparison. The optional four-arm plan also includes Measure and APMPlus, with each SDK in its own build. Lock the app revision, compiler flags, architecture, workload, data, symbols, SDK versions and sampling settings. Run the smallest shared feature set first. Repeat default and opt-in diagnostics separately. Keep raw traces and package digests. Use a new output path for each completed run.

1. Verify physical hardware and Release configuration before setting the attestation fields. Enter the actual device, OS, refresh rate, cache condition, workload, revision and configuration. The evaluator checks the declarations and format only. A reviewer must check the artifacts and physical provenance.
2. Enter the SHA-256 digest and size in bytes for each comparable APK or IPA and the SDK version. Use the same artifact kind and ABI for each variant. Avoid real customer data and device serial numbers.
3. Follow the seeded sequence for 25 rounds. Each round contains all builds in shuffled order. After standardized warmups, record cold launch to first content frame in ms, resident memory in MiB (Android PSS or iOS phys_footprint), active process CPU time divided by elapsed active time × 100 on one core, and SDK-induced crashes. For Caliper, separately time one masked capture per round in ms on a fixed, non-sensitive test view. Collect traces with the device lab's instrumentation. The included source examples are partial probes.
4. Preserve failures, outliers and incomplete runs. Do not replace missing values with zero. A missing result is GATED (exit 3). The evaluator reports per-variant deltas, a reproducible paired bootstrap interval for the P95 difference and Caliper capture P50/P95. It uses nearest-rank launch P95, mean paired memory/CPU deltas, and decimal KB. At 25 rounds the tail estimate can be noisy. Inspect the interval and replicate marginal results.
5. Caliper thresholds are cold start P95 delta ≤15 ms or ≤1.5%, resident delta ≤4 MiB, CPU delta ≤1 percentage point, binary delta <300 KB Android or <500 KB iOS, and zero self-induced crashes. A failed threshold is BLOCK (exit 2). PASS (exit 0) applies only to the submitted device and condition. Confirm both platforms before updating [REPORT.md](REPORT.md).

`python3 benchmarks/test_device_runs.py` exercises the evaluator with synthetic fixtures. The tests cannot establish device overhead.
