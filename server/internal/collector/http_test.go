package collector

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/auth"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestHTTPGzipIngestAndQueryLifecycle(t *testing.T) {
	store, err := storage.OpenEmbedded(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	h := NewHandler(store, store, Config{APIKey: "test-secret"})
	ts := httptest.NewServer(h)
	defer ts.Close()

	payload := `{
	  "schema_version": 1,
	  "sent_at_ms": 1763540000000,
	  "resource": {
	    "app_id": "dev.caliper.demo",
	    "platform": "ios",
	    "env": "prod",
	    "app_version": "1.0.0",
	    "build_number": "10",
	    "adapter": "native",
	    "sdk_name": "caliper-ios",
	    "sdk_version": "0.1.0",
	    "install_hash": "fedcba9876543210"
	  },
	  "events": [
	    {
	      "event_id": "ios-evt-0001",
	      "kind": "crash",
	      "occurred_at_ms": 1763539990000,
	      "contract_version": 1,
	      "scene": "media_gallery",
	      "payload": {
	        "fingerprint": "fp-ios-null-deref",
	        "title": "EXC_BAD_ACCESS in ImageDecoder.decodeFrame",
	        "fatal": true,
	        "frames": [{"module": "DemoApp", "symbol": "ImageDecoder.decodeFrame", "file": "ImageDecoder.swift", "line": 84, "in_app": true}]
	      }
	    }
	  ]
	}`

	// Unauthorized request must be rejected.
	reqBad, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/ingest", bytes.NewBufferString(payload))
	respBad, err := http.DefaultClient.Do(reqBad)
	if err != nil || respBad.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 without API key, got status=%v err=%v", respBad.StatusCode, err)
	}
	respBad.Body.Close()

	// Gzipped authorized request must succeed.
	var gzBuf bytes.Buffer
	gz := gzip.NewWriter(&gzBuf)
	_, _ = gz.Write([]byte(payload))
	_ = gz.Close()

	req, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/ingest", &gzBuf)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Content-Encoding", "gzip")
	req.Header.Set("X-Caliper-Key", "test-secret")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("post ingest: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusAccepted {
		t.Fatalf("expected 202, got %d", resp.StatusCode)
	}

	// Read back stability issue.
	respIssue, err := http.Get(ts.URL + "/v1/stability/issues/fp-ios-null-deref?platform=ios")
	if err != nil {
		t.Fatalf("get issue: %v", err)
	}
	defer respIssue.Body.Close()
	if respIssue.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for issue detail, got %d", respIssue.StatusCode)
	}
	var issue storage.IssueSummary
	if err := json.NewDecoder(respIssue.Body).Decode(&issue); err != nil {
		t.Fatalf("decode issue: %v", err)
	}
	if issue.EventCount != 1 || issue.AffectedInstalls != 1 || len(issue.SampleFrames) != 1 {
		t.Fatalf("unexpected issue summary: %+v", issue)
	}
}

func TestConsoleStaticServingAndSecurity(t *testing.T) {
	store, err := storage.OpenEmbedded(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	dist := t.TempDir()
	if err := os.MkdirAll(filepath.Join(dist, "assets"), 0o755); err != nil {
		t.Fatalf("mkdir assets: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dist, "index.html"), []byte("<!doctype html><title>Caliper APM</title>"), 0o644); err != nil {
		t.Fatalf("write index.html: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dist, "assets", "app.js"), []byte("console.log('ok');"), 0o644); err != nil {
		t.Fatalf("write app.js: %v", err)
	}

	h := NewHandler(store, store, Config{ConsoleDistDir: dist})
	ts := httptest.NewServer(h)
	defer ts.Close()

	// 1. Root serves index.html.
	resp, err := http.Get(ts.URL + "/")
	if err != nil {
		t.Fatalf("GET /: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || !strings.Contains(string(body), "Caliper APM") {
		t.Fatalf("expected index.html, got status=%d body=%q", resp.StatusCode, string(body))
	}

	// 2. Hashed asset gets immutable cache header.
	respAsset, err := http.Get(ts.URL + "/assets/app.js")
	if err != nil {
		t.Fatalf("GET /assets/app.js: %v", err)
	}
	respAsset.Body.Close()
	if respAsset.StatusCode != http.StatusOK || !strings.Contains(respAsset.Header.Get("Cache-Control"), "immutable") {
		t.Fatalf("expected immutable asset cache, got status=%d cc=%q", respAsset.StatusCode, respAsset.Header.Get("Cache-Control"))
	}

	// 3. SPA route falls back to index.html.
	respSPA, err := http.Get(ts.URL + "/stability/issues")
	if err != nil {
		t.Fatalf("GET /stability/issues: %v", err)
	}
	spaBody, _ := io.ReadAll(respSPA.Body)
	respSPA.Body.Close()
	if respSPA.StatusCode != http.StatusOK || !strings.Contains(string(spaBody), "Caliper APM") {
		t.Fatalf("expected SPA fallback, got status=%d", respSPA.StatusCode)
	}

	// 4. Unknown /v1/* route returns JSON 404, not SPA HTML.
	respAPI404, err := http.Get(ts.URL + "/v1/does-not-exist")
	if err != nil {
		t.Fatalf("GET /v1/does-not-exist: %v", err)
	}
	respAPI404.Body.Close()
	if respAPI404.StatusCode != http.StatusNotFound || !strings.Contains(respAPI404.Header.Get("Content-Type"), "application/json") {
		t.Fatalf("expected JSON 404 for unknown /v1 route, got status=%d ct=%q", respAPI404.StatusCode, respAPI404.Header.Get("Content-Type"))
	}

	// 5. Direct traversal call is rejected with 400.
	rec := httptest.NewRecorder()
	reqTrav := httptest.NewRequest(http.MethodGet, "/assets/%2e%2e/%2e%2e/etc/passwd", nil)
	h.handleConsoleStatic(rec, reqTrav)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on traversal path, got %d", rec.Code)
	}
}

func TestRBACAuditedSessionLookupAndAuditLogs(t *testing.T) {
	store, err := storage.OpenEmbedded(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	authz, err := auth.NewRBAC([]auth.KeySpec{
		{Key: "ingest-key", Actor: "sdk-client", Role: auth.RoleIngestOnly, AppIDs: []string{"dev.caliper.demo"}},
		{Key: "viewer-key", Actor: "analyst-1", Role: auth.RoleViewer},
		{Key: "operator-key", Actor: "oncall-1", Role: auth.RoleOperator},
		{Key: "admin-key", Actor: "security-1", Role: auth.RoleAdmin},
	})
	if err != nil {
		t.Fatalf("new rbac: %v", err)
	}

	h := NewHandler(store, store, Config{Authorizer: authz})
	ts := httptest.NewServer(h)
	defer ts.Close()

	// 1. Ingest event with hashed user_hash using ingest-key
	payload := `{
	  "schema_version": 1,
	  "sent_at_ms": 1763540000000,
	  "resource": {
	    "app_id": "dev.caliper.demo",
	    "platform": "android",
	    "env": "prod",
	    "app_version": "1.1.0",
	    "build_number": "110",
	    "adapter": "native",
	    "sdk_name": "caliper-android",
	    "sdk_version": "0.5.0",
	    "install_hash": "1111222233334444",
	    "user_hash": "aaaabbbbccccdddd"
	  },
	  "events": [
	    {
	      "event_id": "rbac-evt-0001",
	      "kind": "startup",
	      "occurred_at_ms": 1763540000000,
	      "contract_version": 1,
	      "scene": "home_feed",
	      "payload": {
	        "total_duration_ms": 1450,
	        "cold_start": true,
	        "start_anchor": "process_start",
	        "end_anchor": "first_content_frame",
	        "result": "success"
	      }
	    }
	  ]
	}`
	reqIng, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/ingest", bytes.NewBufferString(payload))
	reqIng.Header.Set("Authorization", "Bearer ingest-key")
	respIng, err := http.DefaultClient.Do(reqIng)
	if err != nil || respIng.StatusCode != http.StatusAccepted {
		t.Fatalf("expected 202 ingest, got status=%d err=%v", respIng.StatusCode, err)
	}
	respIng.Body.Close()

	// 2. Viewer is forbidden (403) from session lookup
	reqViewer, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/sessions/lookup?user_hash=aaaabbbbccccdddd&reason=INC-42", nil)
	reqViewer.Header.Set("Authorization", "Bearer viewer-key")
	respViewer, _ := http.DefaultClient.Do(reqViewer)
	respViewer.Body.Close()
	if respViewer.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for viewer session lookup, got %d", respViewer.StatusCode)
	}

	// 3. Operator without audit reason is rejected (400)
	reqNoReason, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/sessions/lookup?user_hash=aaaabbbbccccdddd", nil)
	reqNoReason.Header.Set("Authorization", "Bearer operator-key")
	respNoReason, _ := http.DefaultClient.Do(reqNoReason)
	respNoReason.Body.Close()
	if respNoReason.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 without reason, got %d", respNoReason.StatusCode)
	}

	// 4. Operator with ticket reason succeeds (200) and records audit entry
	reqOp, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/sessions/lookup?user_hash=aaaabbbbccccdddd&reason=INC-4242-vip-freeze", nil)
	reqOp.Header.Set("Authorization", "Bearer operator-key")
	respOp, err := http.DefaultClient.Do(reqOp)
	if err != nil || respOp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for operator lookup, got status=%d err=%v", respOp.StatusCode, err)
	}
	var lookupResp struct {
		Actor  string                         `json:"actor"`
		Events []storage.SessionTimelineEvent `json:"events"`
	}
	if err := json.NewDecoder(respOp.Body).Decode(&lookupResp); err != nil {
		t.Fatalf("decode lookup: %v", err)
	}
	respOp.Body.Close()
	if lookupResp.Actor != "oncall-1" || len(lookupResp.Events) != 1 || lookupResp.Events[0].EventID != "rbac-evt-0001" {
		t.Fatalf("unexpected lookup response: %+v", lookupResp)
	}

	// 5. Operator is forbidden (403) from reading audit logs; Admin succeeds (200) and sees the exact entry
	reqOpAudit, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/audit/logs", nil)
	reqOpAudit.Header.Set("Authorization", "Bearer operator-key")
	respOpAudit, _ := http.DefaultClient.Do(reqOpAudit)
	respOpAudit.Body.Close()
	if respOpAudit.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for operator reading audit logs, got %d", respOpAudit.StatusCode)
	}

	reqAdminAudit, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/audit/logs", nil)
	reqAdminAudit.Header.Set("X-Caliper-Key", "admin-key")
	respAdminAudit, err := http.DefaultClient.Do(reqAdminAudit)
	if err != nil || respAdminAudit.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for admin audit logs, got status=%d err=%v", respAdminAudit.StatusCode, err)
	}
	var auditResp struct {
		AuditLogs []storage.AuditLogEntry `json:"audit_logs"`
	}
	if err := json.NewDecoder(respAdminAudit.Body).Decode(&auditResp); err != nil {
		t.Fatalf("decode audit logs: %v", err)
	}
	respAdminAudit.Body.Close()
	if len(auditResp.AuditLogs) != 1 || auditResp.AuditLogs[0].Actor != "oncall-1" || auditResp.AuditLogs[0].Reason != "INC-4242-vip-freeze" || auditResp.AuditLogs[0].ResultCount != 1 {
		t.Fatalf("unexpected audit log entry: %+v", auditResp.AuditLogs)
	}
}

func TestSessionTimelineRoutesAndAudit(t *testing.T) {
	store, err := storage.OpenEmbedded(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	authz, err := auth.NewRBAC([]auth.KeySpec{
		{Key: "ingest-key", Actor: "sdk-client", Role: auth.RoleIngestOnly, AppIDs: []string{"dev.caliper.demo"}},
		{Key: "operator-key", Actor: "oncall-1", Role: auth.RoleOperator},
		{Key: "admin-key", Actor: "security-1", Role: auth.RoleAdmin},
	})
	if err != nil {
		t.Fatalf("new rbac: %v", err)
	}

	h := NewHandler(store, store, Config{Authorizer: authz})
	ts := httptest.NewServer(h)
	defer ts.Close()

	sessionA := "sess-aaaa1111"
	sessionB := "sess-bbbb2222"

	payload := `{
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
	    "install_hash": "1111222233334444"
	  },
	  "events": [
	    {
	      "event_id": "sess-evt-0001",
	      "kind": "startup",
	      "occurred_at_ms": 1763540000000,
	      "contract_version": 1,
	      "session_id": "` + sessionA + `",
	      "scene": "home_feed",
	      "payload": {
	        "total_duration_ms": 520,
	        "cold_start": true,
	        "launch_type": "cold",
	        "start_anchor": "process_start",
	        "end_anchor": "first_content_frame",
	        "result": "success"
	      }
	    },
	    {
	      "event_id": "sess-evt-0002",
	      "kind": "crash",
	      "occurred_at_ms": 1763540002000,
	      "contract_version": 1,
	      "session_id": "` + sessionA + `",
	      "scene": "checkout",
	      "payload": {
	        "fingerprint": "fp-sess-crash",
	        "title": "IllegalStateException",
	        "fatal": true,
	        "frames": [{"symbol": "com.example.Pay.submit"}],
	        "breadcrumbs": [
	          {"timestamp_ms": 1763540001000, "category": "nav", "message": "opened checkout"}
	        ]
	      }
	    },
	    {
	      "event_id": "sess-evt-0003",
	      "kind": "startup",
	      "occurred_at_ms": 1763540003000,
	      "contract_version": 1,
	      "session_id": "` + sessionB + `",
	      "scene": "home_feed",
	      "payload": {
	        "total_duration_ms": 190,
	        "cold_start": false,
	        "launch_type": "warm",
	        "start_anchor": "activity_restart",
	        "end_anchor": "first_content_frame",
	        "result": "success"
	      }
	    }
	  ]
	}`

	reqIng, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/ingest", bytes.NewBufferString(payload))
	reqIng.Header.Set("Authorization", "Bearer ingest-key")
	respIng, err := http.DefaultClient.Do(reqIng)
	if err != nil || respIng.StatusCode != http.StatusAccepted {
		t.Fatalf("expected 202 ingest, got status=%d err=%v", respIng.StatusCode, err)
	}
	respIng.Body.Close()

	type lookupResponse struct {
		TargetType string                         `json:"target_type"`
		TargetHash string                         `json:"target_hash"`
		Events     []storage.SessionTimelineEvent `json:"events"`
	}

	// 1. Query param lookup by session_id
	reqQuery, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/sessions/lookup?session_id="+sessionA+"&reason=INC-1001", nil)
	reqQuery.Header.Set("Authorization", "Bearer operator-key")
	respQuery, err := http.DefaultClient.Do(reqQuery)
	if err != nil || respQuery.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for ?session_id lookup, got status=%d err=%v", respQuery.StatusCode, err)
	}
	var qRes lookupResponse
	if err := json.NewDecoder(respQuery.Body).Decode(&qRes); err != nil {
		t.Fatalf("decode query lookup: %v", err)
	}
	respQuery.Body.Close()
	if qRes.TargetType != "session_id" || qRes.TargetHash != sessionA || len(qRes.Events) != 2 {
		t.Fatalf("unexpected query lookup response: %+v", qRes)
	}
	for _, ev := range qRes.Events {
		if ev.SessionID != sessionA {
			t.Fatalf("expected only session A events, got %+v", ev)
		}
	}

	// 2. Path route /v1/sessions/{session_id}/timeline
	reqPath, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/sessions/"+sessionA+"/timeline?reason=INC-1001", nil)
	reqPath.Header.Set("Authorization", "Bearer operator-key")
	respPath, err := http.DefaultClient.Do(reqPath)
	if err != nil || respPath.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for /timeline route, got status=%d err=%v", respPath.StatusCode, err)
	}
	var pRes lookupResponse
	if err := json.NewDecoder(respPath.Body).Decode(&pRes); err != nil {
		t.Fatalf("decode path lookup: %v", err)
	}
	respPath.Body.Close()
	if pRes.TargetType != "session_id" || pRes.TargetHash != sessionA || len(pRes.Events) != len(qRes.Events) {
		t.Fatalf("path timeline mismatch vs query lookup: path=%+v query=%+v", pRes, qRes)
	}
	if pRes.Events[0].EventID != qRes.Events[0].EventID || pRes.Events[1].EventID != qRes.Events[1].EventID {
		t.Fatalf("event order mismatch: path=%+v query=%+v", pRes.Events, qRes.Events)
	}

	// 3. Missing audit reason -> 400
	reqNoReason, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/sessions/"+sessionA+"/timeline", nil)
	reqNoReason.Header.Set("Authorization", "Bearer operator-key")
	respNoReason, _ := http.DefaultClient.Do(reqNoReason)
	respNoReason.Body.Close()
	if respNoReason.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 without reason on /timeline, got %d", respNoReason.StatusCode)
	}

	// 4. Invalid session_id -> 400 invalid_session_id
	reqBadID, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/sessions/lookup?session_id=bad!id&reason=INC-1001", nil)
	reqBadID.Header.Set("Authorization", "Bearer operator-key")
	respBadID, err := http.DefaultClient.Do(reqBadID)
	if err != nil {
		t.Fatalf("request invalid session_id: %v", err)
	}
	var errBody struct {
		Error struct {
			Code    string `json:"code"`
			Message string `json:"message"`
		} `json:"error"`
	}
	_ = json.NewDecoder(respBadID.Body).Decode(&errBody)
	respBadID.Body.Close()
	if respBadID.StatusCode != http.StatusBadRequest || errBody.Error.Code != "invalid_session_id" {
		t.Fatalf("expected 400 invalid_session_id, got status=%d body=%+v", respBadID.StatusCode, errBody)
	}

	// 5. Audit log records target_type=session_id
	reqAudit, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/audit/logs", nil)
	reqAudit.Header.Set("X-Caliper-Key", "admin-key")
	respAudit, err := http.DefaultClient.Do(reqAudit)
	if err != nil || respAudit.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for audit logs, got status=%d err=%v", respAudit.StatusCode, err)
	}
	var auditResp struct {
		AuditLogs []storage.AuditLogEntry `json:"audit_logs"`
	}
	if err := json.NewDecoder(respAudit.Body).Decode(&auditResp); err != nil {
		t.Fatalf("decode audit logs: %v", err)
	}
	respAudit.Body.Close()
	foundSessionAudit := false
	for _, entry := range auditResp.AuditLogs {
		if entry.TargetType == "session_id" && entry.TargetHash == sessionA && entry.Reason == "INC-1001" {
			foundSessionAudit = true
			break
		}
	}
	if !foundSessionAudit {
		t.Fatalf("expected audit log entry with target_type=session_id for %s, got %+v", sessionA, auditResp.AuditLogs)
	}
}

func TestStallSampleUsesItsOwnBuildEvenWithoutVersionFilter(t *testing.T) {
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	h := NewHandler(store, store, Config{})
	m := storage.SymbolRecord{AppID: "dev.caliper.feed", Platform: "ios", Env: "dev", AppVersion: "1.0", BuildNumber: "10", SymbolID: "feed-10", SHA256: "feed-10-sha", Kind: "dsym"}
	if _, err = store.SaveSymbol(context.Background(), m, []byte(`[{"address":"0x5700","size":4,"symbol":"draw","file":"src/Feed.swift","line":16}]`)); err != nil {
		t.Fatal(err)
	}
	for _, build := range []string{"10", "11"} {
		body := `{"schema_version":1,"sent_at_ms":1763540000000,"resource":{"app_id":"dev.caliper.feed","platform":"ios","env":"dev","app_version":"1.0","build_number":"` + build + `","adapter":"native","sdk_name":"caliper-ios","sdk_version":"1.0","install_hash":"fedcba9876543210"},"events":[
  {"event_id":"feed-ios-stall-` + build + `","kind":"fluency_window","occurred_at_ms":1763539990000,"scene":"feed","contract_version":1,"payload":{"algorithm":"ios_display_link","window_duration_ms":450,"frame_count":15,"jank_frame_count":1,"stall_stack":["legacy"],"stall_frames":[{"symbol":"raw","address":"0x5704","address_kind":"return","module":"Feed"}]}}]}`
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/v1/ingest", strings.NewReader(body)))
		if w.Code != http.StatusAccepted || !strings.Contains(w.Body.String(), `"accepted":1`) {
			t.Fatal(w.Code, w.Body.String())
		}
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/v1/analytics/fluency?app_id=dev.caliper.feed&platform=ios&env=dev", nil))
	s := w.Body.String()
	if !strings.Contains(s, `"stall_window_count":2`) || strings.Count(s, "Feed.swift:16") != 1 || strings.Count(s, "raw [0x5704]") != 1 || strings.Contains(s, "legacy") {
		t.Fatalf("unexpected response %d %s", w.Code, s)
	}
}
