# Query Caliper with MCP

The running Caliper server exposes 24 read-only tools over `POST /v1/mcp`. A local `caliper-mcp` process can forward JSON-RPC messages from a stdio client to that endpoint. The server needs no LLM credentials.

## Try the release gate

Start the [local demo](../README.md#1-minute-local-quickstart) first. In another terminal, run this request against the local server.

```bash
curl -fsS http://127.0.0.1:8080/v1/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{
    "jsonrpc": "2.0",
    "id": 1,
    "method": "tools/call",
    "params": {
      "name": "caliper_evaluate_gate",
      "arguments": {
        "app_id": "dev.caliper.demo",
        "platform": "android",
        "env": "prod",
        "baseline_version": "1.0.0",
        "candidate_version": "1.1.0"
      }
    }
  }'
```

For the seeded Android regression this request returns `verdict: block` and `exit_code: 2` inside the result. The HTTP request itself succeeds. For a shell exit status use [`caliper-gate`](release-safety.md).

| Candidate vs 1.0.0 | As shown, all adapters | Add `"adapter": "native"` to `arguments` |
| --- | --- | --- |
| 1.1.0 | BLOCK (2) | BLOCK (2) |
| 1.2.0 | GATED (3) | PASS (0) |

The regression can trigger blocking rules even when a metric lacks comparable samples. On the fixed version, mixing frame algorithms leaves the comparison gated. To reproduce the [CLI result](../README.md#local-demo), set the same app, platform, environment, baseline, candidate and adapter.

## Connect a stdio client

Build the bridge at the repository root with Go 1.23+. The second command checks that the server returns its tool definitions.

```bash
(cd server && go build -o bin/caliper-mcp ./cmd/caliper-mcp)
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' \
  | server/bin/caliper-mcp --server http://127.0.0.1:8080
```

For clients that use `mcpServers`, replace `command` with the absolute path to the binary you just built, or put its directory on the client's `PATH`.

```json
{
  "mcpServers": {
    "caliper-apm": {
      "command": "caliper-mcp",
      "args": ["--server", "http://127.0.0.1:8080"],
      "env": { "CALIPER_API_KEY": "${CALIPER_API_KEY}" }
    }
  }
}
```

Keep the `env` entry only if your client expands environment variables. For an authenticated deployment, set `CALIPER_API_KEY` in the bridge process environment using your client's secret settings. Scope the key to the intended application. Check which telemetry your client sends to its model provider before using production data.

Try asking the client to compare cold starts for `dev.caliper.demo` on Android, explain why `1.1.0` was blocked against `1.0.0` and show how many distinct installs contributed to each version.

[![caliper-apm/caliper MCP server](https://glama.ai/mcp/servers/caliper-apm/caliper/badges/score.svg)](https://glama.ai/mcp/servers/caliper-apm/caliper)

For session and layout tools use an authorized operator or admin credential scoped to the app. Supply an audit reason of at least four characters. Layout inspection requires an actual masked capture. Avoid putting identifiers or credentials in prompts.

## Investigations for Cursor, Claude Code, Codex and Antigravity

Example prompts for data and permissions available in your deployment
- *"Evaluate the release gate for Android `1.1.0` vs `1.0.0`, scan per-scene regressions, and explain the verdict."*
- *"Inspect the top Android crash fingerprint, pull its audited session timeline (`reason: INC-402`), and check the masked layout tree, if available, + slowest span before the crash."*
- *"Compare Flutter UI vs Raster jank, screen load TTID/TTFD, and `checkout.submit` P95 latency on `1.1.0`."*

<details>
<summary>中文排查示例</summary>

- *“评估 Android `1.1.0` 对比 `1.0.0` 的发版质量门禁，扫描各场景显著回归，解释门禁判定依据。”*
- *“查一下 Android 排第一的崩溃指纹，拉取对应会话时间线（`reason: INC-402`），再看看崩溃前的已脱敏的布局树（如有）和最慢 Span。”*
- *“排查 `1.1.0` 里 Flutter 的 UI vs Raster 掉帧拆分、各页面 TTID/TTFD 和 `checkout.submit` 的 P95 耗时。”*

</details>

## Tool directory

| Category | Tools | Access / Safety Policy |
|---|---|---|
| **Release & Regression (4)** | `caliper_overview`, `caliper_compare_releases`, `caliper_evaluate_gate`, `caliper_scan_regressions` | `PermReadAnalytics` + tenant `app_id` scope |
| **Stability & Debugging Context (5)** | `caliper_list_issues`, `caliper_inspect_issue`, `caliper_list_artifacts`, **`caliper_get_session_timeline`**, **`caliper_inspect_layout_snapshot`** | Bold tools require **`PermSessionLookup`** (`operator`/`admin` in RBAC; blocks `viewer`), audit `reason ≥ 4` chars & fail-closed immutable audit log; strips `install_hash`, rejects binary PNGs & unmasked artifacts |
| **Launches, Fluency, Resources & Spans (7)** | `caliper_startup_report` *(Cold + isolated Warm/Hot)*, `caliper_fluency_report` *(incl. Flutter UI/Raster)*, `caliper_resource_report`, `caliper_screen_loads` *(TTID/TTFD)*, `caliper_span_metrics` *(per-span P50–P99 & error %)*, `caliper_list_traces`, `caliper_inspect_trace` | `PermReadAnalytics` + bounded context budgets |
| **Network, Journeys & Trends (5)** | `caliper_network_report`, `caliper_network_samples`, `caliper_custom_journeys`, `caliper_timeseries`, `caliper_breakdown` | `PermReadAnalytics`; `install_hash` stripped on samples |
| **Builds, Symbols & Ops Health (3)** | `caliper_list_releases`, `caliper_list_symbols`, `caliper_ops_status` | `PermReadAnalytics`; alert `webhook_url` secrets & server storage paths redacted |

With [role-based access control](self-hosting.md) enabled, session and layout lookups require `operator` or `admin` access. Supply a meaningful audit `reason` of at least four characters. If the audit entry cannot be saved, the lookup fails. The layout tool accepts masked JSON trees only. Masked wireframe capture is off by default.
