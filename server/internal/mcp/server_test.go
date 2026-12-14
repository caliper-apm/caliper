package mcp

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/analytics"
	"github.com/caliper-apm/caliper/server/internal/auth"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
	"github.com/caliper-apm/caliper/server/internal/symbolicator"
)

func TestMCPServerInitializeListAndTools(t *testing.T) {
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	ctx := context.Background()
	ingestVersion := func(ver string, startupMS float64) {
		events := make([]protocol.Event, 0, 110)
		for i := 0; i < 110; i++ {
			events = append(events, protocol.Event{
				EventID:         fmt.Sprintf("mcp-st-%s-%03d", ver, i),
				Kind:            protocol.KindStartup,
				OccurredAtMS:    1763540000000 + int64(i*1000),
				ContractVersion: 1,
				Scene:           "startup",
				Payload:         json.RawMessage(fmt.Sprintf(`{"total_duration_ms":%.1f,"cold_start":true,"start_anchor":"process_start","end_anchor":"first_content_frame","result":"success"}`, startupMS+float64(i%5))),
			})
		}
		if ver == "1.1.0" {
			events = append(events, protocol.Event{
				EventID:         "mcp-crash-0001",
				Kind:            protocol.KindCrash,
				OccurredAtMS:    1763540500000,
				ContractVersion: 1,
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"fingerprint":"fp-npe-feed","title":"NullPointerException in FeedBinder","fatal":true,"exception_type":"java.lang.NullPointerException","frames":[{"symbol":"a.b.c","line":14,"in_app":true}]}`),
			})
		}
		for idx, ev := range events {
			ev.SampleRatePPM = 1000000
			ev.PolicyID = "default_v1"
			if _, err := store.IngestBatch(ctx, &protocol.BatchEnvelope{
				SchemaVersion: 1,
				SentAtMS:      1763540000000,
				Resource: protocol.Resource{
					AppID: "dev.caliper.mcp", Platform: "android", Env: "prod",
					AppVersion: ver, BuildNumber: "100", Adapter: "native",
					SDKName: "caliper-android", SDKVersion: "1.10.0", InstallHash: fmt.Sprintf("%016x", idx+1),
				},
				Events: []protocol.Event{ev},
			}); err != nil {
				t.Fatalf("ingest %s: %v", ver, err)
			}
		}
	}
	ingestVersion("1.0.0", 520)
	ingestVersion("1.1.0", 1420)

	// Upload a tiny R8 mapping so caliper_inspect_issue proves live symbolication!
	r8Mapping := []byte("com.example.FeedBinder -> a.b:\n    14:14:void bindCard(int):42:42 -> c\n")
	if _, err := store.SaveSymbol(ctx, storage.SymbolRecord{
		SymbolID:    "sym-r8-110",
		AppID:       "dev.caliper.mcp",
		Platform:    "android",
		Env:         "prod",
		AppVersion:  "1.1.0",
		BuildNumber: "100",
		Kind:        "r8_mapping",
	}, r8Mapping); err != nil {
		t.Fatalf("save symbol: %v", err)
	}

	srv := NewServer(store, store, analytics.New(store), symbolicator.NewService(store))

	// 1. initialize
	initResp, notif := srv.HandleRequest(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`1`),
		Method:  "initialize",
		Params:  json.RawMessage(`{"protocolVersion":"2025-03-26"}`),
	})
	if notif || initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: resp=%+v notif=%v", initResp, notif)
	}

	// 2. notification returns no body
	nResp, isNotif := srv.HandleRequest(ctx, RPCRequest{
		JSONRPC: "2.0",
		Method:  "notifications/initialized",
	})
	if !isNotif || nResp != nil {
		t.Fatalf("expected notification no-op, got resp=%+v isNotif=%v", nResp, isNotif)
	}

	// 3. tools/list
	listResp, _ := srv.HandleRequest(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`2`),
		Method:  "tools/list",
	})
	if listResp == nil || listResp.Error != nil {
		t.Fatalf("tools/list failed: %+v", listResp)
	}
	listMap := listResp.Result.(map[string]any)
	tools := listMap["tools"].([]ToolDefinition)
	if len(tools) != 24 {
		t.Fatalf("expected 24 MCP tools, got %d", len(tools))
	}
	seenTools := map[string]struct{}{}
	for _, td := range tools {
		if _, dup := seenTools[td.Name]; dup {
			t.Fatalf("duplicate MCP tool name: %s", td.Name)
		}
		seenTools[td.Name] = struct{}{}
	}

	// 4. caliper_evaluate_gate should BLOCK 1.1.0 vs 1.0.0
	gateResp, _ := srv.HandleRequest(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`3`),
		Method:  "tools/call",
		Params:  json.RawMessage(`{"name":"caliper_evaluate_gate","arguments":{"app_id":"dev.caliper.mcp","platform":"android","baseline_version":"1.0.0","candidate_version":"1.1.0","min_samples":100}}`),
	})
	gateRes := gateResp.Result.(CallToolResult)
	if gateRes.IsError || !strings.Contains(gateRes.Content[0].Text, `"verdict": "block"`) {
		t.Fatalf("expected BLOCK verdict from caliper_evaluate_gate, got %+v", gateRes)
	}

	// 5. caliper_inspect_issue should return symbolicated FeedBinder.bindCard
	inspResp, _ := srv.HandleRequest(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`4`),
		Method:  "tools/call",
		Params:  json.RawMessage(`{"name":"caliper_inspect_issue","arguments":{"fingerprint":"fp-npe-feed","app_id":"dev.caliper.mcp","platform":"android","app_version":"1.1.0"}}`),
	})
	inspRes := inspResp.Result.(CallToolResult)
	if inspRes.IsError || !strings.Contains(inspRes.Content[0].Text, "com.example.FeedBinder.bindCard") {
		t.Fatalf("expected symbolicated FeedBinder.bindCard in inspect response, got %+v", inspRes)
	}
}

func TestMCPServerRBACScopeAndPayloadBounding(t *testing.T) {
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	ctx := context.Background()
	ingestApp := func(appID, fp string, extraFrames int) {
		frames := make([]protocol.StackFrame, 0, extraFrames)
		for i := 0; i < extraFrames; i++ {
			frames = append(frames, protocol.StackFrame{Symbol: fmt.Sprintf("com.app.Frame%02d.run", i), Line: i + 1, InApp: true})
		}
		crumbs := make([]protocol.Breadcrumb, 0, 32)
		for i := 0; i < 32; i++ {
			crumbs = append(crumbs, protocol.Breadcrumb{TimestampMS: 1763540000000 + int64(i*100), Category: "ui", Message: fmt.Sprintf("tap-%d", i)})
		}
		payload, _ := json.Marshal(protocol.StabilityPayload{
			Fingerprint:   fp,
			Title:         "Crash in " + appID,
			Fatal:         true,
			ExceptionType: "RuntimeException",
			Frames:        frames,
			Breadcrumbs:   crumbs,
		})
		if _, err := store.IngestBatch(ctx, &protocol.BatchEnvelope{
			SchemaVersion: 1,
			SentAtMS:      1763540000000,
			Resource: protocol.Resource{
				AppID: appID, Platform: "android", Env: "prod",
				AppVersion: "1.0.0", BuildNumber: "100", Adapter: "native",
				SDKName: "caliper-android", SDKVersion: "1.10.0", InstallHash: "0123456789abcdef",
			},
			Events: []protocol.Event{{
				EventID: "ev-" + appID, Kind: protocol.KindCrash, OccurredAtMS: 1763540000000,
				ContractVersion: 1, Scene: "home", Payload: payload,
			}},
		}); err != nil {
			t.Fatalf("ingest %s: %v", appID, err)
		}
	}
	ingestApp("app.alpha", "fp-alpha", 48)
	ingestApp("app.beta", "fp-beta", 4)

	srv := NewServer(store, store, analytics.New(store), symbolicator.NewService(store))

	// 1. Negotiate 2025-06-18 protocol version cleanly.
	initResp, _ := srv.HandleRequest(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`1`),
		Method:  "initialize",
		Params:  json.RawMessage(`{"protocolVersion":"2025-06-18"}`),
	})
	if initResp == nil || initResp.Result.(map[string]any)["protocolVersion"] != "2025-06-18" {
		t.Fatalf("expected negotiated protocolVersion 2025-06-18, got %+v", initResp)
	}

	// 2. Single-app scoped principal calling caliper_list_issues with empty app_id auto-scopes to app.alpha only.
	alphaPrincipal := auth.Principal{Actor: "alpha-viewer", Role: auth.RoleViewer, AppIDs: []string{"app.alpha"}, Mode: "rbac"}
	listResp, _ := srv.HandleRequestWithPrincipal(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`2`),
		Method:  "tools/call",
		Params:  json.RawMessage(`{"name":"caliper_list_issues","arguments":{"platform":"android"}}`),
	}, alphaPrincipal)
	listRes := listResp.Result.(CallToolResult)
	if listRes.IsError || !strings.Contains(listRes.Content[0].Text, "fp-alpha") || strings.Contains(listRes.Content[0].Text, "fp-beta") {
		t.Fatalf("expected auto-scoped app.alpha issues only, got %+v", listRes)
	}

	// 3. Cross-tenant access attempt to app.beta MUST be rejected with forbidden_app_scope.
	crossResp, _ := srv.HandleRequestWithPrincipal(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`3`),
		Method:  "tools/call",
		Params:  json.RawMessage(`{"name":"caliper_overview","arguments":{"app_id":"app.beta","platform":"android"}}`),
	}, alphaPrincipal)
	crossRes := crossResp.Result.(CallToolResult)
	if !crossRes.IsError || !strings.Contains(crossRes.Content[0].Text, "forbidden_app_scope") {
		t.Fatalf("expected forbidden_app_scope for cross-app MCP call, got %+v", crossRes)
	}

	// 4. Multi-app scoped principal omitting app_id MUST be rejected (no cross-tenant wildcard).
	multiPrincipal := auth.Principal{Actor: "multi-viewer", Role: auth.RoleViewer, AppIDs: []string{"app.alpha", "app.beta"}, Mode: "rbac"}
	wildResp, _ := srv.HandleRequestWithPrincipal(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`4`),
		Method:  "tools/call",
		Params:  json.RawMessage(`{"name":"caliper_overview","arguments":{"platform":"android"}}`),
	}, multiPrincipal)
	wildRes := wildResp.Result.(CallToolResult)
	if !wildRes.IsError || !strings.Contains(wildRes.Content[0].Text, "forbidden_app_scope") {
		t.Fatalf("expected forbidden_app_scope for multi-app wildcard MCP call, got %+v", wildRes)
	}

	// 5. Inspect issue enforces frame/breadcrumb bounding and reports truncation honestly.
	inspResp, _ := srv.HandleRequestWithPrincipal(ctx, RPCRequest{
		JSONRPC: "2.0",
		ID:      json.RawMessage(`5`),
		Method:  "tools/call",
		Params:  json.RawMessage(`{"name":"caliper_inspect_issue","arguments":{"fingerprint":"fp-alpha","platform":"android"}}`),
	}, alphaPrincipal)
	inspRes := inspResp.Result.(CallToolResult)
	if inspRes.IsError || !strings.Contains(inspRes.Content[0].Text, `"omitted_frames": 16`) || !strings.Contains(inspRes.Content[0].Text, `"omitted_breadcrumbs": 2`) {
		t.Fatalf("expected bounded frames/breadcrumbs with honest truncation counts, got %+v", inspRes)
	}
}

func TestMCPServerExtendedToolsAndAuditRBAC(t *testing.T) {
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	ctx := context.Background()
	sessionID := "sess-mcp-0001"
	traceID := "4bf92f3577b34da6a3ce929d0e0e4736"
	layoutJSON := []byte(`{"schema":"caliper.layout_snapshot.v1","root":{"cls":"FrameLayout","bounds":[0,0,1080,2400]}}`)
	layoutSHA := strings.Repeat("aa", 32)
	pngSHA := strings.Repeat("bb", 32)

	events := make([]protocol.Event, 0, 80)
	baseTS := int64(1763540000000)
	for i := 0; i < 12; i++ {
		events = append(events,
			protocol.Event{
				EventID: fmt.Sprintf("mcp-cold-%02d", i), Kind: protocol.KindStartup, OccurredAtMS: baseTS + int64(i*1000),
				ContractVersion: 1, SessionID: sessionID, Scene: "startup",
				Payload: json.RawMessage(fmt.Sprintf(`{"total_duration_ms":%.1f,"native_init_ms":120,"first_frame_ms":180,"cold_start":true,"launch_type":"cold","start_anchor":"process_start","end_anchor":"first_content_frame","result":"success"}`, 600+float64(i*10))),
			},
			protocol.Event{
				EventID: fmt.Sprintf("mcp-warm-%02d", i), Kind: protocol.KindStartup, OccurredAtMS: baseTS + 20000 + int64(i*1000),
				ContractVersion: 1, SessionID: sessionID, Scene: "startup",
				Payload: json.RawMessage(fmt.Sprintf(`{"total_duration_ms":%.1f,"cold_start":false,"launch_type":"warm","start_anchor":"activity_restart","end_anchor":"first_content_frame","result":"success"}`, 220+float64(i*5))),
			},
			protocol.Event{
				EventID: fmt.Sprintf("mcp-hot-%02d", i), Kind: protocol.KindStartup, OccurredAtMS: baseTS + 40000 + int64(i*1000),
				ContractVersion: 1, SessionID: sessionID, Scene: "startup",
				Payload: json.RawMessage(fmt.Sprintf(`{"total_duration_ms":%.1f,"cold_start":false,"launch_type":"hot","start_anchor":"activity_resume","end_anchor":"first_content_frame","result":"success"}`, 80+float64(i*2))),
			},
			protocol.Event{
				EventID: fmt.Sprintf("mcp-sl-%02d", i), Kind: protocol.KindScreenLoad, OccurredAtMS: baseTS + 60000 + int64(i*1000),
				ContractVersion: 1, SessionID: sessionID, Scene: "checkout",
				Payload: json.RawMessage(fmt.Sprintf(`{"screen_name":"checkout","ttid_ms":%.1f,"ttfd_ms":%.1f,"result":"success"}`, 250+float64(i*5), 650+float64(i*10))),
			},
			protocol.Event{
				EventID: fmt.Sprintf("mcp-sp-%02d", i), Kind: protocol.KindSpan, OccurredAtMS: baseTS + 80000 + int64(i*1000),
				ContractVersion: 1, SessionID: sessionID, Scene: "checkout",
				Payload: json.RawMessage(fmt.Sprintf(`{"trace_id":"%s","span_id":"%016x","name":"checkout.submit","start_time_ms":%d,"duration_ms":%.1f,"status":"ok","checkpoints":[{"name":"validated","offset_ms":40}]}`, traceID, i+1, baseTS+80000+int64(i*1000), 180+float64(i*10))),
			},
		)
	}
	events = append(events,
		protocol.Event{
			EventID: "mcp-fl-01", Kind: protocol.KindFluencyWindow, OccurredAtMS: baseTS + 100000,
			ContractVersion: 1, SessionID: sessionID, Scene: "home_feed",
			Payload: json.RawMessage(`{"algorithm":"flutter_frame_timings","window_duration_ms":10000,"frame_count":600,"jank_frame_count":24,"ui_jank_frame_count":18,"raster_jank_frame_count":6}`),
		},
		protocol.Event{
			EventID: "mcp-res-01", Kind: protocol.KindResourceWindow, OccurredAtMS: baseTS + 101000,
			ContractVersion: 1, SessionID: sessionID, Scene: "home_feed",
			Payload: json.RawMessage(`{"window_duration_ms":10000,"memory_kind":"android_pss_kib","cpu_pct":18.5,"memory_peak_kib":262144,"sample_count":10}`),
		},
		protocol.Event{
			EventID: "mcp-net-sum-01", Kind: protocol.KindNetworkSummary, OccurredAtMS: baseTS + 102000,
			ContractVersion: 1, SessionID: sessionID, Scene: "home_feed",
			Payload: json.RawMessage(`{"window_duration_ms":30000,"call_count":25,"failure_counts":{"http":1,"business":0,"parse":0,"network":1,"timeout":0},"duration_buckets":[0,0,5,10,8,2,0,0,0,0,0,0,0,0,0,0,0,0,0],"duration_sum_ms":4500}`),
		},
		protocol.Event{
			EventID: "mcp-net-tr-01", Kind: protocol.KindNetworkStage, OccurredAtMS: baseTS + 103000,
			ContractVersion: 1, SessionID: sessionID, Scene: "home_feed",
			Payload: json.RawMessage(`{"operation":"/api/v1/checkout","method":"POST","status_code":502,"result":"failed","dns_ms":12,"tcp_ms":24,"tls_ms":36,"ttfb_ms":140,"body_ms":20,"total_ms":232,"trace_id":"` + traceID + `","span_id":"00000000000000ff"}`),
		},
		protocol.Event{
			EventID: "mcp-jrn-01", Kind: protocol.KindCustomScene, OccurredAtMS: baseTS + 104000,
			ContractVersion: 1, SessionID: sessionID, Scene: "checkout",
			Payload: json.RawMessage(`{"journey_name":"order_submit","duration_ms":480,"status":"success","stages":[{"name":"validate","duration_ms":80},{"name":"pay","duration_ms":400}]}`),
		},
		protocol.Event{
			EventID: "mcp-art-layout", Kind: protocol.KindDiagnosticArtifact, OccurredAtMS: baseTS + 105000,
			ContractVersion: 1, SessionID: sessionID, Scene: "checkout",
			Payload: json.RawMessage(fmt.Sprintf(`{"artifact_type":"layout_snapshot","trigger_event_id":"mcp-crash-x","trigger_kind":"crash","content_type":"application/json","size_bytes":%d,"sha256":"%s","masked":true}`, len(layoutJSON), layoutSHA)),
		},
		protocol.Event{
			EventID: "mcp-art-png", Kind: protocol.KindDiagnosticArtifact, OccurredAtMS: baseTS + 105100,
			ContractVersion: 1, SessionID: sessionID, Scene: "checkout",
			Payload: json.RawMessage(fmt.Sprintf(`{"artifact_type":"screenshot","trigger_event_id":"mcp-crash-x","trigger_kind":"crash","content_type":"image/png","size_bytes":16,"sha256":"%s","masked":true,"width_px":360,"height_px":640}`, pngSHA)),
		},
	)

	ir, err := store.IngestBatch(ctx, &protocol.BatchEnvelope{
		SchemaVersion: 1, SentAtMS: baseTS,
		Resource: protocol.Resource{
			AppID: "app.alpha", Platform: "android", Env: "prod",
			AppVersion: "1.12.0", BuildNumber: "112", Adapter: "flutter",
			SDKName: "caliper-flutter", SDKVersion: "1.12.0", InstallHash: "0123456789abcdef",
		},
		Events: events,
	})
	if err != nil || ir.Rejected != 0 {
		t.Fatalf("ingest extended batch failed: err=%v result=%+v", err, ir)
	}
	if _, err := store.SaveDiagnosticArtifactBlob(ctx, "mcp-art-layout", "application/json", layoutJSON); err != nil {
		t.Fatalf("save layout blob: %v", err)
	}
	_ = store.MarkDiagnosticArtifactUploaded(ctx, "mcp-art-layout")
	if _, err := store.UpsertAlertRule(ctx, storage.AlertRule{
		RuleID: "rule-sec", Name: "High Startup", AppID: "app.alpha", Platform: "android", Env: "prod",
		MetricID: "startup_cold_p95_ms", Operator: "gt", Threshold: 1000, MinSamples: 20,
		WebhookURL: "https://hooks.example.com/secret-token-never-leak", WebhookFormat: "slack", Enabled: true,
	}); err != nil {
		t.Fatalf("upsert alert rule: %v", err)
	}

	srv := NewServer(store, store, analytics.New(store), symbolicator.NewService(store))
	viewer := auth.Principal{Actor: "alpha-viewer", Role: auth.RoleViewer, AppIDs: []string{"app.alpha"}, Mode: "rbac"}
	operator := auth.Principal{Actor: "alpha-op", Role: auth.RoleOperator, AppIDs: []string{"app.alpha"}, Mode: "rbac"}
	betaOp := auth.Principal{Actor: "beta-op", Role: auth.RoleOperator, AppIDs: []string{"app.beta"}, Mode: "rbac"}

	call := func(p auth.Principal, tool, argsJSON string) CallToolResult {
		t.Helper()
		resp, _ := srv.HandleRequestWithPrincipal(WithRemoteIP(ctx, "10.0.0.5:4321"), RPCRequest{
			JSONRPC: "2.0", ID: json.RawMessage(`1`), Method: "tools/call",
			Params: json.RawMessage(fmt.Sprintf(`{"name":%q,"arguments":%s}`, tool, argsJSON)),
		}, p)
		if resp == nil || resp.Error != nil {
			t.Fatalf("rpc error calling %s: %+v", tool, resp)
		}
		return resp.Result.(CallToolResult)
	}

	// 1. Read-only analytics & ops tools succeed for viewer within app.alpha scope.
	stRes := call(viewer, "caliper_startup_report", `{"platform":"android"}`)
	if stRes.IsError || !strings.Contains(stRes.Content[0].Text, `"launch_type": "warm"`) || !strings.Contains(stRes.Content[0].Text, `"launch_type": "hot"`) {
		t.Fatalf("expected isolated warm/hot in caliper_startup_report, got: %+v", stRes)
	}
	flRes := call(viewer, "caliper_fluency_report", `{"platform":"android"}`)
	if flRes.IsError || !strings.Contains(flRes.Content[0].Text, `"ui_jank_rate_pct"`) {
		t.Fatalf("expected flutter UI/Raster fluency report, got: %+v", flRes)
	}
	if r := call(viewer, "caliper_resource_report", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"android_pss_kib"`) {
		t.Fatalf("unexpected resource report: %+v", r)
	}
	if r := call(viewer, "caliper_screen_loads", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"ttfd_coverage_pct": 100`) {
		t.Fatalf("unexpected screen_loads: %+v", r)
	}
	if r := call(viewer, "caliper_span_metrics", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"checkout.submit"`) {
		t.Fatalf("unexpected span_metrics: %+v", r)
	}
	if r := call(viewer, "caliper_list_traces", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, traceID) {
		t.Fatalf("unexpected list_traces: %+v", r)
	}
	if r := call(viewer, "caliper_inspect_trace", fmt.Sprintf(`{"trace_id":%q}`, traceID)); r.IsError || !strings.Contains(r.Content[0].Text, `"validated"`) {
		t.Fatalf("unexpected inspect_trace: %+v", r)
	}
	if r := call(viewer, "caliper_network_report", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"/api/v1/checkout"`) {
		t.Fatalf("unexpected network_report: %+v", r)
	}
	if r := call(viewer, "caliper_network_samples", `{"platform":"android","only_issues":true}`); r.IsError || strings.Contains(r.Content[0].Text, "0123456789abcdef") {
		t.Fatalf("network_samples should succeed and strip install_hash: %+v", r)
	}
	if r := call(viewer, "caliper_custom_journeys", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"order_submit"`) {
		t.Fatalf("unexpected custom_journeys: %+v", r)
	}
	if r := call(viewer, "caliper_timeseries", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"points"`) {
		t.Fatalf("unexpected timeseries: %+v", r)
	}
	if r := call(viewer, "caliper_breakdown", `{"platform":"android","dimension":"adapter"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"flutter"`) {
		t.Fatalf("unexpected breakdown: %+v", r)
	}
	if r := call(viewer, "caliper_list_releases", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"1.12.0"`) {
		t.Fatalf("unexpected list_releases: %+v", r)
	}
	if r := call(viewer, "caliper_list_symbols", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"symbols"`) {
		t.Fatalf("unexpected list_symbols: %+v", r)
	}
	if r := call(viewer, "caliper_list_artifacts", `{"platform":"android"}`); r.IsError || !strings.Contains(r.Content[0].Text, `"mcp-art-layout"`) || strings.Contains(r.Content[0].Text, "0123456789abcdef") {
		t.Fatalf("list_artifacts should succeed and strip install_hash: %+v", r)
	}
	opsRes := call(viewer, "caliper_ops_status", `{"platform":"android"}`)
	if opsRes.IsError || strings.Contains(opsRes.Content[0].Text, "secret-token-never-leak") || !strings.Contains(opsRes.Content[0].Text, `"rule-sec"`) {
		t.Fatalf("ops_status must include alert metadata and never leak webhook_url: %+v", opsRes)
	}

	// 2. RBAC privilege boundary: viewer is strictly forbidden from audited session & layout reads.
	if r := call(viewer, "caliper_get_session_timeline", fmt.Sprintf(`{"session_id":%q,"reason":"INC-1001"}`, sessionID)); !r.IsError || !strings.Contains(r.Content[0].Text, "forbidden") {
		t.Fatalf("viewer MUST be forbidden from caliper_get_session_timeline, got: %+v", r)
	}
	if r := call(viewer, "caliper_inspect_layout_snapshot", `{"event_id":"mcp-art-layout","reason":"INC-1001"}`); !r.IsError || !strings.Contains(r.Content[0].Text, "forbidden") {
		t.Fatalf("viewer MUST be forbidden from caliper_inspect_layout_snapshot, got: %+v", r)
	}

	// 3. Operator validation: short reason rejected, cross-tenant event_id rejected, binary PNG rejected.
	if r := call(operator, "caliper_get_session_timeline", fmt.Sprintf(`{"session_id":%q,"reason":"no"}`, sessionID)); !r.IsError || !strings.Contains(r.Content[0].Text, "missing_audit_reason") {
		t.Fatalf("expected missing_audit_reason, got: %+v", r)
	}
	if r := call(betaOp, "caliper_inspect_layout_snapshot", `{"event_id":"mcp-art-layout","reason":"INC-1002"}`); !r.IsError || !strings.Contains(r.Content[0].Text, "forbidden_app_scope") {
		t.Fatalf("cross-tenant operator MUST be blocked from app.alpha layout snapshot, got: %+v", r)
	}
	if r := call(operator, "caliper_inspect_layout_snapshot", `{"event_id":"mcp-art-png","reason":"INC-1002"}`); !r.IsError || !strings.Contains(r.Content[0].Text, "unsupported_artifact_type") {
		t.Fatalf("binary PNG must be rejected by caliper_inspect_layout_snapshot, got: %+v", r)
	}

	// 4. Operator with valid reason succeeds and writes immutable audit logs.
	tlRes := call(operator, "caliper_get_session_timeline", fmt.Sprintf(`{"session_id":%q,"reason":"INC-1001-triage"}`, sessionID))
	if tlRes.IsError || !strings.Contains(tlRes.Content[0].Text, `"target_type": "session_id"`) {
		t.Fatalf("expected audited session timeline, got: %+v", tlRes)
	}
	layRes := call(operator, "caliper_inspect_layout_snapshot", `{"event_id":"mcp-art-layout","reason":"INC-1001-layout"}`)
	if layRes.IsError || !strings.Contains(layRes.Content[0].Text, `"caliper.layout_snapshot.v1"`) {
		t.Fatalf("expected audited layout snapshot JSON, got: %+v", layRes)
	}

	logs, err := store.ListAuditLogs(ctx, 20)
	if err != nil {
		t.Fatalf("list audit logs: %v", err)
	}
	sawSession, sawArtifact := false, false
	for _, l := range logs {
		if l.Action == "session_lookup" && l.TargetHash == sessionID && l.Reason == "INC-1001-triage" && l.RemoteIP == "10.0.0.5:4321" {
			sawSession = true
		}
		if l.Action == "artifact_view" && l.TargetHash == "mcp-art-layout" && l.Reason == "INC-1001-layout" {
			sawArtifact = true
		}
	}
	if !sawSession || !sawArtifact {
		t.Fatalf("expected persisted session_lookup and artifact_view audit entries, got: %+v", logs)
	}
}
