package collector

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/caliper-apm/caliper/server/internal/analytics"
	"github.com/caliper-apm/caliper/server/internal/auth"
	"github.com/caliper-apm/caliper/server/internal/otlp"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
	"github.com/caliper-apm/caliper/server/internal/storage/objectstore"
)

func TestM5ScreenLoadsTracesAndOTLPSpanExport(t *testing.T) {
	store, err := storage.OpenEmbedded(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	// Capture async OTLP push payloads too.
	var pushedSpans int
	otlpSink := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req otlp.ExportTraceServiceRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err == nil {
			for _, rs := range req.ResourceSpans {
				for _, ss := range rs.ScopeSpans {
					pushedSpans += len(ss.Spans)
				}
			}
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer otlpSink.Close()

	pusher := otlp.NewTracePushExporter(otlp.PushConfig{
		Endpoint:      otlpSink.URL,
		BatchSize:     2,
		FlushInterval: 50 * time.Millisecond,
	})
	defer pusher.Close(context.Background())

	h := NewHandler(store, store, Config{TraceExporter: pusher})
	ts := httptest.NewServer(h)
	defer ts.Close()

	traceID := "4bf92f3577b34da6a3ce929d0e0e4736"
	rootID := "1111111111111111"
	childID := "2222222222222222"
	sessionID := "550e8400-e29b-41d4-a716-446655440011"

	// Build 12 screen_load events (>= DefaultDisplayMinSamples=10): 11 success (only 4 with TTFD), 1 aborted.
	events := make([]protocol.Event, 0, 15)
	baseTS := int64(1763540000000)
	for i := 0; i < 11; i++ {
		p := map[string]any{
			"screen_name": "product_detail",
			"ttid_ms":     float64(250 + i*20),
			"result":      "success",
		}
		if i < 4 {
			p["ttfd_ms"] = float64(700 + i*50)
		}
		raw, _ := json.Marshal(p)
		events = append(events, protocol.Event{
			EventID:         fmt.Sprintf("evt-m5-sl-%04d", i),
			Kind:            protocol.KindScreenLoad,
			OccurredAtMS:    baseTS + int64(i*1000),
			ContractVersion: 1,
			SessionID:       sessionID,
			Scene:           "product_detail",
			Payload:         raw,
		})
	}
	events = append(events, protocol.Event{
		EventID:         "evt-m5-sl-abort",
		Kind:            protocol.KindScreenLoad,
		OccurredAtMS:    baseTS + 12000,
		ContractVersion: 1,
		SessionID:       sessionID,
		Scene:           "product_detail",
		Payload:         json.RawMessage(`{"screen_name":"product_detail","result":"aborted"}`),
	})

	// Add parent + child spans with attributes & checkpoints.
	events = append(events,
		protocol.Event{
			EventID:         "evt-m5-sp-root",
			Kind:            protocol.KindSpan,
			OccurredAtMS:    baseTS + 20000,
			ContractVersion: 1,
			SessionID:       sessionID,
			Scene:           "product_detail",
			Payload: json.RawMessage(`{
				"trace_id":"` + traceID + `",
				"span_id":"` + rootID + `",
				"name":"product_detail.load",
				"start_time_ms":1763540020000,
				"duration_ms":640,
				"status":"ok",
				"attributes":{"cache.hit":"false"},
				"checkpoints":[{"name":"ttid","offset_ms":280}]
			}`),
		},
		protocol.Event{
			EventID:         "evt-m5-sp-child",
			Kind:            protocol.KindSpan,
			OccurredAtMS:    baseTS + 20400,
			ContractVersion: 1,
			SessionID:       sessionID,
			Scene:           "product_detail",
			Payload: json.RawMessage(`{
				"trace_id":"` + traceID + `",
				"span_id":"` + childID + `",
				"parent_span_id":"` + rootID + `",
				"name":"inventory.fetch",
				"start_time_ms":1763540020120,
				"duration_ms":310,
				"status":"error",
				"attributes":{"http.status":"503"}
			}`),
		},
	)

	envBody, _ := json.Marshal(protocol.BatchEnvelope{
		SchemaVersion: 1,
		SentAtMS:      baseTS + 30000,
		Resource: protocol.Resource{
			AppID:       "dev.caliper.demo",
			Platform:    "android",
			Env:         "prod",
			AppVersion:  "1.12.0",
			BuildNumber: "112",
			Adapter:     "native",
			SDKName:     "caliper-android",
			SDKVersion:  "1.12.0",
			InstallHash: "0123456789abcdef",
		},
		Events: events,
	})
	respIng, err := http.Post(ts.URL+"/v1/ingest", "application/json", bytes.NewReader(envBody))
	if err != nil || respIng.StatusCode != http.StatusAccepted {
		t.Fatalf("ingest failed: status=%v err=%v", respIng.StatusCode, err)
	}
	respIng.Body.Close()

	// 1. GET /v1/analytics/screen-loads — TTID P90 populated (n=11), TTFD P90 gated (n=4 < 10, never imputed).
	respSL, err := http.Get(ts.URL + "/v1/analytics/screen-loads?platform=android&env=prod")
	if err != nil || respSL.StatusCode != http.StatusOK {
		t.Fatalf("screen-loads failed: status=%v err=%v", respSL.StatusCode, err)
	}
	var slOut struct {
		Screens []analytics.ScreenLoadReport `json:"screens"`
	}
	if err := json.NewDecoder(respSL.Body).Decode(&slOut); err != nil {
		t.Fatalf("decode screen-loads: %v", err)
	}
	respSL.Body.Close()
	if len(slOut.Screens) != 1 {
		t.Fatalf("expected 1 screen report, got %+v", slOut.Screens)
	}
	sr := slOut.Screens[0]
	if sr.TotalCount != 12 || sr.SuccessCount != 11 || sr.AbortedCount != 1 || sr.TTFDCount != 4 {
		t.Fatalf("unexpected screen load counts: %+v", sr)
	}
	if sr.TTIDP90.Value == nil || *sr.TTIDP90.Value <= 0 {
		t.Fatalf("expected valid TTID P90, got %+v", sr.TTIDP90)
	}
	if sr.TTFDP90.Value != nil || sr.TTFDP90.MissingReason == "" {
		t.Fatalf("expected gated TTFD P90 (n=4 < 10, never imputed), got %+v", sr.TTFDP90)
	}

	// 2. GET /v1/analytics/traces
	respTr, err := http.Get(ts.URL + "/v1/analytics/traces?platform=android&env=prod")
	if err != nil || respTr.StatusCode != http.StatusOK {
		t.Fatalf("list traces failed: status=%v err=%v", respTr.StatusCode, err)
	}
	var trOut struct {
		Traces []storage.TraceSummary `json:"traces"`
	}
	if err := json.NewDecoder(respTr.Body).Decode(&trOut); err != nil {
		t.Fatalf("decode traces: %v", err)
	}
	respTr.Body.Close()
	if len(trOut.Traces) != 1 || trOut.Traces[0].TraceID != traceID || trOut.Traces[0].RootName != "product_detail.load" || trOut.Traces[0].SpanCount != 2 || trOut.Traces[0].ErrorCount != 1 {
		t.Fatalf("unexpected trace summaries: %+v", trOut.Traces)
	}

	// 3. GET /v1/analytics/traces/{trace_id}
	respSp, err := http.Get(ts.URL + "/v1/analytics/traces/" + traceID + "?platform=android&env=prod")
	if err != nil || respSp.StatusCode != http.StatusOK {
		t.Fatalf("trace spans failed: status=%v err=%v", respSp.StatusCode, err)
	}
	var spOut struct {
		TraceID string               `json:"trace_id"`
		Spans   []storage.SpanRecord `json:"spans"`
	}
	if err := json.NewDecoder(respSp.Body).Decode(&spOut); err != nil {
		t.Fatalf("decode spans: %v", err)
	}
	respSp.Body.Close()
	if len(spOut.Spans) != 2 || spOut.Spans[0].SpanID != rootID || spOut.Spans[1].ParentSpanID != rootID {
		t.Fatalf("unexpected spans: %+v", spOut.Spans)
	}

	// Invalid trace_id -> 400
	respBadTr, err := http.Get(ts.URL + "/v1/analytics/traces/not-a-valid-trace?platform=android&env=prod")
	if err != nil {
		t.Fatalf("bad trace req: %v", err)
	}
	respBadTr.Body.Close()
	if respBadTr.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 for invalid trace_id, got %d", respBadTr.StatusCode)
	}

	// 4. GET /v1/otlp/export/traces includes generic spans with parentSpanId & checkpoint events
	respOTLP, err := http.Get(ts.URL + "/v1/otlp/export/traces?platform=android&env=prod&trace_id=" + traceID)
	if err != nil || respOTLP.StatusCode != http.StatusOK {
		t.Fatalf("otlp trace export failed: status=%v err=%v", respOTLP.StatusCode, err)
	}
	var otlpReq otlp.ExportTraceServiceRequest
	if err := json.NewDecoder(respOTLP.Body).Decode(&otlpReq); err != nil {
		t.Fatalf("decode otlp export: %v", err)
	}
	respOTLP.Body.Close()
	if len(otlpReq.ResourceSpans) != 1 || len(otlpReq.ResourceSpans[0].ScopeSpans[0].Spans) != 2 {
		t.Fatalf("expected 2 OTLP spans, got %+v", otlpReq)
	}
	gotSpans := otlpReq.ResourceSpans[0].ScopeSpans[0].Spans
	if len(gotSpans[0].Events) != 1 || gotSpans[0].Events[0].Name != "ttid" || gotSpans[1].ParentSpanID != rootID {
		t.Fatalf("expected checkpoint event and parentSpanId in OTLP spans: %+v", gotSpans)
	}

	// 5. Async OTLP push exporter drained the 2 generic spans cleanly.
	_ = pusher.Close(context.Background())
	if pushedSpans != 2 {
		t.Fatalf("expected 2 async pushed generic spans, got %d", pushedSpans)
	}
}

func TestM4MaskedArtifactBinaryUploadAndAuditedServe(t *testing.T) {
	store, err := storage.OpenEmbedded(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	// Wire external objectstore.MemoryStore to verify ObjectStore path end-to-end.
	memObj := objectstore.NewMemory()
	store.SetObjectStore(memObj)

	authz, err := auth.NewRBAC([]auth.KeySpec{
		{Key: "ingest-key", Actor: "sdk-client", Role: auth.RoleIngestOnly, AppIDs: []string{"dev.caliper.demo"}},
		{Key: "viewer-key", Actor: "analyst-1", Role: auth.RoleViewer},
		{Key: "operator-key", Actor: "oncall-1", Role: auth.RoleOperator},
		{Key: "admin-key", Actor: "sec-1", Role: auth.RoleAdmin},
	})
	if err != nil {
		t.Fatalf("new rbac: %v", err)
	}

	h := NewHandler(store, store, Config{Authorizer: authz})
	ts := httptest.NewServer(h)
	defer ts.Close()

	// Confirm default policy leaves diagnostic_artifact OFF (Zero-PII default).
	pol, err := store.GetPolicy(context.Background(), "dev.caliper.demo", "android", "prod")
	if err != nil {
		t.Fatalf("get default policy: %v", err)
	}
	for _, c := range pol.EnabledCollectors {
		if c == "diagnostic_artifact" {
			t.Fatalf("diagnostic_artifact must be default OFF in default policy, got %v", pol.EnabledCollectors)
		}
	}

	layoutBytes := []byte(`{"root":"FrameLayout","masked":true,"bounds":[0,0,1080,2400],"children":[{"class":"RecyclerView","id":"feed_list","bounds":[0,120,1080,2280]}]}`)
	sum := sha256.Sum256(layoutBytes)
	digest := hex.EncodeToString(sum[:])

	artEventID := "evt-m4-layout-001"
	triggerID := "evt-m4-crash-001"
	ingestBody := fmt.Sprintf(`{
	  "schema_version": 1,
	  "sent_at_ms": 1763540000000,
	  "resource": {
	    "app_id": "dev.caliper.demo",
	    "platform": "android",
	    "env": "prod",
	    "app_version": "1.12.0",
	    "build_number": "112",
	    "adapter": "native",
	    "sdk_name": "caliper-android",
	    "sdk_version": "1.12.0",
	    "install_hash": "0123456789abcdef"
	  },
	  "events": [
	    {
	      "event_id": "%s",
	      "kind": "diagnostic_artifact",
	      "occurred_at_ms": 1763540000000,
	      "contract_version": 1,
	      "scene": "home_feed",
	      "payload": {
	        "artifact_type": "layout_snapshot",
	        "trigger_event_id": "%s",
	        "trigger_kind": "crash",
	        "content_type": "application/json",
	        "size_bytes": %d,
	        "sha256": "%s",
	        "masked": true
	      }
	    }
	  ]
	}`, artEventID, triggerID, len(layoutBytes), digest)

	reqIng, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/ingest", strings.NewReader(ingestBody))
	reqIng.Header.Set("Authorization", "Bearer ingest-key")
	respIng, err := http.DefaultClient.Do(reqIng)
	if err != nil || respIng.StatusCode != http.StatusAccepted {
		t.Fatalf("ingest artifact metadata failed: status=%v err=%v", respIng.StatusCode, err)
	}
	respIng.Body.Close()

	// 1. Upload with mismatched SHA-256 -> 400
	tampered := append([]byte(nil), layoutBytes...)
	tampered[0] = '['
	reqBadHash, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/diagnostics/artifacts/"+artEventID+"/upload", bytes.NewReader(tampered))
	reqBadHash.Header.Set("Authorization", "Bearer ingest-key")
	respBadHash, _ := http.DefaultClient.Do(reqBadHash)
	respBadHash.Body.Close()
	if respBadHash.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 on sha256 mismatch, got %d", respBadHash.StatusCode)
	}

	// 2. Upload exact bytes -> 200 OK & upload_status transitions to "uploaded"
	reqUp, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/diagnostics/artifacts/"+artEventID+"/upload", bytes.NewReader(layoutBytes))
	reqUp.Header.Set("Authorization", "Bearer ingest-key")
	respUp, err := http.DefaultClient.Do(reqUp)
	if err != nil || respUp.StatusCode != http.StatusOK {
		t.Fatalf("upload artifact failed: status=%v err=%v", respUp.StatusCode, err)
	}
	respUp.Body.Close()

	// Verify metadata list now reports upload_status=uploaded
	reqList, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/diagnostics/artifacts?platform=android&env=prod&trigger_event_id="+triggerID, nil)
	reqList.Header.Set("Authorization", "Bearer viewer-key")
	respList, err := http.DefaultClient.Do(reqList)
	if err != nil || respList.StatusCode != http.StatusOK {
		t.Fatalf("list artifacts failed: status=%v err=%v", respList.StatusCode, err)
	}
	var listOut struct {
		Artifacts []storage.DiagnosticArtifactRecord `json:"artifacts"`
	}
	_ = json.NewDecoder(respList.Body).Decode(&listOut)
	respList.Body.Close()
	if len(listOut.Artifacts) != 1 || listOut.Artifacts[0].UploadStatus != "uploaded" {
		t.Fatalf("expected upload_status=uploaded, got %+v", listOut.Artifacts)
	}

	// 3. Viewer is forbidden (403) from reading artifact content; Operator without reason gets 400
	reqViewForbid, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/diagnostics/artifacts/"+artEventID+"/content?reason=INC-2001", nil)
	reqViewForbid.Header.Set("Authorization", "Bearer viewer-key")
	respForbid, _ := http.DefaultClient.Do(reqViewForbid)
	respForbid.Body.Close()
	if respForbid.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for viewer reading artifact content, got %d", respForbid.StatusCode)
	}

	reqNoReason, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/diagnostics/artifacts/"+artEventID+"/content", nil)
	reqNoReason.Header.Set("Authorization", "Bearer operator-key")
	respNoReason, _ := http.DefaultClient.Do(reqNoReason)
	respNoReason.Body.Close()
	if respNoReason.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 without reason, got %d", respNoReason.StatusCode)
	}

	// 4. Operator with audit reason receives exact bytes + sandbox CSP + nosniff + audit entry
	reqGet, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/diagnostics/artifacts/"+artEventID+"/content?reason=INC-2001-inspect", nil)
	reqGet.Header.Set("Authorization", "Bearer operator-key")
	respGet, err := http.DefaultClient.Do(reqGet)
	if err != nil || respGet.StatusCode != http.StatusOK {
		t.Fatalf("get artifact content failed: status=%v err=%v", respGet.StatusCode, err)
	}
	gotBody, _ := io.ReadAll(respGet.Body)
	respGet.Body.Close()
	if !bytes.Equal(gotBody, layoutBytes) {
		t.Fatalf("artifact content mismatch: got %q", string(gotBody))
	}
	if respGet.Header.Get("X-Content-Type-Options") != "nosniff" || !strings.Contains(respGet.Header.Get("Content-Security-Policy"), "sandbox") {
		t.Fatalf("missing security headers: CSP=%q XCTO=%q", respGet.Header.Get("Content-Security-Policy"), respGet.Header.Get("X-Content-Type-Options"))
	}

	// Confirm audit log persisted action=artifact_view
	reqAudit, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/audit/logs", nil)
	reqAudit.Header.Set("Authorization", "Bearer admin-key")
	respAudit, _ := http.DefaultClient.Do(reqAudit)
	var auditOut struct {
		AuditLogs []storage.AuditLogEntry `json:"audit_logs"`
	}
	_ = json.NewDecoder(respAudit.Body).Decode(&auditOut)
	respAudit.Body.Close()
	foundAudit := false
	for _, entry := range auditOut.AuditLogs {
		if entry.Action == "artifact_view" && entry.TargetType == "diagnostic_artifact" && entry.TargetHash == artEventID && entry.Reason == "INC-2001-inspect" {
			foundAudit = true
			break
		}
	}
	if !foundAudit {
		t.Fatalf("expected artifact_view audit entry, got %+v", auditOut.AuditLogs)
	}
}
