#!/usr/bin/env bash
set -euo pipefail

# Week 3 End-to-End Chaos Lab Verification:
# Live caliper server + live mock-api + live caliper-symbols + real auto-symbolication + real Webhook delivery.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/caliper-chaos-e2e.XXXXXX)"
CALIPER_PORT=18180
MOCK_PORT=18190
HOOK_PORT=18195
API_KEY="chaos-e2e-key"

cleanup() {
  for pid in "${CALIPER_PID:-}" "${MOCK_PID:-}" "${HOOK_PID:-}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

START_MS="$(python3 -c 'import time; print(int(time.time()*1000))')"

echo "[1/6] Building Go binaries (caliper, caliper-symbols, mock-api)..."
(cd "$ROOT_DIR/server" && go build -o "$TMP_DIR/caliper" ./cmd/caliper)
(cd "$ROOT_DIR/packages/cli-symbols" && go build -o "$TMP_DIR/caliper-symbols" .)
(cd "$ROOT_DIR/demo-app/mock-api" && go build -o "$TMP_DIR/mock-api" .)

echo "[2/6] Starting live caliper server, mock-api, and local Webhook receiver..."
"$TMP_DIR/caliper" --addr "127.0.0.1:$CALIPER_PORT" --data-dir "$TMP_DIR/data" --api-key "$API_KEY" >"$TMP_DIR/caliper.log" 2>&1 &
CALIPER_PID=$!
"$TMP_DIR/mock-api" --addr "127.0.0.1:$MOCK_PORT" >"$TMP_DIR/mock.log" 2>&1 &
MOCK_PID=$!

python3 - "$HOOK_PORT" "$TMP_DIR/webhooks.jsonl" >"$TMP_DIR/hook.log" 2>&1 <<'PY' &
import sys, http.server
port = int(sys.argv[1])
out_path = sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(n).decode("utf-8", errors="replace")
        with open(out_path, "a", encoding="utf-8") as f:
            f.write(body + "\n")
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{"ok":true}')
    def log_message(self, *args): pass
http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
HOOK_PID=$!

for i in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:$CALIPER_PORT/healthz" >/dev/null 2>&1 && \
     curl -fsS "http://127.0.0.1:$MOCK_PORT/healthz" >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
done

echo "[3/6] Uploading R8, Hermes SourceMap v3, iOS dSYM, and Flutter DWARF symbol bundles via caliper-symbols..."
"$TMP_DIR/caliper-symbols" upload \
  --server "http://127.0.0.1:$CALIPER_PORT" --api-key "$API_KEY" \
  --app-id dev.caliper.demo --platform android --version 1.1.0 --build 110 \
  --git-sha 1100002abcdef --kind r8_mapping \
  --file "$ROOT_DIR/demo-app/chaos-lab/symbols/atlas-android-1.1.0-110.r8.txt" >/dev/null

"$TMP_DIR/caliper-symbols" upload \
  --server "http://127.0.0.1:$CALIPER_PORT" --api-key "$API_KEY" \
  --app-id dev.caliper.demo --platform android --version 1.1.0 --build 110 \
  --git-sha 1100002abcdef --kind hermes_sourcemap \
  --file "$ROOT_DIR/demo-app/chaos-lab/symbols/atlas-rn-1.1.0-110.sourcemap.json" >/dev/null

"$TMP_DIR/caliper-symbols" upload \
  --server "http://127.0.0.1:$CALIPER_PORT" --api-key "$API_KEY" \
  --app-id dev.caliper.demo --platform ios --version 1.1.0 --build 110 \
  --git-sha 1100002abcdef --kind dsym \
  --file "$ROOT_DIR/demo-app/chaos-lab/symbols/atlas-ios-1.1.0-110.dsym.json" >/dev/null

"$TMP_DIR/caliper-symbols" upload \
  --server "http://127.0.0.1:$CALIPER_PORT" --api-key "$API_KEY" \
  --app-id dev.caliper.demo --platform android --version 1.1.0 --build 110 \
  --git-sha 1100002abcdef --kind flutter_dwarf \
  --file "$ROOT_DIR/demo-app/chaos-lab/symbols/flutter-1.1.0-110/" >/dev/null

echo "[4/6] Configuring live Alert Rules (Feishu + Slack) & triggering mock-api Chaos (502 storm)..."
curl -fsS -X POST "http://127.0.0.1:$CALIPER_PORT/v1/alerts/rules" \
  -H "Content-Type: application/json" -H "X-Caliper-Key: $API_KEY" \
  -d "{
    \"rule_id\":\"rule-chaos-jank\",\"name\":\"Atlas Feed Jank Spike\",
    \"app_id\":\"dev.caliper.demo\",\"platform\":\"android\",\"env\":\"prod\",\"app_version\":\"1.1.0\",
    \"scene\":\"home_feed\",\"metric_id\":\"fluency_jank_rate_pct\",\"operator\":\"gt\",\"threshold\":5.0,
    \"min_samples\":10,\"webhook_url\":\"http://127.0.0.1:$HOOK_PORT/feishu\",\"webhook_format\":\"feishu\",
    \"cooldown_sec\":60,\"enabled\":true
  }" >/dev/null

curl -fsS -X POST "http://127.0.0.1:$CALIPER_PORT/v1/alerts/rules" \
  -H "Content-Type: application/json" -H "X-Caliper-Key: $API_KEY" \
  -d "{
    \"rule_id\":\"rule-chaos-api\",\"name\":\"Atlas API Success Drop\",
    \"app_id\":\"dev.caliper.demo\",\"platform\":\"android\",\"env\":\"prod\",\"app_version\":\"1.1.0\",
    \"metric_id\":\"network_api_success_rate_pct\",\"operator\":\"lt\",\"threshold\":95.0,
    \"min_samples\":10,\"webhook_url\":\"http://127.0.0.1:$HOOK_PORT/slack\",\"webhook_format\":\"slack\",
    \"cooldown_sec\":60,\"enabled\":true
  }" >/dev/null

curl -fsS -X POST "http://127.0.0.1:$MOCK_PORT/chaos/config" \
  -H "Content-Type: application/json" \
  -d '{"latency_ms":20,"error_rate":1.0,"ttft_delay_ms":10,"token_gap_ms":5}' >/dev/null

echo "[5/6] Firing live Chaos Lab faults & v1.12 telemetry against mock-api and caliper..."
python3 - "$CALIPER_PORT" "$MOCK_PORT" "$API_KEY" <<'PY'
import gzip, hashlib, json, struct, sys, time, urllib.error, urllib.request, zlib

caliper_url = f"http://127.0.0.1:{sys.argv[1]}"
mock_url = f"http://127.0.0.1:{sys.argv[2]}"
api_key = sys.argv[3]
now = int(time.time() * 1000)

# Call real mock-api 12 times under Chaos 502 injection and bucket actual durations.
http_fails = 0
buckets = [0] * 19
bounds = [16, 33, 50, 100, 250, 500, 750, 1000, 1500, 2000, 3000, 5000, 8000, 10000, 15000, 30000, 60000, 120000]
dur_sum = 0.0
for _ in range(12):
    t0 = time.perf_counter()
    try:
        urllib.request.urlopen(mock_url + "/api/v1/feed", timeout=5)
    except urllib.error.HTTPError as e:
        if e.code >= 500:
            http_fails += 1
    ms = (time.perf_counter() - t0) * 1000.0
    dur_sum += ms
    idx = next((i for i, b in enumerate(bounds) if ms <= b), 18)
    buckets[idx] += 1

assert http_fails == 12, f"expected 12 mock-api 502s, got {http_fails}"

def post_batch(resource, events):
    raw = json.dumps({"schema_version": 1, "sent_at_ms": now, "resource": resource, "events": events}).encode()
    req = urllib.request.Request(
        caliper_url + "/v1/ingest",
        data=gzip.compress(raw),
        headers={"Content-Type": "application/json", "Content-Encoding": "gzip", "X-Caliper-Key": api_key},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=10) as resp:
        assert resp.status == 202

def make_masked_png(width=32, height=48):
    def chunk(ctype, data):
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        for x in range(width):
            if y >= height - 6:
                rows.extend((245, 63, 63, 255))
            elif 4 <= x < width - 4 and 8 <= y < 24:
                rows.extend((78, 89, 105, 255))
            else:
                rows.extend((23, 28, 38, 255))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(rows))) + chunk(b"IEND", b"")

layout_doc = {
    "schema": "caliper.layout_snapshot.v1",
    "masked": True,
    "pii_mode": "zero_text_zero_image",
    "screen": "home_feed",
    "viewport": {"width": 1080, "height": 2400},
    "root": {
        "class": "android.widget.FrameLayout", "id": "root_container", "bounds": [0, 0, 1080, 2400],
        "children": [
            {"class": "android.widget.TextView", "id": "feed_title", "bounds": [32, 80, 420, 140], "masked": True},
            {"class": "android.widget.ImageView", "id": "hero_tile", "bounds": [32, 180, 1048, 820], "masked": True},
        ],
    },
}
layout_bytes = json.dumps(layout_doc, separators=(",", ":")).encode("utf-8")
layout_sha = hashlib.sha256(layout_bytes).hexdigest()
shot_bytes = make_masked_png(32, 48)
shot_sha = hashlib.sha256(shot_bytes).hexdigest()

chaos_session_id = "c4a05e2e-1112-4112-8112-000000000001"
chaos_trace_id = "aa11bb22cc33dd44ee55ff6677889900"
chaos_root_span_id = "1122334455667788"
chaos_child_span_id = "8877665544332211"

# Android Native + RN Chaos events + v1.12 session timeline, multi-launch, screen_load, spans & masked artifacts
android_res = {
    "app_id": "dev.caliper.demo", "platform": "android", "env": "prod",
    "app_version": "1.1.0", "build_number": "110", "git_sha": "1100002abcdef",
    "adapter": "react-native", "sdk_name": "caliper-android", "sdk_version": "1.12.0",
    "install_hash": "0123456789abcdef",
}
android_events = [
    {
        "event_id": "chaos-v112-cold-00", "kind": "startup", "occurred_at_ms": now - 4000, "contract_version": 1,
        "session_id": chaos_session_id, "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "total_duration_ms": 620.0, "native_init_ms": 210.0, "first_frame_ms": 180.0,
            "cold_start": True, "launch_type": "cold", "start_anchor": "process_start",
            "end_anchor": "first_content_frame", "result": "success",
        },
    },
    {
        "event_id": "chaos-v112-span-root", "kind": "span", "occurred_at_ms": now - 2200, "contract_version": 1,
        "session_id": chaos_session_id, "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "trace_id": chaos_trace_id, "span_id": chaos_root_span_id, "name": "home_feed.cold_hydrate",
            "start_time_ms": now - 2800, "duration_ms": 600.0, "status": "error",
            "attributes": {"release": "1.1.0", "cache.warm": "false"},
            "checkpoints": [{"name": "ttid_frame", "offset_ms": 220.0}, {"name": "data_bound", "offset_ms": 480.0}],
        },
    },
    {
        "event_id": "chaos-v112-span-child", "kind": "span", "occurred_at_ms": now - 2300, "contract_version": 1,
        "session_id": chaos_session_id, "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "trace_id": chaos_trace_id, "span_id": chaos_child_span_id, "parent_span_id": chaos_root_span_id,
            "name": "image_decoder.prefetch", "start_time_ms": now - 2650, "duration_ms": 350.0, "status": "error",
            "attributes": {"bitmap.count": "18"},
        },
    },
    {
        "event_id": "chaos-android-r8-crash", "kind": "crash", "occurred_at_ms": now, "contract_version": 1,
        "session_id": chaos_session_id, "scene": "home_feed",
        "payload": {
            "fingerprint": "fp-android-r8-decode-oom", "title": "OutOfMemoryError in a.b.c.a", "fatal": True,
            "frames": [
                {"module": "AtlasDemo", "symbol": "a.b.c.a", "line": 12, "in_app": True},
                {"module": "AtlasDemo", "symbol": "a.b.d.a", "line": 32, "in_app": True},
            ],
            "breadcrumbs": [
                {"timestamp_ms": now - 3500, "category": "lifecycle", "message": "cold_launch_complete"},
                {"timestamp_ms": now - 1500, "category": "navigation", "message": "scene:home_feed"},
                {"timestamp_ms": now - 200, "category": "memory", "message": "trim_level=RUNNING_CRITICAL"},
            ],
        },
    },
    {
        "event_id": "chaos-art-layout-01", "kind": "diagnostic_artifact", "occurred_at_ms": now + 1, "contract_version": 1,
        "session_id": chaos_session_id, "scene": "home_feed",
        "payload": {
            "artifact_type": "layout_snapshot", "trigger_event_id": "chaos-android-r8-crash", "trigger_kind": "crash",
            "content_type": "application/json", "size_bytes": len(layout_bytes), "sha256": layout_sha, "masked": True,
        },
    },
    {
        "event_id": "chaos-art-shot-01", "kind": "diagnostic_artifact", "occurred_at_ms": now + 2, "contract_version": 1,
        "session_id": chaos_session_id, "scene": "home_feed",
        "payload": {
            "artifact_type": "screenshot", "trigger_event_id": "chaos-android-r8-crash", "trigger_kind": "crash",
            "content_type": "image/png", "size_bytes": len(shot_bytes), "sha256": shot_sha, "masked": True,
            "width_px": 32, "height_px": 48,
        },
    },
    {
        "event_id": "chaos-rn-js-crash", "kind": "crash", "occurred_at_ms": now + 3, "contract_version": 1,
        "scene": "streaming_reader",
        "payload": {
            "fingerprint": "fp-rn-minified-stream-err", "title": "TypeError in minified bundle", "fatal": True,
            "frames": [
                {"module": "Hermes", "symbol": "at r (index.android.bundle:1:0)", "in_app": True},
                {"module": "Hermes", "symbol": "at p (index.android.bundle:1:24)", "in_app": True},
            ],
        },
    },
    {
        "event_id": "chaos-net-summary-1", "kind": "network_summary", "occurred_at_ms": now + 4, "contract_version": 1,
        "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "window_duration_ms": 30000, "call_count": 12,
            "failure_counts": {"http": http_fails},
            "duration_buckets": buckets, "duration_sum_ms": dur_sum,
        },
    },
]
# Add 9 more cold starts (total 10 cold) + 5 warm + 5 hot to verify strict launch_type isolation.
for i in range(1, 10):
    android_events.append({
        "event_id": f"chaos-v112-cold-{i:02d}", "kind": "startup", "occurred_at_ms": now - 5000 - i * 10,
        "contract_version": 1, "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "total_duration_ms": 600.0 + i * 5.0, "cold_start": True, "launch_type": "cold",
            "start_anchor": "process_start", "end_anchor": "first_content_frame", "result": "success",
        },
    })
for i in range(5):
    android_events.append({
        "event_id": f"chaos-v112-warm-{i:02d}", "kind": "startup", "occurred_at_ms": now - 6000 - i * 10,
        "contract_version": 1, "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "total_duration_ms": 140.0, "cold_start": False, "launch_type": "warm",
            "start_anchor": "activity_created", "end_anchor": "first_content_frame", "result": "success",
        },
    })
    android_events.append({
        "event_id": f"chaos-v112-hot-{i:02d}", "kind": "startup", "occurred_at_ms": now - 7000 - i * 10,
        "contract_version": 1, "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "total_duration_ms": 35.0, "cold_start": False, "launch_type": "hot",
            "start_anchor": "activity_resumed", "end_anchor": "first_content_frame", "result": "success",
        },
    })
# Add 12 screen_load events: 10 success (only 6 with TTFD -> gated < 10) + 2 aborted.
for i in range(10):
    sl_payload = {"screen_name": "home_feed", "ttid_ms": 300.0 + i * 10.0, "result": "success"}
    if i < 6:
        sl_payload["ttfd_ms"] = 800.0 + i * 20.0
    android_events.append({
        "event_id": f"chaos-v112-sl-ok-{i:02d}", "kind": "screen_load", "occurred_at_ms": now - 3000 + i * 15,
        "contract_version": 1, "session_id": chaos_session_id if i == 0 else None,
        "scene": "home_feed", "policy_id": "default_v1", "payload": sl_payload,
    })
for i in range(2):
    android_events.append({
        "event_id": f"chaos-v112-sl-ab-{i:02d}", "kind": "screen_load", "occurred_at_ms": now - 2500 + i * 15,
        "contract_version": 1, "scene": "home_feed", "policy_id": "default_v1",
        "payload": {"screen_name": "home_feed", "result": "aborted"},
    })
for ev in android_events:
    if ev.get("session_id") is None and "session_id" in ev:
        del ev["session_id"]

for i in range(12):
    android_events.append({
        "event_id": f"chaos-fluency-{i}", "kind": "fluency_window", "occurred_at_ms": now + 10 + i, "contract_version": 1,
        "scene": "home_feed", "policy_id": "default_v1",
        "payload": {
            "algorithm": "android_frame_metrics_deadline", "window_duration_ms": 30000,
            "frame_count": 1000, "jank_frame_count": 120,
            "stall_stack": ["a.b.c.a(SourceFile:12)", "a.b.d.a(SourceFile:32)"],
        },
    })
post_batch(android_res, android_events)

# Verify SHA-256 mismatch is rejected (400) before uploading exact masked binaries.
bad_req = urllib.request.Request(
    caliper_url + "/v1/diagnostics/artifacts/chaos-art-layout-01/upload",
    data=gzip.compress(b'{"tampered":true}'),
    headers={"Content-Type": "application/json", "Content-Encoding": "gzip", "X-Caliper-Key": api_key},
    method="POST",
)
try:
    urllib.request.urlopen(bad_req, timeout=5)
    raise AssertionError("expected HTTP 400 on sha256 mismatch")
except urllib.error.HTTPError as e:
    assert e.code == 400, f"expected 400 on sha256 mismatch, got {e.code}"

for ev_id, ctype, raw_bytes in [
    ("chaos-art-layout-01", "application/json", layout_bytes),
    ("chaos-art-shot-01", "image/png", shot_bytes),
]:
    up_req = urllib.request.Request(
        f"{caliper_url}/v1/diagnostics/artifacts/{ev_id}/upload",
        data=gzip.compress(raw_bytes),
        headers={"Content-Type": ctype, "Content-Encoding": "gzip", "X-Caliper-Key": api_key},
        method="POST",
    )
    with urllib.request.urlopen(up_req, timeout=10) as resp:
        assert resp.status == 200
        body = json.loads(resp.read())
        assert body["upload_status"] == "uploaded" and body["masked"] is True, body

# iOS Native Chaos crash
ios_res = {
    "app_id": "dev.caliper.demo", "platform": "ios", "env": "prod",
    "app_version": "1.1.0", "build_number": "110", "git_sha": "1100002abcdef",
    "adapter": "native", "sdk_name": "caliper-ios", "sdk_version": "1.12.0",
    "install_hash": "fedcba9876543210",
}
post_batch(ios_res, [{
    "event_id": "chaos-ios-native-crash", "kind": "crash", "occurred_at_ms": now + 3, "contract_version": 1,
    "scene": "home_feed",
    "payload": {
        "fingerprint": "fp-ios-image-decoder-exc", "title": "EXC_BAD_ACCESS at 0x10004228", "fatal": True,
        "frames": [
            {"module": "AtlasDemo", "symbol": "0x10004228", "address": "0x10004228", "in_app": True},
            {"module": "AtlasDemo", "symbol": "0x10008010", "address": "0x10008010", "in_app": True},
        ],
    },
}])

# Flutter Adapter Chaos batch (3-stage startup, UI+Raster fluency, dart:io traceparent, AOT Dart crash)
flutter_res = {
    "app_id": "dev.caliper.demo", "platform": "android", "env": "prod",
    "app_version": "1.1.0", "build_number": "110", "git_sha": "1100002abcdef",
    "adapter": "flutter", "sdk_name": "caliper-flutter", "sdk_version": "1.12.0",
    "install_hash": "abcdef0123456789",
}
post_batch(flutter_res, [
    {
        "event_id": "chaos-flutter-startup-1", "kind": "startup", "occurred_at_ms": now + 4, "contract_version": 1,
        "scene": "startup", "policy_id": "default_v1",
        "payload": {
            "total_duration_ms": 580.0, "native_init_ms": 110.0, "runtime_init_ms": 260.0, "first_frame_ms": 210.0,
            "cold_start": True, "launch_type": "cold", "start_anchor": "process_start", "end_anchor": "first_content_frame", "result": "success",
        },
    },
    {
        "event_id": "chaos-flutter-fluency-1", "kind": "fluency_window", "occurred_at_ms": now + 5, "contract_version": 1,
        "scene": "flutter_checkout", "policy_id": "default_v1",
        "payload": {
            "algorithm": "flutter_frame_timings", "window_duration_ms": 30000,
            "frame_count": 1000, "jank_frame_count": 48, "severe_jank_frame_count": 8,
            "ui_jank_frame_count": 32, "raster_jank_frame_count": 19, "refresh_rate_hz": 120,
        },
    },
    {
        "event_id": "chaos-flutter-net-1", "kind": "network_transport", "occurred_at_ms": now + 6, "contract_version": 1,
        "scene": "flutter_checkout", "policy_id": "default_v1",
        "payload": {
            "operation": "/v1/orders/:id", "method": "POST", "status_code": 200, "result": "success",
            "ttfb_ms": 74.0, "body_ms": 16.0, "total_ms": 90.0,
            "trace_id": "4bf92f3577b34da6a3ce929d0e0e4736", "span_id": "00f067aa0ba902b7",
        },
    },
    {
        "event_id": "chaos-flutter-aot-crash", "kind": "crash", "occurred_at_ms": now + 7, "contract_version": 1,
        "scene": "flutter_checkout",
        "payload": {
            "fingerprint": "fp-flutter-aot-checkout", "title": "StateError: Bad state: Empty cart", "fatal": True,
            "exception_type": "StateError", "thread_name": "1.ui",
            "frames": [
                {"module": "libapp.so", "symbol": "0xfc4f8", "address": "0xfc4f8", "in_app": True},
                {"module": "libapp.so", "symbol": "0xfa140", "address": "0xfa140", "in_app": True},
            ],
        },
    },
])
PY

echo "[6/6] Evaluating alerts & asserting symbolication, webhooks, and v1.12 timeline/spans/artifacts..."
curl -fsS -X POST "http://127.0.0.1:$CALIPER_PORT/v1/alerts/evaluate" -H "X-Caliper-Key: $API_KEY" > "$TMP_DIR/alerts.json"

python3 - "$CALIPER_PORT" "$TMP_DIR/alerts.json" "$TMP_DIR/webhooks.jsonl" "$START_MS" "$API_KEY" <<'PY'
import json, sys, time, urllib.request

base = f"http://127.0.0.1:{sys.argv[1]}"
api_key = sys.argv[5]

def get_json(path, auth=False):
    headers = {"X-Caliper-Key": api_key} if auth else {}
    req = urllib.request.Request(base + path, headers=headers)
    with urllib.request.urlopen(req, timeout=5) as r:
        assert r.status == 200
        return json.loads(r.read())

def get_raw(path, auth=True):
    headers = {"X-Caliper-Key": api_key} if auth else {}
    req = urllib.request.Request(base + path, headers=headers)
    with urllib.request.urlopen(req, timeout=5) as r:
        assert r.status == 200
        return r.read(), dict(r.headers.items())

# 1. Android R8 auto-symbolication + M3 sample_session_id / sample_event_id link
a = get_json("/v1/stability/issues/fp-android-r8-decode-oom?app_id=dev.caliper.demo&platform=android")
assert a["symbol_status"] == "symbolicated", a
assert a["sample_frames"][0]["file"] == "FeedImageDecoder.kt" and a["sample_frames"][0]["line"] == 92, a
assert a["sample_frames"][1]["file"] == "HomeFeedController.kt" and a["sample_frames"][1]["line"] == 62, a
assert a.get("sample_session_id") == "c4a05e2e-1112-4112-8112-000000000001", a
assert a.get("sample_event_id") == "chaos-android-r8-crash", a
print("  PASS Android R8 symbolication:", a["sample_frames"][0]["symbol"], f"({a['sample_frames'][0]['file']}:{a['sample_frames'][0]['line']})")

# 2. RN Hermes SourceMap v3 auto-symbolication
rn = get_json("/v1/stability/issues/fp-rn-minified-stream-err?app_id=dev.caliper.demo&platform=android")
assert rn["symbol_status"] == "symbolicated", rn
assert rn["sample_frames"][0]["file"] == "src/screens/StreamingReaderScreen.tsx" and rn["sample_frames"][0]["line"] == 10 and rn["sample_frames"][0]["symbol"] == "renderTokenChunk", rn
print("  PASS RN SourceMap v3 symbolication:", rn["sample_frames"][0]["symbol"], f"({rn['sample_frames'][0]['file']}:{rn['sample_frames'][0]['line']})")

# 3. iOS dSYM hex address auto-symbolication
ios = get_json("/v1/stability/issues/fp-ios-image-decoder-exc?app_id=dev.caliper.demo&platform=ios")
assert ios["symbol_status"] == "symbolicated", ios
assert ios["sample_frames"][0]["file"] == "Sources/AtlasDemo/ImageDecoder.swift" and ios["sample_frames"][0]["line"] == 84, ios
print("  PASS iOS dSYM symbolication:", ios["sample_frames"][0]["symbol"], f"({ios['sample_frames'][0]['file']}:{ios['sample_frames'][0]['line']})")

# 4. Flutter Dart AOT DWARF symbolication (with PC-1 return address on frame #1) + UI/Raster Fluency
flt = get_json("/v1/stability/issues/fp-flutter-aot-checkout?app_id=dev.caliper.demo&platform=android")
assert flt["symbol_status"] == "symbolicated", flt
assert flt["sample_frames"][0]["symbol"] == "CheckoutController.submitOrder" and flt["sample_frames"][0]["line"] == 142, flt
assert flt["sample_frames"][1]["symbol"] == "CartScreen._onPayTap" and flt["sample_frames"][1]["line"] == 88, flt
print("  PASS Flutter DWARF symbolication:", flt["sample_frames"][0]["symbol"], f"({flt['sample_frames'][0]['file']}:{flt['sample_frames'][0]['line']})")

flt_fl = get_json("/v1/analytics/fluency?app_id=dev.caliper.demo&platform=android&adapter=flutter")
assert len(flt_fl["scenes"]) == 1 and flt_fl["scenes"][0]["algorithm"] == "flutter_frame_timings", flt_fl
assert abs(flt_fl["scenes"][0]["ui_jank_rate_pct"] - 3.2) < 1e-6 and abs(flt_fl["scenes"][0]["raster_jank_rate_pct"] - 1.9) < 1e-6, flt_fl
print("  PASS Flutter UI/Raster fluency:", f"jank={flt_fl['scenes'][0]['jank_rate_pct']}% (UI={flt_fl['scenes'][0]['ui_jank_rate_pct']}% · Raster={flt_fl['scenes'][0]['raster_jank_rate_pct']}%)")

# 5. Fluency same-window stall stack auto-retrace
fl = get_json("/v1/analytics/fluency?app_id=dev.caliper.demo&platform=android&app_version=1.1.0&build_number=110&scene=home_feed")
stack0 = fl["scenes"][0]["sample_stall_stacks"][0][0]
assert "FeedImageDecoder.decodeSync(FeedImageDecoder.kt:92)" in stack0, fl
print("  PASS Fluency stall stack retrace:", stack0)

# 6. Real Webhook deliveries (Feishu + Slack)
alerts = json.load(open(sys.argv[2]))["outcomes"]
firing = [o for o in alerts if o["state"] == "firing" and o["incident"]["delivery_status"] == "delivered"]
assert len(firing) == 2, alerts
lines = [json.loads(line) for line in open(sys.argv[3]).read().strip().splitlines()]
assert len(lines) == 2, lines
assert any(d.get("msg_type") == "interactive" for d in lines), "missing Feishu card"
assert any("blocks" in d for d in lines), "missing Slack Block Kit"
print("  PASS Real Webhooks delivered (Feishu + Slack): 2/2 HTTP 200")

# 7. v1.12 Audited Session Timeline & Breadcrumbs
tl = get_json("/v1/sessions/c4a05e2e-1112-4112-8112-000000000001/timeline?platform=android&reason=CHAOS-E2E-TIMELINE", auth=True)
tl_kinds = {ev["kind"] for ev in tl["events"]}
assert {"startup", "screen_load", "span", "crash", "diagnostic_artifact"}.issubset(tl_kinds), tl_kinds
crash_ev = next(ev for ev in tl["events"] if ev["event_id"] == "chaos-android-r8-crash")
assert len(crash_ev.get("breadcrumbs", [])) == 3, crash_ev
print(f"  PASS v1.12 Session Timeline: {len(tl['events'])} events, kinds={sorted(tl_kinds)}, crash breadcrumbs=3")

# 8. v1.12 Launch-Type Isolation & Standalone Warm/Hot Analytics (warm/hot never pollute cold stats)
st = get_json("/v1/analytics/startup?app_id=dev.caliper.demo&platform=android&app_version=1.1.0&adapter=react-native")
assert st["success_count"] == 10, st
assert st["total_p50_ms"]["value"] is not None and st["total_p50_ms"]["value"] >= 580.0, st
assert st.get("warm") is not None and st["warm"]["success_count"] >= 1, st
assert st.get("hot") is not None and st["hot"]["success_count"] >= 1, st
print(f"  PASS v1.12 Launch-type isolation + Warm/Hot: cold={st['success_count']} (P50={st['total_p50_ms']['value']:.1f}ms), warm={st['warm']['success_count']}, hot={st['hot']['success_count']}")

# 9. v1.12 Screen Load TTID/TTFD Zero-Lie Analytics (TTID computed from 10 successes; TTFD gated at 6 < 10)
sl = get_json("/v1/analytics/screen-loads?app_id=dev.caliper.demo&platform=android&app_version=1.1.0")
hf = next(s for s in sl["screens"] if s["screen_name"] == "home_feed")
assert hf["total_count"] == 12 and hf["success_count"] == 10 and hf["aborted_count"] == 2, hf
assert hf["ttid_p90_ms"]["value"] is not None, hf
assert abs(hf["ttfd_coverage_pct"] - 60.0) < 1e-6, hf
assert hf["ttfd_p90_ms"]["value"] is None and hf["ttfd_p90_ms"]["missing_reason"] == "insufficient_samples", hf
print(f"  PASS v1.12 Screen Load Zero-Lie: TTID P90={hf['ttid_p90_ms']['value']:.1f}ms, TTFD cov=60% gated (n=6 < 10)")

# 10. v1.12 Generic Span Metrics, Waterfall & OTLP Trace Export
span_metrics = get_json("/v1/analytics/spans?app_id=dev.caliper.demo&platform=android&app_version=1.1.0")
assert span_metrics["count"] >= 2 and any(s["name"] == "home_feed.cold_hydrate" and s["root_count"] >= 1 for s in span_metrics["spans"]), span_metrics
traces = get_json("/v1/analytics/traces?app_id=dev.caliper.demo&platform=android&app_version=1.1.0")["traces"]
tr = next(t for t in traces if t["trace_id"] == "aa11bb22cc33dd44ee55ff6677889900")
assert tr["span_count"] == 2 and tr["error_count"] == 2, tr
sp_res = get_json("/v1/analytics/traces/aa11bb22cc33dd44ee55ff6677889900?app_id=dev.caliper.demo&platform=android")
assert len(sp_res["spans"]) == 2, sp_res
otlp = get_json("/v1/otlp/export/traces?app_id=dev.caliper.demo&platform=android&trace_id=aa11bb22cc33dd44ee55ff6677889900")
otlp_spans = [s for rs in otlp.get("resourceSpans", []) for ss in rs.get("scopeSpans", []) for s in ss.get("spans", [])]
assert len(otlp_spans) == 2, otlp
root_otlp = next(s for s in otlp_spans if s["name"] == "home_feed.cold_hydrate")
assert [e["name"] for e in root_otlp.get("events", [])] == ["ttid_frame", "data_bound"], root_otlp
print("  PASS v1.12 Span Metrics, Waterfall & OTLP Trace Export: aggregated metrics + 2 spans + 2 checkpoint events")

# 11. v1.12 Default-OFF Policy + Masked Artifact Serve + Audit Trail
pol = get_json("/v1/policy?app_id=dev.caliper.demo&platform=android&env=prod")
assert "diagnostic_artifact" not in pol.get("enabled_collectors", []), pol
arts = get_json("/v1/diagnostics/artifacts?app_id=dev.caliper.demo&platform=android&trigger_event_id=chaos-android-r8-crash")["artifacts"]
assert len(arts) == 2 and all(x["masked"] and x["upload_status"] == "uploaded" for x in arts), arts
lay_raw, lay_hdrs = get_raw("/v1/diagnostics/artifacts/chaos-art-layout-01/content?reason=CHAOS-ARTIFACT-VIEW", auth=True)
assert json.loads(lay_raw)["schema"] == "caliper.layout_snapshot.v1" and json.loads(lay_raw)["masked"] is True
assert "sandbox" in lay_hdrs.get("Content-Security-Policy", "") and lay_hdrs.get("X-Content-Type-Options") == "nosniff", lay_hdrs
shot_raw, shot_hdrs = get_raw("/v1/diagnostics/artifacts/chaos-art-shot-01/content?reason=CHAOS-ARTIFACT-VIEW", auth=True)
assert shot_raw.startswith(b"\x89PNG\r\n\x1a\n"), "invalid PNG bytes served"
assert "sandbox" in shot_hdrs.get("Content-Security-Policy", "") and shot_hdrs.get("X-Content-Type-Options") == "nosniff", shot_hdrs
aud = get_json("/v1/audit/logs?limit=20", auth=True)["audit_logs"]
aud_actions = {entry["action"] for entry in aud}
assert {"session_lookup", "artifact_view"}.issubset(aud_actions), aud_actions
print("  PASS v1.12 Default-OFF Policy + Masked Artifacts (JSON + PNG) + Immutable Audit Trail")

# 12. 24-Tool RBAC-Hardened MCP Server (end-to-end Streamable HTTP + audited session/layout reads)
def post_mcp(payload, auth=True):
    headers = {"Content-Type": "application/json", "MCP-Protocol-Version": "2025-06-18"}
    if auth:
        headers["X-Caliper-Key"] = api_key
    req = urllib.request.Request(base + "/v1/mcp", data=json.dumps(payload).encode(), headers=headers, method="POST")
    with urllib.request.urlopen(req, timeout=5) as r:
        assert r.status == 200
        return json.loads(r.read())

mcp_tools = post_mcp({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})["result"]["tools"]
assert len(mcp_tools) == 24, f"expected 24 MCP tools, got {len(mcp_tools)}"
# Anonymous viewer in single_api_key mode MUST be blocked from audited session timeline
unauth_tl = post_mcp({
    "jsonrpc": "2.0", "id": 2, "method": "tools/call",
    "params": {"name": "caliper_get_session_timeline", "arguments": {"session_id": "c4a05e2e-1112-4112-8112-000000000001", "reason": "CHAOS-MCP-ANON"}},
}, auth=False)["result"]
assert unauth_tl.get("isError") is True and "forbidden" in unauth_tl["content"][0]["text"], unauth_tl
# Authenticated admin/operator succeeds for audited timeline, layout snapshot, startup warm/hot, and span metrics
mcp_tl = post_mcp({
    "jsonrpc": "2.0", "id": 3, "method": "tools/call",
    "params": {"name": "caliper_get_session_timeline", "arguments": {"session_id": "c4a05e2e-1112-4112-8112-000000000001", "reason": "CHAOS-MCP-TIMELINE"}},
}, auth=True)["result"]
assert not mcp_tl.get("isError") and "chaos-android-r8-crash" in mcp_tl["content"][0]["text"], mcp_tl
mcp_lay = post_mcp({
    "jsonrpc": "2.0", "id": 4, "method": "tools/call",
    "params": {"name": "caliper_inspect_layout_snapshot", "arguments": {"event_id": "chaos-art-layout-01", "reason": "CHAOS-MCP-LAYOUT"}},
}, auth=True)["result"]
assert not mcp_lay.get("isError") and "caliper.layout_snapshot.v1" in mcp_lay["content"][0]["text"], mcp_lay
mcp_spans = post_mcp({
    "jsonrpc": "2.0", "id": 5, "method": "tools/call",
    "params": {"name": "caliper_span_metrics", "arguments": {"app_id": "dev.caliper.demo", "platform": "android", "app_version": "1.1.0"}},
}, auth=True)["result"]
assert not mcp_spans.get("isError") and "home_feed.cold_hydrate" in mcp_spans["content"][0]["text"], mcp_spans
print("  PASS 24-Tool RBAC MCP Server: tools/list=24, anon blocked, audited timeline + layout snapshot + span metrics")

elapsed_s = (int(time.time() * 1000) - int(sys.argv[4])) / 1000.0
assert elapsed_s < 15.0, f"exceeded 15s E2E gate: {elapsed_s:.2f}s"
print(f"  ALL 12 CHAOS E2E ASSERTIONS PASSED in {elapsed_s:.2f}s!")
PY
