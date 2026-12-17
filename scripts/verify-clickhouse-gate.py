#!/usr/bin/env python3
"""Optional ClickHouse SQL parity check using a disposable local chDB session.

Run after verify-release-gate.py. Feed its JSON on stdin. Requires Python 3.12+
and chdb (tested with 4.5.1). No production credentials, database, or cluster.
"""
import gzip
import http.server
import importlib.util
import json
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import urllib.request
from pathlib import Path

from chdb.session import Session

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("gate", Path(__file__).with_name("verify-release-gate.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class LocalClickHouse(http.server.BaseHTTPRequestHandler):
    """Translate the storage adapter's loopback HTTP calls into real SQL, batching inserts by table."""

    def log_message(self, *args):
        pass

    def do_POST(self):
        try:
            args = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
            body = self.rfile.read(int(self.headers["Content-Length"]))
            if self.headers.get("Content-Encoding") == "gzip":
                body = gzip.decompress(body)
            sql = (args.get("query", [""])[0] + "\n" + body.decode()).strip()
            db = self.server.db
            if "database" in args and not self.server.selected:
                db.query("USE caliper")
                self.server.selected = True
            response = b""
            if sql.startswith("INSERT"):
                head, rows = sql.split("\n", 1)
                self.server.pending.setdefault(head, []).append(rows)
            elif sql.upper().startswith("SELECT"):
                for head, rows in self.server.pending.items():
                    db.query(head + "\n" + "\n".join(rows))
                self.server.pending.clear()
                response = str(db.query(sql.removesuffix("FORMAT JSON"), "JSON")).encode()
            else:
                db.query(sql)
            self.send_response(200)
        except Exception as exc:
            response = str(exc).encode()
            print("ClickHouse query failed", str(exc)[:500], file=sys.stderr)
            self.send_response(500)
        self.end_headers()
        self.wfile.write(response)


def run(tmp, expected):
    binary = tmp / "caliper"
    subprocess.run(["go", "build", "-o", str(binary), "./cmd/caliper"], cwd=gate.ROOT / "server", check=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        addr = f"127.0.0.1:{sock.getsockname()[1]}"
    base = "http://" + addr
    with http.server.HTTPServer(("127.0.0.1", 0), LocalClickHouse) as server:
        server.db = Session(str(tmp / "db"))
        server.pending = {}
        server.selected = False
        threading.Thread(target=server.serve_forever, daemon=True).start()
        proc = subprocess.Popen([str(binary), "--addr", addr, "--data-dir", "", "--api-key", gate.KEY,
                                 "--storage-driver", "clickhouse", "--clickhouse-endpoint",
                                 f"http://127.0.0.1:{server.server_port}"], cwd=tmp)
        try:
            for _ in range(120):
                if proc.poll() is not None:
                    raise RuntimeError("collector stopped during migrations")
                try:
                    with gate.opener.open(base + "/healthz", timeout=1) as r:
                        if r.status == 200:
                            break
                except OSError:
                    time.sleep(0.1)
            else:
                raise TimeoutError("collector did not start")
            results = {}
            for i, scenario in enumerate(gate.CASES):
                version, count = gate.generate(base, scenario, i)
                if count != expected[scenario]["accepted"]:
                    raise AssertionError("ingest mismatch for " + scenario)
                if scenario in ("crash_added", "new_fatal"):
                    query = f"?app_id={gate.APP}&platform=android&env=prod&scene=checkout&app_version={version}"
                    issues = gate.http(base, "/v1/stability/issues" + query)["issues"]
                    detail = gate.http(base, "/v1/stability/issues/exp-checkout" + query)
                    points = gate.http(base, "/v1/analytics/timeseries" + query)["points"]
                    count = 40 if scenario == "crash_added" else 3
                    assert issues[0]["event_count"] == detail["event_count"] == count
                    assert sum(p["crash_events"] for p in points) == count
                    assert detail["sample_frames"][0]["symbol"] == "Checkout.submit"
                if not i:
                    continue
                report = gate.http(base, "/v1/analytics/release-gate", dict(
                    app_id=gate.APP, platform="android", env="prod", baseline_version="1.0.0",
                    candidate_version=version))
                for key in ("verdict", "exit_code", "missing_required", "new_fatal_issues", "max_new_fatal_installs"):
                    if report.get(key) != expected[scenario]["gate"].get(key):
                        raise AssertionError(f"{scenario} differs on {key}")
                results[scenario] = report
            # Exercise real Map aggregation, zeroes, and scope isolation in the same SQL engine.
            resource = dict(app_id=gate.APP, platform="android", env="prod", app_version="2.0.0",
                            build_number="200", sdk_name="controlled-replay", sdk_version="1",
                            adapter="native", install_hash="1234567890abcdef")
            events = [dict(event_id=f"pw-sql-{i}", kind="power_window", scene=scene,
                           occurred_at_ms=gate.NOW-1000, contract_version=1, policy_id="power_v1",
                           payload=dict(state="background", window_ms=600000, power_source=source,
                                        thermal_state="nominal", start_battery_pct=65, battery_pct=64,
                                        network_bytes=0, cpu_time_ms=810))
                      for i, (scene, source) in enumerate([("feed", "battery"), ("feed", "external"), ("cart", "battery")])]
            receipt = gate.http(base, "/v1/ingest", dict(schema_version=1, sent_at_ms=gate.NOW,
                                                       resource=resource, events=events))
            assert receipt["accepted"] == 3
            query = f"?app_id={gate.APP}&platform=android&env=prod&scene=feed&app_version=2.0.0"
            rows = gate.http(base, "/v1/analytics/power" + query)["buckets"]
            assert len(rows) == 1 and rows[0]["state"] == "background", rows
            m = rows[0]["totals"]
            assert m["samples"] == 2 and m["drain_n"] == 1 and m["drop_pp"] == 1, m
            assert m["network_bytes"] == 0 and m["cpu_time_ms"] == 1620 and "wake_lock_ms" not in m, m
            return results
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            server.shutdown()
            server.db.close()


if __name__ == "__main__":
    source = json.load(sys.stdin)
    with tempfile.TemporaryDirectory() as folder:
        reports = run(Path(folder), source["cases"])
    print(json.dumps(dict(storage="chdb", synthetic=True, commit=source["commit"],
                          working_tree_dirty=source["working_tree_dirty"], cases=reports), indent=2))
