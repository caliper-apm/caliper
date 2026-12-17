package clickhouse

import (
	"compress/gzip"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestClickHouseMigrateIngestAndQueries(t *testing.T) {
	var (
		mu      sync.Mutex
		ddls    []string
		inserts = map[string][]map[string]any{}
		lastSQL string
		sawAuth bool
	)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if r.Header.Get("X-ClickHouse-User") == "caliper" && r.Header.Get("X-ClickHouse-Key") == "ch-pass" {
			sawAuth = true
		}

		queryParam := r.URL.Query().Get("query")
		if strings.HasPrefix(queryParam, "INSERT INTO ") {
			var reader io.Reader = r.Body
			if r.Header.Get("Content-Encoding") == "gzip" {
				gz, err := gzip.NewReader(r.Body)
				if err != nil {
					http.Error(w, err.Error(), http.StatusBadRequest)
					return
				}
				defer gz.Close()
				reader = gz
			}
			raw, _ := io.ReadAll(reader)
			parts := strings.Fields(queryParam)
			table := parts[2]
			for _, line := range strings.Split(strings.TrimSpace(string(raw)), "\n") {
				if line == "" {
					continue
				}
				var row map[string]any
				if err := json.Unmarshal([]byte(line), &row); err != nil {
					http.Error(w, err.Error(), http.StatusBadRequest)
					return
				}
				inserts[table] = append(inserts[table], row)
			}
			w.WriteHeader(http.StatusOK)
			return
		}

		body, _ := io.ReadAll(r.Body)
		sqlText := strings.TrimSpace(string(body))
		lastSQL = sqlText

		if strings.HasPrefix(sqlText, "CREATE ") {
			ddls = append(ddls, sqlText)
			w.WriteHeader(http.StatusOK)
			return
		}

		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.Contains(sqlText, "caliper_startup_events"):
			if strings.Contains(sqlText, "warm_total_buckets") && !strings.Contains(sqlText, "prefer_column_name_to_alias=1") {
				t.Error("warm and hot histograms cannot refer to the cold aggregate alias")
			}
			_, _ = w.Write([]byte(`{"data":[{"success_count":"150","aborted_count":"2","timeout_count":"1","staged_count":"140","total_buckets":["0","0","0","0","0","100","50","0","0","0","0","0","0","0","0","0","0","0","0"],"native_buckets":["0","0","0","150","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"runtime_buckets":["0","0","0","150","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"first_frame_buckets":["0","0","0","0","150","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"warm_success_count":"40","warm_total_buckets":["0","0","0","40","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"hot_success_count":"60","hot_total_buckets":["0","60","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"policy_ids":["pol-prod"]}]}`))
		case strings.Contains(sqlText, "caliper_fluency_events"):
			_, _ = w.Write([]byte(`{"data":[{"scene":"home_feed","algorithm":"android_frame_metrics_deadline","total_windows":"120","valid_windows":"118","zero_frame_windows":"2","total_frames":"7080","jank_frames":"212","severe_jank_frames":"18","stall_window_count":"5","frame_buckets":["6800","200","80","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"sample_stall_stacks":[["demo","android","1.1","100","","FeedImageDecoder.decodeSync"]],"policy_ids":["pol-prod"]}]}`))
		case strings.Contains(sqlText, "grouping(gate_scene)"):
			_, _ = w.Write([]byte(`{"data":[{"is_model":1,"device_model":"A","installs":"125"},{"is_issue":1,"gate_fingerprint":"fp","installs":"4"},{"total":1,"gate_scene":"","installs":"125","app":"dev.caliper.demo","build":"110","policy":"demo","ver":1,"rate":1000000,"variants":"1","counts":[110,108,103,101,105,0,4,2,0],"observations":["118","112","111","320","107","0","6","3","0"]}]}`))
		case strings.Contains(sqlText, "caliper_session_timeline"):
			_, _ = w.Write([]byte(`{"data":[{"event_id":"evt-000001","occurred_at_ms":"1763540000000","app_id":"dev.caliper.demo","platform":"android","env":"prod","app_version":"1.1.0","build_number":"110","adapter":"native","install_hash":"0123456789abcdef","user_hash":"fedcba9876543210","session_id":"sess-abcdef12","kind":"startup","scene":"home_feed","summary":"launch=cold total=640ms result=success","breadcrumbs_json":"[{\"timestamp_ms\":1763539999000,\"category\":\"nav\",\"message\":\"opened feed\"}]"}]}`))
		case strings.Contains(sqlText, "caliper_screen_load_events"):
			_, _ = w.Write([]byte(`{"data":[{"screen_name":"product_detail","total_count":"40","success_count":"36","aborted_count":"3","timeout_count":"1","ttid_buckets":["0","0","0","0","20","16","0","0","0","0","0","0","0","0","0","0","0","0","0"],"ttid_sketch_bins":{},"ttfd_count":"12","ttfd_buckets":["0","0","0","0","0","0","12","0","0","0","0","0","0","0","0","0","0","0","0"],"ttfd_sketch_bins":{}}]}`))
		case strings.Contains(sqlText, "caliper_spans") && strings.Contains(sqlText, "GROUP BY name"):
			_, _ = w.Write([]byte(`{"data":[{"name":"feed.load","total_count":"12","root_count":"12","ok_count":"10","error_count":"2","cancelled_count":"0","duration_buckets":["0","0","0","0","12","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"duration_sketch_bins":{}}]}`))
		case strings.Contains(sqlText, "caliper_spans"):
			_, _ = w.Write([]byte(`{"data":[{"event_id":"evt-ch-span-1","app_id":"dev.caliper.demo","platform":"android","env":"prod","app_version":"1.1.0","build_number":"110","adapter":"native","scene":"home_feed","session_id":"sess-abcdef12","trace_id":"4bf92f3577b34da6a3ce929d0e0e4736","span_id":"00f067aa0ba902b7","parent_span_id":"","name":"feed.load","status":"ok","start_time_ms":"1763540000000","duration_ms":420,"attributes_json":"{\"cache.hit\":\"true\"}","checkpoints_json":"[{\"name\":\"first_paint\",\"offset_ms\":200}]"}]}`))
		case strings.Contains(sqlText, "caliper_diagnostic_artifacts"):
			_, _ = w.Write([]byte(`{"data":[{"event_id":"evt-ch-art-1","occurred_at_ms":"1763540002000","app_id":"dev.caliper.demo","platform":"android","env":"prod","app_version":"1.1.0","build_number":"110","session_id":"sess-abcdef12","install_hash":"0123456789abcdef","artifact_type":"screenshot","trigger_event_id":"evt-ch-crash-1","trigger_kind":"crash","content_type":"image/webp","size_bytes":"51200","sha256":"` + strings.Repeat("ab", 32) + `","masked":1,"width_px":1080,"height_px":2400,"upload_status":"metadata_only"}]}`))
		default:
			_, _ = w.Write([]byte(`{"data":[]}`))
		}
	}))
	defer srv.Close()

	store, err := New(Config{
		Endpoint: srv.URL,
		Database: "caliper_prod",
		Username: "caliper",
		Password: "ch-pass",
	})
	if err != nil {
		t.Fatalf("new clickhouse store: %v", err)
	}
	defer store.Close()

	ctx := context.Background()
	if err := store.Migrate(ctx); err != nil {
		t.Fatalf("migrate: %v", err)
	}
	mu.Lock()
	ddlCount := len(ddls)
	mu.Unlock()
	if ddlCount != 15 { // 1 CREATE DATABASE + 14 CREATE TABLE
		t.Fatalf("expected 15 DDL statements, got %d", ddlCount)
	}

	batch := &protocol.BatchEnvelope{
		SchemaVersion: 1,
		SentAtMS:      1763540000000,
		Resource: protocol.Resource{
			AppID:       "dev.caliper.demo",
			Platform:    "android",
			Env:         "prod",
			AppVersion:  "1.1.0",
			BuildNumber: "110",
			Adapter:     "native",
			SDKName:     "caliper-android",
			SDKVersion:  "0.5.0",
			InstallHash: "0123456789abcdef",
			UserHash:    "fedcba9876543210",
		},
		Events: []protocol.Event{
			{
				EventID:         "evt-ch-startup-1",
				Kind:            protocol.KindStartup,
				OccurredAtMS:    1763540000000,
				ContractVersion: 1,
				SessionID:       "sess-abcdef12",
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"total_duration_ms":640,"native_init_ms":120,"first_frame_ms":220,"cold_start":true,"launch_type":"cold","start_anchor":"process_start","end_anchor":"first_content_frame","result":"success"}`),
			},
			{
				EventID:         "evt-ch-fluency-1",
				Kind:            protocol.KindFluencyWindow,
				OccurredAtMS:    1763540001000,
				ContractVersion: 1,
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"algorithm":"android_frame_metrics_deadline","window_duration_ms":10000,"frame_count":600,"jank_frame_count":24}`),
			},
			{
				EventID:         "evt-ch-screen-1",
				Kind:            protocol.KindScreenLoad,
				OccurredAtMS:    1763540001500,
				ContractVersion: 1,
				Scene:           "product_detail",
				Payload:         json.RawMessage(`{"screen_name":"product_detail","ttid_ms":320,"ttfd_ms":900,"result":"success"}`),
			},
			{
				EventID:         "evt-ch-span-1",
				Kind:            protocol.KindSpan,
				OccurredAtMS:    1763540001600,
				ContractVersion: 1,
				SessionID:       "sess-abcdef12",
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"trace_id":"4bf92f3577b34da6a3ce929d0e0e4736","span_id":"00f067aa0ba902b7","name":"feed.load","start_time_ms":1763540000000,"duration_ms":420,"status":"ok","attributes":{"cache.hit":"true"}}`),
			},
			{
				EventID:         "evt-ch-art-1",
				Kind:            protocol.KindDiagnosticArtifact,
				OccurredAtMS:    1763540002000,
				ContractVersion: 1,
				SessionID:       "sess-abcdef12",
				Payload:         json.RawMessage(`{"artifact_type":"screenshot","trigger_event_id":"evt-ch-crash-1","trigger_kind":"crash","content_type":"image/webp","size_bytes":51200,"sha256":"` + strings.Repeat("ab", 32) + `","masked":true}`),
			},
		},
	}

	res, err := store.IngestBatch(ctx, batch)
	if err != nil {
		t.Fatalf("ingest: %v", err)
	}
	if res.Accepted != 5 || res.Rejected != 0 {
		t.Fatalf("unexpected ingest result: %+v", res)
	}
	mu.Lock()
	if !sawAuth {
		t.Fatalf("expected clickhouse auth headers")
	}
	if len(inserts["caliper_prod.caliper_startup_events"]) != 1 || len(inserts["caliper_prod.caliper_session_timeline"]) != 5 {
		t.Fatalf("unexpected inserted tables: %+v", inserts)
	}
	for _, tbl := range []string{"caliper_prod.caliper_screen_load_events", "caliper_prod.caliper_spans", "caliper_prod.caliper_diagnostic_artifacts"} {
		if len(inserts[tbl]) != 1 {
			t.Fatalf("expected 1 row in %s, got %d", tbl, len(inserts[tbl]))
		}
	}
	if inserts["caliper_prod.caliper_screen_load_events"][0]["has_ttfd"] != float64(1) {
		t.Fatalf("expected has_ttfd=1 in screen load row: %+v", inserts["caliper_prod.caliper_screen_load_events"][0])
	}
	if inserts["caliper_prod.caliper_diagnostic_artifacts"][0]["masked"] != float64(1) || inserts["caliper_prod.caliper_diagnostic_artifacts"][0]["upload_status"] != "metadata_only" {
		t.Fatalf("unexpected artifact row: %+v", inserts["caliper_prod.caliper_diagnostic_artifacts"][0])
	}
	if inserts["caliper_prod.caliper_session_timeline"][0]["session_id"] != "sess-abcdef12" {
		t.Fatalf("expected session_id in inserted timeline row, got %+v", inserts["caliper_prod.caliper_session_timeline"][0])
	}
	if inserts["caliper_prod.caliper_session_timeline"][0]["gate_signal"] != "startup" {
		t.Fatal("missing gate evidence")
	}
	mu.Unlock()
	cohort, err := store.QueryCohorts(ctx, storage.QueryFilter{GateBreakdown: true, Platform: "android", AppVersion: "1.1.0", Scene: "home_feed"})
	if err != nil || cohort.Models["A"] != 125 || cohort.FatalIssues["fp"] != 4 || cohort.Total.Installs != 125 || cohort.Total.Distinct["fatal"] != 4 || cohort.Total.Observations["network"] != 320 || cohort.Total.Policy != "demo" {
		t.Fatalf("cohort %+v, err=%v", cohort, err)
	}

	st, err := store.QueryStartup(ctx, storage.QueryFilter{Platform: "android", AppVersion: "1.1.0"})
	if err != nil {
		t.Fatalf("query startup: %v", err)
	}
	if st.SuccessCount != 150 || st.TotalHist[5] != 100 || st.TotalHist[6] != 50 {
		t.Fatalf("unexpected startup aggregate: %+v", st)
	}
	if st.Warm == nil || st.Warm.SuccessCount != 40 || st.Hot == nil || st.Hot.SuccessCount != 60 {
		t.Fatalf("expected isolated warm/hot launch aggregates, got warm=%+v hot=%+v", st.Warm, st.Hot)
	}

	sm, err := store.QuerySpanMetrics(ctx, storage.QueryFilter{Platform: "android", AppVersion: "1.1.0"}, 20)
	if err != nil || len(sm) != 1 || sm[0].Name != "feed.load" || sm[0].ErrorCount != 2 {
		t.Fatalf("unexpected clickhouse span metrics: err=%v got=%+v", err, sm)
	}

	fl, err := store.QueryFluency(ctx, storage.QueryFilter{Platform: "android", Scene: "home' OR '1'='1"})
	if err != nil {
		t.Fatalf("query fluency: %v", err)
	}
	if len(fl) != 1 || fl[0].ValidWindows != 118 || fl[0].FrameDurationHist[0] != 6800 {
		t.Fatalf("unexpected fluency aggregate: %+v", fl)
	}
	mu.Lock()
	if !strings.Contains(lastSQL, `scene = 'home\' OR \'1\'=\'1'`) {
		t.Fatalf("SQL literal was not safely escaped: %s", lastSQL)
	}
	mu.Unlock()

	tl, err := store.QuerySessionTimeline(ctx, storage.SessionLookupFilter{UserHash: "fedcba9876543210"})
	if err != nil {
		t.Fatalf("query session timeline: %v", err)
	}
	if len(tl) != 1 || tl[0].UserHash != "fedcba9876543210" || tl[0].SessionID != "sess-abcdef12" || len(tl[0].Breadcrumbs) != 1 {
		t.Fatalf("unexpected timeline: %+v", tl)
	}

	tlSess, err := store.QuerySessionTimeline(ctx, storage.SessionLookupFilter{SessionID: "sess-abcdef12"})
	if err != nil {
		t.Fatalf("query session timeline by session_id: %v", err)
	}
	if len(tlSess) != 1 || tlSess[0].SessionID != "sess-abcdef12" {
		t.Fatalf("unexpected session_id timeline: %+v", tlSess)
	}
	mu.Lock()
	if !strings.Contains(lastSQL, "session_id = 'sess-abcdef12'") {
		t.Fatalf("expected session_id predicate in SQL, got: %s", lastSQL)
	}
	mu.Unlock()

	sl, err := store.QueryScreenLoads(ctx, storage.QueryFilter{Platform: "android"})
	if err != nil || len(sl) != 1 || sl[0].TotalCount != 40 || sl[0].SuccessCount != 36 || sl[0].TTFDCount != 12 || sl[0].TTIDHist[4] != 20 || sl[0].TTFDHist[6] != 12 {
		t.Fatalf("unexpected screen loads: %+v (err=%v)", sl, err)
	}

	spans, err := store.QueryTraceSpans(ctx, storage.QueryFilter{AppID: "dev.caliper.demo"}, "4bf92f3577b34da6a3ce929d0e0e4736", 0)
	if err != nil || len(spans) != 1 || spans[0].Attributes["cache.hit"] != "true" || len(spans[0].Checkpoints) != 1 || spans[0].StartTimeMS != 1763540000000 {
		t.Fatalf("unexpected spans: %+v (err=%v)", spans, err)
	}
	mu.Lock()
	if !strings.Contains(lastSQL, "trace_id = '4bf92f3577b34da6a3ce929d0e0e4736'") {
		t.Fatalf("expected trace_id predicate in SQL, got: %s", lastSQL)
	}
	mu.Unlock()

	arts, err := store.QueryDiagnosticArtifacts(ctx, storage.QueryFilter{AppID: "dev.caliper.demo"}, "evt-ch-crash-1", 0)
	if err != nil || len(arts) != 1 || !arts[0].Masked || arts[0].SizeBytes != 51200 || arts[0].UploadStatus != "metadata_only" {
		t.Fatalf("unexpected artifacts: %+v (err=%v)", arts, err)
	}
	mu.Lock()
	if !strings.Contains(lastSQL, "trigger_event_id = 'evt-ch-crash-1'") {
		t.Fatalf("expected trigger_event_id predicate in SQL, got: %s", lastSQL)
	}
	mu.Unlock()
}

func TestClickHouseDeviceOSFiltersAndDimensions(t *testing.T) {
	where := buildWhereClause(storage.QueryFilter{
		Platform:    "android",
		DeviceModel: "Redmi Note 13",
		OSVersion:   "Android 12",
	}, false, false)
	if !strings.Contains(where, "device_model = 'Redmi Note 13'") || !strings.Contains(where, "os_version = 'Android 12'") {
		t.Fatalf("expected device_model and os_version in WHERE, got: %s", where)
	}

	var gotQuery string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		gotQuery = string(body)
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"data":[{"val":"Galaxy A54"},{"val":"Pixel 8"},{"val":"Redmi Note 13"}]}`))
	}))
	defer srv.Close()

	store, err := New(Config{Endpoint: srv.URL, Database: "caliper"})
	if err != nil {
		t.Fatalf("new clickhouse store: %v", err)
	}
	vals := store.ListDimensionValues(context.Background(), storage.QueryFilter{Platform: "android"}, "device")
	if len(vals) != 3 || vals[0] != "Galaxy A54" || vals[2] != "Redmi Note 13" {
		t.Fatalf("unexpected dimension values: %+v", vals)
	}
	if !strings.Contains(gotQuery, "SELECT DISTINCT device_model AS val") {
		t.Fatalf("unexpected dimension query: %s", gotQuery)
	}
}

func TestClickHouseDDSketchPersistenceAndQueryParity(t *testing.T) {
	var (
		mu      sync.Mutex
		inserts = map[string][]map[string]any{}
	)
	bin1150 := contract.DDSketchBinForValue(1150.0, contract.DefaultSketchAlpha)
	bin1450 := contract.DDSketchBinForValue(1450.0, contract.DefaultSketchAlpha)
	binMem := contract.DDSketchBinForValue(182.5, contract.DefaultSketchAlpha)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		queryParam := r.URL.Query().Get("query")
		if strings.HasPrefix(queryParam, "INSERT INTO ") {
			gz, err := gzip.NewReader(r.Body)
			if err != nil {
				http.Error(w, err.Error(), http.StatusBadRequest)
				return
			}
			defer gz.Close()
			raw, _ := io.ReadAll(gz)
			table := strings.Fields(queryParam)[2]
			for _, line := range strings.Split(strings.TrimSpace(string(raw)), "\n") {
				if line == "" {
					continue
				}
				var row map[string]any
				_ = json.Unmarshal([]byte(line), &row)
				inserts[table] = append(inserts[table], row)
			}
			w.WriteHeader(http.StatusOK)
			return
		}
		body, _ := io.ReadAll(r.Body)
		sqlText := string(body)
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.Contains(sqlText, "caliper_startup_events") && strings.Contains(sqlText, "GROUP BY day_utc"):
			_, _ = w.Write([]byte(fmt.Sprintf(
				`{"data":[{"day_utc":"2026-11-24","dominant_version":"1.10.0","startup_samples":"100","total_buckets":["0","0","0","0","0","0","0","0","100","0","0","0","0","0","0","0","0","0","0"],"total_sketch_bins":{"%d":"90","%d":"10"}}]}`,
				bin1150, bin1450,
			)))
		case strings.Contains(sqlText, "caliper_startup_events"):
			_, _ = w.Write([]byte(fmt.Sprintf(
				`{"data":[{"success_count":"100","aborted_count":"0","timeout_count":"0","staged_count":"100","total_buckets":["0","0","0","0","0","0","0","0","100","0","0","0","0","0","0","0","0","0","0"],"native_buckets":["0","0","0","100","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"runtime_buckets":["0","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"first_frame_buckets":["0","0","0","0","100","0","0","0","0","0","0","0","0","0","0","0","0","0","0"],"total_sketch_bins":{"%d":"90","%d":"10"},"policy_ids":["pol-prod"]}]}`,
				bin1150, bin1450,
			)))
		case strings.Contains(sqlText, "caliper_resource_events"):
			_, _ = w.Write([]byte(fmt.Sprintf(
				`{"data":[{"scene":"home_feed","memory_kind":"android_pss_kib","resource_windows":"50","cpu_pct_sum":1250,"memory_peak_buckets":["0","0","0","0","0","50","0","0","0","0","0","0","0","0","0","0","0","0","0"],"memory_sketch_bins":{"%d":"50"},"js_longtask_windows":"0","js_longtask_count":"0","js_blocking_sum_ms":0,"js_max_task_ms":0,"policy_ids":["pol-prod"]}]}`,
				binMem,
			)))
		default:
			_, _ = w.Write([]byte(`{"data":[]}`))
		}
	}))
	defer srv.Close()

	store, err := New(Config{Endpoint: srv.URL, Database: "caliper"})
	if err != nil {
		t.Fatalf("new clickhouse store: %v", err)
	}
	ctx := context.Background()

	batch := &protocol.BatchEnvelope{
		SchemaVersion: 1,
		SentAtMS:      1763540000000,
		Resource: protocol.Resource{
			AppID:       "dev.caliper.demo",
			Platform:    "android",
			Env:         "prod",
			AppVersion:  "1.10.0",
			BuildNumber: "1100",
			Adapter:     "native",
			DeviceModel: "Pixel 9",
			OSVersion:   "Android 15",
			SDKName:     "caliper-android",
			SDKVersion:  "1.10.0",
			InstallHash: "0123456789abcdef",
		},
		Events: []protocol.Event{
			{
				EventID:         "evt-sk-startup",
				Kind:            protocol.KindStartup,
				OccurredAtMS:    1763540000000,
				ContractVersion: 1,
				Scene:           "startup",
				Payload:         json.RawMessage(`{"total_duration_ms":1150,"native_init_ms":140,"first_frame_ms":300,"cold_start":true,"start_anchor":"process_start","end_anchor":"first_content_frame","result":"success"}`),
			},
			{
				EventID:         "evt-sk-resource",
				Kind:            protocol.KindResourceWindow,
				OccurredAtMS:    1763540001000,
				ContractVersion: 1,
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"window_duration_ms":30000,"cpu_pct":25,"memory_kind":"android_pss_kib","memory_peak_kib":186880,"memory_avg_kib":180000,"sample_count":3}`),
			},
		},
	}

	if _, err := store.IngestBatch(ctx, batch); err != nil {
		t.Fatalf("ingest: %v", err)
	}
	mu.Lock()
	stRow := inserts["caliper.caliper_startup_events"][0]
	resRow := inserts["caliper.caliper_resource_events"][0]
	mu.Unlock()
	if stRow["device_model"] != "Pixel 9" || stRow["os_version"] != "Android 15" {
		t.Fatalf("expected device_model/os_version persisted in ClickHouse startup row, got: %+v", stRow)
	}
	if int32(stRow["total_sketch_bin"].(float64)) != bin1150 {
		t.Fatalf("expected startup total_sketch_bin=%d, got %v", bin1150, stRow["total_sketch_bin"])
	}
	if int32(resRow["memory_sketch_bin"].(float64)) != binMem {
		t.Fatalf("expected resource memory_sketch_bin=%d, got %v", binMem, resRow["memory_sketch_bin"])
	}

	stAgg, err := store.QueryStartup(ctx, storage.QueryFilter{Platform: "android", AppVersion: "1.10.0"})
	if err != nil {
		t.Fatalf("query startup: %v", err)
	}
	if stAgg.TotalSketch == nil || stAgg.TotalSketch.Total() != 100 {
		t.Fatalf("expected reconstructed DDSketch with n=100, got %+v", stAgg.TotalSketch)
	}
	p50 := contract.QuantileDurationSketch(stAgg.TotalSketch, stAgg.TotalHist, 0.50, 10)
	p95 := contract.QuantileDurationSketch(stAgg.TotalSketch, stAgg.TotalHist, 0.95, 10)
	if p50.Precision != contract.PrecisionDDSketch2Pct || p95.Precision != contract.PrecisionDDSketch2Pct {
		t.Fatalf("expected ddsketch_2pct precision from ClickHouse, got p50=%+v p95=%+v", p50, p95)
	}
	if math.Abs(*p50.Value-1150)/1150 > 0.025 || math.Abs(*p95.Value-1450)/1450 > 0.025 {
		t.Fatalf("ClickHouse DDSketch quantiles out of ±2%% bounds: p50=%v p95=%v", *p50.Value, *p95.Value)
	}

	trends, err := store.QueryDailyTrends(ctx, storage.QueryFilter{Platform: "android", AppVersion: "1.10.0"})
	if err != nil || len(trends) != 1 || trends[0].StartupP95MS == nil {
		t.Fatalf("expected ClickHouse daily trend with DDSketch P95, got %+v err=%v", trends, err)
	}
	if math.Abs(*trends[0].StartupP95MS-1450)/1450 > 0.025 {
		t.Fatalf("daily trend P95 should reflect DDSketch 1450ms, got %v", *trends[0].StartupP95MS)
	}

	resAggs, err := store.QueryResources(ctx, storage.QueryFilter{Platform: "android", AppVersion: "1.10.0"})
	if err != nil || len(resAggs) != 1 || resAggs[0].MemoryPeakSketchMiB == nil {
		t.Fatalf("expected ClickHouse resource MemoryPeakSketchMiB, got %+v err=%v", resAggs, err)
	}
	mp95 := contract.QuantileMemoryMiBSketch(resAggs[0].MemoryPeakSketchMiB, resAggs[0].MemoryPeakHistMiB, 0.95, 10)
	if mp95.Precision != contract.PrecisionDDSketch2Pct || math.Abs(*mp95.Value-182.5)/182.5 > 0.025 {
		t.Fatalf("expected resource P95 ~182.5 MiB ±2%%, got %+v", mp95)
	}
}
