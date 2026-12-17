package storage

import (
	"context"
	"encoding/json"
	"fmt"
	"reflect"
	"testing"
	"time"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

func TestIssueScopeAcrossReleasesAndCompaction(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	s, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { s.Close() }()
	start := time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC)
	ingest := func(id, day, install int, version, build, adapter, device, scene string) {
		ms := start.AddDate(0, 0, day).UnixMilli() + int64(id)
		eventID := fmt.Sprintf("issue-scope-%d", id)
		payload, _ := json.Marshal(protocol.StabilityPayload{Fingerprint: "fp-across-builds", Title: "Decode", Fatal: true,
			Frames: []protocol.StackFrame{{Symbol: eventID, Module: "Demo"}}})
		res, err := s.IngestBatch(ctx, &protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: ms, Resource: protocol.Resource{
			AppID: "dev.caliper.demo", Platform: "android", Env: "prod", AppVersion: version, BuildNumber: build,
			Adapter: adapter, SDKName: "caliper-android", SDKVersion: "1.0.0", InstallHash: fmt.Sprintf("%016x", install),
			DeviceModel: device, OSVersion: "14"},
			Events: []protocol.Event{{EventID: eventID, SessionID: "session-" + eventID, Scene: scene, Kind: protocol.KindCrash,
				PolicyID: "policy", ContractVersion: 1, OccurredAtMS: ms, Payload: payload}}})
		if err != nil || res.Accepted != 1 {
			t.Fatalf("ingest %d: %+v %v", id, res, err)
		}
	}
	ingest(1, 0, 1, "1.2.0", "120", "native", "Pixel", "feed")
	ingest(2, 1, 1, "1.2.0", "120", "native", "Pixel", "feed")
	ingest(3, 1, 2, "1.2.0", "121", "flutter", "Galaxy", "checkout")
	ingest(4, 1, 3, "1.2.01", "122", "native", "Pixel", "feed")
	check := func(f QueryFilter, n, installs int64, sample string) {
		t.Helper()
		list, err := s.QueryIssues(ctx, f, 50)
		if err != nil {
			t.Fatal(err)
		}
		detail, ok, err := s.GetIssue(ctx, "fp-across-builds", f)
		if err != nil || ok != (n > 0) || (len(list) > 0) != ok || len(list) > 1 {
			t.Fatalf("filter %+v: %+v %v", f, list, err)
		}
		var total int64
		points, err := s.QueryDailyTrends(ctx, f)
		if err != nil {
			t.Fatal(err)
		}
		for _, pt := range points {
			total += pt.CrashEvents
		}
		cohort, err := s.QueryCohorts(ctx, f)
		if err != nil || total != n || cohort.Total.Observations["fatal"] != n {
			t.Fatalf("trend %d / cohort %+v vs %d: %v", total, cohort.Total, n, err)
		}
		if n == 0 {
			return
		}
		if !reflect.DeepEqual(*detail, list[0]) || detail.EventCount != n || detail.AffectedInstalls != installs ||
			detail.SampleEventID != sample || detail.SampleSessionID != "session-"+sample || detail.SampleFrames[0].Symbol != sample ||
			(f.AppVersion != "" && detail.SampleVersion != f.AppVersion) ||
			(f.BuildNumber != "" && detail.ReleaseBreakdown[f.AppVersion+"("+f.BuildNumber+")"] != n) {
			t.Fatalf("filter %+v: %+v", f, detail)
		}
	}
	verify := func() {
		check(QueryFilter{}, 4, 3, "issue-scope-4")
		check(QueryFilter{AppVersion: "1.2.0"}, 3, 2, "issue-scope-3")
		check(QueryFilter{AppVersion: "1.2.0", BuildNumber: "120"}, 2, 1, "issue-scope-2")
		check(QueryFilter{AppVersion: "1.2.0", DeviceModel: "Pixel", Adapter: "native", Scene: "feed", StartDayUTC: "2026-12-02", EndDayUTC: "2026-12-02"}, 1, 1, "issue-scope-2")
		check(QueryFilter{DeviceModel: "Pixel", Adapter: "flutter"}, 0, 0, "")
		check(QueryFilter{Env: "dev"}, 0, 0, "")
	}
	verify()
	if err = s.Compact(); err != nil {
		t.Fatal(err)
	}
	if err = s.Close(); err != nil {
		t.Fatal(err)
	}
	s, err = OpenEmbedded(dir)
	if err != nil {
		t.Fatal(err)
	}
	verify()
	ingest(5, 0, 1, "1.2.0", "120", "native", "Pixel", "feed")
	check(QueryFilter{AppVersion: "1.2.0", BuildNumber: "120"}, 3, 1, "issue-scope-2")
}

func TestLegacyIssueSnapshotNeverAttributesLifetimeCountsToOneRelease(t *testing.T) {
	var b issueBucket
	if err := json.Unmarshal([]byte(`{"Platform":"android","Kind":"anr","Fingerprint":"shared","EventCount":20,"ReleaseCounts":{"1.1.0(110)":16,"1.2.0(120)":4}}`), &b); err != nil {
		t.Fatal(err)
	}
	full, err := b.filtered(QueryFilter{})
	if err != nil || full.EventCount != 20 || full.Kind != "anr" {
		t.Fatalf("legacy total %+v %v", full, err)
	}
	if _, err := b.filtered(QueryFilter{AppVersion: "1.2.0"}); err == nil {
		t.Fatal("ambiguous historical sample must be unavailable")
	}
}
