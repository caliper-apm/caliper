package analytics

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestImpactPairingScopeAndRecovery(t *testing.T) {
	now := time.Now().UnixMilli()
	b := protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: now, Resource: protocol.Resource{
		AppID: "dev.caliper.impact", Platform: "ios", Env: "prod", AppVersion: "1", BuildNumber: "12", SDKName: "test", SDKVersion: "1", InstallHash: "1111222233334444"}}
	add := func(scene, status string, id int, extra string) {
		payload := fmt.Sprintf(`{"journey_name":"play","experiment":"preview","variant":"off","device_tier":"low","network_quality":"weak","attempt_id":"%032x","budget_ms":500,"status":"%s"%s}`, id, status, extra)
		b.Events = append(b.Events, protocol.Event{Kind: "custom_scene", EventID: fmt.Sprintf("test-event-%d", len(b.Events)), OccurredAtMS: now - 100 + int64(len(b.Events)), ContractVersion: 1, Scene: scene, PolicyID: "full", Payload: json.RawMessage(payload)})
	}
	add("feed", "success", 1, `,"duration_ms":300,"feedback_ms":40,"transfers":[{"resource":"cover","wire_bytes":0,"cache_hit":true,"disposition":"used"}]`)
	add("feed", "started", 1, "")
	add("feed", "failure", 1, `,"duration_ms":2000`)
	add("feed", "started", 2, "")
	add("feed", "started", 3, "")
	add("feed", "timeout", 3, `,"duration_ms":1400,"transfers":[{"resource":"clip","wire_bytes":700,"retry":true,"disposition":"after_exit"},{"resource":"clip","wire_bytes":90,"disposition":"unknown"},{"resource":"clip","disposition":"unknown"}]`)
	add("feed", "cancelled", 4, "")
	add("cart", "success", 3, `,"duration_ms":500`)
	for id := 5; id <= 11; id++ {
		add("feed", "success", id, `,"duration_ms":500`)
	}
	dir := t.TempDir()
	ctx := context.Background()
	f := storage.QueryFilter{AppID: b.Resource.AppID, Platform: "ios", Env: "prod", Scene: "feed"}
	for step := 0; step < 3; step++ {
		st, err := storage.OpenEmbedded(dir)
		if err != nil {
			t.Fatal(err)
		}
		res, err := st.IngestBatch(ctx, &b)
		if err != nil || res.Rejected != 0 || step > 0 && res.Duplicates != len(b.Events) {
			t.Fatal(res, err)
		}
		report, err := New(st).Actions(ctx, f)
		if err != nil || len(report.Groups) != 1 {
			t.Fatal(report, err)
		}
		g := report.Groups[0]
		o := g.Total
		if o.Started != 3 || o.Matched != 2 || o.Completed != 10 || o.Success != 8 || o.Timed != 9 || o.OnTime != 8 || o.ExcessMS != 900 || o.SuccessPct == nil || *o.SuccessPct != 80 || g.Affected != 1 || g.Installs != 1 {
			t.Fatalf("%+v", g)
		}
		if g.Bands[0].Success != 1 || g.Bands[2].Timeout != 1 || g.Bands[5].Cancelled != 1 || g.Bands[1].SuccessPct != nil || g.Networks["weak"].Completed != 10 || g.Experiments["preview"]["off"].Started != 3 {
			t.Fatal(g)
		}
		if o.Waste != 700 || o.Wire != 790 || o.Measured != 3 || o.Transfers != 4 || o.Unknown != 90 || g.Resources["cover"].Hits != 1 || g.Resources["clip"].RetryBytes != 700 {
			t.Fatal(o)
		}
		data, _ := json.Marshal(g)
		if strings.Contains(string(data), "attempt_id") || strings.Contains(string(data), b.Resource.InstallHash) {
			t.Fatal("identifiers leaked")
		}
		cart := f
		cart.Scene = "cart"
		jr, err := New(st).CustomJourneys(ctx, cart)
		if err != nil || len(jr) != 1 || jr[0].TotalCount != 1 || jr[0].SuccessCount != 1 || jr[0].SuccessRatePct != nil {
			t.Fatal(jr, err)
		}
		if step == 1 {
			if err := st.Compact(); err != nil {
				t.Fatal(err)
			}
		}
		st.Close()
	}
}

func TestJointSuccessBuckets(t *testing.T) {
	ctx := context.Background()
	st, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	now := time.Now().UnixMilli()
	for i := 0; i < 2; i++ {
		name := fmt.Sprint("version", i)
		b := protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: now, Resource: protocol.Resource{AppID: "dev.caliper.impact", Platform: "android", Env: "prod", AppVersion: name, BuildNumber: "1", SDKName: "test", SDKVersion: "1", InstallHash: "aaaabbbbccccdddd"}}
		for j := 0; j < 100; j++ {
			status, ms := "success", 200
			if j >= 80 {
				ms = 2500
			}
			if i == 0 && j >= 90 || i == 1 && (j < 8 || j >= 98) {
				status = "failure"
			}
			b.Events = append(b.Events, protocol.Event{Kind: "custom_scene", EventID: fmt.Sprintf("event-%s-%d", name, j), OccurredAtMS: now, ContractVersion: 1, Scene: "feed", PolicyID: "full", Payload: json.RawMessage(fmt.Sprintf(`{"journey_name":"play","status":"%s","duration_ms":%d}`, status, ms))})
		}
		if res, err := st.IngestBatch(ctx, &b); err != nil || res.Accepted != 100 {
			t.Fatal(res, err)
		}
		f := storage.QueryFilter{AppVersion: name, Scene: "feed"}
		a, err := New(st).Actions(ctx, f)
		if err != nil || len(a.Groups) != 1 {
			t.Fatal(a, err)
		}
		if *a.Groups[0].Total.SuccessPct != 90 || *a.Groups[0].Bands[3].SuccessPct != float64(50+40*i) {
			t.Fatal(a.Groups[0])
		}
		report, err := New(st).CustomJourneys(ctx, f)
		if err != nil || len(report) != 1 {
			t.Fatal(report, err)
		}
		var slow int64
		for _, bucket := range report[0].SuccessBuckets {
			if bucket.Lower >= 1000 {
				slow += bucket.Count
			}
		}
		if slow != int64(10+8*i) {
			t.Fatal(slow)
		}
	}
}

func TestInstallConversionExcludesCrossovers(t *testing.T) {
	ctx := context.Background()
	st, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	now := time.Now().UnixMilli()
	for i, variant := range []string{"a", "b", "b", "b"} {
		b := protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: now, Resource: protocol.Resource{AppID: "dev.caliper.impact", Platform: "android", Env: "prod", AppVersion: "1", BuildNumber: "1", SDKName: "test", SDKVersion: "1", InstallHash: fmt.Sprintf("%016x", i/2+1)}}
		for _, status := range []string{"started", "success"} {
			p, _ := json.Marshal(protocol.CustomScenePayload{JourneyName: "play", Status: status, AttemptID: fmt.Sprintf("%032x", i+1), Experiment: "buffer", Variant: variant})
			b.Events = append(b.Events, protocol.Event{Kind: "custom_scene", EventID: fmt.Sprintf("event-ab-%s-%d", status, i), Payload: p, OccurredAtMS: now, ContractVersion: 1, Scene: "feed", PolicyID: "full"})
		}
		if res, err := st.IngestBatch(ctx, &b); err != nil || res.Accepted != 2 {
			t.Fatal(res, err)
		}
	}
	r, err := New(st).Actions(ctx, storage.QueryFilter{})
	if err != nil || len(r.Groups) != 1 {
		t.Fatal(r, err)
	}
	g := r.Groups[0]
	ab := g.Experiments["buffer"]
	if ab["a"].ExposedInstalls != 0 || ab["b"].ExposedInstalls != 1 || ab["b"].ConvertedInstalls != 1 || ab["a"].Crossovers != 1 || g.Total.Confirmed != 4 {
		t.Fatal(ab)
	}
}
