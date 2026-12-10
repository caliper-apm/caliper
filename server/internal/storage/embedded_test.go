package storage

import (
	"context"
	"encoding/json"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/protocol"
)

func TestEmbeddedStoreWALPersistenceAndDeduplication(t *testing.T) {
	dir := t.TempDir()
	ctx := context.Background()

	store, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("open embedded store: %v", err)
	}

	batch := &protocol.BatchEnvelope{
		SchemaVersion: 1,
		SentAtMS:      1763540000000,
		Resource: protocol.Resource{
			AppID:       "dev.caliper.demo",
			Platform:    "android",
			Env:         "prod",
			AppVersion:  "1.0.0",
			BuildNumber: "100",
			Adapter:     "native",
			SDKName:     "caliper-android",
			SDKVersion:  "0.1.0",
			InstallHash: "0123456789abcdef",
		},
		Events: []protocol.Event{
			{
				EventID:         "evt-persist-001",
				Kind:            protocol.KindStartup,
				OccurredAtMS:    1763539990000,
				ContractVersion: 1,
				PolicyID:        "default_v1",
				Payload:         json.RawMessage(`{"total_duration_ms":420,"native_init_ms":120,"first_frame_ms":90,"cold_start":true,"start_anchor":"application_on_create","end_anchor":"first_content_frame","result":"success"}`),
			},
			{
				EventID:         "evt-persist-002",
				Kind:            protocol.KindFluencyWindow,
				OccurredAtMS:    1763539991000,
				ContractVersion: 1,
				Scene:           "home_feed",
				PolicyID:        "default_v1",
				Payload:         json.RawMessage(`{"algorithm":"android_frame_metrics_deadline","window_duration_ms":30000,"frame_count":0,"jank_frame_count":0}`),
			},
		},
	}

	r1, err := store.IngestBatch(ctx, batch)
	if err != nil {
		t.Fatalf("ingest batch: %v", err)
	}
	if r1.Accepted != 2 || r1.Duplicates != 0 {
		t.Fatalf("unexpected first ingest result: %+v", r1)
	}

	// Re-ingest exact same batch: must deduplicate cleanly.
	r2, err := store.IngestBatch(ctx, batch)
	if err != nil {
		t.Fatalf("re-ingest batch: %v", err)
	}
	if r2.Accepted != 0 || r2.Duplicates != 2 {
		t.Fatalf("expected 2 duplicates, got %+v", r2)
	}

	if err := store.Close(); err != nil {
		t.Fatalf("close store: %v", err)
	}

	// Reopen from disk WAL and verify full recovery.
	reopened, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	defer reopened.Close()

	st, err := reopened.QueryStartup(ctx, QueryFilter{AppID: "dev.caliper.demo", Platform: "android", Env: "prod"})
	if err != nil {
		t.Fatalf("query startup: %v", err)
	}
	if st.SuccessCount != 1 || st.StagedCount != 1 {
		t.Fatalf("expected 1 recovered startup event, got %+v", st)
	}
	if st.TotalHist[contract.DurationBucketIndex(420)] != 1 {
		t.Fatalf("startup histogram bucket mismatch after WAL recovery")
	}

	fl, err := reopened.QueryFluency(ctx, QueryFilter{AppID: "dev.caliper.demo", Platform: "android", Env: "prod"})
	if err != nil || len(fl) != 1 || fl[0].ZeroFrameWindows != 1 || fl[0].ValidWindows != 0 {
		t.Fatalf("expected 1 zero-frame fluency window after WAL recovery, got %+v (err=%v)", fl, err)
	}

	rels, err := reopened.ListReleases(ctx, "dev.caliper.demo", "android", "prod")
	if err != nil || len(rels) != 1 || rels[0].AppVersion != "1.0.0" {
		t.Fatalf("expected auto-discovered release 1.0.0, got %+v (err=%v)", rels, err)
	}
}

func TestEmbeddedStoreSessionTimelineBreadcrumbsAndLaunchTypeIsolation(t *testing.T) {
	dir := t.TempDir()
	ctx := context.Background()

	store, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("open embedded store: %v", err)
	}

	res := protocol.Resource{
		AppID:       "dev.caliper.demo",
		Platform:    "android",
		Env:         "prod",
		AppVersion:  "1.12.0",
		BuildNumber: "112",
		Adapter:     "native",
		SDKName:     "caliper-android",
		SDKVersion:  "1.12.0",
		InstallHash: "0123456789abcdef",
	}

	sessionA := "sess-aaaa1111"
	sessionB := "sess-bbbb2222"

	batch1 := &protocol.BatchEnvelope{
		SchemaVersion: 1,
		SentAtMS:      1763540000000,
		Resource:      res,
		Events: []protocol.Event{
			{
				EventID:         "evt-sessA-startup",
				Kind:            protocol.KindStartup,
				OccurredAtMS:    1763539990000,
				ContractVersion: 1,
				SessionID:       sessionA,
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"total_duration_ms":510,"native_init_ms":130,"first_frame_ms":110,"cold_start":true,"launch_type":"cold","start_anchor":"process_start","end_anchor":"first_content_frame","result":"success"}`),
			},
			{
				EventID:         "evt-sessA-crash",
				Kind:            protocol.KindCrash,
				OccurredAtMS:    1763539995000,
				ContractVersion: 1,
				SessionID:       sessionA,
				Scene:           "checkout",
				Payload: json.RawMessage(`{
					"fingerprint": "fp-checkout-npe",
					"title": "NullPointerException in Checkout",
					"fatal": true,
					"frames": [{"symbol": "com.example.Checkout.pay"}],
					"breadcrumbs": [
						{"timestamp_ms": 1763539991000, "category": "nav", "message": "home_feed -> cart"},
						{"timestamp_ms": 1763539993000, "category": "http", "message": "POST /v1/orders 200"},
						{"timestamp_ms": 1763539994500, "category": "lifecycle", "message": "CheckoutActivity.onResume"}
					]
				}`),
			},
			{
				EventID:         "evt-sessB-fluency",
				Kind:            protocol.KindFluencyWindow,
				OccurredAtMS:    1763539996000,
				ContractVersion: 1,
				SessionID:       sessionB,
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"algorithm":"android_frame_metrics_deadline","window_duration_ms":10000,"frame_count":100,"jank_frame_count":2}`),
			},
		},
	}

	if _, err := store.IngestBatch(ctx, batch1); err != nil {
		t.Fatalf("ingest batch1: %v", err)
	}

	// Verify cold-start aggregate count before ingesting a warm startup.
	qf := QueryFilter{AppID: res.AppID, Platform: res.Platform, Env: res.Env, AppVersion: res.AppVersion}
	beforeWarm, err := store.QueryStartup(ctx, qf)
	if err != nil {
		t.Fatalf("query startup before warm: %v", err)
	}
	if beforeWarm.SuccessCount != 1 {
		t.Fatalf("expected 1 cold start before warm, got %+v", beforeWarm)
	}

	// Ingest a warm startup in session B — must never pollute cold-start aggregates.
	batchWarm := &protocol.BatchEnvelope{
		SchemaVersion: 1,
		SentAtMS:      1763540010000,
		Resource:      res,
		Events: []protocol.Event{
			{
				EventID:         "evt-sessB-warm",
				Kind:            protocol.KindStartup,
				OccurredAtMS:    1763540005000,
				ContractVersion: 1,
				SessionID:       sessionB,
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"total_duration_ms":180,"cold_start":false,"launch_type":"warm","start_anchor":"activity_restart","end_anchor":"first_content_frame","result":"success"}`),
			},
		},
	}
	if _, err := store.IngestBatch(ctx, batchWarm); err != nil {
		t.Fatalf("ingest warm startup: %v", err)
	}

	afterWarm, err := store.QueryStartup(ctx, qf)
	if err != nil {
		t.Fatalf("query startup after warm: %v", err)
	}
	if afterWarm.SuccessCount != beforeWarm.SuccessCount {
		t.Fatalf("warm startup polluted cold-start aggregate: before=%d after=%d", beforeWarm.SuccessCount, afterWarm.SuccessCount)
	}

	assertSessionATimeline := func(st *EmbeddedStore, label string) {
		t.Helper()
		tl, err := st.QuerySessionTimeline(ctx, SessionLookupFilter{SessionID: sessionA})
		if err != nil {
			t.Fatalf("%s: query session A timeline: %v", label, err)
		}
		if len(tl) != 2 {
			t.Fatalf("%s: expected 2 events for session A, got %d: %+v", label, len(tl), tl)
		}
		var sawCrash, sawStartup bool
		for _, ev := range tl {
			if ev.SessionID != sessionA {
				t.Fatalf("%s: unexpected session_id %q in session A timeline", label, ev.SessionID)
			}
			switch ev.EventID {
			case "evt-sessA-crash":
				sawCrash = true
				if len(ev.Breadcrumbs) != 3 {
					t.Fatalf("%s: expected 3 breadcrumbs on crash event, got %+v", label, ev.Breadcrumbs)
				}
			case "evt-sessA-startup":
				sawStartup = true
				if ev.Summary != "launch=cold total=510ms result=success" {
					t.Fatalf("%s: unexpected startup summary %q", label, ev.Summary)
				}
			default:
				t.Fatalf("%s: unexpected event %q in session A timeline", label, ev.EventID)
			}
		}
		if !sawCrash || !sawStartup {
			t.Fatalf("%s: missing expected events (crash=%v startup=%v)", label, sawCrash, sawStartup)
		}
	}

	assertSessionATimeline(store, "live")

	if err := store.Close(); err != nil {
		t.Fatalf("close store: %v", err)
	}

	reopened, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	defer reopened.Close()

	assertSessionATimeline(reopened, "reopened")
}
