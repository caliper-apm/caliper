#!/usr/bin/env python3
"""Plan and check interleaved physical Release runs. Does not operate a device."""
import argparse
import json
import math
from pathlib import Path
import random
import statistics
import sys

ARMS = ("off", "caliper", "measure", "apmplus")
METRICS = ("cold_ms", "resident_mib", "cpu_one_core_pct")


def schedule(arms, seed):
    rng = random.Random(seed)
    for i in range(25):
        order = list(arms)
        rng.shuffle(order)
        for arm in order:
            yield {"round": i + 1, "variant": arm, "cold_ms": None, "resident_mib": None,
                   "cpu_one_core_pct": None, "sdk_crashes": None, "masked_capture_ms": None}


def plan(platform, matrix, seed):
    arms = ARMS if matrix else ARMS[:2]
    return {"platform": platform, "physical": False, "release": False, "device": "", "os": "",
            "refresh_hz": None, "cache": "", "workload": "", "source_revision": "",
            "configuration": "", "seed": seed,
            "builds": {k: {"sha256": "", "bytes": None, "sdk_version": "none" if k == "off" else ""}
                       for k in arms}, "runs": list(schedule(arms, seed))}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def number(v, positive=False):
    return type(v) in (int, float) and math.isfinite(v) and (v > 0 if positive else v >= 0)


def quantile(xs, p):
    return sorted(xs)[math.ceil(len(xs) * p) - 1]


def verify(data, matrix=False):
    platform = data["platform"]
    require(platform in ("android", "ios"), "unknown platform")
    require(data["physical"] is True and data["release"] is True, "physical Release builds required")
    for key in ("device", "os", "cache", "workload", "source_revision", "configuration"):
        require(isinstance(data[key], str) and data[key].strip(), "missing " + key)
    require(not any(x in data["device"].lower() for x in ("simulator", "emulator", "sdk_gphone")),
            "virtual device")
    require(number(data["refresh_hz"], True), "missing actual refresh rate")
    builds = data["builds"]
    arms = ARMS if matrix or len(builds) > 2 else ARMS[:2]
    require(set(arms) == set(builds), "missing or unexpected variant")
    digests = set()
    for name, build in builds.items():
        digest = build["sha256"]
        require(isinstance(digest, str) and len(digest) == 64 and all(c in "0123456789abcdef" for c in digest)
                and digest not in digests, "missing, repeated or invalid build digest")
        digests.add(digest)
        require(type(build["bytes"]) is int and build["bytes"] > 0, "invalid binary size")
        require(isinstance(build["sdk_version"], str) and build["sdk_version"].strip() and
                ((build["sdk_version"] == "none") == (name == "off")), "missing SDK version")
    grouped = {k: [] for k in arms}
    runs = data["runs"]
    require(type(data["seed"]) is int and len(runs) == 25 * len(arms), "25 complete rounds required")
    for row, expected in zip(runs, schedule(arms, data["seed"])):
        arm = row["variant"]
        require((row["round"], arm) == (expected["round"], expected["variant"]), "invalid planned order")
        for field in METRICS:
            require(number(row[field], field != "cpu_one_core_pct"), "missing or invalid " + field)
        require(type(row["sdk_crashes"]) is int and row["sdk_crashes"] >= 0, "missing crash count")
        if arm == "caliper":
            require(number(row["masked_capture_ms"], True), "missing separate masked capture measurement")
        grouped[arm].append(row)
    results = {}
    for arm in arms[1:]:
        a, b = grouped["off"], grouped[arm]
        def p95(values):
            return quantile([x["cold_ms"] for x in values], 0.95)
        delta = p95(b) - p95(a)
        diffs = {metric: statistics.mean(y[metric] - x[metric] for x, y in zip(a, b))
                 for metric in METRICS[1:]}
        rng = random.Random(data["seed"])
        resampled = []
        for _ in range(2000):
            indices = rng.choices(range(len(a)), k=len(a))
            resampled.append(p95([b[i] for i in indices]) - p95([a[i] for i in indices]))
        results[arm] = dict(diffs, cold_p95_delta_ms=delta, cold_p95_delta_pct=100 * delta / p95(a),
                            paired_bootstrap_95_ms=[quantile(resampled, p) for p in (0.025, 0.975)],
                            binary_delta_bytes=builds[arm]["bytes"] - builds["off"]["bytes"],
                            sdk_crashes=sum(r["sdk_crashes"] for r in b))
    c = results["caliper"]
    checks = {"startup": c["cold_p95_delta_ms"] <= 15 or c["cold_p95_delta_pct"] <= 1.5,
              "memory": c["resident_mib"] <= 4, "cpu": c["cpu_one_core_pct"] <= 1,
              "binary": c["binary_delta_bytes"] < (300000 if platform == "android" else 500000),
              "self_crash": c["sdk_crashes"] == 0}
    captures = [r["masked_capture_ms"] for r in grouped["caliper"]]
    return {"verdict": "pass" if all(checks.values()) else "block", "platform": platform,
            "rounds": len(captures), "checks": checks, "deltas_vs_off": results,
            "masked_capture_ms": {"p50": quantile(captures, 0.5), "p95": quantile(captures, 0.95)}}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--plan", choices=("android", "ios"))
    source.add_argument("--input", type=Path)
    parser.add_argument("--matrix", action="store_true", help="also require Measure and APMPlus")
    parser.add_argument("--seed", default=20261214, type=int)
    args = parser.parse_args()
    if args.plan:
        print(json.dumps(plan(args.plan, args.matrix, args.seed), indent=2))
        sys.exit(0)
    try:
        out = verify(json.loads(args.input.read_text()), args.matrix)
    except (ValueError, TypeError, KeyError, OSError, OverflowError, AttributeError) as exc:
        out = {"verdict": "gated", "reason": str(exc)}
    print(json.dumps(out, indent=2, allow_nan=False))
    sys.exit({"pass": 0, "block": 2, "gated": 3}[out["verdict"]])
