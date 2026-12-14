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

On a fresh replay the tool reports `verdict: gated` and `exit_code: 3` in the result. The request itself succeeds. A deployment job should use [`caliper-gate`](release-safety.md) to get a shell exit status.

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
      "args": ["--server", "http://127.0.0.1:8080"]
    }
  }
}
```

For an authenticated deployment, set `CALIPER_API_KEY` in the bridge process environment using your client's secret settings. Scope the key to the intended application. Check which telemetry your client sends to its model provider before using production data.

Try asking the client to compare cold starts for `dev.caliper.demo` on Android, explain why `1.1.0` is gated against `1.0.0`, and show how many distinct installs contributed to each version.

## Tool directory

| Task | Tools |
| --- | --- |
| Compare releases | `caliper_overview`, `caliper_compare_releases`, `caliper_evaluate_gate`, `caliper_scan_regressions` |
| Investigate a crash | `caliper_list_issues`, `caliper_inspect_issue`, `caliper_list_artifacts` |
| Inspect sensitive context | `caliper_get_session_timeline`, `caliper_inspect_layout_snapshot` |
| Diagnose app performance | `caliper_startup_report`, `caliper_fluency_report`, `caliper_resource_report`, `caliper_screen_loads` |
| Follow a trace | `caliper_span_metrics`, `caliper_list_traces`, `caliper_inspect_trace` |
| Examine network traffic and journeys | `caliper_network_report`, `caliper_network_samples`, `caliper_custom_journeys` |
| Explore trends | `caliper_timeseries`, `caliper_breakdown` |
| Check builds and operations | `caliper_list_releases`, `caliper_list_symbols`, `caliper_ops_status` |

With [role-based access control](self-hosting.md) enabled, session and layout lookups require `operator` or `admin` access. Supply a meaningful audit `reason` of at least four characters. If the audit entry cannot be saved, the lookup fails. The layout tool accepts masked JSON trees only. Masked wireframe capture is off by default.
