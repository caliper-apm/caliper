#!/usr/bin/env python3
"""Run controlled, synthetic release comparisons against a temporary loopback collector.
Usage: python3 verify-release-gate.py [path-to-caliper-apm] > reproduced.json
Requires Python 3.9+ and the Go toolchain. Never uses an existing collector or real app data.
"""
import json
import os
import secrets
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

ROOT = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
APP = "dev.caliper.experiment"
CASES = ["baseline", "control", "startup_slower", "small_sample", "scene_cancel",
         "crash_added", "ttfd_slower", "policy_changed", "contract_changed",
         "only_startup", "transport_only", "summary_failure", "mixed_algorithm", "one_install", "anr_added", "rate_changed", "missing_ttfd", "split_build", "watchdog_added", "new_fatal", "device_shift", "missing_models", "memory_source"]
KEY = secrets.token_hex(16)
NOW = int(time.time() * 1000)
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def http(base, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data,
                                headers={"Content-Type": "application/json", "X-Caliper-Key": KEY})
    with opener.open(req, timeout=10) as r:
        return json.load(r)


def generate(base, case, idx):
    version = f"1.0.{idx}"
    n = 20 if case == "small_sample" else 120
    accepted = 0
    for i in range(n):
        events = []
        resource = dict(app_id=APP, platform="android", env="prod", app_version=version,
                        adapter="native", build_number=str(100+idx+(i%2 if case == "split_build" else 0)), sdk_name="controlled-replay",
                        device_model=("model_b" if case == "device_shift" else ("" if case == "missing_models" else "model_a")),
                        sdk_version="1", install_hash=f"{1 if case == 'one_install' else i+1:016x}")

        def add(kind, scene, **payload):
            events.append(dict(event_id=f"exp-{idx:02d}-{i:03d}-{len(events)}", kind=kind, scene=scene,
                               occurred_at_ms=NOW-120000+i*1000+len(events),
                               policy_id="policy_b" if case == "policy_changed" else "policy_a",
                               sample_rate_ppm=100000 if case in ("policy_changed", "rate_changed") else 1000000,
                               contract_version=2 if case == "contract_changed" else 1, payload=payload))

        add("startup", "startup", total_duration_ms=1100 if case == "startup_slower" else 500,
            cold_start=True, launch_type="cold", start_anchor="process_start",
            end_anchor="first_content_frame", result="success")
        if case != "only_startup":
            for scene, jank in [("checkout", 2), ("feed", 20)]:
                algo = "heuristic" if case == "mixed_algorithm" and i % 2 else "deadline"
                add("fluency_window", scene, algorithm="android_frame_metrics_"+algo,
                    window_duration_ms=3000, frame_count=100,
                    jank_frame_count=22-jank if case == "scene_cancel" else jank)
            add("resource_window", "checkout", window_duration_ms=3000, cpu_pct=10,
                memory_kind="android_rss_kib" if case == "memory_source" else "android_pss_kib", memory_peak_kib=102400, sample_count=1)
            add("screen_load", "checkout", ttid_ms=300, ttfd_ms=4000 if case == "ttfd_slower" else (None if case == "missing_ttfd" else 800),
                result="success", screen_name="checkout")
            bad = case in ("transport_only", "summary_failure")
            add("network_transport", "checkout", operation="/order", method="POST",
                status_code=503 if bad else 200, total_ms=80, result="failed" if bad else "success")
            if case != "transport_only":
                add("network_summary", "checkout", window_duration_ms=3000, call_count=1, duration_sum_ms=80,
                    failure_counts={"http":int(bad)}, duration_buckets=[0,0,0,1]+[0]*15)
            if case == "watchdog_added" and i < 20:
                add("anr", "checkout", fingerprint="sample-hang", exception_type="WatchdogHang",
                    title="Heartbeat expired", fatal=False, frames=[{"symbol":"Checkout.submit","in_app":True}])
            if case == "anr_added" and i < 25:
                add("anr", "checkout", fingerprint="sample-anr", title="Main thread blocked", fatal=False,
                    frames=[{"symbol":"Checkout.submit","in_app":True}])
            if (case == "crash_added" and i < 40) or (case == "new_fatal" and i < 3):
                add("crash", "checkout", fingerprint="exp-checkout", title="Test failure", fatal=True,
                    frames=[{"symbol":"Checkout.submit","in_app":True}])
        res = http(base, "/v1/ingest", dict(schema_version=1, sent_at_ms=NOW, resource=resource, events=events))
        if res["accepted"] != len(events):
            raise RuntimeError(f"{case} {i} did not ingest cleanly: {res}")
        accepted += res["accepted"]
    return version, accepted


def run(base, gate):
    output = {}
    for idx, case in enumerate(CASES):
        version, count = generate(base, case, idx)
        params = f"?app_id={APP}&platform=android&env=prod&app_version={version}"
        issues = http(base, "/v1/stability/issues"+params)["issues"] or []
        screens = http(base, "/v1/analytics/screen-loads"+params)["screens"] or []
        net = http(base, "/v1/analytics/network"+params)
        record = dict(version=version, accepted=count, fatal_events=sum(x["event_count"] for x in issues if x["fatal"]),
                      ttfd_p90_ms=screens[0]["ttfd_p90_ms"]["value"] if screens else None,
                      transport_success_pct=net["operations"][0]["success_rate_pct"] if net["operations"] else None,
                      logical_calls=net["total_calls"], logical_success_pct=net["success_rate_pct"],
                      logical_missing=net.get("missing_reason"))
        if idx:
            cli = subprocess.run([str(gate),"--server",base,"--platform","android","--app-id",APP,
                                  "--baseline","1.0.0","--candidate",version,"--format","json"],
                                 env={**os.environ, "CALIPER_API_KEY":KEY, "NO_PROXY":"127.0.0.1"},
                                 capture_output=True, text=True, timeout=15)
            if cli.returncode not in (0, 2, 3):
                raise RuntimeError(cli.stderr)
            rep = json.loads(cli.stdout)
            if cli.returncode != rep["exit_code"] or cli.returncode != {"pass":0, "block":2, "gated":3}[rep["verdict"]]:
                raise RuntimeError("unexpected CLI exit code")
            if rep["verdict"] == "gated" and (rep["score_valid"] or rep["health_score"] is not None):
                raise AssertionError("incomplete evidence received a health score")
            record["cli_exit_code"] = cli.returncode
            record["gate"] = rep
            if case == "scene_cancel":
                record["checkout_gate"] = http(base, "/v1/analytics/release-gate", dict(
                    app_id=APP, platform="android", env="prod", scene="checkout",
                    baseline_version="1.0.0", candidate_version=version))
                if record["checkout_gate"]["verdict"] != "block":
                    raise AssertionError("hidden scene regression")
            if case == "new_fatal":
                if rep["max_new_fatal_installs"] != 3 or rep["regressed_count"]:
                    raise AssertionError("expected a safety veto with no significant global regression")
            if case == "watchdog_added":
                signals = rep["candidate_cohort"]["distinct_installs"]
                if signals.get("anr", 0) != 0 or signals.get("hang") != 20:
                    raise AssertionError("Watchdog observations leaked into system ANR counts")
            if case == "control":
                for scene, decision in [("checkout", "pass"), ("absent", "gated")]:
                    scoped = http(base, "/v1/analytics/release-gate", dict(
                        app_id=APP, platform="android", env="prod", critical_scenes=[scene],
                        baseline_version="1.0.0", candidate_version=version))
                    if scoped["verdict"] != decision:
                        raise AssertionError(f"critical scene {scene} expected {decision}")
        output[case] = record
    return output


def boundary_checks(base):
    resource = dict(app_id="dev.caliper.window", platform="android", env="prod",
                    app_version="1.0.0", build_number="100", adapter="native",
                    sdk_name="controlled-replay", sdk_version="1", install_hash="0011223344556677")
    receipts = []
    for duration in (300000, 300001, 600000):
        event = dict(event_id=f"window-{duration}", kind="fluency_window", scene="reading",
                     occurred_at_ms=NOW, policy_id="policy_a", contract_version=1,
                     payload=dict(algorithm="android_frame_metrics_deadline",
                                  frame_count=100, jank_frame_count=2, window_duration_ms=duration))
        body = dict(schema_version=1, sent_at_ms=NOW, resource=resource, events=[event])
        req = urllib.request.Request(base+"/v1/ingest", data=json.dumps(body).encode(),
                                    headers={"Content-Type": "application/json", "X-Caliper-Key": KEY})
        with opener.open(req, timeout=10) as r:
            receipts.append(dict(window_duration_ms=duration, status=r.status, receipt=json.load(r)))
    return receipts


def main():
    rev = subprocess.run(["git","rev-parse","HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    dirty = bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT).strip()) if rev else None
    with tempfile.TemporaryDirectory(prefix="caliper-experiment-") as td:
        tmp = Path(td)
        for name in ["caliper", "caliper-gate"]:
            subprocess.run(["go","build","-o",str(tmp/name),"./cmd/"+name], cwd=ROOT/"server",check=True)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1",0))
            addr = f"127.0.0.1:{sock.getsockname()[1]}"
        base = "http://"+addr
        with (tmp/"collector.log").open("w") as log:
            proc = subprocess.Popen([str(tmp/"caliper"),"--addr",addr,"--data-dir",str(tmp/"data"),
                                     "--api-key",KEY],stdout=log,stderr=log, cwd=tmp)
            try:
                for _ in range(120):
                    if proc.poll() is not None:
                        raise RuntimeError("Local collector failed to start")
                    try:
                        with opener.open(base+"/healthz",timeout=1) as r:
                            if r.status == 200:
                                break
                    except OSError:
                        time.sleep(0.08)
                else:
                    raise TimeoutError("Local collector timed out")
                results = run(base, tmp/"caliper-gate")
                expected = {name: "gated" for name in CASES[1:]}
                expected["control"] = "pass"
                for name in ("startup_slower", "scene_cancel", "crash_added", "new_fatal", "anr_added", "watchdog_added", "ttfd_slower", "summary_failure"):
                    expected[name] = "block"
                failures = {k: (v, results[k]["gate"]["verdict"]) for k, v in expected.items()
                            if results[k]["gate"]["verdict"] != v}
                if failures:
                    raise AssertionError(f"unexpected decisions (expected, actual): {failures}")
                boundaries = boundary_checks(base)
                if [x["receipt"]["accepted"] for x in boundaries] != [1,0,0]:
                    raise AssertionError("frame duration boundary changed")
                print(json.dumps(dict(commit=rev, working_tree_dirty=dirty, storage="embedded", synthetic=True, cases=results, window_checks=boundaries),
                                 ensure_ascii=False, indent=2))
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()


if __name__ == "__main__":
    main()
