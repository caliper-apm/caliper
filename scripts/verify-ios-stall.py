#!/usr/bin/env python3
"""Check the UIKit XCTest sample against its own dSYM on a disposable local collector."""
import json
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def find_sample(exports):
    for path in exports.rglob("*"):
        if path.is_file():
            try:
                batch = json.loads(path.read_bytes())
            except (ValueError, UnicodeError):
                continue
            if isinstance(batch, dict) and batch.get("resource", {}).get("app_id") == "dev.caliper.stall":
                return batch
    raise RuntimeError("Missing stall-envelope XCTest attachment")


def verify(batch, symbols, directory):
    resource = batch["resource"]
    assert len(batch["events"]) == 1
    payload = batch["events"][0]["payload"]
    assert payload["stall_frames"][0]["address_kind"] == "pc"
    assert any(f.get("build_id") and f.get("module") == "CaliperSDKTests"
               for f in payload["stall_frames"]), [
        (f.get("module"), f["symbol"], f.get("build_id")) for f in payload["stall_frames"]
    ]
    source = ROOT / "packages/sdk-ios/Tests/CaliperSDKTests/ShortStallTests.swift"
    line = next(n for n, text in enumerate(source.read_text().splitlines(), 1)
                if "Verify this call against the simulator dSYM" in text)
    expected = f"{source.name}:{line}"
    for module, target, binary in (("server", "./cmd/caliper", "server"), ("packages/cli-symbols", ".", "symbols")):
        subprocess.run(["go", "build", "-o", directory / binary, target], cwd=ROOT / module, check=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        address = "127.0.0.1:%d" % sock.getsockname()[1]
    url = "http://" + address
    http = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    server = subprocess.Popen([directory / "server", "--addr", address, "--data-dir=", "--alert-interval", "0s"])
    try:
        for _ in range(100):
            try:
                http.open(url + "/healthz", timeout=1).close()
                break
            except urllib.error.URLError:
                time.sleep(0.1)
        assert server.poll() is None
        request = urllib.request.Request(url + "/v1/ingest", data=json.dumps(batch).encode(),
                                         headers={"Content-Type": "application/json"})
        with http.open(request, timeout=10) as response:
            assert json.load(response)["accepted"] == 1
        sha = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
        subprocess.run([directory / "symbols", "upload", "--server", url, "--platform", "ios",
                        "--app-id", resource["app_id"], "--version", resource["app_version"],
                        "--build", resource["build_number"], "--git-sha", sha,
                        "--kind", "dsym", "--file", symbols], check=True)
        with http.open(url + "/v1/analytics/fluency?platform=ios&app_id=dev.caliper.stall", timeout=15) as response:
            scenes = json.load(response)["scenes"]
        assert len(scenes) == 1 and scenes[0]["scene"] == "gallery" and scenes[0]["stall_window_count"] == 1
        stack = scenes[0]["sample_stall_stacks"][0]
        assert any(expected + ")" in frame for frame in stack), (expected, stack)
        print("Verified UIKit stall at", expected)
    finally:
        server.terminate()
        server.wait(timeout=10)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        verify(find_sample(Path(sys.argv[1])), Path(sys.argv[2]), Path(tmp))
