#!/usr/bin/env python3
"""Reproduce three Android release decisions on an isolated local Caliper server.

Run python3 examples/crash-rollout/replay.py with Python 3.9+ and Go 1.23+.
Use --json for the unmodified gate reports. No phone or existing server is needed.
"""
import argparse
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time
import urllib.request


APP = "dev.caliper.rollout"
BASELINE = "1.0.0"
OLD, NEW = "Feed.bind", "Checkout.submit"
CASES = [
    # Label, version, distinct installs, affected installs, crash site, expected verdict.
    ("existing fingerprint", "1.0.1", 120, 3, OLD, "pass"),
    ("new fingerprint", "1.0.2", 120, 3, NEW, "block"),
    ("small sample", "1.0.3", 20, 0, None, "gated"),
]


def batches(version, count, affected, site, now):
    """Each install contributes the same performance measurements across builds."""
    for number in range(1, count + 1):
        resource = dict(
            app_id=APP, platform="android", env="prod", app_version=version,
            build_number=version.replace(".", ""), adapter="native",
            install_hash=f"{number:016x}", device_model="test_model",
            sdk_name="rollout-replay", sdk_version="1",
        )
        events = []

        def record(kind, scene, **payload):
            events.append(dict(
                event_id=f"demo-{version}-{number}-{len(events)}",
                occurred_at_ms=now - 130000 + number * 1000 + len(events),
                kind=kind, scene=scene, policy_id="demo", contract_version=1,
                sample_rate_ppm=1000000, payload=payload,
            ))

        record("startup", "startup", total_duration_ms=500, cold_start=True,
               launch_type="cold", start_anchor="process_start",
               end_anchor="first_content_frame", result="success")
        record("fluency_window", "checkout", algorithm="android_frame_metrics_deadline",
               window_duration_ms=3000, frame_count=100, jank_frame_count=2)
        record("resource_window", "checkout", window_duration_ms=3000, cpu_pct=10,
               memory_kind="android_pss_kib", memory_peak_kib=102400, sample_count=1)
        record("screen_load", "checkout", screen_name="checkout",
               ttid_ms=300, ttfd_ms=800, result="success")
        record("network_summary", "checkout", window_duration_ms=3000, call_count=1,
               duration_sum_ms=80, failure_counts={"http": 0},
               duration_buckets=[0, 0, 0, 1] + [0] * 15)
        if number <= affected:
            record("crash", "feed" if site == OLD else "checkout", fatal=True,
                   fingerprint="demo-" + site.replace(".", "-").lower(), title=site,
                   frames=[dict(symbol=site, in_app=True)])
        yield dict(schema_version=1, resource=resource, sent_at_ms=now, events=events)


def replay(base, api_key, cli):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    now = int(time.time() * 1000)

    def ingest(version, count, affected, site):
        for batch in batches(version, count, affected, site, now):
            request = urllib.request.Request(
                base + "/v1/ingest", data=json.dumps(batch).encode(),
                headers={"Content-Type": "application/json", "X-Caliper-Key": api_key},
            )
            with opener.open(request, timeout=8) as response:
                receipt = json.load(response)
            if receipt.get("accepted") != len(batch["events"]):
                raise RuntimeError(f"Unexpected ingestion receipt: {receipt}")

    ingest(BASELINE, 120, 6, OLD)
    reports = {}
    for label, version, count, affected, site, expected in CASES:
        ingest(version, count, affected, site)
        process = subprocess.run(
            [str(cli), "--server", base, "--app-id", APP, "--platform", "android",
             "--env", "prod", "--baseline", BASELINE, "--candidate", version,
             "--format", "json"],
            env={**os.environ, "CALIPER_API_KEY": api_key, "NO_PROXY": "127.0.0.1"},
            stdout=subprocess.PIPE, text=True, timeout=15,
        )
        if process.returncode not in (0, 2, 3):
            raise RuntimeError(f"caliper-gate failed with exit {process.returncode}")
        report = json.loads(process.stdout)
        if (report["verdict"] != expected or
                process.returncode != {"pass": 0, "block": 2, "gated": 3}[expected] or
                report["exit_code"] != process.returncode):
            raise RuntimeError(f"{label}: unexpected gate result {report['verdict']}")
        if report["baseline_cohort"]["installs"] != 120 or report["candidate_cohort"]["installs"] != count:
            raise RuntimeError(f"{label}: unexpected cohort size")
        if expected != "gated":
            rate = next(m for m in report["metrics"] if m["metric_id"] == "fatal_install_rate_pct")
            if (rate["baseline_value"], rate["candidate_value"]) != (5, 2.5):
                raise RuntimeError(f"{label}: unexpected rates {rate}")
            if report["regressed_count"] or report.get("max_new_fatal_installs") != (3 if site == NEW else 0):
                raise RuntimeError(f"{label}: check the new fatal crash rule")
        reports[version] = report
    return reports


def run(root):
    with tempfile.TemporaryDirectory(prefix="caliper-replay-") as folder:
        tmp = Path(folder)
        for name in ("caliper", "caliper-gate"):
            subprocess.run(["go", "build", "-o", str(tmp / name), "./cmd/" + name],
                           cwd=root / "server", check=True)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            addr = f"127.0.0.1:{sock.getsockname()[1]}"
        key = secrets.token_hex(24)
        base = "http://" + addr
        server = subprocess.Popen(
            [str(tmp / "caliper"), "--addr", addr, "--api-key", key,
             "--data-dir", str(tmp / "data"), "--alert-interval", "0s", "--otlp-traces-endpoint="],
            cwd=tmp, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        try:
            local = urllib.request.build_opener(urllib.request.ProxyHandler({}))
            for _ in range(100):
                if server.poll() is not None:
                    raise RuntimeError("Local Caliper server exited during startup")
                try:
                    with local.open(base + "/healthz", timeout=1) as health:
                        if json.load(health).get("status") == "ok":
                            return replay(base, key, tmp / "caliper-gate")
                except OSError:
                    pass
                time.sleep(0.1)
            raise TimeoutError("Caliper did not start in time")
        finally:
            server.terminate()
            try:
                server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="print full CLI reports")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    reports = run(root)
    if args.json:
        print(json.dumps(reports, ensure_ascii=False, indent=2))
        return
    print("Android synthetic replay | 1.0.0 baseline | Feed.bind crashed on 6/120 installs")
    for label, version, _, _, _, _ in CASES:
        rep = reports[version]
        cohort = rep["candidate_cohort"]
        affected = cohort["distinct_installs"].get("fatal", 0)
        print(f"{version}  {label}  | affected installs {affected}/{cohort['installs']}  "
              f"{rep['verdict'].upper()}  (exit {rep['exit_code']})")
        for reason in rep.get("blocking_reasons") or []:
            print(f"  {reason}")
        if rep["verdict"] == "gated":
            print(f"  Missing required metrics {len(rep['missing_required'])}/{len(rep['required_metrics'])}")


if __name__ == "__main__":
    main()
