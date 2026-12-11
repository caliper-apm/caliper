package storage

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

func TestEmbeddedStoreScreenLoadsSpansAndArtifacts(t *testing.T) {
	dir := t.TempDir()
	ctx := context.Background()
	store, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("open: %v", err)
	}

	res := protocol.Resource{
		AppID: "dev.caliper.demo", Platform: "android", Env: "prod",
		AppVersion: "1.12.0", BuildNumber: "112", Adapter: "native",
		SDKName: "caliper-android", SDKVersion: "1.12.0", InstallHash: "0123456789abcdef",
	}
	traceID := "4bf92f3577b34da6a3ce929d0e0e4736"
	rootSpan := "1111111111111111"
	sha := strings.Repeat("cd", 32)

	ev := func(id, kind, sessionID, payload string) protocol.Event {
		return protocol.Event{
			EventID: id, Kind: kind, OccurredAtMS: 1763539990000, ContractVersion: 1,
			SessionID: sessionID, Scene: "product_detail", Payload: json.RawMessage(payload),
		}
	}

	batch := &protocol.BatchEnvelope{
		SchemaVersion: 1, SentAtMS: 1763540000000, Resource: res,
		Events: []protocol.Event{
			ev("evt-sl-0001", protocol.KindScreenLoad, "sess-m1b-0001", `{"screen_name":"product_detail","ttid_ms":300,"ttfd_ms":800,"result":"success"}`),
			ev("evt-sl-0002", protocol.KindScreenLoad, "sess-m1b-0001", `{"screen_name":"product_detail","ttid_ms":400,"result":"success"}`),
			ev("evt-sl-0003", protocol.KindScreenLoad, "sess-m1b-0001", `{"screen_name":"product_detail","ttid_ms":500,"ttfd_ms":1200,"result":"success"}`),
			ev("evt-sl-0004", protocol.KindScreenLoad, "sess-m1b-0001", `{"screen_name":"product_detail","result":"aborted"}`),
			// Spans intentionally out of start-time order.
			ev("evt-sp-0002", protocol.KindSpan, "sess-m1b-0001", `{"trace_id":"`+traceID+`","span_id":"2222222222222222","parent_span_id":"`+rootSpan+`","name":"load_reviews","start_time_ms":1763539990200,"duration_ms":150,"status":"ok"}`),
			ev("evt-sp-0001", protocol.KindSpan, "sess-m1b-0001", `{"trace_id":"`+traceID+`","span_id":"`+rootSpan+`","name":"product_detail.load","start_time_ms":1763539990000,"duration_ms":600,"status":"ok","attributes":{"cache.hit":"false"},"checkpoints":[{"name":"first_paint","offset_ms":300}]}`),
			ev("evt-sp-0003", protocol.KindSpan, "sess-m1b-0001", `{"trace_id":"`+traceID+`","span_id":"3333333333333333","parent_span_id":"`+rootSpan+`","name":"load_price","start_time_ms":1763539990100,"duration_ms":90,"status":"error"}`),
			ev("evt-art-0001", protocol.KindDiagnosticArtifact, "sess-m1b-0001", `{"artifact_type":"screenshot","trigger_event_id":"evt-crash-9999","trigger_kind":"crash","content_type":"image/webp","size_bytes":51200,"sha256":"`+sha+`","masked":true,"width_px":1080,"height_px":2400}`),
			ev("evt-art-0002", protocol.KindDiagnosticArtifact, "sess-m1b-0001", `{"artifact_type":"screenshot","trigger_event_id":"evt-crash-9999","trigger_kind":"crash","content_type":"image/webp","size_bytes":51200,"sha256":"`+sha+`","masked":false}`),
		},
	}
	ir, err := store.IngestBatch(ctx, batch)
	if err != nil {
		t.Fatalf("ingest: %v", err)
	}
	if ir.Accepted != 8 || ir.Rejected != 1 {
		t.Fatalf("expected 8 accepted / 1 rejected (unmasked artifact), got %+v", ir)
	}

	qf := QueryFilter{AppID: res.AppID, Platform: res.Platform, Env: res.Env}
	assertAll := func(st *EmbeddedStore, label string) {
		t.Helper()
		sl, err := st.QueryScreenLoads(ctx, qf)
		if err != nil || len(sl) != 1 {
			t.Fatalf("%s: screen loads err=%v got=%+v", label, err, sl)
		}
		a := sl[0]
		if a.ScreenName != "product_detail" || a.TotalCount != 4 || a.SuccessCount != 3 || a.AbortedCount != 1 {
			t.Fatalf("%s: unexpected screen load counts: %+v", label, a)
		}
		if a.TTIDHist.Total() != 3 || a.TTIDSketch == nil || a.TTIDSketch.Total() != 3 {
			t.Fatalf("%s: expected 3 TTID samples, hist=%d", label, a.TTIDHist.Total())
		}
		if a.TTFDCount != 2 || a.TTFDHist.Total() != 2 {
			t.Fatalf("%s: expected 2 TTFD samples (never imputed), got count=%d hist=%d", label, a.TTFDCount, a.TTFDHist.Total())
		}

		spans, err := st.QueryTraceSpans(ctx, qf, traceID, 0)
		if err != nil || len(spans) != 3 {
			t.Fatalf("%s: spans err=%v got=%+v", label, err, spans)
		}
		if spans[0].SpanID != rootSpan || spans[0].Attributes["cache.hit"] != "false" || len(spans[0].Checkpoints) != 1 {
			t.Fatalf("%s: root span not first or missing attrs/checkpoints: %+v", label, spans[0])
		}
		for _, child := range spans[1:] {
			if child.ParentSpanID != rootSpan {
				t.Fatalf("%s: child span parent mismatch: %+v", label, child)
			}
		}
		if spans[1].StartTimeMS > spans[2].StartTimeMS {
			t.Fatalf("%s: spans not sorted by start time: %+v", label, spans)
		}

		arts, err := st.QueryDiagnosticArtifacts(ctx, qf, "evt-crash-9999", 0)
		if err != nil || len(arts) != 1 {
			t.Fatalf("%s: artifacts err=%v got=%+v", label, err, arts)
		}
		if !arts[0].Masked || arts[0].UploadStatus != "metadata_only" || arts[0].SessionID != "sess-m1b-0001" {
			t.Fatalf("%s: unexpected artifact record: %+v", label, arts[0])
		}
	}

	assertAll(store, "live")

	if err := store.Compact(); err != nil {
		t.Fatalf("compact: %v", err)
	}
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	reopened, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer reopened.Close()
	assertAll(reopened, "snapshot-reopened")

	if _, err := reopened.QueryTraceSpans(ctx, qf, "", 0); err == nil {
		t.Fatal("expected error for empty trace_id")
	}

	// Verify QuerySpanMetrics aggregates per-span-name DDSketch + error/root counts across compaction.
	sm, err := reopened.QuerySpanMetrics(ctx, qf, 20)
	if err != nil || len(sm) != 3 {
		t.Fatalf("expected 3 span metric groups, err=%v got=%+v", err, sm)
	}
	byName := map[string]SpanMetricAggregate{}
	for _, row := range sm {
		byName[row.Name] = row
	}
	if byName["product_detail.load"].RootCount != 1 || byName["load_price"].ErrorCount != 1 || byName["load_reviews"].OkCount != 1 {
		t.Fatalf("unexpected span metrics: %+v", byName)
	}
}

func TestEmbeddedStoreWarmHotLaunchIsolationAndCompaction(t *testing.T) {
	dir := t.TempDir()
	ctx := context.Background()
	store, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	res := protocol.Resource{
		AppID: "dev.caliper.launch", Platform: "ios", Env: "prod",
		AppVersion: "1.12.1", BuildNumber: "121", Adapter: "native",
		SDKName: "caliper-ios", SDKVersion: "1.12.1", InstallHash: "0123456789abcdef",
	}
	events := []protocol.Event{
		{EventID: "st-cold-1", Kind: protocol.KindStartup, OccurredAtMS: 1763540000000, ContractVersion: 1, Scene: "startup", Payload: json.RawMessage(`{"total_duration_ms":720,"native_init_ms":150,"first_frame_ms":210,"cold_start":true,"launch_type":"cold","start_anchor":"process_start","end_anchor":"first_content_frame","result":"success"}`)},
		{EventID: "st-warm-1", Kind: protocol.KindStartup, OccurredAtMS: 1763540001000, ContractVersion: 1, Scene: "startup", Payload: json.RawMessage(`{"total_duration_ms":260,"cold_start":false,"launch_type":"warm","start_anchor":"scene_recreate","end_anchor":"first_content_frame","result":"success"}`)},
		{EventID: "st-warm-2", Kind: protocol.KindStartup, OccurredAtMS: 1763540002000, ContractVersion: 1, Scene: "startup", Payload: json.RawMessage(`{"total_duration_ms":0,"cold_start":false,"launch_type":"warm","start_anchor":"scene_recreate","end_anchor":"first_content_frame","result":"aborted"}`)},
		{EventID: "st-hot-1", Kind: protocol.KindStartup, OccurredAtMS: 1763540003000, ContractVersion: 1, Scene: "startup", Payload: json.RawMessage(`{"total_duration_ms":95,"cold_start":false,"launch_type":"hot","start_anchor":"foreground","end_anchor":"first_content_frame","result":"success"}`)},
	}
	if _, err := store.IngestBatch(ctx, &protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: 1763540005000, Resource: res, Events: events}); err != nil {
		t.Fatalf("ingest: %v", err)
	}
	qf := QueryFilter{AppID: res.AppID, Platform: res.Platform, Env: res.Env}
	check := func(st *EmbeddedStore, label string) {
		t.Helper()
		agg, err := st.QueryStartup(ctx, qf)
		if err != nil {
			t.Fatalf("%s: query startup: %v", label, err)
		}
		if agg.SuccessCount != 1 || agg.TotalHist.Total() != 1 {
			t.Fatalf("%s: cold start polluted by warm/hot: %+v", label, agg)
		}
		if agg.Warm == nil || agg.Warm.SuccessCount != 1 || agg.Warm.AbortedCount != 1 || agg.Warm.TotalSketch == nil || agg.Warm.TotalSketch.Total() != 1 {
			t.Fatalf("%s: unexpected warm aggregate: %+v", label, agg.Warm)
		}
		if agg.Hot == nil || agg.Hot.SuccessCount != 1 || agg.Hot.TotalSketch == nil || agg.Hot.TotalSketch.Total() != 1 {
			t.Fatalf("%s: unexpected hot aggregate: %+v", label, agg.Hot)
		}
	}
	check(store, "live")
	if err := store.Compact(); err != nil {
		t.Fatalf("compact: %v", err)
	}
	_ = store.Close()
	reopened, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer reopened.Close()
	check(reopened, "compacted")
}
